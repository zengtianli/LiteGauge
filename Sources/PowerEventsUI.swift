import AppKit

/// 断电诊断 window: the whole PowerDiagnosis as text, the same lines `litegauge power status` prints.
final class PowerDiagnosisWindowController: NSWindowController, NSWindowDelegate {
    private let textView = NSTextView()
    private var diagnosis: PowerDiagnosis?
    var refreshRequested: (() -> Void)?
    var closed: (() -> Void)?

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 600), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = String(localized: "断电诊断")
        window.minSize = NSSize(width: 520, height: 360)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        let content = NSView(frame: window.contentRect(forFrameRect: window.frame))
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 48, width: content.bounds.width, height: content.bounds.height - 48))
        scroll.autoresizingMask = [.width, .height]; scroll.hasVerticalScroller = true; scroll.borderType = .noBorder
        textView.frame = scroll.bounds; textView.autoresizingMask = [.width]
        textView.isEditable = false; textView.isSelectable = true; textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 18, height: 16)
        textView.isVerticallyResizable = true; textView.textContainer?.widthTracksTextView = true
        textView.setAccessibilityLabel(String(localized: "断电诊断"))
        scroll.documentView = textView
        content.addSubview(scroll)
        let refresh = NSButton(title: String(localized: "刷新"), target: self, action: #selector(refresh))
        let copy = NSButton(title: String(localized: "复制全文"), target: self, action: #selector(copyAll))
        for (index, button) in [copy, refresh].enumerated() {
            button.bezelStyle = .rounded; button.sizeToFit()
            button.frame.origin = NSPoint(x: content.bounds.width - 16 - CGFloat(index + 1) * 112, y: 12)
            button.frame.size.width = 104
            button.autoresizingMask = [.minXMargin, .maxYMargin]
            content.addSubview(button)
        }
        refresh.keyEquivalent = "r"; refresh.keyEquivalentModifierMask = .command
        copy.keyEquivalent = "c"; copy.keyEquivalentModifierMask = [.command, .shift]
        window.contentView = content
        window.center()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil); window?.makeKeyAndOrderFront(nil)
        refresh()
    }

    func show(_ value: PowerDiagnosis) {
        diagnosis = value
        let lines = value.lines(limit: 60)
        let body = NSMutableAttributedString()
        let regular: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular), .foregroundColor: NSColor.labelColor]
        let secondary: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor]
        let headline: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .semibold),
                                                        .foregroundColor: StatusRenderer.color(value.level, dark: StatusRenderer.isDark(textView.effectiveAppearance))]
        for (index, line) in lines.enumerated() {
            let attributes = index == 0 ? [.font: NSFont.systemFont(ofSize: 18, weight: .bold), .foregroundColor: NSColor.labelColor]
                : index == 1 ? headline : line.hasPrefix("  ") || line.first?.isNumber == true ? secondary : regular
            body.append(NSAttributedString(string: line + "\n", attributes: attributes))
            if index == 0 { body.append(NSAttributedString(string: "\n", attributes: regular)) }
        }
        textView.textStorage?.setAttributedString(body)
    }

    @objc func refresh() { refreshRequested?() }
    @objc private func copyAll() {
        guard let diagnosis else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(diagnosis.lines(limit: 500).joined(separator: "\n"), forType: .string)
    }
    func windowWillClose(_ notification: Notification) { closed?() }
}
