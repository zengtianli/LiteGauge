import AppKit

/// What the guide says the first time LiteGauge is opened (shared AppGuide). Every card calls what the menu item or the
/// menu-bar click calls. LiteGauge needs no system permission.
enum FirstRun {
    private static var app: AppDelegate? { NSApp.delegate as? AppDelegate }

    /// The panel's key as it is set now (Settings › Menu Bar); nothing when it was cleared.
    private static var panelKey: String? {
        guard let hotKey = MenuBarHotKey.shared else { return ProductLifecycle.defaults().string(forKey: MenuBarHotKey.bindingKey).map { $0.isEmpty ? nil : $0 } ?? "⌃⌥L" }
        return hotKey.chord?.label
    }
    private static var refreshKey: String? { let key = RefreshShortcut.make(defaults: ProductLifecycle.defaults()); return key.enabled ? key.comboText : nil }

    static var guide: AppGuideContent {
        func t(_ english: String, _ chinese: String) -> String { LifecycleText.pick(english, chinese) }
        return AppGuideContent(
            title: t("LiteGauge in a minute", "一分钟会用 LiteGauge · 轻仪"),
            sentences: [
                t("The three bars in the menu bar are the processor, memory and the disk, left to right; the purple numbers are AI sessions, working over open.", "屏幕顶上的菜单栏里，三根竖条从左到右是处理器、内存、硬盘；紫色的是 AI 会话，上面在跑、下面一共。"),
                t("Green while all is well. Yellow means getting tight, red means too much.", "平时是绿的；变黄是有点紧，变红是太满了。"),
                t("It picks what can be given back. Nothing is cleared, quit or uninstalled before you press the button.", "能腾的它先替你挑好；你不点，什么都不清、不退、不卸。"),
            ],
            steps: [
                .init(symbol: "gauge.with.dots.needle.50percent", title: t("Click the menu bar", "点菜单栏"), detail: t("How this Mac is doing and what can be given back\(panelKey.map { ", or press \($0) anywhere" } ?? "")", "这台 Mac 怎么样、能腾出多少\(panelKey.map { "，在哪都能按 \($0)" } ?? "")")) { app?.openPanel() },
                .init(symbol: "macwindow", title: t("Open the main window", "打开主窗口"), detail: t("Disk, memory, processor and apps, one page each; most things can be undone", "硬盘、内存、处理器、应用各一页；大多数能撤")) { app?.openHome() },
                .init(symbol: "menubar.rectangle", title: t("What the menu bar shows", "菜单栏放什么"), detail: t("The clock, each Mac, the Dock icon: turn each on or off in Settings", "时钟、两台 Mac、程序坞图标，在设置里一项一项开关")) { app?.openSettings() },
            ],
            shortcuts: (refreshKey.map { t("\($0) refresh now · ", "\($0) 立即刷新 · ") } ?? "") + t("⌘1–⌘5 pages · ⌘, Settings · ⌘Q quit", "⌘1–⌘5 换页 · ⌘, 设置 · ⌘Q 退出"))
    }
}
