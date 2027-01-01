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
                t("It lives in the menu bar: how busy the processor is, and how full memory and the disk are.", "它待在屏幕顶上的菜单栏里：处理器忙不忙、内存和硬盘满没满，一眼看到。"),
                t("Yellow means getting tight, red means too much.", "变黄是有点紧，变红是太满了。"),
                t("It only looks. It closes other apps only when you press the button or turn that on yourself.", "平时只看不动；你点了，或自己打开了自动处理，它才会去退出别的 App。"),
            ],
            steps: [
                .init(symbol: "gauge.with.dots.needle.50percent", title: t("See the numbers", "看占用"), detail: t("Click the small block in the menu bar\(panelKey.map { ", or press \($0) anywhere" } ?? "")", "点菜单栏那一小块\(panelKey.map { "，在哪都能按 \($0)" } ?? "")")) { app?.openPanel() },
                .init(symbol: "list.bullet.rectangle", title: t("Who uses the memory", "谁在占内存"), detail: t("Lists what can be closed. Tick what you choose; nothing closes before you confirm", "列出能关的程序，勾上再一起退出；不点头不会关")) { app?.openDiagnosis() },
                .init(symbol: "menubar.rectangle", title: t("What the menu bar shows", "菜单栏放什么"), detail: t("Clock, supply voltage, the Dock icon: turn each on or off in Settings", "时钟、供电电压、程序坞图标，在设置里一项一项开关")) { app?.openSettings() },
            ],
            shortcuts: (refreshKey.map { t("\($0) refresh now · ", "\($0) 立即刷新 · ") } ?? "") + t("⌘, Settings · ⌘Q quit", "⌘, 设置 · ⌘Q 退出"))
    }
}
