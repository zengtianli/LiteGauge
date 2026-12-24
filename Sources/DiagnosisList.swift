import AppKit
import SwiftUI

// The diagnosis window's decision list (docs/list-pages.md; sample ~/Apps/handoffs/litegauge-诊断列表样板-20261207.html):
// which apps to close and which to keep protected. Two checkable groups from the same plan `care reclaim --dry-run`
// shows; the system's batch is the plan's own targets. Built-in protection and system UI are listed read-only below.
// Every action goes through the same engine as the command line:
//   close      care reclaim --only <id>… --keep-background --yes   (normal quit only; undo = reopen, windows don't come back)
//   protect    care protect add <id>                             (undo = remove)
//   unprotect  care protect remove <id>                          (undo = add)
//   reopen     care reopen <id>…

/// What the list asks of the engine. The app uses `LiveDiagnosisEngine`; the offscreen self-test a stub with the same shapes.
protocol DiagnosisEngine {
    func plan() throws -> ReclaimResult
    func close(_ bundleIDs: [String]) throws -> ReclaimResult
    /// The user's own rules that keep these apps; a prefix rule covers more than the apps asked about.
    func protectionRules(_ bundleIDs: [String]) throws -> [String]
    func protect(_ patterns: [String], add: Bool) throws
    func reopen(_ bundleIDs: [String]) -> ReopenResult
}

struct LiveDiagnosisEngine: DiagnosisEngine {
    func plan() throws -> ReclaimResult {
        try CareRuntime.reclaim(.init(dryRun: true, trigger: "window", keepApps: false, keepBackground: false, only: []))
    }
    func close(_ bundleIDs: [String]) throws -> ReclaimResult {
        try CareRuntime.reclaim(.init(dryRun: false, trigger: "window", keepApps: false, keepBackground: true, only: bundleIDs))
    }
    func protectionRules(_ bundleIDs: [String]) throws -> [String] { try CareStore().policy().protection.userRules(for: bundleIDs) }
    func protect(_ patterns: [String], add: Bool) throws {
        try CareStore().changeProtection { protection in
            var last = AppProtection.Change.added
            for pattern in patterns { last = try add ? protection.add(pattern) : protection.remove(pattern) }
            return last
        }
    }
    func reopen(_ bundleIDs: [String]) -> ReopenResult { AppReopener.reopen(bundleIDs) }
}

struct ReopenResult {
    struct Failure { let id: String; let name: String; let message: String }
    var opened: [String] = []
    var missing: [String] = []
    var failed: [Failure] = []
    /// What the window's toast and `care reopen` say.
    var text: String {
        var text = String(localized: "已重新打开 \(opened.count) 个（窗口和没存的内容回不来）")
        if !missing.isEmpty { text += String(localized: "；没装：") + missing.joined(separator: "、") }
        if !failed.isEmpty { text += String(localized: "；没打开：") + failed.map { "\($0.name)（\($0.message)）" }.joined(separator: "、") }
        return text
    }
}

/// Opens apps again by bundle id, in the background, without stealing focus. Waits for the system's answer to each
/// request: a command that exits right after asking opens nothing, and an app the system refuses is not reopened.
enum AppReopener {
    static let waitSeconds: Double = 20
    static func reopen(_ bundleIDs: [String]) -> ReopenResult {
        var outcome = ReopenResult()
        var requests: [(id: String, name: String, answer: ResourceActions.OpenResult)] = []
        for id in bundleIDs {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { outcome.missing.append(id); continue }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            let answer = ResourceActions.OpenResult()
            let open = {
                NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in answer.finish(error) }
            }
            if Thread.isMainThread { open() } else { DispatchQueue.main.async(execute: open) }
            requests.append((id, FileManager.default.displayName(atPath: url.path), answer))
        }
        _ = ResourceActions.wait(waitSeconds) { requests.allSatisfy { $0.answer.state.0 } }
        for request in requests {
            let (answered, error) = request.answer.state
            if answered && error == nil { outcome.opened.append(request.id); continue }
            outcome.failed.append(.init(id: request.id, name: request.name, message: error ?? String(localized: "\(Int(waitSeconds)) 秒内系统没有回应")))
        }
        return outcome
    }
}

@MainActor final class DiagnosisListModel: ObservableObject {
    struct Row: Equatable { let id: String; let name: String; let bytes: UInt64?; let detail: String; let pid: Int32 }
    @Published private(set) var closeable: [Row] = []
    @Published private(set) var userProtected: [Row] = []
    @Published private(set) var locked: [Row] = []
    @Published private(set) var systemCount = 0
    @Published private(set) var backgroundCount = 0
    @Published private(set) var loaded = false
    @Published var focus: String?
    @Published var open: Set<String> = []
    @Published private(set) var toast: String?
    @Published private(set) var canUndo = false
    @Published private(set) var busy = false
    let selection = BatchSelection()
    var engine: DiagnosisEngine = LiveDiagnosisEngine()
    weak var window: NSWindow?
    /// After an action: the window re-reads its numbers.
    var changed: (() -> Void)?
    /// The suggestion's 照办: the window's full recommended run (close these apps, end idle background, reclaim).
    var recommend: (() -> Void)?
    /// Answers the question about removing a prefix rule; the offscreen self-test injects it, a click gets the sheet.
    var confirmRules: (([String], @escaping () -> Void) -> Void)?
    /// Records what each action asked the engine, for the offscreen self-test.
    private(set) var log: [String] = []
    private var undoAction: (() -> Void)?
    private let work = DispatchQueue(label: "cyou.tianli.litegauge.decisions", qos: .userInitiated)

    static func rows(_ decisions: [AppDecision]) -> [Row] {
        var seen = Set<String>()
        return decisions.sorted { ($0.footprintBytes ?? 0) > ($1.footprintBytes ?? 0) }.compactMap { d in
            guard seen.insert(d.bundleID).inserted else { return nil }
            return Row(id: d.bundleID, name: d.name, bytes: d.footprintBytes, detail: d.detail, pid: d.pid)
        }
    }

    func apply(_ plan: ReclaimResult) {
        closeable = Self.rows(plan.apps)
        userProtected = Self.rows(plan.protectedApps.filter { $0.reason == "user" })
        locked = Self.rows(plan.protectedApps.filter { !["user", "system"].contains($0.reason) })
        systemCount = plan.protectedApps.filter { $0.reason == "system" }.count
        backgroundCount = plan.processes.count
        loaded = true
        selection.keep(only: Set(closeable.map(\.id) + userProtected.map(\.id)))
    }

    /// Re-reads the plan off the main thread.
    func reload() {
        let engine = self.engine
        work.async {
            let plan = try? engine.plan()
            DispatchQueue.main.async { [weak self] in if let plan { self?.apply(plan) } }
        }
    }

    /// The window's full recommended run owns the list while it works; afterwards the list shows the plan read after it.
    func beginRun() { busy = true }
    func endRun(_ plan: ReclaimResult?) {
        busy = false
        if let plan { apply(plan) }
    }

    // MARK: Presentation

    static let closeTint = SwiftUI.Color(red: 0.16, green: 0.42, blue: 0.85)
    static let keepTint = SwiftUI.Color(red: 0.13, green: 0.55, blue: 0.29)
    var groups: [BatchGroup] {
        var out = [BatchGroup(id: "close", title: String(localized: "可以关"), ids: closeable.map(\.id),
                              fill: Self.closeTint.opacity(0.07), tint: Self.closeTint)]
        if !userProtected.isEmpty {
            out.append(BatchGroup(id: "keep", title: String(localized: "你加的保护"), ids: userProtected.map(\.id),
                                  fill: Self.keepTint.opacity(0.07), tint: Self.keepTint))
        }
        return out
    }
    func row(_ id: String) -> Row? { closeable.first { $0.id == id } ?? userProtected.first { $0.id == id } }
    func isCloseable(_ id: String) -> Bool { closeable.contains { $0.id == id } }
    var picked: [String] { selection.ordered(closeable.map(\.id) + userProtected.map(\.id)) }

    static func bytes(_ value: UInt64?) -> String { value.map(DiagnosticFormat.bytes) ?? "—" }
    static func total(_ rows: [Row]) -> UInt64 { rows.reduce(0) { $0 + ($1.bytes ?? 0) } }

    var suggestion: BatchSuggestion? {
        guard !closeable.isEmpty else { return nil }
        let text = String(localized: "建议关闭 \(closeable.count) 个能关的应用（约 \(Self.bytes(Self.total(closeable)))），再清理空闲后台并回收内存。只发正常退出，有没存的会停在保存提示。")
        return BatchSuggestion(id: "close", text: text, ids: closeable.map(\.id),
                               actions: [BatchAction(id: "close", title: String(localized: "照办"))])
    }
    var barActions: [BatchAction] {
        let ids = picked
        var actions: [BatchAction] = []
        if ids.contains(where: isCloseable) {
            actions.append(BatchAction(id: "close", title: String(localized: "正常关闭")))
            actions.append(BatchAction(id: "protect", title: String(localized: "加入保护")))
        }
        if ids.contains(where: { !isCloseable($0) }) { actions.append(BatchAction(id: "unprotect", title: String(localized: "移出保护"))) }
        return actions
    }
    func menu(_ ids: [String]) -> [BatchAction] {
        var actions: [BatchAction] = []
        if ids.contains(where: isCloseable) {
            actions += [BatchAction(id: "close", title: String(localized: "正常关闭")), BatchAction(id: "protect", title: String(localized: "加入保护"))]
        }
        if ids.contains(where: { !isCloseable($0) }) { actions.append(BatchAction(id: "unprotect", title: String(localized: "移出保护"))) }
        actions.append(BatchAction(id: "copy", title: String(localized: "拷贝名称与占用"), lead: ""))
        return actions
    }
    var footnote: String {
        var parts: [String] = []
        if !locked.isEmpty { parts.append(String(localized: "内置保护不会关：") + locked.map(\.name).joined(separator: "、")) }
        if systemCount > 0 { parts.append(String(localized: "系统界面 \(systemCount) 个不处理")) }
        if backgroundCount > 0 { parts.append(String(localized: "另有 \(backgroundCount) 个空闲系统后台，「按建议处理」时一并正常结束")) }
        return parts.joined(separator: "；") + (parts.isEmpty ? "" : "。")
    }

    // MARK: Actions

    func run(_ action: BatchAction, _ ids: [String]) {
        switch action.id {
        case "close": close(ids.filter(isCloseable))
        case "protect": protect(ids.filter(isCloseable), add: true)
        case "unprotect": protect(ids.filter { !isCloseable($0) }, add: false)
        case "copy": copy(ids)
        default: break
        }
    }
    /// ⌘↩ and the row's own button: the action that fits the row.
    func primary(_ id: String) {
        isCloseable(id) ? close([id]) : protect([id], add: false)
    }

    func close(_ ids: [String]) {
        guard !ids.isEmpty, !busy else { return }
        busy = true; log.append("close " + ids.joined(separator: " "))
        let engine = self.engine
        work.async {
            let result = Result { try engine.close(ids) }
            let plan = try? engine.plan()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                if let plan { self.apply(plan) }
                switch result {
                case .success(let value):
                    let closed = value.apps.filter { $0.result == "closed" }.map(\.bundleID)
                    let waiting = value.apps.filter { $0.result == "pending_save" }.count
                    var text = String(localized: "已正常关闭 \(closed.count) 个，还剩 \(self.closeable.count) 个能关")
                    if waiting > 0 { text += String(localized: "；\(waiting) 个停在保存提示，没关") }
                    if closed.isEmpty && waiting == 0 { text = String(localized: "没有关掉：") + value.message }
                    self.selection.remove(ids)
                    self.offer(text, name: String(localized: "关闭应用"), undo: closed.isEmpty ? nil : { [weak self] in self?.reopen(closed) })
                case .failure(let error):
                    self.offer(String(localized: "这次没关成：") + ((error as? ResourceActionError)?.message ?? error.localizedDescription), name: "", undo: nil)
                }
                self.changed?()
            }
        }
    }

    func reopen(_ ids: [String]) {
        busy = true; log.append("reopen " + ids.joined(separator: " "))
        let engine = self.engine
        work.async {
            let outcome = engine.reopen(ids)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                self.offer(outcome.text, name: "", undo: nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.reload() }
            }
        }
    }

    func protect(_ ids: [String], add: Bool) {
        guard !ids.isEmpty, !busy else { return }
        guard !add else { change(ids, for: ids, add: true); return }
        do {
            // An app kept by a prefix rule comes off only with that rule, which frees every app below the prefix: ask first.
            let rules = try engine.protectionRules(ids), prefixes = rules.filter { $0.hasSuffix(".*") }
            if prefixes.isEmpty { change(rules, for: ids, add: false) }
            else { askAboutRules(prefixes) { [weak self] in self?.change(rules, for: ids, add: false) } }
        } catch {
            offer(String(localized: "保护名单没改成：") + ((error as? ResourceActionError)?.message ?? error.localizedDescription), name: "", undo: nil)
        }
    }

    private func askAboutRules(_ prefixes: [String], then remove: @escaping () -> Void) {
        if let confirmRules { confirmRules(prefixes, remove); return }
        let alert = NSAlert(); alert.messageText = String(localized: "移除保护规则 \(prefixes.joined(separator: "、"))？")
        alert.informativeText = String(localized: "选中的应用由这条前缀规则保护。移除后，该前缀下的应用都不再受它保护，可以被关闭。")
        alert.addButton(withTitle: String(localized: "移除规则")); alert.addButton(withTitle: String(localized: "取消"))
        guard let window else { if alert.runModal() == .alertFirstButtonReturn { remove() }; return }
        alert.beginSheetModal(for: window) { response in if response == .alertFirstButtonReturn { remove() } }
    }

    /// Adds or removes these rules for the apps the user picked.
    private func change(_ patterns: [String], for ids: [String], add: Bool) {
        log.append((add ? "protect " : "unprotect ") + patterns.joined(separator: " "))
        do {
            try engine.protect(patterns, add: add)
            selection.remove(ids)
            let prefixes = patterns.filter { $0.hasSuffix(".*") }
            let text = add ? String(localized: "已把 \(ids.count) 个加入保护，以后不会关")
                : prefixes.isEmpty ? String(localized: "已移出保护 \(ids.count) 个，现在可以关")
                : String(localized: "已移除保护规则 \(prefixes.joined(separator: "、"))，该前缀下的应用现在可以关")
            offer(text, name: add ? String(localized: "加入保护") : String(localized: "移出保护")) { [weak self] in
                guard let self else { return }
                self.log.append((add ? "unprotect " : "protect ") + patterns.joined(separator: " "))
                try? self.engine.protect(patterns, add: !add)
                self.offer(add ? String(localized: "已移出保护 \(ids.count) 个") : String(localized: "已改回保护 \(ids.count) 个"), name: "", undo: nil)
                self.reload(); self.changed?()
            }
        } catch {
            offer(String(localized: "保护名单没改成：") + ((error as? ResourceActionError)?.message ?? error.localizedDescription), name: "", undo: nil)
        }
        reload(); changed?()
    }

    func copy(_ ids: [String]) {
        let text = ids.compactMap { row($0) }.map { "\($0.name)\t\(Self.bytes($0.bytes))\t\($0.id)" }.joined(separator: "\n")
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
    }

    func preview(_ id: String) {
        guard let row = row(id) else { return }
        let hint = isCloseable(id) ? String(localized: "可以关：勾上后「正常关闭」，或 ⌘↩ 关这一个。") : String(localized: "你加的保护：不会被关；「移出保护」后可以关。")
        let page = QuickPreview.cardPage(title: row.name, subtitle: Self.bytes(row.bytes) + " · PID \(row.pid)", hint: hint + "\n" + row.id)
        guard let file = QuickPreview.scratchFile(named: "litegauge-\(row.pid).html", contents: page) else { return }
        QuickPreview.shared.toggle(in: window, items: { [QuickPreview.Item(file, title: row.name)] })
    }

    func undo() { window?.undoManager?.undo() ?? undoAction?() }

    /// Says what happened and keeps the undo both on the toast and in the window's undo manager (⌘Z, 编辑 → 撤销).
    private func offer(_ text: String, name: String, undo: (() -> Void)?) {
        toast = text; undoAction = undo; canUndo = undo != nil
        if let undo, let manager = window?.undoManager {
            BatchUndo.register(on: manager, name: name) { [weak self] in self?.undoAction = nil; self?.canUndo = false; undo() }
        }
    }
}

struct DiagnosisListView: View {
    @ObservedObject var model: DiagnosisListModel
    @ObservedObject var selection: BatchSelection
    init(model: DiagnosisListModel) { self.model = model; self.selection = model.selection }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let suggestion = model.suggestion {
                BatchSuggestionRow(suggestion: suggestion, disabled: model.busy, run: { _ in model.recommend?() ?? model.close(suggestion.ids) },
                                   peek: { selection.set(suggestion.ids) })
            }
            ZStack(alignment: .bottom) {
                if model.loaded && model.closeable.isEmpty && model.userProtected.isEmpty {
                    SwiftUI.Text("没有能关的应用。").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    BatchList(groups: model.groups, selection: selection, focus: $model.focus, open: $model.open,
                              onPrimary: { model.primary($0) }, onPreview: { model.preview($0) }, onCopy: { model.copy($0) },
                              disabled: model.busy, scrollKey: "litegauge.diagnosis",
                              menu: { model.menu($0) }, onMenu: { model.run($0, $1) }) { id in row(id) }
                }
                VStack(spacing: 8) {
                    if let toast = model.toast { BatchToast(text: toast, undo: model.canUndo ? { model.undo() } : nil) }
                    if !selection.isEmpty {
                        BatchBar(count: selection.count, actions: model.barActions, disabled: model.busy,
                                 run: { model.run($0, model.picked) }, cancel: { selection.clear() })
                    }
                }.padding(.bottom, 8)
            }
            SwiftUI.Text(model.footnote).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SwiftUI.Text(BatchText.keys(primary: "⌘↩", preview: true, undo: true)).font(.system(size: 11)).foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder private func row(_ id: String) -> some View {
        if let row = model.row(id) {
            HStack(spacing: 8) {
                SwiftUI.Text(row.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                Spacer(minLength: 6)
                SwiftUI.Text(DiagnosisListModel.bytes(row.bytes)).font(.system(size: 12)).monospacedDigit()
                SwiftUI.Text("PID \(row.pid)").font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit().frame(width: 74, alignment: .trailing)
                SwiftUI.Button(model.isCloseable(id) ? String(localized: "关闭") : String(localized: "移出保护")) { model.primary(id) }
                    .controlSize(.small).disabled(model.busy).batchID("litegauge.row.\(id)")
            }
            .background(model.focus == id ? SwiftUI.Color.accentColor.opacity(0.12) : SwiftUI.Color.clear, in: RoundedRectangle(cornerRadius: 6))
        }
    }
}

/// Offscreen self-test engine: answers in the real engine's shapes, records each call, can fail on demand.
final class StubDiagnosisEngine: DiagnosisEngine {
    var calls: [String] = []
    var running: [AppDecision]
    var protected: [AppDecision]
    var failClose = false
    var failReopen = false
    /// Stands for a user rule such as "test.notes.*"; nil means every app is listed by its own id.
    var prefixRule: String?
    init() {
        func app(_ id: String, _ name: String, _ mib: UInt64, _ reason: String, role: String) -> AppDecision {
            AppDecision(pid: Int32(100 + name.count), name: name, bundleID: id, footprintBytes: mib << 20, role: role, reason: reason,
                        detail: reason == "all" ? "未受保护" : reason == "user" ? "用户添加" : "内置：终端", result: "candidate")
        }
        running = [app("test.browser", LifecycleText.pick("Sample Browser", "示例浏览器"), 2048, "all", role: "target"), app("test.chat", LifecycleText.pick("Sample Chat", "示例聊天"), 900, "all", role: "target"),
                   app("test.music", LifecycleText.pick("Sample Music", "示例音乐"), 200, "all", role: "target")]
        protected = [app("test.notes", LifecycleText.pick("Sample Notes", "示例笔记"), 120, "user", role: "protected"), app("test.term", LifecycleText.pick("Sample Terminal", "示例终端"), 80, "builtin", role: "protected")]
    }
    private func result(_ apps: [AppDecision], dry: Bool) -> ReclaimResult {
        var r = ReclaimResult(dryRun: dry, trigger: "window", before: nil, after: nil, processes: [],
                              pressure: PressureOutcome(status: dry ? "preview" : "skipped", performed: false, reachedWarn: false, seconds: 0, reason: ""))
        r.apps = apps; r.protectedApps = protected
        return r
    }
    func plan() throws -> ReclaimResult { result(running, dry: true) }
    func close(_ ids: [String]) throws -> ReclaimResult {
        calls.append("close " + ids.joined(separator: " "))
        if failClose { throw ResourceActionError(message: "示例：读取进程身份失败") }
        let closed = running.filter { ids.contains($0.bundleID) }.map { d -> AppDecision in var c = d; c.result = "closed"; return c }
        running.removeAll { ids.contains($0.bundleID) }
        return result(closed, dry: false)
    }
    func protectionRules(_ ids: [String]) throws -> [String] {
        guard let prefixRule else { return ids }
        return AppProtection(userAdded: [prefixRule]).userRules(for: ids)
    }
    func protect(_ patterns: [String], add: Bool) throws {
        calls.append((add ? "protect " : "unprotect ") + patterns.joined(separator: " "))
        let ids = (running + protected).map(\.bundleID).filter { id in patterns.contains { AppProtection.matches($0, bundleID: id) } }
        if add {
            let moved = running.filter { ids.contains($0.bundleID) }
            running.removeAll { ids.contains($0.bundleID) }
            protected += moved.map { AppDecision(pid: $0.pid, name: $0.name, bundleID: $0.bundleID, footprintBytes: $0.footprintBytes, role: "protected", reason: "user", detail: "用户添加") }
        } else {
            let moved = protected.filter { ids.contains($0.bundleID) && $0.reason == "user" }
            protected.removeAll { ids.contains($0.bundleID) && $0.reason == "user" }
            running += moved.map { AppDecision(pid: $0.pid, name: $0.name, bundleID: $0.bundleID, footprintBytes: $0.footprintBytes, role: "target", reason: "all", detail: "未受保护", result: "candidate") }
        }
    }
    func reopen(_ ids: [String]) -> ReopenResult {
        calls.append("reopen " + ids.joined(separator: " "))
        return failReopen ? ReopenResult(failed: ids.map { .init(id: $0, name: LifecycleText.pick("Sample Browser", "示例浏览器"), message: "示例：应用已损坏") }) : ReopenResult(opened: ids)
    }
}

extension DiagnosisListModel {
    /// The list's behaviour against the stub engine: one engine call per batch, counts in the result, selection cleared,
    /// undo restores, ⌘Z works after the toast, a failure keeps the ticks and says so in words.
    static func selfTest(window: NSWindow) -> [String: Bool] {
        var checks: [String: Bool] = [:]
        let model = DiagnosisListModel(), stub = StubDiagnosisEngine()
        model.engine = stub; model.window = window
        func settle() { let end = Date().addingTimeInterval(3); while (model.busy || Date() < end.addingTimeInterval(-2.8)) && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
        model.apply(try! stub.plan())
        checks["list.groups_and_locked"] = model.closeable.map(\.id) == ["test.browser", "test.chat", "test.music"]
            && model.userProtected.map(\.id) == ["test.notes"] && model.locked.map(\.id) == ["test.term"]
            && model.groups.map(\.id) == ["close", "keep"] && model.footnote.contains(LifecycleText.pick("Sample Terminal", "示例终端"))
        checks["list.suggestion_is_the_plan"] = model.suggestion?.ids == ["test.browser", "test.chat", "test.music"]
        model.selection.set(["test.browser", "test.chat"])
        checks["list.bar_actions"] = model.barActions.map(\.id) == ["close", "protect"]
        model.run(BatchAction(id: "close", title: ""), model.picked); settle()
        checks["list.close_one_call"] = stub.calls == ["close test.browser test.chat"]
        checks["list.close_result_counts"] = model.toast?.contains("2") == true && model.toast?.contains("1") == true && model.selection.isEmpty
            && model.closeable.map(\.id) == ["test.music"] && model.canUndo
        window.undoManager?.undo(); settle()
        checks["list.undo_reopens_after_toast"] = stub.calls.last == "reopen test.browser test.chat"
        model.selection.set(["test.music"])
        model.run(BatchAction(id: "protect", title: ""), model.picked)
        checks["list.protect_moves_group"] = stub.calls.last == "protect test.music" && model.selection.isEmpty
        settle()
        window.undoManager?.undo(); settle()
        checks["list.protect_undo"] = stub.calls.last == "unprotect test.music"
        stub.failClose = true
        model.apply(try! stub.plan()); model.selection.set(["test.music"])
        model.close(["test.music"]); settle()
        checks["list.failure_keeps_ticks_and_says_why"] = model.selection.contains("test.music") && model.toast?.contains("身份") == true
        stub.failReopen = true
        model.reopen(["test.browser"]); settle()
        checks["list.reopen_failure_is_named"] = model.toast?.contains(LifecycleText.pick("Sample Browser", "示例浏览器")) == true && model.toast?.contains("已损坏") == true
        stub.prefixRule = "test.notes.*"
        var asked: [String] = [], answer: (() -> Void)?
        model.confirmRules = { asked = $0; answer = $1 }
        let callsBefore = stub.calls.count
        model.primary("test.notes")
        checks["list.prefix_rule_asks_first"] = asked == ["test.notes.*"] && stub.calls.count == callsBefore
        answer?(); settle()
        checks["list.prefix_rule_comes_off"] = stub.calls.last == "unprotect test.notes.*" && model.isCloseable("test.notes")
            && model.toast?.contains("test.notes.*") == true
        window.undoManager?.undo(); settle()
        checks["list.prefix_rule_undo"] = stub.calls.last == "protect test.notes.*" && !model.isCloseable("test.notes")
        checks["list.copy_and_preview_hooks"] = model.menu(["test.music"]).contains { $0.id == "copy" } && model.row("test.music") != nil
        return checks
    }
}
