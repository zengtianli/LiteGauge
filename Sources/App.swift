import AppKit
import SwiftUI

/// Observe the status button's own appearance (including a menu bar on a different display), without another timer.
final class StatusAppearanceObserver: NSView {
    var changed: (() -> Void)?
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        changed?()
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Other processes of this bundle than the calling one.
enum RunningInstances {
    /// Only instances that own a status item: the App runs as .accessory and creates the item once launching finishes.
    /// The offscreen --ui-self-test and --snapshot runs never call NSApp.run (so never finish launching) and switch to
    /// .prohibited; they start out .accessory from LSUIElement for a few ms, hence both conditions. The single-instance
    /// guard, `app status` and `app quit` all use this, so acceptance runs are never listed or signalled, and never make
    /// the App give way (2026-12-24 17:02: reopened after an install, it met a screenshot run and quit for good).
    static func menuBar() -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: AppIdentity.bundleID).filter {
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
                && [.accessory, .regular].contains($0.activationPolicy) && $0.isFinishedLaunching
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    let menu = NSMenu()
    private let queue = DispatchQueue(label: "cyou.tianli.litegauge.sampler", qos: .utility)
    private let sampler = MetricsSampler()
    var timer: DispatchSourceTimer?
    var latest: MetricsSnapshot?
    private var observers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var samplingState = SamplingState()
    private let benchmark: String?
    private let launchTime = ProcessInfo.processInfo.systemUptime
    private var didReportReady = false
    private var linkPanelOpen = false // Access only on the sampler queue.
    var panelOpen = false {
        didSet { queue.async { [weak self, panelOpen] in self?.linkPanelOpen = panelOpen } }
    }
    var lastTitle = ""
    var latestSessions = SessionSummary()
    var latestPeer = MiniResources()
    let localRole = MacRole.local()
    private var lastImageValues: StatusRenderer.Values?
    /// Uptime of the picture that is up; 0 lets the next sample draw its numbers at once (panel opened, 立即刷新).
    private var lastImageAt: TimeInterval = 0
    private var appearanceObserver: StatusAppearanceObserver?
    let live = LiveReadings.shared, home = HomeModel.shared
    var homeWindow: HomeWindowController?
    let popover = NSPopover()
    var diagnosticWindow: DiagnosticWindowController?
    private var automaticCare: AutomaticCareController?
    var terminationDeferred = false
    private var careStatusItem: NSMenuItem?
    var autoItem: NSMenuItem?
    var linkItem: NSMenuItem?
    var clockItem: NSMenuItem?
    var airItem: NSMenuItem?
    private var dockItem: NSMenuItem?
    var refreshShortcut: AppShortcuts?
    private var refreshItem: NSMenuItem?
    private var lastDataRefresh = Date.distantPast   // touched on the sampler queue only
    var showsClock = true
    var showsAir = false
    var showsMini = true
    private var showsPower = true
    var miniItem: NSMenuItem?
    var powerItem: NSMenuItem?
    private var careSettings: CareSettings?
    var quitAfterCare = false
    /// The waiting quit came from the settings window's 立即重新打开, so the app has to be open again afterwards.
    var reopenAfterCare = false

    /// `-lane_quiet YES` (LaneSignal.swift): the cold start of a hidden copy is being timed. The sampler, menu, status
    /// picture and panel are the real ones, drawn in memory. Everything that is the owner's stays out: the policy is the
    /// default one, sessions, peer and connection readings are empty, nothing is written, no status item is added.
    private let measuring: Bool
    /// The instance people use, as opposed to a benchmark or a measured copy.
    private var resident: Bool { benchmark == nil && !measuring }

    init(benchmark: String?, measuring: Bool = false) { self.benchmark = benchmark; self.measuring = measuring }

    private func currentPolicy() -> CarePolicy? { measuring ? CarePolicy() : try? CareStore().policy() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if resident, !RunningInstances.menuBar().isEmpty {
            NSApp.terminate(nil)
            return
        }
        if resident {
            // The main menu first: the shared layer inserts 设置… (⌘,) and 检查更新… into its app menu.
            MainMenu.install(quit: #selector(quit), diagnose: #selector(openDiagnosis), page: #selector(openPage), target: self)
            // The settings window, the portable configuration and following `litegauge config …` (ProductLifecycle.swift).
            let side = ProductLifecycle.installApp(isHandling: { [weak self] in self?.isHandlingCare == true })
            careSettings = side.settings
            // 立即刷新 in the 操作 menu, with the shortcut the settings row and `litegauge shortcuts` set (⌘R by default).
            RefreshShortcut.perform = { [weak self] in self?.refreshNow() }
            refreshShortcut = side.shortcut; side.shortcut.installMenu()
            DockPresence.shared.start()
        }
        if !measuring { statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength) }
        if let button = statusItem?.button {
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
            button.setAccessibilityLabel(SlimText.pick("LiteGauge: processor, memory, disk, AI sessions and supply voltage", "轻仪：处理器、内存、硬盘、AI 会话和供电"))
            let observer = StatusAppearanceObserver(frame: button.bounds)
            observer.autoresizingMask = [.width, .height]
            observer.changed = { [weak self] in self?.renderStatus() }
            button.addSubview(observer); appearanceObserver = observer
        }
        renderStatus()
        buildMenu()
        statusItem?.button?.target = self
        statusItem?.button?.action = #selector(statusClicked)
        statusItem?.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        if resident {
            let care = AutomaticCareController()
            care.changed = { [weak self, weak care] text in
                self?.careStatusItem?.title = text
                self?.autoItem?.state = care?.budgetOn == true ? .on : .off
            }
            care.finished = { [weak self] in
                guard let self else { return }
                if self.terminationDeferred || self.quitAfterCare { self.finishDeferredQuit() }
                else { self.diagnosticWindow?.diagnosticView.refresh() }
            }
            WindowCare.shared.finished = { [weak self] in self?.finishDeferredQuit() }
            automaticCare = care; care.start()
        }
        startObservingSleep()
        if resident {
            // ⌃⌥L opens or closes the panel from anywhere (本人 2026-12-13：“加一个菜单栏打开的快捷键，我不用鼠标过去点击”).
            // The shared row in Settings records another chord or clears it.
            MenuBarHotKey.install(default: "⌃⌥L", defaults: ProductLifecycle.defaults()) { [weak self] in self?.togglePanelFromKeyboard() }
            // A background launch (login, after an install) opens no window; the guide waits until LiteGauge is brought to the front.
            AppGuide.content = FirstRun.guide
            AppGuide.showOnFirstLaunch(over: nil)
        }
        requestSample(forceDisk: true)
        startTimer()
    }

    private func togglePanelFromKeyboard() {
        if !panelOpen { NSApp.activate(ignoringOtherApps: true) }
        togglePanel()
    }

    /// The main window, on the page it was left at or on the one asked for.
    func openHome(_ page: HomePage? = nil) {
        if popover.isShown { popover.performClose(nil) }
        if homeWindow == nil {
            let window = HomeWindowController(model: home, live: live) { [weak self] in self?.openSettings() }
            window.closed = { [weak self] in DockPresence.shared.update(); self?.releaseHome() }
            homeWindow = window
        }
        if let latest { live.snapshot = latest; live.sessions = latestSessions }
        homeWindow?.present(page)
        DockPresence.shared.update()
    }
    /// A closed window gives its memory back; the page and the last reading stay with the model.
    private func releaseHome() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, let window = self.homeWindow?.window, !window.isVisible, !window.isMiniaturized else { return }
            window.contentView = nil; self.homeWindow = nil
            MainActor.assumeIsolated { HomeIcon.forget() }
        }
    }
    /// 显示 › 首页 … 应用: the item's tag is the page's place.
    @objc func openPage(_ sender: NSMenuItem) { openHome(HomePage.allCases.indices.contains(sender.tag) ? HomePage.allCases[sender.tag] : nil) }
    @objc private func openHomeWindow() { openHome() }

    func buildMenu() {
        menu.removeAllItems()
        menu.delegate = self
        let open = NSMenuItem(title: SlimText.pick("Open LiteGauge", "打开轻仪"), action: #selector(openHomeWindow), keyEquivalent: "")
        open.target = self; menu.addItem(open)
        let refresh = NSMenuItem(title: String(localized: "立即刷新"), action: #selector(refreshNow), keyEquivalent: "r")
        refresh.target = self; refreshItem = refresh
        menu.addItem(refresh)
        let diagnose = NSMenuItem(title: String(localized: "资源建议与自动处理…"), action: #selector(openDiagnosis), keyEquivalent: "")
        diagnose.target = self
        menu.addItem(diagnose)
        let auto = NSMenuItem(title: String(localized: "内存超预算时自动处理"), action: #selector(toggleAutomatic), keyEquivalent: "")
        auto.target = self; autoItem = auto; menu.addItem(auto)
        let links = NSMenuItem(title: String(localized: "两机速度监测"), action: #selector(toggleLinkSpeeds), keyEquivalent: "")
        links.target = self; linkItem = links; menu.addItem(links)
        let clock = NSMenuItem(title: String(localized: "菜单栏显示东八区时间"), action: #selector(toggleMenuBarClock), keyEquivalent: "")
        clock.target = self; clockItem = clock; menu.addItem(clock)
        let air = NSMenuItem(title: String(localized: "菜单栏显示 Air"), action: #selector(toggleMenuBarAir), keyEquivalent: "")
        air.target = self; airItem = air; menu.addItem(air)
        let miniToggle = NSMenuItem(title: String(localized: "菜单栏显示 Mini"), action: #selector(toggleMenuBarMini), keyEquivalent: "")
        miniToggle.target = self; miniItem = miniToggle; menu.addItem(miniToggle)
        let powerToggle = NSMenuItem(title: String(localized: "菜单栏显示供电电压"), action: #selector(toggleMenuBarPower), keyEquivalent: "")
        powerToggle.target = self; powerItem = powerToggle; menu.addItem(powerToggle)
        let dock = NSMenuItem(title: String(localized: "在程序坞显示"), action: #selector(toggleDockIcon), keyEquivalent: "")
        dock.target = self; dockItem = dock; menu.addItem(dock)
        let careStatus = NSMenuItem(title: String(localized: "超预算自动处理已关闭"), action: nil, keyEquivalent: "")
        careStatus.isEnabled = false; careStatusItem = careStatus; menu.addItem(careStatus)
        let activity = NSMenuItem(title: String(localized: "打开活动监视器…"), action: #selector(openActivityMonitor), keyEquivalent: "")
        activity.target = self
        menu.addItem(activity)
        if resident {
            // Title and ⌘, come from the shared settings entry; the action goes through openSettings so the panel closes first.
            let settings = AppLifecycleUI.settingsMenuItem()
            settings.target = self; settings.action = #selector(openSettings); menu.addItem(settings)
            let update = NSMenuItem(title: String(localized: "检查更新…"), action: #selector(checkUpdates), keyEquivalent: "")
            update.target = self; menu.addItem(update)
        }
        menu.addItem(.separator())
        let quit = NSMenuItem(title: String(localized: "退出轻仪"), action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        refreshCarePresentation()
    }

    /// The panel under the menu-bar item, sharing its model with the main window. Built when it is first opened.
    func buildPanel() {
        guard popover.contentViewController == nil else { return }
        let host = NSHostingController(rootView: makePanel())
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.appearance = NSAppearance(named: .aqua); popover.hasFullSizeContent = true
        popover.behavior = .transient; popover.delegate = self
    }
    func makePanel() -> MenuPanel {
        MenuPanel(model: home, live: live, open: { [weak self] in self?.openHome($0) }, settings: { [weak self] in self?.openSettings() },
                  refresh: { [weak self] in self?.refreshNow(); self?.home.refresh() }, quit: { [weak self] in self?.requestQuit() },
                  close: { [weak self] in self?.popover.performClose(nil) }, refreshKey: refreshShortcut.flatMap { $0.enabled ? $0.comboText : nil })
    }

    /// The menu's 立即刷新 follows the same setting as 操作 › 立即刷新; the panel names the key in its tooltip.
    func refreshMenuShortcut() {
        guard let shortcut = refreshShortcut else { return }
        refreshItem?.keyEquivalent = shortcut.enabled ? shortcut.binding.key : ""; refreshItem?.keyEquivalentModifierMask = shortcut.binding.modifiers
    }

    private func refreshCarePresentation() {
        refreshMenuShortcut()
        let policy = currentPolicy()
        let linkOn = policy?.monitorsLinkSpeeds ?? false
        linkItem?.state = linkOn ? .on : .off
        showsClock = policy?.showsMenuBarClock ?? true; showsAir = policy?.showsMenuBarAir ?? false
        showsMini = policy?.showsMenuBarMini ?? true
        showsPower = policy?.showsMenuBarPower ?? true; powerItem?.state = showsPower ? .on : .off
        clockItem?.state = showsClock ? .on : .off; airItem?.state = showsAir ? .on : .off; miniItem?.state = showsMini ? .on : .off
        dockItem?.state = (policy?.showsDockIcon ?? true) ? .on : .off
        renderStatus()
        if let care = automaticCare {
            autoItem?.state = care.budgetOn ? .on : .off
            careStatusItem?.title = care.status
            return
        }
        let budget = currentPolicy()?.memoryBudgetBytes
        let text = budget.map { String(localized: "内存预算 \(MetricFormat.gib($0)) · 超预算自动处理已开启") } ?? String(localized: "超预算自动处理已关闭")
        autoItem?.state = budget == nil ? .off : .on
        careStatusItem?.title = text
    }

    /// The guide's card: the panel is open afterwards, whatever it was before.
    func openPanel() { if !popover.isShown { togglePanelFromKeyboard() } }

    /// Left click: the panel. Right click or ⌃ click: the menu with the switches.
    @objc private func statusClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true { showMenu() } else { togglePanel() }
    }
    private func showMenu() {
        if popover.isShown { popover.performClose(nil) }
        guard let item = statusItem else { return }
        item.menu = menu; item.button?.performClick(nil); item.menu = nil
    }
    private func togglePanel() {
        if popover.isShown { popover.performClose(nil); return }
        guard let button = statusItem?.button else { return }
        // A mouse click on the item does not activate the app; while the guide is still waiting to be seen, this one does, so it comes up.
        if AppGuide.due, !AppGuide.offscreen { NSApp.activate(ignoringOtherApps: true) }
        panelWillOpen(); buildPanel()
        (popover.contentViewController as? NSHostingController<MenuPanel>)?.rootView = makePanel()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // ↩ and Esc reach the panel without another click.
        popover.contentViewController?.view.window?.makeKey()
    }
    func panelWillOpen() {
        panelOpen = true
        refreshCarePresentation()
        if let latest { live.snapshot = latest; live.sessions = latestSessions }
        // Whatever cannot be undone is asked about inside the panel, not with a dialog over it.
        MainActor.assumeIsolated {
            home.confirm = { [weak self] title, text, go in self?.home.question = .init(title: title, text: text, go: go) }
            home.refreshIfStale()
        }
        lastImageAt = 0
        requestSample(forceDisk: true)
    }
    func popoverDidClose(_ notification: Notification) { panelDidClose() }
    func panelDidClose() { panelOpen = false; MainActor.assumeIsolated { home.confirm = nil; home.question = nil } }

    private func startObservingSleep() {
        let center = NSWorkspace.shared.notificationCenter
        for (name, reason) in [(NSWorkspace.willSleepNotification, "sleep"), (NSWorkspace.screensDidSleepNotification, "screen")] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.setPaused(true, reason: reason) })
        }
        for (name, reason) in [(NSWorkspace.didWakeNotification, "sleep"), (NSWorkspace.screensDidWakeNotification, "screen")] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.setPaused(false, reason: reason) })
        }
        let distributed = DistributedNotificationCenter.default()
        distributedObservers.append(distributed.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.setPaused(true, reason: "lock") })
        distributedObservers.append(distributed.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in self?.setPaused(false, reason: "lock") })
        // Switches follow the policy when it changes, not on every sample.
        distributedObservers.append(distributed.addObserver(forName: CareStore.policyChanged, object: nil, queue: .main) { [weak self] _ in
            self?.refreshCarePresentation()
        })
    }

    func startTimer() {
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + .seconds(1), repeating: MetricsSampler.sampleInterval, leeway: .milliseconds(200))
        source.setEventHandler { [weak self] in self?.takeSample(forceDisk: false) }
        timer = source
        source.resume()
    }

    func requestSample(forceDisk: Bool) {
        queue.async { [weak self] in self?.takeSample(forceDisk: forceDisk) }
    }

    private func takeSample(forceDisk: Bool) {
        // Hot data (HotData): at launch, then every 30 minutes on this same tick, no timer of its own.
        if resident, Date().timeIntervalSince(lastDataRefresh) >= HotData.refreshInterval {
            lastDataRefresh = Date(); HotData.refresh()
        }
        let policy = currentPolicy()
        let linkOn = !measuring && (policy?.monitorsLinkSpeeds ?? false)
        let clockOn = policy?.showsMenuBarClock ?? true, airOn = policy?.showsMenuBarAir ?? false
        let miniOn = policy?.showsMenuBarMini ?? true, powerOn = policy?.showsMenuBarPower ?? true
        var snapshot = sampler.sample(forceDisk: forceDisk, includeLink: linkOn, linkPanelOpen: linkPanelOpen)
        if !linkOn { snapshot.link = PairLinkReading(state: "paused") }
        let sessions = measuring ? SessionSummary() : SessionSummary.read()
        // The panel reads the peer itself; the menu bar only when it draws that machine.
        let peer = !measuring && MacRole.menuBarShowsPeer(localRole: localRole, showsAir: airOn)
            ? MiniResources.read(host: localRole == "air" ? "mini" : "air") : MiniResources()
        DispatchQueue.main.async { [weak self] in
            self?.latestPeer = peer
            self?.showsClock = clockOn; self?.showsAir = airOn; self?.showsMini = miniOn; self?.showsPower = powerOn
            self?.apply(snapshot, sessions: sessions)
        }
    }

    private func renderStatus() {
        let button = statusItem?.button
        let local = MiniResources.local(latest)
        let mini = localRole == "mini" ? local : latestPeer
        let air: MiniResources? = showsAir ? (localRole == "air" ? local : latestPeer) : nil
        let now = Date()
        let values = StatusRenderer.Values(air: air, mini: mini, showsMini: showsMini, sessions: latestSessions,
                                          dark: StatusRenderer.isDark(button?.effectiveAppearance ?? NSApp.effectiveAppearance),
                                          showsClock: showsClock, power: showsPower ? latest?.power : nil, now: now)
        let uptime = ProcessInfo.processInfo.systemUptime
        if StatusJitter.draws(lastImageValues.map { values.change(from: $0) } ?? .state, elapsed: uptime - lastImageAt) {
            lastImageValues = values; lastImageAt = uptime
            let width = StatusRenderer.size(for: values).width
            if statusItem?.length != width { statusItem?.length = width }
            button?.image = StatusRenderer.image(values)
        }
        var shown: [(String, MiniResources)] = values.mini == nil ? [] : [("Mini", mini)]
        if let air { shown.insert(("Air", air), at: 0) }
        var parts: [String] = []
        for (name, resource) in shown {
            let cpu = MetricFormat.percent(resource.cpuPercent), memory = MetricFormat.percent(resource.memoryPercent), disk = MetricFormat.percent(resource.diskUsedPercent)
            let ratio = latestSessions.forHost(name.lowercased()).menuBarRatio
            parts.append("\(name)：CPU \(cpu)" + String(localized: " · 内存 ") + memory + String(localized: " · 磁盘已用 ") + "\(disk) · AI \(ratio)")
        }
        var title = parts.joined(separator: "；")
        if showsPower, let power = latest?.power { title += String(localized: "；供电 ") + "\(PowerInputFormat.volts(power)) \(PowerInputFormat.watts(power))" }
        if showsClock { title += String(localized: "；东八区 ") + StatusRenderer.clockText(now) }
        if title != lastTitle {
            lastTitle = title
            button?.toolTip = SlimText.pick("Ring: processor. Bars: memory, disk. ✦ AI sessions working / open. Right-click for the switches.\n", "圆环是处理器，两条是内存和硬盘，✦ 是 AI 会话（在跑/共）；右键是开关\n") + title
            button?.setAccessibilityValue(title)
        }
    }

    private func apply(_ snapshot: MetricsSnapshot, sessions: SessionSummary) {
        latest = snapshot
        latestSessions = sessions
        // A quit that waits for the handling in progress must not start another one.
        if !quitAfterCare && !terminationDeferred { automaticCare?.sample(snapshot) }
        renderStatus()
        // The window and the panel follow the same readings, only while one of them can be seen.
        if panelOpen || homeWindow?.onScreen == true { live.snapshot = snapshot; live.sessions = sessions }
        if !didReportReady, snapshot.cpuPercent != nil {
            didReportReady = true
            if measuring { drawFirstScreen(snapshot, sessions: sessions) }
            MainActor.assumeIsolated { LaneSignal.ready("menubar") }
            if let benchmark {
                let data: [String: Any] = ["ready_ms": (ProcessInfo.processInfo.systemUptime - launchTime) * 1000,
                                          "pid": ProcessInfo.processInfo.processIdentifier]
                if let bytes = try? JSONSerialization.data(withJSONObject: data, options: .sortedKeys) {
                    try? bytes.write(to: URL(fileURLWithPath: benchmark), options: .atomic)
                }
            }
        }
    }

    /// The measured copy has no status item or popover to draw into: render the status picture and lay out and draw the
    /// complete panel with the first full reading, so "ready" covers the work a person waits for.
    private func drawFirstScreen(_ snapshot: MetricsSnapshot, sessions: SessionSummary) {
        live.snapshot = snapshot; live.sessions = sessions
        if let values = lastImageValues { _ = StatusRenderer.image(values).tiffRepresentation }
        MainActor.assumeIsolated { _ = Offscreen.bitmap(Offscreen.host(makePanel())) }
    }

    func menuWillOpen(_ menu: NSMenu) { refreshCarePresentation() }
    @objc private func toggleMenuBarClock() {
        try? CareStore().setMenuBarClock(!showsClock)
        refreshCarePresentation()
    }
    @objc private func toggleDockIcon() {
        let store = CareStore()
        try? store.setDockIcon(!((try? store.policy().showsDockIcon) ?? true))
        refreshCarePresentation(); DockPresence.shared.update()
    }
    @objc private func toggleMenuBarAir() {
        try? CareStore().setMenuBarAir(!showsAir)
        refreshCarePresentation(); requestSample(forceDisk: false)
    }
    @objc private func toggleMenuBarPower() {
        try? CareStore().setMenuBarPower(!showsPower)
        refreshCarePresentation(); requestSample(forceDisk: false)
    }
    @objc private func toggleMenuBarMini() {
        try? CareStore().setMenuBarMini(!showsMini)
        refreshCarePresentation(); requestSample(forceDisk: false)
    }
    @objc private func toggleLinkSpeeds() {
        let store = CareStore()
        if let enabled = try? store.policy().monitorsLinkSpeeds { try? store.setLinkSpeedsEnabled(!enabled) }
        refreshCarePresentation(); requestSample(forceDisk: false)
    }

    func setPaused(_ paused: Bool, reason: String) {
        let wasRunning = samplingState.isRunning
        samplingState.setPaused(paused, reason: reason)
        guard wasRunning != samplingState.isRunning else { return }
        if samplingState.isRunning {
            queue.async { [weak self] in self?.sampler.resetCPU() }
            automaticCare?.resumed()
            requestSample(forceDisk: true)
            startTimer()
        } else {
            automaticCare?.suspend()
            timer?.cancel()
            timer = nil
        }
    }

    @objc private func refreshNow() { lastImageAt = 0; requestSample(forceDisk: true) }
    @objc func openDiagnosis() {
        popover.performClose(nil)
        if diagnosticWindow == nil {
            let controller = DiagnosticWindowController()
            controller.didClose = { [weak self] in self?.diagnosticWindow = nil }
            diagnosticWindow = controller
        }
        diagnosticWindow?.present()
    }
    /// The same switch as the one in the settings window; the policy notification updates the check mark.
    @objc private func toggleAutomatic() {
        do { let store = CareStore(); try store.setBudgetEnabled(try store.policy().memoryBudgetBytes == nil) }
        catch {
            let text = String(localized: "设置未保存：") + ((error as? ResourceActionError)?.message ?? error.localizedDescription)
            careStatusItem?.title = text
        }
    }
    @objc func openSettings() { popover.performClose(nil); AppLifecycleUI.openStandardSettings() }
    @objc private func checkUpdates() {
        popover.performClose(nil); AppLifecycleUI.shared.checkForUpdates()
        queue.async { [weak self] in self?.lastDataRefresh = Date(); HotData.refresh() }
    }
    @objc private func openActivityMonitor() {
        popover.performClose(nil)
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
    }
    @objc private func quit() { requestQuit() }
    /// Automatic handling, or a run started from the window: a quit stops it and waits for it to clean up.
    private var isHandlingCare: Bool { automaticCare?.isHandling == true || WindowCare.shared.isHandling }
    private func stopCare() { automaticCare?.suspend(); WindowCare.shared.stop() }
    /// Carries out a quit that was waiting, once nothing is being handled any more.
    private func finishDeferredQuit() {
        guard !isHandlingCare else { return }
        if terminationDeferred { NSApp.reply(toApplicationShouldTerminate: true) }
        else if reopenAfterCare {
            // The instance the button opened met this one and quit (single-instance guard). Give it a moment to be gone,
            // then open one again right before leaving.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.reopenAfterCare, !self.isHandlingCare else { return }
                self.reopenAfterCare = false; self.quitAfterCare = false
                LifecycleLanguage.relaunch()
            }
        } else if quitAfterCare { NSApp.terminate(nil) }
    }
    func requestQuit() {
        reopenAfterCare = false
        if isHandlingCare {
            quitAfterCare = true; stopCare()
            careStatusItem?.title = String(localized: "完成后台处理后退出轻仪")
        } else { NSApp.terminate(nil) }
    }

    /// Clicking the Dock icon (or opening the app again from Finder / Spotlight) opens the main window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag || homeWindow?.window?.isMiniaturized == true { openHome() }
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return terminationReply(systemQuit: event?.eventClass == AEEventClass(kCoreEventClass) && event?.eventID == AEEventID(kAEQuitApplication))
    }
    /// Only a quit event (logout, the Dock, another process) is answered later. 立即重新打开 calls `NSApp.terminate` inside a
    /// main-queue block: `.terminateLater` would nest a run loop in that block, the main queue would never run again, and
    /// the handling could not report its end. That quit is declined and carried out again once the handling has ended.
    func terminationReply(systemQuit: Bool) -> NSApplication.TerminateReply {
        guard isHandlingCare else { return .terminateNow }
        stopCare()
        careStatusItem?.title = String(localized: "完成后台处理后退出轻仪")
        if systemQuit { terminationDeferred = true; return .terminateLater }
        quitAfterCare = true; reopenAfterCare = LifecycleLanguage.needsRelaunch
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.cancel()
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        distributedObservers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
    }
}

/// Views drawn in a window that is never shown.
@MainActor enum Offscreen {
    static func host<Content: View>(_ view: Content, size: NSSize? = nil) -> NSView {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: .aqua)
        host.frame = NSRect(origin: .zero, size: size ?? host.fittingSize)
        return host
    }
    static func bitmap(_ view: NSView, settle: TimeInterval = 0) -> NSBitmapImageRep {
        let window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.appearance = NSAppearance(named: .aqua); window.contentView = view
        view.layoutSubtreeIfNeeded()
        if settle > 0 { RunLoop.main.run(until: Date().addingTimeInterval(settle)) }
        view.layoutSubtreeIfNeeded(); window.displayIfNeeded()
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        window.contentView = nil
        return bitmap
    }
}
