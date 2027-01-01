import AppKit
import SwiftUI

// The 精简 window (sample ~/Apps/handoffs/litegauge-精简App样板-20270101.html, approved 2027-01-01): four pages of rows to
// decide, each group one colour, flowing into as many columns as fit. Rows, selection, keys, suggestion, bar and undo are
// the shared BatchList parts; reading and acting is Slim.swift, the same code `litegauge slim` runs.

protocol SlimEngine {
    func scan(_ mode: SlimScanner.Disk, previous: SlimReport?) -> SlimReport?
    func perform(_ item: SlimItem) -> SlimOutcome
    func restore(_ trashed: [String: String]) -> [String]
    func reopen(_ bundleIDs: [String]) -> ReopenResult
    func choices() -> SlimChoices
    func save(_ choices: SlimChoices)
}

struct LiveSlimEngine: SlimEngine {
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
        if item.action == .reveal || (item.action == .uninstall && item.paths.contains(where: SlimFiles.needsAdministrator)) { DispatchQueue.main.async { SlimModel.reveal(item) } }
        return SlimFiles.perform(item, closing: Self.close)
    }
    func restore(_ trashed: [String: String]) -> [String] { SlimFiles.restore(trashed) }
    func reopen(_ bundleIDs: [String]) -> ReopenResult { AppReopener.reopen(bundleIDs) }
    func choices() -> SlimChoices { SlimChoices.load() }
    func save(_ choices: SlimChoices) { try? SlimStore.write(choices, SlimChoices.url) }
}

@MainActor final class SlimModel: ObservableObject {
    @Published private(set) var report: SlimReport?
    @Published private(set) var choices = SlimChoices()
    @Published var tab: SlimItem.Tab = .apps { didSet { if tab != oldValue { selection.clear(); focus = nil; toast = nil } } }
    @Published var focus: String?
    @Published var open: Set<String> = []
    @Published private(set) var toast: String?
    @Published private(set) var canUndo = false
    @Published private(set) var busy = false
    @Published private(set) var scanning = ""
    let selection = BatchSelection()
    var engine: SlimEngine = LiveSlimEngine()
    weak var window: NSWindow?
    /// Answers「真的清吗」; the offscreen self-test injects it, a click gets the sheet.
    var confirm: ((String, String, @escaping () -> Void) -> Void)?
    private var undoAction: (() -> Void)?
    private let work = DispatchQueue(label: "cyou.tianli.litegauge.slim", qos: .userInitiated)
    static let settled = "settled"

    // MARK: Reading

    func load(_ report: SlimReport?) { self.report = report; choices = engine.choices(); selection.keep(only: Set(items.map(\.id))) }

    /// Shows the last result at once, then reads apps and processes, then walks the big folders.
    func refresh(disk: Bool = true) {
        guard scanning.isEmpty else { return }
        if report == nil { load(SlimStore.report()) }
        scanning = SlimText.pick("Reading apps and processes…", "正在读应用和进程…")
        let engine = self.engine, previous = report
        work.async {
            let quick = engine.scan(.none, previous: previous)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let quick { self.load(quick) }
                guard disk else { self.scanning = ""; return }
                self.scanning = SlimText.pick("Measuring folders…", "正在量硬盘…")
                self.work.async {
                    let full = engine.scan(.all, previous: quick ?? previous)
                    DispatchQueue.main.async { [weak self] in if let full { self?.load(full) }; self?.scanning = "" }
                }
            }
        }
    }

    // MARK: Presentation

    var items: [SlimItem] { (report?.items ?? []).filter { $0.tab == tab } }
    var tabs: [SlimItem.Tab] { SlimItem.Tab.allCases.filter { tab in tab != .own || report?.items.contains { $0.tab == .own } == true } }
    func item(_ id: String) -> SlimItem? { report?.items.first { $0.id == id } }
    func choice(_ id: String) -> String? { choices.active(id) }
    var undecided: [SlimItem] { items.filter { choice($0.id) == nil } }
    var suggested: [SlimItem] { undecided.filter { $0.verdict == .act && $0.action != .none } }

    nonisolated static func title(_ tab: SlimItem.Tab) -> String {
        switch tab {
        case .apps: return SlimText.pick("Overlapping apps", "重叠的 App")
        case .own: return SlimText.pick("My own", "自家的")
        case .now: return SlimText.pick("Using it now", "现在谁在吃")
        case .disk: return SlimText.pick("Disk", "硬盘")
        }
    }
    nonisolated static func verb(_ action: SlimItem.Action) -> String {
        switch action {
        case .uninstall: return SlimText.pick("Uninstall", "卸掉")
        case .quit: return SlimText.pick("Quit", "退出")
        case .end: return SlimText.pick("End", "结束")
        case .clear, .versions, .simulators: return SlimText.pick("Clear", "清掉")
        case .trash: return SlimText.pick("Move to Trash", "移到废纸篓")
        case .reveal: return SlimText.pick("Show in Finder", "打开看看")
        case .record: return SlimText.pick("Do it", "排进去做")
        case .none: return ""
        }
    }
    func label(_ item: SlimItem) -> String {
        switch choice(item.id) {
        case "keep": return SlimText.pick("Kept", "已定：留")
        case "later": return SlimText.pick("Tomorrow", "明天再说")
        case "do": return SlimText.pick("To do", "已定：做")
        case "skip": return SlimText.pick("Not doing", "已定：不做")
        default: break
        }
        switch item.verdict {
        case .keep: return item.tab == .own ? SlimText.pick("Leave", "不动") : SlimText.pick("Keep", "留")
        case .later: return SlimText.pick("After merging", "合并后卸")
        case .ask: return SlimText.pick("You decide", "你定")
        case .act:
            switch item.tab {
            case .apps: return SlimText.pick("Uninstall", "建议卸")
            case .own: return SlimText.pick("Suggested", "建议做")
            case .now: return SlimText.pick("Quit", "建议退")
            case .disk: return SlimText.pick("Clear", "建议清")
            }
        }
    }
    nonisolated static func size(_ value: UInt64?) -> String { value.map(DiagnosticFormat.bytes) ?? "—" }
    nonisolated static func minutes(_ seconds: Double?) -> String {
        guard let seconds else { return "—" }
        return seconds < 60 ? SlimText.pick("\(Int(seconds)) s", "\(Int(seconds)) 秒") : SlimText.pick("\(Int(seconds / 60)) min", "\(Int(seconds / 60)) 分钟")
    }
    static func total(_ items: [SlimItem], _ tab: SlimItem.Tab) -> String {
        switch tab {
        case .apps, .disk: return size(items.reduce(0) { $0 + ($1.bytes ?? 0) })
        case .own, .now: return ""
        }
    }
    func used(_ item: SlimItem) -> String {
        if let last = item.lastUsed { return String(last.suffix(5)) }
        if item.running { return SlimText.pick("running", "常驻") }
        return report?.usageAt == nil ? SlimText.pick("unknown", "读不到") : SlimText.pick("no record", "无记录")
    }

    var groups: [BatchGroup] {
        let live = items.filter { !["keep", "do", "skip", "later"].contains(choice($0.id) ?? "") }
        let done = items.filter { ["keep", "do", "skip", "later"].contains(choice($0.id) ?? "") }
        var names: [String] = []
        for item in items where !names.contains(item.group) { names.append(item.group) }
        var out: [BatchGroup] = []
        for (index, name) in names.enumerated() {
            let ids = live.filter { $0.group == name }.map(\.id)
            guard !ids.isEmpty else { continue }
            let hue = (0.58 + Double(index) / Double(max(names.count, 1))).truncatingRemainder(dividingBy: 1)
            out.append(BatchGroup(id: name, title: name, ids: ids, fill: SwiftUI.Color(hue: hue, saturation: 0.65, brightness: 0.85).opacity(0.10), tint: Self.tint(hue)))
        }
        if !done.isEmpty {
            out.append(BatchGroup(id: Self.settled, title: SlimText.pick("Decided", "已定"), ids: done.map(\.id), fill: SwiftUI.Color.secondary.opacity(0.07), tint: .secondary, folds: true))
        }
        return out
    }
    static func tint(_ hue: Double) -> SwiftUI.Color {
        SwiftUI.Color(nsColor: NSColor(name: nil) { appearance in
            StatusRenderer.isDark(appearance) ? NSColor(hue: hue, saturation: 0.40, brightness: 0.92, alpha: 1) : NSColor(hue: hue, saturation: 0.85, brightness: 0.45, alpha: 1)
        })
    }
    var order: [String] { BatchGroup.visible(groups, open: open) }
    var picked: [String] { selection.ordered(order) }

    var suggestion: BatchSuggestion? {
        let list = suggested
        guard !list.isEmpty else { return nil }
        let waiting = undecided.filter { $0.verdict == .ask }.count, sum = Self.total(list, tab)
        let amount = sum.isEmpty ? "" : SlimText.pick(", \(sum)", "，共 \(sum)")
        let text: String
        switch tab {
        case .apps: text = SlimText.pick("Suggested: uninstall \(list.count)\(amount). They go to the Trash and can be put back.", "建议卸掉 \(list.count) 个\(amount)。进废纸篓，能撤。")
        case .own: text = SlimText.pick("Suggested: do \(list.count).", "建议排进去做 \(list.count) 件。")
        case .now: text = SlimText.pick("Suggested: quit \(list.count).", "建议退出 \(list.count) 个。")
        case .disk: text = SlimText.pick("Suggested: clear \(list.count)\(amount). Cleared for good, can be downloaded again.", "建议清掉 \(list.count) 项\(amount)。清掉不能撤，能重新下载。")
        }
        return BatchSuggestion(id: "act", text: waiting == 0 ? text : text + SlimText.pick(" \(waiting) more for you to decide.", "另有 \(waiting) 个等你定。"), ids: list.map(\.id),
                               actions: [BatchAction(id: "act", title: SlimText.pick("Do it", "照办"))])
    }
    func actions(_ ids: [String], copy: Bool = false) -> [BatchAction] {
        let list = ids.compactMap(item)
        var out: [BatchAction] = []
        let verbs = Set(list.map(\.action)).subtracting([.none])
        if let verb = verbs.count == 1 ? verbs.first : nil { out.append(BatchAction(id: "act", title: Self.verb(verb))) }
        else if !verbs.isEmpty { out.append(BatchAction(id: "act", title: SlimText.pick("Do each", "各按各的办"))) }
        if list.contains(where: { choice($0.id) == nil }) {
            out.append(BatchAction(id: tab == .own ? "skip" : "keep", title: tab == .own ? SlimText.pick("Not doing", "不做") : SlimText.pick("Keep", "留着")))
            out.append(BatchAction(id: "later", title: SlimText.pick("Tomorrow", "明天再说")))
        }
        if list.contains(where: { choice($0.id) != nil }) { out.append(BatchAction(id: "reset", title: SlimText.pick("Decide again", "重新定"))) }
        if copy {
            if list.contains(where: { !$0.paths.isEmpty }) { out.append(BatchAction(id: "reveal", title: SlimText.pick("Show in Finder", "在访达里显示"), lead: "")) }
            out.append(BatchAction(id: "copy", title: SlimText.pick("Copy", "拷贝"), lead: ""))
        }
        return out
    }
    var status: String {
        if !scanning.isEmpty { return scanning }
        guard let report else { return "" }
        let f = DateFormatter(); f.dateFormat = Calendar.current.isDateInToday(report.scannedAt) ? "HH:mm" : "MM-dd HH:mm"
        var parts = [SlimText.pick("Scanned \(f.string(from: report.scannedAt))", "\(f.string(from: report.scannedAt)) 扫描")]
        if let free = report.diskFreeBytes { parts.append(SlimText.pick("\(Self.size(UInt64(max(0, free)))) free", "硬盘还剩 \(Self.size(UInt64(max(0, free))))")) }
        return parts.joined(separator: " · ")
    }

    // MARK: Acting

    func run(_ action: BatchAction, _ ids: [String]) {
        switch action.id {
        case "act": act(ids)
        case "keep", "later", "skip": decide(action.id, ids)
        case "reset": decide(nil, ids)
        case "reveal": ids.compactMap(item).forEach(Self.reveal)
        case "copy": copy(ids)
        default: break
        }
    }

    func act(_ ids: [String]) {
        let list = ids.compactMap(item).filter { $0.action != .none }
        guard !list.isEmpty, !busy else { return }
        if list.allSatisfy({ $0.action == .record }) { decide("do", list.map(\.id)); return }
        let forGood = list.filter { !$0.reversible }
        guard !forGood.isEmpty else { perform(list); return }
        let names = forGood.prefix(8).map { $0.bytes == nil || $0.action == .end ? $0.name : "\($0.name)（\(Self.size($0.bytes))）" }.joined(separator: "\n")
        let title = forGood[0].action == .end ? SlimText.pick("End \(forGood.count) program(s)?", "结束这 \(forGood.count) 个程序？")
            : SlimText.pick("Clear \(forGood.count) item(s)?", "清掉这 \(forGood.count) 项？")
        ask(title, names + "\n\n" + SlimText.pick("This cannot be undone.", "这一步不能撤销。")) { [weak self] in self?.perform(list) }
    }

    private func ask(_ title: String, _ text: String, then go: @escaping () -> Void) {
        if let confirm { confirm(title, text, go); return }
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = text
        alert.addButton(withTitle: SlimText.pick("Go ahead", "确定")); alert.addButton(withTitle: SlimText.pick("Cancel", "取消"))
        guard let window else { if alert.runModal() == .alertFirstButtonReturn { go() }; return }
        alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { go() } }
    }

    private func perform(_ list: [SlimItem]) {
        busy = true; toast = SlimText.pick("Working on \(list.count)…", "正在办 \(list.count) 个…"); canUndo = false
        let engine = self.engine, previous = report, tab = self.tab
        work.async {
            let outcomes = list.map { item in engine.perform(item) }
            let touched = Set(zip(list, outcomes).filter { $0.0.tab == .disk }.map(\.0.id))
            let report = engine.scan(touched.isEmpty ? .none : .only(touched), previous: previous)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                if let report { self.load(report) }
                let good = outcomes.filter(\.ok), bad = outcomes.filter { !$0.ok }
                self.selection.remove(good.map(\.id))
                let freed = good.reduce(UInt64(0)) { $0 + $1.freed }
                let trashed = good.reduce(into: [String: String]()) { $0.merge($1.trashed) { a, _ in a } }, closed = good.compactMap(\.reopen)
                var text = SlimText.pick("\(good.count) done", "办了 \(good.count) 个")
                if freed > 0 { text += tab == .now ? SlimText.pick(", \(Self.size(freed)) of memory back", "，内存还回 \(Self.size(freed))") : SlimText.pick(", \(Self.size(freed))", "，\(Self.size(freed))") }
                if !trashed.isEmpty { text += SlimText.pick(" in the Trash; empty it to free the space", "，在废纸篓里，倒掉才真正腾出来") }
                text += SlimText.pick("; \(self.suggested.count + self.undecided.filter { $0.verdict == .ask }.count) left to decide.", "；还剩 \(self.suggested.count + self.undecided.filter { $0.verdict == .ask }.count) 个要定。")
                if !bad.isEmpty {
                    let names = bad.prefix(3).map { outcome in (list.first { $0.id == outcome.id }?.name ?? "") + "：" + outcome.message }
                    text += SlimText.pick(" Not done: ", "没办成：") + names.joined(separator: "；")
                }
                let undo: (() -> Void)? = trashed.isEmpty && closed.isEmpty ? nil : { [weak self] in self?.putBack(trashed, closed) }
                self.offer(text, undo: undo)
            }
        }
    }

    private func putBack(_ trashed: [String: String], _ closed: [String]) {
        busy = true
        let engine = self.engine, previous = report
        let folders = Set(items.filter { $0.tab == .disk }.map(\.id))
        work.async {
            let failed = engine.restore(trashed)
            let opened = closed.isEmpty ? nil : engine.reopen(closed)
            let report = engine.scan(trashed.isEmpty || folders.isEmpty ? .none : .all, previous: previous)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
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
        let before = choices
        choices.set(choice, ids); engine.save(choices); selection.remove(ids)
        let name = choice == "keep" ? SlimText.pick("Kept", "留着") : choice == "later" ? SlimText.pick("Tomorrow", "明天再说") : choice == "do" ? SlimText.pick("To do", "排进去做")
            : choice == "skip" ? SlimText.pick("Not doing", "不做") : SlimText.pick("Undecided again", "重新定")
        let left = suggested.count + undecided.filter { $0.verdict == .ask }.count
        offer(SlimText.pick("\(name): \(ids.count); \(left) left to decide.", "\(name) \(ids.count) 个；还剩 \(left) 个要定。")) { [weak self] in
            guard let self else { return }
            self.choices = before; self.engine.save(before)
            self.offer(SlimText.pick("Undone.", "已撤销。"), undo: nil)
        }
    }

    static func reveal(_ item: SlimItem) {
        NSWorkspace.shared.activateFileViewerSelecting(item.paths.map { URL(fileURLWithPath: $0) })
    }
    func copy(_ ids: [String]) {
        let lines = ids.compactMap(item).map { "\($0.name)\t\(Self.size($0.bytes ?? $0.memory))\t\(label($0))\t\($0.paths.first ?? "")" }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }
    func preview(_ id: String) {
        guard let item = item(id) else { return }
        let big = item.tab == .now && item.group == SlimText.pick("Processor", "处理器") ? Self.minutes(item.cpuSeconds) : Self.size(item.bytes ?? item.memory)
        let page = QuickPreview.cardPage(title: item.name, subtitle: big + " · " + label(item), hint: item.note + "\n" + (item.paths.first ?? item.now ?? ""))
        guard let file = QuickPreview.scratchFile(named: "litegauge-slim.html", contents: page) else { return }
        QuickPreview.shared.toggle(in: window, items: { [QuickPreview.Item(file, title: item.name)] })
    }

    func undo() { window?.undoManager?.undo() ?? undoAction?() }
    private func offer(_ text: String, undo: (() -> Void)?) {
        toast = text; undoAction = undo; canUndo = undo != nil
        if let undo, let manager = window?.undoManager {
            BatchUndo.register(on: manager, name: SlimText.pick("Slim down", "精简")) { [weak self] in self?.undoAction = nil; self?.canUndo = false; undo() }
        }
    }

    /// Groups in reading order, split into columns of about the same height; ↑↓ then walk down one column and on to the next.
    func columns(_ count: Int) -> [[BatchGroup]] {
        let all = groups
        guard count > 1 else { return [all] }
        func height(_ g: BatchGroup) -> Double { 44 + (g.foldable && !open.contains(g.id) ? 0 : Double(g.ids.count) * (tab == .apps ? 27 : 104)) }
        let target = all.reduce(0) { $0 + height($1) } / Double(count)
        var out: [[BatchGroup]] = [[]], filled = 0.0
        for group in all {
            let h = height(group)
            if filled > 0 && filled + h / 2 > target && out.count < count { out.append([]); filled = 0 }
            out[out.count - 1].append(group); filled += h
        }
        return out
    }
}

struct SlimView: View {
    @ObservedObject var model: SlimModel
    @ObservedObject var selection: BatchSelection
    @State private var hover: String?
    @FocusState private var keyboard: Bool
    init(model: SlimModel) { self.model = model; self.selection = model.selection }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("", selection: $model.tab) { ForEach(model.tabs, id: \.self) { SwiftUI.Text(SlimModel.title($0)).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                if !model.scanning.isEmpty { ProgressView().controlSize(.small) }
                SwiftUI.Text(model.status).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                SwiftUI.Button(SlimText.pick("Scan again", "重新扫描")) { model.refresh() }.disabled(!model.scanning.isEmpty || model.busy)
            }.padding(.horizontal, 14).padding(.vertical, 9)
            if let suggestion = model.suggestion {
                BatchSuggestionRow(suggestion: suggestion, disabled: model.busy, run: { _ in model.act(suggestion.ids) }, peek: { selection.set(suggestion.ids) })
                    .padding(.horizontal, 14).padding(.bottom, 8)
            }
            Divider()
            HStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    page
                    VStack(spacing: 8) {
                        if let toast = model.toast { BatchToast(text: toast, undo: model.canUndo ? { model.undo() } : nil) }
                        if !selection.isEmpty {
                            BatchBar(count: selection.count, actions: model.actions(model.picked), disabled: model.busy, run: { model.run($0, model.picked) }, cancel: { selection.clear() })
                        }
                    }.padding(.bottom, 10)
                }
                Divider()
                detail.frame(width: 270)
            }
        }
    }

    private var page: some View {
        GeometryReader { space in
            let columns = model.columns(max(1, Int(space.size.width / 350)))
            ScrollView {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(columns.indices, id: \.self) { index in
                        VStack(spacing: 10) { ForEach(columns[index]) { block($0) } }.frame(maxWidth: .infinity, alignment: .top)
                    }
                }.padding(12)
            }
            .contentMargins(.bottom, selection.isEmpty ? 44 : 100, for: .scrollContent)
            .batchKeys(groups: model.groups, selection: selection, focus: $model.focus, open: $model.open, style: .checkboxes,
                       handlers: BatchHandlers(primary: { model.act([$0]) }, preview: { model.preview($0) }, copy: { model.copy($0) },
                                               menu: { model.actions($0, copy: true) }, onMenu: { model.run($0, $1) }, disabled: model.busy), keyboard: $keyboard)
        }
    }

    private func block(_ group: BatchGroup) -> some View {
        let shut = group.foldable && !model.open.contains(group.id)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                if !shut { BatchBox(mark: selection.mark(of: group.ids), tint: group.tint, help: BatchText.pickGroup, identifier: "batch.group.\(group.id)") { _ in selection.toggleGroup(group.ids); keyboard = true } }
                SwiftUI.Text(group.title).font(.system(size: 13, weight: .bold)).foregroundStyle(group.tint)
                SwiftUI.Text("\(group.ids.count)").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if group.folds { SwiftUI.Text(shut ? BatchText.expand + " ▸" : BatchText.collapse + " ▾").font(.system(size: 11)).foregroundStyle(.secondary) }
            }.padding(.horizontal, 8).padding(.vertical, 6).batchHeader(group.id)
            if !shut { ForEach(group.ids, id: \.self) { id in Divider().opacity(0.5); row(id, group) } }
        }
        .background(group.fill ?? SwiftUI.Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder private func row(_ id: String, _ group: BatchGroup) -> some View {
        if let item = model.item(id) {
            HStack(alignment: item.tab == .apps ? .center : .top, spacing: 7) {
                BatchBox(mark: selection.contains(id) ? .all : .none, tint: group.tint, identifier: "batch.box.\(id)") { extend in
                    selection.toggle(id, in: model.order, extend: extend); model.focus = id; keyboard = true
                }
                if item.tab == .apps { compact(item) } else { full(item) }
            }
            .padding(.horizontal, 8).padding(.vertical, item.tab == .apps ? 4 : 8)
            .background(model.focus == id ? SwiftUI.Color.accentColor.opacity(0.14) : SwiftUI.Color.clear)
            .batchRow(id)
            .onHover { hover = $0 ? id : hover == id ? nil : hover }
        }
    }

    private func compact(_ item: SlimItem) -> some View {
        HStack(spacing: 7) {
            SwiftUI.Text(item.name).font(.system(size: 12.5)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            if item.running { SwiftUI.Text(SlimText.pick("mem ", "内存 ") + SlimModel.size(item.memory)).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).fixedSize() }
            SwiftUI.Text("\(SlimModel.size(item.bytes)) · \(model.used(item))").font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).fixedSize()
            ZStack(alignment: .trailing) {
                verdict(item).opacity(hover == item.id ? 0 : 1)
                if hover == item.id { SwiftUI.Button(SlimModel.verb(item.action)) { model.act([item.id]) }.controlSize(.small).disabled(model.busy) }
            }.frame(width: 62, height: 18, alignment: .trailing)
        }
    }

    private func full(_ item: SlimItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) { SwiftUI.Text(item.name).font(.system(size: 13.5, weight: .semibold)); Spacer(minLength: 6); verdict(item) }
            if let big = big(item) { SwiftUI.Text(big).font(.system(size: 18, weight: .semibold)).monospacedDigit() }
            if item.tab == .now {
                SwiftUI.Text(item.group == SlimText.pick("Processor", "处理器") ? SlimText.pick("Memory ", "内存 ") + SlimModel.size(item.memory) : SlimText.pick("Processor ", "处理器累计 ") + SlimModel.minutes(item.cpuSeconds))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if let now = item.now { SwiftUI.Text(SlimText.pick("Now: ", "现在 ") + now).font(.system(size: 12)).foregroundStyle(.secondary) }
            if let goal = item.goal { SwiftUI.Text(SlimText.pick("Goal: ", "目标 ") + goal).font(.system(size: 12)).foregroundStyle(.secondary) }
            SwiftUI.Text(item.note).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
            if item.action != .none { SwiftUI.Button(SlimModel.verb(item.action)) { model.act([item.id]) }.controlSize(.small).disabled(model.busy).batchID("litegauge.slim.\(item.id)") }
        }
    }
    private func big(_ item: SlimItem) -> String? {
        switch item.tab {
        case .own, .apps: return nil
        case .disk: return SlimModel.size(item.bytes)
        case .now: return item.group == SlimText.pick("Processor", "处理器") ? SlimModel.minutes(item.cpuSeconds) : SlimModel.size(item.memory)
        }
    }
    private func verdict(_ item: SlimItem) -> some View {
        let strong = model.choice(item.id) == nil && item.verdict == .act, ask = model.choice(item.id) == nil && item.verdict == .ask
        return SwiftUI.Text(model.label(item)).font(.system(size: 11.5, weight: strong || ask ? .semibold : .regular))
            .foregroundStyle(strong ? (item.tab == .own ? SwiftUI.Color.green : SwiftUI.Color.orange) : ask ? SwiftUI.Color.primary : SwiftUI.Color.secondary).lineLimit(1).fixedSize()
    }

    private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                if let id = model.focus, let item = model.item(id) {
                    SwiftUI.Text(item.name).font(.system(size: 17, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                    SwiftUI.Text(facts(item)).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    SwiftUI.Text(model.label(item)).font(.system(size: 13, weight: .semibold))
                    if item.tab == .apps { SwiftUI.Text(item.note).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true) }
                    ForEach(model.actions([id], copy: true)) { action in SwiftUI.Button(action.title) { model.run(action, [id]) }.disabled(model.busy) }
                    Divider()
                }
                SwiftUI.Text(about).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                SwiftUI.Text(BatchText.keys(primary: "⌘↩", preview: true, undo: true)).font(.system(size: 11)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func facts(_ item: SlimItem) -> String {
        var lines: [String] = []
        if let bytes = item.bytes { lines.append(SlimText.pick("On disk ", "硬盘 ") + SlimModel.size(bytes)) }
        if let memory = item.memory { lines.append(SlimText.pick("Memory ", "内存 ") + SlimModel.size(memory)) }
        if let cpu = item.cpuSeconds { lines.append(SlimText.pick("Processor ", "处理器累计 ") + SlimModel.minutes(cpu)) }
        if let minutes = item.minutes { lines.append(SlimText.pick("In front \(minutes) min in 30 days", "近 30 天在前台 \(minutes) 分钟")) }
        if item.tab == .apps { lines.append(SlimText.pick("Last used ", "上次使用 ") + (item.lastUsed ?? model.used(item))) }
        if let path = item.paths.first { lines.append((path as NSString).abbreviatingWithTildeInPath) }
        return lines.joined(separator: "\n")
    }
    private var about: String {
        switch model.tab {
        case .apps:
            var text = SlimText.pick("Apps that do the same job, one colour per job. “No record” means the system did not see it in front in about 30 days; menu bar tools never are.",
                                     "同一件事装了几个的放在一块，一块一个颜色。“无记录”指系统近 30 天没记到它在前台；菜单栏小工具本来就不进这个记录。")
            if let at = model.report?.usageAt, !Calendar.current.isDateInToday(at) { text += SlimText.pick(" Use as of \(SlimScanner.day(at)).", "使用记录读到 \(SlimScanner.day(at))。") }
            return text
        case .own: return SlimText.pick("What to merge, slim or rewrite in your own apps. The work happens in each app; here you say whether.", "自己的 App 里哪些要合并、减重、改原生。这页只定做不做，改写在各款自己的仓里。")
        case .now: return SlimText.pick("Processor time is the total since each program started. Memory includes what was swapped out.", "处理器按各程序启动以来累计，不看一瞬间的跳动。内存含已经换到硬盘上的部分。")
        case .disk: return SlimText.pick("Clearing cannot be undone, so only what can be rebuilt is suggested. “Move to Trash” can be undone.", "清掉不能撤，所以只建议能重建的。“移到废纸篓”能撤。")
        }
    }
}

final class SlimWindowController: NSWindowController, NSWindowDelegate {
    let model = SlimModel()
    var closed: (() -> Void)?
    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 860), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = SlimText.pick("LiteGauge · Slim down", "LiteGauge · 精简"); window.minSize = NSSize(width: 760, height: 480)
        window.isReleasedWhenClosed = false; window.delegate = self
        let host = NSHostingView(rootView: SlimView(model: model)); host.sizingOptions = []
        window.contentView = host; model.window = window
        if let screen = NSScreen.main?.visibleFrame { window.setContentSize(NSSize(width: min(1400, screen.width - 60), height: min(860, screen.height - 60))) }
        window.center(); window.setFrameAutosaveName("litegauge.slim")
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func present() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil); window?.makeKeyAndOrderFront(nil)
        let stale = Date().timeIntervalSince(model.report?.diskAt ?? SlimStore.report()?.diskAt ?? .distantPast) > 3600
        model.refresh(disk: stale)
    }
    func windowWillClose(_ notification: Notification) { QuickPreview.shared.close(); closed?() }
}

/// `litegauge slim …`: the window's reading and acting for scripts and agents.
enum SlimCommand {
    private static var undoURL: URL { HotData.supportDirectory.appendingPathComponent("slim-last-trashed.json") }

    private static func finish(_ object: [String: Any], _ text: String, json: Bool, ok: Bool = true, code: String = "slim") -> Int32 {
        if json {
            var object = object; object["ok"] = ok
            if !ok { object["error"] = ["code": code, "message": text] }
            writeJSONObject(object)
        } else { CLIOutput.write(text + "\n", to: ok ? .standardOutput : .standardError) }
        return ok ? 0 : 1
    }
    private static func plain<T: Encodable>(_ value: T) -> Any {
        (try? SlimStore.encoder.encode(value)).flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? NSNull()
    }

    static func run(action: String, ids: [String], tab: String?, choice: String?, json: Bool, dryRun: Bool) -> Int32 {
        let engine = LiveSlimEngine()
        switch action {
        case "scan", "status":
            guard let report = action == "scan" ? engine.scan(.all, previous: SlimStore.report()) : SlimStore.report() else {
                return action == "scan"
                    ? finish([:], SlimText.pick("Cannot read the list of app groups. Reinstall LiteGauge.", "读不到 App 分组清单，请重装轻仪。"), json: json, ok: false, code: "no_catalog")
                    : finish([:], SlimText.pick("No scan yet. Run slim scan.", "还没扫过，先跑 slim scan。"), json: json, ok: false, code: "no_scan")
            }
            let choices = SlimChoices.load(), items = report.items.filter { tab == nil || $0.tab.rawValue == tab }
            if json {
                let rows = items.map { item -> Any in
                    guard var row = plain(item) as? [String: Any] else { return NSNull() }
                    row["choice"] = choices.active(item.id) ?? NSNull(); return row
                }
                let date = ISO8601DateFormatter()
                return finish(["scannedAt": date.string(from: report.scannedAt), "diskAt": report.diskAt.map(date.string) ?? NSNull(), "usageAt": report.usageAt.map(date.string) ?? NSNull(),
                               "diskFreeBytes": report.diskFreeBytes ?? NSNull(), "uptimeSeconds": report.uptimeSeconds, "items": rows], "", json: true)
            }
            var lines: [String] = [], group = ""
            for item in items {
                if item.group != group { group = item.group; lines.append("\n" + group) }
                let size = item.tab == .now ? "\(SlimModel.minutes(item.cpuSeconds)) · \(SlimModel.size(item.memory))" : SlimModel.size(item.bytes)
                lines.append("  [\(choices.active(item.id) ?? item.verdict.rawValue)] \(item.name) · \(size) · \(item.note)\n      \(item.id)")
            }
            return finish([:], lines.joined(separator: "\n"), json: false)
        case "decide":
            var choices = SlimChoices.load()
            let known = Set(SlimStore.report()?.items.map(\.id) ?? []), missing = ids.filter { !known.contains($0) }
            guard missing.isEmpty else { return finish(["missing": missing], SlimText.pick("Not in the last scan: ", "上次扫描里没有：") + missing.joined(separator: "、"), json: json, ok: false, code: "unknown_id") }
            choices.set(choice == "reset" ? nil : choice, ids)
            do { try SlimStore.write(choices, SlimChoices.url) } catch { return finish([:], error.localizedDescription, json: json, ok: false) }
            return finish(["decided": ids, "choice": choice ?? NSNull()], SlimText.pick("Recorded.", "已记下。"), json: json)
        case "act":
            guard let report = SlimStore.report() else { return finish([:], SlimText.pick("No scan yet. Run slim scan.", "还没扫过，先跑 slim scan。"), json: json, ok: false, code: "no_scan") }
            let items = ids.compactMap { id in report.items.first { $0.id == id } }
            guard items.count == ids.count else { return finish([:], SlimText.pick("Some ids are not in the last scan.", "有 id 不在上次扫描里。"), json: json, ok: false, code: "unknown_id") }
            if dryRun {
                let text = items.map { "\(SlimModel.verb($0.action)) \($0.name) · \(SlimModel.size($0.bytes ?? $0.memory)) · \($0.reversible ? SlimText.pick("can be undone", "能撤") : SlimText.pick("cannot be undone", "不能撤"))" }
                return finish(["dryRun": true, "items": plain(items)], text.joined(separator: "\n"), json: json)
            }
            let outcomes = items.map { SlimFiles.perform($0, closing: LiveSlimEngine.close) }
            let trashed = outcomes.reduce(into: [String: String]()) { $0.merge($1.trashed) { a, _ in a } }
            if !trashed.isEmpty { try? SlimStore.write(trashed, undoURL) }
            _ = engine.scan(.only(Set(items.filter { $0.tab == .disk }.map(\.id))), previous: report)
            let bad = outcomes.filter { !$0.ok }
            let text = zip(items, outcomes).map { "\($1.ok ? "✓" : "✗") \($0.name) \(SlimModel.size($1.freed)) \($1.message)" }.joined(separator: "\n")
            return finish(["dryRun": false, "outcomes": plain(outcomes)], text, json: json, ok: bad.isEmpty, code: "not_done")
        default:
            guard let data = try? Data(contentsOf: undoURL), let trashed = try? SlimStore.decoder.decode([String: String].self, from: data), !trashed.isEmpty else {
                return finish(["restored": []], SlimText.pick("Nothing to put back.", "没有可放回的。"), json: json)
            }
            if dryRun { return finish(["dryRun": true, "restore": trashed], trashed.values.sorted().joined(separator: "\n"), json: json) }
            let failed = SlimFiles.restore(trashed)
            if failed.isEmpty { try? FileManager.default.removeItem(at: undoURL) }
            return finish(["restored": trashed.values.sorted(), "failed": failed], failed.isEmpty ? SlimText.pick("Put back.", "已放回。") : failed.joined(separator: "\n"), json: json, ok: failed.isEmpty)
        }
    }
}

/// Offscreen self-test engine: the real engine's shapes, nothing on this Mac is read or changed.
final class StubSlimEngine: SlimEngine {
    var calls: [String] = []
    var fail = false
    var report: SlimReport
    var saved = SlimChoices()
    init() {
        func app(_ n: String, _ group: String, _ verdict: SlimItem.Verdict, _ mib: UInt64, running: Bool = false) -> SlimItem {
            SlimItem(id: "app:/Applications/\(n).app", tab: .apps, group: group, name: n, note: SlimText.pick("Sample note.", "示例说明。"), verdict: verdict, action: .uninstall,
                     bytes: mib << 20, memory: running ? 90 << 20 : nil, cpuSeconds: running ? 120 : nil, lastUsed: verdict == .keep ? "2027-01-01" : nil, running: running,
                     bundleID: "test.\(n.lowercased())", paths: ["/Applications/\(n).app"])
        }
        let one = SlimText.pick("Clipboard", "剪贴板"), two = SlimText.pick("Browsers", "浏览器")
        report = SlimReport(scannedAt: Date(), diskAt: Date(), usageAt: Date())
        report.items = [app("Alpha", one, .keep, 4, running: true), app("Beta", one, .act, 60), app("Gamma", one, .act, 40), app("Delta", one, .ask, 30), app("Web", two, .keep, 900, running: true), app("Web Preview", two, .later, 200),
            SlimItem(id: "own:x", tab: .own, group: SlimText.pick("Merge", "合并"), name: "X", note: SlimText.pick("Sample note.", "示例说明。"), verdict: .act, action: .record, now: "90 MB", goal: "40 MB"),
            SlimItem(id: "now:cpu", tab: .now, group: SlimText.pick("Processor", "处理器"), name: "worker", note: "PID 77", verdict: .ask, action: .end, memory: 9 << 20, cpuSeconds: 17_000, running: true, pid: 77, token: "77:1:1"),
            SlimItem(id: "disk:a", tab: .disk, group: SlimText.pick("Can be rebuilt", "能重建"), name: SlimText.pick("Package cache", "包缓存"), note: SlimText.pick("Downloads again.", "随时能重下。"), verdict: .act, action: .clear, bytes: 48 << 30, paths: ["/c"]),
            SlimItem(id: "disk:b", tab: .disk, group: SlimText.pick("Take a look", "要你看一眼"), name: SlimText.pick("Work files", "中间件"), note: SlimText.pick("Sample note.", "示例说明。"), verdict: .ask, action: .trash, bytes: 17 << 30, paths: ["/d"])]
    }
    func scan(_ mode: SlimScanner.Disk, previous: SlimReport?) -> SlimReport? { report }
    func perform(_ item: SlimItem) -> SlimOutcome {
        calls.append("\(item.action.rawValue) \(item.name)")
        if fail { return SlimOutcome(id: item.id, ok: false, message: SlimText.pick("Sample: not allowed", "示例：没有权限")) }
        report.items.removeAll { $0.id == item.id }
        return SlimOutcome(id: item.id, ok: true, message: "", freed: item.bytes ?? 0, trashed: item.action == .uninstall ? ["/T/\(item.name)": item.paths[0]] : [:])
    }
    func restore(_ trashed: [String: String]) -> [String] { calls.append("restore " + trashed.values.sorted().joined(separator: " ")); return [] }
    func reopen(_ bundleIDs: [String]) -> ReopenResult { ReopenResult(opened: bundleIDs) }
    func choices() -> SlimChoices { saved }
    func save(_ choices: SlimChoices) { saved = choices }
}

extension SlimModel {
    static func selfTest(window: NSWindow) -> [String: Bool] {
        var checks: [String: Bool] = [:]
        let model = SlimModel(), stub = StubSlimEngine()
        model.engine = stub; model.window = window; model.load(stub.report)
        func settle() { let end = Date().addingTimeInterval(3); repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } while model.busy && Date() < end }
        let beta = "app:/Applications/Beta.app", gamma = "app:/Applications/Gamma.app", delta = "app:/Applications/Delta.app"
        checks["slim.suggestion_is_the_suggested_rows"] = model.suggestion?.ids == [beta, gamma] && model.groups.count == 2 && model.tabs.count == 4
        model.act([beta, gamma]); settle()
        checks["slim.uninstall_says_trash_and_counts"] = stub.calls == ["uninstall Beta", "uninstall Gamma"] && model.canUndo && model.suggestion == nil && model.toast?.contains("2") == true && model.toast?.contains("1") == true
        window.undoManager?.undo(); settle()
        checks["slim.undo_puts_back"] = stub.calls.last == "restore /Applications/Beta.app /Applications/Gamma.app"
        model.decide("keep", [delta])
        checks["slim.keep_moves_to_decided"] = model.groups.last?.id == settled && model.groups.last?.ids == [delta] && !model.order.contains(delta) && stub.saved.active(delta) == "keep"
        window.undoManager?.undo(); settle()
        checks["slim.keep_undo"] = model.order.contains(delta) && stub.saved.active(delta) == nil
        model.tab = .own; model.act(["own:x"]); settle()
        checks["slim.own_only_records"] = stub.saved.active("own:x") == "do" && !stub.calls.contains { $0.contains("record") }
        model.tab = .disk
        var asked = "", go: (() -> Void)?
        model.confirm = { asked = $1; go = $2 }
        let before = stub.calls.count
        model.act(["disk:a"])
        checks["slim.clear_asks_first"] = stub.calls.count == before && asked.contains(SlimText.pick("Package cache", "包缓存"))
        go?(); settle()
        checks["slim.clear_has_no_undo"] = stub.calls.last?.hasPrefix("clear") == true && !model.canUndo
        stub.fail = true
        model.selection.set(["disk:b"]); model.act(["disk:b"]); settle()
        checks["slim.failure_keeps_ticks_and_says_why"] = model.selection.contains("disk:b") && model.toast?.contains(SlimText.pick("not allowed", "没有权限")) == true
        return checks
    }

    /// The window's content drawn offscreen, one picture per page: made-up rows, or a report named by LITEGAUGE_SLIM_REPORT.
    static func pictures() -> [(name: String, view: NSView)] {
        let stub = StubSlimEngine()
        if let path = ProcessInfo.processInfo.environment["LITEGAUGE_SLIM_REPORT"], let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
           let report = try? SlimStore.decoder.decode(SlimReport.self, from: data) { stub.report = report }
        return SlimItem.Tab.allCases.map { tab in
            let model = SlimModel(); model.engine = stub; model.load(stub.report); model.tab = tab; model.focus = model.items.dropFirst().first?.id
            let host = NSHostingView(rootView: SlimView(model: model).background(SwiftUI.Color(nsColor: .windowBackgroundColor)))
            host.frame = NSRect(x: 0, y: 0, width: 1400, height: 860); host.appearance = NSAppearance(named: .aqua)
            return ("native-ui-slim-\(tab.rawValue).png", host)
        }
    }
}
