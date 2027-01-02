import AppKit
import SwiftUI

/// The panel with this Mac's own readings, or the made-up ones of the self-test, drawn without launching or showing any UI.
@MainActor func renderSnapshot(to path: String) throws {
    let sampler = MetricsSampler(), linkOn = (try? CareStore().policy().monitorsLinkSpeeds) ?? false
    _ = sampler.sample(includeLink: linkOn); Thread.sleep(forTimeInterval: 1)
    let live = LiveReadings(), model = HomeModel(), stub = StubSlimEngine()
    var snapshot = sampler.sample(includeLink: linkOn)
    if !linkOn { snapshot.link = PairLinkReading(state: "paused") }
    live.snapshot = snapshot; live.sessions = SessionSummary.read()
    if let report = SlimStore.report() { stub.report = report; stub.saved = SlimChoices.load() }
    model.engine = stub; model.load(stub.report)
    let bitmap = Offscreen.bitmap(Offscreen.host(MenuPanel(model: model, live: live)), settle: 0.3)
    guard let png = bitmap.representation(using: .png, properties: [:]) else { throw NSError(domain: "LiteGauge.Panel", code: 1) }
    try png.write(to: URL(fileURLWithPath: path))
}

/// Offscreen self-test engine: the real engine's shapes, nothing on this Mac is read or changed.
final class StubSlimEngine: SlimEngine {
    var calls: [String] = [], measured = 0
    var fail = false
    var report: SlimReport
    var saved = SlimChoices()
    init() {
        func app(_ n: String, _ group: String, _ verdict: SlimItem.Verdict, _ mib: UInt64, running: Bool = false) -> SlimItem {
            SlimItem(id: "app:/Applications/\(n).app", tab: .apps, group: group, name: n, note: SlimText.pick("Sample note.", "示例说明。"), verdict: verdict, action: .uninstall,
                     bytes: mib << 20, memory: running ? 90 << 20 : nil, cpuSeconds: running ? 120 : nil, lastUsed: verdict == .keep ? "2027-01-01" : nil, running: running,
                     bundleID: "test.\(n.lowercased())", paths: ["/Applications/\(n).app"])
        }
        func open(_ n: String, _ verdict: SlimItem.Verdict, _ action: SlimItem.Action, _ mib: UInt64, _ group: String) -> SlimItem {
            SlimItem(id: "mem:test.\(n.lowercased())", tab: .memory, group: group, name: n, note: SlimText.pick("Sample note.", "示例说明。"), verdict: verdict, action: action, memory: mib << 20, running: true, bundleID: "test.\(n.lowercased())")
        }
        let one = SlimText.pick("Clipboard", "剪贴板"), two = SlimText.pick("Browsers", "浏览器")
        let idle = SlimText.pick("Open, not in use", "开着但没在用"), inUse = SlimText.pick("In use", "你在用的"), own = SlimText.pick("macOS itself", "系统自己的")
        report = SlimReport(scannedAt: Date(), diskAt: Date(), usageAt: Date())
        report.appsBytes = 120_000_000_000
        report.items = [app("Alpha", one, .keep, 4, running: true), app("Beta", one, .act, 60), app("Gamma", one, .act, 40), app("Delta", one, .ask, 30), app("Web", two, .keep, 900, running: true), app("Web Preview", two, .later, 200),
            open("Reader", .act, .quit, 640, idle), open("Chat", .ask, .quit, 2100, inUse), open("Editor", .ask, .quit, 900, inUse), open("WindowServer", .keep, .none, 1300, own), open("kernel", .keep, .none, 3100, own),
            SlimItem(id: "cpu:worker", tab: .cpu, group: SlimText.pick("Runs on its own", "自己一直在跑"), name: "worker", note: "PID 77", verdict: .ask, action: .end, memory: 9 << 20, cpuSeconds: 17_000, running: true, pid: 77, token: "77:1:1"),
            SlimItem(id: "disk:a", tab: .disk, group: SlimText.pick("Can be rebuilt", "能重建"), name: SlimText.pick("Package cache", "包缓存"), note: SlimText.pick("Downloads again.", "随时能重下。"), verdict: .act, action: .clear, bytes: 48 << 30, paths: ["/c"]),
            SlimItem(id: "disk:b", tab: .disk, group: SlimText.pick("Take a look", "要你看一眼"), name: SlimText.pick("Work files", "中间件"), note: SlimText.pick("Sample note.", "示例说明。"), verdict: .ask, action: .trash, bytes: 17 << 30, paths: ["/d"])]
    }
    func scan(_ mode: SlimScanner.Disk, previous: SlimReport?) -> SlimReport? { if case .all = mode { measured += 1 }; return report }
    func perform(_ item: SlimItem) -> SlimOutcome {
        calls.append("\(item.action.rawValue) \(item.name)")
        if fail { return SlimOutcome(id: item.id, ok: false, message: SlimText.pick("Sample: not allowed", "示例：没有权限")) }
        report.items.removeAll { $0.id == item.id }
        return SlimOutcome(id: item.id, ok: true, message: "", freed: item.bytes ?? item.memory ?? 0, trashed: item.action == .uninstall ? ["/T/\(item.name)": item.paths[0]] : [:], reopen: item.action == .quit ? item.bundleID : nil)
    }
    func restore(_ trashed: [String: String]) -> [String] { calls.append("restore " + trashed.values.sorted().joined(separator: " ")); return [] }
    func reopen(_ bundleIDs: [String]) -> ReopenResult { calls.append("reopen " + bundleIDs.joined(separator: " ")); return ReopenResult(opened: bundleIDs) }
    func choices() -> SlimChoices { saved }
    func save(_ choices: SlimChoices) { saved = choices }
}

extension HomeModel {
    /// The list, its buttons and its undo against the stub engine.
    static func selfTest(window: NSWindow) -> [String: Bool] {
        var checks: [String: Bool] = [:]
        let model = HomeModel(), stub = StubSlimEngine()
        model.engine = stub; model.window = window; model.load(stub.report)
        func settle() { let end = Date().addingTimeInterval(3); repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } while model.busy && Date() < end }
        let beta = "app:/Applications/Beta.app", gamma = "app:/Applications/Gamma.app", delta = "app:/Applications/Delta.app"
        checks["home.suggestions_cover_every_page"] = Set(model.suggested(.home).map(\.id)) == ["disk:a", beta, gamma, "mem:test.reader"] && model.suggested(.apps).map(\.id) == [beta, gamma] && model.suggested(.cpu).isEmpty
        checks["home.space_counts_disk_only"] = model.space == 48 << 30 + 100 << 20
        // An empty list before the scan is "not read yet", on no page "all done" (2027-01-02).
        let live = LiveReadings(), empty = HomeModel(), claims = ["完", "没有", "都退了", "done", "clear.", "Nothing", "No dup"]
        func claimed(_ page: HomePage) -> Bool {
            let pitch = Pitch.of(page, empty, live), said = pitch.head + pitch.line.replacingOccurrences(of: "量完", with: "").replacingOccurrences(of: "看完", with: "").replacingOccurrences(of: "is done", with: "")
            return pitch.done || pitch.button != nil || claims.contains { said.contains($0) }
        }
        empty.engine = stub; empty.load(nil)
        checks["home.nothing_read_yet_claims_nothing"] = HomePage.allCases.allSatisfy { !claimed($0) } && !Pitch.fact(.apps, empty, live).contains("0 ")
        empty.load(SlimReport(scannedAt: Date(), diskAt: nil, usageAt: Date()))
        checks["home.folders_not_measured_claims_nothing"] = !claimed(.home) && !claimed(.disk) && Pitch.of(.apps, empty, live).done
        empty.load(SlimReport(scannedAt: Date(), diskAt: Date(), usageAt: Date()))
        checks["home.read_and_empty_says_done"] = HomePage.allCases.allSatisfy { Pitch.of($0, empty, live).done }
        // Something done while the folders are still being measured: they are measured after it, not left at "measuring".
        let early = HomeModel(), second = StubSlimEngine(); var half = second.report; half.diskAt = nil
        early.engine = second; early.window = window; early.load(half); early.act([beta])
        let end = Date().addingTimeInterval(3)
        while early.reading(.home), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        checks["home.done_while_measuring_measures_again"] = second.measured == 1 && !early.reading(.home) && stub.measured == 0
        model.go(.apps)
        model.act([beta, gamma]); settle()
        checks["home.uninstall_says_trash_and_counts"] = stub.calls == ["uninstall Beta", "uninstall Gamma"] && model.canUndo && model.suggested(.apps).isEmpty && model.toast?.contains("2") == true && model.done.count == 2
        window.undoManager?.undo(); settle()
        checks["home.undo_puts_back"] = stub.calls.last == "restore /Applications/Beta.app /Applications/Gamma.app" && model.done.isEmpty
        model.decide("keep", [delta])
        checks["home.keep_is_remembered"] = model.item(delta)?.verdict == .keep && stub.saved.active(delta) == "keep"
        window.undoManager?.undo(); settle()
        checks["home.keep_undo"] = model.item(delta)?.verdict == .ask && stub.saved.active(delta) == nil
        model.go(.memory); model.act(["mem:test.reader"]); settle()
        checks["home.quit_can_be_reopened"] = stub.calls.last == "quit Reader" && model.canUndo
        model.undo(); settle()
        checks["home.undo_reopens"] = stub.calls.last == "reopen test.reader"
        let before = stub.calls.count
        model.act(["mem:test.windowserver"]); settle()
        checks["home.system_rows_do_nothing"] = stub.calls.count == before
        model.go(.disk)
        var asked = "", go: (() -> Void)?
        model.confirm = { asked = $1; go = $2 }
        model.act(["disk:a"])
        checks["home.clear_asks_first"] = stub.calls.count == before && asked.contains(SlimText.pick("Package cache", "包缓存"))
        go?(); settle()
        checks["home.clear_has_no_undo"] = stub.calls.last?.hasPrefix("clear") == true && !model.canUndo
        stub.fail = true
        model.selection.set(["disk:b"]); model.act(["disk:b"]); settle()
        checks["home.failure_keeps_ticks_and_says_why"] = model.selection.contains("disk:b") && model.toast?.contains(SlimText.pick("not allowed", "没有权限")) == true
        return checks
    }

    /// The window page by page, and the panel: made-up rows, or the report named by LITEGAUGE_SLIM_REPORT with this Mac's readings.
    static func pictures(live: LiveReadings) -> [(name: String, view: NSView)] {
        let stub = StubSlimEngine()
        if let path = ProcessInfo.processInfo.environment["LITEGAUGE_SLIM_REPORT"], let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
           let report = try? SlimStore.decoder.decode(SlimReport.self, from: data) { stub.report = report; stub.saved = SlimChoices.load() }
        func model() -> HomeModel { let model = HomeModel(); model.engine = stub; model.load(stub.report); return model }
        var out = HomePage.allCases.map { page in (name: "native-ui-home-\(page.rawValue).png", view: HomeWindowController.picture(page, model: model(), live: live)) }
        out.append(("native-ui-home-small.png", HomeWindowController.picture(.home, model: model(), live: live, size: NSSize(width: 1080, height: 640))))
        let ticked = model(); let view = HomeWindowController.picture(.apps, model: ticked, live: live)
        ticked.selection.set(ticked.suggested(.apps).map(\.id)); out.append(("native-ui-home-ticked.png", view))
        out.append(("native-ui-panel.png", Offscreen.host(MenuPanel(model: model(), live: live))))
        for (name, report) in [("unread", nil), ("measuring", SlimReport(scannedAt: Date(), diskAt: nil, usageAt: Date()))] as [(String, SlimReport?)] {
            let early = HomeModel(); early.engine = stub; early.load(report)
            out.append(("native-ui-home-\(name).png", HomeWindowController.picture(.home, model: early, live: live)))
            out.append(("native-ui-panel-\(name).png", Offscreen.host(MenuPanel(model: early, live: live))))
        }
        let asking = model(); asking.question = .init(title: SlimText.pick("Clear 1 item(s)?", "清掉这 1 项？"), text: SlimText.pick("Package cache (52 GB)\n\nThis cannot be undone.", "包缓存（52 GB）\n\n这一步不能撤销。"), go: {})
        out.append(("native-ui-panel-question.png", Offscreen.host(MenuPanel(model: asking, live: live))))
        return out
    }
}

// In-process UI self-test: the real menu, panel, window and indicator are built offscreen and their action
// code paths are called directly. No status item, visible window, focus change or synthesized input.
extension AppDelegate {
    @MainActor func runUISelfTest(outDir: URL) -> Bool {
        var checks: [String: Bool] = [:], screenshots: [String] = []
        func wait(_ seconds: Double, until done: () -> Bool) -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            return done()
        }
        func inked(_ rep: NSBitmapImageRep, _ name: String) -> Int {
            try? rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent(name)); screenshots.append(name)
            var ink = 0
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) { for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
                if let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.1 { ink += 1 } } }
            return ink
        }
        func png(_ view: NSView, _ name: String) -> Int {
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            return inked(rep, name)
        }
        let keyWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        keyWindow.isReleasedWhenClosed = false
        func key(_ code: UInt16, _ characters: String, flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: keyWindow.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        }

        // MARK: The menu behind a right click
        let stub = StubSlimEngine()
        home.engine = stub; home.load(stub.report)
        buildMenu(); buildPanel()
        let items = menu.items
        func item(_ title: String) -> NSMenuItem? { items.first { $0.title == title } }
        let refresh = item(String(localized: "立即刷新")), quit = item(String(localized: "退出轻仪")), open = item(SlimText.pick("Open LiteGauge", "打开轻仪"))
        let activity = item(String(localized: "打开活动监视器…")), diagnose = item(String(localized: "资源建议与自动处理…")), auto = item(String(localized: "内存超预算时自动处理"))
        checks["menu_structure"] = items.first === open && items.last === quit && Set(items.map(\.title).filter { !$0.isEmpty }).count == items.filter { !$0.title.isEmpty }.count
            && [refresh, activity, diagnose, auto].allSatisfy { $0 != nil }
        checks["shortcuts_cmd_r_q"] = refresh?.keyEquivalent == "r" && quit?.keyEquivalent == "q"
            && refresh?.keyEquivalentModifierMask == .command && quit?.keyEquivalentModifierMask == .command
        checks["actions_wired"] = [open, refresh, quit, activity, diagnose, auto, linkItem, clockItem, airItem, miniItem].allSatisfy { item in
            guard let item, let action = item.action, let target = item.target as? NSObject else { return false }
            return target === self && target.responds(to: action) }
        checks["menubar_switches_follow_policy"] = clockItem?.state == (showsClock ? .on : .off) && airItem?.state == (showsAir ? .on : .off) && miniItem?.state == (showsMini ? .on : .off)
        let shortcutSuite = ProductLifecycle.isolatedSuitePrefix + "panel-" + UUID().uuidString
        if let preferences = UserDefaults(suiteName: shortcutSuite) {
            let shortcut = RefreshShortcut.make(defaults: preferences)
            refreshShortcut = shortcut
            shortcut.setEnabled(false); refreshMenuShortcut()
            checks["refresh_shortcut_off"] = refresh?.keyEquivalent == "" && makePanel().refreshKey == nil
            try? shortcut.setBinding(.init(key: "r", modifiers: [.command, .shift]), enable: true); refreshMenuShortcut()
            checks["refresh_shortcut_rebound"] = refresh?.keyEquivalent == "r" && refresh?.keyEquivalentModifierMask == [.command, .shift] && makePanel().refreshKey == "⇧⌘R"
            try? shortcut.setBinding(.init(key: "r", modifiers: .command)); refreshMenuShortcut()
            refreshShortcut = nil
            UserDefaults.standard.removePersistentDomain(forName: shortcutSuite)
        }
        // The main menu: five pages with ⌘1–⌘5 under 显示, each opening that page.
        MainMenu.install(quit: #selector(NSApplication.terminate(_:)), diagnose: #selector(openDiagnosis), page: #selector(openPage(_:)), target: self)
        let view = NSApp.mainMenu?.items.compactMap(\.submenu).first { $0.title == SlimText.pick("View", "显示") }
        checks["main_menu_pages"] = view?.items.map(\.title) == HomePage.allCases.map(\.title) && view?.items.map(\.keyEquivalent) == ["1", "2", "3", "4", "5"] && view?.items.allSatisfy { $0.target === self } == true

        // MARK: The panel
        checks["panel_initial_reading"] = live.snapshot == nil
        panelWillOpen()
        checks["open_samples_panel"] = wait(5) { live.snapshot?.memory != nil && live.snapshot?.disk != nil }
        let firstDisk = live.snapshot?.disk?.sampledAt
        Thread.sleep(forTimeInterval: 1.1)
        // "立即刷新" (⌘R) dispatches this action; call it the same way AppKit's menu would.
        if let refresh, let action = refresh.action { NSApp.sendAction(action, to: refresh.target, from: refresh) }
        checks["refresh_updates_cpu_and_disk"] = wait(5) { live.snapshot?.cpuPercent != nil && (live.snapshot?.disk?.sampledAt ?? .distantPast) > (firstDisk ?? .distantFuture) }
        // Something that cannot be undone is asked about inside the panel; the answer there does it.
        home.act(["disk:a"])
        let waiting = home.question != nil && stub.calls.isEmpty
        if let question = home.question { home.question = nil; question.go() }
        checks["panel_asks_then_acts"] = waiting && wait(5) { !home.busy && stub.calls == ["clear " + SlimText.pick("Package cache", "包缓存")] }
        let reading = live.snapshot
        panelDidClose()
        checks["panel_close_drops_the_question"] = home.confirm == nil && home.question == nil
        let before = latest?.sampledAt
        Thread.sleep(forTimeInterval: 0.2)
        requestSample(forceDisk: false)
        checks["closed_panel_stops_updates"] = wait(5) { latest?.sampledAt != before } && live.snapshot?.sampledAt == reading?.sampledAt
        for (k, v) in HomeModel.selfTest(window: NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)) { checks[k] = v }

        // Every picture at once: each is laid out in its own never-shown window, then they settle together.
        let shownLive = LiveReadings(); shownLive.snapshot = reading; shownLive.sessions = SessionSummary.read()
        let pictures = HomeModel.pictures(live: shownLive).map { name, view -> (String, NSView, NSWindow) in
            let holder = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: true)
            holder.isReleasedWhenClosed = false; holder.appearance = NSAppearance(named: .aqua); holder.contentView = view; view.layoutSubtreeIfNeeded()
            return (name, view, holder)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        for (name, view, _) in pictures { view.layoutSubtreeIfNeeded(); checks["picture.\(name)"] = png(view, name) > 1000 }
        checks["panel_width"] = pictures.filter { $0.0.contains("panel") }.allSatisfy { $0.1.frame.width == MenuPanel.width && $0.1.frame.height > ($0.0.contains("unread") || $0.0.contains("measuring") ? 320 : 420) && $0.1.frame.height < 900 }
        checks["offscreen_windows_never_visible"] = pictures.allSatisfy { !$0.2.isVisible } && !popover.isShown

        // MARK: The menu-bar item
        func fixture(_ cpu: Double?, _ pressure: String, _ used: UInt64, _ available: UInt64) -> MetricsSnapshot {
            MetricsSnapshot(sampledAt: Date(timeIntervalSince1970: 1000), cpuPercent: cpu,
                memory: MemoryReading(totalBytes: 1000, usedBytes: used, compressedBytes: 0, swapUsedBytes: 0, pressure: pressure),
                disk: DiskReading(volume: String(localized: "启动磁盘"), totalBytes: 1000, availableBytes: available, sampledAt: Date(timeIntervalSince1970: 1000)), errors: [])
        }
        let normalText = String(localized: "正常"), tight = String(localized: "紧张"), raised = String(localized: "偏高")
        let threeOfSix = SessionSummary(ok: true, state: "fresh", mainSessions: 6, subagents: 2, working: 3, waiting: 0, idle: 3, unknown: 0)
        let normal = fixture(18, normalText, 620, 260), mixed = fixture(18, tight, 940, 80)
        /// Pixels that carry a colour instead of the menu bar's ink.
        func tinted(_ rep: NSBitmapImageRep) -> Int {
            var count = 0
            for x in 0..<rep.pixelsWide { for y in 0..<rep.pixelsHigh {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.5 else { continue }
                if max(c.redComponent, c.greenComponent, c.blueComponent) - min(c.redComponent, c.greenComponent, c.blueComponent) > 0.15 { count += 1 }
            } }
            return count
        }
        func draw(_ values: StatusRenderer.Values, _ name: String) -> NSBitmapImageRep {
            let reps = StatusRenderer.image(values).representations.compactMap { $0 as? NSBitmapImageRep }, rep = reps[0], width = Int(StatusRenderer.size(for: values).width)
            _ = inked(reps[1], "native-ui-menubar-\(name)-1x.png")
            checks["status_\(name)_renders"] = inked(rep, "native-ui-menubar-\(name).png") > 60 && reps.map(\.pixelsWide) == [width * 2, width] && reps.map(\.pixelsHigh) == [Int(StatusRenderer.height) * 2, Int(StatusRenderer.height)]
            return rep
        }
        func values(_ snapshot: MetricsSnapshot?, _ sessions: SessionSummary = threeOfSix, dark: Bool = false, clock: Bool = false, now: Date = Date()) -> StatusRenderer.Values {
            .init(mini: .local(snapshot), sessions: SessionSummary(hosts: ["mini": sessions]), dark: dark, showsClock: clock, now: now)
        }
        /// The level a bar shows, read from the picture on a 1× screen two points above its foot; nil when that is no level's colour.
        func levels(_ values: StatusRenderer.Values) -> [MetricLevel?] {
            let rep = StatusRenderer.image(values).representations.compactMap { $0 as? NSBitmapImageRep }.last!
            return (0..<3).map { index in
                // The bytes are sRGB, but colorAt labels them as calibrated RGB, so they are compared without a conversion.
                guard let c = rep.colorAt(x: index * 21 + 3, y: 18) else { return nil }
                return [MetricLevel.normal, .warning, .critical].first { level in
                    let want = StatusRenderer.color(level, dark: values.dark)
                    return abs(want.redComponent - c.redComponent) + abs(want.greenComponent - c.greenComponent) + abs(want.blueComponent - c.blueComponent) < 0.03
                }
            }
        }
        /// Rows of full colour in the first bar: how far it is filled, 0 to 20.
        func filled(_ percent: Double?) -> Int {
            let rep = StatusRenderer.image(values(fixture(percent, normalText, 620, 260), dark: true)).representations.compactMap { $0 as? NSBitmapImageRep }.last!
            return (0..<rep.pixelsHigh).filter { y in rep.colorAt(x: 1, y: y).map { $0.alphaComponent > 0.95 } == true }.count
        }
        for dark in [false, true] {
            let mode = dark ? "dark" : "light"
            _ = draw(values(normal, dark: dark), "normal-\(mode)"); _ = draw(values(mixed, dark: dark), "mixed-\(mode)")
            _ = draw(values(fixture(96, raised, 940, 10), dark: dark), "critical-\(mode)")
            checks["status_green_when_normal_\(mode)"] = levels(values(normal, dark: dark)) == [.normal, .normal, .normal]
            checks["status_colour_follows_each_level_\(mode)"] = levels(values(mixed, dark: dark)) == [.normal, .critical, .warning]
                && levels(values(fixture(96, raised, 940, 10), dark: dark)) == [.critical, .warning, .critical]
            checks["status_plain_when_missing_\(mode)"] = tinted(draw(values(nil, SessionSummary(), dark: dark), "missing-\(mode)")) == 0
        }
        _ = draw(values(fixture(0, normalText, 0, 1000)), "bars-0"); _ = draw(values(fixture(100, tight, 1000, 0)), "bars-100")
        // Corner rows are cut by the rounding, so the column next to the edge counts a little less than the bar's height.
        let heights = [0, 30, 50, 80].map { filled($0) }
        checks["status_bars_fill_from_the_bottom"] = heights[0] == 0 && zip(heights, heights.dropFirst()).allSatisfy { $0 < $1 } && filled(nil) == 0
        // What is written: the picture on a 1× screen, all three bars at the same percentage.
        func small(_ percent: UInt64, _ sessions: SessionSummary = threeOfSix) -> NSBitmapImageRep {
            StatusRenderer.image(values(fixture(Double(percent), normalText, percent * 10, 1000 - percent * 10), sessions, dark: true)).representations.compactMap { $0 as? NSBitmapImageRep }.last!
        }
        func pixels(_ rep: NSBitmapImageRep, _ xs: Range<Int>, _ ys: ClosedRange<Int>, _ match: (NSColor) -> Bool) -> Int {
            xs.reduce(0) { sum, x in sum + ys.filter { y in rep.colorAt(x: x, y: y).map(match) == true }.count }
        }
        let white: (NSColor) -> Bool = { min($0.redComponent, $0.greenComponent, $0.blueComponent) > 0.75 && $0.alphaComponent > 0.9 }
        let purple: (NSColor) -> Bool = { $0.alphaComponent > 0.5 && $0.blueComponent > $0.greenComponent + 0.1 }
        let half = small(50), most = small(58), nearly = small(99), whole = small(100), starts = [0, 21, 42]
        // Processor 99 and 100 are red, memory and disk keep their own level; white digits all the same.
        checks["status_writes_each_percentage"] = starts.allSatisfy { x in
            pixels(half, x..<(x + 18), 4...11, white) > 12 && pixels(half, x..<(x + 18), 13...18, white) > 3
                && (x..<(x + 18)).contains { column in (4...11).contains { half.colorAt(x: column, y: $0) != most.colorAt(x: column, y: $0) } } }
        checks["status_text_stays_inside_its_bar"] = [half, most, nearly, whole].allSatisfy { rep in pixels(rep, 18..<21, 0...21) { $0.alphaComponent > 0 } + pixels(rep, 39..<42, 0...21) { $0.alphaComponent > 0 } + pixels(rep, 60..<65, 0...21) { $0.alphaComponent > 0 } == 0 }
        checks["status_full_only_at_100"] = starts.allSatisfy { x in (nearly.colorAt(x: x + 9, y: 1)?.alphaComponent ?? 1) < 0.6 && (whole.colorAt(x: x + 9, y: 1)?.alphaComponent ?? 0) > 0.95 }
        let counts = [threeOfSix, SessionSummary(state: "partial", working: 3), SessionSummary(ok: true, state: "fresh", mainSessions: 128, working: 112)].map { small(50, $0) }
        checks["status_writes_ai_counts"] = counts.allSatisfy { pixels($0, 65..<79, 0...9, purple) > 5 && pixels($0, 65..<79, 13...21, purple) > 3 }
            && pixels(small(50, SessionSummary()), 65..<79, 0...21, purple) == 0
        let base = values(fixture(18.001, normalText, 940, 260)), same = values(fixture(18.002, normalText, 940, 260)), pressed = values(fixture(18.001, tight, 940, 260))
        let fourOfSix = SessionSummary(ok: true, state: "fresh", mainSessions: 6, working: 4)
        checks["status_updates_on_pressure_without_value_change"] = base != pressed && pressed.change(from: base) == .state
        checks["status_skips_changes_below_visible_resolution"] = base == same
        // One in the last shown digit keeps the picture; two waits for the second sample; a level or the AI ratio is drawn at once.
        checks["status_keeps_picture_on_last_digit_wobble"] = values(fixture(19.001, normalText, 940, 260)).change(from: base) == .same
        checks["status_number_waits_and_state_does_not"] = values(fixture(20.001, normalText, 940, 260)).change(from: base) == .numbers && values(fixture(18.001, normalText, 940, 260), fourOfSix).change(from: base) == .state
        checks["status_width_never_moves"] = Set([values(fixture(8, normalText, 940, 260)), values(fixture(100, tight, 1000, 0)), values(nil, SessionSummary()), values(normal, SessionSummary(ok: true, state: "fresh", mainSessions: 15, working: 12))]
            .map { StatusRenderer.size(for: $0).width }) == [79]
        // The disk is read once a minute: its number follows every step, the other two wait for a second point.
        checks["status_disk_number_is_exact"] = values(fixture(18.001, normalText, 940, 250)).change(from: base) == .numbers && values(fixture(18.001, normalText, 950, 260)).change(from: base) == .same
        checks["status_partial_and_missing_are_distinct"] = values(nil, SessionSummary(state: "partial", working: 3)).ratio == "3/?" && values(nil, SessionSummary()).ratio == "—"
        // Two machines, the clock and the switches.
        let pair = SessionSummary(hosts: ["air": threeOfSix, "mini": SessionSummary(ok: true, state: "fresh", mainSessions: 7, working: 1)]), clockAt = Date(timeIntervalSince1970: 0)
        func both(air: Bool, mini: Bool, clock: Bool, sessions: SessionSummary = pair) -> StatusRenderer.Values {
            .init(air: air ? .local(normal) : nil, mini: .local(mixed), showsMini: mini, sessions: sessions, dark: false, showsClock: clock, now: clockAt)
        }
        let miniClock = both(air: false, mini: true, clock: true), miniOnly = both(air: false, mini: true, clock: false), two = both(air: true, mini: true, clock: false), airOnly = both(air: true, mini: false, clock: false)
        checks["clock_is_utc_plus_8"] = miniClock.clock == "Thu Jan 1 8:00 AM" && StatusRenderer.clockWidth < 200
        checks["mini_ai_from_mini_host"] = miniClock.ratio == "1/7" && miniClock.mini?.name == ""
        var changed = pair; changed.hosts["air"] = SessionSummary(ok: true, state: "fresh", mainSessions: 9, working: 9)
        checks["air_changes_do_not_touch_menubar"] = miniClock == both(air: false, mini: true, clock: true, sessions: changed)
        checks["names_only_when_two_are_shown"] = two.air?.name == "Air" && two.mini?.name == "Mini" && two.air?.ratio == "3/6"
        checks["switches_change_the_width"] = StatusRenderer.size(for: two).width > StatusRenderer.size(for: miniOnly).width && StatusRenderer.size(for: miniClock).width == StatusRenderer.size(for: miniOnly).width + StatusRenderer.gap + StatusRenderer.clockWidth
        checks["mini_switch_drops_mini"] = airOnly.mini == nil && airOnly.air != nil && both(air: false, mini: false, clock: false).mini != nil
        let offline = StatusRenderer.Values(mini: MiniResources(state: "stale"), sessions: SessionSummary(hosts: ["air": threeOfSix]), dark: false, now: clockAt)
        checks["mini_offline_clears_slot_keeps_clock"] = offline.ratio == "—" && offline.mini?.cpu.points == nil && offline.clock == miniClock.clock
        for (name, values) in [("mini-clock", miniClock), ("two", two), ("air-only", airOnly), ("offline", offline)] { _ = draw(values, name) }
        let appearanceWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 160, height: 24), styleMask: [.borderless], backing: .buffered, defer: false)
        appearanceWindow.isReleasedWhenClosed = false
        let appearanceButton = NSButton(frame: NSRect(x: 0, y: 0, width: 160, height: 24))
        appearanceWindow.contentView = appearanceButton
        appearanceWindow.appearance = NSAppearance(named: .aqua)
        let appearanceProbe = StatusAppearanceObserver(frame: appearanceButton.bounds)
        var appearanceChanges = 0
        appearanceProbe.changed = { appearanceChanges += 1 }
        appearanceButton.addSubview(appearanceProbe)
        let lightChanges = appearanceChanges
        appearanceWindow.appearance = NSAppearance(named: .darkAqua)
        checks["status_appearance_follows_button"] = wait(1) { appearanceChanges > lightChanges && StatusRenderer.isDark(appearanceButton.effectiveAppearance) }
        checks["status_appearance_probe_preserves_clicks"] = appearanceProbe.hitTest(NSPoint(x: 10, y: 10)) == nil
        appearanceWindow.close()
        // The title follows the live Mini reading: a percentage when Mini answers, "—" while it is offline.
        let shownMini = localRole == "mini" ? MiniResources.local(latest) : latestPeer
        // Which groups the title has follows this Mac's own menu-bar switches.
        checks["indicator_tracks_reading"] = lastTitle.contains("Mini：CPU " + (shownMini.cpuPercent == nil ? MetricFormat.percent(nil) : ""))
            && (shownMini.cpuPercent == nil || lastTitle.range(of: #"Mini：CPU \d+%"#, options: .regularExpression) != nil)
            && lastTitle.contains("AI " + latestSessions.forHost("mini").menuBarRatio)
            && lastTitle.contains(String(localized: "东八区 ")) == showsClock && lastTitle.contains("Air：") == showsAir

        // MARK: Tally
        let fixtureApp = outDir.appendingPathComponent("navigation-fixture.app", isDirectory: true), contents = fixtureApp.appendingPathComponent("Contents", isDirectory: true)
        // A rerun into the same folder must start without the previous run's Info.plist, or "missing" never shows.
        try? FileManager.default.removeItem(at: fixtureApp)
        try? FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        func navigationInfo(_ scheme: String) {
            let info: [String: Any] = ["CFBundleIdentifier": "cyou.tianli.Tally", "CFBundleURLTypes": [["CFBundleURLSchemes": [scheme]]]]
            try? PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        }
        checks["session_navigation_missing_app"] = SessionNavigation.availability(at: fixtureApp) == "tallyMissing"
        navigationInfo("other")
        checks["session_navigation_rejects_other_scheme"] = SessionNavigation.availability(at: fixtureApp) == "routeMissing"
        navigationInfo("tally")
        checks["session_navigation_accepts_tally"] = SessionNavigation.availability(at: fixtureApp) == nil && SessionNavigation.url.absoluteString == "tally://open"

        // Sleep, screen sleep and lock each pause sampling; sampling resumes only when all clear.
        startTimer()
        setPaused(true, reason: "lock"); setPaused(true, reason: "screen")
        let paused = timer == nil
        setPaused(false, reason: "screen")
        let stillPaused = timer == nil
        setPaused(false, reason: "lock")
        checks["pause_resume"] = paused && stillPaused && timer != nil
        timer?.cancel(); timer = nil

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
        screenshots += ["native-ui-settings-off.png", "native-ui-settings.png", "native-ui-settings-dark.png"]
        let result: [String: Any] = ["ok": ok, "checks": checks, "screenshots": screenshots,
            "not_covered": ["physical menu-bar click and popover presentation", "opening Activity Monitor", "actual quit", "real sleep/wake notifications"],
            "scope": "Complete production window and panel views, AppKit in-process actions, never-ordered windows; no activation or synthetic input"]
        if let data = try? JSONSerialization.data(withJSONObject: result, options: .sortedKeys) { print(String(decoding: data, as: UTF8.self)) }
        return ok
    }
}
