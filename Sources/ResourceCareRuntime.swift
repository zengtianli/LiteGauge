import AppKit
import IOKit

enum CareRuntime {
    static func context() -> CareContext {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        var idle: Double?
        if service != 0 {
            if let number = IORegistryEntryCreateCFProperty(service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber {
                idle = number.doubleValue / 1_000_000_000
            }
            IOObjectRelease(service)
        }
        var foreground: String?
        let read = { foreground = NSWorkspace.shared.frontmostApplication?.bundleURL?.path }
        if Thread.isMainThread { read() } else { DispatchQueue.main.sync(execute: read) }
        return CareContext(userID: getuid(), idleSeconds: idle, foregroundBundle: foreground)
    }

    static func preview(_ diagnosis: ResourceDiagnosis, store: CareStore = CareStore(), batch: Bool = false) throws -> CareReport {
        let policy = try store.policy()
        return CarePlanner.report(diagnosis, policy: policy, journal: try store.journal(), context: context(), batch: batch,
                                  closure: AppCloser.plan(policy: policy))
    }

    /// Automatic checks handle one app; an explicit click handles the initial allowed plan in sequence.
    static func run(store: CareStore = CareStore(), batch: Bool, dryRun: Bool,
                    shouldContinue: () -> Bool = { true }, progress: (String) -> Void = { _ in }) throws -> CareRunResult {
        // Automatic checks only recover Shadowrocket or OrbStack; with neither running there is nothing to scan or record.
        if !batch, !dryRun, !CarePlanner.serviceRunning(NativeProcessReader.executablePaths()) {
            let report = CareReport(enabled: try store.policy().enabled, checkedAt: Date(), suggestions: [])
            return CareRunResult(ok: false, report: report, actions: [], message: String(localized: "本次处理 0 项。") + report.noActionMessage)
        }
        let diagnosis = ResourceDiagnostics.collect()
        if dryRun {
            let policy = try store.policy()
            let report = CarePlanner.report(diagnosis, policy: policy, journal: try store.journal(), context: context(), batch: batch,
                                            closure: batch ? AppCloser.plan(policy: policy) : nil)
            return CareRunResult(ok: true, report: report, actions: [], message: report.lines.joined(separator: "\n"), dryRun: true)
        }
        let lease = try CareLease(directory: store.directory)
        defer { withExtendedLifetime(lease) {} }
        let policy = try store.policy()
        var journal = try store.journal()
        let report = CarePlanner.report(diagnosis, policy: policy, journal: journal, context: context(), batch: batch)
        CarePlanner.observe(diagnosis, journal: &journal, userID: getuid(), now: report.checkedAt)
        var events: [CareEvent] = []
        var deferred: [String] = []
        let candidates = Array(report.ready.filter { $0.service != nil }.prefix(batch ? CareService.allCases.count : 1))
        for (index, initial) in candidates.enumerated() {
            guard let service = initial.service else { continue }
            let current = index == 0 ? diagnosis : ResourceDiagnostics.collect()
            let currentPolicy = try store.policy()
            let currentReport = CarePlanner.report(current, policy: currentPolicy, journal: journal, context: context(), batch: batch)
            guard currentPolicy.permits(service, manual: batch), shouldContinue(), let suggestion = currentReport.ready.first(where: { $0.service == service }),
                  let target = suggestion.target else {
                deferred.append(currentReport.suggestions.first(where: { $0.service == service })?.message ?? String(localized: "\(service.name)：条件已变化，略过。"))
                continue
            }
            // Name matching creates advice only; the executable's actual bundle ID must select the expected adapter.
            var event: CareEvent
            do {
                progress(String(localized: "正在处理 \(index + 1)/\(candidates.count)：\(service.name)…"))
                let plan = try ResourceActions.prepare(pid: target.pid, token: target.token, action: service.action)
                guard plan.kind == service.adapter else { throw ResourceActionError(message: String(localized: "应用身份与建议不符，本次自动操作已取消。")) }
                let result = ResourceActions.perform(pid: target.pid, token: target.token, action: service.action, dryRun: false, leaseOwned: true, progress: progress)
                event = CareEvent(at: Date(), service: service, ok: result.ok, message: result.message,
                                  beforeBytes: result.beforeBytes, afterBytes: result.afterBytes)
            } catch {
                event = CareEvent(at: Date(), service: service, ok: false,
                                  message: (error as? ResourceActionError)?.message ?? error.localizedDescription,
                                  beforeBytes: nil, afterBytes: nil)
            }
            event.action = service.action
            if event.ok, let memory = MetricsSampler().sample().memory {
                event.systemBeforeBytes = current.system.memory?.usedBytes
                event.systemAfterBytes = memory.usedBytes
                event.pressureAfter = memory.pressure
            }
            events.append(event); journal.events.append(event)
            journal.events = Array(journal.events.suffix(20))
        }
        var outcome = events.isEmpty ? String(localized: "本次处理 0 项。") + report.noActionMessage : events.map(\.message).joined(separator: "\n")
        if let event = events.last, let before = events.first?.systemBeforeBytes, let after = event.systemAfterBytes {
            outcome += String(localized: "系统已用 \(DiagnosticFormat.bytes(before)) → \(DiagnosticFormat.bytes(after))，压力\(event.pressureAfter ?? String(localized: "未知"))。")
        }
        if !deferred.isEmpty { outcome += "\n" + deferred.joined(separator: "\n") }
        journal.summary = outcome
        try store.save(journal)
        // An explicit run (the button, `care run --yes`) takes the same path as `care reclaim --yes`: close every
        // unprotected app, sweep idle system agents, one pressure reclaim. No interval or back-off applies.
        var reclaim: ReclaimResult?
        if batch, shouldContinue() {
            let result = try self.reclaim(ReclaimOptions(trigger: "manual"), store: store, leaseOwned: true,
                                          summaryPrefix: events.isEmpty ? "" : outcome + "\n",
                                          shouldStop: { !shouldContinue() }, progress: progress)
            outcome = events.isEmpty ? result.message : outcome + "\n" + result.message
            reclaim = result
        }
        return CareRunResult(ok: (!events.isEmpty || reclaim?.acted == true) && events.allSatisfy(\.ok) && (reclaim?.ok ?? true),
                             report: report, actions: events, message: outcome, deferred: deferred, reclaim: reclaim)
    }

    struct ReclaimOptions {
        var dryRun = false
        /// cli · manual · budget
        var trigger = "cli"
        var keepApps = false
        var keepBackground = false
        var only: [String] = []
        /// The resident budget guard: keep the frontmost app and anything frontmost within the idle window.
        var automatic = false
        var activity = AppActivity()
    }

    /// The one reclaim path: normally quit every unprotected app (or the `--only` ones), then the shared background
    /// sweep and pressure reclaim. Apps are only ever asked to quit; one that stays open is reported, never forced.
    static func reclaim(_ options: ReclaimOptions, store: CareStore = CareStore(), leaseOwned: Bool = false, summaryPrefix: String = "",
                        shouldStop: () -> Bool = { false }, progress: (String) -> Void = { _ in }) throws -> ReclaimResult {
        let policy = try store.policy()
        let before = MemoryReclaim.reading()
        var outcome = ReclaimAppsOutcome(keptApps: options.keepApps)
        if !options.keepApps {
            let plan = AppCloser.plan(policy: policy, automatic: options.automatic, activity: options.activity, only: options.only)
            guard plan.refusedOnly.isEmpty else {
                throw ReclaimError(message: String(localized: "--only 指向受保护的应用，未执行任何操作：\(plan.refusedOnly.joined(separator: "、"))。保护名单见 litegauge care protect list。"))
            }
            outcome = ReclaimAppsOutcome(apps: plan.targets, protected: plan.protected, retained: plan.retained, missingOnly: plan.missingOnly)
        }
        if options.dryRun {
            return try MemoryReclaim.perform(dryRun: true, trigger: options.trigger, store: store, outcome: outcome,
                                             keepBackground: options.keepBackground, before: before)
        }
        var lease: CareLease?
        if !leaseOwned { lease = try CareLease(directory: store.directory) }
        defer { withExtendedLifetime(lease) {} }
        if !outcome.apps.isEmpty {
            progress(String(localized: "正在请求 \(outcome.apps.count) 个应用正常退出；有保存提示的会停在提示上…"))
            outcome.apps = AppCloser.close(outcome.apps, shouldStop: shouldStop)
        }
        return try MemoryReclaim.perform(dryRun: false, trigger: options.trigger, store: store, leaseOwned: true, outcome: outcome,
                                         keepBackground: options.keepBackground, before: before, summaryPrefix: summaryPrefix,
                                         shouldStop: shouldStop, progress: progress)
    }
}

/// When each app was last frontmost, as seen by the resident App. Activation and deactivation both count, so an
/// app used for an hour is not "idle" the moment the user switches away.
struct AppActivity {
    var lastForeground: [Int32: Date] = [:]
    /// After sleep or lock nothing counts as idle from before the user came back.
    var presentSince: Date?
    func last(_ pid: Int32, launchedAt: Date?) -> Date? {
        let own = lastForeground[pid] ?? launchedAt
        guard let presentSince else { return own }
        return own.map { max($0, presentSince) } ?? presentSince
    }
}

/// AppKit side of the unified closure: read the running apps, ask targets to quit normally, report what happened.
enum AppCloser {
    static let waitSeconds: Double = 12

    static func candidates(_ observations: [ProcessObservation], activity: AppActivity = AppActivity()) -> [AppCandidate] {
        var footprints: [String: UInt64] = [:]
        for row in observations where row.identity.userID == getuid() {
            guard let bundle = ResourceDiagnostics.outerBundle(row.identity.executablePath), let bytes = row.footprintBytes else { continue }
            footprints[bundle, default: 0] += bytes
        }
        var rows: [AppCandidate] = []
        let read = {
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            for app in NSWorkspace.shared.runningApplications where !app.isTerminated {
                let pid = app.processIdentifier
                let identity = NativeProcessReader.identity(pid)?.0
                let path = app.bundleURL?.path
                rows.append(AppCandidate(pid: pid, bundleID: app.bundleIdentifier, name: app.localizedName ?? app.bundleIdentifier ?? "pid \(pid)",
                    bundlePath: path, activation: app.activationPolicy == .regular ? "regular" : app.activationPolicy == .accessory ? "accessory" : "prohibited",
                    userID: identity?.userID ?? UInt32.max, executableName: app.executableURL?.lastPathComponent, launchedAt: app.launchDate,
                    lastForegroundAt: activity.last(pid, launchedAt: app.launchDate), frontmost: pid == front,
                    footprintBytes: path.flatMap { footprints[$0] }, token: identity?.token))
            }
        }
        if Thread.isMainThread { read() } else { DispatchQueue.main.sync(execute: read) }
        return rows
    }

    static func plan(policy: CarePolicy, automatic: Bool = false, activity: AppActivity = AppActivity(), only: [String] = []) -> AppClosurePlan {
        let observations = NativeProcessReader.scan().observations
        return AppClosurePlanner.plan(candidates(observations, activity: activity), rules: policy.protection,
                                      agentBundles: AgentProcesses.protectedBundles(AgentProcesses.nodes(observations)), userID: getuid(),
                                      automatic: automatic ? (policy.idleMinutes, Date()) : nil, only: only)
    }

    /// NSRunningApplication.terminate() only: the same request as the app's own Quit. Each target is re-read first
    /// (same pid, start time, owner and bundle id; never a locked protected id). All requests go out, then one shared
    /// wait. Still running at the deadline means the app is holding a prompt, almost always "save changes?"; a wait
    /// ended early by `shouldStop` proves nothing of the kind, so those are `interrupted`.
    static func close(_ targets: [AppDecision], wait: Double = waitSeconds, shouldStop: () -> Bool = { false }) -> [AppDecision] {
        var results = targets
        var pending: [Int: (app: NSRunningApplication, identity: ProcessIdentity)] = [:]
        for (index, target) in targets.enumerated() {
            if shouldStop() { results[index].result = "not_attempted"; continue }
            guard !AppProtection.locked(bundleID: target.bundleID), target.bundleID.lowercased() != AppIdentity.bundleID,
                  let app = NSRunningApplication(processIdentifier: target.pid), !app.isTerminated, app.bundleIdentifier == target.bundleID,
                  let identity = NativeProcessReader.identity(target.pid)?.0, identity.userID == getuid(), identity.token == target.token else {
                results[index].result = "identity_changed"; continue
            }
            var accepted = false
            if Thread.isMainThread { accepted = app.terminate() } else { DispatchQueue.main.sync { accepted = app.terminate() } }
            if accepted { pending[index] = (app, identity) } else { results[index].result = "refused" }
        }
        func settle() {
            for (index, entry) in pending {
                let live = NativeProcessReader.identity(entry.identity.pid)?.0
                let gone = live.map { $0 != entry.identity } ?? (entry.app.isTerminated || (kill(entry.identity.pid, 0) != 0 && errno == ESRCH))
                if gone { results[index].result = "closed"; pending[index] = nil }
            }
        }
        let endedEarly = ResourceActions.wait(wait) { settle(); return pending.isEmpty || shouldStop() }
        for index in pending.keys { results[index].result = endedEarly ? "interrupted" : "pending_save" }
        return results
    }
}

final class AutomaticCareController {
    private let store = CareStore()
    private let queue = DispatchQueue(label: "cyou.tianli.litegauge.care", qos: .utility)
    private var schedule = CareSchedule()
    private var budgetSchedule = BudgetSchedule()
    private var budgetBytes: UInt64?
    var budgetOn: Bool { budgetBytes != nil }
    private var cancel = StopFlag()
    private var activity = AppActivity()
    private var workspaceObservers: [NSObjectProtocol] = []
    private var observer: NSObjectProtocol?
    private var generation = 0
    private var busy = false
    var isHandling: Bool { busy }
    private(set) var enabled = false
    private(set) var status = String(localized: "自动处理未开启")
    /// What the status line says while nothing is being handled.
    private var idleStatus = String(localized: "自动处理未开启")
    /// The policy the current schedule and any run in progress were started under; nil = unreadable.
    private var applied: CarePolicy?
    var changed: ((String) -> Void)?
    var finished: (() -> Void)?

    func start() {
        // Nothing is known about use before this App started, so the idle window starts now, as after sleep or lock.
        activity.presentSince = Date()
        trackForeground()
        reload()
        observer = DistributedNotificationCenter.default().addObserver(forName: CareStore.policyChanged, object: nil, queue: .main) { [weak self] _ in self?.reload() }
    }
    private func reload() {
        let stored = Result { try store.policy() }
        // Every setting posts the same notification; a display switch must not cancel a run in progress.
        if busy, let applied, let next = try? stored.get(), next.withoutDisplaySwitches == applied.withoutDisplaySwitches {
            changed?(status); return
        }
        generation += 1; schedule.reset(); budgetSchedule.reset(); cancel.set()
        applied = try? stored.get()
        do {
            let policy = try stored.get()
            enabled = policy.enabled; budgetBytes = policy.memoryBudgetBytes
            idleStatus = (budgetBytes.map { String(localized: "预算 \(MemoryBudget.label($0)) · 超过后") + (policy.closesAppsAutomatically ? String(localized: "关闭闲置应用并回收") : String(localized: "只回收，不关应用")) } ?? String(localized: "超预算自动处理已关闭"))
                + (enabled ? String(localized: " · 异常恢复已开启") : "")
        } catch { enabled = false; budgetBytes = nil; idleStatus = String(localized: "策略不可读，自动处理已关闭") }
        showIdle()
    }
    private func showIdle() { status = idleStatus; changed?(status) }
    /// Sleep, lock and quit: stop scheduling and end a reclaim in progress (its pressure tool is ended within a second).
    func suspend() { generation += 1; schedule.reset(); budgetSchedule.reset(); cancel.set() }
    /// Back from sleep or lock: time away does not make apps idle, so the idle window starts again from now.
    func resumed() { activity.presentSince = Date() }

    /// Records when each app was last frontmost (activated or deactivated); an app never frontmost since this App
    /// started falls back to its own launch time or this App's start, whichever is later.
    private func trackForeground() {
        let center = NSWorkspace.shared.notificationCenter
        func pid(_ note: Notification) -> Int32? {
            (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
        }
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                if let pid = pid(note) { self?.activity.lastForeground[pid] = Date() }
            })
        }
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            if let pid = pid(note) { self?.activity.lastForeground[pid] = nil }
        })
        if let front = NSWorkspace.shared.frontmostApplication { activity.lastForeground[front.processIdentifier] = Date() }
    }

    /// Memory budget guard. The journal decides (it also sees reclaims run from the command line); the in-memory
    /// schedule only keeps the 2-second sampler from re-reading it.
    private func relieveBudget() {
        busy = true
        let ticket = generation, flag = StopFlag()
        cancel = flag
        var seen = activity
        // The app in front right now is in use, however long ago it was activated.
        if let front = NSWorkspace.shared.frontmostApplication { seen.lastForeground[front.processIdentifier] = Date() }
        queue.async { [weak self] in
            guard let self else { return }
            var wait: TimeInterval, text: String?
            do {
                let now = Date(), journal = try self.store.journal()
                switch MemoryBudget.decision(usedBytes: MetricsSampler().sample().memory?.usedBytes,
                                             budgetBytes: try self.store.policy().memoryBudgetBytes,
                                             lastReclaimAt: journal.lastReclaimAt, backoffUntil: journal.reclaimBackoffUntil, now: now) {
                case .reclaim:
                    let closes = try self.store.policy().closesAppsAutomatically
                    DispatchQueue.main.async {
                        guard self.generation == ticket else { return }
                        self.status = closes ? String(localized: "已用内存达到预算，正在关闭闲置应用并回收…") : String(localized: "已用内存达到预算，正在回收…"); self.changed?(self.status)
                    }
                    let lease = try CareLease(directory: self.store.directory)
                    let result = try withExtendedLifetime(lease) {
                        try CareRuntime.reclaim(CareRuntime.ReclaimOptions(trigger: "budget", keepApps: !closes, automatic: true, activity: seen),
                                                store: self.store, leaseOwned: true, shouldStop: { flag.isSet })
                    }
                    text = result.headline
                    wait = result.nextAutomaticWait
                case .cooling(let until), .backoff(let until): wait = max(10, until.timeIntervalSince(now))
                case .off, .unreadable, .under: wait = 10
                }
            } catch {
                wait = 60
                text = String(localized: "内存回收暂缓：\((error as? ResourceActionError)?.message ?? error.localizedDescription)")
            }
            DispatchQueue.main.async {
                self.busy = false
                // Cancelled by a policy change, lock or quit: that already reset the schedule, and the result is not shown.
                if self.generation == ticket { self.budgetSchedule.wait(until: ProcessInfo.processInfo.systemUptime + wait) }
                self.finished?()
                guard self.generation == ticket else { self.showIdle(); return }
                guard let text else { return }
                self.status = text; self.changed?(self.status)
            }
        }
    }
    func sample(_ snapshot: MetricsSnapshot) {
        guard !busy else { return }
        if budgetSchedule.due(usedBytes: snapshot.memory?.usedBytes, budgetBytes: budgetBytes,
                              uptime: ProcessInfo.processInfo.systemUptime) { relieveBudget(); return }
        guard schedule.due(snapshot.memory?.pressureLevel ?? .unknown, enabled: enabled,
                           uptime: ProcessInfo.processInfo.systemUptime) else { return }
        busy = true; status = String(localized: "正在自动检查并安排处理"); changed?(status)
        let ticket = generation
        queue.async { [weak self] in
            guard let self else { return }
            let result: Result<CareRunResult, Error> = Result {
                try CareRuntime.run(batch: false, dryRun: false) {
                    var valid = false
                    DispatchQueue.main.sync { valid = self.enabled && self.generation == ticket }
                    return valid
                }
            }
            DispatchQueue.main.async {
                self.busy = false
                self.finished?()
                guard self.generation == ticket else { self.showIdle(); return }
                switch result {
                case .success(let value): self.status = value.message
                case .failure(let error): self.status = String(localized: "自动处理暂缓：\((error as? ResourceActionError)?.message ?? error.localizedDescription)")
                }
                self.changed?(self.status)
            }
        }
    }
    deinit {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
    }
}
