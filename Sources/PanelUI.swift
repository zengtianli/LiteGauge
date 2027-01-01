import AppKit

private enum PanelKeyboard {
    static func handle(_ event: NSEvent, view: NSView) -> Bool {
        if event.keyCode == 53 {
            var ancestor: NSView? = view
            while let current = ancestor {
                if let panel = current as? GaugePanelView { panel.dismiss?(); return true }
                ancestor = current.superview
            }
        }
        if event.keyCode == 125 || event.keyCode == 126 {
            view.window?.makeFirstResponder(event.keyCode == 125 ? view.nextKeyView : view.previousKeyView)
            return true
        }
        return false
    }
}

final class PanelActionButton: NSButton {
    var prominent = false { didSet { needsDisplay = true } }
    override var acceptsFirstResponder: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard prominent else { super.draw(dirtyRect); return }
        let fill: NSColor = isEnabled ? (isHighlighted ? NSColor.controlAccentColor.blended(withFraction: 0.15, of: .black)! : .controlAccentColor) : .quaternaryLabelColor
        fill.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8).fill()
        let attributes: [NSAttributedString.Key: Any] = [.font: font ?? NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: isEnabled ? NSColor.white : NSColor.secondaryLabelColor]
        let size = (title as NSString).size(withAttributes: attributes)
        (title as NSString).draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2), withAttributes: attributes)
        if window?.firstResponder === self {
            NSColor.keyboardFocusIndicatorColor.setStroke()
            let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
            ring.lineWidth = 1; ring.stroke()
        }
    }
    override func keyDown(with event: NSEvent) {
        if !PanelKeyboard.handle(event, view: self) { super.keyDown(with: event) }
    }
}

final class PanelBudgetSwitch: NSSwitch {
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        if !PanelKeyboard.handle(event, view: self) { super.keyDown(with: event) }
    }
}

/// The whole production popover content: one material, one view tree, all original operations.
final class GaugePanelView: NSVisualEffectView {
    /// 供电与断电 block (2026-12-13): only on a Mac without a battery, which goes off the moment its input does.
    static let showsPower = !PowerSources.hasInternalBattery
    static let powerHeight: CGFloat = 150
    static let size = NSSize(width: 360, height: 904 + (showsPower ? powerHeight : 0))
    let resources = SummaryView(frame: NSRect(x: 20, y: 250, width: 320, height: 145))
    let sessions = SessionSummaryRow(frame: NSRect(x: 20, y: 60, width: 320, height: 166))
    let budgetSwitch = PanelBudgetSwitch(frame: NSRect(x: 304, y: 620, width: 36, height: 22))
    let links = PairLinkView(frame: NSRect(x: 20, y: 438, width: 320, height: 134))
    let linkSwitch = PanelBudgetSwitch(frame: NSRect(x: 304, y: 412, width: 36, height: 22))
    /// Menu-bar display switches (2026-10-26), the same policy as the menu items, settings window and `menubar`.
    let clockSwitch = PanelBudgetSwitch(frame: NSRect(x: 304, y: 415, width: 36, height: 22))
    let airSwitch = PanelBudgetSwitch(frame: NSRect(x: 304, y: 443, width: 36, height: 22))
    let miniSwitch = PanelBudgetSwitch(frame: NSRect(x: 304, y: 471, width: 36, height: 22))
    private let careStatus = NSTextField(wrappingLabelWithString: String(localized: "超预算自动处理已关闭"))
    let powerReading = NSTextField(labelWithString: "—")
    let powerCounts = NSTextField(labelWithString: String(localized: "正在读取断电记录…"))
    let powerVerdict = NSTextField(wrappingLabelWithString: "")
    private(set) var buttons: [String: PanelActionButton] = [:]
    var dismiss: (() -> Void)?
    var snapshot: MetricsSnapshot? { resources.snapshot }
    var careText: String { careStatus.stringValue }
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: NSRect(origin: frame.origin, size: Self.size))
        material = .popover; blendingMode = .withinWindow; state = .active
        wantsLayer = true; layer?.cornerRadius = 12; layer?.masksToBounds = true
        setAccessibilityElement(false)
        let icon = NSImageView(frame: NSRect(x: 20, y: 16, width: 30, height: 30))
        icon.image = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap(NSImage.init(contentsOf:))
            ?? NSImage(systemSymbolName: "chart.bar.fill", accessibilityDescription: nil)
        icon.imageScaling = .scaleProportionallyDown; icon.contentTintColor = .controlAccentColor
        addSubview(icon)
        label(String(localized: "LiteGauge · 轻仪"), frame: NSRect(x: 60, y: 14, width: 200, height: 20), size: 15, weight: .semibold)
        label("Air ↔ Mini", frame: NSRect(x: 60, y: 34, width: 200, height: 15), size: 10, color: .secondaryLabelColor)
        let refresh = action(String(localized: "立即刷新"), y: 15, frame: NSRect(x: 308, y: 15, width: 32, height: 30))
        refresh.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: String(localized: "立即刷新"))
        refresh.imagePosition = .imageOnly
        addSubview(sessions)
        separator(238); addSubview(resources); separator(407)
        label(ConnectionWords.load()["header"] ?? String(localized: "两机连接"), frame: NSRect(x: 20, y: 413, width: 270, height: 20), size: 12, weight: .semibold)
        linkSwitch.setAccessibilityLabel(String(localized: "两机速度监测")); addSubview(linkSwitch); addSubview(links)
        separator(573)
        action(String(localized: "资源建议与自动处理…"), y: 586, frame: NSRect(x: 16, y: 586, width: 210, height: 24))
        action(SlimText.pick("Slim Down…", "精简…"), y: 586, frame: NSRect(x: 244, y: 586, width: 100, height: 24))
        label(String(localized: "内存超预算时自动处理"), frame: NSRect(x: 20, y: 621, width: 270, height: 20), size: 12)
        budgetSwitch.setAccessibilityLabel(String(localized: "内存超预算时自动处理"))
        addSubview(budgetSwitch)
        careStatus.frame = NSRect(x: 20, y: 644, width: 320, height: 26)
        careStatus.font = .systemFont(ofSize: 10); careStatus.textColor = .secondaryLabelColor
        careStatus.maximumNumberOfLines = 2; addSubview(careStatus)
        action(String(localized: "打开活动监视器…"), y: 674)
        action(String(localized: "设置…"), y: 702)
        action(String(localized: "检查更新…"), y: 730)
        separator(764)
        let footer = action(String(localized: "刷新"), y: 778, frame: NSRect(x: 20, y: 778, width: 160, height: 24))
        setRefreshShortcut(key: "r", modifiers: .command, combo: "⌘R"); footer.font = .systemFont(ofSize: 11); footer.contentTintColor = .secondaryLabelColor
        let quit = action(String(localized: "退出轻仪"), y: 778, frame: NSRect(x: 226, y: 778, width: 114, height: 24))
        quit.title = String(localized: "退出轻仪  ⌘Q"); quit.alignment = .right; quit.font = .systemFont(ofSize: 11)
        quit.contentTintColor = .secondaryLabelColor
        // Make room under the resources for the three menu-bar switches; everything from 两机连接 down moves 88 pt.
        for view in subviews where view.frame.minY >= 405 { view.frame.origin.y += 88 }
        separator(407)
        label(String(localized: "菜单栏显示东八区时间"), frame: NSRect(x: 20, y: 416, width: 270, height: 20), size: 12)
        clockSwitch.setAccessibilityLabel(String(localized: "菜单栏显示东八区时间")); addSubview(clockSwitch)
        label(String(localized: "菜单栏显示 Air"), frame: NSRect(x: 20, y: 444, width: 270, height: 20), size: 12)
        airSwitch.setAccessibilityLabel(String(localized: "菜单栏显示 Air")); addSubview(airSwitch)
        label(String(localized: "菜单栏显示 Mini"), frame: NSRect(x: 20, y: 472, width: 270, height: 20), size: 12)
        miniSwitch.setAccessibilityLabel(String(localized: "菜单栏显示 Mini")); addSubview(miniSwitch)
        if Self.showsPower { addPowerBlock(at: 495) }
        rebuildKeyLoop()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Live DC input, power-cut counts, the diagnosis in two or three lines, and the button to the full report.
    private func addPowerBlock(at top: CGFloat) {
        for view in subviews where view.frame.minY >= top { view.frame.origin.y += Self.powerHeight }
        separator(top)
        label(String(localized: "供电与断电"), frame: NSRect(x: 20, y: top + 8, width: 140, height: 20), size: 12, weight: .semibold)
        powerReading.frame = NSRect(x: 150, y: top + 7, width: 190, height: 20); powerReading.alignment = .right
        powerReading.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        powerCounts.frame = NSRect(x: 20, y: top + 31, width: 320, height: 17)
        powerCounts.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        powerVerdict.frame = NSRect(x: 20, y: top + 51, width: 320, height: 64)
        powerVerdict.font = .systemFont(ofSize: 11); powerVerdict.maximumNumberOfLines = 4
        powerVerdict.lineBreakMode = .byWordWrapping
        for field in [powerReading, powerCounts, powerVerdict] { addSubview(field) }
        action(String(localized: "断电诊断…"), y: top + 118)
    }
    /// Main-board DC input, the same reading as the menu-bar block.
    func setPower(reading: PowerInputReading?) {
        guard Self.showsPower else { return }
        let dark = StatusRenderer.isDark(effectiveAppearance)
        if let reading {
            powerReading.stringValue = String(format: "%.2f V · ", reading.volts) + (reading.watts.map { String(format: "%.0f W", $0) } ?? "— W")
            powerReading.textColor = reading.level.map { StatusRenderer.color($0, dark: dark) } ?? .labelColor
        } else {
            powerReading.stringValue = String(localized: "读不到输入电压"); powerReading.textColor = .secondaryLabelColor
        }
        powerReading.setAccessibilityLabel(String(localized: "供电输入 ") + powerReading.stringValue)
    }
    func setPower(diagnosis: PowerDiagnosis) {
        guard Self.showsPower else { return }
        powerCounts.stringValue = String(localized: "断电 ") + diagnosis.countsLine
        powerCounts.textColor = StatusRenderer.color(diagnosis.level, dark: StatusRenderer.isDark(effectiveAppearance))
        powerVerdict.stringValue = diagnosis.panelText; powerVerdict.toolTip = diagnosis.panelText
    }

    private func label(_ text: String, frame: NSRect, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) {
        let label = NSTextField(labelWithString: text); label.frame = frame
        label.font = .systemFont(ofSize: size, weight: weight); label.textColor = color
        addSubview(label)
    }
    private func separator(_ y: CGFloat) {
        let line = NSBox(frame: NSRect(x: 20, y: y, width: 320, height: 1)); line.boxType = .separator
        addSubview(line)
    }
    @discardableResult private func action(_ title: String, y: CGFloat, frame: NSRect? = nil) -> PanelActionButton {
        let button = PanelActionButton(title: title, target: nil, action: nil)
        button.frame = frame ?? NSRect(x: 16, y: y, width: 328, height: 24)
        button.font = .systemFont(ofSize: 12); button.isBordered = false; button.alignment = .left
        // Borderless AppKit controls otherwise use inactive-window text in never-key snapshot windows.
        button.contentTintColor = .labelColor
        button.setAccessibilityLabel(title); buttons[title] = button; addSubview(button)
        return button
    }
    func wire(_ items: [NSMenuItem]) {
        for item in items {
            guard let action = item.action, let button = buttons[item.title] else { continue }
            button.target = item.target; button.action = action
            button.keyEquivalent = item.keyEquivalent; button.keyEquivalentModifierMask = item.keyEquivalentModifierMask
        }
        if let refresh = buttons[String(localized: "立即刷新")], let footer = buttons[String(localized: "刷新")] { footer.target = refresh.target; footer.action = refresh.action }
        if let automatic = items.first(where: { $0.title == String(localized: "内存超预算时自动处理") }) {
            budgetSwitch.target = automatic.target; budgetSwitch.action = automatic.action
            setCare(text: careText, enabled: automatic.state == .on)
        }
        if let item = items.first(where: { $0.title == String(localized: "菜单栏显示东八区时间") }) {
            clockSwitch.target = item.target; clockSwitch.action = item.action
        }
        if let item = items.first(where: { $0.title == String(localized: "菜单栏显示 Air") }) {
            airSwitch.target = item.target; airSwitch.action = item.action
        }
        if let item = items.first(where: { $0.title == String(localized: "菜单栏显示 Mini") }) {
            miniSwitch.target = item.target; miniSwitch.action = item.action
        }
        if let item = items.first(where: { $0.title == String(localized: "两机速度监测") }) {
            linkSwitch.target = item.target; linkSwitch.action = item.action
            setLinkEnabled(item.state == .on)
        }
        rebuildKeyLoop()
    }
    var keyControls: [NSView] {
        let controls: [NSView?] = [buttons[String(localized: "立即刷新")], sessions.button, clockSwitch, airSwitch, miniSwitch, buttons[String(localized: "断电诊断…")], linkSwitch, buttons[String(localized: "资源建议与自动处理…")], buttons[SlimText.pick("Slim Down…", "精简…")], budgetSwitch,
         buttons[String(localized: "打开活动监视器…")], buttons[String(localized: "设置…")], buttons[String(localized: "检查更新…")], buttons[String(localized: "刷新")], buttons[String(localized: "退出轻仪")]]
        return controls.compactMap { $0 }
    }
    private func rebuildKeyLoop() {
        let controls = keyControls
        for (index, control) in controls.enumerated() { control.nextKeyView = controls[(index + 1) % controls.count] }
    }
    /// `peer`: the other Mac's readings when the caller already has them; otherwise its published summary is read.
    func update(_ snapshot: MetricsSnapshot, peer: MiniResources? = nil) {
        resources.update(snapshot, mini: peer ?? MiniResources.read(host: resources.localRole == "air" ? "mini" : "air"))
        setPower(reading: snapshot.power)
        links.update(snapshot.link ?? PairLinkReading())
        setAccessibilityLabel(String(localized: "轻仪资源与会话摘要"))
    }
    /// 立即刷新 carries the shortcut set in Settings; `combo` is nil while it is switched off.
    func setRefreshShortcut(key: String, modifiers: NSEvent.ModifierFlags, combo: String?) {
        guard let refresh = buttons[String(localized: "立即刷新")], let footer = buttons[String(localized: "刷新")] else { return }
        refresh.keyEquivalent = key; refresh.keyEquivalentModifierMask = modifiers
        refresh.toolTip = combo.map { String(localized: "立即刷新（\($0)）") } ?? String(localized: "立即刷新")
        footer.title = combo.map { String(localized: "\($0) 刷新") } ?? String(localized: "刷新")
    }
    func updateSessions() { sessions.update(SessionSummary.read(), force: true) }
    func setLinkEnabled(_ enabled: Bool) { linkSwitch.state = enabled ? .on : .off }
    func setMenuBar(clock: Bool, air: Bool, mini: Bool = true) {
        clockSwitch.state = clock ? .on : .off; airSwitch.state = air ? .on : .off; miniSwitch.state = mini ? .on : .off
    }
    func setCare(text: String, enabled: Bool) {
        careStatus.stringValue = text; careStatus.toolTip = text
        budgetSwitch.state = enabled ? .on : .off
    }
    override func cancelOperation(_ sender: Any?) { dismiss?() }
}

final class PairLinkView: NSView {
    private(set) var value = PairLinkReading()
    override var isFlipped: Bool { true }
    func update(_ value: PairLinkReading) {
        self.value = value; needsDisplay = true
        setAccessibilityElement(true); setAccessibilityRole(.staticText)
        setAccessibilityLabel(value.lines.joined(separator: "，"))
    }
    override func draw(_ dirtyRect: NSRect) {
        let words = ConnectionWords.load()
        let dark = StatusRenderer.isDark(effectiveAppearance)
        func text(_ string: String, x: CGFloat, y: CGFloat, width: CGFloat = 74, size: CGFloat = 10, color: NSColor = .labelColor) {
            (string as NSString).draw(in: NSRect(x: x, y: y, width: width, height: 18), withAttributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium), .foregroundColor: color])
        }
        for (title, x) in [(String(localized: "线路"), CGFloat(8)), (words["latency"] ?? String(localized: "响应延迟"), CGFloat(92)), (String(localized: "↓ 接收"), CGFloat(166)), (String(localized: "↑ 发送"), CGFloat(246))] {
            text(title, x: x, y: 0, size: 9, color: .secondaryLabelColor)
        }
        for (index, row) in value.routes.enumerated() {
            let y = CGFloat(19 + index * 27)
            let selected = value.selectedRoute == row.id
            (selected ? NSColor.controlAccentColor.withAlphaComponent(0.10) : NSColor.labelColor.withAlphaComponent(0.035)).setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: y, width: 320, height: 25), xRadius: 6, yRadius: 6).fill()
            text(words[row.id] ?? row.id, x: 8, y: y + 5, width: 82, size: 11, color: selected ? .controlAccentColor : .labelColor)
            text(row.latencyText(words: words), x: 92, y: y + 5, size: 10,
                 color: StatusRenderer.color(row.latencyLevel, dark: dark))
            text(PairLinkReading.format(row.lane.incomingBytesPerSecond), x: 166, y: y + 5, width: 79,
                 color: StatusRenderer.color(row.lane.incomingSpeedLevel, dark: dark))
            text(PairLinkReading.format(row.lane.outgoingBytesPerSecond), x: 246, y: y + 5,
                 color: StatusRenderer.color(row.lane.outgoingSpeedLevel, dark: dark))
        }
        text(value.routeSummary(words: words), x: 0, y: 103, width: 320, size: 10)
        text(value.routeState == "fresh" ? words["note"] ?? "" : String(localized: "路线状态：\(words[value.routeState] ?? String(localized: "暂不可用"))"),
             x: 0, y: 119, width: 320, size: 9, color: .secondaryLabelColor)
    }
}

enum PanelSnapshotRenderer {
    /// Attach the *entire production content* to a never-ordered AppKit window so material and controls resolve together.
    static func bitmap(_ panel: GaugePanelView, appearance: NSAppearance.Name) -> NSBitmapImageRep {
        let window = NSWindow(contentRect: panel.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.appearance = NSAppearance(named: appearance)
        window.backgroundColor = .windowBackgroundColor
        panel.appearance = window.appearance; window.contentView = panel
        panel.layoutSubtreeIfNeeded(); window.displayIfNeeded()
        let bitmap = panel.bitmapImageRepForCachingDisplay(in: panel.bounds)!
        panel.appearance?.performAsCurrentDrawingAppearance { panel.cacheDisplay(in: panel.bounds, to: bitmap) }
        window.contentView = nil
        return bitmap
    }
    static func save(_ panel: GaugePanelView, to url: URL, appearance: NSAppearance.Name = .aqua) throws {
        let bitmap = self.bitmap(panel, appearance: appearance)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw NSError(domain: "LiteGauge.Panel", code: 1) }
        try png.write(to: url)
    }
}
