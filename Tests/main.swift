import Foundation

var checks = 0
func check(_ ok: @autoclosure () -> Bool, _ message: String) {
    checks += 1
    if !ok() { fputs("FAIL: \(message)\n", stderr); exit(1) }
}
let initial = CPUTicks(user: 10, system: 10, idle: 80, nice: 0)
var state = SamplingState()
state.setPaused(true, reason: "lock")
state.setPaused(true, reason: "screen")
state.setPaused(false, reason: "screen")
check(!state.isRunning, "screen wake must not resume while locked")
state.setPaused(false, reason: "lock")
check(state.isRunning, "resume once all pause reasons clear")
check(CPUTicks(user: 20, system: 20, idle: 160, nice: 0).usage(since: initial) == 20, "CPU uses interval delta")
check(initial.usage(since: initial) == nil, "zero delta is unavailable, not NaN")
check(CPUTicks(user: 2, system: 0, idle: 2, nice: 0).usage(since: CPUTicks(user: UInt32.max, system: 0, idle: UInt32.max, nice: 0)) == 50, "CPU tick wraparound")
check(MetricMath.usedMemory(active: 20, inactive: 20, speculative: 5, wired: 10, compressed: 5, purgeable: 5, external: 20, pageSize: 4, total: 400) == 140, "reclaimable cache excluded")
check(MetricMath.usedMemory(active: 1, inactive: 0, speculative: 0, wired: 0, compressed: 0, purgeable: 10, external: 10, pageSize: 4, total: 400) == 0, "memory counters cannot underflow")
let sampler = MetricsSampler()
let first = sampler.sample()
check(first.cpuPercent == nil, "first CPU sample has no baseline")
Thread.sleep(forTimeInterval: 1)
let second = sampler.sample()
check(second.cpuPercent != nil && (0...100).contains(second.cpuPercent!), "live CPU valid")
check(second.memory != nil && second.memory!.usedBytes <= second.memory!.totalBytes, "live memory valid")
check(second.disk != nil && second.disk!.availableBytes <= second.disk!.totalBytes, "live APFS capacity valid")
check(first.disk?.sampledAt == second.disk?.sampledAt, "disk capacity cached between ticks")
let refreshed = sampler.sample(forceDisk: true)
check(refreshed.disk!.sampledAt > second.disk!.sampledAt, "manual refresh bypasses disk cache")
sampler.resetCPU()
check(sampler.sample().cpuPercent == nil, "wake resets CPU baseline")

// DC input (2026-12-13): 12 V main rail graded, laptop adapter input neutral; live SMC read where the Mac has DC input.
check([12.49, 12.0, 11.99, 11.5, 11.49, 20.0, 5.0].map { PowerInputThresholds.level(volts: $0) }
      == [.normal, .normal, .warning, .warning, .critical, nil, nil], "DC input levels")
check(PowerInputFormat.volts(PowerInputReading(volts: 12.486, amps: 2.5)) == "12.49V"
      && PowerInputFormat.watts(PowerInputReading(volts: 12.0, amps: 2.5)) == "30W"
      && PowerInputFormat.watts(PowerInputReading(volts: 12.0, amps: nil)) == "—W", "DC input format")
check(SMCPowerReader.key("VD0R") == 0x56443052, "SMC key packing")
if let live = SMCPowerReader()?.read() {
    check(live.volts > 1 && live.volts < 30 && (live.amps ?? 0) >= 0, "live DC input plausible")
    check(MetricsSampler().sample().power != nil, "sampler carries DC input")
}

// Power cuts (2026-12-13): a cut is a boot with no shutdown record before it; the cause comes from the power
// controller's codes (kernel now, the App's journal for earlier boots, PowerLog for a few more).
check(PowerCutCause.classify(reason: "por rst rst_in,reset_in_fall crash,crash0_in uv,por_warn uv,vddmain_uvlo por r") == .undervoltage
      && PowerCutCause.keyCode("por rst crash,crash0_in uv,vddmain_uvlo") == "vddmain_uvlo", "under-voltage codes")
check(PowerCutCause.classify(reason: "crash,crash0_in,rst") == .reset && PowerCutCause.classify(reason: nil) == .unknown
      && PowerCutCause.classify(reason: nil, panicReport: true) == .panic && PowerCutCause.classify(reason: "thermtrip") == .thermal,
      "other power-cut causes")
do {
    let t0 = Date(timeIntervalSince1970: 1_797_000_000)
    func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
    func key(_ date: Date, _ shift: Int = 0) -> String { String(Int(date.timeIntervalSince1970) + shift) }
    let log = [BootLogEntry(at: at(205), shutdown: false), BootLogEntry(at: at(0), shutdown: false),
               BootLogEntry(at: at(100), shutdown: false), BootLogEntry(at: at(100), shutdown: true),   // orderly restart
               BootLogEntry(at: at(200), shutdown: false)]                                            // cuts at 200 and 205
    var journal = PowerJournal()
    journal.reasons[key(at(200), -3)] = "crash,crash0_in,por,rst,uv,por_warn,uv,vddmain_uvlo"
    journal.tails[key(at(200))] = PowerTail(sessionBoot: Int(at(200).timeIntervalSince1970), lastSeenAt: at(204), lastVolts: 12.48,
                                            lastWatts: 25, minVolts: 12.47, peakWatts: 30, samples: 30)
    let diagnosis = PowerDiagnostics.build(now: at(210), log: log, journal: journal, currentBoot: Int(at(205).timeIntervalSince1970),
                                           currentReason: "por uv,vddmain_uvlo", powerLogReasons: [],
                                           loads: [LoadPoint(at: at(150), watts: 48), LoadPoint(at: at(199), watts: 8)], panics: [])
    check(diagnosis.events.map(\.bootAt) == [at(205), at(200)] && diagnosis.orderlyCount == 1 && diagnosis.last24h == 2,
          "power cuts are boots without a shutdown record")
    check(diagnosis.events.map { $0.reasonSource ?? "" } == ["kernel", "journal"] && diagnosis.dominant == .undervoltage
          && diagnosis.dominantCount == 2, "power-cut reason sources")
    check(diagnosis.events[0].tail?.lastVolts == 12.48 && diagnosis.events[0].shortlyAfterBoot && !diagnosis.events[1].shortlyAfterBoot
          && diagnosis.quickRepeatCount == 1, "black box of the ended session, quick repeat")
    check(diagnosis.events[1].loadBefore?.watts == 8 && diagnosis.peakSurvived?.watts == 48
          && diagnosis.loadNote?.hasPrefix("不是负载过重") == true, "load before the cut against the load that did not cut")
    let calm = PowerDiagnostics.build(now: at(60 * 24 * 40), log: log, journal: journal, currentBoot: nil, currentReason: nil,
                                      powerLogReasons: [], loads: [], panics: [])
    check(calm.last30d == 0 && calm.level == .normal && calm.events.count == 2 && calm.advice == nil, "no recent cuts")
    // One cut at minute 600; the black box of that session as given.
    func cut(_ tail: PowerTail) -> PowerDiagnosis {
        var journal = PowerJournal(); journal.tails[key(at(0))] = tail
        return PowerDiagnostics.build(now: at(610), log: [BootLogEntry(at: at(0), shutdown: false), BootLogEntry(at: at(600), shutdown: false)],
                                      journal: journal, currentBoot: nil, currentReason: nil, powerLogReasons: [],
                                      loads: [LoadPoint(at: at(300), watts: 48), LoadPoint(at: at(590), watts: 8)], panics: [])
    }
    func tail(_ minutes: Double, last: Double, low: Double, high: Double? = nil) -> PowerTail {
        PowerTail(sessionBoot: Int(t0.timeIntervalSince1970), lastSeenAt: at(minutes), lastVolts: last, lastWatts: 45, minVolts: low,
                  peakWatts: 45, samples: 30, maxVolts: high)
    }
    // Locked ten minutes after boot, cut hours later: the old reading is neither the run time, the load nor the last minute.
    let stale = cut(tail(10, last: 12.48, low: 12.47))
    check(stale.events[0].upSeconds == 600 * 60 && stale.quickRepeatCount == 0 && stale.maxBeforeCut?.watts == 8,
          "a black box paused hours before the cut gives neither run time nor load")
    check(!stale.evidence.contains { $0.contains("最后一分钟") || $0.contains("开机后 15 分钟内") } && stale.evidence.contains { $0.contains("之后没有采样") },
          "a black box paused hours before the cut draws no conclusion about the voltage")
    let steady = cut(tail(599, last: 12.48, low: 12.47))
    check(steady.maxBeforeCut?.watts == 45 && steady.evidence.contains { $0.contains("没有先往下掉") }, "a fresh black box still shows a sudden cut")
    for low in [tail(599, last: 12.4, low: 8.5), tail(599, last: 8.5, low: 8.5, high: 12.49), tail(599, last: 11.6, low: 9.0)] {
        check(cut(low).evidence.contains { $0.contains("供电在往下掉") }, "a 12 V rail at \(low.minVolts) V had sagged")
    }
    check(!cut(tail(599, last: 20.0, low: 19.9)).evidence.contains { $0.contains("往下掉") }, "a rail that is not 12 V is not graded")
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("litegauge-power-\(UUID().uuidString)")
    let store = PowerJournalStore(directory: directory)
    let box = PowerBlackBox(store: store, sessionBoot: 1000)!
    box.record(PowerInputReading(volts: 12.48, amps: 2.0)); box.record(PowerInputReading(volts: 12.30, amps: 3.0))
    check(store.lastBlackBox()?.lastVolts == 12.48 && store.lastBlackBox()?.sessionBoot == 1000, "black box written on the first sample")
    box.flush()
    check(store.lastBlackBox()?.minVolts == 12.30 && store.lastBlackBox()?.maxVolts == 12.48 && abs((store.lastBlackBox()?.peakWatts ?? 0) - 36.9) < 0.001, "black box keeps the minute's low and peak")
    let launched = store.recordLaunch(boot: 2000, reason: "uv,vddmain_uvlo")
    check(launched.reasons["2000"] == "uv,vddmain_uvlo" && launched.tails["1000"]?.lastVolts == 12.30 && store.load() == launched,
          "launch keeps the shutdown reason and files the previous black box")
    try? FileManager.default.removeItem(at: directory)
}
check(!PowerSources.wtmp().isEmpty && KernelBoot.bootTime() != nil, "live boot records readable without root")
check(CLI.parse(["power", "status", "--json"], invokedAs: "litegauge") == .success(.power(json: true))
      && CLI.parse(["power"], invokedAs: "litegauge") != .success(.power(json: false)), "power status command")

// Shared classification: the panel colours and the CLI JSON read the same enums and thresholds.
check([Int32(1), 2, 4, 0, 3].map { PressureLevel(kernelLevel: $0) } == [.normal, .elevated, .critical, .unknown, .unknown], "kernel pressure levels")
check(PressureLevel(kernelLevel: nil) == .unknown, "unreadable pressure is unknown")
check(PressureLevel.allCases.allSatisfy { PressureLevel(label: $0.label) == $0 }, "pressure label round-trip")
check(PressureLevel.allCases.map(MetricThresholds.memoryLevel) == [.normal, .warning, .critical, .normal], "memory colour classes")
check(MetricThresholds.diskLevel(usedPercent: 90) == .normal && MetricThresholds.diskLevel(usedPercent: 90.01) == .warning, "disk warns above 90%")
check([0.0, 59.99, 60, 89.99, 90, 100].map { MetricThresholds.cpuLevel(usedPercent: $0) }
      == [.normal, .normal, .warning, .warning, .critical, .critical], "CPU colour boundaries")
check([Double.nan, .infinity, -1, 101].allSatisfy { MetricThresholds.cpuLevel(usedPercent: $0) == nil },
      "invalid CPU observations cannot become a healthy colour")
check(MetricThresholds.diskLevel(usedPercent: 96.99) == .warning
      && MetricThresholds.diskLevel(usedPercent: 97) == .critical, "disk becomes critical at 97%")
check(MetricError.allCases.allSatisfy { MetricError(label: $0.label) == $0 } && MetricError(label: "x") == nil, "error code round-trip")
let fixtureMemory = MemoryReading(totalBytes: 400, usedBytes: 100, compressedBytes: 0, swapUsedBytes: nil, pressure: "偏高")
check(fixtureMemory.pressureLevel == .elevated && fixtureMemory.level == .warning && fixtureMemory.percent == 25, "display-label initializer")
check(MemoryReading(totalBytes: 400, usedBytes: 100, compressedBytes: 0, swapUsedBytes: nil, pressure: "未知").displayLevel == nil,
      "unknown memory pressure has no healthy display level")
let fixtureDisk = DiskReading(volume: "启动磁盘", totalBytes: 1000, availableBytes: 50, sampledAt: Date(timeIntervalSince1970: 0))
check(fixtureDisk.level == .warning && abs(fixtureDisk.usedPercent - 95) < 1e-9, "disk usage and level")
func object(_ json: String) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
}
let failedSnapshot = MetricsSnapshot(sampledAt: Date(timeIntervalSince1970: 0), cpuPercent: nil, memory: fixtureMemory,
                                     disk: fixtureDisk, errors: [MetricError.cpu.label])
let encoded = object(try CLIOutput.json(failedSnapshot, pretty: false))
let memJSON = encoded["memory"] as? [String: Any] ?? [:], diskJSON = encoded["disk"] as? [String: Any] ?? [:]
check(encoded["ok"] as? Bool == false && encoded["cpuPercent"] is NSNull && encoded["errorCodes"] as? [String] == ["cpu_unavailable"],
      "snapshot JSON: ok, null CPU, error codes")
check(memJSON["pressure"] as? String == "偏高" && memJSON["pressureLevel"] as? String == "elevated" && memJSON["level"] as? String == "warning"
      && memJSON["percent"] as? Double == 25 && memJSON["swapUsedBytes"] is NSNull, "memory JSON keeps label, adds machine values")
check(diskJSON["volume"] as? String == "启动磁盘" && diskJSON["level"] as? String == "warning" && diskJSON["warnAbovePercent"] as? Double == 90
      && diskJSON["mountPoint"] as? String == "/System/Volumes/Data" && diskJSON["usedPercent"] != nil, "disk JSON adds used%, level, threshold")
check(encoded["cpuLevel"] is NSNull && memJSON["displayLevel"] as? String == "warning"
      && diskJSON["criticalAtPercent"] as? Double == 97, "CLI reports the same menu-bar classification")
let emptySnapshot = object(try CLIOutput.json(MetricsSnapshot(sampledAt: Date(), cpuPercent: 1, memory: nil, disk: nil, errors: []), pretty: false))
check(emptySnapshot["memory"] is NSNull && emptySnapshot["disk"] is NSNull && emptySnapshot["ok"] as? Bool == true, "missing readings are null, not absent")
check(CLIOutput.statusLines(failedSnapshot)[2].hasSuffix("已用超过 90%"), "text status flags the disk warning")
let criticalDiskSnapshot = MetricsSnapshot(sampledAt: Date(), cpuPercent: 95, memory: nil,
    disk: DiskReading(volume: "启动磁盘", totalBytes: 1000, availableBytes: 10, sampledAt: Date()), errors: [])
let criticalDiskJSON = object(try CLIOutput.json(criticalDiskSnapshot, pretty: false))
check(criticalDiskJSON["cpuLevel"] as? String == "critical"
      && CLIOutput.statusLines(criticalDiskSnapshot).last?.contains("空间紧张") == true, "CLI preserves a visible critical disk warning")

// Command-line parsing: help always exits 0, the short name never starts the GUI, bad input is a usage error.
func parsed(_ args: [String], as name: String = "litegauge") -> CLICommand? { try? CLI.parse(args, invokedAs: name).get() }
func rejected(_ args: [String]) -> Bool { parsed(args) == nil }
check(parsed([]) == .usage && parsed([], as: "/usr/local/bin/litegauge") == .usage, "short name with no arguments prints usage")
check(parsed([], as: "/Volumes/Any/LiteGauge.app/Contents/MacOS/LiteGauge") == .gui(benchmark: nil), "bundle executable starts the App")
check([["--help"], ["-h"], ["help"], ["status", "--help"], ["watch", "-h"], ["app", "quit", "--help"], ["--version", "--help"],
       ["watch", "--count", "1", "--help"], ["app", "quit", "--yes", "-h"]]
      .allSatisfy { parsed($0) == .help }, "help spellings")
// The dev flags listed in --help must not run their action (start a GUI instance, write a file) when asked for help.
check([["--benchmark", "--help"], ["--snapshot", "-h"], ["--ui-self-test", "--help"], ["--background", "--help"], ["--bogus", "-h"]]
      .allSatisfy { parsed($0) == .help }, "help after a dev flag shows help instead of running it")
check(parsed(["status"]) == .status(json: false) && parsed(["status", "--json"]) == .status(json: true), "status")
check(parsed(["--version", "--json"]) == .version(json: true), "version json")
check(parsed(["watch"]) == .watch(WatchOptions()) && WatchOptions().interval == MetricsSampler.sampleInterval, "watch defaults to the App cadence")
check(parsed(["watch", "--interval", "5", "--count=3", "--json"]) == .watch(WatchOptions(interval: 5, count: 3, json: true)), "watch options")
check(parsed(["app", "status", "--json"]) == .appStatus(json: true), "app status")
check(parsed(["app", "quit", "--dry-run"]) == .appQuit(json: false, dryRun: true, pid: nil)
      && parsed(["app", "quit", "--yes", "--json"]) == .appQuit(json: true, dryRun: false, pid: nil)
      && parsed(["app", "quit", "--yes", "--pid", "4242"]) == .appQuit(json: false, dryRun: false, pid: 4242)
      && parsed(["app", "quit", "--dry-run", "--pid=7"]) == .appQuit(json: false, dryRun: true, pid: 7), "app quit")
check(CLI.withoutSystemArguments(["-lane_quiet", "YES", "--background", "-AppleLanguages", "(en)"]) == ["--background"],
      "the hidden measurement's lane arguments are not LiteGauge's own")
check(parsed(["--background"]) == .gui(benchmark: nil) && parsed(["--benchmark", "f.json"]) == .gui(benchmark: "f.json"), "dev launch flags")
check(parsed(["--ui-self-test"]) == .uiSelfTest(dir: nil) && parsed(["--snapshot", "a.png"]) == .snapshot(path: "a.png"), "dev render flags")
check([["--json"], ["status", "--json", "extra"], ["status", "--json", "--json"], ["watch", "--interval", "0.5"],
       ["watch", "--interval"], ["watch", "--count", "0"], ["watch", "--interval", "nan"], ["app"], ["app", "start"],
       ["app", "quit"], ["app", "quit", "--yes", "--dry-run"], ["app", "quit", "--pid", "1"], ["app", "quit", "--yes", "--pid", "0"],
       ["app", "quit", "--yes", "--pid", "-3"], ["app", "quit", "--yes", "--pid", "abc"], ["app", "quit", "--yes", "--pid"],
       ["--snapshot"], ["--background", "x"], ["--bogus"]]
      .allSatisfy(rejected), "usage errors")

// The version constant (help text, fallback outside a bundle) must match the Info.plist the bundle ships with.
let plist = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
let plistVersion = (NSDictionary(contentsOf: plist)?["CFBundleShortVersionString"] as? String)
check(plistVersion == version, "CLI version constant \(version) matches Info.plist \(plistVersion ?? "missing")")

// app quit --yes: SIGTERM, then wait. Exercised on real child processes (never on a LiteGauge instance).
func spawn(_ path: String, _ args: [String], blockTERM: Bool = false) -> pid_t {
    var pid: pid_t = 0
    var attr: posix_spawnattr_t?
    posix_spawnattr_init(&attr)
    defer { posix_spawnattr_destroy(&attr) }
    if blockTERM {   // a blocked TERM stays pending, like an App that does not exit in time
        var mask = sigset_t()
        sigemptyset(&mask)
        sigaddset(&mask, SIGTERM)
        posix_spawnattr_setsigmask(&attr, &mask)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSIGMASK))
    }
    let argv = ([path] + args).map { strdup($0) } + [nil]
    defer { argv.forEach { free($0) } }
    let rc = posix_spawn(&pid, path, nil, &attr, argv, environ)
    precondition(rc == 0, "posix_spawn \(path): \(rc)")
    return pid
}
let quitStart = Date()
let sleeper = spawn("/bin/sleep", ["30"])
let quitResult = CLIProcess.terminate([sleeper])
check(quitResult.stillRunning.isEmpty && quitResult.errors.isEmpty && Date().timeIntervalSince(quitStart) < 3
      && !CLIProcess.isAlive(sleeper), "terminate ends a process that honours SIGTERM")
let stubborn = spawn("/bin/sleep", ["30"], blockTERM: true)
let stuck = CLIProcess.terminate([stubborn], timeout: 0.3)
check(stuck.stillRunning == [stubborn] && stuck.errors.isEmpty, "terminate reports a process still running at the deadline")
kill(stubborn, SIGKILL)
_ = waitpid(stubborn, nil, 0)
let gone = CLIProcess.terminate([stubborn], timeout: 0.3)
check(gone.stillRunning.isEmpty && gone.errors.isEmpty, "terminate treats an already-gone pid as done (idempotent)")

// watch streams one compact JSON object per line from one sampler; disk stays cached between records.
var lines: [String] = []
let stopNever = DispatchSemaphore(value: 0)
// Same 1-second CPU warm-up as the CLI: kernel tick counters can stay flat over much shorter windows.
let watchCode = try CLISampling.watch(WatchOptions(interval: 1, count: 2, json: true), stop: stopNever) { lines.append($0) }
let records = lines.map(object)
check(watchCode == 0 && lines.count == 2 && lines.allSatisfy { $0.hasSuffix("\n") && $0.dropLast().contains("\n") == false },
      "watch --count 2 --json writes two NDJSON lines")
let recordDisks = records.map { ($0["disk"] as? [String: Any])?["sampledAt"] as? String }
check(records.allSatisfy { $0["cpuPercent"] is Double }, "watch records all have a CPU reading: \(lines)")
check(recordDisks.count == 2 && recordDisks[0] != nil && recordDisks[0] == recordDisks[1], "watch keeps the disk reading cached between records: \(recordDisks)")
var stopLines = 0
let stopSoon = DispatchSemaphore(value: 0)
_ = try CLISampling.watch(WatchOptions(interval: 30, count: nil, json: false), stop: stopSoon, warmup: 0.3) { _ in
    stopLines += 1
    stopSoon.signal()
}
check(stopLines == 1, "a stop signal ends an unbounded watch after the current line")
// On-demand process diagnosis: stable identities, interval CPU and app aggregation.
func observation(_ pid: Int32, _ path: String, start: UInt64 = 1, uid: UInt32 = 501,
                 memory: UInt64? = 10, cpu: UInt64? = 0, at: Double = 1) -> ProcessObservation {
    ProcessObservation(identity: ProcessIdentity(pid: pid, startSeconds: start, startMicroseconds: 0, executablePath: path, userID: uid),
                       parentPID: 1, footprintBytes: memory, cpuNanoseconds: cpu, observedUptime: at)
}
let appPath = "/Applications/Example.app/Contents/MacOS/Example"
let helperPath = "/Applications/Example.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper"
let oldProcess = observation(100, appPath, cpu: 1_000_000_000)
let currentProcess = observation(100, appPath, cpu: 2_000_000_000, at: 3)
check(ResourceDiagnostics.cpuPercent(current: currentProcess, previous: oldProcess) == 50, "interval CPU uses individual monotonic timestamps")
check(ResourceDiagnostics.cpuPercent(current: observation(100, appPath, start: 2, cpu: 4_000_000_000, at: 3), previous: oldProcess) == nil,
      "a reused PID never inherits the old CPU baseline")
check(ResourceDiagnostics.cpuPercent(current: observation(100, helperPath, cpu: 4_000_000_000, at: 3), previous: oldProcess) == nil,
      "an exec into another path resets CPU")
check(ResourceDiagnostics.cpuPercent(current: observation(100, appPath, cpu: 0, at: 3), previous: oldProcess) == nil,
      "decreasing CPU counters are unavailable, not a negative usage")
let appGroups = ResourceDiagnostics.group(current: [currentProcess, observation(101, helperPath, memory: 20),
    observation(102, appPath, uid: 502, memory: 30), observation(103, "/usr/local/bin/job", memory: nil, cpu: nil)], previous: [oldProcess])
let ownGroup = appGroups.first { $0.id.hasPrefix("501:/Applications/") }!
check(appGroups.count == 3 && ownGroup.processes.count == 2 && ownGroup.footprintBytes == 30 && ownGroup.cpuPercent == 50,
      "nested helpers aggregate under the outer app; another user's app and standalone jobs remain separate")
check(ownGroup.missingCPUCount == 1 && DiagnosticFormat.cpu(ownGroup).hasPrefix("≥"), "partial CPU coverage is explicit")
let unavailableGroup = appGroups.first { $0.bundlePath == nil }!
check(DiagnosticFormat.memory(unavailableGroup) == "—" && DiagnosticFormat.cpu(unavailableGroup) == "—", "unreadable processes display unavailable")
check(ResourceDiagnostics.outerBundle(helperPath) == "/Applications/Example.app" && ResourceDiagnostics.outerBundle("/usr/bin/job") == nil,
      "bundle grouping does not confuse executable names with app paths")
check(ProcessIdentity.validToken("100:1:999999", pid: 100) && !ProcessIdentity.validToken("100:1:1000000", pid: 100)
      && !ProcessIdentity.validToken("100::0", pid: 100) && !ProcessIdentity.validToken("101:1:0", pid: 100), "identity tokens reject malformed or mismatched targets")
check(parsed(["diagnose"]) == .diagnose(json: false, sort: .memory, limit: 10)
      && parsed(["diagnose", "--sort=cpu", "--limit", "20", "--json"]) == .diagnose(json: true, sort: .cpu, limit: 20), "diagnose ranking and limit")
check(parsed(["diagnose", "--limit", "all", "--json"]) == .diagnose(json: true, sort: .memory, limit: Int.max)
      && parsed(["diagnose", "--sort=cpu", "--limit=all"]) == .diagnose(json: false, sort: .cpu, limit: Int.max),
      "complete diagnosis is available without truncating the process groups")
check(parsed(["process", "restart", "--pid", "100", "--token", "100:1:0", "--dry-run"])
      == .processAction(json: false, dryRun: true, action: "restart", pid: 100, token: "100:1:0"), "restart is explicit and supports preview")
check([["process", "restart", "--pid", "100", "--token", "100:1:0"],
       ["process", "restart", "--pid", "100", "--token", "101:1:0", "--yes"],
       ["process", "restart", "--pid", "100", "--token", "100:1:0", "--yes", "--dry-run"],
       ["diagnose", "--limit", "0"], ["diagnose", "--limit", "51"], ["diagnose", "--sort", "random"]].allSatisfy(rejected),
      "actions require confirmation and a bound identity; invalid ranks are rejected")
check(parsed(["process", "restart", "--yes", "--help"]) == .help, "help never performs an action")
let selfObservation = NativeProcessReader.observation(getpid())
check(selfObservation?.identity.pid == getpid() && (selfObservation?.footprintBytes ?? 0) > 0 && selfObservation?.cpuNanoseconds != nil,
      "native libproc reports this real process's footprint and CPU")
func seconds(_ value: rusage) -> Double {
    Double(value.ru_utime.tv_sec + value.ru_stime.tv_sec) + Double(value.ru_utime.tv_usec + value.ru_stime.tv_usec) / 1_000_000
}
// Compare a real CPU burst with getrusage's microsecond clock. This catches Mach-tick/nanosecond confusion.
var burstBefore = rusage(), burstAfter = rusage()
getrusage(RUSAGE_SELF, &burstBefore)
let cpuBefore = NativeProcessReader.observation(getpid())!
// The burst lasts 0.15 s of this process's own CPU time, not of wall time: on a full machine 0.15 s of wall time can hold
// almost no CPU for this process (2026-12-24: an install failed on that). The wall limit only ends a run that gets none.
let burstDeadline = ProcessInfo.processInfo.systemUptime + 60
var accumulator: UInt64 = 1, burstNow = burstBefore
repeat {
    for _ in 0..<200_000 { accumulator = accumulator &* 1664525 &+ 1013904223 }
    getrusage(RUSAGE_SELF, &burstNow)
} while seconds(burstNow) - seconds(burstBefore) < 0.15 && ProcessInfo.processInfo.systemUptime < burstDeadline
let cpuAfter = NativeProcessReader.observation(getpid())!
getrusage(RUSAGE_SELF, &burstAfter)
let referenceSeconds = seconds(burstAfter) - seconds(burstBefore)
let nativeSeconds = Double(cpuAfter.cpuNanoseconds! - cpuBefore.cpuNanoseconds!) / 1_000_000_000
check(accumulator != 0 && referenceSeconds >= 0.15 && abs(nativeSeconds - referenceSeconds) < 0.025,
      "native CPU clock matches a real getrusage burst in seconds")
let diagnosis = ResourceDiagnostics.collect(warmup: 0.1)
let diagnosisJSON = object(try CLIOutput.json(diagnosis, pretty: false))
check(diagnosis.ok && !diagnosis.groups.isEmpty && diagnosisJSON["ok"] as? Bool == true
      && diagnosisJSON["advice"] is [String], "live diagnosis is encoded with coverage and advice")
let groupJSON = object(try CLIOutput.json(ownGroup, pretty: false))
let processesJSON = groupJSON["processes"] as? [[String: Any]] ?? []
check(groupJSON["footprintBytes"] as? Int == 30 && groupJSON["missingCPUCount"] as? Int == 1
      && processesJSON.allSatisfy { $0["token"] is String }, "JSON includes aggregate counters, missing coverage and stable action tokens")
// Automatic care must conserve work and avoid turning a single large reading into a restart.
let careNow = Date(timeIntervalSince1970: 2000)
let careContext = CareContext(userID: 501, idleSeconds: 180, foregroundBundle: nil)
func careGroup(_ name: String, memory: UInt64? = 3 * 1_073_741_824, cpu: Double? = 1,
               uid: UInt32 = 501, start: UInt64 = 1) -> ResourceGroup {
    let path = "/Applications/\(name).app/Contents/MacOS/\(name)"
    return ResourceGroup(id: name, name: name, bundlePath: ResourceDiagnostics.outerBundle(path), processes: [
        ProcessUsage(identity: ProcessIdentity(pid: 29000, startSeconds: start, startMicroseconds: 0, executablePath: path, userID: uid),
                     name: name, footprintBytes: memory, cpuPercent: cpu)])
}
func careDiagnosis(_ groups: [ResourceGroup], pressure: String = "偏高", errors: [String] = []) -> ResourceDiagnosis {
    let system = MetricsSnapshot(sampledAt: careNow, cpuPercent: 25,
        memory: MemoryReading(totalBytes: 16 * 1_073_741_824, usedBytes: 13 * 1_073_741_824,
                              compressedBytes: 0, swapUsedBytes: 0, pressure: pressure), disk: fixtureDisk, errors: [])
    return ResourceDiagnosis(sampledAt: careNow, system: system, sampleSeconds: 1, groups: groups,
                             enumeratedProcessCount: groups.count, unreadableIdentityCount: 0, errors: errors)
}
let managedGroup = careGroup("Shadowrocket")
let careFixture = careDiagnosis([managedGroup])
var careHistory = CareJournal()
CarePlanner.observe(careFixture, journal: &careHistory, userID: 501, now: careNow.addingTimeInterval(-120))
let enabledCare = CarePolicy(enabled: true)
func careReady(_ value: ResourceDiagnosis = careFixture, policy: CarePolicy = enabledCare,
               history: CareJournal = careHistory, context: CareContext = careContext, batch: Bool = false) -> Bool {
    !CarePlanner.report(value, policy: policy, journal: history, context: context, now: careNow, batch: batch).ready.isEmpty
}
check(!CarePolicy().enabled && !careReady(policy: CarePolicy()), "public installs require one policy opt-in")
check(careReady(), "sustained high footprint, pressure and idle may schedule the allowed adapter")
check(!careReady(history: CareJournal()), "one high reading cannot trigger automatic restart")
check(!careReady(careDiagnosis([careGroup("Shadowrocket", start: 2)])), "reused PID invalidates historical high-memory evidence")
check(!careReady(careDiagnosis([careGroup("Shadowrocket", memory: nil)]))
      && !careReady(careDiagnosis([careGroup("Shadowrocket", cpu: nil)])), "incomplete memory or CPU coverage stops care")
check(!careReady(careDiagnosis([careGroup("Shadowrocket", uid: 502)])), "care never targets another user")
check(!careReady(careDiagnosis([careGroup("Shadowrocket", cpu: 10)])), "busy background service is preserved")
check(!careReady(context: CareContext(userID: 501, idleSeconds: nil, foregroundBundle: nil))
      && !careReady(context: CareContext(userID: 501, idleSeconds: 119, foregroundBundle: nil)), "unknown or recent input prevents automatic action")
check(!careReady(context: CareContext(userID: 501, idleSeconds: 180, foregroundBundle: managedGroup.bundlePath)), "frontmost service is preserved")
check(!careReady(careDiagnosis([managedGroup], pressure: "正常"))
      && !careReady(careDiagnosis([managedGroup], pressure: "未知"))
      && !careReady(careDiagnosis([managedGroup], errors: ["unavailable"])), "normal, unknown pressure or failed diagnosis prevents care")
check(!careReady(careDiagnosis([careGroup("OrbStack", memory: 1_500_000_000)])), "ordinary VM footprint is retained")
let protectedReport = CarePlanner.report(careDiagnosis([careGroup("aTrustAgent"), careGroup("Dia"), careGroup("Sift")]),
    policy: enabledCare, journal: careHistory, context: careContext, now: careNow, batch: true)
check(protectedReport.ready.isEmpty && protectedReport.suggestions.first(where: { $0.name == "aTrustAgent" })?.state == "ignored"
      && protectedReport.suggestions.first(where: { $0.name == "Sift" })?.state == "keep", "basic opt-in preserves browsers, aTrust and indexers")
var cooling = careHistory
cooling.events = [CareEvent(at: careNow.addingTimeInterval(-3599), service: .shadowrocket, ok: true, message: "done", beforeBytes: nil, afterBytes: nil)]
check(!careReady(history: cooling, batch: true), "even an explicit batch observes successful-action cooldown")
cooling.events = [CareEvent(at: careNow.addingTimeInterval(-21599), service: .shadowrocket, ok: false, message: "failed", beforeBytes: nil, afterBytes: nil)]
check(!careReady(history: cooling), "failed adapter pauses automatic retries for six hours")
check(careReady(history: CareJournal(), context: CareContext(userID: 501, idleSeconds: 0, foregroundBundle: nil), batch: true),
      "explicit batch can act without waiting for idle or a second sample")
let orderedCare = CarePlanner.report(careDiagnosis([careGroup("Dia", memory: 6 * 1_073_741_824), managedGroup]),
    policy: enabledCare, journal: careHistory, context: careContext, now: careNow)
check(orderedCare.suggestions.first?.service == .shadowrocket, "concrete managed operations precede read-only work app advice")
let browserFixture = careDiagnosis([careGroup("Dia", memory: 6 * 1_073_741_824), careGroup("Google Chrome")])
let browserPolicy = CarePolicy(enabled: true, services: CareService.allCases, browserQuitAllowed: true)
let pausedBrowserPolicy = CarePolicy(enabled: false, services: CareService.allCases, browserQuitAllowed: true)
check(pausedBrowserPolicy.canHandleManually && !CarePolicy().canHandleManually,
      "paused existing browser permission still allows manual actions; missing permission does not")
var browserHistory = CareJournal()
CarePlanner.observe(browserFixture, journal: &browserHistory, userID: 501, now: careNow.addingTimeInterval(-120))
check(!careReady(browserFixture, history: browserHistory), "existing basic policy cannot silently acquire browser close permission")
let legacyBrowserPolicy = CarePolicy(enabled: true, services: CareService.allCases)
check(!careReady(browserFixture, policy: legacyBrowserPolicy, history: browserHistory, batch: true),
      "legacy browser restart consent does not authorize leaving browsers closed")
check(CareService.dia.action == "quit" && CareService.chrome.action == "quit"
      && CareService.orbstack.action == "restart" && CareService.shadowrocket.action == "restart",
      "browser care closes while service care retains normal recovery")
check(!careReady(careDiagnosis([careGroup("Dia", memory: 500_000_000)]), policy: browserPolicy, history: browserHistory),
      "manual low-footprint close does not expand background automation")
let browserReport = CarePlanner.report(browserFixture, policy: browserPolicy, journal: browserHistory, context: careContext, now: careNow)
let noActionOutcome = CareRunResult(ok: false, report: browserReport, actions: [], message: "none")
let noActionJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(noActionOutcome)) as! [String: Any]
check(noActionJSON["status"] as? String == "no_action" && noActionJSON["performedCount"] as? Int == 0
      && noActionJSON["attemptedCount"] as? Int == 0 && noActionJSON["ok"] as? Bool == false, "zero actions are machine-readable and cannot be reported as completed")
check(CareRunResult(ok: true, report: browserReport, actions: [], message: "preview", dryRun: true).status == "preview", "read-only preview is distinct from an actual zero-action run")
check(!CarePlanner.report(careDiagnosis([careGroup("Codex")]), policy: browserPolicy, journal: CareJournal(), context: careContext).noActionMessage.contains("本次暂缓：Codex"), "protected work advice is not presented as an executable care action")
check(browserReport.ready.isEmpty && !browserReport.suggestions.contains { $0.service?.browser == true }
      && CarePlanner.service(careGroup("Dia")) == nil && CarePlanner.service(careGroup("Google Chrome")) == nil && CarePlanner.service(careGroup("OrbStack")) == .orbstack,
      "browsers are ordinary apps since 0.5.1: no service row and no separate allowance; recovery adapters remain for the two services")
let normalBrowserFixture = careDiagnosis([careGroup("Dia", memory: 6 * 1_073_741_824), careGroup("Google Chrome")], pressure: "正常")
check(!careReady(normalBrowserFixture, policy: browserPolicy, history: browserHistory), "manual pressure bypass does not change automatic care at normal pressure")
check(!careReady(careDiagnosis([careGroup("Dia", memory: nil)], pressure: "正常"), policy: browserPolicy, batch: true)
      && !careReady(careDiagnosis([careGroup("Dia", memory: 6 * 1_073_741_824)], pressure: "正常", errors: ["unavailable"]), policy: browserPolicy, batch: true), "manual action still requires complete readable diagnosis")
check(!careReady(browserFixture, policy: browserPolicy, history: CareJournal())
      && !careReady(browserFixture, policy: browserPolicy, history: browserHistory, context: CareContext(userID: 501, idleSeconds: 0, foregroundBundle: nil)), "automatic browser closing never follows a single reading or active input")
let diaOnly = careDiagnosis([careGroup("Dia", memory: 6 * 1_073_741_824)])
check(!careReady(diaOnly, policy: browserPolicy, history: browserHistory, context: CareContext(userID: 501, idleSeconds: 180, foregroundBundle: "/Applications/Dia.app")), "frontmost browser is retained")
check(!careReady(careDiagnosis([careGroup("Codex"), careGroup("aTrustAgent"), careGroup("Sift")]), policy: browserPolicy, batch: true), "browser opt-in does not expand to current work, aTrust or indexer")
check(parsed(["care", "browsers", "--yes"]) == .care(operation: "browsers", json: false, dryRun: false)
      && rejected(["care", "browsers"]), "browser opt-in needs separate explicit CLI intent")
var careSchedule = CareSchedule()
check(!careSchedule.due(.elevated, enabled: true, uptime: 0)
      && !careSchedule.due(.elevated, enabled: true, uptime: 89)
      && careSchedule.due(.elevated, enabled: true, uptime: 90)
      && !careSchedule.due(.elevated, enabled: true, uptime: 209)
      && careSchedule.due(.elevated, enabled: true, uptime: 210), "care waits ninety seconds and limits diagnosis cadence to two minutes")
check(!careSchedule.due(.normal, enabled: true, uptime: 220)
      && !careSchedule.due(.elevated, enabled: true, uptime: 400), "normal pressure resets sustained-pressure evidence")
check(CarePlanner.serviceRunning(["/bin/zsh", "/Applications/OrbStack.app/Contents/Frameworks/OrbStack Helper.app/Contents/MacOS/OrbStack Helper"])
      && !CarePlanner.serviceRunning(["/bin/zsh", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"])
      && CarePlanner.serviceRunning(nil), "an automatic check scans only while a recoverable service runs; an unreadable list still scans")
check(NativeProcessReader.executablePaths()?.contains(selfObservation?.identity.executablePath ?? "") == true, "the path-only list sees this process")
check(StatusJitter.covers(StatusJitter.points(12.484, scale: 100), StatusJitter.points(12.486, scale: 100))
      && !StatusJitter.covers(StatusJitter.points(12.48, scale: 100), StatusJitter.points(12.46, scale: 100))
      && StatusJitter.covers(7, 8) && !StatusJitter.covers(7, 9) && !StatusJitter.covers(nil, 7) && StatusJitter.covers(nil, nil)
      && StatusJitter.points(.nan) == nil, "one in the last shown digit keeps the menu-bar picture; two or a lost reading does not")
check(StatusChange.number(7, 8) == .same && StatusChange.number(7, 9) == .numbers && StatusChange.number(nil, 7) == .state
      && StatusChange.bar(20, 21) == .numbers && StatusChange.bar(20, nil) == .state && StatusChange.bar(nil, nil) == .same
      && StatusChange.most([.same, .state, .numbers]) == .state && StatusChange.most([]) == .same,
      "digits and bars are numbers; a reading that comes or goes is a state change")
// CPU moving by three on every sample: the last-digit rule alone would draw all thirty.
var statusDraws = 0, statusShown = 0, statusDrawnAt: TimeInterval = 0
for tick in 1...30 {
    let cpu = tick * 3
    let at = Double(tick) * MetricsSampler.sampleInterval + (tick % 3 == 0 ? 0.2 : 0)
    if StatusJitter.draws(StatusChange.number(statusShown, cpu), elapsed: at - statusDrawnAt) {
        statusDraws += 1; statusShown = cpu; statusDrawnAt = at
    }
}
check(statusDraws == 15 && StatusJitter.draws(.state, elapsed: 0) && !StatusJitter.draws(.same, elapsed: 3600),
      "moving numbers are drawn on every second sample; a state change is drawn at once and wobble never")
careSchedule.reset()
check(!careSchedule.due(.critical, enabled: true, uptime: 1000)
      && !careSchedule.due(.critical, enabled: false, uptime: 2000), "sleep reset and disabled policy prevent scans")
check(parsed(["care", "plan", "--json"]) == .care(operation: "plan", json: true, dryRun: false)
      && parsed(["care", "run", "--dry-run"]) == .care(operation: "run", json: false, dryRun: true), "care supports concrete read-only plans and previews")
check([["care", "enable"], ["care", "run"], ["care", "run", "--yes", "--dry-run"],
       ["care", "plan", "--yes"]].allSatisfy(rejected), "care mutations require explicit CLI intent")
let careDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("litegauge-care-test-\(UUID().uuidString)")
defer { try? FileManager.default.removeItem(at: careDirectory) }
let careStore = CareStore(directory: careDirectory)
let absentPolicy = try careStore.policy()
check(!absentPolicy.enabled, "missing policy defaults to disabled")
try careStore.setEnabled(true); try careStore.save(careHistory)
let fileMode = try FileManager.default.attributesOfItem(atPath: careDirectory.appendingPathComponent("care-policy.json").path)[.posixPermissions] as? Int
let folderMode = try FileManager.default.attributesOfItem(atPath: careDirectory.path)[.posixPermissions] as? Int
let savedPolicy = try careStore.policy(), savedJournal = try careStore.journal()
check(savedPolicy.enabled && savedJournal.points.count == 1 && fileMode == 0o600 && folderMode == 0o700,
      "policy and evidence persist locally with owner-only permissions")
try careStore.allowBrowsers()
try careStore.setEnabled(false)
let pausedSavedPolicy = try careStore.policy()
check(pausedSavedPolicy.canHandleManually, "pausing the scheduler persists existing manual consent")
try careStore.setEnabled(true)
let allowedBrowsers = try careStore.policy()
check(allowedBrowsers.enabled && allowedBrowsers.canCloseBrowsers && allowedBrowsers.services.contains(.dia) && allowedBrowsers.services.contains(.chrome), "explicit browser close permission persists for resident automation")
try careStore.retainBrowsers()
let retainedBrowsers = try careStore.policy()
check(retainedBrowsers.enabled && !retainedBrowsers.canCloseBrowsers && retainedBrowsers.services == CareService.basic
      && parsed(["care", "browsers", "--disable"]) == .care(operation: "retain-browsers", json: false, dryRun: false)
      && rejected(["care", "browsers", "--yes", "--disable"]), "browser permission can be revoked while basic background care remains enabled")
let oldEvent = Data("{\"at\":0,\"service\":\"shadowrocket\",\"ok\":true,\"message\":\"old\"}".utf8)
let legacyDirectory = careDirectory.appendingPathComponent("legacy-policy")
try FileManager.default.createDirectory(at: legacyDirectory, withIntermediateDirectories: true)
try Data("{\"enabled\":false,\"services\":[\"shadowrocket\",\"orbstack\",\"chrome\",\"dia\"]}".utf8).write(to: legacyDirectory.appendingPathComponent("care-policy.json"))
let legacyStore = CareStore(directory: legacyDirectory)
try legacyStore.retainBrowsers()
let migratedLegacyPolicy = try legacyStore.policy()
check(!migratedLegacyPolicy.enabled && migratedLegacyPolicy.canHandleManually && migratedLegacyPolicy.services == CareService.basic,
      "revoking browsers in a paused legacy policy preserves basic manual consent")
let decodedOldEvent = try JSONDecoder().decode(CareEvent.self, from: oldEvent)
check(decodedOldEvent.systemAfterBytes == nil, "old history without system effect remains readable")
let sessionRoot = careDirectory.appendingPathComponent("browser-test")
let sessionDir = sessionRoot.appendingPathComponent("Default/Sessions")
try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)
let sessionData = Data("SNSS1234fixture".utf8)
try sessionData.write(to: sessionDir.appendingPathComponent("Session_123"))
try Data("SNSS1234tabs".utf8).write(to: sessionDir.appendingPathComponent("Tabs_123"))
try Data("not-a-session".utf8).write(to: sessionDir.appendingPathComponent("Session_bad"))
try Data("private-cookie-fixture".utf8).write(to: sessionRoot.appendingPathComponent("Default/Cookies"))
let backupDest = careDirectory.appendingPathComponent("backups")
let backup = try BrowserRecovery.backup(root: sessionRoot, destination: backupDest)
let restoredData = try Data(contentsOf: backup.appendingPathComponent("Default/Sessions/Session_123"))
let backupMode = try FileManager.default.attributesOfItem(atPath: backup.appendingPathComponent("Default/Sessions/Session_123").path)[.posixPermissions] as? Int
check(restoredData == sessionData && backupMode == 0o600
      && !FileManager.default.fileExists(atPath: backup.appendingPathComponent("Default/Cookies").path), "recovery backup preserves SNSS bytes owner-only and never copies cookies")
let checkedSessionFiles = try BrowserRecovery.sessionFiles(at: sessionRoot)
check(checkedSessionFiles.count == 2, "corrupt files are excluded from session backup")
_ = try BrowserRecovery.backup(root: sessionRoot, destination: backupDest)
_ = try BrowserRecovery.backup(root: sessionRoot, destination: backupDest)
let retainedBackups = try FileManager.default.contentsOfDirectory(at: backupDest, includingPropertiesForKeys: nil)
check(retainedBackups.count == 2, "browser snapshots are bounded to the newest two")
try FileManager.default.removeItem(at: sessionDir.appendingPathComponent("Session_123"))
var missingSessionRejected = false
do { _ = try BrowserRecovery.backup(root: sessionRoot, destination: backupDest) } catch { missingSessionRejected = true }
check(missingSessionRejected, "missing normal session blocks browser quit instead of risking an empty restore")
var firstLease: CareLease? = try CareLease(directory: careDirectory)
var leaseBlocked = false, leaseBlockedText = ""
do { _ = try CareLease(directory: careDirectory) } catch { leaseBlocked = true; leaseBlockedText = error.localizedDescription }
check(firstLease != nil && leaseBlocked, "cross-process action lease excludes another action")
check(leaseBlockedText.contains("另一项处理或回收正在进行"), "a held lease is reported as another action in progress, not as a system error")
// `care status` reports an action in progress from the holder's note, without taking or testing the lock.
check(CareLease.holder(directory: careDirectory) == getpid(), "the lease names its holder, and a refused second attempt leaves the note alone")
firstLease = nil
check(CareLease.holder(directory: careDirectory) == nil, "a released lease names no holder")
let nextLease = try CareLease(directory: careDirectory)
check(nextLease !== firstLease, "completed action releases its lease")
check(CareLease.holder(directory: careDirectory) == getpid(), "the next action is named as the holder")
let staleLeaseDirectory = careDirectory.appendingPathComponent("stale-lease", isDirectory: true)
check(CareLease.holder(directory: staleLeaseDirectory) == nil, "no lease file means nothing is in progress")
try FileManager.default.createDirectory(at: staleLeaseDirectory, withIntermediateDirectories: true)
let staleLeaseFile = staleLeaseDirectory.appendingPathComponent("care-action.lock")
let leaseNotes: [(String, Bool)] = [("\(getpid()):1:0", false), ("0", false), ("-4", false), ("garbage", false), ("", false), ("\(getpid())", true)]
let leaseNotesRead = try leaseNotes.map { note, held -> Bool in
    try Data(note.utf8).write(to: staleLeaseFile)
    return (CareLease.holder(directory: staleLeaseDirectory) == getpid()) == held
}
check(leaseNotesRead.allSatisfy { $0 }, "a note left by a process that is gone (another start time, an unusable pid, junk) is not an action in progress")
try Data("broken".utf8).write(to: careDirectory.appendingPathComponent("care-policy.json"))
var corruptRejected = false
do { _ = try careStore.policy() } catch { corruptRejected = true }
check(corruptRejected, "unreadable policy fails closed instead of silently enabling automation")

// 0.5.0 memory reclaim: parsing, budget / interval / back-off decisions, allowlist identity, child clean-up.
check(parsed(["care", "reclaim", "--dry-run"]) == .careReclaim(json: false, dryRun: true, keepApps: false, keepBackground: false, only: [])
      && parsed(["care", "reclaim", "--yes", "--json"]) == .careReclaim(json: true, dryRun: false, keepApps: false, keepBackground: false, only: [])
      && [["care", "reclaim"], ["care", "reclaim", "--yes", "--dry-run"], ["care", "reclaim", "--force"], ["care", "reclaim", "now"]].allSatisfy(rejected),
      "reclaim needs exactly one of --dry-run and --yes")
check(parsed(["care", "reclaim", "--yes", "--keep-apps"]) == .careReclaim(json: false, dryRun: false, keepApps: true, keepBackground: false, only: [])
      && parsed(["care", "reclaim", "--yes", "--only", "com.apple.TextEdit", "--keep-background", "--json"])
          == .careReclaim(json: true, dryRun: false, keepApps: false, keepBackground: true, only: ["com.apple.TextEdit"])
      && parsed(["care", "reclaim", "--dry-run", "--only=com.example.A", "--only", "com.example.B", "--only", "COM.example.a"])
          == .careReclaim(json: false, dryRun: true, keepApps: false, keepBackground: false, only: ["com.example.A", "com.example.B"]),
      "reclaim options: keep apps, keep background, and a repeatable --only")
check([["care", "reclaim", "--yes", "--only"], ["care", "reclaim", "--yes", "--only", "TextEdit"], ["care", "reclaim", "--yes", "--only", "com.example.*"],
       ["care", "reclaim", "--yes", "--keep-apps", "--only", "com.example.A"], ["care", "reclaim", "--yes", "--keep-apps", "--keep-background"],
       ["care", "reclaim", "--yes", "--only", "com.mitchellh.ghostty"], ["care", "reclaim", "--dry-run", "--only", "com.anthropic.claudefordesktop"],
       ["care", "reclaim", "--yes", "--only", "com.openai.codex"], ["care", "reclaim", "--yes", "--only", "com.apple.Terminal"],
       ["care", "reclaim", "--yes", "--only", "com.liguangming.Shadowrocket"], ["care", "reclaim", "--yes", "--only", AppIdentity.bundleID],
       ["care", "reclaim", "--yes", "--only", "org.pqrs.Karabiner-Menu"]].allSatisfy(rejected),
      "--only must be one bundle id, cannot be combined with --keep-apps, and is refused for a locked protected app")
check(parsed(["care", "budget", "set", "5"]) == .careBudget(action: "set", value: 5, json: false)
      && parsed(["care", "budget", "set", "4.8", "--json"]) == .careBudget(action: "set", value: 4.8, json: true)
      && parsed(["care", "budget", "off"]) == .careBudget(action: "off", value: nil, json: false)
      && parsed(["care", "budget", "status", "--json"]) == .careBudget(action: "status", value: nil, json: true), "budget set / off / status")
check(parsed(["care", "budget", "on"]) == .careBudget(action: "on", value: nil, json: false)
      && parsed(["care", "budget", "keep-apps", "--json"]) == .careBudget(action: "keep-apps", value: nil, json: true)
      && parsed(["care", "budget", "close-apps"]) == .careBudget(action: "close-apps", value: nil, json: false)
      && [["care", "budget", "on", "5"], ["care", "budget", "keep-apps", "yes"], ["care", "budget", "apps"]].allSatisfy(rejected),
      "budget on / keep-apps / close-apps are the command-line side of the switches and take no value")
check(parsed(["care", "budget", "idle", "10"]) == .careBudget(action: "idle", value: 10, json: false)
      && parsed(["care", "budget", "idle", "0", "--json"]) == .careBudget(action: "idle", value: 0, json: true)
      && [["care", "budget", "idle"], ["care", "budget", "idle", "-1"], ["care", "budget", "idle", "1441"], ["care", "budget", "idle", "soon"]].allSatisfy(rejected),
      "the idle window is 0 to 1440 minutes; 0 keeps only the frontmost app")
check([["care", "budget"], ["care", "budget", "set"], ["care", "budget", "set", "0"], ["care", "budget", "set", "0.5"], ["care", "budget", "set", "abc"],
       ["care", "budget", "set", "nan"], ["care", "budget", "set", "-3"], ["care", "budget", "set", "--json"], ["care", "budget", "set", "5", "6"],
       ["care", "budget", "set", "2000"], ["care", "budget", "off", "5"], ["care", "budget", "clear"], ["care", "budget", "status", "--yes"]].allSatisfy(rejected),
      "a budget is a GiB number from 1 to 1024; anything else is a usage error")
check(parsed(["care", "protect", "add", "com.example.App"]) == .careProtect(action: "add", pattern: "com.example.App", json: false)
      && parsed(["care", "protect", "remove", "com.sangfor.*", "--json"]) == .careProtect(action: "remove", pattern: "com.sangfor.*", json: true)
      && parsed(["care", "protect", "list", "--json"]) == .careProtect(action: "list", pattern: nil, json: true)
      && parsed(["care", "protect", "reset"]) == .careProtect(action: "reset", pattern: nil, json: false), "protect add / remove / list / reset")
check([["care", "protect"], ["care", "protect", "add"], ["care", "protect", "remove"], ["care", "protect", "add", "Example"], ["care", "protect", "add", "com..App"],
       ["care", "protect", "add", "com.example/App"], ["care", "protect", "list", "com.example.App"], ["care", "protect", "add", "com.example.App", "extra"],
       ["care", "protect", "reset", "now"], ["care", "apps", "list"], ["care", "apps", "add", "com.example.App"]].allSatisfy(rejected),
      "the protection list takes well-formed bundle ids; the 0.5.0 allow-list command is gone")
check([["care", "reclaim", "--yes", "--help"], ["care", "budget", "set", "5", "-h"], ["care", "protect", "reset", "--help"], ["care", "reclaim", "--yes", "--only", "com.example.A", "-h"]]
      .allSatisfy { parsed($0) == .help }, "help never closes an app, reclaims or changes the policy")
check(["care reclaim (--dry-run | --yes) [--keep-apps] [--only <bundle id>]... [--keep-background]", "care budget set <GiB> | idle <分钟> | on | off | close-apps | keep-apps | status",
       "care protect add <bundle id> | remove <bundle id> | list [--json] | reset", "已并入 care reclaim", "已并入统一路径"]
      .allSatisfy(CLI.helpText.contains) && CLI.usageText.contains("care reclaim") && CLI.usageText.contains("care budget") && CLI.usageText.contains("care protect"),
      "help and usage list the commands and mark the merged ones")

// Agent-facing contract in the top-level help: read and write commands, JSON shapes, exit codes, window-only items.
check(["读命令（只读，不写任何文件或状态）", "写命令（与菜单、设置窗口改的是同一份设置", "有真实后果的写命令（必须显式 --yes",
       "--json 输出形状", "\"error\": {\"code\", \"message\"}", "退出码：\n  0  成功", "\n  1  采集失败", "\n  2  参数错误", "仅在窗口中"]
      .allSatisfy(CLI.helpText.contains), "help states read and write commands, the --json shapes, the exit-code table and what stays in the window")
// Every item of the settings window has a command now: upgrading (update install) and the sync sentence (config status).
check(!CLI.helpText.contains("暂无命令") && !CLI.helpText.contains("由运行中的 App 持有")
      && CLI.helpText.contains("\n  litegauge update install --yes [--dry-run] [--json]\n") && CLI.helpText.contains("app quit --yes、update install --yes\n")
      && CLI.usageText.contains("| update install --yes [--dry-run] |"),
      "help no longer lists anything as having no command; upgrading is a write command that needs --yes")
check(["status", "watch", "diagnose", "care", "app", "config", "update"].allSatisfy { CLI.helpText.contains("litegauge \($0)") },
      "every subcommand is listed in the help right after the command name")
// 配置与更新: the shared command layer parses its own arguments; LiteGauge only routes the two verbs to it.
check(parsed(["config", "status", "--json"]) == .lifecycle(arguments: ["config", "status", "--json"])
      && parsed(["config", "sync", "maybe"]) == .lifecycle(arguments: ["config", "sync", "maybe"])
      && parsed(["config"]) == .lifecycle(arguments: ["config"])
      && parsed(["update", "check", "--bogus"]) == .lifecycle(arguments: ["update", "check", "--bogus"])
      && parsed(["update", "install", "--yes", "--dry-run", "--json"]) == .lifecycle(arguments: ["update", "install", "--yes", "--dry-run", "--json"])
      && parsed(["update", "install"]) == .lifecycle(arguments: ["update", "install"]),
      "config and update go to the shared command layer whole, wrong arguments included")
check(parsed(["config", "import", "x.json", "--yes", "--help"]) == .help && parsed(["config", "sync", "on", "--yes", "-h"]) == .help
      && parsed(["update", "install", "--yes", "--help"]) == .help && parsed(["update", "install", "--yes", "-h"]) == .help,
      "help never imports a configuration, flips the sync switch or replaces the app")
// The first-run guide: the shared guide command parses its own words too.
check(parsed(["guide"]) == .guide(arguments: ["guide"]) && parsed(["guide", "reset", "--json"]) == .guide(arguments: ["guide", "reset", "--json"])
      && parsed(["guide", "reset", "--help"]) == .help && CLI.helpText.contains("litegauge guide status"), "guide goes to the shared guide command whole")
check(parsed(["--lifecycle-self-test"]) == .lifecycleSelfTest(dir: nil) && parsed(["--lifecycle-self-test", "out"]) == .lifecycleSelfTest(dir: "out")
      && rejected(["--lifecycle-self-test", "a", "b"]), "the lifecycle self-test takes at most one directory")
let spliced = CLI.help(CLI.LifecycleHelp(read: "  config status   READ-LINE\n  update check   UPDATE-LINE", write: "  config sync on|off --yes   WRITE-LINE\n  update install --yes   INSTALL-LINE"))
check(["\n  config status   READ-LINE\n  update check   UPDATE-LINE\n", "\n  config sync on|off --yes   WRITE-LINE\n  update install --yes   INSTALL-LINE\n"].allSatisfy(spliced.contains)
      && ["config status  ", "config export  ", "config import  ", "config sync  ", "update check  ", "update install  "].allSatisfy(CLI.helpText.contains)
      && ["confirmation_required", "import_rejected", "sync_incomplete", "check_incomplete", "\"has_settings\"", "\"update_available\""].allSatisfy(CLI.helpText.contains)
      && ["\"sync_status\": {\"text\", \"at\", \"from\", \"live\"}", "\"download_url\", \"command\"}", "\"installed\"", "\"would_install\": {\"from\", \"to\"}", "\"old_app_cleanup\"",
          "manual_install", "needs_product_installer", "upgrade_failed", "app_busy", "replace_failed", "cleanup_failed"].allSatisfy(CLI.helpText.contains),
      "the shared layer's help lines are spliced in at line start, and the top-level help carries the config / update shapes and error codes")
check(CLI.windowOnly.count == 6 && CLI.windowOnly.allSatisfy { CLI.helpText.contains("\n  \($0.name)（\($0.note)）") }, "each window-only item has its own help line")
// The registration (project.yaml, sop.agent_cli) and the help name the same window-only items. Skipped outside the checkout.
if let registration = try? String(contentsOfFile: "project.yaml", encoding: .utf8), registration.contains("agent_cli:") {
    let lines = registration.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    let human = lines.indices.filter { lines[$0].hasPrefix("human:") && $0 > 0 && lines[$0 - 1].hasPrefix("- name:") }
        .map { String(lines[$0 - 1].dropFirst("- name:".count)).trimmingCharacters(in: .whitespaces) }
    check(!human.isEmpty && Set(human) == Set(CLI.windowOnly.map(\.name)), "every feature registered as human is listed under 仅在窗口中, and nothing else is")
    let subcommands = lines.filter { $0.hasPrefix("command: litegauge ") }.map { $0.split(separator: " ")[2] }
    check(!subcommands.isEmpty && subcommands.allSatisfy { CLI.helpText.contains("litegauge \($0)") }, "every registered command is a subcommand the help lists")
    check(!lines.contains { $0.hasPrefix("missing:") } && lines.contains("command: litegauge update install") && lines.contains("command: litegauge config status"),
          "no feature is registered as missing: upgrading and the sync sentence have commands")
}
check(CLI.wantsJSON(["status", "--bogus", "--json"]) && !CLI.wantsJSON(["status", "--bogus"]) && !CLI.wantsJSON([]), "a usage error is reported as JSON only when --json was asked for")
let usageFailure = CLIFailure.object(code: "usage", message: "未知参数：--bogus")
check(usageFailure["ok"] as? Bool == false && (usageFailure["error"] as? [String: String]) == ["code": "usage", "message": "未知参数：--bogus"] && usageFailure.count == 2,
      "the shared failure object is {ok: false, error: {code, message}}")
let keptFailure = CLIFailure.object(code: "refused", message: "原因", extra: ["status": "refused", "message": "原因", "ok": true])
check(keptFailure["ok"] as? Bool == false && keptFailure["status"] as? String == "refused" && keptFailure["message"] as? String == "原因",
      "a command's existing failure keys stay next to the error object, and ok is always false")
let annotated = CLIFailure.annotate("{\"ok\":false,\"status\":\"no_action\",\"beforeBytes\":10917134336,\"apps\":[]}", code: "no_action", message: "什么都没做")
let annotatedObject = (try? JSONSerialization.jsonObject(with: Data(annotated.utf8))) as? [String: Any]
check(annotatedObject?["status"] as? String == "no_action" && (annotatedObject?["beforeBytes"] as? NSNumber)?.uint64Value == 10_917_134_336
      && (annotatedObject?["error"] as? [String: String]) == ["code": "no_action", "message": "什么都没做"] && annotatedObject?.count == 5 && annotated.hasSuffix("}\n"),
      "a failed result gains the error object and keeps every key and value it had")
check(CLIFailure.annotate("not json", code: "x", message: "y") == "not json" && CLIFailure.annotate("[1]", code: "x", message: "y") == "[1]",
      "text that is not a JSON object is passed through unchanged")

let gibibyte: UInt64 = 1_073_741_824
let budgetNow = Date(timeIntervalSince1970: 100_000)
func budget(_ used: UInt64?, limit: UInt64? = 5 * gibibyte, last: Date? = nil, backoff: Date? = nil, manual: Bool = false) -> BudgetDecision {
    MemoryBudget.decision(usedBytes: used, budgetBytes: limit, lastReclaimAt: last, backoffUntil: backoff, now: budgetNow, manual: manual)
}
check(CarePolicy().memoryBudgetBytes == nil && CarePolicy().idleMinutes == 10 && budget(15 * gibibyte, limit: nil) == .off,
      "no budget by default: nothing is closed or reclaimed automatically")
check(budget(nil) == .unreadable && budget(5 * gibibyte - 1) == .under && budget(5 * gibibyte) == .reclaim,
      "reclaim when used reaches the budget; an unreadable reading never triggers")
check(budget(6 * gibibyte, last: budgetNow.addingTimeInterval(-479)) == .cooling(until: budgetNow.addingTimeInterval(1))
      && budget(6 * gibibyte, last: budgetNow.addingTimeInterval(-480)) == .reclaim, "two reclaims are at least 8 minutes apart")
check(MemoryBudget.backoffUntil(afterBytes: 5 * gibibyte, budgetBytes: 5 * gibibyte, now: budgetNow) == budgetNow.addingTimeInterval(1800)
      && MemoryBudget.backoffUntil(afterBytes: 5 * gibibyte - 1, budgetBytes: 5 * gibibyte, now: budgetNow) == nil
      && MemoryBudget.backoffUntil(afterBytes: nil, budgetBytes: 5 * gibibyte, now: budgetNow) == nil
      && MemoryBudget.backoffUntil(afterBytes: 9 * gibibyte, budgetBytes: nil, now: budgetNow) == nil,
      "a reclaim that ends at or above the budget starts a 30-minute back-off")
check([0, 1, 2, 3, 4, 5, 5000].map(MemoryBudget.backoff(misses:)) == [1800, 1800, 3600, 7200, 14_400, 14_400, 14_400]
      && budget(6 * gibibyte, backoff: budgetNow.addingTimeInterval(14_400)) == .backoff(until: budgetNow.addingTimeInterval(14_400)),
      "reclaims that keep ending over the budget wait twice as long each time, up to four hours")
check(budget(6 * gibibyte, last: budgetNow.addingTimeInterval(-600), backoff: budgetNow.addingTimeInterval(1)) == .backoff(until: budgetNow.addingTimeInterval(1))
      && budget(6 * gibibyte, last: budgetNow.addingTimeInterval(-1800), backoff: budgetNow) == .reclaim, "back-off holds until its time and then releases")
check(budget(6 * gibibyte, last: budgetNow.addingTimeInterval(-10), backoff: budgetNow.addingTimeInterval(900), manual: true) == .reclaim
      && budget(4 * gibibyte, manual: true) == .under, "an explicit request skips interval and back-off but still needs used ≥ budget")
check(budget(6 * gibibyte, last: budgetNow.addingTimeInterval(3600)) == .reclaim
      && budget(6 * gibibyte, backoff: budgetNow.addingTimeInterval(86_400)) == .reclaim, "times from a changed clock cannot block the guard indefinitely")
var budgetSchedule = BudgetSchedule()
check(!budgetSchedule.due(usedBytes: 6 * gibibyte, budgetBytes: 5 * gibibyte, uptime: 100)
      && !budgetSchedule.due(usedBytes: 6 * gibibyte, budgetBytes: 5 * gibibyte, uptime: 109)
      && budgetSchedule.due(usedBytes: 6 * gibibyte, budgetBytes: 5 * gibibyte, uptime: 110), "the resident guard needs ten seconds at or above the budget")
check(!budgetSchedule.due(usedBytes: 4 * gibibyte, budgetBytes: 5 * gibibyte, uptime: 112)
      && !budgetSchedule.due(usedBytes: 6 * gibibyte, budgetBytes: 5 * gibibyte, uptime: 114)
      && !budgetSchedule.due(usedBytes: nil, budgetBytes: 5 * gibibyte, uptime: 130)
      && !budgetSchedule.due(usedBytes: 6 * gibibyte, budgetBytes: nil, uptime: 140), "a reading below the budget, an unreadable one or no budget resets the evidence")
budgetSchedule.reset(); budgetSchedule.wait(until: 700)
_ = budgetSchedule.due(usedBytes: 6 * gibibyte, budgetBytes: 5 * gibibyte, uptime: 200)
check(!budgetSchedule.due(usedBytes: 6 * gibibyte, budgetBytes: 5 * gibibyte, uptime: 699)
      && budgetSchedule.due(usedBytes: 6 * gibibyte, budgetBytes: 5 * gibibyte, uptime: 700), "after an attempt the guard stays quiet until the time it was told to wait for")

// Allowlist identity: name, system root and owner must all match; anything else is never signalled.
func reclaimIdentity(_ pid: Int32, _ path: String, uid: UInt32 = 501, start: UInt64 = 1) -> ProcessIdentity {
    ProcessIdentity(pid: pid, startSeconds: start, startMicroseconds: 0, executablePath: path, userID: uid)
}
check(ReclaimAllowlist.names.count == 156 && ["suggestd", "Shortcuts Events", "Messages Assistant Extension", "com.apple.Safari.History"].allSatisfy(ReclaimAllowlist.names.contains)
      && !["Finder", "Dock", "WindowServer", "loginwindow", "launchd", "LiteGauge", "memory_pressure"].contains(where: ReclaimAllowlist.names.contains),
      "the allowlist is the fixed set of idle on-demand agents")
check(ReclaimAllowlist.permits(reclaimIdentity(700, "/usr/libexec/suggestd"), userID: 501)
      && ReclaimAllowlist.permits(reclaimIdentity(700, "/System/Library/PrivateFrameworks/Translation.framework/translationd"), userID: 501)
      && ReclaimAllowlist.permits(reclaimIdentity(700, "/System/Volumes/Preboot/Cryptexes/App/System/Library/x/com.apple.Safari.History"), userID: 501),
      "an allowlisted name under a system root, owned by the user, is a candidate")
check(["/Applications/Fake.app/Contents/MacOS/suggestd", "/tmp/suggestd", "/Systemx/suggestd", "/usr/libexecx/suggestd", "/usr/local/bin/suggestd",
       "/Users/u/System/suggestd", "/usr/libexec/../../tmp/suggestd", "suggestd", "/usr/libexec/Finder", "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder"]
      .allSatisfy { !ReclaimAllowlist.permits(reclaimIdentity(700, $0), userID: 501) }, "a matching name outside the system roots, or a system binary off the list, is not a candidate")
check(!ReclaimAllowlist.permits(reclaimIdentity(700, "/usr/libexec/suggestd", uid: 0), userID: 501)
      && !ReclaimAllowlist.permits(reclaimIdentity(700, "/usr/libexec/suggestd", uid: 502), userID: 501)
      && !ReclaimAllowlist.permits(reclaimIdentity(1, "/usr/libexec/suggestd"), userID: 501)
      && !ReclaimAllowlist.permits(reclaimIdentity(getpid(), "/usr/libexec/suggestd"), userID: 501), "another owner, launchd and this process are never candidates")
let sweepRows = [observation(700, "/usr/libexec/suggestd", memory: 30), observation(701, "/usr/libexec/proactived", memory: 20),
                 observation(702, "/usr/libexec/translationd", memory: 10), observation(703, "/usr/libexec/routined", memory: 5),
                 observation(704, "/Applications/Fake.app/Contents/MacOS/suggestd", memory: 99), observation(705, "/usr/libexec/parsecd", memory: 1)]
check(ReclaimSweep.candidates(sweepRows + [observation(706, "/usr/libexec/suggestd", uid: 0)], userID: 501).map(\.identity.pid) == [700, 701, 702, 703, 705],
      "candidates are filtered by identity and listed largest first")
var liveIdentities: [Int32: ProcessIdentity] = [
    700: sweepRows[0].identity,                                                    // unchanged: gets the signal and exits
    701: reclaimIdentity(701, "/Applications/Other.app/Contents/MacOS/proactived"), // pid now runs another executable
    702: reclaimIdentity(702, "/usr/libexec/translationd", uid: 0),                 // same path, different owner
    703: reclaimIdentity(703, "/usr/libexec/routined", start: 9),                   // pid reused: different start time
    704: sweepRows[4].identity, 705: sweepRows[5].identity]                         // 705 gets the signal and keeps running
var signalled: [Int32] = []
let swept = ReclaimSweep.terminate(sweepRows, userID: 501, identity: { liveIdentities[$0] },
    send: { pid in signalled.append(pid); if pid == 700 { liveIdentities[pid] = nil }; return 0 }, settle: 0.3)
check(signalled == [700, 705] && swept.map(\.result) == ["exited", "identity_changed", "identity_changed", "identity_changed", "not_allowed", "still_running"],
      "a changed path, owner or start time, or a path off the allowlist, gets no signal; a survivor is signalled once and left running")
var goneSignals = 0
check(ReclaimSweep.terminate([sweepRows[0]], userID: 501, identity: { _ in nil }, send: { _ in goneSignals += 1; return 0 }, settle: 0).first?.result == "identity_changed"
      && goneSignals == 0, "a process that already exited is not signalled")
check(ReclaimSweep.terminate([sweepRows[0]], userID: 501, identity: { _ in sweepRows[0].identity }, send: { _ in EPERM }, settle: 0).first?.result == "error"
      && ReclaimSweep.terminate([sweepRows[0]], userID: 501, identity: { _ in sweepRows[0].identity }, send: { _ in 0 }, settle: 5, shouldStop: { true }).first?.result == "not_attempted",
      "a refused signal is reported; a stop request sends nothing further")
// A real bystander process: not on the list, so the real sweep (real kill) leaves it running.
let bystander = spawn("/bin/sleep", ["30"])
let bystanderRow = NativeProcessReader.observation(bystander)!
check(ReclaimSweep.candidates([bystanderRow], userID: getuid()).isEmpty
      && ReclaimSweep.terminate([bystanderRow], userID: getuid(), settle: 0.2).map(\.result) == ["not_allowed"] && CLIProcess.isAlive(bystander),
      "a real process outside the allowlist receives no signal")
let orphanRows = [ProcessObservation(identity: reclaimIdentity(800, PressureReclaim.tool), parentPID: 1, footprintBytes: 1, cpuNanoseconds: 0, observedUptime: 1),
                  ProcessObservation(identity: reclaimIdentity(801, PressureReclaim.tool), parentPID: 4242, footprintBytes: 1, cpuNanoseconds: 0, observedUptime: 1),
                  ProcessObservation(identity: reclaimIdentity(802, PressureReclaim.tool, uid: 0), parentPID: 1, footprintBytes: 1, cpuNanoseconds: 0, observedUptime: 1),
                  ProcessObservation(identity: bystanderRow.identity, parentPID: 1, footprintBytes: 1, cpuNanoseconds: 0, observedUptime: 1)]
var orphanSignals: [Int32] = []
check(PressureReclaim.reapOrphans(orphanRows, userID: 501, send: { orphanSignals.append($0); return 0 }) == 1 && orphanSignals == [800],
      "only this user's orphaned pressure tool is ended; one with a live parent or another owner is left alone")
kill(bystander, SIGKILL); _ = waitpid(bystander, nil, 0)

// Pressure reclaim owns a child process. A long sleeper stands in for memory_pressure: whatever ends the run, the child is gone.
func childGone(_ outcome: PressureOutcome) -> Bool { outcome.childPID.map { !CLIProcess.isAlive($0) } ?? false }
check(PressureReclaim.arguments == ["-Q", "-l", "warn"] && PressureReclaim.tool == "/usr/bin/memory_pressure"
      && PressureReclaim.holdSeconds == 12 && PressureReclaim.limitSeconds == 100 && PressureReclaim.pollSeconds == 1,
      "the pressure tool, its arguments, the 12-second hold and the 100-second limit are fixed")
var spawnedWhileNotNormal = false
for level in [Int32(2), 4, 0] {
    let skipped = PressureReclaim.run(executable: "/bin/sleep", arguments: ["300"], level: { level })
    spawnedWhileNotNormal = spawnedWhileNotNormal || skipped.status != "skipped" || skipped.performed || skipped.childPID != nil
}
let unreadablePressure = PressureReclaim.run(executable: "/bin/sleep", arguments: ["300"], level: { nil })
check(!spawnedWhileNotNormal && unreadablePressure.status == "skipped" && !unreadablePressure.performed,
      "pressure that is not normal, or unreadable, skips the step without starting the tool")
let timedOut = PressureReclaim.run(executable: "/bin/sleep", arguments: ["300"], hold: 0.2, limit: 0.5, poll: 0.1, grace: 3, level: { 1 })
check(timedOut.status == "not_reached" && timedOut.performed && !timedOut.reachedWarn && !timedOut.forced && timedOut.seconds < 4 && childGone(timedOut),
      "the time limit ends the child when warn is never reached")
var levelReads = 0
let held = PressureReclaim.run(executable: "/bin/sleep", arguments: ["300"], hold: 0.3, limit: 10, poll: 0.1, grace: 3,
                               level: { levelReads += 1; return levelReads > 3 ? 2 : 1 })
check(held.status == "completed" && held.reachedWarn && held.seconds >= 0.3 && held.seconds < 5 && childGone(held),
      "reaching warn holds for the set time, then the child is ended")
var stopReads = 0
let interruptedRun = PressureReclaim.run(executable: "/bin/sleep", arguments: ["300"], hold: 12, limit: 100, poll: 0.1, grace: 3,
                                         level: { 1 }, shouldStop: { stopReads += 1; return stopReads > 3 })
check(interruptedRun.status == "interrupted" && interruptedRun.performed && interruptedRun.seconds < 4 && childGone(interruptedRun),
      "an interrupt (SIGINT/SIGTERM of the command, App quit) ends the child at once")
let stubbornChild = PressureReclaim.run(executable: "/bin/sh", arguments: ["-c", "trap '' TERM; exec /bin/sleep 300"],
                                        hold: 0.2, limit: 0.5, poll: 0.1, grace: 0.4, level: { 1 })
check(stubbornChild.forced && childGone(stubbornChild), "a child that ignores SIGTERM is killed and reaped, never left behind")
let shortChild = PressureReclaim.run(executable: "/bin/sleep", arguments: ["0.2"], hold: 5, limit: 10, poll: 0.1, grace: 3, level: { 1 })
check(shortChild.status == "ended_early" && childGone(shortChild) && shortChild.seconds < 4, "a tool that exits by itself is reaped and reported")
let missingTool = PressureReclaim.run(executable: "/nonexistent/memory_pressure", level: { 1 })
check(missingTool.status == "failed" && !missingTool.performed && missingTool.childPID == nil, "a tool that cannot start is a failure, not a success")
// The CLI and the App ignore SIGTERM themselves; the child must still start with default handling.
signal(SIGTERM, SIG_IGN)
let inheritedIgnore = PressureReclaim.run(executable: "/bin/sleep", arguments: ["300"], hold: 0.2, limit: 0.3, poll: 0.1, grace: 3, level: { 1 })
signal(SIGTERM, SIG_DFL)
check(!inheritedIgnore.forced && childGone(inheritedIgnore), "the child does not inherit the caller's ignored SIGTERM")

// Results: zero actions are never a success; the budget verdict follows the reading after the reclaim.
func reading(_ gib: Double) -> ReclaimReading { ReclaimReading(usedBytes: MemoryBudget.bytes(gib: gib), compressedBytes: gibibyte, pressure: "正常") }
let skippedPressure = PressureOutcome(status: "skipped", performed: false, reachedWarn: false, seconds: 0, reason: "skipped")
let ranPressure = PressureOutcome(status: "completed", performed: true, reachedWarn: true, seconds: 40, reason: "ran")
let nothingDone = ReclaimResult(dryRun: false, trigger: "cli", before: reading(7.5), after: reading(7.5),
                                processes: [ReclaimSweep.target(sweepRows[0], result: "identity_changed")], pressure: skippedPressure)
let nothingJSON = object(try CLIOutput.json(nothingDone, pretty: false))
check(nothingDone.status == "no_action" && !nothingDone.ok && !nothingDone.acted && nothingJSON["ok"] as? Bool == false
      && nothingJSON["status"] as? String == "no_action" && nothingJSON["signalledCount"] as? Int == 0 && nothingDone.message.hasPrefix("本次处理 0 项"),
      "a reclaim that signalled nothing and skipped pressure is no_action, not a success")
let previewed = ReclaimResult(dryRun: true, trigger: "cli", before: reading(7.5), after: nil,
                              processes: sweepRows.prefix(2).map { ReclaimSweep.target($0, result: "candidate") }, pressure: PressureReclaim.preview(level: 1))
let previewJSON = object(try CLIOutput.json(previewed, pretty: false))
check(previewed.status == "preview" && previewed.ok && !previewed.acted && previewJSON["candidateCount"] as? Int == 2
      && previewJSON["signalledCount"] as? Int == 0 && previewJSON["afterBytes"] is NSNull && (previewJSON["pressure"] as? [String: Any])?["performed"] as? Bool == false
      && PressureReclaim.preview(level: 2).status == "skipped", "a dry run lists candidates and performs nothing")
let reclaimed = ReclaimResult(dryRun: false, trigger: "budget", before: reading(7.5), after: reading(4.8),
                              processes: [ReclaimSweep.target(sweepRows[0], result: "exited"), ReclaimSweep.target(sweepRows[5], result: "still_running")],
                              pressure: ranPressure, budgetBytes: 5 * gibibyte)
let reclaimedJSON = object(try CLIOutput.json(reclaimed, pretty: false))
check(reclaimed.status == "completed" && reclaimed.ok && reclaimed.stillOverBudget == false && reclaimedJSON["exitedCount"] as? Int == 1
      && reclaimedJSON["stillRunningCount"] as? Int == 1 && reclaimedJSON["beforeBytes"] as? UInt64 == MemoryBudget.bytes(gib: 7.5)
      && reclaimedJSON["compressedAfterBytes"] as? UInt64 == gibibyte && reclaimed.message.contains("7.50 GiB → 4.80 GiB") && reclaimed.message.contains("已低于预算"),
      "a completed reclaim reports before/after used memory, compressor, and how many processes ended")
let stillOver = ReclaimResult(dryRun: false, trigger: "budget", before: reading(7.5), after: reading(5.6), processes: [], pressure: ranPressure, budgetBytes: 5 * gibibyte)
check(stillOver.stillOverBudget == true && stillOver.message.contains("仍高于预算") && stillOver.headline.contains("仍高于预算"),
      "ending above the budget says the remainder is the system or apps in use")
let interruptedResult = ReclaimResult(dryRun: false, trigger: "cli", before: reading(7.5), after: reading(7.4), processes: [],
    pressure: PressureOutcome(status: "interrupted", performed: true, reachedWarn: false, seconds: 3, reason: "interrupted"), budgetBytes: 5 * gibibyte)
check(interruptedResult.status == "interrupted" && !interruptedResult.ok, "an interrupted reclaim is not a success")
check(interruptedResult.stillOverBudget == true && interruptedResult.nextAutomaticWait == MemoryBudget.minimumInterval
      && stillOver.nextAutomaticWait == MemoryBudget.backoffInterval && reclaimed.nextAutomaticWait == MemoryBudget.minimumInterval,
      "only a completed reclaim that stays over budget makes the resident guard back off")
check(CareRunResult(ok: true, report: browserReport, actions: [], message: "reclaimed", reclaim: reclaimed).status == "completed"
      && CareRunResult(ok: false, report: browserReport, actions: [], message: "none", reclaim: nothingDone).status == "no_action",
      "a one-click run counts a real reclaim, and still reports no_action when nothing was done")

// Budget and app list live in the existing policy store; reclaims in the existing history.
try FileManager.default.removeItem(at: careDirectory.appendingPathComponent("care-policy.json"))
let freshBudgetPolicy = try careStore.policy()
check(freshBudgetPolicy.memoryBudgetBytes == nil, "a fresh policy has no budget")
try careStore.setEnabled(true); try careStore.setBudget(5 * gibibyte)
let savedBudgetPolicy = try careStore.policy()
check(savedBudgetPolicy.memoryBudgetBytes == 5 * gibibyte && savedBudgetPolicy.enabled, "the budget persists alongside the existing policy")
try MemoryReclaim.record(stillOver, store: careStore, summaryPrefix: "前缀\n")
var recordedJournal = try careStore.journal()
check(recordedJournal.reclaims?.count == 1 && recordedJournal.reclaims?.last?.trigger == "budget" && recordedJournal.lastReclaimAt != nil
      && recordedJournal.reclaimBackoffUntil != nil && recordedJournal.summary.hasPrefix("前缀\n") && recordedJournal.summary.contains("仍高于预算")
      && recordedJournal.points.count == 1, "a reclaim is appended to the existing history and becomes the latest result")
let missStore = CareStore(directory: careDirectory.appendingPathComponent("misses", isDirectory: true))
func recordedBackoff(_ result: ReclaimResult) throws -> Double {
    try MemoryReclaim.record(result, store: missStore)
    let journal = try missStore.journal()
    guard let until = journal.reclaimBackoffUntil, let at = journal.reclaims?.last?.at else { return 0 }
    return until.timeIntervalSince(at).rounded()
}
let growingBackoffs = [try recordedBackoff(stillOver), try recordedBackoff(stillOver), try recordedBackoff(stillOver)]
let backoffAfterSuccess = [try recordedBackoff(reclaimed), try recordedBackoff(stillOver)]
check(growingBackoffs == [1800, 3600, 7200] && backoffAfterSuccess == [0, 1800], "a run of misses lengthens the back-off; getting under the budget starts over")
try missStore.setBudget(6 * gibibyte)
let backoffAfterNewBudget = try recordedBackoff(stillOver)
check(backoffAfterNewBudget == 1800, "a new budget forgets earlier misses")
try careStore.setBudget(6 * gibibyte)
let rebudgetedJournal = try careStore.journal(), rebudgetedPolicy = try careStore.policy()
check(rebudgetedJournal.reclaimBackoffUntil == nil && rebudgetedPolicy.memoryBudgetBytes == 6 * gibibyte, "a new budget starts without the old back-off")
try MemoryReclaim.record(reclaimed, store: careStore)
try MemoryReclaim.record(interruptedResult, store: careStore)
recordedJournal = try careStore.journal()
check(recordedJournal.reclaims?.count == 3 && recordedJournal.reclaimBackoffUntil == nil, "a reclaim that ends under the budget leaves no back-off")
for _ in 0..<25 { try MemoryReclaim.record(reclaimed, store: careStore) }
let boundedJournal = try careStore.journal()
check(boundedJournal.reclaims?.count == 20, "reclaim history is bounded to the newest twenty")
try careStore.setBudget(nil)
let budgetOffPolicy = try careStore.policy()
check(budgetOffPolicy.memoryBudgetBytes == nil && budgetOffPolicy.enabled, "turning the budget off keeps the rest of the policy")
// The switch (menu, settings window, `care budget on | off`): off remembers the number, on restores it.
check(budgetOffPolicy.pausedBudgetBytes == 6 * gibibyte, "turning the budget off remembers its number")
try careStore.setBudgetEnabled(true, totalBytes: 16 * gibibyte)
let switchedOnPolicy = try careStore.policy()
check(switchedOnPolicy.memoryBudgetBytes == 6 * gibibyte && switchedOnPolicy.pausedBudgetBytes == nil, "the switch restores the last budget")
try careStore.setBudgetEnabled(true, totalBytes: 16 * gibibyte)
let switchedOnAgain = try careStore.policy()
check(switchedOnAgain.memoryBudgetBytes == 6 * gibibyte, "switching on when already on changes nothing")
try careStore.setBudgetEnabled(false); try careStore.setBudgetEnabled(false)
let switchedOffPolicy = try careStore.policy()
check(switchedOffPolicy.memoryBudgetBytes == nil && switchedOffPolicy.pausedBudgetBytes == 6 * gibibyte, "switching off twice still remembers the number")
let firstSwitchDirectory = careDirectory.appendingPathComponent("first-switch", isDirectory: true)
let firstSwitchStore = CareStore(directory: firstSwitchDirectory)
try firstSwitchStore.setBudgetEnabled(true, totalBytes: 16 * gibibyte)
let firstSwitchPolicy = try firstSwitchStore.policy()
check(firstSwitchPolicy.memoryBudgetBytes == 8 * gibibyte, "the first switch-on uses half of this Mac's memory")
check(MemoryBudget.suggested(totalBytes: 16 * gibibyte) == 8 * gibibyte && MemoryBudget.suggested(totalBytes: gibibyte) == gibibyte
      && MemoryBudget.choices(totalBytes: 16 * gibibyte, current: nil) == [4, 5, 6, 8, 10, 12].map { $0 * gibibyte }
      && MemoryBudget.choices(totalBytes: 16 * gibibyte, current: MemoryBudget.bytes(gib: 4.8)).count == 7
      && MemoryBudget.choices(totalBytes: 8 * gibibyte, current: 4 * gibibyte) == [2, 3, 4, 5, 6].map { $0 * gibibyte }
      && MemoryBudget.label(5 * gibibyte) == "5 GiB" && MemoryBudget.label(MemoryBudget.bytes(gib: 4.8)) == "4.8 GiB",
      "the budget choices scale with this Mac's memory and always include the one in force")
// Closing apps automatically is its own switch: off, a budget run only sweeps and reclaims.
var displayOnly = CarePolicy(); displayOnly.memoryBudgetBytes = 5 * gibibyte
let beforeDisplay = displayOnly
displayOnly.linkSpeedsEnabled = false; displayOnly.menuBarClockEnabled = false; displayOnly.menuBarAirEnabled = true
displayOnly.menuBarMiniEnabled = false; displayOnly.menuBarPowerEnabled = false; displayOnly.dockIconEnabled = false
var protectedMore = beforeDisplay; protectedMore.protectedApps = ["com.example.App"]
var idleChanged = beforeDisplay; idleChanged.budgetIdleMinutes = 30
check(displayOnly != beforeDisplay && displayOnly.withoutDisplaySwitches == beforeDisplay.withoutDisplaySwitches
      && ![CarePolicy(), protectedMore, idleChanged].contains { $0.withoutDisplaySwitches == beforeDisplay.withoutDisplaySwitches },
      "display switches leave automatic handling unchanged; budget, protection and idle time do not")
check(CarePolicy().closesAppsAutomatically && CarePolicy().automaticAction.contains("关闭不在前台且 10 分钟没到过前台"), "automatic runs close idle apps unless told not to")
try firstSwitchStore.setBudgetClosesApps(false)
let keepAppsPolicy = try firstSwitchStore.policy()
check(!keepAppsPolicy.closesAppsAutomatically && keepAppsPolicy.memoryBudgetBytes == 8 * gibibyte && keepAppsPolicy.automaticAction.hasSuffix("不关闭应用"),
      "keep-apps leaves the budget on and stops automatic closing")
try firstSwitchStore.setBudgetClosesApps(true)
let closeAppsPolicy = try firstSwitchStore.policy()
check(closeAppsPolicy.budgetClosesApps == nil, "close-apps returns to the default")
try? FileManager.default.removeItem(at: firstSwitchDirectory)
try careStore.setIdleMinutes(3)
let idlePolicy = try careStore.policy()
check(idlePolicy.idleMinutes == 3 && idlePolicy.enabled, "the idle window persists")
let legacyJournal = try JSONDecoder().decode(CareJournal.self, from: Data("{\"points\":{},\"events\":[],\"summary\":\"old\"}".utf8))
check(legacyJournal.reclaims == nil && legacyJournal.lastReclaimAt == nil && migratedLegacyPolicy.memoryBudgetBytes == nil, "history and policy written by earlier versions stay readable")

// care plan: at or above the budget it states what happens next and what the memory is made of.
func budgetDiagnosis(_ groups: [ResourceGroup], used: Double, wired: Double, compressed: Double) -> ResourceDiagnosis {
    let system = MetricsSnapshot(sampledAt: careNow, cpuPercent: 5, memory: MemoryReading(totalBytes: 16 * gibibyte,
        usedBytes: MemoryBudget.bytes(gib: used), compressedBytes: MemoryBudget.bytes(gib: compressed), swapUsedBytes: 0,
        pressureLevel: .normal, wiredBytes: MemoryBudget.bytes(gib: wired)), disk: fixtureDisk, errors: [])
    return ResourceDiagnosis(sampledAt: careNow, system: system, sampleSeconds: 1, groups: groups, enumeratedProcessCount: groups.count,
                             unreadableIdentityCount: 0, errors: [])
}
let budgetPolicy = CarePolicy(enabled: true, memoryBudgetBytes: 5 * gibibyte)
let workGroups = [careGroup("Shadowrocket", memory: 170 * 1_048_576), careGroup("Ghostty", memory: 560 * 1_048_576),
                  careGroup("Claude", memory: 280 * 1_048_576), careGroup("Tiny", memory: 20 * 1_048_576)]
let overPlan = CarePlanner.report(budgetDiagnosis(workGroups, used: 6.2, wired: 2.3, compressed: 1.1), policy: budgetPolicy,
                                  journal: CareJournal(), context: careContext, now: careNow)
check(overPlan.suggestions.first?.kind == "budget" && overPlan.suggestions.first?.state == "reclaim" && overPlan.lines[0].contains("6.20 GiB")
      && overPlan.lines[0].contains("5.00 GiB") && overPlan.suggestions[1].kind == "composition" && overPlan.lines[1].contains("系统层（内核与驱动）2.30 GiB")
      && overPlan.lines[1].contains("压缩器 1.10 GiB") && overPlan.lines[1].contains("Ghostty") && overPlan.lines[1].contains("Claude")
      && !overPlan.lines[1].contains("Tiny") && overPlan.lines.count >= 3 && overPlan.lines[2].hasPrefix("Shadowrocket"),
      "an exceeded budget leads the plan with the next step and the composition, ahead of the retained-service line")
check(overPlan.ready.isEmpty && overPlan.actionable.count == 1, "a due reclaim is actionable without posing as a service action")
var backedOff = CareJournal()
backedOff.reclaims = [ReclaimEvent(at: careNow.addingTimeInterval(-600), trigger: "budget", ok: true, status: "completed", acted: true, message: "m",
    beforeBytes: 7 * gibibyte, afterBytes: MemoryBudget.bytes(gib: 5.9), compressedBeforeBytes: nil, compressedAfterBytes: nil, signalledCount: 3, exitedCount: 3,
    pressureStatus: "completed", budgetBytes: 5 * gibibyte)]
backedOff.reclaimBackoffUntil = careNow.addingTimeInterval(1200)
let backoffPlan = CarePlanner.report(budgetDiagnosis(workGroups, used: 6.0, wired: 1.5, compressed: 0.5), policy: budgetPolicy,
                                     journal: backedOff, context: careContext, now: careNow)
check(backoffPlan.suggestions.first?.state == "wait" && backoffPlan.lines[0].contains("上次回收后仍高于预算") && backoffPlan.actionable.isEmpty
      && backoffPlan.lines[1].contains("上次回收后仍为 5.90 GiB") && backoffPlan.lines[1].contains("主要来自系统层、受保护的应用和刚用过的应用"),
      "after a reclaim that stayed over budget the plan says the rest is the system layer, protected apps and apps just used")
check(CarePlanner.report(budgetDiagnosis(workGroups, used: 6.0, wired: 1.5, compressed: 0.5), policy: budgetPolicy, journal: backedOff,
                         context: careContext, now: careNow, batch: true).actionable.count == 1, "an explicit run may reclaim during the back-off")
var interruptedAfter = backedOff
interruptedAfter.reclaims?.append(ReclaimEvent(at: careNow.addingTimeInterval(-30), trigger: "cli", ok: false, status: "interrupted", acted: true, message: "m",
    beforeBytes: 6 * gibibyte, afterBytes: 6 * gibibyte, compressedBeforeBytes: nil, compressedAfterBytes: nil, signalledCount: 1, exitedCount: 0,
    pressureStatus: "interrupted", budgetBytes: 5 * gibibyte))
check(CarePlanner.report(budgetDiagnosis(workGroups, used: 6.0, wired: 1.5, compressed: 0.5), policy: budgetPolicy, journal: interruptedAfter,
                         context: careContext, now: careNow).lines[1].contains("上次回收后仍为 5.90 GiB"), "an interrupted attempt does not replace the last completed reclaim's finding")
var cooledDown = CareJournal()
cooledDown.reclaims = [ReclaimEvent(at: careNow.addingTimeInterval(-60), trigger: "cli", ok: true, status: "completed", acted: true, message: "m",
    beforeBytes: 7 * gibibyte, afterBytes: 4 * gibibyte, compressedBeforeBytes: nil, compressedAfterBytes: nil, signalledCount: 1, exitedCount: 1,
    pressureStatus: "completed", budgetBytes: 5 * gibibyte)]
check(CarePlanner.report(budgetDiagnosis(workGroups, used: 5.5, wired: 3.0, compressed: 0.4), policy: budgetPolicy, journal: cooledDown,
                         context: careContext, now: careNow).lines.prefix(2).joined().contains("不足 8 分钟")
      && CarePlanner.report(budgetDiagnosis(workGroups, used: 5.5, wired: 3.0, compressed: 0.4), policy: budgetPolicy, journal: cooledDown,
                            context: careContext, now: careNow).lines[1].contains("占用主要来自系统层"),
      "inside the interval the plan gives the wait; a mostly-system footprint is named as such")
let underPlan = CarePlanner.report(budgetDiagnosis(workGroups, used: 4.9, wired: 2.3, compressed: 1.1), policy: budgetPolicy, journal: CareJournal(), context: careContext, now: careNow)
let noBudgetPlan = CarePlanner.report(budgetDiagnosis(workGroups, used: 9, wired: 2.3, compressed: 1.1), policy: enabledCare, journal: CareJournal(), context: careContext, now: careNow)
check(!underPlan.suggestions.contains { $0.kind != nil } && !noBudgetPlan.suggestions.contains { $0.kind != nil } && noBudgetPlan.actionable.isEmpty,
      "under the budget, or without one, the plan is unchanged")
let wiredJSON = object(try CLIOutput.json(budgetDiagnosis([], used: 6, wired: 2.5, compressed: 1).system, pretty: false))["memory"] as? [String: Any] ?? [:]
check(wiredJSON["wiredBytes"] as? UInt64 == MemoryBudget.bytes(gib: 2.5) && memJSON["wiredBytes"] is NSNull && (second.memory?.wiredBytes ?? 0) > 0
      && second.memory!.wiredBytes! <= second.memory!.usedBytes, "memory JSON carries the wired system layer; live reading is part of used")

// 0.5.1 unified closure: everything may be closed except what is protected.
let defaultProtection = AppProtection()
check(["com.mitchellh.ghostty", "com.googlecode.iterm2", "com.apple.Terminal", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm",
       "com.anthropic.claudefordesktop", "com.openai.codex", AppIdentity.bundleID, "com.liguangming.Shadowrocket", "org.pqrs.Karabiner-Menu",
       "org.pqrs.Karabiner-Elements.Settings", "com.sangfor.aTrust", "com.infogo.asm.client"]
      .allSatisfy { defaultProtection.rule(bundleID: $0)?.source == "builtin" }, "terminals, Claude, Codex, LiteGauge, Shadowrocket, Karabiner, aTrust and ASM are protected by default")
check(["com.google.Chrome", "com.apple.Safari", "com.apple.Music", "com.apple.mail", "com.tencent.xinWeChat", "com.openai.chat", "com.apple.TextEdit",
       "org.pqrsx.Tool", "com.mitchellh.ghostty.other", "dev.kdrag0n.MacVirt", "company.thebrowser.dia"]
      .allSatisfy { defaultProtection.rule(bundleID: $0) == nil }, "browsers, Apple apps, chat apps and OrbStack are ordinary apps; a prefix does not leak to look-alike ids")
check(defaultProtection.rule(bundleID: "COM.MITCHELLH.GHOSTTY") != nil && AppProtection.matches("org.pqrs.*", bundleID: "org.pqrs")
      && defaultProtection.rule(bundleID: nil, executableName: "yabai") != nil && defaultProtection.rule(bundleID: nil, executableName: "skhd") != nil
      && defaultProtection.rule(bundleID: nil, executableName: "yabai2") == nil, "bundle ids compare without case; yabai and skhd are protected by name")
check(["com.mitchellh.ghostty", "com.apple.Terminal", "com.anthropic.claudefordesktop", "com.openai.codex", AppIdentity.bundleID,
       "com.liguangming.Shadowrocket", "org.pqrs.Karabiner-Menu"].allSatisfy(AppProtection.locked)
      && !AppProtection.locked(bundleID: "com.sangfor.aTrust") && !AppProtection.locked(bundleID: "com.google.Chrome"), "only aTrust and ASM are removable built-ins")
var editedProtection = AppProtection()
var lockedRemovalRefused = 0
for id in ["com.mitchellh.ghostty", "com.anthropic.claudefordesktop", "com.openai.codex", AppIdentity.bundleID, "com.liguangming.Shadowrocket", "org.pqrs.*", "com.apple.Terminal"] {
    do { _ = try editedProtection.remove(id) } catch { lockedRemovalRefused += 1 }
}
check(lockedRemovalRefused == 7 && editedProtection == AppProtection(), "terminals, Claude, Codex, LiteGauge, Shadowrocket and Karabiner cannot be removed from protection")
let removedATrust = try editedProtection.remove("com.sangfor.aTrustTray"), removedASM = try editedProtection.remove("com.infogo.*")
check(removedATrust == .removedBuiltin("com.sangfor.*") && removedASM == .removedBuiltin("com.infogo.*")
      && editedProtection.rule(bundleID: "com.sangfor.aTrust") == nil && editedProtection.rule(bundleID: "com.infogo.asm") == nil
      && editedProtection.rules.filter(\.removed).map(\.pattern) == ["com.sangfor.*", "com.infogo.*"] && editedProtection.rule(bundleID: "com.mitchellh.ghostty") != nil,
      "removing a removable built-in is remembered and shown as removed; the rest stay in force")
let addedUser = try editedProtection.add("com.example.Editor"), addedPrefix = try editedProtection.add("com.example.suite.*")
let addedAgain = try editedProtection.add("com.example.Editor"), addedBuiltin = try editedProtection.add("com.mitchellh.ghostty")
var onlyASM = AppProtection(), onlyATrust = AppProtection()
_ = try onlyASM.remove("com.sangfor.*"); _ = try onlyATrust.remove("com.infogo.*")
check(AppProtection().defaultKeptText.contains("aTrust") && AppProtection().defaultKeptText.contains("ASM")
      && !onlyASM.defaultKeptText.contains("aTrust") && onlyASM.defaultKeptText.contains("ASM")
      && onlyATrust.defaultKeptText.contains("aTrust") && !onlyATrust.defaultKeptText.contains("ASM")
      && editedProtection.defaultKeptText.isEmpty, "the settings text names only the removable built-ins still protected")
let restoredATrust = try editedProtection.add("com.sangfor.*")
check(addedUser == .added && addedPrefix == .added && addedAgain == .alreadyProtected("用户添加") && addedBuiltin == .alreadyProtected("内置：终端")
      && restoredATrust == .restoredBuiltin && editedProtection.rule(bundleID: "com.sangfor.aTrust") != nil
      && editedProtection.rule(bundleID: "com.example.Editor")?.source == "user" && editedProtection.rule(bundleID: "com.example.suite.Tool")?.source == "user"
      && editedProtection.userAdded == ["com.example.Editor", "com.example.suite.*"] && editedProtection.removedBuiltins == ["com.infogo.*"],
      "user additions, prefixes, duplicates and restoring a removed built-in")
// An app kept by a prefix rule: name the rule instead of claiming the app is not on the list.
var prefixRemovalMessage = ""
do { _ = try editedProtection.remove("com.example.suite.Tool") } catch { prefixRemovalMessage = error.localizedDescription }
check(prefixRemovalMessage.contains("com.example.suite.*") && editedProtection.userAdded == ["com.example.Editor", "com.example.suite.*"]
      && editedProtection.userRules(for: ["com.example.suite.Tool", "COM.example.editor", "com.example.suite.Other"]) == ["com.example.Editor", "com.example.suite.*"]
      && editedProtection.userRules(for: ["com.example.NotListed"]) == ["com.example.NotListed"], "removing an app under a prefix rule points to that rule")
let windowCare = WindowCare()
var windowCareFinished = 0
windowCare.finished = { windowCareFinished += 1 }
let windowRun = windowCare.begin()
let windowRunSeen = windowCare.isHandling && !windowRun.isSet
windowCare.stop()
let windowRunStopped = windowCare.isHandling && windowRun.isSet
windowCare.end(windowRun)
check(windowRunSeen && windowRunStopped && !windowCare.isHandling && windowCareFinished == 1, "a quit can see, stop and wait for a run started from the window")
var unknownRemovalRefused = false, invalidAddRefused = false
do { _ = try editedProtection.remove("com.example.NotListed") } catch { unknownRemovalRefused = true }
do { _ = try editedProtection.add("not a bundle id") } catch { invalidAddRefused = true }
let removedUser = try editedProtection.remove("COM.example.editor")
check(unknownRemovalRefused && invalidAddRefused && removedUser == .removed && editedProtection.rule(bundleID: "com.example.Editor") == nil, "unknown and malformed ids are refused; user entries can be removed")
try careStore.changeProtection { try $0.add("com.example.Keep") }
try careStore.changeProtection { try $0.remove("com.sangfor.*") }
let storedProtection = try careStore.policy()
check(storedProtection.protectedApps == ["com.example.Keep"] && storedProtection.unprotectedBuiltins == ["com.sangfor.*"]
      && storedProtection.protection.rule(bundleID: "com.sangfor.aTrust") == nil && storedProtection.protection.rule(bundleID: "com.example.Keep") != nil
      && storedProtection.memoryBudgetBytes == nil && storedProtection.idleMinutes == 3, "protection changes persist in the existing policy file")
try careStore.resetProtection()
let resetPolicy = try careStore.policy()
check(resetPolicy.protectedApps == nil && resetPolicy.unprotectedBuiltins == nil && resetPolicy.protection == AppProtection()
      && resetPolicy.protection.rule(bundleID: "com.sangfor.aTrust") != nil && resetPolicy.idleMinutes == 3, "reset restores the default protection and nothing else")
let oldAllowListPolicy = try JSONDecoder().decode(CarePolicy.self, from: Data("{\"enabled\":true,\"services\":[\"shadowrocket\"],\"quitAllowedApps\":[\"com.example.Old\"],\"memoryBudgetBytes\":5368709120}".utf8))
check(oldAllowListPolicy.memoryBudgetBytes == 5 * gibibyte && oldAllowListPolicy.protection == AppProtection() && oldAllowListPolicy.idleMinutes == 10,
      "a 0.5.0 policy with the old allow-list still loads; the list is ignored")

// claude / codex commands protect the app that hosts them, however the command was installed.
func node(_ pid: Int32, _ parent: Int32, _ path: String, _ arguments: [String] = []) -> ProcessNode {
    ProcessNode(pid: pid, parentPID: parent, executablePath: path, arguments: arguments)
}
check([node(1, 0, "/Users/u/.local/share/claude/versions/2.1.289"), node(1, 0, "/opt/homebrew/bin/claude"), node(1, 0, "/Users/u/.codex/packages/app-server-daemon/bin/codex"),
       node(1, 0, "/opt/homebrew/bin/node", ["node", "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/cli.js"]),
       node(1, 0, "/opt/homebrew/bin/node", ["codex", "--model", "x"]), node(1, 0, "/Applications/Claude.app/Contents/MacOS/Claude")].allSatisfy(AgentProcesses.isAgent)
      && ![node(1, 0, "/bin/zsh", ["-zsh"]), node(1, 0, "/opt/homebrew/bin/node", ["node", "server.js"]), node(1, 0, "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"),
           node(1, 0, "/usr/bin/vim", ["vim", "a", "b", "claude.md"])].contains(where: AgentProcesses.isAgent),
      "a claude or codex command is recognised by its binary, its wrapper name or its script")
let agentTree = [
    node(100, 1, "/Applications/Ghostty.app/Contents/MacOS/ghostty"), node(101, 100, "/usr/bin/login"), node(102, 101, "/bin/zsh"),
    node(103, 102, "/Users/u/.local/share/claude/versions/2.1.289"),                                    // claude in Ghostty
    node(200, 1, "/Applications/Visual Studio Code.app/Contents/MacOS/Electron"),
    node(201, 200, "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper.app/Contents/MacOS/Code Helper"),
    node(202, 201, "/bin/zsh"), node(203, 202, "/opt/homebrew/bin/node", ["node", "/usr/local/lib/node_modules/@openai/codex/bin/codex.js"]),  // codex in VS Code's terminal
    node(300, 1, "/Applications/Cursor.app/Contents/MacOS/Cursor"), node(301, 300, "/bin/zsh"), node(302, 301, "/usr/bin/vim"),  // an editor without an agent
    node(400, 103, "/Applications/Chromium.app/Contents/MacOS/Chromium"),                               // a browser the claude command started itself
    node(500, 1, "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"),
    node(600, 1, "/Users/u/.codex/packages/app-server-daemon/bin/codex"),                               // daemon without a host app
    node(700, 701, "/bin/zsh"), node(701, 700, "/bin/zsh")]                                             // a parent cycle must not hang
check(AgentProcesses.protectedBundles(agentTree) == ["/Applications/Ghostty.app", "/Applications/Visual Studio Code.app", "/Applications/Chromium.app"],
      "apps hosting a running claude / codex command (terminal or editor) and apps it started are protected; others are not")
let unreadableLink = [node(100, 1, "/Applications/Ghostty.app/Contents/MacOS/ghostty"), node(101, 100, ""), node(102, 101, "/bin/zsh"),
                      node(103, 102, "/Users/u/.local/share/claude/versions/2.1.289")]
check(AgentProcesses.protectedBundles(unreadableLink) == ["/Applications/Ghostty.app"]
      && AgentProcesses.protectedBundles(unreadableLink.filter { $0.pid != 101 }).isEmpty,
      "a root-owned login between the shell and the terminal still links the chain; a missing link would lose the terminal")
let realParents = AgentProcesses.parents()
let realNodes = AgentProcesses.nodes([NativeProcessReader.observation(getppid())!], parents: realParents)
check(realParents[getpid()] == getppid() && realParents[1] != nil && realParents.count > 50
      && realNodes.contains { $0.pid == 1 && $0.executablePath.isEmpty } && realNodes.first { $0.pid == getppid() }?.executablePath.isEmpty == false,
      "the kernel process table links every process, including ones libproc cannot read")
let realArguments = AgentProcesses.arguments(getpid(), limit: 1)
check(realArguments.count == 1 && realArguments[0].hasSuffix("tests") && AgentProcesses.arguments(0).isEmpty, "native argv reading returns this process's argv[0]")

// Choosing targets from the running apps.
let planNow = Date(timeIntervalSince1970: 500_000)
func app(_ pid: Int32, _ name: String, _ id: String?, _ path: String?, kind: String = "regular", uid: UInt32 = 501, mb: UInt64? = 100,
         launched: Double? = -7200, last: Double? = nil, front: Bool = false, exe: String? = nil) -> AppCandidate {
    AppCandidate(pid: pid, bundleID: id, name: name, bundlePath: path, activation: kind, userID: uid, executableName: exe ?? name,
                 launchedAt: launched.map { planNow.addingTimeInterval($0) }, lastForegroundAt: last.map { planNow.addingTimeInterval($0) },
                 frontmost: front, footprintBytes: mb.map { $0 * 1_048_576 }, token: "\(pid):1:0")
}
let runningApps = [
    app(10, "Ghostty", "com.mitchellh.ghostty", "/Applications/Ghostty.app", mb: 500),
    app(11, "Claude", "com.anthropic.claudefordesktop", "/Applications/Claude.app", mb: 600),
    app(12, "ChatGPT", "com.openai.codex", "/Applications/Codex.app", mb: 400),
    app(13, "Shadowrocket", "com.liguangming.Shadowrocket", "/Applications/Shadowrocket.app", kind: "accessory", mb: 80),
    app(14, "轻仪", AppIdentity.bundleID, "/Volumes/Any/LiteGauge.app", kind: "accessory", mb: 17),
    app(15, "Karabiner-Menu", "org.pqrs.Karabiner-Menu", "/Library/Application Support/org.pqrs/Karabiner-Elements/Karabiner-Menu.app", kind: "accessory", mb: 20),
    app(16, "aTrust", "com.sangfor.aTrust", "/Applications/aTrust.app", mb: 150),
    app(17, "Finder", "com.apple.finder", "/System/Library/CoreServices/Finder.app", mb: 100),
    app(18, "Control Center", "com.apple.controlcenter", "/System/Library/CoreServices/ControlCenter.app", kind: "accessory", mb: 120),
    app(19, "Siri", "com.apple.campo", "/System/Applications/Siri AI.app", kind: "accessory", mb: 160),
    app(20, "搜狗输入法", "com.sogou.inputmethod.sogou", "/Library/Input Methods/SogouInput.app", kind: "accessory", mb: 90),
    app(21, "Visual Studio Code", "com.microsoft.VSCode", "/Applications/Visual Studio Code.app", mb: 900),   // hosts a codex command
    app(30, "Google Chrome", "com.google.Chrome", "/Applications/Google Chrome.app", mb: 1100, last: -3600),
    app(31, "Safari", "com.apple.Safari", "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app", mb: 335, last: -120),
    app(32, "Music", "com.apple.Music", "/System/Applications/Music.app", mb: 166),
    app(33, "WeChat", "com.tencent.xinWeChat", "/Applications/WeChat.app", mb: 785, front: true),
    app(34, "Itsycal", "com.mowglii.ItsycalApp", "/Applications/Itsycal.app", kind: "accessory", mb: 30, launched: -300),
    app(35, "System Settings", "com.apple.systempreferences", "/System/Applications/System Settings.app", mb: 120, last: -601),
    app(36, "OrbStack", "dev.kdrag0n.MacVirt", "/Applications/OrbStack.app", kind: "accessory", mb: 50),
    app(37, "NoLaunchDate", "com.example.NoDate", "/Applications/NoDate.app", mb: 40, launched: nil),
    // Never targets on their own: nested helpers, XPC services, extensions, background-only, unidentifiable, another user.
    app(40, "WeChatAppEx", "com.tencent.flue.WeChatAppEx", "/Applications/WeChat.app/Contents/MacOS/WeChatAppEx.app", kind: "accessory"),
    app(41, "Safari Web Content", "com.apple.WebKit.WebContent", nil, kind: "accessory"),
    app(42, "Dock Extra", "com.apple.dock.extra", "/System/Library/CoreServices/Dock.app/Contents/XPCServices/com.apple.dock.extra.xpc", kind: "accessory"),
    app(43, "yabai", nil, nil, kind: "prohibited", exe: "yabai"),
    app(44, "Daemon", "com.example.Daemon", "/Applications/Daemon.app", kind: "prohibited"),
    app(45, "WeChat", nil, "/Applications/WeChat.app"),
    app(46, "Other User", "com.example.Other", "/Applications/Other.app", uid: 502)]
let hostBundles: Set<String> = ["/Applications/Visual Studio Code.app"]
let manualPlan = AppClosurePlanner.plan(runningApps, rules: AppProtection(), agentBundles: hostBundles, userID: 501)
check(manualPlan.targets.map(\.name) == ["Google Chrome", "WeChat", "Safari", "Music", "System Settings", "OrbStack", "NoLaunchDate", "Itsycal"]
      && manualPlan.retained.isEmpty && manualPlan.targetBytes == (1100 + 785 + 335 + 166 + 120 + 50 + 40 + 30) * 1_048_576
      && manualPlan.targets.allSatisfy { $0.result == "candidate" && $0.role == "target" },
      "an explicit run targets every unprotected regular or accessory app, largest first, the frontmost one included")
let protectedReasons = Dictionary(manualPlan.protected.map { ($0.name, $0.reason) }, uniquingKeysWith: { first, _ in first })
check(protectedReasons == ["Ghostty": "builtin", "Claude": "builtin", "ChatGPT": "builtin", "Shadowrocket": "builtin", "轻仪": "self", "Karabiner-Menu": "builtin",
                           "aTrust": "builtin", "Finder": "system", "Control Center": "system", "Siri": "system", "搜狗输入法": "input", "Visual Studio Code": "agent"],
      "terminals, Claude, Codex, Shadowrocket, LiteGauge, Karabiner, aTrust, system interface, input methods and the editor hosting codex are protected")
check(Set(manualPlan.targets.map(\.pid) + manualPlan.protected.map(\.pid)).isDisjoint(with: [40, 41, 42, 43, 44, 45, 46])
      && manualPlan.protected.suffix(3).allSatisfy { $0.reason == "system" },
      "helpers nested in another app, XPC services, background-only, unidentifiable and other users' apps are never asked to quit; system agents are listed last")
check(!manualPlan.targets.contains { AppProtection.locked(bundleID: $0.bundleID) || $0.bundleID == AppIdentity.bundleID }
      && AppClosurePlanner.plan(runningApps, rules: AppProtection(), agentBundles: [], userID: 501).targets.contains { $0.name == "Visual Studio Code" },
      "no protected id is ever a target; an editor is only protected while it hosts an agent")
let autoPlan = AppClosurePlanner.plan(runningApps, rules: AppProtection(), agentBundles: hostBundles, userID: 501, automatic: (10, planNow))
check(autoPlan.targets.map(\.name) == ["Google Chrome", "Music", "System Settings", "OrbStack"] && autoPlan.targets.allSatisfy { $0.reason == "idle" }
      && Dictionary(autoPlan.retained.map { ($0.name, $0.reason) }, uniquingKeysWith: { first, _ in first })
          == ["WeChat": "frontmost", "Safari": "recent", "Itsycal": "recent", "NoLaunchDate": "unknown_activity"]
      && autoPlan.protected == manualPlan.protected,
      "the budget guard keeps the frontmost app, anything frontmost within the idle window, and a just-launched app; never-frontmost apps use their launch time")
let zeroIdlePlan = AppClosurePlanner.plan(runningApps, rules: AppProtection(), agentBundles: hostBundles, userID: 501, automatic: (0, planNow))
check(zeroIdlePlan.retained.map(\.name) == ["WeChat", "NoLaunchDate"] && zeroIdlePlan.targets.count == 6
      && AppClosurePlanner.plan(runningApps, rules: AppProtection(), agentBundles: hostBundles, userID: 501, automatic: (121, planNow)).targets.isEmpty,
      "an idle window of 0 keeps only the frontmost app; a long window keeps everything launched within it")
let onlyPlan = AppClosurePlanner.plan(runningApps, rules: AppProtection(), agentBundles: hostBundles, userID: 501, only: ["com.apple.music", "com.example.NotRunning"])
check(onlyPlan.targets.map(\.name) == ["Music"] && onlyPlan.targets[0].reason == "only" && onlyPlan.missingOnly == ["com.example.NotRunning"] && onlyPlan.refusedOnly.isEmpty,
      "--only narrows the run to the named apps and reports one that is not running")
let refusedPlan = AppClosurePlanner.plan(runningApps, rules: AppProtection(), agentBundles: hostBundles, userID: 501,
                                         only: ["com.apple.Music", "com.mitchellh.ghostty", "com.microsoft.VSCode", "com.apple.finder", "com.googlecode.iterm2", "com.sangfor.aTrust"])
check(Set(refusedPlan.refusedOnly) == ["com.mitchellh.ghostty", "com.microsoft.VSCode", "com.apple.finder", "com.googlecode.iterm2", "com.sangfor.aTrust"],
      "--only naming a protected app (built-in, agent host, system, or a protected app that is not running) is refused")
var relaxed = AppProtection(); _ = try relaxed.remove("com.sangfor.*"); _ = try relaxed.add("com.google.Chrome")
let relaxedPlan = AppClosurePlanner.plan(runningApps, rules: relaxed, agentBundles: hostBundles, userID: 501)
check(relaxedPlan.targets.contains { $0.name == "aTrust" } && !relaxedPlan.targets.contains { $0.name == "Google Chrome" }
      && relaxedPlan.protected.first { $0.name == "Google Chrome" }?.reason == "user"
      && AppClosurePlanner.plan(runningApps, rules: AppProtection(), agentBundles: hostBundles, userID: 501).protected.contains { $0.name == "aTrust" },
      "a removed built-in becomes a target, a user-protected app stops being one, and the default protects aTrust again")
check(AppClosurePlanner.isSystemInterface(bundleID: "com.apple.Spotlight", path: "/System/Library/CoreServices/Spotlight.app")
      && AppClosurePlanner.isSystemInterface(bundleID: "com.apple.loginwindow", path: "/System/Library/CoreServices/loginwindow.app")
      && !AppClosurePlanner.isSystemInterface(bundleID: "com.apple.mail", path: "/System/Applications/Mail.app")
      && !AppClosurePlanner.isSystemInterface(bundleID: "com.apple.Notes", path: "/System/Applications/Notes.app")
      && AppClosurePlanner.isInputMethod(bundleID: "com.apple.inputmethod.SCIM", path: "/System/Library/Input Methods/SCIM.app"),
      "system interface processes are never targets; Apple apps such as Mail and Notes are ordinary apps")

// Results with apps: closed, waiting on a save prompt, and nothing closed.
func decided(_ name: String, _ result: String, mb: UInt64 = 100) -> AppDecision {
    AppDecision(pid: 1, name: name, bundleID: "com.example.\(name)", footprintBytes: mb * 1_048_576, role: "target", reason: "all", detail: "未受保护", result: result)
}
let keptBackgroundPressure = PressureOutcome(status: "not_requested", performed: false, reachedWarn: false, seconds: 0, reason: "not requested")
let closedOne = ReclaimResult(dryRun: false, trigger: "cli", before: reading(7.5), after: reading(7.3), processes: [], pressure: keptBackgroundPressure,
                              apps: [decided("TextEdit", "closed")], keptBackground: true, budgetBytes: 5 * gibibyte)
let closedJSON = object(try CLIOutput.json(closedOne, pretty: false))
check(closedOne.status == "completed" && closedOne.ok && closedOne.acted && closedOne.stillOverBudget == nil && closedJSON["closedAppCount"] as? Int == 1
      && (closedJSON["apps"] as? [[String: Any]])?.first?["result"] as? String == "closed" && closedJSON["keptBackground"] as? Bool == true
      && closedOne.message.contains("已正常关闭 1 个应用") && !closedOne.message.contains("预算"), "closing one named app without the background steps is a completed run with no budget verdict")
let waitingSave = ReclaimResult(dryRun: false, trigger: "cli", before: reading(7.5), after: reading(7.5), processes: [], pressure: keptBackgroundPressure,
                                apps: [decided("Draft", "pending_save")], keptBackground: true)
let waitingJSON = object(try CLIOutput.json(waitingSave, pretty: false))
check(waitingSave.status == "not_completed" && !waitingSave.ok && !waitingSave.acted && (waitingJSON["pendingSaveApps"] as? [[String: Any]])?.count == 1
      && waitingJSON["closedAppCount"] as? Int == 0 && waitingSave.message.contains("等待保存确认，未关闭 1 个：Draft") && waitingSave.message.contains("未强制结束"),
      "an app that stays on its save prompt is listed separately and never counted as closed")
let cutShort = ReclaimResult(dryRun: false, trigger: "cli", before: reading(7.5), after: reading(7.5), processes: [], pressure: keptBackgroundPressure,
                             apps: [decided("Draft", "interrupted")], keptBackground: true)
check(cutShort.status == "not_completed" && !cutShort.ok && cutShort.pendingSaveApps.isEmpty && cutShort.interruptedApps.count == 1
      && cutShort.message.contains("等待被中断，未确认 1 个：Draft") && !cutShort.message.contains("保存确认"),
      "an app whose quit wait was cut short is not reported as waiting on a save prompt")
let mixedApps = ReclaimResult(dryRun: false, trigger: "manual", before: reading(9), after: reading(5.5), processes: [], pressure: ranPressure,
                              apps: [decided("Browser", "closed", mb: 1024), decided("Draft", "pending_save"), decided("Gone", "identity_changed")],
                              protectedApps: [AppDecision(pid: 2, name: "Ghostty", bundleID: "com.mitchellh.ghostty", footprintBytes: nil, role: "protected", reason: "builtin", detail: "内置：终端")],
                              budgetBytes: 5 * gibibyte)
check(mixedApps.status == "completed" && mixedApps.closedApps.count == 1 && mixedApps.pendingSaveApps.count == 1 && mixedApps.unhandledApps.count == 1
      && mixedApps.message.contains("已正常关闭 1 个应用") && mixedApps.message.contains("等待保存确认") && mixedApps.message.contains("未处理 1 个")
      && mixedApps.stillOverBudget == true && mixedApps.event.closedAppCount == 1 && mixedApps.headline.contains("关闭 1 个应用"),
      "a full run reports closed, waiting and unhandled apps separately alongside the readings")
let previewApps = ReclaimResult(dryRun: true, trigger: "cli", before: reading(9), after: nil, processes: [], pressure: PressureReclaim.preview(level: 1),
                                apps: [decided("Browser", "candidate", mb: 1024)], protectedApps: mixedApps.protectedApps)
let previewAppsJSON = object(try CLIOutput.json(previewApps, pretty: false))
check(previewApps.status == "preview" && !previewApps.acted && previewAppsJSON["appCount"] as? Int == 1 && previewAppsJSON["closedAppCount"] as? Int == 0
      && (previewAppsJSON["protectedApps"] as? [[String: Any]])?.first?["bundleID"] as? String == "com.mitchellh.ghostty"
      && previewApps.message.contains("将正常关闭 1 个应用") && previewApps.message.contains("受保护不关闭 1 个：Ghostty"), "a preview lists the apps it would close and the protected ones, and closes nothing")
try MemoryReclaim.record(closedOne, store: careStore)
let afterTargeted = try careStore.journal()
try MemoryReclaim.record(mixedApps, store: careStore)
let afterFull = try careStore.journal()
check(afterTargeted.reclaims?.last?.pressureStatus == "not_requested" && afterTargeted.lastReclaimAt == boundedJournal.lastReclaimAt && afterTargeted.reclaimBackoffUntil == nil
      && afterFull.lastReclaimAt != boundedJournal.lastReclaimAt && afterFull.reclaims?.last?.apps?.count == 3,
      "closing named apps only does not count as a reclaim for the interval or the back-off; a full run does and keeps its app results")

// The plan names what will be closed and what is protected.
let closurePlanRows = CarePlanner.report(budgetDiagnosis(workGroups + [careGroup("Google Chrome", memory: 2 * gibibyte)], used: 6.2, wired: 2.3, compressed: 1.1),
                                         policy: budgetPolicy, journal: CareJournal(), context: careContext, now: careNow, batch: true, closure: manualPlan)
let closureKinds = closurePlanRows.suggestions.compactMap(\.kind)
check(closureKinds == ["budget", "apps", "protected", "composition"] && closurePlanRows.closeCount == 8 && closurePlanRows.actionable.count == 2
      && closurePlanRows.lines[1].contains("会正常关闭 8 个") && closurePlanRows.lines[1].contains("Google Chrome 1.1 GiB") && closurePlanRows.lines[1].contains("10 分钟")
      && closurePlanRows.lines[2].contains("受保护不关闭 9 个") && closurePlanRows.lines[2].contains("Ghostty") && closurePlanRows.lines[2].contains("Claude")
      && !closurePlanRows.lines[2].contains("Finder") && !closurePlanRows.suggestions.contains { $0.name == "Google Chrome" },
      "the plan lists the apps one click closes with their total, the protected apps, and drops the per-app review line for a target")
let nothingToClose = CarePlanner.report(careFixture, policy: enabledCare, journal: CareJournal(), context: careContext, now: careNow,
                                        closure: AppClosurePlan(protected: manualPlan.protected))
check(nothingToClose.closeCount == 0 && nothingToClose.suggestions.contains { $0.kind == "apps" && $0.state == "keep" }
      && CarePlanner.report(careFixture, policy: enabledCare, journal: CareJournal(), context: careContext, now: careNow).suggestions.allSatisfy { $0.kind == nil },
      "with only protected apps running the plan says so; without a closure plan the report is unchanged")
// Hot data (HotData): thresholds and wording files taken from the private channel only after the production parser accepts them.
check(HotThresholds(data: Data(#"{"cpuWarnPercent": 50, "cpuCriticalPercent": 80}"#.utf8))?.cpuWarnPercent == 50
      && HotThresholds(data: Data(#"{"cpuWarnPercent": 95}"#.utf8)) == nil
      && HotThresholds(data: Data(#"{"cpuWarnPercent": "60"}"#.utf8)) == nil
      && HotThresholds(data: Data(#"{"cpuWarnPercent": true}"#.utf8)) == nil
      && HotThresholds(data: Data(#"{"other": 1}"#.utf8)) == nil
      && HotThresholds(data: Data("{".utf8)) == nil
      && HotThresholds(data: Data(#"{"schema": 1}"#.utf8)) == HotThresholds(),
      "thresholds.json: partial overrides apply; wrong type, order, unknown key or broken JSON reject the whole file")
check(HotThresholds() == HotThresholds(data: Data(#"{"cpuWarnPercent": 60, "cpuCriticalPercent": 90, "diskWarnPercent": 90, "diskCriticalPercent": 97, "latencyNormalThroughMilliseconds": 100, "latencyWarningThroughMilliseconds": 300, "speedNormalAtBytesPerSecond": 1000000, "speedWarningAtBytesPerSecond": 100000}"#.utf8))
      && MetricThresholds.cpuWarnPercent == 60 && PairLinkThresholds.latencyWarningThroughMilliseconds == 300,
      "the defaults are the owner's thresholds, and the readers use them when no file is present")
do {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("litegauge-hotdata-\(UUID().uuidString)")
    let feed = root.appendingPathComponent("feed"), support = root.appendingPathComponent("support")
    try? FileManager.default.createDirectory(at: feed, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let good = Data(#"{"cpuWarnPercent": 55, "cpuCriticalPercent": 85}"#.utf8)
    try? good.write(to: feed.appendingPathComponent("thresholds.json"))
    try? Data(#"{"direct": "直连 X"}"#.utf8).write(to: feed.appendingPathComponent("connection-words.json"))
    try? Data("{".utf8).write(to: feed.appendingPathComponent("session-summary-words.json"))
    let first = HotData.refresh(feed: feed, support: support)
    let result = Dictionary(uniqueKeysWithValues: first.map { ($0.name, $0.result) })
    check(result["thresholds.json"] == "updated" && result["connection-words.json"] == "updated"
          && result["session-summary-words.json"] == "rejected" && result["connection-words.en.json"] == "absent"
          && (try? Data(contentsOf: support.appendingPathComponent("thresholds.json"))) == good
          && !FileManager.default.fileExists(atPath: support.appendingPathComponent("session-summary-words.json").path),
          "refresh takes valid published files, rejects a malformed one without writing it, reports absent ones")
    try? Data(#"{"cpuWarnPercent": 99}"#.utf8).write(to: feed.appendingPathComponent("thresholds.json"))
    let second = Dictionary(uniqueKeysWithValues: HotData.refresh(feed: feed, support: support).map { ($0.name, $0.result) })
    check(second["thresholds.json"] == "rejected" && second["connection-words.json"] == "unchanged"
          && (try? Data(contentsOf: support.appendingPathComponent("thresholds.json"))) == good,
          "a later bad publication keeps the previous good copy")
}
check(ConnectionWords.parse(Data(#"{"direct": "Direct"}"#.utf8)) == ["direct": "Direct"] && ConnectionWords.parse(Data("[]".utf8)) == nil
      && SessionSummaryWords.parse(Data(#"{"title": "x"}"#.utf8)) != nil && SessionSummaryWords.parse(Data(#"{"nope": "x"}"#.utf8)) == nil,
      "wording files use the production parsers")
// 精简 (2027-01-01): which apps overlap, what may be deleted, what is only recorded.
do {
    do {   // the command runs through a link in ~/.local/bin; the bundled files are still found
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("litegauge-link-\(UUID().uuidString)").resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: root) }
        let program = root.appendingPathComponent("X.app/Contents/MacOS/X"), link = root.appendingPathComponent("bin/x")
        for folder in [program.deletingLastPathComponent(), link.deletingLastPathComponent()] { try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try! Data().write(to: program); try! FileManager.default.createSymbolicLink(at: link, withDestinationURL: program)
        check(HotData.resourceDirectory(executable: link)?.path == root.appendingPathComponent("X.app/Contents/Resources").path
            && HotData.resourceDirectory(executable: URL(fileURLWithPath: "/tmp/plain"), fallback: root)?.path == root.path, "bundled data is found through the command-line link")
    }
    let bundled = try! Data(contentsOf: URL(fileURLWithPath: "Resources/slim-catalog.json"))
    let catalog = SlimCatalog.parse(bundled)
    check(catalog != nil && bundled.count <= HotData.maximumBytes && HotData.valid("slim-catalog.json", bundled) && SlimCatalog.parse(Data("{}".utf8)) == nil,
          "the shipped slim catalog parses and fits the hot-data limit")
    let ids = catalog!.groups.flatMap(\.apps)
    check(Set(ids).count == ids.count, "an app belongs to one group only")
    check(catalog!.disk.filter { ["clear", "versions"].contains($0.action) }.flatMap(\.paths).allSatisfy { path in
        let inside = String(path.dropFirst(2)); return SlimFiles.clearable.contains { inside.hasPrefix($0) }
    }, "every folder the catalog clears is inside what may be cleared")

    func app(_ id: String) -> SlimInstalled { SlimInstalled(bundleID: id, name: id, path: "/Applications/\(id).app") }
    let small = SlimCatalog(groups: [.init(id: "g", zh: "组", en: "Group", apps: ["a", "b", "c", "d"]), .init(id: "one", zh: "单", en: "One", apps: ["z"])], disk: [])
    let usage = ["a": SlimUsage(last: "2027-01-01", minutes: 90), "b": SlimUsage(last: "2026-12-20", minutes: 2)]
    func verdicts(_ notes: SlimNotes, _ usage: [String: SlimUsage]?, running: [String] = []) -> [String: SlimItem.Verdict] {
        let run = Dictionary(uniqueKeysWithValues: running.map { ("/Applications/\($0).app", (memory: UInt64(1), cpu: 1.0)) })
        let rows = SlimScanner.apps([app("a"), app("b"), app("c"), app("d"), app("z")], catalog: small, notes: notes, usage: usage, running: run) { _ in 10 }
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.name, $0.verdict) })
    }
    check(verdicts(SlimNotes(), usage, running: ["d"]) == ["a": .keep, "b": .ask, "c": .act, "d": .ask],
          "most used stays, no record and not running is suggested, the rest is asked; a group of one is not listed")
    check(!verdicts(SlimNotes(), nil).values.contains(.act), "without readable use records nothing is suggested")
    var notes = SlimNotes(); notes.writtenAt = "2026-12-25"
    notes.apps = ["a": .init(group: nil, name: nil, verdict: "act", note: "x"), "c": .init(group: nil, name: nil, verdict: "act", note: "x"), "d": .init(group: nil, name: nil, verdict: "keep", note: "x")]
    check(verdicts(notes, usage) == ["a": .ask, "b": .ask, "c": .act, "d": .keep], "a note decides, but an app used since is asked instead of suggested")

    let home = NSHomeDirectory()
    check(SlimFiles.mayClear(home + "/.cache/uv") && SlimFiles.mayClear(home + "/Library/Caches/Homebrew") && !SlimFiles.mayClear(home + "/.cache/")
          && !SlimFiles.mayClear(home + "/Library/Caches/") && !SlimFiles.mayClear(home + "/Documents") && !SlimFiles.mayClear(home + "/.cache/../Documents")
          && !SlimFiles.mayClear("/System/Library/Caches/x") && !SlimFiles.mayClear(home), "only caches and old versions may be cleared, whatever a data file says")
    func item(_ action: SlimItem.Action, _ path: String) -> SlimItem {
        SlimItem(id: "t", tab: .disk, group: "", name: "t", note: "", verdict: .act, action: action, paths: [path])
    }
    check(SlimFiles.mayTrash(item(.uninstall, ""), "/Applications/X.app") && !SlimFiles.mayTrash(item(.uninstall, ""), "/System/Applications/Mail.app")
          && !SlimFiles.mayTrash(item(.uninstall, ""), "/Applications/X") && !SlimFiles.mayTrash(item(.trash, ""), home + "/Documents/a")
          && SlimFiles.mayTrash(item(.trash, ""), home + "/Library/Caches/a/b"), "only installed apps and cache folders go to the Trash")
    check(!SlimFiles.clear(item(.clear, home + "/Documents/litegauge-none")).ok, "a folder outside the caches is refused before anything is read")

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("litegauge-slim-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    try! FileManager.default.createDirectory(at: folder.appendingPathComponent("bundles"), withIntermediateDirectories: true)
    for (name, text) in [("2.1.9", "x"), ("2.1.10", "x"), ("2.1.11", "x"), ("2.1.2", "x"), ("2.1.12", ""), ("notes", "x")] { try! Data(text.utf8).write(to: folder.appendingPathComponent(name)) }
    let old = SlimFiles.oldVersions(folder.path, keep: 2, running: [folder.path + "/2.1.2"]).map { ($0 as NSString).lastPathComponent }
    check(old == ["2.1.9"], "old versions: by number, newest two and the running one stay, empty and other files are left alone")
    check((SlimReader.measure(folder.path, until: Date().addingTimeInterval(5)) ?? 0) >= 5 * 4096 && SlimReader.measureWide(folder.path) == SlimReader.measure(folder.path, until: Date().addingTimeInterval(5)).map { $0 - (SlimReader.folderBlocks(folder.path)) },
          "a folder measured in parts adds up to the same")

    var choices = SlimChoices()
    let today = Date(timeIntervalSince1970: 1_798_800_000), tomorrow = today.addingTimeInterval(86_400)
    choices.set("later", ["x"], now: today); choices.set("keep", ["y"], now: today)
    check(choices.active("x", now: today) == "later" && choices.active("x", now: tomorrow) == nil && choices.active("y", now: tomorrow) == "keep", "tomorrow comes back the next day, keep stays")

    func process(_ pid: Int32, _ parent: Int32, _ path: String, user: UInt32 = 501) -> SlimProcess {
        SlimProcess(pid: pid, parent: parent, path: path, token: "\(pid):1:1", user: user, memory: 1, cpuSeconds: 1000, started: Date())
    }
    let python = process(50, 40, "/opt/homebrew/bin/python3"), sync = process(60, 1, "/opt/homebrew/bin/syncthing"), child = process(61, 60, "/opt/homebrew/bin/syncthing")
    let parents = Dictionary(uniqueKeysWithValues: [python, sync, child].map { ($0.pid, $0) })
    check(SlimScanner.canEnd(python, parents: parents, user: 501) && !SlimScanner.canEnd(sync, parents: parents, user: 501) && !SlimScanner.canEnd(child, parents: parents, user: 501)
          && !SlimScanner.canEnd(process(70, 40, "/Users/x/.local/share/claude/versions/2.1.9"), parents: [:], user: 501) && !SlimScanner.canEnd(process(71, 40, "/bin/zsh"), parents: [:], user: 501)
          && !SlimScanner.canEnd(process(72, 40, "/opt/homebrew/bin/python3", user: 0), parents: [:], user: 501), "only a stray program of the user's own can be ended")
    check(SlimFiles.user(of: ["/c/a"], processes: [python], directory: { _ in "/c/a/b" }) != nil && SlimFiles.user(of: ["/c/a"], processes: [python], directory: { _ in "/c/ab" }) == nil,
          "a folder a program works in counts as in use")
    check(parsed(["slim", "status", "--tab", "disk", "--json"]) == .slim(action: "status", ids: [], tab: "disk", choice: nil, json: true, dryRun: false)
          && parsed(["slim", "act", "app:/Applications/X.app", "--dry-run"]) == .slim(action: "act", ids: ["app:/Applications/X.app"], tab: nil, choice: nil, json: false, dryRun: true)
          && parsed(["slim", "decide", "keep", "a", "b"]) == .slim(action: "decide", ids: ["a", "b"], tab: nil, choice: "keep", json: false, dryRun: false)
          && rejected(["slim", "act", "a"]) && rejected(["slim", "act", "--yes"]) && rejected(["slim", "status", "--tab", "x"]) && rejected(["slim", "decide", "maybe", "a"]), "slim commands")
}
runSessionSummaryTests { value, message in check(value, message) }
runMiniResourcesTests { value, message in check(value, message) }
runPairLinkTests { value, message in check(value, message) }
let unpaired = URL(fileURLWithPath: "/var/empty", isDirectory: true)
check(MacRole.local(home: unpaired, hostname: "Someone-Mac-Mini") == "mini" && MacRole.local(home: unpaired, hostname: "MacBook-Air") == "air",
      "an unpaired Mac's role follows its name")
let nameStarted = DispatchTime.now().uptimeNanoseconds, ownName = MacRole.hostname
check(!ownName.isEmpty && !ownName.contains(".") && Double(DispatchTime.now().uptimeNanoseconds - nameStarted) / 1e9 < 5,
      "this Mac's name comes from the system configuration, never from a DNS lookup")
print("PASS \(checks) checks")
