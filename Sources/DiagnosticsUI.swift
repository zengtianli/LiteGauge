import AppKit
import SwiftUI

/// The process table: space previews the row, like Finder (owner-standard 第 6 条).
final class KeyTableView: NSTableView {
    var onSpace: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " ", event.modifierFlags.intersection([.command, .option, .control]).isEmpty, let onSpace {
            onSpace(); return
        }
        super.keyDown(with: event)
    }
}

final class DiagnosticViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    private let summary = NSTextField(wrappingLabelWithString: String(localized: "点击刷新，检查当前资源占用。"))
    private let outcome = NSTextField(wrappingLabelWithString: "")
    private let advice = NSTextField(wrappingLabelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: String(localized: "下面的进程列表可用于核对；建议和后台处理不需要逐个选择。"))
    private let status = NSTextField(wrappingLabelWithString: "")
    private let table = KeyTableView()
    private let sortControl = NSSegmentedControl(labels: [String(localized: "按内存"), String(localized: "按 CPU")], trackingMode: .selectOne, target: nil, action: nil)
    private let refreshButton = NSButton(title: String(localized: "刷新诊断"), target: nil, action: nil)
    private let autoSwitch = NSSwitch()
    private let settingsButton = NSButton(title: String(localized: "设置…"), target: nil, action: nil)
    private let batchButton = NSButton(title: String(localized: "按建议处理"), target: nil, action: nil)
    private let autoState = NSTextField(wrappingLabelWithString: "")
    private let work = DispatchQueue(label: "cyou.tianli.litegauge.diagnosis", qos: .utility)
    private(set) var diagnosis: ResourceDiagnosis?
    private(set) var rows: [ResourceGroup] = []
    private(set) var busy = false
    private var sampling = false   // the status line still says so; the finished sample replaces it
    private var closeCount = 0
    var careStore = CareStore()    // the offscreen acceptance points it at a scratch folder
    /// The decision list (DiagnosisList.swift): which apps to close, which to keep protected.
    let decisions = DiagnosisListModel()
    private lazy var decisionsView = NSHostingView(rootView: DiagnosisListView(model: decisions))
    // Used by the offscreen button acceptance; production always uses the shared native runtime.
    var recommendationRunner: (() throws -> CareRunResult)?
    var operationOutcome: String { outcome.stringValue }
    var operationOutcomeVisible: Bool {
        view.layoutSubtreeIfNeeded()
        let frame = outcome.convert(outcome.bounds, to: view)
        return !frame.isEmpty && view.bounds.contains(frame)
    }
    func activateRecommendationsForTest() { batchButton.performClick(nil) }
    var recommendationsWithoutSelection: Bool { !advice.stringValue.isEmpty && table.selectedRow == -1 }
    var adviceText: String { advice.stringValue }
    var batchTitle: String { batchButton.title }
    var batchWithoutSelection: Bool { batchButton.isEnabled && table.selectedRow == -1 }
    var automaticSwitchOn: Bool { autoSwitch.state == .on }
    var automaticStateText: String { autoState.stringValue }
    var statusText: String { status.stringValue }
    private var selectedGroup: ResourceGroup? { rows.indices.contains(table.selectedRow) ? rows[table.selectedRow] : nil }

    override func loadView() {
        let root = NSBox(frame: NSRect(x: 0, y: 0, width: 760, height: 900))
        root.boxType = .custom; root.borderWidth = 0; root.fillColor = .windowBackgroundColor
        root.contentViewMargins = .zero
        view = root
        let content = root.contentView!
        let heading = NSTextField(labelWithString: String(localized: "建议操作，后台自动处理"))
        heading.font = .systemFont(ofSize: 20, weight: .semibold)
        summary.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        outcome.font = .systemFont(ofSize: 13, weight: .semibold)
        advice.font = .systemFont(ofSize: 12); advice.textColor = .secondaryLabelColor
        detail.font = .systemFont(ofSize: 11); detail.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 12)
        status.maximumNumberOfLines = 3; status.lineBreakMode = .byTruncatingTail
        sortControl.selectedSegment = 0; sortControl.target = self; sortControl.action = #selector(sortChanged)
        refreshButton.target = self; refreshButton.action = #selector(refresh)
        refreshButton.keyEquivalent = "r"; refreshButton.keyEquivalentModifierMask = .command
        autoSwitch.target = self; autoSwitch.action = #selector(toggleAutomatic); autoSwitch.controlSize = .small
        settingsButton.target = self; settingsButton.action = #selector(openSettings)
        let autoLabel = NSTextField(labelWithString: String(localized: "内存超预算时自动处理")); autoLabel.font = .systemFont(ofSize: 13)
        batchButton.target = self; batchButton.action = #selector(runRecommendations)
        autoState.font = .systemFont(ofSize: 11); autoState.textColor = .secondaryLabelColor
        let toolbar = NSStackView(views: [sortControl, NSView(), refreshButton]); toolbar.orientation = .horizontal
        for (name, title, width) in [("app", String(localized: "应用 / 后台进程"), 330.0), ("memory", String(localized: "内存"), 112.0), ("cpu", String(localized: "CPU · 单核 100%"), 134.0), ("count", String(localized: "进程"), 70.0)] {
            let column = NSTableColumn(identifier: .init(name)); column.title = title; column.width = width
            column.minWidth = name == "app" ? 120 : 55
            table.addTableColumn(column)
        }
        table.delegate = self; table.dataSource = self; table.rowHeight = 27
        // 照系统 App：空格预览这一行、⌘C 拷贝、右键菜单（owner-standard 第 6 条）。
        table.onSpace = { [weak self] in self?.previewSelected() }
        table.menu = NSMenu(); table.menu?.delegate = self
        table.usesAlternatingRowBackgroundColors = true; table.allowsEmptySelection = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let scroll = NSScrollView(); scroll.documentView = table; scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let buttons = NSStackView(views: [autoSwitch, autoLabel, NSView(), settingsButton, batchButton]); buttons.orientation = .horizontal
        let note = NSTextField(wrappingLabelWithString: String(localized: "关闭只发正常退出请求，不强制结束；下载和页面任务可能中断，保存提示由应用处理。终端、Claude、Codex、Shadowrocket、Karabiner、输入法、系统界面和保护名单内的应用不会被关闭（litegauge care protect list）。回收期间读数短暂升高。进程计账内存不能相加当作物理 RAM。"))
        note.font = .systemFont(ofSize: 10); note.textColor = .tertiaryLabelColor
        // The suggestion row in the list is the one entry for「按建议处理」; the old button stays as the self-test's hook.
        batchButton.isHidden = true; advice.isHidden = true
        decisions.recommend = { [weak self] in self?.runRecommendations() }
        decisions.changed = { [weak self] in self?.refresh() }
        let listTitle = NSTextField(labelWithString: String(localized: "全部进程（核对用）")); listTitle.font = .systemFont(ofSize: 12, weight: .semibold)
        let stack = NSStackView(views: [heading, summary, buttons, autoState, outcome, advice, decisionsView, listTitle, toolbar, scroll, detail, status, note])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 150),
            decisionsView.heightAnchor.constraint(greaterThanOrEqualToConstant: 240),
            detail.heightAnchor.constraint(equalToConstant: 50), status.heightAnchor.constraint(greaterThanOrEqualToConstant: 34)
        ])
        // The list scrolls inside its own area, so the host reports no size of its own: SwiftUI measures its wrapping
        // texts at no width (one character a line) and that stretched the window past the screen. Height = the
        // 240pt floor below plus whatever the window has spare.
        decisionsView.sizingOptions = []
        decisionsView.setContentHuggingPriority(.defaultLow - 1, for: .vertical)
        decisionsView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        for sub in [summary, advice, decisionsView, toolbar, scroll, detail, buttons, autoState, status, outcome, note] {
            sub.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        batchButton.isEnabled = false
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(policyDidChange), name: CareStore.policyChanged, object: nil)
    }
    deinit { DistributedNotificationCenter.default().removeObserver(self) }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row), let column = tableColumn else { return nil }
        let group = rows[row], value: String
        switch column.identifier.rawValue {
        case "memory": value = DiagnosticFormat.memory(group)
        case "cpu": value = DiagnosticFormat.cpu(group)
        case "count": value = String(group.processes.count)
        default: value = group.name
        }
        let field = NSTextField(labelWithString: value)
        field.font = .systemFont(ofSize: 12, weight: column.identifier.rawValue == "app" ? .medium : .regular)
        field.lineBreakMode = .byTruncatingTail
        field.toolTip = value
        return field
    }
    func tableViewSelectionDidChange(_ notification: Notification) { updateSelection(); QuickPreview.shared.refresh() }

    /// One page of large text for the selected group: memory, CPU, processes (QuickPreview, the system Quick Look panel).
    func previewSelected() {
        guard let group = selectedGroup else { return }
        let lines = group.processes.prefix(12).map { "\($0.name) · PID \($0.identity.pid) · \($0.footprintBytes.map(DiagnosticFormat.bytes) ?? "—") · CPU \($0.cpuPercent.map { String(format: "%.1f%%", $0) } ?? "—")" }
        let page = QuickPreview.cardPage(title: group.name, subtitle: DiagnosticFormat.memory(group) + " · CPU " + DiagnosticFormat.cpu(group),
                                         hint: lines.joined(separator: "\n") + (group.processes.count > 12 ? "\n…" : ""))
        guard let file = QuickPreview.scratchFile(named: "litegauge-group.html", contents: page) else { return }
        QuickPreview.shared.toggle(in: view.window, items: { [QuickPreview.Item(file, title: group.name)] }, onKey: { [weak self] event in
            guard let self, [125, 126].contains(event.keyCode) else { return false }   // ↑↓ move the row while the panel is open
            let next = max(0, min(self.rows.count - 1, self.table.selectedRow + (event.keyCode == 125 ? 1 : -1)))
            self.table.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false); self.table.scrollRowToVisible(next)
            QuickPreview.shared.close(); self.previewSelected(); return true
        })
    }
    @objc func copy(_ sender: Any?) {
        guard let group = selectedGroup else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("\(group.name)\t\(DiagnosticFormat.memory(group))\t\(DiagnosticFormat.cpu(group))\t\(group.processes.count)", forType: .string)
    }
    @objc private func revealInFinder() {
        guard let path = selectedGroup?.bundlePath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard rows.indices.contains(row) else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        menu.addItem(withTitle: String(localized: "快速查看"), action: #selector(previewFromMenu), keyEquivalent: "").target = self
        menu.addItem(withTitle: String(localized: "拷贝"), action: #selector(copy(_:)), keyEquivalent: "").target = self
        if rows[row].bundlePath != nil { menu.addItem(withTitle: String(localized: "在访达中显示"), action: #selector(revealInFinder), keyEquivalent: "").target = self }
    }
    @objc private func previewFromMenu() { previewSelected() }

    /// ⌘F（PageFind）：the decision list's rows first, then the process table's, by name.
    func findMatches(_ query: String) -> [(decision: String?, row: Int?)] {
        let q = query.lowercased()
        let decided = (decisions.closeable + decisions.userProtected).filter { $0.name.lowercased().contains(q) }.map { (decision: Optional($0.id), row: Optional<Int>.none) }
        let listed = rows.indices.filter { rows[$0].name.lowercased().contains(q) }.map { (decision: Optional<String>.none, row: Optional($0)) }
        return decided + listed
    }
    func showMatch(_ match: (decision: String?, row: Int?)?) {
        if let id = match?.decision { decisions.focus = id }
        if let row = match?.row { table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false); table.scrollRowToVisible(row) }
    }

    private func updateSelection() {
        guard let group = selectedGroup else {
            detail.stringValue = String(localized: "下面的进程列表可用于核对；建议和后台处理不需要逐个选择。"); return
        }
        let processLines = group.processes.prefix(3).map {
            "\($0.name) · PID \($0.identity.pid) · \($0.footprintBytes.map(DiagnosticFormat.bytes) ?? "—") · CPU \($0.cpuPercent.map { String(format: "%.1f%%", $0) } ?? "—")"
        }
        detail.stringValue = processLines.joined(separator: "\n")
    }
    func apply(_ value: ResourceDiagnosis, careReport: CareReport? = nil, carePolicy: CarePolicy? = nil) {
        loadViewIfNeeded()
        diagnosis = value
        let previous = selectedGroup?.id
        rows = value.sorted(sortControl.selectedSegment == 0 ? .memory : .cpu)
        table.reloadData()
        if let previous, let row = rows.firstIndex(where: { $0.id == previous }) { table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        if let m = value.system.memory {
            summary.stringValue = String(localized: "内存 \(MetricFormat.gib(m.usedBytes)) / \(MetricFormat.gib(m.totalBytes)) · 压力\(m.pressure) · 压缩 \(MetricFormat.gib(m.compressedBytes)) · 交换 \(m.swapUsedBytes.map(MetricFormat.gib) ?? "—")")
        } else { summary.stringValue = String(localized: "系统内存读数不可用") }
        do {
            let report = try careReport ?? CareRuntime.preview(value, batch: true)
            advice.stringValue = report.lines.prefix(5).joined(separator: "\n")
            let policy = try carePolicy ?? careStore.policy()
            batchButton.isEnabled = !busy
            closeCount = report.closeCount
            batchButton.title = report.closeCount > 0 ? String(localized: "按建议处理（关闭 \(report.closeCount) 个应用并回收）") : String(localized: "按建议处理（回收内存）")
            batchButton.toolTip = String(localized: "正常关闭未受保护的应用（不强制，有未保存内容的会停在保存提示），清理空闲系统后台并做一次受控回收，约 1 分钟。终端、Claude、Codex 等受保护应用不会被关闭。")
            showAutomatic(policy)
            if careReport == nil, let journal = try? careStore.journal(), journal.checkedAt != nil {
                let clock = DateFormatter(); clock.dateFormat = "HH:mm:ss"
                status.stringValue = String(localized: "当前建议：") + (report.closeCount > 0 ? String(localized: "可关闭 \(report.closeCount) 个未受保护的应用并回收内存。") : String(localized: "没有可关闭的应用，可回收内存。"))
                status.toolTip = status.stringValue; sampling = false
                if outcome.stringValue.isEmpty, let reclaim = journal.reclaims?.last,
                   reclaim.at >= (journal.events.last?.at ?? .distantPast) {
                    outcome.stringValue = String(localized: "历史处理 \(clock.string(from: reclaim.at))：") + reclaim.headline + "。"
                } else if outcome.stringValue.isEmpty, let event = journal.events.last {
                    let running = value.groups.contains { CarePlanner.service($0) == event.service }
                    var result = !event.ok && !running ? String(localized: "\(event.service.name)：上次处理未完成；当前未运行。") : "\(event.service.name)：\(event.message)"
                    if let before = event.systemBeforeBytes, let after = event.systemAfterBytes {
                        result += String(localized: "系统已用 \(DiagnosticFormat.bytes(before)) → \(DiagnosticFormat.bytes(after))。")
                    }
                    outcome.stringValue = String(localized: "历史处理 \(clock.string(from: event.at))：") + result
                }
            }
        } catch {
            advice.stringValue = String(localized: "操作策略不可读，自动处理已暂停。")
            batchButton.isEnabled = false
        }
        if !value.errors.isEmpty { status.stringValue = value.errors.joined(separator: "；") }
        else if status.stringValue.isEmpty || sampling {
            let clock = DateFormatter(); clock.dateFormat = "HH:mm:ss"
            status.stringValue = String(localized: "\(clock.string(from: value.sampledAt)) · 读取 \(value.groups.flatMap(\.processes).count) 个进程，\(value.unreadableIdentityCount) 个身份不可读 · 用时 \(String(format: "%.1f", value.sampleSeconds)) 秒")
        }
        sampling = false
        updateSelection()
    }
    private func showAutomatic(_ policy: CarePolicy) {
        autoSwitch.state = policy.memoryBudgetBytes != nil ? .on : .off
        autoState.stringValue = policy.memoryBudgetBytes.map { String(localized: "预算 \(MemoryBudget.label($0))，超过后自动\(policy.automaticSummary)。可在「设置…」里调整。") }
            ?? String(localized: "已关闭：只在点击「按建议处理」时处理。")
    }
    /// A change made in the menu, the settings window or on the command line shows up here too.
    @objc private func policyDidChange() {
        if let policy = try? careStore.policy() { showAutomatic(policy) }
        if recommendationRunner == nil, !decisions.busy { decisions.reload() }
    }
    private func setBusy(_ value: Bool) {
        busy = value; refreshButton.isEnabled = !value; sortControl.isEnabled = !value
        autoSwitch.isEnabled = !value
        batchButton.isEnabled = !value
        updateSelection()
    }
    @objc func refresh() {
        guard !busy else { return }
        setBusy(true); status.stringValue = String(localized: "正在采样资源占用…"); sampling = true
        decisions.window = view.window
        if recommendationRunner == nil { decisions.reload() }
        work.async { [weak self] in
            let result = ResourceDiagnostics.collect()
            DispatchQueue.main.async { guard let self else { return }; self.setBusy(false); self.apply(result) }
        }
    }
    @objc private func sortChanged() { if let diagnosis { apply(diagnosis) } }
    /// The same switch as the menu and the settings window.
    @objc private func toggleAutomatic() {
        do { try careStore.setBudgetEnabled(autoSwitch.state == .on); if let diagnosis { apply(diagnosis) } }
        catch { status.stringValue = String(localized: "设置未保存：") + ((error as? ResourceActionError)?.message ?? error.localizedDescription) }
    }
    @objc private func openSettings() { AppLifecycleUI.shared.show() }
    /// The button closes apps, so a real click is confirmed first with the count. The offscreen acceptance injects a
    /// runner and has no sheet to answer.
    @objc private func runRecommendations() {
        guard !busy else { return }
        guard recommendationRunner == nil, closeCount > 0, let window = view.window else { performRecommendations(); return }
        let alert = NSAlert(); alert.messageText = String(localized: "正常关闭 \(closeCount) 个应用并回收内存？")
        alert.informativeText = String(localized: "未受保护的应用都会收到正常退出请求，有未保存内容的会停在保存提示，不强制结束。终端、Claude、Codex、Shadowrocket、输入与窗口工具和系统界面不会被关闭。随后清理空闲系统后台并做一次受控回收，约 1 分钟。")
        alert.addButton(withTitle: String(localized: "关闭并回收")); alert.addButton(withTitle: String(localized: "取消"))
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.performRecommendations() }
        }
    }
    private func performRecommendations() {
        guard !busy else { return }
        setBusy(true); outcome.stringValue = String(localized: "正在按建议处理并复查…"); outcome.textColor = .labelColor
        status.stringValue = outcome.stringValue
        let stop = WindowCare.shared.begin()
        decisions.beginRun()
        let engine = decisions.engine
        work.async { [weak self] in
            guard let self else { DispatchQueue.main.async { WindowCare.shared.end(stop) }; return }
            let result = Result {
                if let runner = self.recommendationRunner { return try runner() }
                return try CareRuntime.run(batch: true, dryRun: false, shouldContinue: { !stop.isSet }, progress: { [weak self] message in
                    DispatchQueue.main.async { guard let self, self.busy else { return }; self.outcome.stringValue = message }
                })
            }
            let fresh = ResourceDiagnostics.collect()
            let plan = stop.isSet ? nil : (try? engine.plan())   // a quit is waiting for this run: no more scans
            DispatchQueue.main.async { [weak self] in
                // Also when the window is gone: a quit may be waiting for this run.
                defer { WindowCare.shared.end(stop) }
                guard let self else { return }; self.setBusy(false); self.decisions.endRun(plan); self.apply(fresh)
                switch result {
                case .success(let value):
                    let reclaimed = value.reclaim?.acted == true
                    self.outcome.stringValue = value.actions.isEmpty ? value.message : String(localized: "已处理 \(value.performedCount) 项。\n") + value.displayMessage
                    self.outcome.textColor = value.performedCount > 0 || reclaimed ? .labelColor : .systemOrange
                    self.status.stringValue = value.actions.isEmpty ? (reclaimed ? String(localized: "已完成关闭与内存回收并复查。") : String(localized: "本次未执行操作，具体原因见上方。"))
                        : String(localized: "已完成逐项复查；关闭的应用保持关闭，不重新打开。")
                case .failure(let error):
                    self.outcome.stringValue = String(localized: "本次处理 0 项。") + ((error as? ResourceActionError)?.message ?? error.localizedDescription)
                    self.outcome.textColor = .systemOrange; self.status.stringValue = self.outcome.stringValue
                }
            }
        }
    }
}

final class DiagnosticWindowController: NSWindowController, NSWindowDelegate {
    let diagnosticView = DiagnosticViewController()
    var didClose: (() -> Void)?
    let find = PageFindModel()
    private var findAccessory: PageFindAccessory?
    private var findController: PageFindController?
    private var findItems: [NSMenuItem] = []
    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 900),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = String(localized: "LiteGauge · 资源建议与自动处理"); window.minSize = NSSize(width: 680, height: 780)
        window.contentViewController = diagnosticView; window.delegate = self; window.isReleasedWhenClosed = false
        window.center()
        // ⌘F finds on this page (PageFind): the decision list, then the process table. ⌘G / ⇧⌘G next / previous.
        let view = diagnosticView
        var current: [(decision: String?, row: Int?)] = []
        find.target = PageFindRows(matches: { query in current = view.findMatches(query); return current.count },
                                   show: { index in view.showMatch(current.indices.contains(index) ? current[index] : nil) })
        findAccessory = PageFindAccessory.install(in: window, model: find)
        let controller = PageFindController(model: find, window: window)
        findController = controller
        if let edit = NSApp.mainMenu?.items.first(where: { $0.submenu?.items.contains { $0.action == #selector(NSText.selectAll(_:)) } == true })?.submenu {
            findItems = [.separator()] + controller.menuItems()
            findItems.forEach(edit.addItem)
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func present() { showWindow(nil); window?.makeKeyAndOrderFront(nil); diagnosticView.refresh() }
    func windowWillClose(_ notification: Notification) {
        QuickPreview.shared.close()
        findItems.forEach { $0.menu?.removeItem($0) }
        didClose?()
    }
}
