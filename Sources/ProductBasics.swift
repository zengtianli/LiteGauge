import AppKit

// Product wiring for the four basics (Chapter sop.product_basics): settings, shortcuts, iCloud, updates.
// Settings, iCloud and updates come from the shared lifecycle layer (ProductLifecycle.swift); the one app shortcut is
// 立即刷新 through the shared AppShortcuts (application scope only: LiteGauge adds no global hotkey).

enum RefreshShortcut {
    static let identifier = "refresh"
    static var keys: [String] { AppShortcuts.portableKeys(for: identifier) }
    /// The combinations the settings row and `litegauge shortcuts bind` offer. ⌘G stays for Find Next.
    static let choices: [(title: String, binding: AppShortcuts.Binding)] = [
        ("⌘R", .init(key: "r", modifiers: .command)), ("⇧⌘R", .init(key: "r", modifiers: [.command, .shift]))]
    /// Posted by the command line after it changed the shortcut; the running app re-reads it.
    static let changed = Notification.Name("cyou.tianli.litegauge.shortcuts-changed")
    /// What the shortcut runs in the app (set by the app delegate).
    static var perform: () -> Void = {}

    static func make(defaults: UserDefaults) -> AppShortcuts {
        AppShortcuts(defaults: defaults, identifier: identifier, title: String(localized: "立即刷新")) { perform() }
    }

    /// Values a configuration import or the iCloud copy may carry for these keys.
    static func validate(_ key: String, _ value: Any) throws {
        guard keys.contains(key) else { return }
        if key.hasSuffix(".enabled") || key.hasSuffix(".cleared") {
            guard value is Bool else { throw AppUpdateError(String(localized: "快捷键开关须为布尔值。")) }
        } else if key.hasSuffix(".binding") {
            guard let object = value as? [String: Any], let text = object["key"] as? String, let flags = object["modifiers"] as? NSNumber
            else { throw AppUpdateError(String(localized: "快捷键配置格式错误。")) }
            try AppShortcuts.validate(.init(key: text, modifiers: .init(rawValue: flags.uintValue)))
        } else if key.hasSuffix(".scope") {
            guard let text = value as? String, text == AppShortcuts.Scope.application.rawValue
            else { throw AppUpdateError(String(localized: "轻仪的快捷键只在本应用内生效。")) }
        }
    }

    static func choice(named text: String) -> AppShortcuts.Binding? { choices.first { $0.title == text }?.binding }

    static func status(_ shortcut: AppShortcuts) -> [String: Any] {
        ["ok": true, "action": identifier, "title": String(localized: "立即刷新"), "enabled": shortcut.enabled,
         "binding": shortcut.binding.dictionary, "combo": shortcut.comboText, "scope": AppShortcuts.Scope.application.rawValue,
         "choices": choices.map(\.title), "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""]
    }
}

/// The settings row: on/off and which combination. Writes the same preferences `litegauge shortcuts` does.
final class ShortcutSettings: NSObject {
    let shortcut: AppShortcuts
    let toggle = NSSwitch()
    let choice = NSPopUpButton()
    let detail = AppLifecycleUI.detailLabel()
    private var observer: NSObjectProtocol?

    init(shortcut: AppShortcuts) {
        self.shortcut = shortcut
        super.init()
        toggle.target = self; toggle.action = #selector(changed(_:))
        choice.target = self; choice.action = #selector(changed(_:))
        choice.addItems(withTitles: RefreshShortcut.choices.map(\.title))
        choice.widthAnchor.constraint(equalToConstant: 90).isActive = true
        observer = DistributedNotificationCenter.default().addObserver(forName: RefreshShortcut.changed, object: nil, queue: .main) { [weak self] _ in
            self?.shortcut.defaults.synchronize(); self?.shortcut.refresh(); self?.refresh()
        }
        refresh()
    }
    deinit { if let observer { DistributedNotificationCenter.default().removeObserver(observer) } }

    func group() -> NSView {
        refresh()
        let controls = NSStackView(views: [choice, toggle]); controls.spacing = 8
        return AppLifecycleUI.group(String(localized: "快捷键"), rows: [AppLifecycleUI.row(String(localized: "立即刷新"), detail: detail, accessory: controls)])
    }

    func refresh() {
        toggle.state = shortcut.enabled ? .on : .off
        let current = shortcut.binding
        if let index = RefreshShortcut.choices.firstIndex(where: { $0.binding.key == current.key && $0.binding.modifiers == current.modifiers }) {
            choice.selectItem(at: index)
        }
        choice.isEnabled = shortcut.enabled
        detail.textColor = .secondaryLabelColor
        detail.stringValue = shortcut.enabled ? String(localized: "在「操作」菜单里，只在轻仪的窗口在前时生效。") : String(localized: "已关闭：菜单项照常可点，只是没有快捷键。")
    }

    @objc func changed(_ sender: NSControl) {
        do {
            if sender === toggle { shortcut.setEnabled(toggle.state == .on) }
            else if let binding = RefreshShortcut.choices[safe: choice.indexOfSelectedItem]?.binding { try shortcut.setBinding(binding) }
            refresh()
        } catch {
            refresh()
            detail.textColor = .systemOrange
            detail.stringValue = String(localized: "没改成：") + error.localizedDescription
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// `litegauge shortcuts status | on | off | bind <⌘R|⇧⌘R> [--json]`: the same preferences as the settings row.
enum ShortcutCommand {
    static func run(action: String, value: String?, json: Bool) -> Int32 {
        _ = NSApplication.shared   // AppShortcuts checks the (absent) main menu for conflicts
        let shortcut = RefreshShortcut.make(defaults: ProductLifecycle.defaults())
        do {
            switch action {
            case "on": shortcut.setEnabled(true)
            case "off": shortcut.setEnabled(false)
            case "bind":
                guard let value, let binding = RefreshShortcut.choice(named: value) else {
                    throw AppUpdateError(String(localized: "可选的组合：") + RefreshShortcut.choices.map(\.title).joined(separator: "、"))
                }
                try shortcut.setBinding(binding, enable: true)
            default: break
            }
            if action != "status" { DistributedNotificationCenter.default().postNotificationName(RefreshShortcut.changed, object: nil, userInfo: nil, deliverImmediately: true) }
            let status = RefreshShortcut.status(shortcut)
            if json { writeJSONObject(status) }
            else { CLIOutput.write(String(localized: "立即刷新：") + (shortcut.enabled ? shortcut.comboText : String(localized: "已关闭")) + "\n") }
            return 0
        } catch {
            let message = error.localizedDescription
            if json { writeJSONObject(["ok": false, "error": ["code": "refused", "message": message]]) } else { CLIOutput.write(message + "\n", to: .standardError) }
            return 1
        }
    }
}

// Shared CLI output helpers; kept outside main.swift so the offscreen media tool (no main.swift) links too.
func fail(_ message: String, code: Int32) -> Never {
    CLIOutput.write(message + "\n", to: .standardError)
    exit(code)
}

func writeJSONObject(_ object: [String: Any]) {
    let options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    guard let data = try? JSONSerialization.data(withJSONObject: object, options: options) else {
        fail(String(localized: "无法生成 JSON"), code: 1)
    }
    CLIOutput.write(String(decoding: data, as: UTF8.self) + "\n")
}
