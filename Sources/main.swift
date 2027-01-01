import AppKit

// Entry point for both the menu-bar App and the `litegauge` command line. Parsing, help and readings live in
// CLI.swift / Metrics.swift; this file only dispatches and adds the AppKit-backed `app` commands.

/// `--json` result of a command: printed as encoded when it succeeded; a failed one also carries the shared
/// `error` object next to the keys it always had.
func writeResult<T: Encodable>(_ value: T, ok: Bool, code: String, message: String) throws {
    let text = try CLIOutput.json(value, pretty: true)
    CLIOutput.write(ok ? text : CLIFailure.annotate(text, code: code, message: message))
}

func bundleInfo(_ url: URL?) -> (version: String?, build: String?) {
    guard let url, let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")) else { return (nil, nil) }
    return (info["CFBundleShortVersionString"] as? String, info["CFBundleVersion"] as? String)
}

func resolved(_ url: URL?) -> String? { url?.resolvingSymlinksInPath().standardizedFileURL.path }

/// The .app containing this executable. Called through the ~/.local/bin symlink, Bundle.main points at the
/// symlink's directory instead, so resolve the executable and walk up Contents/MacOS.
let hostBundleURL: URL? = {
    guard let exe = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return nil }
    let app = exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return app.pathExtension == "app" ? app : nil
}()

func describe(_ app: NSRunningApplication) -> [String: Any] {
    let (appVersion, build) = bundleInfo(app.bundleURL)
    let launched = app.launchDate.map { ISO8601DateFormatter().string(from: $0) }
    return ["pid": Int(app.processIdentifier), "bundlePath": resolved(app.bundleURL) ?? NSNull(),
            "executablePath": resolved(app.executableURL) ?? NSNull(), "version": appVersion ?? NSNull(),
            "build": build ?? NSNull(), "launchedAt": launched ?? NSNull(),
            "sameBundleAsCLI": resolved(app.bundleURL) == resolved(hostBundleURL)]
}

func instanceLine(_ info: [String: Any]) -> String {
    let path = info["bundlePath"] as? String ?? "?", v = info["version"] as? String ?? "?", b = info["build"] as? String ?? "?"
    return "pid \(info["pid"] ?? "?") · \(path) · \(v) (\(b))"
}

/// Version and build of the running executable, both from its bundle's Info.plist so they never mix sources;
/// the `version` constant is only the fallback outside a bundle (a core test pins it to Info.plist).
func cliVersion() -> (version: String, build: String?) {
    let info = bundleInfo(hostBundleURL)
    return (info.version ?? version, info.build)
}

func appStatus(json: Bool) {
    let instances = RunningInstances.menuBar().map(describe)
    let current = cliVersion()
    let cli: [String: Any] = ["bundlePath": resolved(hostBundleURL) ?? NSNull(),
                              "executablePath": resolved(Bundle.main.executableURL) ?? NSNull(),
                              "version": current.version, "build": current.build ?? NSNull()]
    if json {
        writeJSONObject(["ok": true, "bundleId": AppIdentity.bundleID, "running": !instances.isEmpty,
                         "instances": instances, "cli": cli])
        return
    }
    var lines = instances.isEmpty ? ["菜单栏实例：未运行"] : instances.map { String(localized: "菜单栏实例运行中：") + instanceLine($0) }
    lines.append(String(localized: "命令行所在：\(cli["bundlePath"] as? String ?? "?") · \(current.version) (\(current.build ?? "?"))"))
    CLIOutput.write(lines.joined(separator: "\n") + "\n")
}

/// Same outcome as the menu's ⌘Q: the menu-bar instance ends and its status item disappears. SIGTERM is the
/// path the 0.1.1 upgrade used; the App has no unsaved state (applicationWillTerminate only stops timers).
/// With `pid`, only that menu-bar instance is a target, so a test instance can be quit without touching another.
func appQuit(json: Bool, dryRun: Bool, pid: Int32?) -> Int32 {
    let running = RunningInstances.menuBar()
    let targets = pid.map { wanted in running.filter { $0.processIdentifier == wanted } } ?? running
    let described = targets.map(describe)
    var still: [pid_t] = []
    var signalErrors: [String] = []
    if !dryRun { (still, signalErrors) = CLIProcess.terminate(targets.map(\.processIdentifier)) }
    let ok = still.isEmpty && signalErrors.isEmpty
    if json {
        var object: [String: Any] = ["ok": ok, "dryRun": dryRun, "bundleId": AppIdentity.bundleID, "pid": pid.map { Int($0) } ?? NSNull(),
                                     "targets": described, "stillRunning": still.map { Int($0) }, "errors": signalErrors]
        if !ok {
            object["error"] = ["code": "still_running", "message": String(localized: "未能在 5 秒内退出：pid \(still.map(String.init).joined(separator: ", "))")
                               + signalErrors.map { "；" + $0 }.joined()]
        }
        writeJSONObject(object)
    } else if targets.isEmpty {
        CLIOutput.write(pid.map { String(localized: "pid \($0) 不是运行中的菜单栏实例，无需退出。\n") } ?? String(localized: "菜单栏实例未运行，无需退出。\n"))
    } else if dryRun {
        CLIOutput.write((["将退出："] + described.map(instanceLine)).joined(separator: "\n  ") + "\n")
    } else if ok {
        CLIOutput.write((["已退出："] + described.map(instanceLine)).joined(separator: "\n  ") + "\n")
    } else {
        CLIOutput.write(String(localized: "未能在 5 秒内退出：pid \(still.map(String.init).joined(separator: ", "))\n")
                        + signalErrors.map { $0 + "\n" }.joined(), to: .standardError)
    }
    return ok ? 0 : 1
}

let command: CLICommand
/// System arguments (`-AppleLanguages (en)`, `-AppleLocale en_US`) pick the UI language for a run, as for any Mac app;
/// they are not LiteGauge's own and are left out before parsing.
let cliArguments = CLI.withoutSystemArguments(Array(CommandLine.arguments.dropFirst()))
/// Offscreen self-tests and snapshots check Chinese wording: without an explicit language they run again in Chinese.
if let mode = cliArguments.first, ["--ui-self-test", "--snapshot", "--lifecycle-self-test", "--product-basics-self-test"].contains(mode),
   !CommandLine.arguments.contains("-AppleLanguages"), let exe = CommandLine.arguments.first {
    let argv = ([exe] + Array(CommandLine.arguments.dropFirst()) + ["-AppleLanguages", "(zh-Hans)"]).map { strdup($0) } + [nil]
    execv(Bundle.main.executablePath ?? exe, argv)
}
/// 精简 keeps its last scan for the window, in the app's own language; the guide's "seen" is the app's own preference. Through the ~/.local/bin link the system does not know
/// which app this is, nor its language setting, so the command starts again from the real path.
if ["slim", "guide"].contains(cliArguments.first), let linked = Bundle.main.executablePath, let real = resolved(Bundle.main.executableURL), real != linked, hostBundleURL != nil {
    execv(real, ([real] + Array(CommandLine.arguments.dropFirst())).map { strdup($0) } + [nil])
}
switch CLI.parse(cliArguments, invokedAs: CommandLine.arguments.first ?? "") {
case .success(let parsed): command = parsed
case .failure(let error):
    // The reason always goes to stderr; with --json the same reason is also a JSON object on stdout.
    if CLI.wantsJSON(cliArguments) { writeJSONObject(CLIFailure.object(code: "usage", message: error.message)) }
    fail(String(localized: "\(error.message)；用 --help 查看用法。"), code: 2)
}

switch command {
case .help:
    CLIOutput.write(CLI.help(ProductLifecycle.help) + "\n")
case .usage:
    fail(CLI.usageText, code: 2)
case .version(let json):
    let current = cliVersion()
    if json {
        writeJSONObject(["ok": true, "name": "LiteGauge", "version": current.version, "build": current.build ?? NSNull()])
    } else {
        CLIOutput.write("LiteGauge \(current.version)\n")
    }
case .status(let json):
    let snapshot = CLISampling.freshSnapshot()
    if json {
        try writeResult(snapshot, ok: snapshot.ok, code: "sample_failed", message: snapshot.errors.joined(separator: "；"))
    } else {
        CLIOutput.write(CLIOutput.statusLines(snapshot).joined(separator: "\n") + "\n")
        if !snapshot.ok { CLIOutput.write(snapshot.errors.joined(separator: "\n") + "\n", to: .standardError) }
    }
    exit(snapshot.ok ? 0 : 1)
case .shortcuts(let action, let value, let json):
    exit(ShortcutCommand.run(action: action, value: value, json: json))
case .data(let action, let json):
    let outcomes = action == "refresh" ? HotData.refresh() : []
    let files = HotData.status()
    let rejected = outcomes.filter { $0.result == "rejected" }.map(\.name)
    if json {
        var object: [String: Any] = ["ok": rejected.isEmpty, "feed": HotData.feedDirectory.path, "support": HotData.supportDirectory.path, "files": files]
        if action == "refresh" { object["refresh"] = outcomes.map { ["name": $0.name, "result": $0.result] } }
        writeJSONObject(object)
    } else {
        var lines = files.map { "\($0["name"] as? String ?? "") · " + (($0["source"] as? String) == "support" ? String(localized: "本地新数据") : ($0["source"] as? String) == "bundled" ? String(localized: "随包") : String(localized: "缺失")) }
        if action == "refresh" { lines += outcomes.filter { $0.result != "absent" }.map { "\($0.name)：" + ["updated": String(localized: "已换上"), "unchanged": String(localized: "没变"), "rejected": String(localized: "校验不过，保留上一份")][$0.result, default: $0.result] } }
        if action == "refresh", outcomes.allSatisfy({ $0.result == "absent" }) { lines.append(String(localized: "私有渠道没有发布新数据")) }
        CLIOutput.write(lines.joined(separator: "\n") + "\n")
    }
    exit(rejected.isEmpty ? 0 : 1)
case .resources(let json):
    let pair = PairResources(local: CLISampling.freshSnapshot(), mini: MiniResources.read(host: MacRole.peer))
    if json { try writeResult(pair, ok: pair.ok, code: pair.problem.code, message: pair.problem.message) }
    else { CLIOutput.write((pair.air.lines(name: "Air") + pair.mini.lines(name: "Mini")).joined(separator: "\n") + "\n") }
    exit(pair.ok ? 0 : 1)
case .link(let action, let json):
    do {
        let store = CareStore()
        if action != "status" {
            try store.setLinkSpeedsEnabled(action == "on")
            let enabled = try store.policy().monitorsLinkSpeeds
            if json { writeJSONObject(["ok": true, "enabled": enabled, "state": enabled ? "enabled" : "paused"]) }
            else { CLIOutput.write(String(localized: "两机速度监测已") + (enabled ? String(localized: "开启") : String(localized: "关闭")) + "\n") }
            exit(0)
        }
        var reading = PairLinkReading(state: "paused")
        if try store.policy().monitorsLinkSpeeds {
            let sampler = PairLinkSampler(), first = sampler.sample()
            if first.state == "warming" { Thread.sleep(forTimeInterval: 1); reading = sampler.sample() }
            else { reading = first }
        }
        if json { try writeResult(reading, ok: reading.ok || reading.state == "paused", code: "link_" + reading.state, message: reading.note) }
        else { CLIOutput.write(reading.lines.joined(separator: "\n") + "\n") }
        exit(reading.ok || reading.state == "paused" ? 0 : 1)
    } catch { fail(String(localized: "速度设置或统计读取失败"), code: 1) }
case .menubar(let item, let on, let json):
    do {
        let store = CareStore()
        if item == "clock" { try store.setMenuBarClock(on) }
        if item == "air" { try store.setMenuBarAir(on) }
        if item == "mini" { try store.setMenuBarMini(on) }
        if item == "power" { try store.setMenuBarPower(on) }
        if item == "dock" { try store.setDockIcon(on) }
        let policy = try store.policy()
        if json { writeJSONObject(["ok": true, "clock": policy.showsMenuBarClock, "air": policy.showsMenuBarAir, "mini": policy.showsMenuBarMini, "power": policy.showsMenuBarPower, "dock": policy.showsDockIcon]) }
        else { CLIOutput.write(String(localized: "菜单栏：东八区时间") + (policy.showsMenuBarClock ? String(localized: "显示") : String(localized: "隐藏"))
                               + "，Air " + (policy.showsMenuBarAir ? String(localized: "显示") : String(localized: "隐藏"))
                               + "，Mini " + (policy.showsMenuBarMini ? String(localized: "显示") : String(localized: "隐藏"))
                               + String(localized: "，供电电压") + (policy.showsMenuBarPower ? String(localized: "显示") : String(localized: "隐藏"))
                               + String(localized: "；程序坞") + (policy.showsDockIcon ? String(localized: "显示") : String(localized: "隐藏")) + "\n") }
        exit(0)
    } catch { fail(String(localized: "菜单栏设置读写失败"), code: 1) }
case .power(let json):
    let diagnosis = PowerDiagnostics.read()
    if json { try writeResult(diagnosis, ok: true, code: "power", message: diagnosis.verdict) }
    else { CLIOutput.write(diagnosis.lines(limit: 30).joined(separator: "\n") + "\n") }
    exit(0)
case .sessions(let json, let open, let dryRun):
    if open {
        var finished = false, succeeded = false
        SessionNavigation.open(dryRun: dryRun) { ok, key in
            let words = SessionSummaryWords.load()
            if json { writeJSONObject(["ok": ok, "state": key, "dryRun": dryRun, "url": SessionNavigation.url.absoluteString, "message": words[key]]) }
            else { CLIOutput.write(words[key] + "\n", to: ok ? .standardOutput : .standardError) }
            succeeded = ok; finished = true
        }
        let deadline = Date().addingTimeInterval(5)
        while !finished && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        if !finished {
            let message = String(localized: "Cadence 跳转请求未在 5 秒内返回；目标页面状态未知")
            if json { writeJSONObject(CLIFailure.object(code: "open_timeout", message: message)) }
            else { CLIOutput.write(message + "\n", to: .standardError) }
        }
        exit(succeeded ? 0 : 1)
    }
    let summary = PairSessionSummary(SessionSummary.read())
    if json { try writeResult(summary, ok: summary.ok, code: "sessions_partial", message: summary.lines.joined(separator: "；")) }
    else { CLIOutput.write(summary.lines.joined(separator: "\n") + "\n") }
    exit(summary.ok ? 0 : 1)
case .diagnose(let json, let sort, let limit):
    let result = ResourceDiagnostics.collect()
    let groups = Array(result.sorted(sort).prefix(limit))
    let recommendations = try? CareRuntime.preview(result)
    if json {
        // Preserve complete coverage metadata while returning only the requested ranking.
        var object = (try JSONSerialization.jsonObject(with: Data(CLIOutput.json(result, pretty: false).utf8))) as! [String: Any]
        object["groups"] = try JSONSerialization.jsonObject(with: Data(CLIOutput.json(groups, pretty: false).utf8))
        object["sort"] = sort.rawValue
        if limit == Int.max { object["limit"] = "all" } else { object["limit"] = limit }
        object["totalGroupCount"] = result.groups.count
        object["returnedGroupCount"] = groups.count
        object["truncated"] = groups.count < result.groups.count
        if let recommendations { object["recommendations"] = try JSONSerialization.jsonObject(with: Data(CLIOutput.json(recommendations, pretty: false).utf8)) }
        if !result.ok { object["error"] = ["code": "sample_failed", "message": result.errors.isEmpty ? String(localized: "没有读到任何进程分组") : result.errors.joined(separator: "；")] }
        writeJSONObject(object)
    } else {
        var lines = CLIOutput.statusLines(result.system)
        lines.append(String(localized: "应用 / 进程\t内存计账\tCPU（100%=单核）\t进程数"))
        lines += groups.map { "\($0.name)\t\(DiagnosticFormat.memory($0))\t\(DiagnosticFormat.cpu($0))\t\($0.processes.count)" }
        lines += result.advice
        lines += recommendations?.lines ?? ["操作策略不可读，自动处理已暂停。"]
        lines.append(String(localized: "身份不可读 \(result.unreadableIdentityCount) 个 · \(result.memoryAccounting)"))
        CLIOutput.write(lines.joined(separator: "\n") + "\n")
    }
    exit(result.ok ? 0 : 1)
case .processAction(let json, let dryRun, let action, let pid, let token):
    // A restart stops something first: SIGINT/SIGTERM/SIGHUP only set a flag, so it is always started again before exit 1.
    let (flag, sources) = dryRun || action != "restart" ? (StopFlag(), []) : CLISampling.flagOnSignals()
    let result = ResourceActions.perform(pid: pid, token: token, action: action, dryRun: dryRun, shouldStop: { flag.isSet })
    withExtendedLifetime(sources) {}
    if json { try writeResult(result, ok: result.ok, code: result.status, message: result.message) }
    else { CLIOutput.write(result.message + "\n", to: result.ok ? .standardOutput : .standardError) }
    exit(result.ok ? 0 : 1)
case .care(let operation, let json, let dryRun):
    do {
        let store = CareStore()
        switch operation {
        case "retain-browsers":
            try store.retainBrowsers()
            if json { CLIOutput.write(try CLIOutput.json(store.policy(), pretty: true)) }
            else { CLIOutput.write(String(localized: "已记录。浏览器自 0.5.1 起按普通应用处理（care reclaim / 内存预算），此开关不再影响行为。\n")) }
        case "browsers":
            try store.allowBrowsers()
            if json { CLIOutput.write(try CLIOutput.json(store.policy(), pretty: true)) }
            else { CLIOutput.write(String(localized: "已记录。浏览器自 0.5.1 起按普通应用处理（care reclaim / 内存预算），不再需要单独许可。\n")) }
        case "enable", "disable":
            try store.setEnabled(operation == "enable")
            let policy = try store.policy()
            if json { CLIOutput.write(try CLIOutput.json(policy, pretty: true)) }
            else { CLIOutput.write(policy.enabled ? String(localized: "已开启异常恢复：压力偏高时重连 Shadowrocket 隧道、重启 OrbStack 虚拟机后台。关闭应用由 care reclaim / 内存预算负责。\n") : String(localized: "已暂停 Shadowrocket / OrbStack 的异常恢复。\n")) }
        case "status":
            // The readback for every setting: what the menu's status line and the settings window show, plus whether
            // the resident App or another command is handling something right now (read from the lease holder's note).
            let holder = CareLease.holder(directory: store.directory)
            if json {
                let current = cliVersion()
                writeJSONObject(["ok": true, "version": current.version, "build": current.build ?? NSNull(),
                                 "menuBarAppRunning": !RunningInstances.menuBar().isEmpty,
                                 "inProgress": holder != nil, "inProgressPid": holder.map { Int($0) } ?? NSNull(),
                                 "policy": try JSONSerialization.jsonObject(with: Data(CLIOutput.json(store.policy(), pretty: false).utf8)),
                                 "history": try JSONSerialization.jsonObject(with: Data(CLIOutput.json(store.journal(), pretty: false).utf8))])
            } else {
                let policy = try store.policy()
                let budget = policy.memoryBudgetBytes.map { String(localized: "内存预算 \(MemoryBudget.text($0))，空闲阈值 \(AppClosurePlanner.minutes(policy.idleMinutes)) 分钟") } ?? String(localized: "超预算自动处理已关闭")
                CLIOutput.write(String(localized: "异常恢复\(policy.enabled ? "已开启" : "未开启") · \(budget)\n\(try store.journal().summary)\n")
                                + (holder.map { String(localized: "正在处理中（pid \($0)）。\n") } ?? ""))
            }
        case "plan":
            let report = try CareRuntime.preview(ResourceDiagnostics.collect())
            if json { CLIOutput.write(try CLIOutput.json(report, pretty: true)) }
            else { CLIOutput.write(report.lines.joined(separator: "\n") + "\n") }
        default:
            let (flag, sources) = dryRun ? (StopFlag(), []) : CLISampling.flagOnSignals()
            let result = try CareRuntime.run(batch: true, dryRun: dryRun, shouldContinue: { !flag.isSet })
            withExtendedLifetime(sources) {}
            if json { try writeResult(result, ok: result.ok, code: result.status, message: result.message) }
            else { CLIOutput.write(result.report.lines.joined(separator: "\n") + "\n" + result.message + "\n") }
            exit(result.ok ? 0 : 1)
        }
    } catch {
        let message = (error as? ResourceActionError)?.message ?? error.localizedDescription
        if json { writeJSONObject(CLIFailure.object(code: "failed", message: message, extra: ["message": message])) } else { CLIOutput.write(message + "\n", to: .standardError) }
        exit(1)
    }
case .careReclaim(let json, let dryRun, let keepApps, let keepBackground, let only):
    do {
        // SIGINT/SIGTERM/SIGHUP only set a flag: the reclaim ends its pressure tool, records the result, then exits 1.
        let (flag, sources) = dryRun ? (StopFlag(), []) : CLISampling.flagOnSignals()
        let options = CareRuntime.ReclaimOptions(dryRun: dryRun, trigger: "cli", keepApps: keepApps, keepBackground: keepBackground, only: only)
        let result = try CareRuntime.reclaim(options, shouldStop: { flag.isSet }, progress: { if !json { CLIOutput.write($0 + "\n") } })
        withExtendedLifetime(sources) {}
        if json { try writeResult(result, ok: result.ok, code: result.status, message: result.message) }
        else {
            func size(_ app: AppDecision) -> String { app.footprintBytes.map { String(format: "%.0f MiB", Double($0) / 1_048_576) } ?? "—" }
            var lines = [result.message]
            if dryRun {
                if !result.apps.isEmpty { lines.append(String(localized: "将关闭：")); lines += result.apps.map { "  \($0.name) · \($0.bundleID) · \(size($0))" } }
                let kept = result.protectedApps.filter { $0.reason != "system" }
                if !kept.isEmpty { lines.append(String(localized: "受保护：")); lines += kept.map { "  \($0.name) · \($0.bundleID) · \($0.detail)" } }
                let system = result.protectedApps.count - kept.count
                if system > 0 { lines.append(String(localized: "  另有系统界面进程 \(system) 个，永不处理。")) }
                if !result.retainedApps.isEmpty { lines.append(String(localized: "本次保留：")); lines += result.retainedApps.map { "  \($0.name) · \($0.bundleID) · \($0.detail)" } }
                if !result.processes.isEmpty { lines.append(String(localized: "将结束的空闲系统后台：") + result.processes.prefix(8).map(\.name).joined(separator: "、") + (result.processes.count > 8 ? String(localized: " 等 \(result.processes.count) 个") : "")) }
            }
            CLIOutput.write(lines.joined(separator: "\n") + "\n", to: result.ok ? .standardOutput : .standardError)
        }
        exit(result.ok ? 0 : 1)
    } catch {
        let message = (error as? ResourceActionError)?.message ?? error.localizedDescription
        if json { writeJSONObject(CLIFailure.object(code: "refused", message: message, extra: ["status": "refused", "message": message])) } else { CLIOutput.write(message + "\n", to: .standardError) }
        exit(1)
    }
case .careBudget(let action, let value, let json):
    do {
        let store = CareStore()
        if action == "set", let value { try store.setBudget(MemoryBudget.bytes(gib: value)) }
        if action == "idle", let value { try store.setIdleMinutes(value) }
        if action == "off" { try store.setBudget(nil) }
        if action == "on" { try store.setBudgetEnabled(true) }
        if action == "close-apps" || action == "keep-apps" { try store.setBudgetClosesApps(action == "close-apps") }
        let policy = try store.policy(), journal = try store.journal()
        let budget = policy.memoryBudgetBytes
        let memory = MetricsSampler().sample().memory, now = Date()
        let decision = MemoryBudget.decision(usedBytes: memory?.usedBytes, budgetBytes: budget, lastReclaimAt: journal.lastReclaimAt,
                                             backoffUntil: journal.reclaimBackoffUntil, now: now)
        var state = "off", wait: Date?
        switch decision {
        case .off: state = "off"
        case .unreadable: state = "unreadable"
        case .under: state = "under"
        case .reclaim: state = "reclaim_due"
        case .cooling(let until): state = "cooling"; wait = until
        case .backoff(let until): state = "backoff"; wait = until
        }
        let resident = !RunningInstances.menuBar().isEmpty
        let idle = AppClosurePlanner.minutes(policy.idleMinutes)
        if json {
            let stamp = ISO8601DateFormatter()
            writeJSONObject(["ok": true, "budgetBytes": budget.map { NSNumber(value: $0) } ?? NSNull(),
                             "budgetGiB": budget.map { NSNumber(value: Double($0) / 1_073_741_824) } ?? NSNull(),
                             "idleMinutes": policy.idleMinutes, "closesApps": policy.closesAppsAutomatically,
                             "pausedBudgetGiB": policy.pausedBudgetBytes.map { NSNumber(value: Double($0) / 1_073_741_824) } ?? NSNull(),
                             "usedBytes": memory.map { NSNumber(value: $0.usedBytes) } ?? NSNull(),
                             "overBudget": budget.flatMap { limit in memory.map { $0.usedBytes >= limit } } ?? false,
                             "state": state, "nextAutomaticReclaimAfter": wait.map { stamp.string(from: $0) as Any } ?? NSNull(),
                             "lastReclaimAt": journal.lastReclaimAt.map { stamp.string(from: $0) as Any } ?? NSNull(),
                             "minimumIntervalSeconds": Int(MemoryBudget.minimumInterval), "backoffSeconds": Int(MemoryBudget.backoff(misses: journal.reclaimMisses ?? 1)),
                             "menuBarAppRunning": resident])
        } else if let budget {
            let clock = DateFormatter(); clock.dateFormat = "HH:mm"
            var lines = ["内存预算 \(MemoryBudget.text(budget))" + (memory.map { String(localized: " · 当前已用 \(MemoryBudget.text($0.usedBytes))") } ?? String(localized: " · 内存读数不可用"))]
            switch decision {
            case .reclaim: lines.append(String(localized: "已达到预算，菜单栏 App 将自动回收一次。"))
            case .cooling(let until): lines.append(String(localized: "已达到预算；距上次回收不足 \(Int(MemoryBudget.minimumInterval / 60)) 分钟，\(clock.string(from: until)) 后才会再次自动回收。"))
            case .backoff(let until): lines.append(String(localized: "已达到预算；上次回收后仍高于预算，\(clock.string(from: until)) 前不再自动回收。"))
            default: lines.append(String(localized: "未达到预算，不回收。"))
            }
            lines.append(policy.closesAppsAutomatically ? String(localized: "自动回收会关闭不在前台、且 \(idle) 分钟没到过前台的未受保护应用") + (policy.idleMinutes == 0 ? String(localized: "（只保留前台应用）") : "") + String(localized: "；保护名单见 care protect list。不想自动关应用：care budget keep-apps。")
                : String(localized: "自动回收不关闭应用，只清理空闲系统后台并做一次受控回收（care budget close-apps 恢复关闭闲置应用）。"))
            lines.append(resident ? String(localized: "由运行中的菜单栏 App 执行。") : String(localized: "菜单栏 App 未运行：预算只在它运行时生效。"))
            CLIOutput.write(lines.joined(separator: "\n") + "\n")
        } else {
            CLIOutput.write(String(localized: "超预算自动处理已关闭") + (policy.pausedBudgetBytes.map { String(localized: "（上次预算 \(MemoryBudget.label($0))，care budget on 恢复）") } ?? String(localized: "（默认）"))
                + String(localized: "。litegauge care budget set <GiB> 开启；空闲阈值 \(idle) 分钟，自动处理时\(policy.closesAppsAutomatically ? "关闭闲置应用" : "不关闭应用")。\n"))
        }
    } catch {
        let message = (error as? ResourceActionError)?.message ?? error.localizedDescription
        if json { writeJSONObject(CLIFailure.object(code: "failed", message: message, extra: ["message": message])) } else { CLIOutput.write(message + "\n", to: .standardError) }
        exit(1)
    }
case .slim(let action, let ids, let tab, let choice, let json, let dryRun):
    exit(SlimCommand.run(action: action, ids: ids, tab: tab, choice: choice, json: json, dryRun: dryRun))
case .careReopen(let ids, let json):
    let outcome = AppReopener.reopen(ids)
    let ok = outcome.missing.isEmpty && outcome.failed.isEmpty
    if json {
        writeJSONObject(["ok": ok, "opened": outcome.opened, "notInstalled": outcome.missing,
                         "failed": outcome.failed.map { ["bundleId": $0.id, "message": $0.message] }])
    } else { CLIOutput.write(outcome.text + "\n") }
    exit(ok ? 0 : 1)
case .careProtect(let action, let pattern, let json):
    do {
        let store = CareStore()
        var note = ""
        if action == "add", let pattern {
            switch try store.changeProtection({ try $0.add(pattern) }) {
            case .restoredBuiltin: note = String(localized: "已恢复内置保护：\(pattern)。\n")
            case .alreadyProtected(let how): note = String(localized: "\(pattern) 已受保护（\(how)），未改动。\n")
            default: note = String(localized: "已加入保护名单：\(pattern)。\n")
            }
        }
        if action == "remove", let pattern {
            switch try store.changeProtection({ try $0.remove(pattern) }) {
            case .removedBuiltin(let rule): note = String(localized: "已移除内置保护 \(rule)：匹配的应用今后可被关闭。care protect reset 可恢复。\n")
            default: note = String(localized: "已移出保护名单：\(pattern)。\n")
            }
        }
        if action == "reset" { try store.resetProtection(); note = String(localized: "保护名单已恢复默认。\n") }
        let protection = try store.policy().protection
        let rules = protection.rules
        // What the dynamic rule protects right now: apps hosting (or started by) a running claude / codex command.
        let observations = NativeProcessReader.scan().observations
        let nodes = AgentProcesses.nodes(observations)
        let agentApps = AgentProcesses.protectedBundles(nodes).sorted()
        let agentCount = nodes.filter(AgentProcesses.isAgent).count
        if json {
            writeJSONObject(["ok": true,
                             "rules": try JSONSerialization.jsonObject(with: Data(CLIOutput.json(rules, pretty: false).utf8)),
                             "structural": AppProtection.structural,
                             "agentProcessCount": agentCount, "agentProtectedApps": agentApps])
        } else {
            var lines: [String] = []
            for rule in rules {
                let origin = rule.source == "user" ? String(localized: "用户添加") : String(localized: "内置 · \(rule.category)")
                let state = rule.removed ? String(localized: " · 已移除（不再保护）") : rule.source == "user" ? "" : rule.locked ? String(localized: " · 不可移除") : String(localized: " · 可移除")
                lines.append("  \(rule.pattern) · \(origin)\(state)")
            }
            lines += AppProtection.structural.map { "  " + $0 }
            lines.append(String(localized: "  当前有 \(agentCount) 个 claude / codex 相关进程，因此受保护的应用：\(agentApps.isEmpty ? "无" : agentApps.joined(separator: "、"))"))
            CLIOutput.write(note + String(localized: "保护名单（名单内的应用永不关闭）：\n") + lines.joined(separator: "\n") + "\n")
        }
    } catch {
        let message = (error as? ResourceActionError)?.message ?? error.localizedDescription
        if json { writeJSONObject(CLIFailure.object(code: "failed", message: message, extra: ["message": message])) } else { CLIOutput.write(message + "\n", to: .standardError) }
        exit(1)
    }
case .watch(let options):
    let (stop, sources) = CLISampling.stopOnSignals()
    let code = try CLISampling.watch(options, stop: stop) { CLIOutput.write($0) }
    withExtendedLifetime(sources) {}
    exit(code)
case .appStatus(let json):
    appStatus(json: json)
case .appQuit(let json, let dryRun, let pid):
    exit(appQuit(json: json, dryRun: dryRun, pid: pid))
case .lifecycle(let arguments):
    // config … | update check: the shared command layer, built from the same factory as the settings window.
    exit(ProductLifecycle.run(arguments))
case .guide(let arguments):
    AppGuide.content = FirstRun.guide
    exit(AppGuide.run(arguments, command: "litegauge"))
case .snapshot(let path):
    NSApplication.shared.setActivationPolicy(.prohibited)
    try renderSnapshot(to: path)
case .productBasicsSelfTest(let dir):
    _ = NSApplication.shared
    exit(ProductBasicsSelfTest.run(outDir: URL(fileURLWithPath: dir ?? NSTemporaryDirectory(), isDirectory: true)))
case .lifecycleSelfTest(let dir):
    NSApplication.shared.setActivationPolicy(.prohibited)
    let out = URL(fileURLWithPath: dir ?? NSTemporaryDirectory(), isDirectory: true)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    exit(ProductLifecycle.runSelfTest(outDir: out) ? 0 : 1)
case .uiSelfTest(let dir):
    NSApplication.shared.setActivationPolicy(.prohibited)
    let out = URL(fileURLWithPath: dir ?? NSTemporaryDirectory(), isDirectory: true)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    exit(AppDelegate(benchmark: nil).runUISelfTest(outDir: out) ? 0 : 1)
case .gui(let benchmark):
    let app = NSApplication.shared
    // The hidden cold-start measurement draws its first screen in memory: no status item, no window, never the resident instance.
    let measuring = LaneSignal.quiet
    app.setActivationPolicy(measuring ? .prohibited : .accessory)
    let delegate = AppDelegate(benchmark: benchmark, measuring: measuring)
    app.delegate = delegate
    // SIGTERM and SIGINT both take the normal quit path, which first ends a reclaim's pressure tool.
    let terminateSignals = [SIGTERM, SIGINT].map { number -> DispatchSourceSignal in
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler { delegate.requestQuit() }; source.resume()
        return source
    }
    app.run()
    terminateSignals.forEach { $0.cancel() }
    withExtendedLifetime(terminateSignals) {}
    withExtendedLifetime(delegate) {}
}
