import AppKit

enum SessionNavigation {
    static let url = URL(string: "cadence://sessions")!
    static let applicationURL = URL(fileURLWithPath: "/Applications/Cadence.app")
    static func availability(at app: URL = applicationURL) -> String? {
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) else { return "cadenceMissing" }
        let types = info["CFBundleURLTypes"] as? [[String: Any]] ?? []
        let supports = types.contains {
            ($0["CFBundleURLSchemes"] as? [String] ?? []).contains("cadence")
                && $0["CFBundleURLName"] as? String == "Cadence AI Sessions"
        }
        return info["CFBundleIdentifier"] as? String == "cyou.tianli.automation-workbench" && supports ? nil : "routeMissing"
    }
    static func open(dryRun: Bool = false, completion: @escaping (Bool, String) -> Void) {
        if let issue = availability() { completion(false, issue); return }
        if dryRun { completion(true, "preview"); return }
        NSWorkspace.shared.open([url], withApplicationAt: applicationURL, configuration: NSWorkspace.OpenConfiguration()) { app, error in
            DispatchQueue.main.async { completion(app != nil && error == nil, app != nil && error == nil ? "requested" : "openFailed") }
        }
    }
}

final class SessionSummaryRow: NSView {
    let button = PanelActionButton(title: String(localized: "查看全部会话  →"), target: nil, action: nil)
    private let heading = NSTextField(labelWithString: String(localized: "AI 会话"))
    private let counters = NSStackView()
    private let note = NSTextField(labelWithString: String(localized: "工作主会话 / 该机主会话"))
    var opener: (@escaping (Bool, String) -> Void) -> Void = { SessionNavigation.open(completion: $0) }
    var didOpen: (() -> Void)?
    private(set) var value = SessionSummary()
    private(set) var outcome: String?
    private(set) var displayedText = ""
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        heading.frame = NSRect(x: 0, y: 0, width: frame.width, height: 20)
        heading.font = .systemFont(ofSize: 13, weight: .semibold); addSubview(heading)
        counters.frame = NSRect(x: 0, y: 28, width: frame.width, height: 87)
        counters.orientation = .horizontal; counters.distribution = .fillEqually; counters.alignment = .top
        counters.spacing = 24; addSubview(counters)
        note.frame = NSRect(x: 0, y: 118, width: frame.width, height: 16)
        note.font = .systemFont(ofSize: 10); note.textColor = .secondaryLabelColor
        note.lineBreakMode = .byTruncatingTail; addSubview(note)
        button.frame = NSRect(x: 0, y: 138, width: frame.width, height: 30)
        button.bezelStyle = .rounded; button.bezelColor = .controlAccentColor
        button.contentTintColor = .white; button.controlSize = .large
        button.font = .systemFont(ofSize: 12, weight: .semibold)
        button.prominent = true; button.isBordered = false
        button.target = self; button.action = #selector(openSessions); addSubview(button)
        update(SessionSummary(), force: true)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The 2-second tick mostly brings what is already shown: keep it, unless the button's outcome note is up and has to go.
    /// `force` (opening the panel) also looks again at whether Cadence can be opened.
    func update(_ value: SessionSummary, words: @autoclosure () -> SessionSummaryWords = .load(), force: Bool = false) {
        guard force || value != self.value || outcome != nil else { return }
        self.value = value; outcome = nil
        counters.arrangedSubviews.forEach { counters.removeArrangedSubview($0); $0.removeFromSuperview() }
        var descriptions: [String] = []
        for (role, name) in [("air", "Air"), ("mini", "Mini")] {
            let host = value.forHost(role)
            let column = NSStackView(); column.orientation = .vertical; column.alignment = .leading; column.spacing = 3
            let title = NSTextField(labelWithString: name)
            title.font = .systemFont(ofSize: 11, weight: .medium)
            let number = NSTextField(labelWithString: host.menuBarRatio)
            number.font = .monospacedDigitSystemFont(ofSize: 24, weight: .medium)
            number.textColor = host.working == nil ? .secondaryLabelColor : .labelColor
            let status = host.working == nil ? String(localized: "采样不可用 · 未知")
                : host.state == "partial" ? String(localized: "总数未知 · 已核 \(host.knownMainSessions ?? 0)")
                : String(localized: "等待 \(host.waiting ?? 0) · 空闲 \(host.idle ?? 0)")
            let detail = NSTextField(labelWithString: status)
            detail.font = .systemFont(ofSize: 10); detail.textColor = .secondaryLabelColor
            detail.lineBreakMode = .byTruncatingTail
            let childText = String(localized: "子 agent \(host.subagents.map(String.init) ?? String(localized: "未知"))")
            let children = NSTextField(labelWithString: childText)
            children.font = .systemFont(ofSize: 10); children.textColor = .secondaryLabelColor
            [title, number, detail, children].forEach { column.addArrangedSubview($0) }
            counters.addArrangedSubview(column)
            descriptions.append(name + "：AI " + host.menuBarRatio + "，" + status + "，" + childText)
        }
        note.stringValue = String(localized: "工作主会话 / 该机主会话"); note.textColor = .secondaryLabelColor
        let routeIssue = SessionNavigation.availability()
        button.isEnabled = routeIssue == nil
        if let routeIssue { note.stringValue = words()[routeIssue]; note.textColor = .systemOrange }
        displayedText = descriptions.joined(separator: "；")
        button.toolTip = displayedText
        button.setAccessibilityLabel(String(localized: "查看全部会话，") + displayedText)
        setAccessibilityLabel(displayedText)
    }
    @objc private func openSessions() {
        opener { [weak self] ok, key in
            guard let self else { return }
            self.outcome = SessionSummaryWords.load()[key]
            self.note.stringValue = self.outcome ?? ""
            self.note.textColor = ok ? .secondaryLabelColor : .systemOrange
            if ok { self.didOpen?() }
        }
    }
    func activateForTest() { button.performClick(nil) }
}
