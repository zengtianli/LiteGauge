import AppKit
import SwiftUI
import UniformTypeIdentifiers

// What the main window and the menu-bar panel share: the last reading, what was decided, what was just done and how to
// put it back. Reading and acting is Slim.swift, the same code `litegauge slim` runs.

protocol SlimEngine {
    func scan(_ mode: SlimScanner.Disk, previous: SlimReport?) -> SlimReport?
    func perform(_ item: SlimItem) -> SlimOutcome
    func restore(_ trashed: [String: String]) -> [String]
    func reopen(_ bundleIDs: [String]) -> ReopenResult
    func choices() -> SlimChoices
    func save(_ choices: SlimChoices)
}

struct LiveSlimEngine: SlimEngine {
    init() { SlimReader.openApps = Self.openApps }
    static func openApps() -> [SlimOpenApp] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard let path = app.bundleURL?.path, let id = app.bundleIdentifier else { return nil }
            return SlimOpenApp(path: path, bundleID: id, name: app.localizedName ?? id, regular: app.activationPolicy == .regular, front: app.isActive, launched: app.launchDate)
        }
    }
    func scan(_ mode: SlimScanner.Disk, previous: SlimReport?) -> SlimReport? {
        guard let report = SlimScanner.scan(disk: mode, previous: previous) else { return nil }
        try? SlimStore.write(report, SlimStore.reportURL)
        return report
    }
    /// Quits normally through the same path as「正常关闭」, so protected apps stay protected. nil = it is gone.
    static func close(_ id: String) -> String? {
        do {
            let result = try LiveDiagnosisEngine().close([id])
            if result.apps.contains(where: { $0.bundleID == id && $0.result == "closed" }) { return nil }
            if result.apps.contains(where: { $0.result == "pending_save" }) { return SlimText.pick("It is asking about unsaved work.", "它停在保存提示，没关。") }
            return result.message
        } catch { return (error as? ResourceActionError)?.message ?? error.localizedDescription }
    }
    func perform(_ item: SlimItem) -> SlimOutcome {
        if item.action == .reveal || (item.action == .uninstall && item.paths.contains(where: SlimFiles.needsAdministrator)) { DispatchQueue.main.async { HomeModel.reveal(item) } }
        return SlimFiles.perform(item, closing: Self.close)
    }
    func restore(_ trashed: [String: String]) -> [String] { SlimFiles.restore(trashed) }
    func reopen(_ bundleIDs: [String]) -> ReopenResult { AppReopener.reopen(bundleIDs) }
    func choices() -> SlimChoices { SlimChoices.load() }
    func save(_ choices: SlimChoices) { try? SlimStore.write(choices, SlimChoices.url) }
}

enum Amount {
    /// Disk, as Finder counts it.
    static func disk(_ bytes: UInt64?) -> String {
        guard let bytes else { return "—" }
        let g = Double(bytes) / 1e9
        if g >= 1000 { return String(format: "%.2f TB", g / 1000) }
        return g >= 10 ? String(format: "%.0f GB", g) : g >= 1 ? String(format: "%.1f GB", g) : String(format: "%.0f MB", max(bytes == 0 ? 0 : 1, Double(bytes) / 1e6))
    }
    /// Memory, in the units the Mac is sold in.
    static func memory(_ bytes: UInt64?) -> String {
        guard let bytes else { return "—" }
        let g = Double(bytes) / 1_073_741_824
        return g >= 0.95 ? String(format: "%.1f GB", g) : String(format: "%.0f MB", Double(bytes) / 1_048_576)
    }
    static func time(_ seconds: Double?) -> String {
        guard let seconds else { return "—" }
        return seconds >= 3600 ? String(format: SlimText.pick("%.1f h", "%.1f 小时"), seconds / 3600) : SlimText.pick("\(max(1, Int(seconds / 60))) min", "\(max(1, Int(seconds / 60))) 分钟")
    }
    static func of(_ item: SlimItem) -> String {
        switch item.tab {
        case .memory: return memory(item.memory)
        case .cpu: return time(item.cpuSeconds)
        default: return disk(item.bytes)
        }
    }
    static func weight(_ item: SlimItem) -> Double {
        switch item.tab {
        case .memory: return Double(item.memory ?? 0)
        case .cpu: return item.cpuSeconds ?? 0
        default: return Double(item.bytes ?? 0)
        }
    }
    static func total(_ items: [SlimItem]) -> String {
        switch items.first?.tab {
        case .memory?: return memory(items.reduce(0) { $0 + ($1.memory ?? 0) })
        case .cpu?: return time(items.reduce(0) { $0 + ($1.cpuSeconds ?? 0) })
        default: return disk(items.reduce(0) { $0 + ($1.bytes ?? 0) })
        }
    }
}

enum HomePage: String, CaseIterable, Identifiable {
    case home, disk, memory, cpu, apps
    var id: String { rawValue }
    var tab: SlimItem.Tab? { self == .home ? nil : SlimItem.Tab(rawValue: rawValue) }
    var title: String {
        switch self {
        case .home: return SlimText.pick("Home", "首页")
        case .disk: return SlimText.pick("Disk", "硬盘")
        case .memory: return SlimText.pick("Memory", "内存")
        case .cpu: return SlimText.pick("Processor", "处理器")
        case .apps: return SlimText.pick("Apps", "应用")
        }
    }
    var symbol: String {
        switch self {
        case .home: return "desktopcomputer"
        case .disk: return "internaldrive"
        case .memory: return "memorychip"
        case .cpu: return "cpu"
        case .apps: return "square.grid.2x2"
        }
    }
    var art: String { self == .home ? "mini" : self == .memory ? "mem" : rawValue }
    var tone: Tone {
        switch self {
        case .home: return .green
        case .disk: return .blue
        case .memory: return .purple
        case .cpu: return .orange
        case .apps: return .pink
        }
    }
}

/// The same numbers the menu bar shows, handed over on its own 2-second tick while the window or the panel is open.
final class LiveReadings: ObservableObject {
    static let shared = LiveReadings()
    @Published var snapshot: MetricsSnapshot?
    @Published var sessions = SessionSummary()
    var cpu: Double { snapshot?.cpuPercent ?? 0 }
    var memoryTotal: UInt64 { snapshot?.memory?.totalBytes ?? ProcessInfo.processInfo.physicalMemory }
    var memoryUsed: UInt64 { snapshot?.memory?.usedBytes ?? 0 }
    var swap: UInt64 { snapshot?.memory?.swapUsedBytes ?? 0 }
    var diskTotal: UInt64 { snapshot?.disk?.totalBytes ?? 0 }
    var diskFree: UInt64 { snapshot?.disk?.availableBytes ?? 0 }
    /// What is wrong, in words; empty = nothing.
    var trouble: [String] {
        var out: [String] = []
        if let level = snapshot?.memory?.displayLevel, level != .normal { out.append(SlimText.pick("memory is tight", "内存吃紧")) }
        if let level = snapshot?.disk?.level, level != .normal { out.append(SlimText.pick("the disk is nearly full", "硬盘快满了")) }
        if let level = snapshot?.power?.level, level != .normal { out.append(SlimText.pick("supply voltage is low", "供电偏低")) }
        return out
    }
}

@MainActor final class HomeModel: ObservableObject {
    static let shared = HomeModel()
    struct Done: Identifiable, Equatable { let item: SlimItem; let outcome: SlimOutcome; let batch: Int; var id: String { item.id } }
    struct Group: Identifiable {
        let id: String
        let title: String
        let items: [SlimItem]
        let tone: Tone
        /// Nothing here can be acted on: drawn small.
        var calm = false
        var suggested: [SlimItem] { items.filter { $0.verdict == .act && $0.action != .none } }
    }
    struct Question { let title: String; let text: String; let go: () -> Void }

    @Published private(set) var report: SlimReport?
    @Published private(set) var choices = SlimChoices()
    @Published private(set) var page: HomePage = .home
    @Published var focus: String?
    @Published private(set) var toast: String?
    @Published private(set) var canUndo = false
    @Published private(set) var busy = false
    @Published private(set) var scanning = ""
    @Published private(set) var done: [Done] = []
    /// Waiting for a yes inside the menu-bar panel; the window asks with a sheet.
    @Published var question: Question?
    let selection = BatchSelection()
    var engine: SlimEngine = LiveSlimEngine()
    weak var window: NSWindow?
    /// Answers「真的清吗」; the offscreen self-test and the panel inject it, a click in the window gets the sheet.
    var confirm: ((String, String, @escaping () -> Void) -> Void)?
    private var undoAction: (() -> Void)?
    private var batch = 0
    private var toastClock: DispatchWorkItem?
    private let work = DispatchQueue(label: "cyou.tianli.litegauge.home", qos: .userInitiated)

    // MARK: Reading

    func load(_ report: SlimReport?) {
        withAnimation(.spring(response: 0.42, dampingFraction: 0.9)) { self.report = report; choices = engine.choices() }
        selection.keep(only: Set(groups(page).flatMap(\.items).map(\.id)))
    }

    /// Shows the last result at once, then reads apps and processes, then walks the big folders.
    func refresh(disk: Bool = true) {
        guard scanning.isEmpty, !busy else { return }
        if report == nil { load(SlimStore.report()) }
        scanning = SlimText.pick("Reading apps and processes…", "正在读应用和进程…")
        let engine = self.engine, previous = report
        work.async {
            let quick = engine.scan(.none, previous: previous)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let quick, !self.busy { self.load(quick) }
                guard disk else { self.scanning = ""; return }
                self.scanning = SlimText.pick("Measuring folders…", "正在量硬盘…")
                self.work.async {
                    let full = engine.scan(.all, previous: quick ?? previous)
                    DispatchQueue.main.async { [weak self] in if let full, self?.busy == false { self?.load(full) }; self?.scanning = "" }
                }
            }
        }
    }
    /// Opening the window or the panel: apps and processes again after a minute, folders after an hour.
    func refreshIfStale() {
        if report == nil { load(SlimStore.report()) }
        let disk = Date().timeIntervalSince(report?.diskAt ?? .distantPast) > 3600
        if disk || Date().timeIntervalSince(report?.scannedAt ?? .distantPast) > 60 { refresh(disk: disk) }
    }

    // MARK: What is on a page

    /// True while an empty list means "not read yet", never "nothing left to do": before the first scan on every page, and
    /// until the folders are measured where the answer depends on them. Apps and processes are complete after the quick scan.
    func reading(_ page: HomePage) -> Bool { report == nil || report?.diskAt == nil && (page == .home || page == .disk) }
    func item(_ id: String) -> SlimItem? { report?.items.first { $0.id == id }.map(settled) }
    /// The row as it stands after what was answered: kept and postponed rows are no longer suggested.
    private func settled(_ item: SlimItem) -> SlimItem {
        var item = item
        switch choices.active(item.id) { case "keep"?: item.verdict = .keep; case "later"?: item.verdict = .later; default: break }
        return item
    }
    func items(_ tab: SlimItem.Tab) -> [SlimItem] { (report?.items ?? []).filter { $0.tab == tab }.map(settled) }
    func suggested(_ page: HomePage) -> [SlimItem] {
        guard let tab = page.tab else {
            let memory = suggested(.memory), open = Set(memory.compactMap(\.bundleID))
            return suggested(.disk) + suggested(.apps) + memory + suggested(.cpu).filter { $0.bundleID.map { !open.contains($0) } ?? true }
        }
        return items(tab).filter { $0.verdict == .act && $0.action != .none }
    }
    /// Disk space the suggestions give back.
    var space: UInt64 { (suggested(.disk) + suggested(.apps)).reduce(0) { $0 + ($1.bytes ?? 0) } }
    var freed: UInt64 { done.filter { $0.item.tab == .disk || $0.item.tab == .apps }.reduce(0) { $0 + $1.outcome.freed } }
    var memoryNeeded: UInt64 { items(.memory).reduce(0) { $0 + ($1.memory ?? 0) } }

    static let appTones: [Tone] = [.pink, .blue, .purple, .teal, .yellow, .indigo, .orange, .sky, .lime, .green]
    private static let order: [SlimItem.Verdict: Int] = [.act: 0, .ask: 1, .later: 2, .keep: 3]
    private func sorted(_ items: [SlimItem]) -> [SlimItem] {
        items.sorted { a, b in
            let x = Self.order[a.verdict]!, y = Self.order[b.verdict]!
            return x != y ? x < y : Amount.weight(a) > Amount.weight(b)
        }
    }

    func groups(_ page: HomePage) -> [Group] {
        func largest(_ tab: SlimItem.Tab, _ count: Int) -> [SlimItem] { Array(items(tab).filter { $0.verdict == .ask && $0.action != .none }.sorted { Amount.weight($0) > Amount.weight($1) }.prefix(count)) }
        guard let tab = page.tab else {
            let all = suggested(.home)
            return [
                Group(id: "h-disk", title: SlimText.pick("Safe to clear", "放心清 · 都能重新下载"), items: sorted(all.filter { $0.tab == .disk }), tone: .blue),
                Group(id: "h-apps", title: SlimText.pick("Apps doing the same job", "重复的 App · 每类留一个"), items: sorted(all.filter { $0.tab == .apps }), tone: .pink),
                Group(id: "h-open", title: SlimText.pick("Open but not in use", "开着但没在用"), items: sorted(all.filter { $0.tab == .memory || $0.tab == .cpu }), tone: .purple),
                Group(id: "h-ask-disk", title: SlimText.pick("Largest on disk, take a look", "硬盘里最大的，你看一眼"), items: largest(.disk, 6), tone: .yellow),
                Group(id: "h-ask-memory", title: SlimText.pick("Largest in memory, take a look", "内存里最大的，你看一眼"), items: largest(.memory, 5), tone: .orange),
            ].filter { !$0.items.isEmpty }
        }
        var names: [String] = []
        let all = items(tab)
        for item in all where !names.contains(item.group) { names.append(item.group) }
        var out = names.map { name in all.filter { $0.group == name } }
        if tab == .apps { out.sort { a, b in
            func weight(_ list: [SlimItem]) -> Int { -list.filter { $0.verdict == .act }.count * 1000 - list.filter { $0.verdict == .ask }.count * 30 - list.count }
            return weight(a) == weight(b) ? a[0].group < b[0].group : weight(a) < weight(b)
        } }
        return out.enumerated().map { index, list in
            let calm = !list.contains { $0.action != .none }, name = list[0].group
            let tone: Tone
            switch tab {
            case .apps: tone = Self.toneOf[name] ?? Self.appTones[index % Self.appTones.count]; Self.toneOf[name] = tone
            default:
                let act = list.contains { $0.verdict == .act }
                tone = calm ? .grey : act ? page.tone : list.contains { $0.verdict == .ask } && index <= 1 ? .yellow : [Tone.teal, .green, .purple, .sky][index % 4]
            }
            return Group(id: name, title: name == SlimText.pick("Can be rebuilt", "能重建") ? SlimText.pick("Safe to clear", "放心清 · 都能重新下载") : name, items: sorted(list), tone: tone, calm: calm && tab == .memory)
        }
    }
    /// A group of apps keeps its colour when others disappear.
    private static var toneOf: [String: Tone] = [:]
    var order: [String] { groups(page).flatMap(\.items).map(\.id) }
    var picked: [String] { selection.ordered(order) }

    func go(_ page: HomePage) {
        guard page != self.page else { return }
        selection.clear(); focus = nil
        withAnimation(.spring(response: 0.46, dampingFraction: 0.88)) { self.page = page }
    }

    // MARK: Words

    nonisolated static func verb(_ item: SlimItem) -> String {
        switch item.action {
        case .uninstall: return SlimText.pick("Uninstall", "卸载")
        case .quit: return SlimText.pick("Quit", "退出")
        case .end: return SlimText.pick("End", "结束")
        case .clear, .versions: return SlimText.pick("Clear", "清掉")
        case .simulators: return SlimText.pick("Erase", "清空")
        case .trash: return SlimText.pick("Trash", "移走")
        case .reveal: return SlimText.pick("Show", "打开看")
        case .record: return SlimText.pick("Do it", "排进去做")
        case .none: return ""
        }
    }
    static func past(_ item: SlimItem) -> String {
        switch item.action {
        case .uninstall: return SlimText.pick("Uninstalled", "卸载了")
        case .quit: return SlimText.pick("Quit", "退出了")
        case .end: return SlimText.pick("Ended", "结束了")
        case .trash: return SlimText.pick("In the Trash", "在废纸篓")
        default: return SlimText.pick("Cleared", "清掉了")
        }
    }
    static func label(_ item: SlimItem) -> String {
        switch item.verdict {
        case .act: return SlimText.pick("Suggested", "建议") + (HotData.english ? ": " + verb(item).lowercased() : verb(item))
        case .ask: return SlimText.pick("You decide", "你来定")
        case .later: return SlimText.pick("Later", "以后再说")
        case .keep: return item.action == .none ? SlimText.pick("Leave alone", "别动") : SlimText.pick("Keep", "留着")
        }
    }
    static func told(_ items: [(SlimItem, SlimOutcome)]) -> String {
        var parts: [String] = []
        func freed(_ list: [(SlimItem, SlimOutcome)]) -> UInt64 { list.reduce(0) { $0 + $1.1.freed } }
        let cleared = items.filter { [.clear, .versions, .simulators].contains($0.0.action) }, gone = items.filter { $0.0.action == .uninstall }
        let moved = items.filter { $0.0.action == .trash }, quit = items.filter { [.quit, .end].contains($0.0.action) }
        if !cleared.isEmpty { parts.append(SlimText.pick("Cleared \(cleared.count), \(Amount.disk(freed(cleared))) back", "清掉 \(cleared.count) 项，腾出 \(Amount.disk(freed(cleared)))")) }
        if !gone.isEmpty { parts.append(SlimText.pick("uninstalled \(gone.count), \(Amount.disk(freed(gone)))", "卸载 \(gone.count) 个 App，\(Amount.disk(freed(gone)))")) }
        if !moved.isEmpty { parts.append(SlimText.pick("moved \(moved.count) to the Trash, \(Amount.disk(freed(moved)))", "\(moved.count) 项移到废纸篓，\(Amount.disk(freed(moved)))")) }
        if !quit.isEmpty { parts.append(SlimText.pick("quit \(quit.count), \(Amount.memory(freed(quit))) of memory back", "停掉 \(quit.count) 个程序，内存腾出 \(Amount.memory(freed(quit)))")) }
        return parts.joined(separator: SlimText.pick("; ", "；"))
    }

    // MARK: Acting

    func actions(_ ids: [String], menu: Bool = false) -> [BatchAction] {
        let list = ids.compactMap(item), can = list.filter { $0.action != .none }
        var out: [BatchAction] = []
        if !can.isEmpty {
            let verbs = Set(can.map(Self.verb))
            out.append(BatchAction(id: "act", title: (verbs.count == 1 ? verbs.first! : SlimText.pick("Do each", "都办掉")) + (can.count > 1 ? " \(can.count)" : "")))
            out.append(BatchAction(id: "later", title: SlimText.pick("Tomorrow", "明天再说")))
            out.append(BatchAction(id: "keep", title: SlimText.pick("Keep", "留着")))
        }
        if list.contains(where: { choices.active($0.id) != nil }) { out.append(BatchAction(id: "reset", title: SlimText.pick("Decide again", "重新定"))) }
        if menu {
            out.append(BatchAction(id: "preview", title: SlimText.pick("Quick Look", "快速查看"), lead: ""))
            if list.contains(where: { !$0.paths.isEmpty }) { out.append(BatchAction(id: "reveal", title: SlimText.pick("Show in Finder", "在访达中显示"))) }
            out.append(BatchAction(id: "copy", title: SlimText.pick("Copy", "拷贝")))
        }
        return out
    }
    func run(_ action: BatchAction, _ ids: [String]) {
        switch action.id {
        case "act": act(ids)
        case "keep", "later": decide(action.id, ids)
        case "reset": decide(nil, ids)
        case "preview": if let first = ids.first { preview(first) }
        case "reveal": ids.compactMap(item).forEach(Self.reveal)
        case "copy": copy(ids)
        default: break
        }
    }

    func act(_ ids: [String]) {
        let list = ids.compactMap(item).filter { $0.action != .none && $0.action != .record }
        guard !list.isEmpty, !busy else { return }
        if list.allSatisfy({ $0.action == .reveal }) { list.forEach(Self.reveal); return }
        let doing = list.filter { $0.action != .reveal }, forGood = doing.filter { !$0.reversible }
        guard !forGood.isEmpty else { perform(doing); return }
        let names = forGood.prefix(8).map { $0.action == .end ? $0.name : "\($0.name)（\(Amount.disk($0.bytes))）" }.joined(separator: "\n")
        let title = forGood[0].action == .end ? SlimText.pick("End \(forGood.count) program(s)?", "结束这 \(forGood.count) 个程序？") : SlimText.pick("Clear \(forGood.count) item(s)?", "清掉这 \(forGood.count) 项？")
        let rest = doing.count - forGood.count
        let more = rest > 0 ? SlimText.pick(" The other \(rest) can be undone.", "另外 \(rest) 项办完能撤。") : ""
        let why = forGood.contains { $0.action == .end || $0.action == .simulators } ? SlimText.pick("This cannot be undone.", "这一步不能撤销。") : SlimText.pick("This cannot be undone; it downloads again when needed.", "这一步不能撤销，用到时会自己重新下载。")
        ask(title, names + "\n\n" + why + more) { [weak self] in self?.perform(doing) }
    }

    private func ask(_ title: String, _ text: String, then go: @escaping () -> Void) {
        if let confirm { confirm(title, text, go); return }
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = text
        alert.addButton(withTitle: SlimText.pick("Go ahead", "确定")); alert.addButton(withTitle: SlimText.pick("Cancel", "取消"))
        guard let window, window.isVisible else { if alert.runModal() == .alertFirstButtonReturn { go() }; return }
        alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { go() } }
    }

    /// One after the other, each leaving the page as it is done.
    private func perform(_ list: [SlimItem]) {
        busy = true; batch += 1; canUndo = false; toastClock?.cancel()
        let engine = self.engine, number = batch, count = list.count
        var outcomes: [(SlimItem, SlimOutcome)] = []
        func step(_ index: Int) {
            guard index < count else { finish(outcomes, number); return }
            let item = list[index]
            say(count == 1 ? SlimText.pick("\(Self.verb(item)): \(item.name)…", "正在\(Self.verb(item))「\(item.name)」…") : SlimText.pick("\(index + 1) of \(count): \(item.name)…", "第 \(index + 1) 个，共 \(count) 个：\(item.name)…"))
            work.async {
                let outcome = engine.perform(item)
                DispatchQueue.main.async { [weak self] in
                    outcomes.append((item, outcome))
                    if outcome.ok { self?.leave(item, outcome, number) }
                    step(index + 1)
                }
            }
        }
        step(0)
    }
    private func leave(_ item: SlimItem, _ outcome: SlimOutcome, _ number: Int) {
        selection.remove([item.id])
        withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) {
            // An app that is gone is gone from the other pages too.
            report?.items.removeAll { $0.id == item.id || (item.action == .quit || item.action == .uninstall) && $0.bundleID != nil && $0.bundleID == item.bundleID && ($0.tab == .memory || $0.tab == .cpu) }
            done.removeAll { $0.id == item.id }
            done.insert(Done(item: item, outcome: outcome, batch: number), at: 0)
        }
    }
    private func finish(_ outcomes: [(SlimItem, SlimOutcome)], _ number: Int) {
        let good = outcomes.filter(\.1.ok), bad = outcomes.filter { !$0.1.ok }
        var text = Self.told(good)
        if good.contains(where: { !$0.1.trashed.isEmpty }) { text += SlimText.pick(". Empty the Trash to free it for good.", "。倒掉废纸篓才真正腾出来。") }
        if !bad.isEmpty {
            text += (text.isEmpty ? "" : " ") + SlimText.pick("Not done: ", "没办成：") + bad.prefix(3).map { $0.0.name + "：" + $0.1.message }.joined(separator: "；")
            if bad.count > 3 { text += SlimText.pick(" and \(bad.count - 3) more", "，还有 \(bad.count - 3) 个") }
        }
        let back = good.contains { !$0.1.trashed.isEmpty || $0.1.reopen != nil }
        busy = false
        offer(text, undo: back ? { [weak self] in guard let self else { return }; self.putBack(self.done.filter { $0.batch == number }) } : nil)
        rescan(good.filter { $0.0.tab == .disk }.map(\.0.id))
    }
    /// Folders measured while something was being done are not loaded, so measure them again after it.
    private func depth(_ folders: [String]) -> SlimScanner.Disk { report?.diskAt == nil ? .all : folders.isEmpty ? .none : .only(Set(folders)) }
    private func rescan(_ folders: [String]) {
        let engine = self.engine, previous = report, depth = depth(folders)
        work.async {
            let report = engine.scan(depth, previous: previous)
            DispatchQueue.main.async { [weak self] in if let report, self?.busy == false { self?.load(report) } }
        }
    }

    static func canPutBack(_ done: Done) -> Bool { !done.outcome.trashed.isEmpty || done.outcome.reopen != nil }
    func putBack(_ list: [Done]) {
        let back = list.filter(Self.canPutBack)
        guard !back.isEmpty, !busy else { return }
        busy = true
        let trashed = back.reduce(into: [String: String]()) { $0.merge($1.outcome.trashed) { a, _ in a } }, closed = back.compactMap(\.outcome.reopen)
        let engine = self.engine, previous = report, depth = depth(back.filter { $0.item.tab == .disk }.map(\.item.id))
        work.async {
            let failed = engine.restore(trashed)
            let opened = closed.isEmpty ? nil : engine.reopen(closed)
            let report = engine.scan(depth, previous: previous)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                let ids = Set(back.map(\.id))
                withAnimation(.spring(response: 0.42, dampingFraction: 0.9)) { self.done.removeAll { ids.contains($0.id) } }
                if let report { self.load(report) }
                var text = trashed.isEmpty ? "" : SlimText.pick("Put back \(trashed.count - failed.count).", "放回了 \(trashed.count - failed.count) 个。")
                if !failed.isEmpty { text += SlimText.pick("Not put back: ", "没放回：") + failed.joined(separator: "；") }
                if let opened { text += opened.text }
                self.offer(text, undo: nil)
            }
        }
    }

    func decide(_ choice: String?, _ ids: [String]) {
        guard !ids.isEmpty else { return }
        let before = choices, name = ids.count == 1 ? item(ids[0]).map { SlimText.pick("“\($0.name)” ", "「\($0.name)」") } ?? "" : SlimText.pick("\(ids.count) items ", "\(ids.count) 项")
        withAnimation(.spring(response: 0.42, dampingFraction: 0.9)) { choices.set(choice, ids) }
        engine.save(choices); selection.remove(ids)
        let text = choice == "keep" ? SlimText.pick("\(name)stays; not suggested again.", "\(name)留着，以后不再提。") : choice == "later" ? SlimText.pick("\(name)comes back tomorrow.", "\(name)明天再问你。") : SlimText.pick("\(name)is undecided again.", "\(name)重新定。")
        offer(text) { [weak self] in
            guard let self else { return }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.9)) { self.choices = before }
            self.engine.save(before); self.offer(SlimText.pick("Undone.", "撤了。"), undo: nil)
        }
    }

    static func reveal(_ item: SlimItem) { NSWorkspace.shared.activateFileViewerSelecting(item.paths.map { URL(fileURLWithPath: $0) }) }
    func copy(_ ids: [String]) {
        let lines = ids.compactMap(item).map { "\($0.name)\t\(Amount.of($0))\t\(Self.label($0))\t\($0.paths.first ?? "")" }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }
    func facts(_ item: SlimItem) -> String {
        var lines = [item.note]
        if let bytes = item.bytes { lines.append(SlimText.pick("On disk ", "硬盘 ") + Amount.disk(bytes)) }
        if let memory = item.memory { lines.append(SlimText.pick("Memory ", "内存 ") + Amount.memory(memory) + (item.count.map { $0 > 1 ? SlimText.pick(", \($0) processes", "，\($0) 个进程") : "" } ?? "")) }
        if let cpu = item.cpuSeconds, cpu >= 60 { lines.append(SlimText.pick("Processor since it started ", "启动以来用了处理器 ") + Amount.time(cpu)) }
        if item.tab == .apps { lines.append(item.lastUsed.map { SlimText.pick("Last used ", "最近用 ") + $0 + (item.minutes.map { SlimText.pick(", \($0) min in front in 30 days", "，30 天在前台 \($0) 分钟") } ?? "") } ?? SlimText.pick("No use on record in 30 days", "30 天没有使用记录")) }
        if let path = item.paths.first { lines.append((path as NSString).abbreviatingWithTildeInPath) }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }
    func preview(_ id: String) {
        guard let item = item(id) else { return }
        let page = QuickPreview.cardPage(title: item.name, subtitle: Amount.of(item) + " · " + Self.label(item), hint: facts(item))
        guard let file = QuickPreview.scratchFile(named: "litegauge-item.html", contents: page) else { return }
        QuickPreview.shared.toggle(in: window, items: { [QuickPreview.Item(file, title: item.name)] })
    }

    func undo() { if let manager = window?.undoManager, manager.canUndo { manager.undo() } else { undoAction?() } }
    func say(_ text: String?) { withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) { toast = text } }
    private func offer(_ text: String, undo: (() -> Void)?) {
        say(text); undoAction = undo; canUndo = undo != nil
        if let undo, let manager = window?.undoManager {
            BatchUndo.register(on: manager, name: "LiteGauge") { [weak self] in self?.undoAction = nil; self?.canUndo = false; undo() }
        }
        toastClock?.cancel()
        let clock = DispatchWorkItem { [weak self] in self?.say(nil) }
        toastClock = clock
        DispatchQueue.main.asyncAfter(deadline: .now() + (undo == nil ? 6 : 14), execute: clock)
    }
}

/// Real icons: the app's own, a folder's own, a file type's, drawn once and kept.
@MainActor enum HomeIcon {
    private static var cache: [String: NSImage] = [:]
    static func forget() { cache = [:] }
    static func image(_ item: SlimItem) -> NSImage {
        let key = item.icon ?? item.paths.first ?? "public.unix-executable"
        if let hit = cache[key] { return hit }
        let image = load(key) ?? item.paths.first.map { NSWorkspace.shared.icon(forFile: $0) } ?? NSWorkspace.shared.icon(for: .unixExecutable)
        cache[key] = image
        return image
    }
    static func app(_ path: String) -> NSImage {
        if let hit = cache[path] { return hit }
        let image = NSWorkspace.shared.icon(forFile: path); cache[path] = image
        return image
    }
    private static func load(_ key: String) -> NSImage? {
        if key == "trash" { return NSImage(named: NSImage.trashFullName) }
        if key.hasPrefix("app:") { return NSWorkspace.shared.urlForApplication(withBundleIdentifier: String(key.dropFirst(4))).map { NSWorkspace.shared.icon(forFile: $0.path) } }
        if key.hasPrefix("path:") { let path = String(key.dropFirst(5)); return FileManager.default.fileExists(atPath: path) ? NSWorkspace.shared.icon(forFile: path) : nil }
        if key.hasPrefix("/") { return FileManager.default.fileExists(atPath: key) ? NSWorkspace.shared.icon(forFile: key) : nil }
        return UTType(key).map { NSWorkspace.shared.icon(for: $0) }
    }
    static func art(_ name: String) -> NSImage? {
        if let hit = cache["art:" + name] { return hit }
        let image = Bundle.main.url(forResource: "home-" + name, withExtension: "webp").flatMap { NSImage(contentsOf: $0) }
        cache["art:" + name] = image
        return image
    }
}
