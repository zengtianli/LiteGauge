import AppKit

/// The standard main menu of a resident app (本人 2026-10-06 / 11-08: a resident Mac app is in the Dock and ⌘Tab, has a
/// real main menu with 设置… and 退出, and ⌘Q quits). The shared lifecycle layer inserts 设置… (⌘,) and 检查更新… into
/// the app menu after 关于; this builds everything around them. Actions with a nil target go down the responder chain,
/// so 拷贝 / 全选 / 关闭 act on whatever window is in front.
enum MainMenu {
    static func install(quit: Selector, diagnose: Selector, page: Selector, target: AnyObject) {
        let root = NSMenu()
        let appMenu = NSMenu(title: String(localized: "轻仪"))
        appMenu.addItem(withTitle: String(localized: "关于轻仪"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let diagnoseItem = NSMenuItem(title: String(localized: "资源建议与自动处理…"), action: diagnose, keyEquivalent: "")
        diagnoseItem.target = target; appMenu.addItem(diagnoseItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: String(localized: "隐藏轻仪"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = appMenu.addItem(withTitle: String(localized: "隐藏其他"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: String(localized: "全部显示"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: String(localized: "退出轻仪"), action: quit, keyEquivalent: "q")
        quitItem.target = target; appMenu.addItem(quitItem)
        root.addItem(submenu: appMenu)

        let edit = NSMenu(title: String(localized: "编辑"))
        edit.addItem(withTitle: String(localized: "撤销"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: String(localized: "重做"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: String(localized: "剪切"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: String(localized: "拷贝"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: String(localized: "粘贴"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: String(localized: "全选"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        root.addItem(submenu: edit)

        let view = NSMenu(title: SlimText.pick("View", "显示"))
        for (index, one) in HomePage.allCases.enumerated() {
            let item = NSMenuItem(title: one.title, action: page, keyEquivalent: "\(index + 1)")
            item.target = target; item.tag = index; view.addItem(item)
        }
        root.addItem(submenu: view)

        // 立即刷新 (⌘R) is added by the shared AppShortcuts as its own 操作 menu, with a switchable shortcut.
        let window = NSMenu(title: String(localized: "窗口"))
        window.addItem(withTitle: String(localized: "最小化"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: String(localized: "关闭"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(.separator())
        window.addItem(withTitle: String(localized: "前置全部窗口"), action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        root.addItem(submenu: window)
        let help = NSMenu(title: LifecycleText.pick("Help", "帮助"))
        for item in AppGuide.helpMenuItems() { help.addItem(item) }
        root.addItem(submenu: help)
        NSApp.helpMenu = help
        NSApp.mainMenu = root
        NSApp.windowsMenu = window
    }
}

private extension NSMenu {
    func addItem(submenu: NSMenu) {
        let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        addItem(item)
    }
}

/// Dock and ⌘Tab presence. On by default (本人 2026-12-07): the app is a regular one, quits with ⌘Q. With「在程序坞显示」
/// off it is a menu-bar-only app again, regular only while one of its titled windows is open, so the window still comes
/// to the front and shows up in ⌘Tab. Instances run with .prohibited (self-tests) and benchmark instances are left alone.
final class DockPresence {
    static let shared = DockPresence()
    private var observers: [NSObjectProtocol] = []
    private(set) var wanted = true

    func start() {
        guard observers.isEmpty else { return }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async { self?.update() }
            })
        }
        observers.append(DistributedNotificationCenter.default().addObserver(forName: CareStore.policyChanged, object: nil, queue: .main) { [weak self] _ in
            self?.update()
        })
        update()
    }

    static func policy(dockOn: Bool, windowOpen: Bool) -> NSApplication.ActivationPolicy {
        dockOn || windowOpen ? .regular : .accessory
    }

    static var hasWindow: Bool {
        NSApp.windows.contains { ($0.isVisible || $0.isMiniaturized) && $0.styleMask.contains(.titled) && !($0 is NSPanel) }
    }

    func update() {
        guard NSApp.activationPolicy() != .prohibited else { return }
        wanted = (try? CareStore().policy().showsDockIcon) ?? true
        let target = Self.policy(dockOn: wanted, windowOpen: Self.hasWindow)
        guard NSApp.activationPolicy() != target else { return }
        NSApp.setActivationPolicy(target)
        // Leaving .accessory drops the app behind the others; a window that just opened should be in front.
        if target == .regular, Self.hasWindow { NSApp.activate(ignoringOtherApps: true) }
    }
}
