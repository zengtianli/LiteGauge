import Foundation
import Darwin

enum CareService: String, Codable, CaseIterable {
    case shadowrocket, orbstack, chrome, dia
    static let basic: [CareService] = [.shadowrocket, .orbstack]
    var browser: Bool { self == .chrome || self == .dia }
    var name: String { switch self { case .shadowrocket: return "Shadowrocket"; case .orbstack: return "OrbStack"; case .chrome: return "Google Chrome"; case .dia: return "Dia" } }
    var threshold: UInt64 { self == .shadowrocket ? 512 * 1_048_576 : (self == .dia ? 3 : 2) * 1_073_741_824 }
    var adapter: String { browser ? "browser" : self == .shadowrocket ? "vpn" : "orbstack" }
    var action: String { browser ? "quit" : "restart" }
    var operation: String { browser ? String(localized: "正常关闭浏览器，保持关闭") : self == .shadowrocket ? String(localized: "重连隧道") : String(localized: "正常重启虚拟机后台") }
}

struct CarePolicy: Codable, Equatable {
    var enabled = false
    var services = CareService.basic
    var manualAllowed: Bool? = nil
    // A prior restart allowance does not silently authorize leaving browsers closed.
    var browserQuitAllowed: Bool? = nil
    /// Used-memory budget in bytes; nil = off (the public default). Setting one is the consent for automatic reclaim.
    var memoryBudgetBytes: UInt64? = nil
    /// The budget the switch restores: kept when automatic handling is turned off, so turning it on needs no number.
    var pausedBudgetBytes: UInt64? = nil
    /// false = an automatic (budget) run leaves every app open and only sweeps and reclaims; nil = true.
    var budgetClosesApps: Bool? = nil
    /// Automatic (budget) runs close an unprotected app only after it has not been frontmost for this long; nil = 10.
    var budgetIdleMinutes: Double? = nil
    /// Bundle ids (or "prefix.*") the user added to the protection list; nil or empty = only the built-in rules.
    var protectedApps: [String]? = nil
    /// Removable built-in rules the user took off the list; `care protect reset` clears both.
    var unprotectedBuiltins: [String]? = nil
    /// Read-only local link statistics; nil keeps the requested display enabled in older policies.
    var linkSpeedsEnabled: Bool? = nil
    var monitorsLinkSpeeds: Bool { linkSpeedsEnabled ?? true }
    /// Menu-bar display switches (2026-10-26): the UTC+8 clock defaults on, the Air group defaults off.
    var menuBarClockEnabled: Bool? = nil
    var menuBarAirEnabled: Bool? = nil
    /// 本人 2026-12-08：Mini 一组也能关（Air、Mini 两组各自开关），默认开。
    var menuBarMiniEnabled: Bool? = nil
    var showsMenuBarClock: Bool { menuBarClockEnabled ?? true }
    var showsMenuBarAir: Bool { menuBarAirEnabled ?? false }
    var showsMenuBarMini: Bool { menuBarMiniEnabled ?? true }
    /// 本人 2026-12-13：菜单栏显示主板直流输入电压（Mini 移动电源供电反复欠压断电），默认开；没有直流输入读数的 Mac 不显示。
    var menuBarPowerEnabled: Bool? = nil
    var showsMenuBarPower: Bool { menuBarPowerEnabled ?? true }
    /// 程序坞与 ⌘Tab (本人 2026-12-07 定：常驻 App 要看得见、退得掉，默认开；关掉就只在菜单栏，开着窗口时临时出现).
    var dockIconEnabled: Bool? = nil
    var showsDockIcon: Bool { dockIconEnabled ?? true }
    /// Two policies equal here drive automatic handling the same way; only what is displayed differs.
    var withoutDisplaySwitches: CarePolicy {
        var policy = self
        policy.linkSpeedsEnabled = nil; policy.dockIconEnabled = nil
        policy.menuBarClockEnabled = nil; policy.menuBarAirEnabled = nil; policy.menuBarMiniEnabled = nil; policy.menuBarPowerEnabled = nil
        return policy
    }
    var idleMinutes: Double { budgetIdleMinutes ?? AppClosurePlanner.defaultIdleMinutes }
    var closesAppsAutomatically: Bool { budgetClosesApps ?? true }
    /// What an automatic run does once the budget is reached, in the words every surface uses.
    /// The short form for a status line.
    var automaticSummary: String {
        closesAppsAutomatically ? String(localized: "关闭 \(AppClosurePlanner.minutes(idleMinutes)) 分钟没到过前台的应用并回收") : String(localized: "只清理后台并回收，不关闭应用")
    }
    var automaticAction: String {
        closesAppsAutomatically ? String(localized: "关闭不在前台且 \(AppClosurePlanner.minutes(idleMinutes)) 分钟没到过前台的未受保护应用、清理空闲系统后台并做一次受控回收")
            : String(localized: "清理空闲系统后台并做一次受控回收，不关闭应用")
    }
    var protection: AppProtection { AppProtection(userAdded: protectedApps ?? [], removedBuiltins: unprotectedBuiltins ?? []) }
    var canCloseBrowsers: Bool { browserQuitAllowed == true }
    var canHandleManually: Bool { manualAllowed ?? (enabled || services.contains(where: \.browser)) }
    func permits(_ service: CareService, manual: Bool) -> Bool {
        services.contains(service) && (!service.browser || canCloseBrowsers) && (manual ? canHandleManually : enabled)
    }
}

struct CareMemoryPoint: Codable {
    let token: String
    let bytes: UInt64
    let at: Date
}

struct CareEvent: Codable {
    let at: Date
    let service: CareService
    let ok: Bool
    let message: String
    let beforeBytes: UInt64?
    let afterBytes: UInt64?
    var systemBeforeBytes: UInt64? = nil
    var systemAfterBytes: UInt64? = nil
    var pressureAfter: String? = nil
    var action: String? = nil
}

struct CareJournal: Codable {
    var points: [String: CareMemoryPoint] = [:]
    var events: [CareEvent] = []
    var checkedAt: Date?
    var summary = String(localized: "尚未检查；压力持续偏高时自动给出操作建议。")
    /// Memory reclaims (CLI, button, budget guard), newest last, at most 20. Optional so older history still decodes.
    var reclaims: [ReclaimEvent]? = nil
    var reclaimBackoffUntil: Date? = nil
    /// Automatic reclaims in a row that ended at or above the budget; the back-off grows with it.
    var reclaimMisses: Int? = nil
    /// Every recorded attempt at a background sweep and pressure reclaim counts toward the minimum interval, whether
    /// or not it found anything to do. A run that only closed named apps (`--keep-background`) does not.
    var lastReclaimAt: Date? { reclaims?.last(where: { $0.pressureStatus != "not_requested" })?.at }
}

struct CareRunResult: Encodable {
    let ok: Bool
    let report: CareReport
    let actions: [CareEvent]
    let message: String
    var deferred: [String] = []
    var dryRun = false
    /// Present when the run was over the memory budget and went on to reclaim.
    var reclaim: ReclaimResult? = nil
    var attemptedCount: Int { actions.count }
    var status: String {
        if dryRun { return "preview" }
        if actions.isEmpty { return reclaim.map { $0.acted ? $0.status : "no_action" } ?? "no_action" }
        if performedCount == actions.count { return "completed" }
        return performedCount == 0 ? "not_completed" : "partial"
    }
    var performedCount: Int { actions.filter(\.ok).count }
    var displayMessage: String {
        guard !actions.isEmpty else { return message }
        var lines = actions.map { event -> String in
            if event.ok, let before = event.beforeBytes, let after = event.afterBytes {
                return String(localized: "\(event.service.name)：\(event.action == "quit" ? "已关闭，保持关闭；" : "")\(DiagnosticFormat.bytes(before)) → \(DiagnosticFormat.bytes(after))")
            }
            return "\(event.service.name)：\(event.message)"
        }
        if let before = actions.first?.systemBeforeBytes, let after = actions.last?.systemAfterBytes {
            lines.append(String(localized: "系统已用 \(DiagnosticFormat.bytes(before)) → \(DiagnosticFormat.bytes(after))，压力\(actions.last?.pressureAfter ?? String(localized: "未知"))。"))
        }
        lines.append(contentsOf: deferred)
        if let reclaim { lines.append(reclaim.message) }
        return lines.joined(separator: "\n")
    }
    private enum CodingKeys: String, CodingKey { case ok, report, actions, message, deferred, dryRun, attemptedCount, performedCount, status, reclaim }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ok, forKey: .ok); try c.encode(report, forKey: .report); try c.encode(actions, forKey: .actions)
        try c.encode(message, forKey: .message); try c.encode(deferred, forKey: .deferred); try c.encode(dryRun, forKey: .dryRun)
        try c.encode(attemptedCount, forKey: .attemptedCount); try c.encode(performedCount, forKey: .performedCount); try c.encode(status, forKey: .status)
        try c.encodeIfPresent(reclaim, forKey: .reclaim)
    }
}

struct CareContext {
    let userID: UInt32
    let idleSeconds: Double?
    let foregroundBundle: String?
    var idle: Bool { idleSeconds.map { $0.isFinite && $0 >= 120 } == true }
}

struct CareSuggestion: Encodable {
    let name: String
    let state: String
    let message: String
    let service: CareService?
    let target: ProcessIdentity?
    /// "budget" (state reclaim or wait) and "composition" rows explain an exceeded memory budget; nil for app rows.
    var kind: String? = nil
}

struct CareReport: Encodable {
    let enabled: Bool
    let checkedAt: Date
    let suggestions: [CareSuggestion]
    /// Service actions only: every ready row names an allowed service.
    var ready: [CareSuggestion] { suggestions.filter { $0.state == "ready" } }
    /// What one click would do: ready services, a due memory reclaim, and closing the unprotected apps.
    var actionable: [CareSuggestion] { suggestions.filter { $0.state == "ready" || $0.state == "reclaim" || $0.state == "close" } }
    /// How many apps one click would close (0 without a closure row).
    var closeCount: Int = 0
    private enum CodingKeys: String, CodingKey { case enabled, checkedAt, suggestions, closeCount }
    var lines: [String] { suggestions.map { $0.message } }
    var pending: [CareSuggestion] { suggestions.filter { $0.state == "wait" || $0.state == "review" } }
    var noActionMessage: String {
        if let browser = pending.first(where: { $0.service?.browser == true }) { return String(localized: "尚未关闭浏览器：") + browser.message }
        if let pending = pending.first(where: { $0.service != nil }) { return String(localized: "本次暂缓：") + pending.message }
        let retained = suggestions.filter { $0.service != nil && $0.state == "keep" }
        if !retained.isEmpty { return String(localized: "当前没有符合条件的处理项。") + retained.prefix(3).map(\.message).joined(separator: "；") }
        return String(localized: "当前没有符合条件的处理项；工作应用和 aTrust 保留。")
    }
}

/// GUI, resident automation and CLI share decisions. Browser closing needs a separate allowance.
enum CarePlanner {
    static let successCooldown: TimeInterval = 3600
    static let failureCooldown: TimeInterval = 21600
    static func protected(_ group: ResourceGroup) -> Bool {
        group.name.localizedCaseInsensitiveContains("atrust")
            || group.processes.contains { $0.identity.executablePath.localizedCaseInsensitiveContains("atrust") }
    }
    /// Shadowrocket (protected from closing; reconnecting an abnormal tunnel remains) and OrbStack keep their recovery
    /// adapters. Browsers are ordinary apps since 0.5.1: the unified closure handles them and needs no separate allowance.
    static func service(_ group: ResourceGroup) -> CareService? { service(named: group.name) }
    private static func service(named name: String) -> CareService? {
        CareService.allCases.first { !$0.browser && $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }
    /// Whether any running executable belongs to a service with a recovery adapter; an unreadable list counts as yes.
    static func serviceRunning(_ executablePaths: [String]?) -> Bool {
        guard let executablePaths else { return true }
        return executablePaths.contains { service(named: ResourceDiagnostics.groupName($0)) != nil }
    }
    static func report(_ diagnosis: ResourceDiagnosis, policy: CarePolicy, journal: CareJournal,
                       context: CareContext, now: Date = Date(), batch: Bool = false, closure: AppClosurePlan? = nil) -> CareReport {
        let closing = Set((closure?.targets ?? []).map { $0.name.lowercased() })
        let pressured = [.elevated, .critical].contains(diagnosis.system.memory?.pressureLevel ?? .unknown)
        var rows: [CareSuggestion] = []
        for group in diagnosis.sorted(.memory) {
            guard let target = group.processes.first?.identity, target.userID == context.userID else { continue }
            let amount = DiagnosticFormat.memory(group)
            func add(_ state: String, _ text: String, _ service: CareService? = nil) {
                rows.append(CareSuggestion(name: group.name, state: state, message: "\(group.name)：\(text)", service: service, target: target))
            }
            if protected(group) { add("ignored", String(localized: "按保留规则略过。")); continue }
            if let service = service(group) {
                guard group.missingMemoryCount == 0 else { add("wait", String(localized: "内存读数不完整，暂缓处理。"), service); continue }
                guard (batch && service.browser) || group.footprintBytes > service.threshold else {
                    add("keep", String(localized: "\(amount)，目前保留。") + (service.browser ? String(localized: "未达后台关闭阈值；主动处理可关闭已允许的浏览器。") : service == .orbstack ? String(localized: "运行虚拟机本身需要内存，反复重启收益有限。") : String(localized: "隧道占用未达异常阈值。")), service); continue
                }
                guard diagnosis.errors.isEmpty else { add("wait", String(localized: "\(amount)，诊断读数不完整，暂缓处理。"), service); continue }
                guard batch || pressured else { add("wait", String(localized: "\(amount)，系统压力正常，后台暂不处理；可主动按建议处理。"), service); continue }
                guard policy.permits(service, manual: batch) else { add("review", String(localized: "\(amount)，建议\(service.operation)；\(service.browser && !policy.canCloseBrowsers ? "关闭浏览器尚未允许。" : policy.services.contains(service) ? "当前处理未开启。" : "该项处理尚未允许。")"), service); continue }
                if !(batch && service.browser), let recent = journal.events.last(where: {
                    $0.service == service && (!service.browser || $0.action == "quit")
                }),
                   (!batch || recent.ok),
                   now.timeIntervalSince(recent.at) < (recent.ok && !service.browser ? successCooldown : failureCooldown) {
                    add("wait", String(localized: "\(amount)，处于\(recent.ok ? "重启后观察期" : "失败后暂停期")，避免反复操作。"), service); continue
                }
                let old = journal.points[service.rawValue]
                let stable = old.map { $0.token == target.token && $0.bytes > service.threshold
                    && (60...600).contains(now.timeIntervalSince($0.at)) } == true
                guard batch || stable else { add("wait", String(localized: "\(amount)，等待第二次确认持续高占用。"), service); continue }
                guard batch || context.idle else { add("wait", String(localized: "\(amount)，已允许处理，等你空闲 2 分钟后自动执行。"), service); continue }
                guard (batch && service.browser) || context.foregroundBundle != group.bundlePath else { add("wait", String(localized: "正在前台使用，稍后自动检查。"), service); continue }
                guard (batch && service.browser) || (group.missingCPUCount == 0 && group.cpuPercent < 10) else { add("wait", String(localized: "后台仍在忙，等负载降低后自动处理。"), service); continue }
                add("ready", String(localized: "\(amount)，\(batch ? "可立即" : "满足自动条件，可")\(service.operation)并复查。"), service)
            } else if closing.contains(group.name.lowercased()) {
                continue    // listed once in the closure row instead of a per-app review line
            } else if group.name.caseInsensitiveCompare("Sift") == .orderedSame {
                add("keep", String(localized: "\(amount)，文件索引需要常驻内存，建议保留；持续增长再追查。"))
            } else if group.footprintBytes >= 1_073_741_824 {
                let browser = ["Dia", "Google Chrome", "Safari", "Arc", "Microsoft Edge"].contains(group.name)
                add("review", "\(amount)，" + (browser ? String(localized: "建议让闲置标签休眠、调高浏览器内存节省；保留正在使用的页面。") : String(localized: "建议结束已完成的任务或关掉闲置窗口；保留当前工作。")))
            }
        }
        rows.append(contentsOf: budgetRows(diagnosis, policy: policy, journal: journal, context: context, now: now, batch: batch))
        rows.append(contentsOf: closureRows(closure, policy: policy))
        if rows.isEmpty { rows.append(CareSuggestion(name: String(localized: "系统"), state: "keep", message: String(localized: "暂未发现可自动处理的异常后台应用。"), service: nil, target: nil)) }
        // Put the concrete managed actions first, then an exceeded budget and what the memory is made of,
        // ahead of retained services, high-memory work apps and other retained items.
        rows = rows.enumerated().sorted { a, b in
            func priority(_ row: CareSuggestion) -> Int {
                if row.state == "ready" { return row.service?.browser == true ? 0 : 1 }
                if row.kind == "budget" { return 2 }
                if row.kind == "apps" { return 3 }
                if row.kind == "protected" { return 4 }
                if row.kind == "composition" { return 5 }
                if row.service?.browser == true { return 6 }
                if row.service != nil { return 7 }
                if row.state == "review" { return 8 }
                return 9
            }
            let x = priority(a.element), y = priority(b.element)
            return x == y ? a.offset < b.offset : x < y
        }.map(\.element)
        return CareReport(enabled: policy.enabled, checkedAt: now, suggestions: rows, closeCount: closure?.targets.count ?? 0)
    }
    /// Which apps an explicit run closes, and which stay because they are protected. The automatic (budget) run
    /// closes the same set minus the frontmost app and anything frontmost within the idle window.
    static func closureRows(_ closure: AppClosurePlan?, policy: CarePolicy) -> [CareSuggestion] {
        guard let closure else { return [] }
        func names(_ rows: [AppDecision], limit: Int, size: Bool) -> String {
            let shown = rows.prefix(limit).map { size ? "\($0.name) \($0.footprintBytes.map(DiagnosticFormat.bytes) ?? "—")" : $0.name }
            return shown.joined(separator: "、") + (rows.count > limit ? String(localized: " 等") : "")
        }
        var rows: [CareSuggestion] = []
        let idle = AppClosurePlanner.minutes(policy.idleMinutes)
        if closure.targets.isEmpty {
            rows.append(CareSuggestion(name: String(localized: "应用"), state: "keep", message: String(localized: "应用：没有可关闭的应用，运行中的都受保护。"), service: nil, target: nil, kind: "apps"))
        } else {
            rows.append(CareSuggestion(name: String(localized: "应用"), state: "close",
                message: String(localized: "应用：按建议处理会正常关闭 \(closure.targets.count) 个，合计约 \(DiagnosticFormat.bytes(closure.targetBytes))：\(names(closure.targets, limit: 8, size: true))。有未保存内容的会停在保存提示，不强制结束。") + (policy.closesAppsAutomatically ? String(localized: "达到预算自动处理时，只关闭不在前台且 \(idle) 分钟没到过前台的。") : String(localized: "达到预算自动处理时不关闭应用。")),
                service: nil, target: nil, kind: "apps"))
        }
        let kept = closure.protected.filter { $0.reason != "system" }
        if !kept.isEmpty {
            rows.append(CareSuggestion(name: String(localized: "受保护"), state: "keep",
                message: String(localized: "受保护不关闭 \(kept.count) 个：\(names(kept, limit: 10, size: false))；系统界面进程也不处理。名单见 care protect list。"),
                service: nil, target: nil, kind: "protected"))
        }
        return rows
    }
    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()
    /// At or above the budget: say whether a reclaim is due or why it waits, then what the memory is made of.
    /// The system layer and apps in use are never closed by LiteGauge, and the plan says so instead of staying silent.
    static func budgetRows(_ diagnosis: ResourceDiagnosis, policy: CarePolicy, journal: CareJournal,
                           context: CareContext, now: Date, batch: Bool) -> [CareSuggestion] {
        guard let memory = diagnosis.system.memory, let budget = policy.memoryBudgetBytes else { return [] }
        let state: String, next: String
        switch MemoryBudget.decision(usedBytes: memory.usedBytes, budgetBytes: budget, lastReclaimAt: journal.lastReclaimAt,
                                     backoffUntil: journal.reclaimBackoffUntil, now: now, manual: batch) {
        case .off, .unreadable, .under: return []
        case .reclaim:
            state = "reclaim"
            next = batch ? String(localized: "可立即关闭未受保护的应用、清理空闲系统后台并做一次受控回收（约 1 分钟，期间读数会短暂升高、压力显示偏高）。")
                : String(localized: "菜单栏 App 运行时会自动\(policy.automaticAction)。")
        case .cooling(let until):
            state = "wait"; next = String(localized: "距上次回收不足 \(Int(MemoryBudget.minimumInterval / 60)) 分钟，\(clock.string(from: until)) 后才会再次自动回收；可主动按建议处理。")
        case .backoff(let until):
            state = "wait"; next = String(localized: "上次回收后仍高于预算，\(clock.string(from: until)) 前不再自动回收；可主动按建议处理。")
        }
        var rows = [CareSuggestion(name: String(localized: "内存预算"), state: state,
            message: String(localized: "内存预算：已用 \(MemoryBudget.text(memory.usedBytes))，达到预算 \(MemoryBudget.text(budget))。\(next)"),
            service: nil, target: nil, kind: "budget")]
        var parts: [String] = []
        if let wired = memory.wiredBytes { parts.append(String(localized: "系统层（内核与驱动）\(MemoryBudget.text(wired))")) }
        parts.append(String(localized: "压缩器 \(MemoryBudget.text(memory.compressedBytes))"))
        let apps = diagnosis.sorted(.memory).filter {
            $0.bundlePath != nil && $0.processes.first?.identity.userID == context.userID && $0.footprintBytes >= 100 * 1_048_576
        }.prefix(3).map { "\($0.name) \(DiagnosticFormat.memory($0))" }
        var text = String(localized: "占用构成：") + parts.joined(separator: "、")
        if !apps.isEmpty { text += String(localized: "；占用最多的应用：") + apps.joined(separator: "、") }
        // The last reclaim that ran to completion; an interrupted attempt after it does not change what it showed.
        let lastStillOver = journal.reclaims?.last(where: { $0.status == "completed" }).flatMap { event -> UInt64? in
            guard let after = event.afterBytes, after >= budget,
                  (0..<MemoryBudget.backoff(misses: journal.reclaimMisses ?? 1)).contains(now.timeIntervalSince(event.at)) else { return nil }
            return after
        }
        let systemLayer = (memory.wiredBytes ?? 0) + memory.compressedBytes
        if let lastStillOver {
            text += String(localized: "。上次回收后仍为 \(MemoryBudget.text(lastStillOver))：剩余占用主要来自系统层、受保护的应用和刚用过的应用；要低于预算，需关闭它们或调高预算。")
        } else if systemLayer * 2 >= memory.usedBytes {
            text += String(localized: "。占用主要来自系统层，关闭应用和清理后台都无法释放这部分。")
        } else {
            text += String(localized: "。系统层、受保护的应用（终端、Claude、Codex 等）和前台应用不会被关闭；回收后若仍高于预算，原因在此。")
        }
        rows.append(CareSuggestion(name: String(localized: "占用构成"), state: "keep", message: text, service: nil, target: nil, kind: "composition"))
        return rows
    }
    static func observe(_ diagnosis: ResourceDiagnosis, journal: inout CareJournal, userID: UInt32, now: Date) {
        var points: [String: CareMemoryPoint] = [:]
        for group in diagnosis.groups where group.missingMemoryCount == 0 {
            guard !protected(group), let service = service(group), let target = group.processes.first?.identity,
                  target.userID == userID, group.footprintBytes > service.threshold else { continue }
            points[service.rawValue] = CareMemoryPoint(token: target.token, bytes: group.footprintBytes, at: now)
        }
        journal.points = points; journal.checkedAt = now
    }
}

/// Reuses the existing system sample. No process scan while pressure is normal, and at most once per 2 minutes otherwise.
struct CareSchedule {
    private var pressureSince: Double?
    private var lastCheck: Double?
    mutating func due(_ pressure: PressureLevel, enabled: Bool, uptime: Double) -> Bool {
        guard enabled, [.elevated, .critical].contains(pressure) else { pressureSince = nil; return false }
        if pressureSince == nil { pressureSince = uptime }
        guard uptime - pressureSince! >= 90, lastCheck.map({ uptime - $0 >= 120 }) ?? true else { return false }
        lastCheck = uptime; return true
    }
    mutating func reset() { pressureSince = nil; lastCheck = nil }
}

struct CareStore {
    static let policyChanged = Notification.Name("cyou.tianli.litegauge.care-policy-changed")
    let directory: URL
    static let defaultDirectory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/LiteGauge")
    init(directory: URL = CareStore.defaultDirectory) { self.directory = directory }
    private func read<T: Decodable>(_ name: String, default value: T) throws -> T {
        let url = directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return value }
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }
    private func write<T: Encodable>(_ value: T, name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = directory.appendingPathComponent(name)
        try encoder.encode(value).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    func policy() throws -> CarePolicy { try read("care-policy.json", default: CarePolicy()) }
    private func commit(_ policy: CarePolicy) throws {
        try write(policy, name: "care-policy.json")
        DistributedNotificationCenter.default().postNotificationName(Self.policyChanged, object: nil, userInfo: nil, deliverImmediately: true)
    }
    /// nil turns the budget off and keeps the number for the switch. A new budget starts without the previous one's back-off.
    func setBudget(_ bytes: UInt64?) throws {
        var policy = try self.policy()
        policy.pausedBudgetBytes = bytes == nil ? policy.memoryBudgetBytes ?? policy.pausedBudgetBytes : nil
        policy.memoryBudgetBytes = bytes
        var journal = try self.journal()
        if journal.reclaimBackoffUntil != nil || journal.reclaimMisses != nil {
            journal.reclaimBackoffUntil = nil; journal.reclaimMisses = nil; try save(journal)
        }
        try commit(policy)
    }
    /// The switch: on restores the last budget, or half of this Mac's memory the first time.
    func setBudgetEnabled(_ on: Bool, totalBytes: UInt64 = ProcessInfo.processInfo.physicalMemory) throws {
        let policy = try self.policy()
        guard on != (policy.memoryBudgetBytes != nil) else { return }
        try setBudget(on ? policy.pausedBudgetBytes ?? MemoryBudget.suggested(totalBytes: totalBytes) : nil)
    }
    func setBudgetClosesApps(_ closes: Bool) throws {
        var policy = try self.policy(); policy.budgetClosesApps = closes ? nil : false
        try commit(policy)
    }
    func setLinkSpeedsEnabled(_ enabled: Bool) throws {
        var policy = try self.policy(); policy.linkSpeedsEnabled = enabled
        try commit(policy)
    }
    func setMenuBarClock(_ shown: Bool) throws {
        var policy = try self.policy(); policy.menuBarClockEnabled = shown
        try commit(policy)
    }
    func setMenuBarAir(_ shown: Bool) throws {
        var policy = try self.policy(); policy.menuBarAirEnabled = shown
        try commit(policy)
    }
    func setMenuBarMini(_ shown: Bool) throws {
        var policy = try self.policy(); policy.menuBarMiniEnabled = shown
        try commit(policy)
    }
    func setMenuBarPower(_ shown: Bool) throws {
        var policy = try self.policy(); policy.menuBarPowerEnabled = shown
        try commit(policy)
    }
    func setDockIcon(_ shown: Bool) throws {
        var policy = try self.policy(); policy.dockIconEnabled = shown
        try commit(policy)
    }
    func setIdleMinutes(_ minutes: Double) throws {
        var policy = try self.policy(); policy.budgetIdleMinutes = minutes
        try commit(policy)
    }
    /// Applies one change to the protection list and stores the result (nil when a list is back to its default).
    @discardableResult
    func changeProtection(_ change: (inout AppProtection) throws -> AppProtection.Change) throws -> AppProtection.Change {
        var policy = try self.policy()
        var protection = policy.protection
        let result = try change(&protection)
        policy.protectedApps = protection.userAdded.isEmpty ? nil : protection.userAdded
        policy.unprotectedBuiltins = protection.removedBuiltins.isEmpty ? nil : protection.removedBuiltins
        try commit(policy)
        return result
    }
    func resetProtection() throws {
        var policy = try self.policy(); policy.protectedApps = nil; policy.unprotectedBuiltins = nil
        try commit(policy)
    }
    func journal() throws -> CareJournal { try read("care-history.json", default: CareJournal()) }
    func save(_ journal: CareJournal) throws { try write(journal, name: "care-history.json") }
    func setEnabled(_ enabled: Bool) throws {
        var policy = try self.policy(); policy.manualAllowed = enabled || policy.canHandleManually; policy.enabled = enabled
        try write(policy, name: "care-policy.json")
        DistributedNotificationCenter.default().postNotificationName(Self.policyChanged, object: nil, userInfo: nil, deliverImmediately: true)
    }
    func allowBrowsers() throws {
        var policy = try self.policy(); policy.enabled = true; policy.manualAllowed = true
        policy.browserQuitAllowed = true
        policy.services = CareService.allCases
        try write(policy, name: "care-policy.json")
        DistributedNotificationCenter.default().postNotificationName(Self.policyChanged, object: nil, userInfo: nil, deliverImmediately: true)
    }
    func retainBrowsers() throws {
        var policy = try self.policy(); policy.manualAllowed = policy.canHandleManually; policy.services.removeAll { $0.browser }
        policy.browserQuitAllowed = false
        try write(policy, name: "care-policy.json")
        DistributedNotificationCenter.default().postNotificationName(Self.policyChanged, object: nil, userInfo: nil, deliverImmediately: true)
    }
}

/// One cross-process lease for a complete action; a CLI batch and resident care cannot race each other.
final class CareLease {
    private let fd: Int32
    private var locked = false
    init(directory: URL = CareStore().directory) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        fd = Darwin.open(directory.appendingPathComponent("care-action.lock").path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        // Every property is set by now, so a throw still runs deinit: closing is left to it, or the number could be closed twice.
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            if code == EWOULDBLOCK { throw ReclaimError(message: String(localized: "另一项处理或回收正在进行，本次未执行；稍后再试。")) }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
        locked = true
        // Note who holds the lease, so `care status` can report an action in progress without taking or testing the lock.
        let note = Array((NativeProcessReader.identity(getpid())?.0.token ?? "\(getpid())").utf8)
        ftruncate(fd, 0); _ = pwrite(fd, note, note.count, 0)
    }
    deinit {
        guard fd >= 0 else { return }
        if locked { ftruncate(fd, 0); flock(fd, LOCK_UN) }   // a refused attempt must not clear the holder's note
        close(fd)
    }

    /// The pid holding the lease right now, read from the holder's note: read-only, the lock itself is never touched.
    /// A note left by a process that died without releasing is ignored once that process (pid and start time) is gone.
    static func holder(directory: URL = CareStore().directory) -> pid_t? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("care-action.lock")) else { return nil }
        let note = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let pid = pid_t(note.split(separator: ":").first.map(String.init) ?? ""), pid > 0 else { return nil }
        if note.contains(":") { return NativeProcessReader.identity(pid)?.0.token == note ? pid : nil }
        return kill(pid, 0) == 0 || errno == EPERM ? pid : nil
    }
}
