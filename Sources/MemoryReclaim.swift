import Foundation
import Darwin

// Built-in memory reclaim (0.5.0), shared by the CLI, the diagnosis window and resident care:
//   1. ReclaimSweep    — one SIGTERM (never SIGKILL) to this user's idle on-demand system agents on a fixed allowlist.
//   2. PressureReclaim — one bounded run of the system's own /usr/bin/memory_pressure; the child is always ended.
//   3. MemoryBudget    — when used memory reaches the user's budget: at most one reclaim per 8 minutes, and a
//                        30-minute back-off when a reclaim leaves usage at or above the budget.
// Foundation only, so the core tests compile it. No shell: the tool is spawned directly with fixed arguments.

struct ReclaimError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Set from a signal handler queue or the main thread, read by the worker that owns a child process.
final class StopFlag {
    private let lock = NSLock()
    private var value = false
    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

/// Handling the user started from the window (「按建议处理」, 「照办」). Quitting stops it and waits for it, as it does for
/// the automatic controller: leaving at once would orphan the pressure tool or leave OrbStack stopped. Main thread only.
final class WindowCare {
    static let shared = WindowCare()
    private var running: [StopFlag] = []
    var isHandling: Bool { !running.isEmpty }
    /// Called after each run has ended.
    var finished: (() -> Void)?
    func begin() -> StopFlag { let flag = StopFlag(); running.append(flag); return flag }
    func end(_ flag: StopFlag) { running.removeAll { $0 === flag }; finished?() }
    func stop() { running.forEach { $0.set() } }
}

enum ReclaimAllowlist {
    /// The executable must live under one of these system roots (proc_pidpath: the real on-disk path).
    static let roots = ["/System/", "/usr/libexec/", "/usr/sbin/"]
    /// Idle on-demand agents that launchd starts again when something needs them. Exact file names.
    static let names: Set<String> = [
        "SetStoreUpdateService", "coreautha", "CoreServicesUIAgent", "AppSSOAgent", "AccessibilityVisualsAgent", "Home", "homed",
        "siriinferenced", "siriactionsd", "SiriSuggestionsBookkeepingService", "siriknowledged", "com.apple.siri.embeddedspeech", "ContextService", "assistant_cdmd", "siriappintentsd",
        "intelligencecontextd", "generativeexperiencesd", "IntelligencePlatformComputeService", "intelligenceflowd", "intelligenceplatformd", "intelligencetasksd", "imageplaygroundd", "privatecloudcomputed", "ModelCatalogAgent", "mlhostd", "localspeechrecognition", "speechmaintenanced", "reversetemplated", "knowledge-agent", "proactived", "suggestd", "duetexpertd", "textunderstandingd", "naturallanguaged", "translationd", "hybridsearchd", "parsecd", "parsec-fbf", "AppPredictionIntentsHelperService", "intents_helper", "contentlinkingd", "toolkitd",
        "homeenergyd", "photolibraryd", "com.apple.photos.ImageConversionService", "com.apple.CloudPhotosConfiguration",
        "ScreenTimeAgent", "ScreenTimeSettingsAgent", "UsageTrackingAgent", "familycircled", "progressd", "ManagedSettingsAgent", "DeviceConfigurationAgent", "dmd", "guidedbrowsingd",
        "appstoreagent", "amsengagementd", "amsaccountsd", "amsondevicestoraged", "commerce", "itunescloudd", "jetpackassetd", "shazameventsd", "GamePolicyAgent", "replayd", "stickersd", "avatarsd", "mobiletimerd", "liveactivitiesd", "sociallayerd", "StatusKitAgent", "recentsd", "peopled", "postersyncd", "contactsdonationagent",
        "SafariBookmarksSyncAgent", "com.apple.Safari.History", "PasswordBreachAgent", "com.apple.Safari.SafeBrowsing.Service", "SafariNotificationAgent", "SafariLaunchAgent", "webprivacyd",
        "IMDPersistenceAgent", "IMAutomaticHistoryDeletionAgent", "messagesescrowd", "MessagesBlastDoorService", "IDSBlastDoorService", "CallHistorySyncHelper", "CMFSyncAgent",
        "FollowUpUI", "followupd", "LookupViewService", "LinkedNotesUIService", "ShortcutsViewService", "com.apple.quicklook.ThumbnailsAgent", "universalAccessAuthWarn", "heard", "axassetsd", "com.apple.accessibility.mediaaccessibilityd", "SoftwareUpdateNotificationManager", "betaenrollmentagent", "feedbackd", "metrickitd", "helpd", "com.apple.DictionaryServiceHelper", "CategoriesService", "managedcorespotlightd",
        "com.apple.geod", "geoanalyticsd", "geodMachServiceBridge", "routined", "passd", "maild", "transparencyd", "swtransparencyd", "triald", "analyticsagent", "inputanalyticsd", "dprivacyd", "adprivacyd", "ciphermld", "DPSubmissionService", "cdpd", "testmanagerd", "devicecheckd", "swcd", "syncdefaultsd", "CampoRemoteService", "intelligentroutingd", "filederivatived",
        "migrationhelper", "spindump_agent", "com.apple.StreamingUnzipService", "CSExattrCryptoService", "ContainerMetadataExtractor", "CredentialProviderExtensionHelper", "MTLAssetUpgraderD", "MENotificationAgent", "localizationswitcherd", "AssetCacheLocatorService", "iCloudNotificationAgent",
        "Shortcuts Events", "UserNotificationCenter", "AppleSpell", "PowerChime", "mbuseragent", "TextThumbnailExtension", "WebThumbnailExtension", "AudiovisualThumbnailExtension", "ImageThumbnailExtension", "PackageThumbnailExtension", "com.apple.podcasts.SpotlightIndexExtension", "com.apple.Notes.SpotlightIndexExtension", "com.apple.mail.SpotlightIndexExtension", "SettingsImportExtension", "Messages Assistant Extension",
    ]

    static func permits(_ identity: ProcessIdentity, userID: UInt32, selfPID: Int32 = getpid()) -> Bool {
        let path = identity.executablePath
        return identity.pid > 1 && identity.pid != selfPID && identity.userID == userID
            && !path.contains("/../") && roots.contains { path.hasPrefix($0) }
            && names.contains((path as NSString).lastPathComponent)
    }
}

struct ReclaimTarget: Encodable, Equatable {
    let pid: Int32
    let name: String
    let path: String
    let footprintBytes: UInt64?
    /// candidate (preview) · exited · still_running · already_gone · identity_changed · not_allowed · not_attempted · error
    var result: String

    private enum Keys: String, CodingKey { case pid, name, path, footprintBytes, result }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(pid, forKey: .pid); try c.encode(name, forKey: .name); try c.encode(path, forKey: .path)
        try c.encode(footprintBytes, forKey: .footprintBytes); try c.encode(result, forKey: .result)
    }
}

enum ReclaimSweep {
    static let settleSeconds: TimeInterval = 6

    static func candidates(_ observations: [ProcessObservation], userID: UInt32) -> [ProcessObservation] {
        observations.filter { ReclaimAllowlist.permits($0.identity, userID: userID) }.sorted {
            let a = $0.footprintBytes ?? 0, b = $1.footprintBytes ?? 0
            return a == b ? $0.identity.pid < $1.identity.pid : a > b
        }
    }

    static func target(_ row: ProcessObservation, result: String) -> ReclaimTarget {
        ReclaimTarget(pid: row.identity.pid, name: (row.identity.executablePath as NSString).lastPathComponent,
                      path: row.identity.executablePath, footprintBytes: row.footprintBytes, result: result)
    }

    /// One SIGTERM per process, sent only while the live identity (pid, start time, path, owner) still equals the
    /// scanned one and still passes the allowlist. Nothing is retried or escalated: a process that keeps running stays.
    static func terminate(_ candidates: [ProcessObservation], userID: UInt32,
                          identity: (Int32) -> ProcessIdentity? = { NativeProcessReader.identity($0)?.0 },
                          send: (Int32) -> Int32 = { kill($0, SIGTERM) == 0 ? 0 : errno },
                          settle: TimeInterval = settleSeconds, shouldStop: () -> Bool = { false }) -> [ReclaimTarget] {
        var targets: [ReclaimTarget] = [], pending: [Int: ProcessIdentity] = [:]
        for row in candidates {
            let result: String
            if shouldStop() { result = "not_attempted" }
            else if !ReclaimAllowlist.permits(row.identity, userID: userID) { result = "not_allowed" }
            else if identity(row.identity.pid) != row.identity { result = "identity_changed" }
            else {
                let code = send(row.identity.pid)
                if code == 0 { pending[targets.count] = row.identity }
                result = code == 0 ? "still_running" : code == ESRCH ? "already_gone" : "error"
            }
            targets.append(target(row, result: result))
        }
        let deadline = ProcessInfo.processInfo.systemUptime + settle
        while !pending.isEmpty {
            for (index, original) in pending where identity(original.pid) != original {
                targets[index].result = "exited"; pending[index] = nil
            }
            if pending.isEmpty || ProcessInfo.processInfo.systemUptime >= deadline || shouldStop() { break }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return targets
    }
}

struct PressureOutcome: Encodable, Equatable {
    /// completed · skipped · not_reached · ended_early · interrupted · failed · preview
    let status: String
    /// The pressure tool was started (and has been ended again).
    let performed: Bool
    let reachedWarn: Bool
    let seconds: Double
    let reason: String
    var childPID: Int32? = nil
    /// The child ignored SIGTERM and had to be ended with SIGKILL.
    var forced = false
}

enum PressureReclaim {
    static let tool = "/usr/bin/memory_pressure"
    static let arguments = ["-Q", "-l", "warn"]
    static let holdSeconds: TimeInterval = 12
    static let limitSeconds: TimeInterval = 100
    static let pollSeconds: TimeInterval = 1
    static let graceSeconds: TimeInterval = 5

    static func kernelLevel() -> Int32? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 ? level : nil
    }

    /// Pressure is only applied from a normal state; anything else (or an unreadable level) skips the step.
    static func skipReason(level: Int32?) -> String? {
        guard let level else { return String(localized: "压力回收已跳过：系统内存压力不可读。") }
        return level == 1 ? nil : String(localized: "压力回收已跳过：系统内存压力已是\(PressureLevel(kernelLevel: level).label)，不再加压。")
    }

    static func preview(level: Int32? = kernelLevel()) -> PressureOutcome {
        let skip = skipReason(level: level)
        return PressureOutcome(status: skip == nil ? "preview" : "skipped", performed: false, reachedWarn: false, seconds: 0,
            reason: skip ?? String(localized: "执行时会做一次受控压力回收：到 warn 后保持 \(Int(holdSeconds)) 秒，最长 \(Int(limitSeconds)) 秒；期间读数会短暂升高、压力显示偏高。"))
    }

    /// Default signal dispositions and an empty mask (the CLI and the App ignore SIGTERM/SIGINT themselves, and
    /// ignored signals are inherited across exec), /dev/null stdio, no other inherited descriptors (the care lease
    /// must not be held by the child) and an empty environment.
    static func spawn(_ executable: String, _ arguments: [String]) -> pid_t? {
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        var defaults = sigset_t(), mask = sigset_t()
        sigemptyset(&defaults); sigemptyset(&mask)
        for number in [SIGINT, SIGTERM, SIGHUP, SIGQUIT, SIGPIPE] { sigaddset(&defaults, number) }
        posix_spawnattr_setsigdefault(&attr, &defaults)
        posix_spawnattr_setsigmask(&attr, &mask)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_CLOEXEC_DEFAULT))
        let argv: [UnsafeMutablePointer<CChar>?] = ([executable] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        let environment: [UnsafeMutablePointer<CChar>?] = [nil]
        var pid: pid_t = 0
        return posix_spawn(&pid, executable, &actions, &attr, argv, environment) == 0 ? pid : nil
    }

    /// SIGTERM, wait up to `grace`, then SIGKILL and reap: this is our own child and must not outlive the call.
    /// Returns true when SIGKILL was needed.
    @discardableResult
    static func end(_ child: pid_t, grace: TimeInterval) -> Bool {
        kill(child, SIGTERM)
        let deadline = ProcessInfo.processInfo.systemUptime + grace
        var raw: Int32 = 0
        while ProcessInfo.processInfo.systemUptime < deadline {
            let rc = waitpid(child, &raw, WNOHANG)
            if rc == child || (rc == -1 && errno == ECHILD) { return false }
            Thread.sleep(forTimeInterval: 0.05)
        }
        kill(child, SIGKILL)
        while waitpid(child, &raw, 0) == -1 && errno == EINTR {}
        return true
    }

    /// Starts the tool, polls the kernel pressure level every `poll` seconds, holds for `hold` seconds once it
    /// reaches warn (2), and never runs longer than `limit`. The child is ended on every path out of this function:
    /// completion, time limit, early exit, critical pressure, and `shouldStop` (SIGINT/SIGTERM of the caller, App quit).
    static func run(executable: String = tool, arguments: [String] = arguments, hold: TimeInterval = holdSeconds,
                    limit: TimeInterval = limitSeconds, poll: TimeInterval = pollSeconds, grace: TimeInterval = graceSeconds,
                    level: () -> Int32? = kernelLevel, shouldStop: () -> Bool = { false }) -> PressureOutcome {
        if let reason = skipReason(level: level()) {
            return PressureOutcome(status: "skipped", performed: false, reachedWarn: false, seconds: 0, reason: reason)
        }
        let start = ProcessInfo.processInfo.systemUptime
        guard let child = spawn(executable, arguments) else {
            return PressureOutcome(status: "failed", performed: false, reachedWarn: false, seconds: 0, reason: String(localized: "压力回收未执行：无法启动系统压力工具。"))
        }
        var ended = false, forced = false
        defer { if !ended { end(child, grace: grace) } }
        var status = "not_reached", reachedAt: Double?
        while true {
            let now = ProcessInfo.processInfo.systemUptime
            if shouldStop() { status = "interrupted"; break }
            var raw: Int32 = 0
            let rc = waitpid(child, &raw, WNOHANG)
            if rc == child || (rc == -1 && errno == ECHILD) {
                ended = true; status = reachedAt == nil ? "ended_early" : "completed"; break
            }
            let current = level() ?? 0
            if reachedAt == nil, current >= 2 { reachedAt = now }
            if current >= 4 { status = "completed"; break }
            if let reachedAt, now - reachedAt >= hold { status = "completed"; break }
            if now - start >= limit { status = reachedAt == nil ? "not_reached" : "completed"; break }
            Thread.sleep(forTimeInterval: poll)
        }
        if !ended { forced = end(child, grace: grace); ended = true }
        let seconds = ProcessInfo.processInfo.systemUptime - start
        let reason: String
        switch status {
        case "completed": reason = String(localized: "压力回收已执行：\(Int((reachedAt ?? start) - start)) 秒后达到 warn，共 \(Int(seconds.rounded())) 秒后结束压力工具。")
        case "not_reached": reason = String(localized: "压力回收已执行 \(Int(seconds.rounded())) 秒，未达到 warn 即到时限，压力工具已结束。")
        case "ended_early": reason = String(localized: "压力工具提前退出，未确认达到 warn。")
        default: reason = String(localized: "压力回收被中断，压力工具已结束。")
        }
        return PressureOutcome(status: status, performed: true, reachedWarn: reachedAt != nil, seconds: seconds,
                               reason: reason, childPID: child, forced: forced)
    }

    /// A run that was killed outright (SIGKILL, crash) cannot clean up. Before each reclaim, this user's
    /// memory_pressure processes that were re-parented to launchd get SIGTERM. One with a live parent is not touched.
    @discardableResult
    static func reapOrphans(_ observations: [ProcessObservation], userID: UInt32,
                            send: (Int32) -> Int32 = { kill($0, SIGTERM) }) -> Int {
        observations.filter { $0.parentPID == 1 && $0.identity.userID == userID && $0.identity.executablePath == tool }
            .reduce(0) { $0 + (send($1.identity.pid) == 0 ? 1 : 0) }
    }
}

enum BudgetDecision: Equatable {
    case off, unreadable, under, cooling(until: Date), backoff(until: Date), reclaim
}

enum MemoryBudget {
    /// Two reclaims are at least this far apart.
    static let minimumInterval: TimeInterval = 480
    /// A reclaim that ends at or above the budget means the rest belongs to the system or apps in use: wait this long.
    static let backoffInterval: TimeInterval = 1800
    /// Automatic reclaims that keep ending over the budget double the wait each time, up to this.
    static let maximumBackoff: TimeInterval = 4 * 3600
    static func backoff(misses: Int) -> TimeInterval { min(maximumBackoff, backoffInterval * pow(2, Double(max(0, misses - 1)))) }
    static let gibRange: ClosedRange<Double> = 1...1024

    static func bytes(gib: Double) -> UInt64 { UInt64((gib * 1_073_741_824).rounded()) }
    /// The budget the switch starts with: half of this Mac's memory, in whole GiB.
    static func suggested(totalBytes: UInt64) -> UInt64 { bytes(gib: max(gibRange.lowerBound, (Double(totalBytes) / 1_073_741_824 / 2).rounded())) }
    /// The budgets a pop-up offers for this Mac: whole GiB from a quarter to three quarters of its memory, plus the
    /// one in force when it is none of those (set from the command line).
    static func choices(totalBytes: UInt64, current: UInt64?) -> [UInt64] {
        let total = Double(totalBytes) / 1_073_741_824
        var values = Set([0.25, 0.3125, 0.375, 0.5, 0.625, 0.75].map { bytes(gib: max(gibRange.lowerBound, (total * $0).rounded())) })
        if let current { values.insert(current) }
        return values.sorted()
    }
    /// "5 GiB", "4.8 GiB": the short form for a control; `text` is the two-decimal reading.
    static func label(_ bytes: UInt64) -> String { String(format: "%g GiB", (Double(bytes) / 1_073_741_824 * 10).rounded() / 10) }
    static func text(_ bytes: UInt64) -> String { String(format: "%.2f GiB", Double(bytes) / 1_073_741_824) }

    /// Pure: readings, journal times and the clock are all passed in. `manual` (an explicit click or command)
    /// skips the interval and back-off but still requires used ≥ budget.
    static func decision(usedBytes: UInt64?, budgetBytes: UInt64?, lastReclaimAt: Date?, backoffUntil: Date?,
                         now: Date, manual: Bool = false) -> BudgetDecision {
        guard let budgetBytes else { return .off }
        guard let usedBytes else { return .unreadable }
        guard usedBytes >= budgetBytes else { return .under }
        if manual { return .reclaim }
        // Times further ahead than their own interval can only come from a clock change; ignore them.
        if let backoffUntil, now < backoffUntil, backoffUntil.timeIntervalSince(now) <= maximumBackoff { return .backoff(until: backoffUntil) }
        if let lastReclaimAt, lastReclaimAt <= now {
            let next = lastReclaimAt.addingTimeInterval(minimumInterval)
            if now < next { return .cooling(until: next) }
        }
        return .reclaim
    }

    static func backoffUntil(afterBytes: UInt64?, budgetBytes: UInt64?, now: Date, misses: Int = 1) -> Date? {
        guard let afterBytes, let budgetBytes, afterBytes >= budgetBytes else { return nil }
        return now.addingTimeInterval(backoff(misses: misses))
    }
}

/// In-memory gate in front of the journal for the resident App: used ≥ budget on every sample for `sustainSeconds`
/// (one spike does not start a reclaim), and not before the time the last decision or attempt asked to wait for.
struct BudgetSchedule {
    static let sustainSeconds: Double = 10
    private var overSince: Double?
    private var notBefore: Double = 0
    mutating func due(usedBytes: UInt64?, budgetBytes: UInt64?, uptime: Double) -> Bool {
        guard let usedBytes, let budgetBytes, usedBytes >= budgetBytes else { overSince = nil; return false }
        if overSince == nil { overSince = uptime }
        return uptime - overSince! >= Self.sustainSeconds && uptime >= notBefore
    }
    mutating func wait(until uptime: Double) { notBefore = uptime }
    mutating func reset() { overSince = nil; notBefore = 0 }
}

struct ReclaimReading: Codable, Equatable {
    let usedBytes: UInt64
    let compressedBytes: UInt64
    let pressure: String
}

/// One line of the local history (care-history.json), newest last, at most 20.
struct ReclaimEvent: Codable {
    let at: Date
    /// cli · manual (button or `care run`) · budget (resident guard)
    let trigger: String
    let ok: Bool
    let status: String
    let acted: Bool
    let message: String
    let beforeBytes: UInt64?
    let afterBytes: UInt64?
    let compressedBeforeBytes: UInt64?
    let compressedAfterBytes: UInt64?
    let signalledCount: Int
    let exitedCount: Int
    /// "not_requested" for a run that only closed named apps (`--keep-background`).
    let pressureStatus: String
    let budgetBytes: UInt64?
    /// Apps asked to quit in this run, with their results (0.5.1).
    var apps: [AppDecision]? = nil

    var closedAppCount: Int { (apps ?? []).filter { $0.result == "closed" }.count }

    /// One line for the menu and the "latest result" row.
    var headline: String {
        let closed = closedAppCount > 0 ? String(localized: "关闭 \(closedAppCount) 个应用，") : ""
        guard let beforeBytes, let afterBytes else { return String(localized: "内存回收：\(closed)\(status == "completed" ? "已执行，读数不可用" : "未完成")") }
        let over = status != "interrupted" && pressureStatus != "not_requested" && budgetBytes.map { afterBytes >= $0 } == true
        return String(localized: "内存回收：\(closed)已用 \(MemoryBudget.text(beforeBytes)) → \(MemoryBudget.text(afterBytes))，结束 \(exitedCount) 个空闲后台")
            + (status == "interrupted" ? String(localized: "，已中断") : "") + (over ? String(localized: "，仍高于预算，至少 30 分钟内不再自动回收") : "")
    }
}

struct ReclaimResult: Encodable {
    let dryRun: Bool
    let trigger: String
    let before: ReclaimReading?
    let after: ReclaimReading?
    let processes: [ReclaimTarget]
    let pressure: PressureOutcome
    /// Apps chosen for closing: `candidate` in a preview, otherwise the result of the normal quit request.
    var apps: [AppDecision] = []
    var protectedApps: [AppDecision] = []
    /// Automatic runs: unprotected apps kept because they are frontmost or were used within the idle window.
    var retainedApps: [AppDecision] = []
    /// `--only` ids that are not running.
    var missingOnly: [String] = []
    var keptApps = false
    var keptBackground = false
    var budgetBytes: UInt64? = nil

    var signalledCount: Int { processes.filter { $0.result == "exited" || $0.result == "still_running" }.count }
    var exitedCount: Int { processes.filter { $0.result == "exited" }.count }
    var stillRunningCount: Int { processes.filter { $0.result == "still_running" }.count }
    var closedApps: [AppDecision] { apps.filter { $0.result == "closed" } }
    /// Accepted the quit request but still running at the deadline: normally a save prompt. Never forced.
    var pendingSaveApps: [AppDecision] { apps.filter { $0.result == "pending_save" } }
    /// Accepted the quit request, but the wait was cut short (lock, quit, settings change, Ctrl-C): outcome unknown.
    var interruptedApps: [AppDecision] { apps.filter { $0.result == "interrupted" } }
    var unhandledApps: [AppDecision] { apps.filter { ["refused", "identity_changed", "not_attempted"].contains($0.result ?? "") } }
    /// Something was actually done: an app closed, a signal sent, or the pressure tool run.
    var acted: Bool { !dryRun && (!closedApps.isEmpty || signalledCount > 0 || pressure.performed) }
    /// preview · completed · not_completed (quit requested, nothing closed) · no_action · interrupted.
    /// Zero actions are never reported as success.
    var status: String {
        if dryRun { return "preview" }
        if pressure.status == "interrupted" { return "interrupted" }
        if acted { return "completed" }
        return pendingSaveApps.isEmpty && interruptedApps.isEmpty && unhandledApps.isEmpty ? "no_action" : "not_completed"
    }
    var ok: Bool { dryRun || status == "completed" }
    var stillOverBudget: Bool? {
        guard !dryRun, !keptBackground, let budgetBytes, let after else { return nil }
        return after.usedBytes >= budgetBytes
    }
    /// How long the resident guard stays quiet after this run. An interrupted one says nothing about what a full
    /// reclaim would leave, so like the journal it sets no back-off.
    var nextAutomaticWait: TimeInterval {
        status != "interrupted" && stillOverBudget == true ? MemoryBudget.backoffInterval : MemoryBudget.minimumInterval
    }
    var reducedBytes: UInt64? {
        guard let before, let after else { return nil }
        return before.usedBytes > after.usedBytes ? before.usedBytes - after.usedBytes : 0
    }
    var headline: String { event.headline }

    private func names(_ rows: [AppDecision], limit: Int = 12) -> String {
        rows.prefix(limit).map(\.name).joined(separator: "、") + (rows.count > limit ? String(localized: " 等") : "")
    }
    private func total(_ rows: [AppDecision]) -> String { DiagnosticFormat.bytes(rows.compactMap(\.footprintBytes).reduce(0, +)) }

    var message: String {
        var lines: [String] = []
        let kept = protectedApps.filter { $0.reason != "system" }
        if dryRun {
            if keptApps { lines.append(String(localized: "按 --keep-apps 不关闭应用。")) }
            else if apps.isEmpty { lines.append(String(localized: "没有可关闭的应用：运行中的都受保护\(retainedApps.isEmpty ? "" : "、在前台或刚用过")。")) }
            else { lines.append(String(localized: "将正常关闭 \(apps.count) 个应用，合计约 \(total(apps))：\(names(apps))。有未保存内容的会停在保存提示，不强制结束。")) }
            if !missingOnly.isEmpty { lines.append(String(localized: "未运行：\(missingOnly.joined(separator: "、"))。")) }
            if !retainedApps.isEmpty { lines.append(String(localized: "本次保留 \(retainedApps.count) 个（前台或刚用过）：\(names(retainedApps))。")) }
            if !keptApps, !kept.isEmpty { lines.append(String(localized: "受保护不关闭 \(kept.count) 个：\(names(kept))；系统界面进程也不处理。")) }
            if keptBackground { lines.append(pressure.reason) }
            else {
                lines.append(processes.isEmpty ? String(localized: "当前没有符合条件的空闲系统后台进程。")
                    : String(localized: "将正常结束 \(processes.count) 个空闲系统后台进程（只发送结束信号，不强制）。"))
                lines.append(pressure.reason)
            }
            if let before { lines.append(String(localized: "当前已用 \(MemoryBudget.text(before.usedBytes))，压缩器 \(MemoryBudget.text(before.compressedBytes))，压力\(before.pressure)。")) }
            return lines.joined(separator: "\n")
        }
        if status == "no_action" { lines.append(String(localized: "本次处理 0 项。")) }
        if !closedApps.isEmpty { lines.append(String(localized: "已正常关闭 \(closedApps.count) 个应用（关闭前合计约 \(total(closedApps))）：\(names(closedApps))。")) }
        if !pendingSaveApps.isEmpty { lines.append(String(localized: "等待保存确认，未关闭 \(pendingSaveApps.count) 个：\(names(pendingSaveApps))（收到正常退出请求后仍在运行；未强制结束）。")) }
        if !interruptedApps.isEmpty { lines.append(String(localized: "已请求退出，等待被中断，未确认 \(interruptedApps.count) 个：\(names(interruptedApps))。")) }
        if !unhandledApps.isEmpty { lines.append(String(localized: "未处理 \(unhandledApps.count) 个（退出请求未被接受或应用已变化）：\(names(unhandledApps))。")) }
        if !missingOnly.isEmpty { lines.append(String(localized: "未运行：\(missingOnly.joined(separator: "、"))。")) }
        if !keptApps, apps.isEmpty, missingOnly.isEmpty { lines.append(String(localized: "没有可关闭的应用：运行中的都受保护\(retainedApps.isEmpty ? "" : "、在前台或刚用过")。")) }
        if !retainedApps.isEmpty { lines.append(String(localized: "保留 \(retainedApps.count) 个（前台或刚用过）：\(names(retainedApps))。")) }
        if !keptBackground {
            if signalledCount > 0 {
                lines.append(String(localized: "已正常结束 \(exitedCount) 个空闲系统后台进程")
                    + (stillRunningCount > 0 ? String(localized: "，另有 \(stillRunningCount) 个收到结束信号后仍在运行，未追加处理。") : "。"))
            } else {
                lines.append(processes.isEmpty ? String(localized: "当前没有符合条件的空闲系统后台进程。") : String(localized: "没有结束后台进程。"))
            }
        }
        lines.append(pressure.reason)
        if let before, let after {
            lines.append(String(localized: "已用内存 \(MemoryBudget.text(before.usedBytes)) → \(MemoryBudget.text(after.usedBytes))，压缩器 \(MemoryBudget.text(before.compressedBytes)) → \(MemoryBudget.text(after.compressedBytes))，压力\(after.pressure)。"))
        } else { lines.append(String(localized: "内存读数不可用，无法计算变化。")) }
        if let budgetBytes, let over = stillOverBudget, status != "interrupted" {
            lines.append(over ? String(localized: "仍高于预算 \(MemoryBudget.text(budgetBytes))：剩余占用来自系统层、受保护的应用或刚用过的应用，至少 30 分钟内不再自动回收。")
                : String(localized: "已低于预算 \(MemoryBudget.text(budgetBytes))。"))
        }
        return lines.joined(separator: "\n")
    }

    private enum Keys: String, CodingKey {
        case ok, dryRun, status, trigger, message, before, after, beforeBytes, afterBytes, compressedBeforeBytes,
             compressedAfterBytes, reducedBytes, apps, appCount, closedAppCount, pendingSaveApps, protectedApps, retainedApps,
             missingOnly, keptApps, keptBackground, processes, candidateCount, signalledCount, exitedCount, stillRunningCount,
             pressure, budgetBytes, stillOverBudget
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(ok, forKey: .ok); try c.encode(dryRun, forKey: .dryRun); try c.encode(status, forKey: .status)
        try c.encode(trigger, forKey: .trigger); try c.encode(message, forKey: .message)
        try c.encode(before, forKey: .before); try c.encode(after, forKey: .after)
        try c.encode(before?.usedBytes, forKey: .beforeBytes); try c.encode(after?.usedBytes, forKey: .afterBytes)
        try c.encode(before?.compressedBytes, forKey: .compressedBeforeBytes)
        try c.encode(after?.compressedBytes, forKey: .compressedAfterBytes)
        try c.encode(reducedBytes, forKey: .reducedBytes)
        try c.encode(apps, forKey: .apps); try c.encode(apps.count, forKey: .appCount)
        try c.encode(closedApps.count, forKey: .closedAppCount); try c.encode(pendingSaveApps, forKey: .pendingSaveApps)
        try c.encode(protectedApps, forKey: .protectedApps); try c.encode(retainedApps, forKey: .retainedApps)
        try c.encode(missingOnly, forKey: .missingOnly); try c.encode(keptApps, forKey: .keptApps)
        try c.encode(keptBackground, forKey: .keptBackground); try c.encode(processes, forKey: .processes)
        try c.encode(processes.count, forKey: .candidateCount); try c.encode(signalledCount, forKey: .signalledCount)
        try c.encode(exitedCount, forKey: .exitedCount); try c.encode(stillRunningCount, forKey: .stillRunningCount)
        try c.encode(pressure, forKey: .pressure)
        try c.encode(budgetBytes, forKey: .budgetBytes); try c.encode(stillOverBudget, forKey: .stillOverBudget)
    }

    var event: ReclaimEvent {
        ReclaimEvent(at: Date(), trigger: trigger, ok: ok, status: status, acted: acted, message: message,
                     beforeBytes: before?.usedBytes, afterBytes: after?.usedBytes,
                     compressedBeforeBytes: before?.compressedBytes, compressedAfterBytes: after?.compressedBytes,
                     signalledCount: signalledCount, exitedCount: exitedCount, pressureStatus: pressure.status,
                     budgetBytes: budgetBytes, apps: apps.isEmpty ? nil : apps)
    }
}

/// What the caller already did or decided about apps; the background sweep and pressure reclaim follow here.
struct ReclaimAppsOutcome {
    var apps: [AppDecision] = []
    var protected: [AppDecision] = []
    var retained: [AppDecision] = []
    var missingOnly: [String] = []
    var keptApps = false
}

enum MemoryReclaim {
    /// After the pressure tool ends, the kernel needs a moment before the reading reflects the reclaim.
    static let settleSeconds: TimeInterval = 3

    static func reading() -> ReclaimReading? {
        MetricsSampler().sample().memory.map {
            ReclaimReading(usedBytes: $0.usedBytes, compressedBytes: $0.compressedBytes, pressure: $0.pressure)
        }
    }

    /// Background sweep + pressure reclaim, after the caller has dealt with apps (`outcome`). `dryRun` only lists
    /// candidates: no signal, no pressure, no lease, nothing written. `keepBackground` skips both steps (a run that
    /// only closes named apps). A real run holds the cross-process care lease (unless the caller already does) and
    /// records its result.
    static func perform(dryRun: Bool, trigger: String, store: CareStore = CareStore(), leaseOwned: Bool = false,
                        outcome: ReclaimAppsOutcome = ReclaimAppsOutcome(keptApps: true), keepBackground: Bool = false,
                        before: ReclaimReading? = nil, summaryPrefix: String = "",
                        shouldStop: () -> Bool = { false }, progress: (String) -> Void = { _ in }) throws -> ReclaimResult {
        let budget = try store.policy().memoryBudgetBytes
        let userID = getuid()
        let start = before ?? reading()
        let skipped = PressureOutcome(status: "not_requested", performed: false, reachedWarn: false, seconds: 0,
                                      reason: String(localized: "按 --keep-background 不清理后台、不做压力回收。"))
        func result(after: ReclaimReading?, processes: [ReclaimTarget], pressure: PressureOutcome) -> ReclaimResult {
            ReclaimResult(dryRun: dryRun, trigger: trigger, before: start, after: after, processes: processes, pressure: pressure,
                          apps: outcome.apps, protectedApps: outcome.protected, retainedApps: outcome.retained,
                          missingOnly: outcome.missingOnly, keptApps: outcome.keptApps, keptBackground: keepBackground, budgetBytes: budget)
        }
        if dryRun {
            if keepBackground { return result(after: nil, processes: [], pressure: skipped) }
            let rows = ReclaimSweep.candidates(NativeProcessReader.scan().observations, userID: userID)
            return result(after: nil, processes: rows.map { ReclaimSweep.target($0, result: "candidate") }, pressure: PressureReclaim.preview())
        }
        var lease: CareLease?
        if !leaseOwned { lease = try CareLease(directory: store.directory) }
        defer { withExtendedLifetime(lease) {} }
        var targets: [ReclaimTarget] = [], pressure = skipped
        if !keepBackground {
            let scan = NativeProcessReader.scan()
            PressureReclaim.reapOrphans(scan.observations, userID: userID)
            let rows = ReclaimSweep.candidates(scan.observations, userID: userID)
            progress(rows.isEmpty ? String(localized: "没有符合条件的空闲系统后台进程。") : String(localized: "正在正常结束 \(rows.count) 个空闲系统后台进程…"))
            targets = ReclaimSweep.terminate(rows, userID: userID, shouldStop: shouldStop)
            if shouldStop() {
                pressure = PressureOutcome(status: "interrupted", performed: false, reachedWarn: false, seconds: 0, reason: String(localized: "回收被中断，未做压力回收。"))
            } else {
                if PressureReclaim.skipReason(level: PressureReclaim.kernelLevel()) == nil {
                    progress(String(localized: "正在做受控压力回收：最长 \(Int(PressureReclaim.limitSeconds)) 秒，期间读数会短暂升高、压力显示偏高，属正常过程…"))
                }
                pressure = PressureReclaim.run(shouldStop: shouldStop)
            }
            if pressure.performed && pressure.status != "interrupted" { Thread.sleep(forTimeInterval: settleSeconds) }
        }
        let final = result(after: reading(), processes: targets, pressure: pressure)
        try record(final, store: store, summaryPrefix: summaryPrefix)
        return final
    }

    /// Appends to the existing local history and replaces the "latest result" summary shown by `care status` and the App.
    /// Only a run that attempted the background sweep and pressure reclaim sets or clears the budget back-off.
    static func record(_ result: ReclaimResult, store: CareStore, summaryPrefix: String = "") throws {
        var journal = try store.journal()
        let event = result.event
        journal.reclaims = Array(((journal.reclaims ?? []) + [event]).suffix(20))
        if result.status != "interrupted", !result.keptBackground {
            // Only automatic runs count as misses; any run that gets under the budget clears them.
            if result.stillOverBudget == false { journal.reclaimMisses = nil }
            else if result.stillOverBudget == true, result.trigger == "budget" { journal.reclaimMisses = (journal.reclaimMisses ?? 0) + 1 }
            journal.reclaimBackoffUntil = MemoryBudget.backoffUntil(afterBytes: result.after?.usedBytes, budgetBytes: result.budgetBytes,
                                                                   now: event.at, misses: journal.reclaimMisses ?? 1)
        }
        journal.summary = summaryPrefix + result.message
        try store.save(journal)
    }
}
