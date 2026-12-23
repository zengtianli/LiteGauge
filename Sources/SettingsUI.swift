import AppKit

/// The automatic-handling controls in the settings window. Every control writes through CareStore, the same policy
/// the command line edits, and a change made anywhere (CareStore.policyChanged) shows up here.
final class CareSettings: NSObject {
    static let idleChoices: [Double] = [0, 5, 10, 30, 60, 120]
    private let store: CareStore
    private let totalBytes: UInt64
    private let usedBytes: () -> UInt64?
    private let autoSwitch = NSSwitch(), closeSwitch = NSSwitch(), recoverySwitch = NSSwitch(), linkSwitch = NSSwitch()
    private let clockSwitch = NSSwitch(), airSwitch = NSSwitch(), miniSwitch = NSSwitch(), powerSwitch = NSSwitch(), dockSwitch = NSSwitch()
    private let budgetPopup = NSPopUpButton(), idlePopup = NSPopUpButton()
    private let autoDetail = AppLifecycleUI.detailLabel(), budgetDetail = AppLifecycleUI.detailLabel()
    private let protectedDetail = AppLifecycleUI.detailLabel()
    private var observer: NSObjectProtocol?

    // Read by the offscreen self-test.
    var automaticOn: Bool { autoSwitch.state == .on }
    var closesApps: Bool { closeSwitch.state == .on }
    var linkOn: Bool { linkSwitch.state == .on }
    func setLinkForTest(_ on: Bool) { linkSwitch.state = on ? .on : .off; changed(linkSwitch) }
    var clockOn: Bool { clockSwitch.state == .on }
    var airOn: Bool { airSwitch.state == .on }
    func setClockForTest(_ on: Bool) { clockSwitch.state = on ? .on : .off; changed(clockSwitch) }
    func setAirForTest(_ on: Bool) { airSwitch.state = on ? .on : .off; changed(airSwitch) }
    var miniOn: Bool { miniSwitch.state == .on }
    func setMiniForTest(_ on: Bool) { miniSwitch.state = on ? .on : .off; changed(miniSwitch) }
    var powerOn: Bool { powerSwitch.state == .on }
    func setPowerForTest(_ on: Bool) { powerSwitch.state = on ? .on : .off; changed(powerSwitch) }
    var dockOn: Bool { dockSwitch.state == .on }
    func setDockForTest(_ on: Bool) { dockSwitch.state = on ? .on : .off; changed(dockSwitch) }
    var dependentsEnabled: [Bool] { [budgetPopup.isEnabled, closeSwitch.isEnabled, idlePopup.isEnabled] }
    var budgetTitle: String { budgetPopup.titleOfSelectedItem ?? "" }
    var idleTitle: String { idlePopup.titleOfSelectedItem ?? "" }
    var protectedText: String { protectedDetail.stringValue }
    func setAutomaticForTest(_ on: Bool) { autoSwitch.state = on ? .on : .off; changed(autoSwitch) }
    func setClosesAppsForTest(_ on: Bool) { closeSwitch.state = on ? .on : .off; changed(closeSwitch) }

    init(store: CareStore = CareStore(), totalBytes: UInt64 = ProcessInfo.processInfo.physicalMemory,
         usedBytes: @escaping () -> UInt64? = { MetricsSampler().sample().memory?.usedBytes }) {
        self.store = store; self.totalBytes = totalBytes; self.usedBytes = usedBytes
        super.init()
        for control in [autoSwitch, closeSwitch, recoverySwitch, linkSwitch, clockSwitch, airSwitch, miniSwitch, powerSwitch, dockSwitch, budgetPopup, idlePopup] as [NSControl] {
            control.target = self; control.action = #selector(changed(_:))
        }
        for popup in [budgetPopup, idlePopup] { popup.widthAnchor.constraint(equalToConstant: 150).isActive = true }
        observer = DistributedNotificationCenter.default().addObserver(forName: CareStore.policyChanged, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
    }
    deinit { if let observer { DistributedNotificationCenter.default().removeObserver(observer) } }

    func groups() -> [NSView] {
        refresh()
        return [
            AppLifecycleUI.group(String(localized: "菜单栏"), rows: [
                AppLifecycleUI.row(String(localized: "显示东八区时间"), detail: AppLifecycleUI.detailLabel(String(localized: "Mini 资源右侧显示 UTC+8 的日期和时间，大小同系统时钟。")), accessory: clockSwitch),
                AppLifecycleUI.row(String(localized: "显示 Air"), detail: AppLifecycleUI.detailLabel(String(localized: "在 Mini 左侧加上 Air 的 CPU、内存、磁盘和 AI。")), accessory: airSwitch),
                AppLifecycleUI.row(String(localized: "显示 Mini"), detail: AppLifecycleUI.detailLabel(String(localized: "Mini 的 CPU、内存、磁盘和 AI。三项都关时仍留 Mini 一组，菜单栏图标不会消失。")), accessory: miniSwitch),
                AppLifecycleUI.row(String(localized: "显示供电电压"), detail: AppLifecycleUI.detailLabel(String(localized: "本机主板的直流输入电压和功率，约每 4 秒更新；Mini 正常约 12.5 V，低于 12 V 变黄、低于 11.5 V 变红。没有直流输入的 Mac 不显示。")), accessory: powerSwitch),
                AppLifecycleUI.row(String(localized: "在程序坞显示"), detail: AppLifecycleUI.detailLabel(String(localized: "轻仪出现在程序坞和 ⌘Tab，⌘Q 退出。关掉后只留菜单栏图标，开着窗口时临时出现。")), accessory: dockSwitch)
            ]),
            AppLifecycleUI.group(String(localized: "两机连接"), rows: [
                AppLifecycleUI.row(String(localized: "两机速度监测"), detail: AppLifecycleUI.detailLabel(String(localized: "显示直连、EasyTier、VPS 的响应延迟与收发速率。原连接服务自动选择最低延迟路线；新连接与同步当前路线分别显示。")), accessory: linkSwitch)
            ]),
            AppLifecycleUI.group(String(localized: "自动处理"), rows: [
                AppLifecycleUI.row(String(localized: "内存超过预算时自动处理"), detail: autoDetail, accessory: autoSwitch),
                AppLifecycleUI.row(String(localized: "内存预算"), detail: budgetDetail, accessory: budgetPopup),
                AppLifecycleUI.row(String(localized: "自动关闭闲置应用"), detail: AppLifecycleUI.detailLabel(String(localized: "只发正常退出请求，有未保存内容的会停在保存提示。关闭此项后只清理后台并回收。")), accessory: closeSwitch),
                AppLifecycleUI.row(String(localized: "闲置多久后可以关闭"), detail: AppLifecycleUI.detailLabel(String(localized: "正在前台的应用不会被关闭。")), accessory: idlePopup),
                AppLifecycleUI.row(String(localized: "异常恢复"), detail: AppLifecycleUI.detailLabel(String(localized: "Shadowrocket、OrbStack 后台持续异常占用时，在你空闲时重连或重启。")), accessory: recoverySwitch)]),
            AppLifecycleUI.group(String(localized: "始终保留"), rows: [AppLifecycleUI.row(String(localized: "不会被关闭的应用"), detail: protectedDetail)])
        ]
    }

    func refresh() {
        let policy: CarePolicy
        do { policy = try store.policy() } catch { show(error); return }
        let on = policy.memoryBudgetBytes != nil
        autoSwitch.state = on ? .on : .off
        autoDetail.textColor = .secondaryLabelColor
        autoDetail.stringValue = String(localized: "已用内存持续超过预算时处理一次，两次至少间隔 \(Int(MemoryBudget.minimumInterval / 60)) 分钟。")
        let budget = policy.memoryBudgetBytes ?? policy.pausedBudgetBytes ?? MemoryBudget.suggested(totalBytes: totalBytes)
        fill(budgetPopup, MemoryBudget.choices(totalBytes: totalBytes, current: budget).map { (MemoryBudget.label($0), NSNumber(value: $0)) }, selected: NSNumber(value: budget))
        budgetDetail.stringValue = String(localized: "本机内存 \(MemoryBudget.label(totalBytes))") + (usedBytes().map { String(localized: "，当前已用 \(MemoryBudget.text($0))") } ?? "") + "。"
        closeSwitch.state = policy.closesAppsAutomatically ? .on : .off
        let idle = (Self.idleChoices + [policy.idleMinutes]).sorted().reduce(into: [Double]()) { if $0.last != $1 { $0.append($1) } }
        fill(idlePopup, idle.map { (Self.idleTitle($0), NSNumber(value: $0)) }, selected: NSNumber(value: policy.idleMinutes))
        recoverySwitch.state = policy.enabled ? .on : .off
        linkSwitch.state = policy.monitorsLinkSpeeds ? .on : .off
        clockSwitch.state = policy.showsMenuBarClock ? .on : .off
        airSwitch.state = policy.showsMenuBarAir ? .on : .off
        miniSwitch.state = policy.showsMenuBarMini ? .on : .off
        powerSwitch.state = policy.showsMenuBarPower ? .on : .off
        dockSwitch.state = policy.showsDockIcon ? .on : .off
        budgetPopup.isEnabled = on; closeSwitch.isEnabled = on; idlePopup.isEnabled = on && policy.closesAppsAutomatically
        let extra = policy.protection.rules.filter { $0.source == "user" }.map(\.pattern)
        let removed = policy.protection.rules.filter(\.removed).map(\.pattern)
        protectedDetail.stringValue = String(localized: "终端、Claude、Codex、Shadowrocket、Karabiner / yabai / skhd、输入法、轻仪和系统界面。")
            + (removed.contains { $0.hasPrefix("com.sangfor") } && removed.contains { $0.hasPrefix("com.infogo") } ? "" : String(localized: "aTrust、ASM 默认保留。"))
            + (extra.isEmpty ? "" : String(localized: "另加 \(extra.count) 项：\(extra.prefix(6).joined(separator: "、"))\(extra.count > 6 ? " 等" : "")。"))
            + String(localized: "增减用命令行 litegauge care protect。")
    }

    static func idleTitle(_ minutes: Double) -> String {
        if minutes == 0 { return String(localized: "只保留前台应用") }
        if minutes >= 60, minutes.truncatingRemainder(dividingBy: 60) == 0 { return String(localized: "\(Int(minutes / 60)) 小时") }
        return String(localized: "\(AppClosurePlanner.minutes(minutes)) 分钟")
    }

    private func fill(_ popup: NSPopUpButton, _ items: [(String, NSNumber)], selected: NSNumber) {
        popup.removeAllItems()
        for (title, value) in items {
            popup.addItem(withTitle: title); popup.lastItem?.representedObject = value
            if value == selected { popup.select(popup.lastItem) }
        }
    }

    private func show(_ error: Error) {
        autoDetail.textColor = .systemOrange
        autoDetail.stringValue = String(localized: "设置未保存：") + ((error as? ResourceActionError)?.message ?? error.localizedDescription)
    }

    @objc private func changed(_ sender: NSControl) {
        do {
            switch sender {
            case autoSwitch: try store.setBudgetEnabled(autoSwitch.state == .on, totalBytes: totalBytes)
            case closeSwitch: try store.setBudgetClosesApps(closeSwitch.state == .on)
            case recoverySwitch: try store.setEnabled(recoverySwitch.state == .on)
            case linkSwitch: try store.setLinkSpeedsEnabled(linkSwitch.state == .on)
            case clockSwitch: try store.setMenuBarClock(clockSwitch.state == .on)
            case airSwitch: try store.setMenuBarAir(airSwitch.state == .on)
            case miniSwitch: try store.setMenuBarMini(miniSwitch.state == .on)
            case powerSwitch: try store.setMenuBarPower(powerSwitch.state == .on)
            case dockSwitch: try store.setDockIcon(dockSwitch.state == .on)
            case budgetPopup: if let bytes = budgetPopup.selectedItem?.representedObject as? NSNumber { try store.setBudget(bytes.uint64Value) }
            case idlePopup: if let minutes = idlePopup.selectedItem?.representedObject as? NSNumber { try store.setIdleMinutes(minutes.doubleValue) }
            default: break
            }
            refresh()
        } catch { refresh(); show(error) }
    }
}
