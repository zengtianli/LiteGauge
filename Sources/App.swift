import AppKit
import CoreText

enum StatusRenderer {
    /// 2026-10-25: Mini resources, then a second clock in UTC+8 sized like the system menu-bar clock
    /// ("Mon Oct 26 9:44 AM"); routes stay in the panel. 2026-10-26: Air group and clock are policy switches.
    static let resourceWidth: CGFloat = 56
    private static let clockTagFont = NSFont.systemFont(ofSize: 9, weight: .medium)
    private static let clockFont = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
    static let clockTag = "UTC+8"
    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "EEE MMM d h:mm a"
        return formatter
    }()
    static func clockText(_ date: Date) -> String { clockFormatter.string(from: date) }
    private static func textWidth(_ text: String, _ font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }
    private static let clockTagWidth = textWidth(clockTag, clockTagFont)
    /// Fixed width: the widest weekday × month with two-digit day and hour, so the item never jumps.
    static let clockWidth: CGFloat = {
        var widest: CGFloat = 0
        for day in clockFormatter.shortWeekdaySymbols {
            for month in clockFormatter.shortMonthSymbols {
                let sample: String = "\(day) \(month) 28 12:44 PM"
                widest = max(widest, textWidth(sample, clockFont))
            }
        }
        return clockTagWidth + 4 + widest + 2
    }()
    /// Default layout (Mini + clock); the live width follows the switches through size(for:).
    static let size = NSSize(width: resourceWidth + 4 + clockWidth, height: 18)
    static func size(for values: Values) -> NSSize {
        // Shown blocks left to right (Air, Mini, DC input, clock), 4 pt apart.
        var widths = [values.air, values.mini].compactMap { $0 }.map { _ in resourceWidth }
        if values.power != nil { widths.append(powerWidth) }
        if values.clock != nil { widths.append(clockWidth) }
        return NSSize(width: widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * 4, height: 18)
    }
    /// 2026-12-13 DC input block: 5.5 pt "DC 31W" over 9 pt "12.49V", same rows as a resource group.
    static let powerWidth: CGFloat = 32
    struct Power: Equatable {
        let voltsText: String
        let wattsText: String
        let level: MetricLevel?
        let voltPoints: Int?
        let wattPoints: Int?
        init(_ reading: PowerInputReading) {
            voltsText = PowerInputFormat.volts(reading)
            wattsText = "DC " + PowerInputFormat.watts(reading)
            level = reading.level
            voltPoints = StatusJitter.points(reading.volts, scale: 100)
            wattPoints = StatusJitter.points(reading.watts)
        }
        func change(from shown: Power) -> StatusChange {
            level != shown.level ? .state : .most([.number(shown.voltPoints, voltPoints), .number(shown.wattPoints, wattPoints)])
        }
    }
    private static let labelFont = NSFont.systemFont(ofSize: 5.5, weight: .medium)
    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)

    /// Only visible changes produce another bitmap: rounded text, half-point fills, levels, ratio and appearance.
    struct Group: Equatable {
        let cpuText: String
        let cpuPoints: Int?
        let memorySteps: Int?
        let diskSteps: Int?
        let cpuLevel: MetricLevel?
        let memoryLevel: MetricLevel?
        let diskLevel: MetricLevel?
        let ratio: String
        init(resources: MiniResources, sessions: SessionSummary) {
            cpuText = MetricFormat.percent(resources.cpuPercent)
            cpuPoints = StatusJitter.points(resources.cpuPercent)
            func steps(_ percent: Double?) -> Int? {
                guard let percent, percent.isFinite else { return nil }
                return Int((13 * min(100, max(0, percent)) * 2 / 100).rounded())
            }
            memorySteps = steps(resources.memoryPercent)
            diskSteps = steps(resources.diskUsedPercent)
            cpuLevel = resources.cpuLevel
            memoryLevel = resources.memoryLevel
            diskLevel = resources.diskLevel
            ratio = sessions.menuBarRatio
        }
        func change(from shown: Group) -> StatusChange {
            guard cpuLevel == shown.cpuLevel, memoryLevel == shown.memoryLevel, diskLevel == shown.diskLevel,
                  ratio == shown.ratio else { return .state }
            return .most([.number(shown.cpuPoints, cpuPoints), .bar(shown.memorySteps, memorySteps), .bar(shown.diskSteps, diskSteps)])
        }
    }
    struct Values: Equatable {
        let air: Group?
        let mini: Group?
        let clock: String?
        let power: Power?
        let dark: Bool
        var ratio: String { mini?.ratio ?? air?.ratio ?? "—" }
        /// air nil = Air group hidden; showsMini false = Mini group hidden; showsClock false = no clock.
        /// With everything switched off the Mini group stays, so the status item never disappears.
        init(air: MiniResources? = nil, mini: MiniResources, showsMini: Bool = true, sessions: SessionSummary, dark: Bool,
             showsClock: Bool = true, power: PowerInputReading? = nil, now: Date = Date()) {
            self.air = air.map { Group(resources: $0, sessions: sessions.forHost("air")) }
            self.power = power.map(Power.init)
            let keepMini = showsMini || (air == nil && !showsClock && power == nil)
            self.mini = keepMini ? Group(resources: mini, sessions: sessions.forHost("mini")) : nil
            clock = showsClock ? StatusRenderer.clockText(now) : nil
            self.dark = dark
        }
        /// Compared with the picture that is up, not with the previous sample, so a slow drift still gets drawn.
        func change(from shown: Values) -> StatusChange {
            guard dark == shown.dark, clock == shown.clock else { return .state }
            func part<T>(_ now: T?, _ old: T?, _ change: (T, T) -> StatusChange) -> StatusChange {
                guard let now, let old else { return now == nil && old == nil ? .same : .state }
                return change(now, old)
            }
            return .most([part(air, shown.air) { $0.change(from: $1) }, part(mini, shown.mini) { $0.change(from: $1) },
                          part(power, shown.power) { $0.change(from: $1) }])
        }
        /// Explicit one-machine fixture helper; production reads the Mini slot above.
        init(snapshot: MetricsSnapshot?, sessions: SessionSummary, dark: Bool, now: Date = Date()) {
            self.init(mini: .local(snapshot), sessions: SessionSummary(hosts: ["mini": sessions]), dark: dark, now: now)
        }
    }

    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static func color(_ level: MetricLevel?, dark: Bool, fill: Bool = false) -> NSColor {
        let rgb: UInt32
        switch (level, dark, fill) {
        case (.normal?, false, false): rgb = 0x0b7541
        case (.normal?, false, true): rgb = 0x22af6c
        case (.warning?, false, false): rgb = 0x906009
        case (.warning?, false, true): rgb = 0xd6a328
        case (.critical?, false, false): rgb = 0xbc3934
        case (.critical?, false, true): rgb = 0xe05249
        case (.normal?, true, _): rgb = 0x54d995
        case (.warning?, true, _): rgb = 0xf1c451
        case (.critical?, true, _): rgb = 0xff7a70
        case (nil, true, _): rgb = 0xa1abb9
        case (nil, false, _): rgb = fill ? 0x8b939e : 0x626d7b
        }
        return NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                       green: CGFloat((rgb >> 8) & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    // Prepared colour bitmap: menu-bar replicas reuse it without invoking a drawing handler.
    static func image(_ values: Values) -> NSImage {
        let size = size(for: values)
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: 36,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = size
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
        // NSGraphicsContext already applies bitmap.size's 2× backing scale.
        draw(values, in: context)
        let image = NSImage(size: size)
        image.addRepresentation(bitmap)
        image.isTemplate = false
        return image
    }

    static func image(snapshot: MetricsSnapshot?, sessions: SessionSummary, dark: Bool = false) -> NSImage {
        image(Values(snapshot: snapshot, sessions: sessions, dark: dark))
    }

    static func draw(_ values: Values, in context: CGContext) {
        let neutral = values.dark ? NSColor(white: 0.96, alpha: 1) : NSColor(white: 0.12, alpha: 1)
        func centeredLine(_ line: CTLine, baseline: CGFloat, center: CGFloat, width availableWidth: CGFloat) {
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            context.saveGState()
            let scale = min(1, availableWidth / max(1, width))
            context.translateBy(x: center - width * scale / 2, y: baseline)
            context.scaleBy(x: scale, y: 1)
            context.textPosition = .zero
            CTLineDraw(line, context)
            context.restoreGState()
        }
        func centeredText(_ text: String, font: NSFont, baseline: CGFloat, center: CGFloat,
                          width availableWidth: CGFloat, color: NSColor) {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: color]))
            centeredLine(line, baseline: baseline, center: center, width: availableWidth)
        }
        func bar(_ steps: Int?, x: CGFloat, level: MetricLevel?) {
            let tint = color(level, dark: values.dark, fill: true)
            let outline = CGRect(x: x + 0.5, y: 1.5, width: 5, height: 15)
            let shape = CGPath(roundedRect: outline, cornerWidth: 1.5, cornerHeight: 1.5, transform: nil)
            context.setFillColor(tint.withAlphaComponent(0.09).cgColor)
            context.addPath(shape); context.fillPath()
            context.setStrokeColor(tint.withAlphaComponent(0.52).cgColor)
            context.setLineWidth(0.8)
            context.addPath(shape); context.strokePath()
            if let steps, steps > 0 {
                let fill = CGRect(x: x + 1.5, y: 2.5, width: 3, height: CGFloat(steps) / 2)
                context.setFillColor(tint.cgColor)
                context.addPath(CGPath(roundedRect: fill, cornerWidth: 0.55, cornerHeight: 0.55, transform: nil))
                context.fillPath()
            } else if steps == nil {
                context.setStrokeColor(tint.cgColor)
                context.move(to: CGPoint(x: x + 1.5, y: 9))
                context.addLine(to: CGPoint(x: x + 4.5, y: 9)); context.strokePath()
            }
        }
        func group(_ value: Group, name: String, x: CGFloat) {
            context.saveGState(); context.translateBy(x: x, y: 0)
            centeredText(name, font: labelFont, baseline: 11.8, center: 10.5, width: 21, color: neutral)
            centeredText(value.cpuText, font: valueFont, baseline: 1.5, center: 10.5, width: 21,
                         color: color(value.cpuLevel, dark: values.dark))
            bar(value.memorySteps, x: 23, level: value.memoryLevel)
            bar(value.diskSteps, x: 31, level: value.diskLevel)
            centeredText("AI", font: labelFont, baseline: 11.8, center: 46.7, width: 17.5, color: neutral)
            centeredText(value.ratio, font: valueFont, baseline: 1.5, center: 46.7, width: 17.5, color: neutral)
            context.restoreGState()
        }
        // Groups left to right (Air, then Mini), 4 pt apart with a hairline; the clock follows the last one.
        var x: CGFloat = 0
        let shown = [(values.air, "Air"), (values.mini, "Mini")].compactMap { g, name in g.map { ($0, name) } }
        func divider(at x: CGFloat) {
            context.setFillColor(neutral.withAlphaComponent(0.22).cgColor)
            context.fill(CGRect(x: x - 2.5, y: 3, width: 0.5, height: 12))
        }
        for (index, item) in shown.enumerated() {
            if index > 0 { divider(at: x) }
            group(item.0, name: item.1, x: x)
            x += resourceWidth + 4
        }
        if let power = values.power {
            if !shown.isEmpty { divider(at: x) }
            let center = x + powerWidth / 2
            centeredText(power.wattsText, font: labelFont, baseline: 11.8, center: center, width: powerWidth, color: neutral)
            centeredText(power.voltsText, font: valueFont, baseline: 1.5, center: center, width: powerWidth,
                         color: color(power.level, dark: values.dark))
            x += powerWidth + 4
        }
        guard let clock = values.clock else { return }
        if !shown.isEmpty || values.power != nil { divider(at: x) }
        let clockX = x
        centeredText(clockTag, font: clockTagFont, baseline: 5.5, center: clockX + clockTagWidth / 2,
                     width: clockTagWidth, color: neutral.withAlphaComponent(0.6))
        let timeLeft = clockX + clockTagWidth + 4
        let timeWidth = min(textWidth(clock, clockFont), clockX + clockWidth - timeLeft)
        centeredText(clock, font: clockFont, baseline: 4.5, center: timeLeft + timeWidth / 2,
                     width: timeWidth, color: neutral)
    }
}

/// Observe the status button's own appearance (including a menu bar on a different display), without another timer.
private final class StatusAppearanceObserver: NSView {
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
    private let menu = NSMenu()
    private let queue = DispatchQueue(label: "cyou.tianli.litegauge.sampler", qos: .utility)
    private let sampler = MetricsSampler()
    fileprivate var timer: DispatchSourceTimer?
    fileprivate var latest: MetricsSnapshot?
    private var observers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var samplingState = SamplingState()
    private let benchmark: String?
    private let launchTime = ProcessInfo.processInfo.systemUptime
    private var didReportReady = false
    private var linkPanelOpen = false // Access only on the sampler queue.
    private var menuOpen = false {
        didSet { queue.async { [weak self, menuOpen] in self?.linkPanelOpen = menuOpen } }
    }
    fileprivate var lastTitle = ""
    private var latestSessions = SessionSummary()
    private var latestPeer = MiniResources()
    private let localRole = MacRole.local()
    private var lastImageValues: StatusRenderer.Values?
    /// Uptime of the picture that is up; 0 lets the next sample draw its numbers at once (panel opened, 立即刷新).
    private var lastImageAt: TimeInterval = 0
    private var appearanceObserver: StatusAppearanceObserver?
    private let summary = GaugePanelView(frame: NSRect(origin: .zero, size: GaugePanelView.size))
    private let popover = NSPopover()
    private var diagnosticWindow: DiagnosticWindowController?
    private var automaticCare: AutomaticCareController?
    private var terminationDeferred = false
    private var careStatusItem: NSMenuItem?
    private var autoItem: NSMenuItem?
    private var linkItem: NSMenuItem?
    private var clockItem: NSMenuItem?
    private var airItem: NSMenuItem?
    private var dockItem: NSMenuItem?
    private var refreshShortcut: AppShortcuts?
    private var refreshItem: NSMenuItem?
    private var lastDataRefresh = Date.distantPast   // touched on the sampler queue only
    private var showsClock = true
    private var showsAir = false
    private var showsMini = true
    private var showsPower = true
    private var miniItem: NSMenuItem?
    private var powerItem: NSMenuItem?
    private var careSettings: CareSettings?
    private var quitAfterCare = false
    /// The waiting quit came from the settings window's 立即重新打开, so the app has to be open again afterwards.
    private var reopenAfterCare = false
    /// The last minute of DC input, kept on disk for after a power cut. Touched on the sampler queue only.
    private var blackBox: PowerBlackBox?
    private var powerWindow: PowerDiagnosisWindowController?
    private var slimWindow: SlimWindowController?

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
            MainMenu.install(quit: #selector(quit), diagnose: #selector(openDiagnosis), slim: #selector(openSlim), target: self)
            // The settings window, the portable configuration and following `litegauge config …` (ProductLifecycle.swift).
            let side = ProductLifecycle.installApp(isHandling: { [weak self] in self?.isHandlingCare == true })
            careSettings = side.settings
            // 立即刷新 in the 操作 menu, with the shortcut the settings row and `litegauge shortcuts` set (⌘R by default).
            RefreshShortcut.perform = { [weak self] in self?.refreshNow() }
            refreshShortcut = side.shortcut; side.shortcut.installMenu()
            DockPresence.shared.start()
        }
        if !measuring { statusItem = NSStatusBar.system.statusItem(withLength: StatusRenderer.size.width) }
        if let button = statusItem?.button {
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
            button.setAccessibilityLabel(String(localized: "轻仪：Mini 的 CPU、内存、磁盘、AI 会话与东八区时间"))
            let observer = StatusAppearanceObserver(frame: button.bounds)
            observer.autoresizingMask = [.width, .height]
            observer.changed = { [weak self] in self?.renderStatus() }
            button.addSubview(observer); appearanceObserver = observer
        }
        renderStatus()
        buildMenu()
        statusItem?.button?.target = self
        statusItem?.button?.action = #selector(togglePanel)
        if resident {
            let care = AutomaticCareController()
            care.changed = { [weak self, weak care] text in
                self?.careStatusItem?.title = text
                self?.autoItem?.state = care?.budgetOn == true ? .on : .off
                self?.summary.setCare(text: text, enabled: care?.budgetOn == true)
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
            queue.async { [weak self] in
                PowerJournalStore().recordLaunch()
                self?.blackBox = PowerBlackBox()
            }
            refreshPowerDiagnosis()
            // ⌃⌥L opens or closes the panel from anywhere (本人 2026-12-13：“加一个菜单栏打开的快捷键，我不用鼠标过去点击”).
            // The shared row in Settings records another chord or clears it.
            MenuBarHotKey.install(default: "⌃⌥L", defaults: ProductLifecycle.defaults()) { [weak self] in self?.togglePanelFromKeyboard() }
            // No window of its own: a background launch (login, after an install) waits until LiteGauge is brought to the front.
            AppGuide.content = FirstRun.guide
            AppGuide.showOnFirstLaunch(over: nil)
        }
        requestSample(forceDisk: true)
        startTimer()
    }

    private func togglePanelFromKeyboard() {
        if !popover.isShown { NSApp.activate(ignoringOtherApps: true) }
        togglePanel()
    }

    /// Reads wtmp, the journal, PowerLog and panic reports off the main thread; the panel and the window show the result.
    private func refreshPowerDiagnosis() {
        queue.async { [weak self] in
            let diagnosis = PowerDiagnostics.read()
            DispatchQueue.main.async {
                self?.summary.setPower(diagnosis: diagnosis)
                self?.powerWindow?.show(diagnosis)
            }
        }
    }

    /// 精简: what to uninstall, quit and clear.
    @objc func openSlim() {
        if popover.isShown { popover.performClose(nil) }
        if slimWindow == nil {
            let window = SlimWindowController()
            window.closed = { DockPresence.shared.update() }
            slimWindow = window
        }
        slimWindow?.present()
        DockPresence.shared.update()
    }
    @objc private func openPowerDiagnosis() {
        if popover.isShown { popover.performClose(nil) }
        if powerWindow == nil {
            let window = PowerDiagnosisWindowController()
            window.refreshRequested = { [weak self] in self?.refreshPowerDiagnosis() }
            window.closed = { DockPresence.shared.update() }
            powerWindow = window
        }
        powerWindow?.present()
        DockPresence.shared.update()
    }

    private func buildMenu() {
        menu.removeAllItems()
        menu.delegate = self
        let refresh = NSMenuItem(title: String(localized: "立即刷新"), action: #selector(refreshNow), keyEquivalent: "r")
        refresh.target = self; refreshItem = refresh
        menu.addItem(refresh)
        let diagnose = NSMenuItem(title: String(localized: "资源建议与自动处理…"), action: #selector(openDiagnosis), keyEquivalent: "")
        diagnose.target = self
        let slim = NSMenuItem(title: SlimText.pick("Slim Down…", "精简…"), action: #selector(openSlim), keyEquivalent: "")
        slim.target = self; menu.addItem(slim)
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
        let powerCuts = NSMenuItem(title: String(localized: "断电诊断…"), action: #selector(openPowerDiagnosis), keyEquivalent: "")
        powerCuts.target = self; menu.addItem(powerCuts)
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
        summary.wire(menu.items)
        summary.dismiss = { [weak self] in self?.popover.performClose(nil) }
        summary.sessions.didOpen = { [weak self] in self?.popover.performClose(nil) }
        let controller = NSViewController(); controller.view = summary
        popover.contentViewController = controller; popover.contentSize = GaugePanelView.size
        popover.behavior = .transient; popover.delegate = self
        refreshCarePresentation()
    }

    /// The panel's 立即刷新 follows the same setting as 操作 › 立即刷新: its key, its tooltip and the footer.
    private func refreshPanelShortcut() {
        guard let shortcut = refreshShortcut else { return }
        let key = shortcut.enabled ? shortcut.binding.key : ""
        refreshItem?.keyEquivalent = key; refreshItem?.keyEquivalentModifierMask = shortcut.binding.modifiers
        summary.setRefreshShortcut(key: key, modifiers: shortcut.binding.modifiers, combo: shortcut.enabled ? shortcut.comboText : nil)
    }

    private func refreshCarePresentation() {
        refreshPanelShortcut()
        let policy = currentPolicy()
        let linkOn = policy?.monitorsLinkSpeeds ?? false
        linkItem?.state = linkOn ? .on : .off; summary.setLinkEnabled(linkOn)
        showsClock = policy?.showsMenuBarClock ?? true; showsAir = policy?.showsMenuBarAir ?? false
        showsMini = policy?.showsMenuBarMini ?? true
        showsPower = policy?.showsMenuBarPower ?? true; powerItem?.state = showsPower ? .on : .off
        clockItem?.state = showsClock ? .on : .off; airItem?.state = showsAir ? .on : .off; miniItem?.state = showsMini ? .on : .off
        dockItem?.state = (policy?.showsDockIcon ?? true) ? .on : .off
        summary.setMenuBar(clock: showsClock, air: showsAir, mini: showsMini)
        renderStatus()
        if let care = automaticCare {
            autoItem?.state = care.budgetOn ? .on : .off
            careStatusItem?.title = care.status; summary.setCare(text: care.status, enabled: care.budgetOn)
            return
        }
        let budget = currentPolicy()?.memoryBudgetBytes
        let text = budget.map { String(localized: "内存预算 \(MetricFormat.gib($0)) · 超预算自动处理已开启") } ?? String(localized: "超预算自动处理已关闭")
        autoItem?.state = budget == nil ? .off : .on
        careStatusItem?.title = text; summary.setCare(text: text, enabled: budget != nil)
    }

    /// Snapshot and capture use this same full content without launching or showing any UI.
    func preparePanelForSnapshot() -> GaugePanelView { buildMenu(); summary.updateSessions(); return summary }

    /// The guide's card: the panel is open afterwards, whatever it was before.
    func openPanel() { if !popover.isShown { togglePanelFromKeyboard() } }

    @objc private func togglePanel() {
        if popover.isShown { popover.performClose(nil); return }
        guard let button = statusItem.button else { return }
        // A mouse click on the item does not activate the app; while the guide is still waiting to be seen, this one does, so it comes up.
        if AppGuide.due, !AppGuide.offscreen { NSApp.activate(ignoringOtherApps: true) }
        menuWillOpen(menu)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        summary.window?.makeFirstResponder(summary.buttons[String(localized: "立即刷新")])
    }
    func popoverDidClose(_ notification: Notification) { menuDidClose(menu) }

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
        // Switches follow the policy when it changes, not on every sample; opening the panel reads it once.
        distributedObservers.append(distributed.addObserver(forName: CareStore.policyChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.menuOpen else { return }
            self.refreshCarePresentation()
        })
    }

    private func startTimer() {
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + .seconds(1), repeating: MetricsSampler.sampleInterval, leeway: .milliseconds(200))
        source.setEventHandler { [weak self] in self?.takeSample(forceDisk: false) }
        timer = source
        source.resume()
    }

    private func requestSample(forceDisk: Bool) {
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
        blackBox?.record(snapshot.power)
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
        let title = shown.map { name, resource in
            name + "：CPU " + MetricFormat.percent(resource.cpuPercent)
                + String(localized: " · 内存 ") + MetricFormat.percent(resource.memoryPercent)
                + String(localized: " · 磁盘已用 ") + MetricFormat.percent(resource.diskUsedPercent)
                + " · AI " + latestSessions.forHost(name.lowercased()).menuBarRatio
        }.joined(separator: "；") + (values.power.map { String(localized: "；供电 ") + "\($0.voltsText) \($0.wattsText.dropFirst(3))" } ?? "")
            + (showsClock ? String(localized: "；东八区 ") + StatusRenderer.clockText(now) : "")
        if title != lastTitle {
            lastTitle = title
            button?.toolTip = String(localized: "Mini：CPU、内存条、磁盘条、AI 工作主会话/全部主会话；右侧为东八区时间\n") + title
            button?.setAccessibilityValue(title)
        }
    }

    private func apply(_ snapshot: MetricsSnapshot, sessions: SessionSummary) {
        latest = snapshot
        latestSessions = sessions
        // A quit that waits for the handling in progress must not start another one.
        if !quitAfterCare && !terminationDeferred { automaticCare?.sample(snapshot) }
        renderStatus()
        // The refresh shortcut is not part of the policy: `litegauge shortcuts` can change it while the panel is open.
        if menuOpen { summary.update(snapshot); summary.sessions.update(sessions); refreshPanelShortcut() }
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
        summary.update(snapshot, peer: MiniResources()); summary.sessions.update(sessions)
        summary.layoutSubtreeIfNeeded()
        if let values = lastImageValues { _ = StatusRenderer.image(values).tiffRepresentation }
        if let bitmap = summary.bitmapImageRepForCachingDisplay(in: summary.bounds) { summary.cacheDisplay(in: summary.bounds, to: bitmap) }
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuOpen = true
        refreshCarePresentation()
        if let latest { summary.update(latest) }
        summary.updateSessions()
        if GaugePanelView.showsPower { refreshPowerDiagnosis() }
        lastImageAt = 0
        requestSample(forceDisk: true)
    }

    func menuDidClose(_ menu: NSMenu) { menuOpen = false }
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

    private func setPaused(_ paused: Bool, reason: String) {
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
            careStatusItem?.title = text; summary.setCare(text: text, enabled: autoItem?.state == .on)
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

    /// Clicking the Dock icon (or opening the app again from Finder / Spotlight) shows the detail panel under the menu-bar item.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag, !popover.isShown { togglePanel() }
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

/// Transparent resource section; the one popover material belongs to GaugePanelView.
final class SummaryView: NSView {
    static let size = NSSize(width: 320, height: 145)
    private(set) var snapshot: MetricsSnapshot?
    private(set) var mini = MiniResources()
    var localRole = MacRole.local()
    override var isFlipped: Bool { true }
    func update(_ snapshot: MetricsSnapshot, mini peer: MiniResources? = nil) {
        if let peer { mini = peer }
        self.snapshot = snapshot; needsDisplay = true
        setAccessibilityElement(true); setAccessibilityRole(.staticText)
        var text = ["CPU \(MetricFormat.percent(snapshot.cpuPercent))"]
        if let m = snapshot.memory { text.append(String(localized: "内存 \(MetricFormat.gib(m.usedBytes)) / \(MetricFormat.gib(m.totalBytes))，压力\(m.pressure)，交换 \(m.swapUsedBytes.map(MetricFormat.gib) ?? "不可用")")) }
        if let d = snapshot.disk { text.append(String(localized: "磁盘剩余 \(MetricFormat.gb(d.availableBytes))，总容量 \(MetricFormat.gb(d.totalBytes))")) }
        setAccessibilityLabel((localRole == "air" ? "Air" : "Mini") + "：" + text.joined(separator: "，")
            + "；" + mini.lines(name: localRole == "air" ? "Mini" : "Air").joined(separator: "，"))
    }
    func updateMini(_ value: MiniResources) {
        mini = value; needsDisplay = true
        if let snapshot { update(snapshot) }
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        func text(_ s: String, x: CGFloat, y: CGFloat, width: CGFloat, size: CGFloat = 12,
                  weight: NSFont.Weight = .regular, color: NSColor = .labelColor, align: NSTextAlignment = .left) {
            let paragraph = NSMutableParagraphStyle(); paragraph.alignment = align; paragraph.lineBreakMode = .byTruncatingTail
            (s as NSString).draw(in: NSRect(x: x, y: y, width: width, height: 18), withAttributes: [
                .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: paragraph])
        }
        text("Air" + (localRole == "air" ? String(localized: " · 本机") : ""), x: 0, y: 0, width: 148, size: 10, weight: .semibold, color: .secondaryLabelColor)
        text("Mini" + (localRole == "mini" ? String(localized: " · 本机") : ""), x: 172, y: 0, width: 148, size: 10, weight: .semibold, color: .secondaryLabelColor)
        NSColor.separatorColor.setFill(); NSRect(x: 159, y: 1, width: 1, height: 140).fill()
        let dark = StatusRenderer.isDark(effectiveAppearance)
        func column(x: CGFloat, cpu: Double?, cpuLevel: MetricLevel?, used: UInt64?, total: UInt64?, pressure: String,
                    swap: UInt64?, memoryLevel: MetricLevel?, free: UInt64?, diskTotal: UInt64?, diskLevel: MetricLevel?, note: String) {
            func line(_ s: String, y: CGFloat, level: MetricLevel? = nil, detail: Bool = false) {
                text(s, x: x, y: y, width: 148, size: detail ? 9 : 11, weight: detail ? .regular : .medium,
                     color: detail ? .secondaryLabelColor : StatusRenderer.color(level, dark: dark))
            }
            line("CPU  " + MetricFormat.percent(cpu), y: 23, level: cpuLevel)
            func gib(_ bytes: UInt64?) -> String { bytes.map { String(format: "%.1f", Double($0) / 1_073_741_824) } ?? "—" }
            line(String(localized: "内存  \(gib(used)) / \(gib(total)) GiB"), y: 49, level: memoryLevel)
            line(String(localized: "压力\(pressure) · 交换 \(gib(swap)) GiB"), y: 68, detail: true)
            line(String(localized: "磁盘剩余 ") + (free.map(MetricFormat.gb) ?? "—"), y: 91, level: diskLevel)
            line(String(localized: "总容量 ") + (diskTotal.map(MetricFormat.gb) ?? "—"), y: 110, detail: true)
            line(note, y: 130, detail: true)
        }
        let local = MiniResources.local(snapshot)
        for (role, x) in [("air", CGFloat(0)), ("mini", CGFloat(172))] {
            let value = role == localRole ? local : mini
            column(x: x, cpu: value.cpuPercent, cpuLevel: value.cpuLevel, used: value.memoryUsedBytes, total: value.memoryTotalBytes,
                   pressure: value.pressure.label, swap: value.swapUsedBytes, memoryLevel: value.memoryLevel, free: value.diskFreeBytes,
                   diskTotal: value.diskTotalBytes, diskLevel: value.diskLevel,
                   note: role == localRole ? (snapshot?.errors.isEmpty == false ? snapshot!.errors.joined(separator: " · ") : String(localized: "CPU / 内存 2秒 · 磁盘 60秒")) : value.statusText)
        }
    }
}

func renderSnapshot(to path: String) throws {
    let sampler = MetricsSampler(), linkOn = (try? CareStore().policy().monitorsLinkSpeeds) ?? false
    _ = sampler.sample(includeLink: linkOn); Thread.sleep(forTimeInterval: 1)
    let delegate = AppDelegate(benchmark: nil)
    let panel = delegate.preparePanelForSnapshot()
    panel.update(sampler.sample(includeLink: linkOn)); panel.updateSessions()
    if GaugePanelView.showsPower { panel.setPower(diagnosis: PowerDiagnostics.read()) }
    try PanelSnapshotRenderer.save(panel, to: URL(fileURLWithPath: path))
}

private final class PanelActionProbe: NSObject {
    var calls = 0
    @objc func receive(_ sender: Any?) { calls += 1 }
}

// In-process UI self-test: the real menu, panel and indicator are built offscreen and their action
// code paths are called directly. No status item, visible window, focus change or synthesized input.
extension AppDelegate {
    func runUISelfTest(outDir: URL) -> Bool {
        var checks: [String: Bool] = [:]
        func wait(_ seconds: Double, until done: () -> Bool) -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            return done()
        }
        func png(_ view: NSView, _ name: String) -> Int {
            let rep: NSBitmapImageRep
            if let panel = view as? GaugePanelView {
                rep = PanelSnapshotRenderer.bitmap(panel, appearance: panel.appearance?.name ?? .aqua)
            } else {
                rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: rep)
            }
            try? rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent(name))
            var ink = 0
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) { for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
                if let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.1 { ink += 1 } } }
            return ink
        }
        summary.appearance = NSAppearance(named: .aqua)
        buildMenu()
        let items = menu.items
        let refresh = items.first { $0.title == String(localized: "立即刷新") }, quit = items.first { $0.title == String(localized: "退出轻仪") }
        let activity = items.first { $0.title == String(localized: "打开活动监视器…") }
        let diagnose = items.first { $0.title == String(localized: "资源建议与自动处理…") }
        let auto = items.first { $0.title == String(localized: "内存超预算时自动处理") }
        checks["menu_structure"] = items.count >= 7 && popover.contentViewController?.view === summary && items.last === quit
            && ["立即刷新", String(localized: "退出轻仪"), String(localized: "打开活动监视器…"), String(localized: "资源建议与自动处理…")].allSatisfy { title in items.filter { $0.title == title }.count == 1 }
        checks["shortcuts_cmd_r_q"] = refresh?.keyEquivalent == "r" && quit?.keyEquivalent == "q"
            && refresh?.keyEquivalentModifierMask == .command && quit?.keyEquivalentModifierMask == .command
        let shortcutSuite = ProductLifecycle.isolatedSuitePrefix + "panel-" + UUID().uuidString
        if let preferences = UserDefaults(suiteName: shortcutSuite), let button = summary.buttons[String(localized: "立即刷新")],
           let footer = summary.buttons[String(localized: "刷新")] {
            let shortcut = RefreshShortcut.make(defaults: preferences)
            refreshShortcut = shortcut
            shortcut.setEnabled(false); refreshPanelShortcut()
            checks["panel_refresh_shortcut_off"] = refresh?.keyEquivalent == "" && button.keyEquivalent == ""
                && button.toolTip?.contains("⌘") == false && !footer.title.contains("⌘")
            try? shortcut.setBinding(.init(key: "r", modifiers: [.command, .shift]), enable: true); refreshPanelShortcut()
            checks["panel_refresh_shortcut_rebound"] = button.keyEquivalent == "r" && button.keyEquivalentModifierMask == [.command, .shift]
                && button.toolTip?.contains("⇧⌘R") == true && footer.title.contains("⇧⌘R")
            try? shortcut.setBinding(.init(key: "r", modifiers: .command)); refreshPanelShortcut()
            refreshShortcut = nil
            UserDefaults.standard.removePersistentDomain(forName: shortcutSuite)
        }
        checks["actions_wired"] = [refresh, quit, activity, diagnose, auto].allSatisfy { item in
            guard let item, let action = item.action, let target = item.target as? NSObject else { return false }
            return target === self && target.responds(to: action) }
        checks["panel_initial_reading"] = summary.snapshot == nil && png(summary, "native-ui-panel-initial.png") > 0

        // Opening the menu: AppKit calls menuWillOpen, which shows the latest reading and forces a sample.
        menuWillOpen(menu)
        checks["open_samples_panel"] = wait(5) { summary.snapshot?.memory != nil && summary.snapshot?.disk != nil }
        let firstDisk = summary.snapshot?.disk?.sampledAt
        Thread.sleep(forTimeInterval: 1.1)
        // "立即刷新" (⌘R) dispatches this action; call it the same way AppKit's menu would.
        if let refresh, let action = refresh.action { NSApp.sendAction(action, to: refresh.target, from: refresh) }
        checks["refresh_updates_cpu_and_disk"] = wait(5) {
            summary.snapshot?.cpuPercent != nil && (summary.snapshot?.disk?.sampledAt ?? .distantPast) > (firstDisk ?? .distantFuture) }
        let label = summary.resources.accessibilityLabel() ?? ""
        checks["panel_accessibility_values"] = label.contains("CPU") && label.contains(String(localized: "内存")) && label.contains(String(localized: "磁盘剩余"))
        checks["panel_renders"] = png(summary, "native-ui-panel.png") > 1000
        let miniFixture = MiniResources(state: "fresh", observedAt: Date().timeIntervalSince1970,
            expiresAt: Date().timeIntervalSince1970 + 900, intervalSeconds: 300, cpuPercent: 24, cpuCount: 10,
            load1m: 2, memoryUsedBytes: 8_589_934_592, memoryTotalBytes: 17_179_869_184, memoryPressure: "normal",
            swapUsedBytes: 0, diskFreeBytes: 1_600_000_000_000, diskTotalBytes: 2_000_000_000_000, diskUsedPercent: 20)
        summary.resources.updateMini(miniFixture)
        checks["mini_resources_accessible"] = summary.resources.accessibilityLabel()?.contains("Mini") == true
            && summary.resources.mini.cpuPercent == 24
        checks["mini_resources_light_render"] = png(summary, "native-ui-mini-resources.png") > 1000
        summary.appearance = NSAppearance(named: .darkAqua)
        checks["mini_resources_dark_render"] = png(summary, "native-ui-mini-resources-dark.png") > 1000
        summary.appearance = NSAppearance(named: .aqua)
        summary.resources.updateMini(MiniResources(state: "stale"))
        checks["mini_expired_values_clear"] = summary.resources.mini.cpuPercent == nil
            && summary.resources.accessibilityLabel()?.contains(String(localized: "采样已过期")) == true
        summary.resources.updateMini(MiniResources(state: "paused"))
        checks["mini_pause_visible"] = summary.resources.accessibilityLabel()?.contains(String(localized: "检测已暂停")) == true
        let sessionFixture = Data(#"{"schema":1,"ok":true,"observed_at":1000,"expires_at":1120,"summary":{"main_sessions":5,"subagents":7,"known_main_sessions":5,"known_subagents":7,"working":2,"waiting":1,"idle":1,"unknown":1}}"#.utf8)
        let ownSessions = SessionSummary.decode(sessionFixture, now: Date(timeIntervalSince1970: 1010))
        summary.sessions.update(SessionSummary(hosts: ["air": ownSessions, "mini": ownSessions]))
        checks["session_counts_from_cache"] = summary.sessions.displayedText.contains("5") && summary.sessions.button.accessibilityLabel()?.contains(String(localized: "子 agent 7")) == true
        checks["session_button_accessible"] = summary.sessions.button.superview === summary.sessions && summary.sessions.button.accessibilityLabel()?.contains(String(localized: "查看全部会话")) == true
        var stateScreenshots: [String] = []
        func actionReadback() -> [String: [String: Any]] {
            summary.buttons.mapValues { button in
                ["enabled": button.isEnabled, "action": button.action.map(NSStringFromSelector) ?? "",
                 "target": button.target.map { String(describing: type(of: $0)) } ?? "nil",
                 "target_responds": button.action.map { (button.target as? NSObject)?.responds(to: $0) == true } ?? false]
            }
        }
        let actionStatesBeforeShots = actionReadback()
        checks["secondary_actions_enabled_before_shots"] = summary.buttons.values.allSatisfy { $0.isEnabled }
        let partialFixture = Data(#"{"schema":1,"ok":false,"observed_at":1000,"expires_at":1120,"summary":{"main_sessions":null,"subagents":null,"known_main_sessions":5,"known_subagents":0,"working":3,"waiting":0,"idle":2,"unknown":4}}"#.utf8)
        let examples: [(String, SessionSummary)] = [("normal", summary.sessions.value),
            ("partial", SessionSummary(hosts: ["air": SessionSummary.decode(partialFixture, now: Date(timeIntervalSince1970: 1010)), "mini": ownSessions])),
            ("stale", SessionSummary(hosts: ["air": ownSessions, "mini": SessionSummary.decode(sessionFixture, now: Date(timeIntervalSince1970: 1200))])),
            ("missing", SessionSummary())]
        for (name, value) in examples {
            summary.sessions.update(value)
            for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                summary.appearance = NSAppearance(named: appearance)
                let file = "native-ui-full-\(name)-\(mode).png"; stateScreenshots.append(file)
                checks["full_\(name)_\(mode)_renders"] = png(summary, file) > 1000
            }
        }
        summary.appearance = NSAppearance(named: .aqua)
        let actionStatesAfterShots = actionReadback()
        checks["secondary_actions_enabled_after_shots"] = summary.buttons.values.allSatisfy { $0.isEnabled }
        summary.sessions.update(examples[1].1)
        checks["partial_keeps_known_without_false_total"] = summary.sessions.displayedText.contains(String(localized: "已核 5")) && summary.sessions.displayedText.contains("Mini")
            && summary.sessions.value.forHost("air").mainSessions == nil && summary.sessions.value.forHost("mini").mainSessions == 5
        checks["full_container_and_actions"] = summary.material == .popover && popover.contentSize == GaugePanelView.size
            && summary.buttons.count == 8 + (GaugePanelView.showsPower ? 1 : 0) && summary.keyControls.count == 14 + (GaugePanelView.showsPower ? 1 : 0) && summary.subviews.allSatisfy { summary.bounds.contains($0.frame) }
        checks["primary_button_available_and_emphasized"] = summary.sessions.button.isEnabled == (SessionNavigation.availability() == nil) && summary.sessions.button.prominent
        func firstColumn() -> NSView? { summary.sessions.subviews.compactMap { $0 as? NSStackView }.first?.arrangedSubviews.first }
        let builtColumn = firstColumn()
        summary.sessions.update(examples[1].1)
        checks["session_row_kept_when_unchanged"] = builtColumn != nil && firstColumn() === builtColumn
        summary.sessions.button.isEnabled = false
        checks["primary_button_disabled_renders"] = png(summary, "native-ui-primary-disabled.png") > 1000
        summary.sessions.update(examples[1].1, force: true)
        checks["full_actions_and_switch_wired"] = [refresh, quit, activity, diagnose, items.first { $0.title == String(localized: "设置…") }, items.first { $0.title == String(localized: "检查更新…") }].allSatisfy { item in
            guard let item, let button = summary.buttons[item.title] else { return false }
            return button.action == item.action && button.target as? NSObject === self && button.keyEquivalent == item.keyEquivalent
        } && summary.budgetSwitch.action == auto?.action && summary.budgetSwitch.target as? NSObject === self
        checks["panel_settings_cmd_comma"] = summary.buttons[String(localized: "设置…")].map { $0.keyEquivalent == "," && $0.keyEquivalentModifierMask == .command } == true
        checks["keyboard_control_loop"] = summary.keyControls.enumerated().allSatisfy { index, view in view.nextKeyView === summary.keyControls[(index + 1) % summary.keyControls.count] }
        let probe = PanelActionProbe()
        for button in summary.buttons.values {
            button.target = probe; button.action = #selector(PanelActionProbe.receive(_:)); button.performClick(nil)
        }
        checks["all_secondary_buttons_dispatch"] = probe.calls == summary.buttons.count
        summary.wire(menu.items); probe.calls = 0
        let keyboardWindow = NSWindow(contentRect: summary.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        keyboardWindow.isReleasedWhenClosed = false; keyboardWindow.contentView = summary
        func key(_ code: UInt16, _ characters: String, flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: keyboardWindow.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        }
        let rButton = summary.buttons[String(localized: "立即刷新")]!, qButton = summary.buttons[String(localized: "退出轻仪")]!
        for button in [rButton, qButton] { button.target = probe; button.action = #selector(PanelActionProbe.receive(_:)) }
        checks["keyboard_cmd_r_q_dispatch"] = summary.performKeyEquivalent(with: key(15, "r", flags: .command))
            && summary.performKeyEquivalent(with: key(12, "q", flags: .command)) && probe.calls == 2
        summary.wire(menu.items)
        keyboardWindow.makeFirstResponder(rButton)
        rButton.keyDown(with: key(125, "\u{F701}"))
        let movedDown = keyboardWindow.firstResponder === summary.sessions.button
        summary.sessions.button.keyDown(with: key(126, "\u{F700}"))
        checks["keyboard_arrows_traverse_actions"] = movedDown && keyboardWindow.firstResponder === rButton
        var escaped = false
        let oldDismiss = summary.dismiss; summary.dismiss = { escaped = true }
        rButton.keyDown(with: key(53, "\u{1B}"))
        checks["keyboard_escape_dismisses"] = escaped
        summary.dismiss = oldDismiss
        checks["offscreen_window_never_visible"] = !keyboardWindow.isVisible && !popover.isShown
        keyboardWindow.contentView = nil
        let savedCareText = summary.careText, savedCareState = summary.budgetSwitch.state
        summary.setCare(text: String(localized: "测试预算已开启"), enabled: true)
        let panelSwitchOn = summary.budgetSwitch.state == .on && summary.careText == String(localized: "测试预算已开启")
        summary.setCare(text: String(localized: "测试预算已关闭"), enabled: false)
        checks["budget_switch_presentation"] = panelSwitchOn && summary.budgetSwitch.state == .off
        summary.setCare(text: savedCareText, enabled: savedCareState == .on)
        var routed = false
        summary.sessions.opener = { completion in routed = true; completion(true, "requested") }
        summary.sessions.activateForTest()
        checks["session_button_dispatches_request"] = routed && summary.sessions.outcome == SessionSummaryWords.load()["requested"]
        summary.sessions.opener = { completion in completion(false, "routeMissing") }
        summary.sessions.activateForTest()
        checks["session_unavailable_route_explained"] = summary.sessions.outcome == SessionSummaryWords.load()["routeMissing"]
        checks["session_panel_offscreen_renders"] = png(summary, "native-ui-sessions.png") > 1000
        summary.appearance = NSAppearance(named: .darkAqua)
        checks["session_panel_dark_renders"] = png(summary, "native-ui-sessions-dark.png") > 1000
        summary.appearance = NSAppearance(named: .aqua)
        checks["session_indicator_mini_and_clock"] = StatusRenderer.resourceWidth == 56
            && StatusRenderer.size.width == 60 + StatusRenderer.clockWidth && StatusRenderer.clockWidth < 200
        // The real 2× colour renderer, without creating a status item or ordering a window onscreen.
        func statusFixture(_ cpu: Double, _ pressure: String, _ used: UInt64, _ available: UInt64) -> MetricsSnapshot {
            MetricsSnapshot(sampledAt: Date(timeIntervalSince1970: 1000), cpuPercent: cpu,
                memory: MemoryReading(totalBytes: 1000, usedBytes: used, compressedBytes: 0,
                                      swapUsedBytes: 0, pressure: pressure),
                disk: DiskReading(volume: String(localized: "启动磁盘"), totalBytes: 1000, availableBytes: available,
                                  sampledAt: Date(timeIntervalSince1970: 1000)), errors: [])
        }
        let threeOfSix = SessionSummary(ok: true, state: "fresh", mainSessions: 6, subagents: 2,
                                        working: 3, waiting: 0, idle: 3, unknown: 0)
        let mixedStatus = statusFixture(18, String(localized: "紧张"), 940, 80)
        let normalStatus = statusFixture(18, String(localized: "正常"), 620, 260)
        let statusExamples: [(String, MetricsSnapshot?, SessionSummary)] = [
            ("normal", normalStatus, threeOfSix), ("mixed", mixedStatus, threeOfSix),
            ("warning", statusFixture(72, String(localized: "偏高"), 880, 80), threeOfSix),
            ("critical", statusFixture(96, String(localized: "紧张"), 940, 10), threeOfSix),
            ("missing", nil, SessionSummary()),
            ("partial", normalStatus, SessionSummary(state: "partial", knownMainSessions: 6, working: 3)),
            ("many", normalStatus, SessionSummary(ok: true, state: "fresh", mainSessions: 16, working: 12))
        ]
        var statusScreenshots: [String] = []
        func hasTint(_ rep: NSBitmapImageRep, columns: Range<Int>, level: MetricLevel) -> Bool {
            for x in columns { for y in 0..<rep.pixelsHigh {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.5 else { continue }
                let r = c.redComponent, g = c.greenComponent, b = c.blueComponent
                switch level {
                case .normal: if g > r * 1.4 && g > b * 1.05 { return true }
                case .warning: if r > b * 1.5 && g > b * 1.5 && r > g * 1.1 { return true }
                case .critical: if r > g * 1.5 && r > b * 1.3 { return true }
                }
            } }
            return false
        }
        for dark in [false, true] {
            for (name, snapshot, sessions) in statusExamples {
                let image = StatusRenderer.image(snapshot: snapshot, sessions: sessions, dark: dark)
                let rep = image.representations.compactMap { $0 as? NSBitmapImageRep }.first!
                let filename = "native-ui-menubar-\(name)-\(dark ? "dark" : "light").png"
                if let data = rep.representation(using: .png, properties: [:]) {
                    try? data.write(to: outDir.appendingPathComponent(filename)); statusScreenshots.append(filename)
                }
                checks["status_\(name)_\(dark)_dimensions"] = image.size == StatusRenderer.size
                    && rep.pixelsWide == Int(StatusRenderer.size.width * 2) && rep.pixelsHigh == 36 && !image.isTemplate
                if name == "mixed" {
                    checks["status_\(dark)_independent_load_colors"] = hasTint(rep, columns: 0..<42, level: .normal)
                        && hasTint(rep, columns: 46..<58, level: .critical)
                        && hasTint(rep, columns: 62..<74, level: .warning)
                } else if name == "critical" {
                    checks["status_\(dark)_critical_colors"] = hasTint(rep, columns: 0..<42, level: .critical)
                        && hasTint(rep, columns: 46..<58, level: .critical)
                        && hasTint(rep, columns: 62..<74, level: .critical)
                }
                var neutral = true
                for x in 76..<112 { for y in 0..<36 {
                    if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.5,
                       max(c.redComponent, max(c.greenComponent, c.blueComponent)) - min(c.redComponent, min(c.greenComponent, c.blueComponent)) > 0.04 {
                        neutral = false
                    }
                } }
                checks["status_\(name)_\(dark)_ai_neutral"] = neutral
            }
        }
        let beforePressure = StatusRenderer.Values(snapshot: statusFixture(18.001, String(localized: "正常"), 940, 80), sessions: threeOfSix, dark: false)
        let samePixels = StatusRenderer.Values(snapshot: statusFixture(18.002, String(localized: "正常"), 940, 80), sessions: threeOfSix, dark: false)
        let afterPressure = StatusRenderer.Values(snapshot: mixedStatus, sessions: threeOfSix, dark: false)
        checks["status_updates_on_pressure_without_value_change"] = beforePressure != afterPressure
        checks["status_skips_changes_below_visible_resolution"] = beforePressure == samePixels
        // One in the last shown digit keeps the picture; two waits for the second sample; a level or the AI ratio is drawn at once.
        checks["status_keeps_picture_on_last_digit_wobble"] = StatusRenderer.Values(
            snapshot: statusFixture(19.001, String(localized: "正常"), 940, 80), sessions: threeOfSix, dark: false).change(from: beforePressure) == .same
        checks["status_number_waits_and_state_does_not"] = StatusRenderer.Values(
            snapshot: statusFixture(20.001, String(localized: "正常"), 940, 80), sessions: threeOfSix, dark: false).change(from: beforePressure) == .numbers
            && afterPressure.change(from: beforePressure) == .state
            && StatusRenderer.Values(snapshot: statusFixture(18.001, String(localized: "正常"), 940, 80),
                                     sessions: SessionSummary(ok: true, state: "fresh", mainSessions: 6, working: 4), dark: false).change(from: beforePressure) == .state
        checks["status_updates_on_agent_count_only"] = beforePressure != StatusRenderer.Values(
            snapshot: statusFixture(18.001, String(localized: "正常"), 940, 80),
            sessions: SessionSummary(ok: true, state: "fresh", mainSessions: 6, working: 4), dark: false)
        checks["status_partial_and_missing_are_distinct"] = StatusRenderer.Values(
            snapshot: nil, sessions: SessionSummary(state: "partial", working: 3), dark: false).ratio == "3/?"
            && StatusRenderer.Values(snapshot: nil, sessions: SessionSummary(), dark: false).ratio == "—"
        let appearanceWindow = NSWindow(contentRect: NSRect(origin: .zero, size: StatusRenderer.size),
                                        styleMask: [.borderless], backing: .buffered, defer: false)
        appearanceWindow.isReleasedWhenClosed = false
        let appearanceButton = NSButton(frame: NSRect(origin: .zero, size: StatusRenderer.size))
        appearanceWindow.contentView = appearanceButton
        appearanceWindow.appearance = NSAppearance(named: .aqua)
        let appearanceProbe = StatusAppearanceObserver(frame: appearanceButton.bounds)
        var appearanceChanges = 0
        appearanceProbe.changed = { appearanceChanges += 1 }
        appearanceButton.addSubview(appearanceProbe)
        let lightChanges = appearanceChanges
        appearanceWindow.appearance = NSAppearance(named: .darkAqua)
        checks["status_appearance_follows_button"] = wait(1) {
            appearanceChanges > lightChanges && StatusRenderer.isDark(appearanceButton.effectiveAppearance)
        }
        checks["status_appearance_probe_preserves_clicks"] = appearanceProbe.hitTest(NSPoint(x: 10, y: 10)) == nil
        appearanceWindow.close()
        let navigationFixture = outDir.appendingPathComponent("navigation-fixture.app/Contents", isDirectory: true)
        // A rerun into the same folder must start without the previous run's Info.plist, or "missing" never shows.
        try? FileManager.default.removeItem(at: navigationFixture.deletingLastPathComponent())
        try? FileManager.default.createDirectory(at: navigationFixture, withIntermediateDirectories: true)
        let fixtureApp = navigationFixture.deletingLastPathComponent()
        let infoURL = navigationFixture.appendingPathComponent("Info.plist")
        func navigationInfo(_ types: [[String: Any]]) {
            let info: [String: Any] = ["CFBundleIdentifier": "cyou.tianli.automation-workbench", "CFBundleURLTypes": types]
            try? PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: infoURL)
        }
        checks["session_navigation_missing_app"] = SessionNavigation.availability(at: fixtureApp) == "cadenceMissing"
        navigationInfo([["CFBundleURLSchemes": ["cadence"], "CFBundleURLName": "Other page"]])
        checks["session_navigation_rejects_unrelated_page"] = SessionNavigation.availability(at: fixtureApp) == "routeMissing"
        navigationInfo([["CFBundleURLSchemes": ["cadence"], "CFBundleURLName": "Cadence AI Sessions"]])
        checks["session_navigation_accepts_owner_route"] = SessionNavigation.availability(at: fixtureApp) == nil && SessionNavigation.url.absoluteString == "cadence://sessions"
        summary.updateSessions()
        // The title follows the live Mini reading: a percentage when Mini answers, "—" while it is offline (2026-12-07: the
        // check used to require a percentage and went red whenever Mini was away).
        let shownMini = localRole == "mini" ? MiniResources.local(latest) : latestPeer
        // Which groups the title has follows this Mac's own menu-bar switches (Air group, UTC+8 clock).
        checks["indicator_tracks_reading"] = lastTitle.contains("Mini：CPU " + (shownMini.cpuPercent == nil ? MetricFormat.percent(nil) : ""))
            && (shownMini.cpuPercent == nil || lastTitle.range(of: #"Mini：CPU \d+%"#, options: .regularExpression) != nil)
            && lastTitle.contains("AI " + latestSessions.forHost("mini").menuBarRatio)
            && lastTitle.contains(String(localized: "东八区 ")) == showsClock && lastTitle.contains("Air：") == showsAir
        let pairSessions = SessionSummary(hosts: ["air": threeOfSix,
            "mini": SessionSummary(ok: true, state: "fresh", mainSessions: 7, working: 1)])
        let clockAt = Date(timeIntervalSince1970: 0)
        let miniBase = StatusRenderer.Values(mini: .local(mixedStatus), sessions: pairSessions, dark: false, now: clockAt)
        checks["clock_is_utc_plus_8"] = miniBase.clock == "Thu Jan 1 8:00 AM"
            && StatusRenderer.clockText(Date(timeIntervalSince1970: 16 * 3600)) == "Fri Jan 2 12:00 AM"
        checks["clock_minute_refreshes_menu"] = miniBase == StatusRenderer.Values(mini: .local(mixedStatus),
                sessions: pairSessions, dark: false, now: clockAt.addingTimeInterval(30))
            && miniBase != StatusRenderer.Values(mini: .local(mixedStatus), sessions: pairSessions, dark: false,
                now: clockAt.addingTimeInterval(60))
        var linkFixture = PairLinkReading(state: "fresh", sampledAt: Date(), currentRoute: "direct",
            direct: LinkLane(state: "fresh", bytesPerSecond: 12_500_000, connections: 2),
            relay: LinkLane(state: "fresh", bytesPerSecond: 800_000, connections: 1))
        linkFixture.selectedRoute = "easytier"; linkFixture.syncRoute = "direct"; linkFixture.routeState = "fresh"
        linkFixture.routes = [PairRouteReading(id: "direct", availability: "available", responseMilliseconds: 24,
                                 lane: LinkLane(state: "fresh", bytesPerSecond: 12_500_000, incomingBytesPerSecond: 10_000_000, outgoingBytesPerSecond: 2_500_000)),
                              PairRouteReading(id: "easytier", availability: "available", responseMilliseconds: 18),
                              PairRouteReading(id: "vps", availability: "available", responseMilliseconds: 1480)]
        summary.links.update(linkFixture)
        checks["link_panel_values_and_current_route"] = summary.links.accessibilityLabel()?.contains(String(localized: "直连 12.5MB/s · 24ms · 同步当前")) == true
            && summary.links.accessibilityLabel()?.contains("EasyTier") == true
            && summary.links.accessibilityLabel()?.contains("VPS") == true
            && summary.links.accessibilityLabel()?.contains(String(localized: "自动：EasyTier  ·  同步：直连")) == true
        checks["link_switch_wired_to_menu"] = summary.linkSwitch.action == linkItem?.action
            && summary.linkSwitch.target as? NSObject === self
        checks["menubar_panel_switches_wired"] = summary.clockSwitch.action == clockItem?.action && clockItem?.action != nil
            && summary.airSwitch.action == airItem?.action && airItem?.action != nil
            && summary.miniSwitch.action == miniItem?.action && miniItem?.action != nil && summary.miniSwitch.target as? NSObject === self
            && summary.clockSwitch.target as? NSObject === self && summary.airSwitch.target as? NSObject === self
            && summary.clockSwitch.state == (showsClock ? .on : .off) && summary.airSwitch.state == (showsAir ? .on : .off) && summary.miniSwitch.state == (showsMini ? .on : .off)
            && summary.clockSwitch.frame.maxY < summary.linkSwitch.frame.minY
        for dark in [false, true] {
            summary.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            checks["link_panel_\(dark)_renders"] = png(summary, "native-ui-links-\(dark ? "dark" : "light").png") > 1000
            let rep = StatusRenderer.image(StatusRenderer.Values(mini: .local(mixedStatus), sessions: pairSessions,
                dark: dark, now: clockAt)).representations.compactMap { $0 as? NSBitmapImageRep }.first!
            try? rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent(
                "native-ui-mini-clock-menubar-\(dark ? "dark" : "light").png"))
            checks["mini_clock_menubar_\(dark)_dimensions"] = rep.pixelsWide == Int(StatusRenderer.size.width * 2) && rep.pixelsHigh == 36
            var clockNeutral = true, clockInk = 0
            for x in 120..<rep.pixelsWide { for y in 0..<36 {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.5 else { continue }
                clockInk += 1
                if max(c.redComponent, max(c.greenComponent, c.blueComponent)) - min(c.redComponent, min(c.greenComponent, c.blueComponent)) > 0.04 {
                    clockNeutral = false
                }
            } }
            checks["mini_clock_menubar_\(dark)_clock_drawn_neutral"] = clockNeutral && clockInk > 200
        }
        summary.links.update(PairLinkReading(state: "disconnected"))
        checks["link_disconnected_clears_display"] = summary.links.value.direct.bytesPerSecond == nil && summary.links.value.relay.bytesPerSecond == nil
        summary.appearance = NSAppearance(named: .aqua)
        checks["mini_ai_from_mini_host"] = miniBase.ratio == "1/7"
        var changedPair = pairSessions
        changedPair.hosts["mini"] = SessionSummary(ok: true, state: "fresh", mainSessions: 7, working: 2)
        checks["mini_ai_changes_refresh"] = miniBase != StatusRenderer.Values(mini: .local(mixedStatus), sessions: changedPair,
            dark: false, now: clockAt)
        changedPair.hosts["air"] = SessionSummary(ok: true, state: "fresh", mainSessions: 9, working: 9)
        changedPair.hosts["mini"] = pairSessions.forHost("mini")
        checks["air_changes_do_not_touch_menubar"] = miniBase == StatusRenderer.Values(mini: .local(mixedStatus),
            sessions: changedPair, dark: false, now: clockAt)
        let miniOffline = StatusRenderer.Values(mini: MiniResources(state: "stale"),
            sessions: SessionSummary(hosts: ["air": threeOfSix]), dark: false, now: clockAt)
        checks["mini_offline_clears_slot_keeps_clock"] = miniOffline.ratio == "—" && miniOffline.mini?.cpuText == "—"
            && miniOffline.clock == "Thu Jan 1 8:00 AM"
        let withAir = StatusRenderer.Values(air: .local(normalStatus), mini: .local(mixedStatus), sessions: pairSessions,
            dark: false, now: clockAt)
        let noClock = StatusRenderer.Values(mini: .local(mixedStatus), sessions: pairSessions, dark: false, showsClock: false)
        checks["menubar_air_switch_widens_and_keeps_mini"] = StatusRenderer.size(for: withAir).width == StatusRenderer.size.width + 60
            && withAir.air?.ratio == "3/6" && withAir.mini == miniBase.mini && miniBase.air == nil
        checks["menubar_clock_switch_drops_clock"] = noClock.clock == nil && StatusRenderer.size(for: noClock).width == 56
        // Mini switch (本人 2026-12-08): Air only, Air + clock, and the never-empty fallback.
        let airOnly = StatusRenderer.Values(air: .local(normalStatus), mini: .local(mixedStatus), showsMini: false,
            sessions: pairSessions, dark: false, showsClock: false)
        let airClock = StatusRenderer.Values(air: .local(normalStatus), mini: .local(mixedStatus), showsMini: false,
            sessions: pairSessions, dark: false, now: clockAt)
        let clockOnly = StatusRenderer.Values(mini: .local(mixedStatus), showsMini: false, sessions: pairSessions, dark: false, now: clockAt)
        let nothing = StatusRenderer.Values(mini: .local(mixedStatus), showsMini: false, sessions: pairSessions, dark: false, showsClock: false)
        checks["menubar_mini_switch_drops_mini"] = airOnly.mini == nil && airOnly.air?.ratio == "3/6"
            && StatusRenderer.size(for: airOnly).width == 56 && StatusRenderer.size(for: airClock).width == StatusRenderer.size.width
            && clockOnly.mini == nil && StatusRenderer.size(for: clockOnly).width == StatusRenderer.size.width - 60
            && nothing.mini == miniBase.mini && StatusRenderer.size(for: nothing).width == 56
        for (name, values) in [("mini", miniBase), ("mini-offline", miniOffline), ("with-air", withAir), ("no-clock", noClock),
                               ("air-only", airOnly), ("air-clock", airClock), ("clock-only", clockOnly)] {
            let rep = StatusRenderer.image(values).representations.compactMap { $0 as? NSBitmapImageRep }.first!
            try? rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("status-\(name).png"))
            checks["status_\(name)_renders"] = rep.pixelsWide == Int(StatusRenderer.size(for: values).width * 2)
        }

        // Closing the menu stops panel updates; the indicator keeps updating.
        menuDidClose(menu)
        let frozen = summary.snapshot?.sampledAt
        let before = latest?.sampledAt
        Thread.sleep(forTimeInterval: 0.2)
        requestSample(forceDisk: false)
        checks["closed_menu_stops_panel_updates"] = wait(5) { latest?.sampledAt != before } && summary.snapshot?.sampledAt == frozen

        // Sleep, screen sleep and lock each pause sampling; sampling resumes only when all clear.
        startTimer()
        setPaused(true, reason: "lock"); setPaused(true, reason: "screen")
        let paused = timer == nil
        setPaused(false, reason: "screen")
        let stillPaused = timer == nil
        setPaused(false, reason: "lock")
        checks["pause_resume"] = paused && stillPaused && timer != nil
        timer?.cancel(); timer = nil

        // Indicator: empty vs full bars differ in drawn ink; unavailable readings still draw the outline.
        func indicator(_ c: Double?, _ m: Double?, _ d: Double?, _ name: String) -> Int {
            let view = NSImageView(frame: NSRect(origin: .zero, size: StatusRenderer.size))
            let reading = MetricsSnapshot(sampledAt: Date(),
                cpuPercent: c,
                memory: m.map { MemoryReading(totalBytes: 1000, usedBytes: UInt64($0 * 10),
                                              compressedBytes: 0, swapUsedBytes: 0, pressure: String(localized: "正常")) },
                disk: d.map { DiskReading(volume: String(localized: "启动磁盘"), totalBytes: 1000,
                                          availableBytes: UInt64((100 - $0) * 10), sampledAt: Date()) }, errors: [])
            view.image = StatusRenderer.image(snapshot: reading, sessions: SessionSummary())
            view.imageScaling = .scaleNone
            return png(view, name)
        }
        let empty = indicator(0, 0, 0, "native-ui-indicator-0.png"), full = indicator(100, 100, 100, "native-ui-indicator-100.png")
        let none = indicator(nil, nil, nil, "native-ui-indicator-unavailable.png")
        checks["indicator_bars_scale"] = full > empty && empty > 0 && none > 0

        let diagnosis = ResourceDiagnostics.collect()
        let diagnosticLayoutWindow = DiagnosticWindowController()
        let diagnosticView = diagnosticLayoutWindow.diagnosticView
        diagnosticView.view.appearance = NSAppearance(named: .aqua)
        diagnosticView.apply(diagnosis)
        diagnosticView.view.layoutSubtreeIfNeeded()
        checks["diagnosis_live_groups"] = diagnosis.ok && !diagnosticView.rows.isEmpty
        checks["diagnosis_offscreen_renders"] = png(diagnosticView.view, "native-ui-diagnosis.png") > 1000
        checks["diagnosis_preview_does_not_act"] = !diagnosticView.busy && diagnosticWindow == nil
        let report = CareReport(enabled: true, checkedAt: Date(), suggestions: [
            CareSuggestion(name: String(localized: "示例浏览器"), state: "ready", message: String(localized: "示例浏览器：可立即正常关闭，保持关闭。"), service: .dia, target: nil)
        ])
        diagnosticView.apply(diagnosis, careReport: report)
        checks["recommendations_without_row_selection"] = diagnosticView.recommendationsWithoutSelection
        checks["combined_action_without_row_selection"] = diagnosticView.batchWithoutSelection
        var invoked = false
        // Every run re-reads the decision list; here from sample apps, of which the first run closes one.
        let listEngine = StubDiagnosisEngine()
        MainActor.assumeIsolated { diagnosticView.decisions.engine = listEngine }
        diagnosticView.recommendationRunner = {
            invoked = true
            listEngine.running.removeAll { $0.bundleID == "test.browser" }
            let event = CareEvent(at: Date(), service: .dia, ok: true, message: String(localized: "浏览器已关闭，不重新打开。"), beforeBytes: 3_000_000_000, afterBytes: 0, action: "quit")
            return CareRunResult(ok: true, report: report, actions: [event], message: event.message)
        }
        diagnosticView.activateRecommendationsForTest()
        checks["recommendation_button_invokes_runner"] = wait(5) { !diagnosticView.busy } && invoked
        checks["recommendation_run_rereads_the_list"] = MainActor.assumeIsolated {
            !diagnosticView.decisions.busy && diagnosticView.decisions.closeable.map(\.id) == ["test.chat", "test.music"]
        }
        checks["recommendation_result_visible_at_top"] = diagnosticView.operationOutcome.contains(String(localized: "已处理 1 项"))
        checks["browser_closure_result_leaves_closed"] = diagnosticView.operationOutcome.contains(String(localized: "保持关闭"))
        diagnosticView.apply(diagnosis, careReport: report)
        diagnosticView.recommendationRunner = { CareRunResult(ok: false, report: report, actions: [], message: String(localized: "本次处理 0 项。示例条件已变化。")) }
        diagnosticView.activateRecommendationsForTest()
        checks["recommendation_zero_actions_explained"] = wait(5) { !diagnosticView.busy } && diagnosticView.operationOutcome.contains(String(localized: "处理 0 项"))
        // Quitting during a run started from the window waits for it instead of leaving its pressure tool behind.
        diagnosticView.apply(diagnosis, careReport: report)
        let gate = DispatchSemaphore(value: 0)
        diagnosticView.recommendationRunner = {
            gate.wait()
            return CareRunResult(ok: false, report: report, actions: [], message: String(localized: "本次处理 0 项。示例条件已变化。"))
        }
        diagnosticView.activateRecommendationsForTest()
        // Not a quit event (立即重新打开 calls NSApp.terminate from a main-queue block): never .terminateLater, that would hang.
        let directQuit = applicationShouldTerminate(NSApp), directQuitWaits = quitAfterCare && !terminationDeferred
        let quitDuringRun = terminationReply(systemQuit: true)
        gate.signal()
        let runEnded = wait(5) { !diagnosticView.busy && !WindowCare.shared.isHandling }
        checks["quit_waits_for_the_window_run"] = quitDuringRun == .terminateLater && runEnded && applicationShouldTerminate(NSApp) == .terminateNow
        checks["reopen_during_the_window_run_does_not_block"] = directQuit == .terminateCancel && directQuitWaits
        terminationDeferred = false; quitAfterCare = false; reopenAfterCare = false
        let noReady = CareReport(enabled: false, checkedAt: Date(), suggestions: [])
        diagnosticView.apply(diagnosis, careReport: noReady, carePolicy: CarePolicy(enabled: false, services: CareService.allCases))
        checks["paused_manual_recheck_is_enabled_without_ready_items"] = diagnosticView.batchWithoutSelection
        diagnosticView.apply(diagnosis, careReport: noReady, carePolicy: CarePolicy())
        checks["one_click_needs_no_separate_consent"] = diagnosticView.batchWithoutSelection && diagnosticView.batchTitle.contains(String(localized: "回收内存"))
        diagnosticView.apply(diagnosis, careReport: report)
        diagnosticView.recommendationRunner = {
            let events = [CareService.dia, .chrome].map { CareEvent(at: Date(), service: $0, ok: true, message: String(localized: "示例处理已完成。"), beforeBytes: 3_000_000_000, afterBytes: 1_000_000_000) }
            return CareRunResult(ok: true, report: report, actions: events, message: String(localized: "示例批量处理完成。"), deferred: [String(localized: "示例服务：条件变化，略过。")])
        }
        diagnosticView.activateRecommendationsForTest()
        checks["one_click_displays_all_results_and_deferrals"] = wait(5) { !diagnosticView.busy }
            && diagnosticView.operationOutcome.contains(String(localized: "已处理 2 项")) && diagnosticView.operationOutcome.contains("Google Chrome")
            && diagnosticView.operationOutcome.contains(String(localized: "条件变化，略过"))
        checks["recommendation_outcome_fits_visible_panel"] = diagnosticView.operationOutcomeVisible
        _ = png(diagnosticView.view, "native-ui-recommendation-result.png")

        // Memory budget: the advice gains the budget line, and the same button runs the reclaim and shows its readings.
        let gib: UInt64 = 1_073_741_824
        let budgetReport = CareReport(enabled: false, checkedAt: Date(), suggestions: [
            CareSuggestion(name: String(localized: "内存预算"), state: "reclaim", message: String(localized: "内存预算：已用 6.20 GiB，达到预算 5.00 GiB。可立即关闭未受保护的应用、清理空闲系统后台并做一次受控回收。"), service: nil, target: nil, kind: "budget"),
            CareSuggestion(name: String(localized: "应用"), state: "close", message: String(localized: "应用：按建议处理会正常关闭 2 个，合计约 1.5 GiB：示例浏览器 1.0 GiB、示例聊天 512 MiB。"), service: nil, target: nil, kind: "apps"),
            CareSuggestion(name: String(localized: "受保护"), state: "keep", message: String(localized: "受保护不关闭 3 个：示例终端、Claude、Shadowrocket；系统界面进程也不处理。"), service: nil, target: nil, kind: "protected"),
            CareSuggestion(name: String(localized: "占用构成"), state: "keep", message: String(localized: "占用构成：系统层（内核与驱动）2.30 GiB、压缩器 1.10 GiB；占用最多的应用：示例终端 560 MiB。"), service: nil, target: nil, kind: "composition")],
            closeCount: 2)
        diagnosticView.apply(diagnosis, careReport: budgetReport, carePolicy: CarePolicy(memoryBudgetBytes: 5 * gib))
        checks["over_budget_advice_line"] = diagnosticView.adviceText.contains(String(localized: "达到预算 5.00 GiB")) && diagnosticView.adviceText.contains(String(localized: "占用构成"))
        checks["advice_lists_apps_to_close_and_protected"] = diagnosticView.adviceText.contains(String(localized: "会正常关闭 2 个")) && diagnosticView.adviceText.contains(String(localized: "受保护不关闭 3 个"))
        checks["one_click_names_the_closure"] = diagnosticView.batchWithoutSelection && diagnosticView.batchTitle.contains(String(localized: "关闭 2 个应用"))
        var reclaimInvoked = false
        diagnosticView.recommendationRunner = {
            reclaimInvoked = true
            let reclaim = ReclaimResult(dryRun: false, trigger: "manual",
                before: ReclaimReading(usedBytes: MemoryBudget.bytes(gib: 6.2), compressedBytes: gib, pressure: String(localized: "正常")),
                after: ReclaimReading(usedBytes: MemoryBudget.bytes(gib: 4.8), compressedBytes: gib, pressure: String(localized: "正常")), processes: [],
                pressure: PressureOutcome(status: "completed", performed: true, reachedWarn: true, seconds: 40, reason: String(localized: "压力回收已执行（示例）。")),
                apps: [AppDecision(pid: 1, name: String(localized: "示例浏览器"), bundleID: "com.example.Browser", footprintBytes: gib, role: "target", reason: "all", detail: String(localized: "未受保护"), result: "closed"),
                       AppDecision(pid: 2, name: String(localized: "示例文稿"), bundleID: "com.example.Editor", footprintBytes: gib / 2, role: "target", reason: "all", detail: String(localized: "未受保护"), result: "pending_save")],
                budgetBytes: 5 * gib)
            return CareRunResult(ok: true, report: budgetReport, actions: [], message: reclaim.message, reclaim: reclaim)
        }
        diagnosticView.activateRecommendationsForTest()
        checks["button_runs_reclaim_and_shows_readings"] = wait(5) { !diagnosticView.busy } && reclaimInvoked
            && diagnosticView.operationOutcome.contains("6.20 GiB → 4.80 GiB") && diagnosticView.operationOutcome.contains(String(localized: "已低于预算"))
        checks["result_lists_closed_and_pending_save_apps"] = diagnosticView.operationOutcome.contains(String(localized: "已正常关闭 1 个应用"))
            && diagnosticView.operationOutcome.contains(String(localized: "等待保存确认，未关闭 1 个：示例文稿"))
        checks["reclaim_outcome_fits_visible_panel"] = diagnosticView.operationOutcomeVisible
        _ = png(diagnosticView.view, "native-ui-reclaim-result.png")

        // The automatic-handling switch in this window follows the policy, on and off.
        diagnosticView.apply(diagnosis, careReport: budgetReport, carePolicy: CarePolicy(memoryBudgetBytes: 5 * gib))
        let switchOn = diagnosticView.automaticSwitchOn && diagnosticView.automaticStateText.contains(String(localized: "预算 5 GiB"))
        _ = png(diagnosticView.view, "native-ui-diagnosis-automatic.png")
        diagnosticView.apply(diagnosis, careReport: budgetReport, carePolicy: CarePolicy(memoryBudgetBytes: 5 * gib, budgetClosesApps: false))
        let keepsApps = diagnosticView.automaticStateText.contains(String(localized: "不关闭应用"))
        diagnosticView.apply(diagnosis, careReport: noReady, carePolicy: CarePolicy())
        checks["diagnosis_switch_follows_policy"] = switchOn && keepsApps && !diagnosticView.automaticSwitchOn && diagnosticView.automaticStateText.contains(String(localized: "已关闭"))
        // A change made elsewhere reaches the open window; a finished sample replaces the sampling line in every language.
        let elsewhere = CareStore(directory: outDir.appendingPathComponent("diagnosis-policy", isDirectory: true))
        try? FileManager.default.removeItem(at: elsewhere.directory)
        diagnosticView.careStore = elsewhere
        try? elsewhere.setBudget(5 * gib)
        checks["diagnosis_switch_follows_changes_elsewhere"] = wait(5) { diagnosticView.automaticSwitchOn }
            && diagnosticView.automaticStateText.contains(String(localized: "预算 5 GiB"))
        diagnosticView.refresh()
        let samplingText = diagnosticView.statusText
        checks["diagnosis_status_leaves_sampling"] = samplingText == String(localized: "正在采样资源占用…")
            && wait(10) { !diagnosticView.busy } && !diagnosticView.statusText.isEmpty && diagnosticView.statusText != samplingText

        // The decision list (BatchList) against a stub engine, and the shared kits' own checks.
        let listWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        for (k, v) in MainActor.assumeIsolated({ DiagnosisListModel.selfTest(window: listWindow) }) { checks[k] = v }
        for (k, v) in MainActor.assumeIsolated({ BatchSelection.selfTest() }) { checks[k] = v }
        let slimHost = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        for (k, v) in MainActor.assumeIsolated({ SlimModel.selfTest(window: slimHost) }) { checks[k] = v }
        for (name, view) in MainActor.assumeIsolated({ SlimModel.pictures() }) {
            let holder = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
            holder.contentView = view; view.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            checks["slim.\(name)"] = png(view, name) > 1000
        }
        // The process table's one key of its own: space previews; ⌘-space and Return are left alone.
        let keyTable = KeyTableView(); var spaces = 0
        keyTable.onSpace = { spaces += 1 }
        keyTable.keyDown(with: key(49, " "))
        checks["gestures.table_space_previews"] = spaces == 1
        keyTable.keyDown(with: key(49, " ", flags: .command)); keyTable.keyDown(with: key(36, "\r"))
        checks["gestures.table_other_keys_pass"] = spaces == 1
        for (k, v) in QuickPreview.selfTest() { checks["preview." + k] = v }
        for (k, v) in PageFind.selfTest() { checks["find." + k] = v }
        // The first-run guide: drawn and reached from the Help menu off screen; every card does something, no permission is asked for.
        AppGuide.content = FirstRun.guide; AppGuide.offscreen = true
        for (k, v) in MainActor.assumeIsolated({ AppGuide.selfTest() }) { checks[k] = v }
        checks["guide_every_card_acts"] = FirstRun.guide.steps.count == 3 && FirstRun.guide.steps.allSatisfy { $0.action != nil }
        checks["guide_needs_no_permission"] = FirstRun.guide.permissions.isEmpty
        let found = diagnosticView.findMatches(diagnosticView.rows.first?.name ?? "—")
        checks["find.diagnosis_rows"] = !found.isEmpty
        checks["dock.policy"] = DockPresence.policy(dockOn: true, windowOpen: false) == .regular
            && DockPresence.policy(dockOn: false, windowOpen: true) == .regular && DockPresence.policy(dockOn: false, windowOpen: false) == .accessory
        // 断电诊断 (2026-12-13): the window shows the full report, the panel block the counts and verdict, both from one read.
        let power = PowerDiagnostics.read(store: PowerJournalStore(directory: outDir.appendingPathComponent("power", isDirectory: true)))
        let powerWindow = PowerDiagnosisWindowController(); powerWindow.show(power)
        checks["power.window_report"] = (powerWindow.window?.contentView?.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSTextView }.first?.string ?? "")
            .contains(power.verdict)
        powerWindow.close()
        let powerPanel = GaugePanelView(frame: .zero); powerPanel.setPower(diagnosis: power)
        checks["power.panel_block"] = !GaugePanelView.showsPower
            || (powerPanel.powerCounts.stringValue.contains(power.countsLine) && powerPanel.powerVerdict.stringValue.hasPrefix(power.verdict)
                && powerPanel.buttons[String(localized: "断电诊断…")] != nil && powerPanel.keyControls.contains { $0 === powerPanel.buttons[String(localized: "断电诊断…")] })
        checks["power.menu_action"] = menu.items.contains { $0.title == String(localized: "断电诊断…") && $0.action != nil }

        // Settings window: the same construction as the menu action, offscreen, against a throwaway policy store.
        let scratch = CareStore(directory: outDir.appendingPathComponent("settings-policy", isDirectory: true))
        try? FileManager.default.removeItem(at: scratch.directory)
        let settings = CareSettings(store: scratch, totalBytes: 16 * gib, usedBytes: { MemoryBudget.bytes(gib: 9.4) })
        AppLifecycleUI.install(name: ProductLifecycle.name, configuration: nil, updateSource: ProductLifecycle.updateSource)
        AppLifecycleUI.shared.productGroups = { settings.groups() }
        AppLifecycleUI.shared.willShow = { settings.refresh() }
        func settingsShot(_ name: String, dark: Bool = false) -> Bool {
            let shot = (try? AppLifecycleUI.shared.offscreenSnapshot(to: outDir.appendingPathComponent(name), appearance: dark ? .darkAqua : .aqua)) ?? [:]
            return shot["upgrade_window_offscreen"] == true && shot["upgrade_image_rendered"] == true && shot["upgrade_actual_button_target"] == true
        }
        checks["settings_window_offscreen"] = settingsShot("native-ui-settings-off.png")
        checks["settings_default_off_disables_dependents"] = !settings.automaticOn && settings.dependentsEnabled == [false, false, false]
        settings.setLinkForTest(false)
        checks["settings_link_switch_off_same_policy"] = !settings.linkOn && (try? scratch.policy())?.monitorsLinkSpeeds == false
            && (try? scratch.policy())?.memoryBudgetBytes == nil
        settings.setLinkForTest(true)
        checks["settings_link_switch_on_same_policy"] = settings.linkOn && (try? scratch.policy())?.monitorsLinkSpeeds == true
        checks["settings_menubar_defaults"] = settings.clockOn && !settings.airOn && settings.miniOn
        settings.setClockForTest(false); settings.setAirForTest(true); settings.setMiniForTest(false)
        checks["settings_menubar_switches_same_policy"] = !settings.clockOn && settings.airOn && !settings.miniOn
            && (try? scratch.policy())?.showsMenuBarClock == false && (try? scratch.policy())?.showsMenuBarAir == true
            && (try? scratch.policy())?.showsMenuBarMini == false
        settings.setClockForTest(true); settings.setAirForTest(false); settings.setMiniForTest(true)
        settings.setAutomaticForTest(true)
        var stored = try? scratch.policy()
        checks["settings_switch_on_uses_half_memory"] = stored?.memoryBudgetBytes == 8 * gib && settings.automaticOn && settings.budgetTitle == "8 GiB"
            && settings.idleTitle == String(localized: "10 分钟") && settings.dependentsEnabled == [true, true, true]
        settings.setClosesAppsForTest(false)
        stored = try? scratch.policy()
        checks["settings_keep_apps_switch"] = stored?.closesAppsAutomatically == false && stored?.memoryBudgetBytes == 8 * gib
            && !settings.closesApps && settings.dependentsEnabled == [true, true, false]
        settings.setClosesAppsForTest(true)
        try? scratch.setBudget(5 * gib)
        checks["settings_renders_light_and_dark"] = settingsShot("native-ui-settings.png") && settingsShot("native-ui-settings-dark.png", dark: true)
            && settings.budgetTitle == "5 GiB" && settings.protectedText.contains(String(localized: "终端、Claude、Codex"))
        settings.setAutomaticForTest(false)
        stored = try? scratch.policy()
        let remembered = stored != nil && stored?.memoryBudgetBytes == nil && stored?.pausedBudgetBytes == 5 * gib
        settings.setAutomaticForTest(true)
        checks["settings_switch_off_remembers_budget"] = remembered && (try? scratch.policy())?.memoryBudgetBytes == 5 * gib
        try? FileManager.default.removeItem(at: scratch.directory)

        let ok = checks.values.allSatisfy { $0 }
        let result: [String: Any] = ["ok": ok, "checks": checks, "screenshots": stateScreenshots + statusScreenshots + ["native-ui-panel-initial.png", "native-ui-panel.png", "native-ui-sessions.png", "native-ui-sessions-dark.png",
            "native-ui-indicator-0.png", "native-ui-indicator-100.png", "native-ui-indicator-unavailable.png", "native-ui-diagnosis.png", "native-ui-recommendation-result.png", "native-ui-reclaim-result.png",
            "native-ui-diagnosis-automatic.png", "native-ui-settings-off.png", "native-ui-settings.png", "native-ui-settings-dark.png"],
            "control_readback_before_shots": actionStatesBeforeShots, "control_readback_after_shots": actionStatesAfterShots,
            "not_covered": ["physical menu-bar click and popover presentation", "opening Activity Monitor", "actual quit", "real sleep/wake notifications"], "scope": "Complete production popover view tree, AppKit in-process actions, never-ordered windows; no activation or synthetic input"]
        if let data = try? JSONSerialization.data(withJSONObject: result, options: .sortedKeys) { print(String(decoding: data, as: UTF8.self)) }
        return ok
    }
}
