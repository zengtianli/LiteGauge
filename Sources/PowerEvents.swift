import Foundation
import Darwin
import SQLite3
import IOKit.ps

/// 断电记录与诊断。本人 2026-12-13：“断电的原因 次数 啥的 显示出来 诊断出来原因”。
/// Everything is read-only, needs no root, starts no process and no timer of its own:
/// - wtmp, the records `last reboot shutdown` prints: every boot and every orderly shutdown since the system was
///   installed. A boot with no shutdown record before it means the Mac went off without shutting down.
/// - `kern.shutdownreason`: the power controller's codes for how the previous session ended
///   (`uv,vddmain_uvlo` = main supply under-voltage). The kernel keeps only the latest, so the App writes it down
///   at every launch (power-journal.json) and the history of causes grows from there.
/// - PowerLog (/private/var/db/powerlog, readable by every user): the same codes for a few earlier boots
///   (DeviceBootReasons), and the whole machine's power (SMC PSTR) about every 20 minutes.
/// - The black box: the App's own last minute of DC-input readings, written every 10 s from the 2-second sampler
///   tick. After a power cut it shows what the input looked like just before (the sampler pauses while the
///   screen sleeps or is locked, so then the last reading is from before that).
/// - Kernel panic reports in /Library/Logs/DiagnosticReports.
enum PowerCutCause: String, Codable, CaseIterable {
    case undervoltage, panic, thermal, watchdog, reset, unknown

    /// Codes as the kernel (space-separated groups) or PowerLog (comma-separated) give them, e.g.
    /// `por rst rst_in,reset_in_fall crash,crash0_in uv,por_warn uv,vddmain_uvlo`.
    static func classify(reason: String?, panicReport: Bool = false) -> PowerCutCause {
        if panicReport { return .panic }
        let codes = tokens(reason)
        if codes.contains(where: { $0.contains("panic") }) { return .panic }
        if codes.contains(where: { $0 == "uv" || $0.contains("uvlo") }) { return .undervoltage }
        if codes.contains(where: { $0.contains("therm") }) { return .thermal }
        if codes.contains(where: { $0.contains("wdog") || $0.contains("watchdog") }) { return .watchdog }
        return codes.isEmpty ? .unknown : .reset
    }
    static func tokens(_ reason: String?) -> [String] {
        (reason ?? "").lowercased().split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
    }
    /// The one code worth showing next to the cause: `vddmain_uvlo`, not the whole string.
    static func keyCode(_ reason: String?) -> String? {
        let codes = tokens(reason)
        if let code = codes.first(where: { $0.contains("uvlo") }) { return code }
        if let code = codes.first(where: { $0.contains("panic") || $0.contains("therm") || $0.contains("wdog") }) { return code }
        return codes.isEmpty ? nil : codes.prefix(3).joined(separator: ",")
    }
    var title: String {
        switch self {
        case .undervoltage: return String(localized: "主供电欠压")
        case .panic: return String(localized: "系统崩溃")
        case .thermal: return String(localized: "过热保护")
        case .watchdog: return String(localized: "看门狗重启")
        case .reset: return String(localized: "硬件复位")
        case .unknown: return String(localized: "突然断电")
        }
    }
}

struct BootLogEntry: Equatable {
    let at: Date
    let shutdown: Bool   // false: a boot
}

/// The App's own last minute of DC input in one session, kept after the session ended.
struct PowerTail: Codable, Equatable {
    let sessionBoot: Int          // kern.boottime seconds of the session it was recorded in
    var lastSeenAt: Date
    var lastVolts: Double
    var lastWatts: Double?
    var minVolts: Double
    var peakWatts: Double?
    var samples: Int
    var maxVolts: Double?         // nil in tails written before it was recorded
}

struct LoadPoint: Codable, Equatable {
    let at: Date
    let watts: Double
}

struct PowerEvent: Encodable, Equatable {
    let bootAt: Date                 // when the Mac came back (wtmp boot record)
    let previousBootAt: Date?        // start of the session that ended
    var reason: String?              // power-controller codes, when known
    var reasonSource: String?        // kernel | journal | powerlog
    var panicReport: String?
    var tail: PowerTail?             // black box of the session that ended
    var loadBefore: LoadPoint?       // PowerLog's last whole-machine power reading in the 30 min before the cut
    var cause: PowerCutCause { PowerCutCause.classify(reason: reason, panicReport: panicReport != nil) }
    /// Whether the black box ran until the cut. The sampler pauses while the screen sleeps or is locked, so its last
    /// reading can be hours old and then says nothing about the cut itself.
    var tailIsFresh: Bool {
        guard let previousBootAt, let tail else { return false }
        return tail.lastSeenAt > previousBootAt && bootAt.timeIntervalSince(tail.lastSeenAt) <= PowerDiagnosis.freshTailSeconds
    }
    /// Minutes the ended session ran: to the black box's last reading when it ran until the cut, else to the next
    /// boot (that includes the 30–120 s the Mac was off).
    var upSeconds: TimeInterval? {
        guard let previousBootAt else { return nil }
        let end = tailIsFresh ? tail?.lastSeenAt ?? bootAt : bootAt
        return end.timeIntervalSince(previousBootAt)
    }
    var shortlyAfterBoot: Bool { (upSeconds ?? .infinity) < PowerDiagnosis.quickRepeatSeconds }

    private enum Keys: String, CodingKey { case bootAt, previousBootAt, reason, reasonSource, cause, causeTitle, keyCode, panicReport, tail, loadBefore, upSeconds }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(bootAt, forKey: .bootAt); try c.encode(previousBootAt, forKey: .previousBootAt)
        try c.encode(reason, forKey: .reason); try c.encode(reasonSource, forKey: .reasonSource)
        try c.encode(cause.rawValue, forKey: .cause); try c.encode(cause.title, forKey: .causeTitle)
        try c.encode(PowerCutCause.keyCode(reason), forKey: .keyCode)
        try c.encode(panicReport, forKey: .panicReport); try c.encode(tail, forKey: .tail)
        try c.encode(loadBefore, forKey: .loadBefore); try c.encode(upSeconds, forKey: .upSeconds)
    }
}

struct PowerJournal: Codable, Equatable {
    var reasons: [String: String] = [:]     // kern.boottime seconds → kern.shutdownreason read in that boot
    var tails: [String: PowerTail] = [:]    // session boot seconds → that session's last black-box summary
    static let keep = 400

    mutating func trim() {
        for keyPath in [\PowerJournal.reasons] as [WritableKeyPath<PowerJournal, [String: String]>] where self[keyPath: keyPath].count > Self.keep {
            let drop = self[keyPath: keyPath].keys.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }.prefix(self[keyPath: keyPath].count - Self.keep)
            for key in drop { self[keyPath: keyPath][key] = nil }
        }
        if tails.count > Self.keep {
            for key in tails.keys.sorted(by: { (Int($0) ?? 0) < (Int($1) ?? 0) }).prefix(tails.count - Self.keep) { tails[key] = nil }
        }
    }
    /// Boot times from wtmp and kern.boottime agree to the second; allow two minutes anyway.
    static func nearest<T>(_ table: [String: T], to date: Date, tolerance: TimeInterval = 120) -> T? {
        let target = date.timeIntervalSince1970
        return table.compactMap { key, value -> (TimeInterval, T)? in
            guard let seconds = TimeInterval(key) else { return nil }
            let gap = abs(seconds - target)
            return gap <= tolerance ? (gap, value) : nil
        }.min { $0.0 < $1.0 }?.1
    }
}

enum KernelBoot {
    static func string(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let text = String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
    static func bootTime() -> Int? {
        var value = timeval(), size = MemoryLayout<timeval>.size
        return sysctlbyname("kern.boottime", &value, &size, nil, 0) == 0 && value.tv_sec > 0 ? Int(value.tv_sec) : nil
    }
    static var shutdownReason: String? { string("kern.shutdownreason") }
}

/// Journal and black box files, next to the App's other settings.
final class PowerJournalStore {
    let directory: URL
    init(directory: URL = HotData.supportDirectory) { self.directory = directory }
    var journalURL: URL { directory.appendingPathComponent("power-journal.json") }
    var blackBoxURL: URL { directory.appendingPathComponent("power-blackbox.json") }

    func load() -> PowerJournal {
        guard let data = try? Data(contentsOf: journalURL) else { return PowerJournal() }
        return (try? PowerDates.decoder.decode(PowerJournal.self, from: data)) ?? PowerJournal()
    }
    func save(_ journal: PowerJournal) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try PowerDates.encoder.encode(journal).write(to: journalURL, options: .atomic)
    }
    func lastBlackBox() -> PowerTail? {
        guard let data = try? Data(contentsOf: blackBoxURL) else { return nil }
        return try? PowerDates.decoder.decode(PowerTail.self, from: data)
    }
    /// At App launch: keep this boot's shutdown reason, and move the previous session's black box into the journal.
    @discardableResult
    func recordLaunch(boot: Int? = KernelBoot.bootTime(), reason: String? = KernelBoot.shutdownReason) -> PowerJournal {
        var journal = load()
        if let boot, let reason { journal.reasons[String(boot)] = reason }
        if let tail = lastBlackBox(), tail.sessionBoot != boot { journal.tails[String(tail.sessionBoot)] = tail }
        journal.trim()
        try? save(journal)
        return journal
    }
}

enum PowerDates {
    static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; e.outputFormatting = [.sortedKeys]; return e }()
    static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }()
}

/// The last minute of DC input, written every `flushEvery` samples (10 s at the 2-second tick) with fsync, so a
/// power cut leaves at most that much unwritten. Fed only by MetricsSampler's own tick.
final class PowerBlackBox {
    static let window = 30, flushEvery = 5
    let url: URL
    let sessionBoot: Int
    private var ring: [(at: Date, reading: PowerInputReading)] = []
    private var count = 0

    init?(store: PowerJournalStore = PowerJournalStore(), sessionBoot: Int? = KernelBoot.bootTime()) {
        guard let sessionBoot else { return nil }
        self.url = store.blackBoxURL; self.sessionBoot = sessionBoot
    }
    func record(_ reading: PowerInputReading?, at date: Date = Date()) {
        guard let reading else { return }
        ring.append((date, reading))
        if ring.count > Self.window { ring.removeFirst(ring.count - Self.window) }
        count += 1
        if count % Self.flushEvery == 1 { flush() }
    }
    var tail: PowerTail? {
        guard let last = ring.last else { return nil }
        let watts = ring.compactMap { $0.reading.watts }
        let volts = ring.map { $0.reading.volts }
        return PowerTail(sessionBoot: sessionBoot, lastSeenAt: last.at, lastVolts: last.reading.volts, lastWatts: last.reading.watts,
                         minVolts: volts.min() ?? last.reading.volts, peakWatts: watts.max(), samples: ring.count, maxVolts: volts.max())
    }
    func flush() {
        guard let tail, let data = try? PowerDates.encoder.encode(tail) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temporary = url.path + ".tmp"
        let fd = open(temporary, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else { return }
        let written = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        fsync(fd); close(fd)
        if written == data.count { rename(temporary, url.path) } else { unlink(temporary) }
    }
}

/// Read-only views of the system's own records.
enum PowerSources {
    static func wtmp() -> [BootLogEntry] {
        var entries: [BootLogEntry] = []
        setutxent_wtmp(0)
        while let record = getutxent_wtmp() {
            let type = Int32(record.pointee.ut_type)
            guard type == BOOT_TIME || type == SHUTDOWN_TIME else { continue }
            entries.append(BootLogEntry(at: Date(timeIntervalSince1970: TimeInterval(record.pointee.ut_tv.tv_sec)), shutdown: type == SHUTDOWN_TIME))
        }
        endutxent_wtmp()
        return sortedLog(entries)
    }
    /// Oldest first; a shutdown and the boot in the same second keep that order.
    static func sortedLog(_ entries: [BootLogEntry]) -> [BootLogEntry] {
        entries.sorted { $0.at != $1.at ? $0.at < $1.at : ($0.shutdown && !$1.shutdown) }
    }

    static let powerLogPath = "/private/var/db/powerlog/Library/BatteryLife/CurrentPowerlog.PLSQL"

    /// PowerLog's DeviceBootReasons (boot time → codes) and the SMC PSTR whole-machine power samples.
    static func powerLog(path: String = powerLogPath) -> (reasons: [(boot: Date, reason: String)], loads: [LoadPoint]) {
        var db: OpaquePointer?
        guard FileManager.default.isReadableFile(atPath: path),
              sqlite3_open_v2("file:" + path + "?mode=ro", &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK, let db else {
            sqlite3_close(db); return ([], [])
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 500)
        func rows(_ sql: String, _ body: (OpaquePointer) -> Void) {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return }
            defer { sqlite3_finalize(statement) }
            while sqlite3_step(statement) == SQLITE_ROW { body(statement) }
        }
        func text(_ statement: OpaquePointer, _ column: Int32) -> String? {
            sqlite3_column_text(statement, column).map { String(cString: $0) }
        }
        func table(_ prefix: String) -> String? {
            var name: String?
            rows("select name from sqlite_master where type='table' and name like '\(prefix)%' order by name desc limit 1") { name = text($0, 0) }
            return name.flatMap { $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" } ? $0 : nil }
        }
        var reasons: [(Date, String)] = []
        if let config = table("PLConfigAgent_EventNone_Config") {
            rows("select DeviceBootTime, DeviceBootReasons from \(config) where DeviceBootReasons is not null and DeviceBootReasons <> ''") {
                let boot = sqlite3_column_double($0, 0)
                if boot > 0, let reason = text($0, 1) { reasons.append((Date(timeIntervalSince1970: boot), reason)) }
            }
        }
        var loads: [LoadPoint] = []
        if let lookup = table("SMC_InstantLookUpTable"), let values = table("SMC_InstantKeyValues") {
            var column: String?
            rows("select KeyIndex from \(lookup) where KeyName='PSTR' order by timestamp desc limit 1") { column = text($0, 0) }
            if let column, column.allSatisfy({ $0.isLetter || $0.isNumber }) {
                rows("select timestamp, \(column) from \(values) where \(column) is not null order by timestamp") {
                    let watts = sqlite3_column_double($0, 1)
                    if watts > 0, watts < 1000 { loads.append(LoadPoint(at: Date(timeIntervalSince1970: sqlite3_column_double($0, 0)), watts: watts)) }
                }
            }
        }
        return (reasons, loads)
    }

    static let panicDirectories = ["/Library/Logs/DiagnosticReports", "/Library/Logs/DiagnosticReports/Retired"]
    static func panicReports() -> [(at: Date, name: String)] {
        panicDirectories.flatMap { directory -> [(Date, String)] in
            let url = URL(fileURLWithPath: directory)
            let files = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.creationDateKey])) ?? []
            return files.filter { $0.lastPathComponent.lowercased().contains("panic") }.compactMap { file in
                (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate).map { ($0, file.lastPathComponent) }
            }
        }
    }

    /// A Mac without an internal battery goes off the moment its input does: the case this record is for.
    static var hasInternalBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return false }
        return list.contains { source in
            let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
            return description?[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
        }
    }
}

struct PowerDiagnosis: Encodable {
    static let quickRepeatSeconds: TimeInterval = 15 * 60
    static let freshTailSeconds: TimeInterval = 5 * 60   // last reading to next boot, the 30–120 s off included
    let generatedAt: Date
    let since: Date?
    let events: [PowerEvent]          // abnormal ends only, newest first
    let orderlyCount: Int
    let last24h: Int, last7d: Int, last30d: Int
    let currentReason: String?
    let dominant: PowerCutCause?
    let knownCount: Int               // recent cuts whose cause is known
    let dominantCount: Int
    let quickRepeatCount: Int         // recent cuts within 15 min of the boot before
    let peakSurvived: LoadPoint?      // highest whole-machine power PowerLog saw with no cut in the next 10 min
    let maxBeforeCut: LoadPoint?      // highest power seen shortly before a recent cut (black box or PowerLog)
    let verdict: String
    let evidence: [String]
    let advice: String?
    let loadNote: String?             // the load line of the evidence, also shown in the panel

    /// Verdict plus the load line: what the panel shows under the counts.
    var panelText: String { ([verdict] + (loadNote.map { [$0] } ?? [])).joined(separator: "\n") }

    var level: MetricLevel { last24h > 0 ? .critical : last7d > 0 ? .warning : .normal }
    var recentWindowDays: Int { last7d > 0 ? 7 : 30 }

    /// One line for the panel: counts, newest first.
    var countsLine: String {
        String(localized: "24 小时 \(last24h) 次 · 7 天 \(last7d) 次 · 30 天 \(last30d) 次")
    }

    func lines(limit: Int = 30) -> [String] {
        var out = [String(localized: "断电诊断"), verdict]
        out += evidence.map { "· " + $0 }
        if let advice { out.append(String(localized: "建议：") + advice) }
        out.append("")
        out.append(String(localized: "次数：") + countsLine + String(localized: "；记录从 \(PowerFormat.day(since)) 起共 \(events.count) 次，正常关机 \(orderlyCount) 次"))
        if let currentReason { out.append(String(localized: "本次开机前的原因码（内核）：") + currentReason) }
        if !events.isEmpty {
            out.append("")
            out.append(String(localized: "最近 \(min(limit, events.count)) 次（重新开机时间 · 原因 · 开机后多久断 · 断前读数）："))
            out += events.prefix(limit).map(PowerFormat.eventLine)
        }
        return out
    }

    private enum Keys: String, CodingKey { case generatedAt, since, last24h, last7d, last30d, total, orderlyCount, currentReason, dominant, dominantTitle, knownCount, dominantCount, quickRepeatCount, peakSurvived, maxBeforeCut, verdict, evidence, advice, loadNote, level, events }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(generatedAt, forKey: .generatedAt); try c.encode(since, forKey: .since)
        try c.encode(last24h, forKey: .last24h); try c.encode(last7d, forKey: .last7d); try c.encode(last30d, forKey: .last30d)
        try c.encode(events.count, forKey: .total); try c.encode(orderlyCount, forKey: .orderlyCount)
        try c.encode(currentReason, forKey: .currentReason)
        try c.encode(dominant?.rawValue, forKey: .dominant); try c.encode(dominant?.title, forKey: .dominantTitle)
        try c.encode(knownCount, forKey: .knownCount); try c.encode(dominantCount, forKey: .dominantCount)
        try c.encode(quickRepeatCount, forKey: .quickRepeatCount)
        try c.encode(peakSurvived, forKey: .peakSurvived); try c.encode(maxBeforeCut, forKey: .maxBeforeCut)
        try c.encode(verdict, forKey: .verdict); try c.encode(evidence, forKey: .evidence); try c.encode(advice, forKey: .advice)
        try c.encode(loadNote, forKey: .loadNote)
        try c.encode(level.rawValue, forKey: .level); try c.encode(events, forKey: .events)
    }
}

enum PowerFormat {
    static let dayFormatter: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f }()
    static let minuteFormatter: DateFormatter = { let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm"; return f }()
    static let clockFormatter: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f }()
    static func day(_ date: Date?) -> String { date.map(dayFormatter.string) ?? "—" }
    static func minute(_ date: Date) -> String { minuteFormatter.string(from: date) }
    static func watts(_ value: Double) -> String { String(format: "%.0f W", value) }
    static func wattRange(_ low: Double, _ high: Double) -> String {
        String(format: "%.0f", low) == String(format: "%.0f", high) ? watts(high) : String(format: "%.0f–%.0f W", low, high)
    }
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return String(localized: "\(max(minutes, 0)) 分钟") }
        if minutes < 48 * 60 { return String(localized: "\(minutes / 60) 小时 \(minutes % 60) 分") }
        return String(localized: "\(minutes / (24 * 60)) 天")
    }
    static func eventLine(_ event: PowerEvent) -> String {
        var parts = [minute(event.bootAt), event.cause.title + (PowerCutCause.keyCode(event.reason).map { " " + $0 } ?? String(localized: "（原因码未存）"))]
        if let up = event.upSeconds { parts.append(String(localized: "开机后 ") + duration(up)) }
        if let tail = event.tail {
            parts.append(String(localized: "最后读数 \(clockFormatter.string(from: tail.lastSeenAt)) ") + String(format: "%.2f V", tail.lastVolts)
                         + (tail.lastWatts.map { " " + watts($0) } ?? "")
                         + (tail.minVolts < tail.lastVolts - 0.05 ? String(localized: "（1 分钟内最低 ") + String(format: "%.2f V", tail.minVolts) + "）" : ""))
        }
        if !event.tailIsFresh, let load = event.loadBefore {
            parts.append(String(localized: "断前整机 ") + watts(load.watts) + String(localized: "（\(clockFormatter.string(from: load.at))）"))
        }
        return parts.joined(separator: " · ")
    }
}

enum PowerDiagnostics {
    /// Reads every source and builds the diagnosis. Cheap: wtmp, two small PowerLog queries, one directory listing.
    static func read(store: PowerJournalStore = PowerJournalStore(), now: Date = Date()) -> PowerDiagnosis {
        let powerLog = PowerSources.powerLog()
        var journal = store.load()
        if let tail = store.lastBlackBox(), tail.sessionBoot != KernelBoot.bootTime() { journal.tails[String(tail.sessionBoot)] = tail }
        return build(now: now, log: PowerSources.wtmp(), journal: journal, currentBoot: KernelBoot.bootTime(),
                     currentReason: KernelBoot.shutdownReason, powerLogReasons: powerLog.reasons, loads: powerLog.loads,
                     panics: PowerSources.panicReports())
    }

    static func build(now: Date, log: [BootLogEntry], journal: PowerJournal, currentBoot: Int?, currentReason: String?,
                      powerLogReasons: [(boot: Date, reason: String)], loads: [LoadPoint], panics: [(at: Date, name: String)]) -> PowerDiagnosis {
        let entries = PowerSources.sortedLog(log)
        var events: [PowerEvent] = [], orderly = 0, previousBoot: Date?
        let powerLogTable = Dictionary(powerLogReasons.map { (String(Int($0.boot.timeIntervalSince1970)), $0.reason) }, uniquingKeysWith: { a, _ in a })
        for (index, entry) in entries.enumerated() where !entry.shutdown {
            defer { previousBoot = entry.at }
            guard index > 0 else { continue }                     // the first record has nothing before it
            if entries[index - 1].shutdown { orderly += 1; continue }
            var event = PowerEvent(bootAt: entry.at, previousBootAt: previousBoot)
            if let currentBoot, abs(TimeInterval(currentBoot) - entry.at.timeIntervalSince1970) <= 120, let currentReason {
                event.reason = currentReason; event.reasonSource = "kernel"
            } else if let reason = PowerJournal.nearest(journal.reasons, to: entry.at) {
                event.reason = reason; event.reasonSource = "journal"
            } else if let reason = PowerJournal.nearest(powerLogTable, to: entry.at) {
                event.reason = reason; event.reasonSource = "powerlog"
            }
            if let previousBoot { event.tail = PowerJournal.nearest(journal.tails, to: previousBoot) }
            event.panicReport = panics.filter { $0.at >= entry.at.addingTimeInterval(-60) && $0.at <= entry.at.addingTimeInterval(20 * 60) }.first?.name
            // The wtmp boot record comes ~25 s after the kernel started and the cut was 30–120 s before that, so
            // the session ran until at least 45 s before the record and began up to 30 s before the previous one.
            let windowStart = max(entry.at.addingTimeInterval(-30 * 60), (previousBoot ?? .distantPast).addingTimeInterval(-30))
            event.loadBefore = loads.last { $0.at > windowStart && $0.at < entry.at.addingTimeInterval(-45) }
            events.append(event)
        }
        events.reverse()
        let day: TimeInterval = 24 * 3600
        func count(_ days: Double) -> Int { events.filter { now.timeIntervalSince($0.bootAt) <= days * day }.count }
        let last24h = count(1), last7d = count(7), last30d = count(30)
        let recent = events.filter { now.timeIntervalSince($0.bootAt) <= (last7d > 0 ? 7 : 30) * day }
        let known = recent.filter { $0.cause != .unknown }
        let tally = Dictionary(grouping: known, by: \.cause).mapValues(\.count)
        let dominant = PowerCutCause.allCases.filter { tally[$0] != nil }.max { (tally[$0] ?? 0) < (tally[$1] ?? 0) }
        let quick = recent.filter(\.shortlyAfterBoot).count
        let cutTimes = events.map(\.bootAt)
        let survived = loads.filter { load in !cutTimes.contains { $0 > load.at && $0.timeIntervalSince(load.at) < 10 * 60 } }
        let peak = survived.max { $0.watts < $1.watts }
        // Per cut, the whole-machine power just before it: the black box when it ran until then, else PowerLog's last reading.
        let befores = recent.compactMap { event -> LoadPoint? in
            if event.tailIsFresh, let tail = event.tail, let watts = tail.lastWatts { return LoadPoint(at: tail.lastSeenAt, watts: watts) }
            return event.loadBefore
        }
        let before = befores.max { $0.watts < $1.watts }

        var verdict: String, evidence: [String] = [], advice: String?, loadNote: String?
        if recent.isEmpty {
            verdict = String(localized: "近 30 天没有异常断电。")
        } else if dominant == nil {
            verdict = String(localized: "近 \(last7d > 0 ? 7 : 30) 天突然断电 \(recent.count) 次：没有关机记录，也没有崩溃报告，原因码没存下来。")
            advice = String(localized: "轻仪每次开机都会记下原因码，下次断电就能分清是供电还是别的。")
        } else {
            let cause = dominant!
            let dominantCount = tally[cause] ?? 0
            switch cause {
            case .undervoltage:
                verdict = String(localized: "供电问题：主板直流输入突然掉没了（电源管理芯片记为主供电欠压 vddmain_uvlo），不是系统崩溃。")
                advice = String(localized: "查充电宝、USB-C 线、诱骗/降压板这条供电链；接原装电源跑一天对照，不断就是供电链的问题。")
            case .panic:
                verdict = String(localized: "系统崩溃（kernel panic），不是断电。")
                advice = String(localized: "看 /Library/Logs/DiagnosticReports 里的 panic 报告，找出崩溃的驱动或扩展。")
            case .thermal:
                verdict = String(localized: "过热保护关机。")
                advice = String(localized: "查散热和长时间满载的程序。")
            case .watchdog:
                verdict = String(localized: "系统卡死后被看门狗重启。")
                advice = String(localized: "看重启前的系统日志，找卡住的进程或驱动。")
            case .reset, .unknown:
                verdict = String(localized: "硬件复位，原因码里没有欠压。")
                advice = String(localized: "对照供电和外接设备排查。")
            }
            evidence.append(dominantCount == known.count
                ? String(localized: "原因码存下来的 \(known.count) 次全是\(cause.title)")
                : String(localized: "原因码存下来的 \(known.count) 次里 \(dominantCount) 次是\(cause.title)"))
            if recent.count > known.count { evidence.append(String(localized: "另 \(recent.count - known.count) 次原因码没存下来，同样没有关机记录") + (recent.contains { $0.panicReport != nil } ? "" : String(localized: "、没有崩溃报告"))) }
        }
        if !recent.isEmpty {
            if let peak, let before {
                let low = befores.filter { $0.watts < peak.watts * 0.5 }.count
                let lowest = befores.map(\.watts).min() ?? before.watts
                let range = PowerFormat.wattRange(lowest, before.watts)
                if low * 2 >= befores.count {
                    loadNote = String(localized: "不是负载过重：有读数的 \(befores.count) 次，断前整机 \(range)，\(low) 次不到 \(PowerFormat.watts(peak.watts * 0.5))；\(PowerFormat.minute(peak.at)) 跑到 \(PowerFormat.watts(peak.watts)) 反而没断")
                } else if befores.allSatisfy({ $0.watts >= peak.watts * 0.8 }) {
                    loadNote = String(localized: "断电都发生在高负载时（断前整机 \(range)），接近没出事时的最高 \(PowerFormat.watts(peak.watts))：供电可能带不动高负载")
                } else {
                    loadNote = String(localized: "断前整机 \(range)，跟负载高低关系不明显；\(PowerFormat.minute(peak.at)) 跑到 \(PowerFormat.watts(peak.watts)) 时没断")
                }
            } else if let peak {
                loadNote = String(localized: "整机跑到 \(PowerFormat.watts(peak.watts))（\(PowerFormat.minute(peak.at))）时没断")
            }
            if let loadNote { evidence.append(loadNote) }
            if let tail = recent.first(where: { $0.tailIsFresh })?.tail,
               // Graded by the minute's highest reading: a 12 V rail that fell to 9 V or below is a sag, a rail that was never 12 V is not graded.
               PowerInputThresholds.level(volts: max(tail.maxVolts ?? tail.lastVolts, tail.lastVolts)) != nil {
                evidence.append(tail.minVolts >= 12.0
                    ? String(localized: "断电前最后一分钟输入电压 \(String(format: "%.2f V", tail.minVolts))–\(String(format: "%.2f V", tail.lastVolts))，没有先往下掉：是一下子断的")
                    : String(localized: "断电前输入电压已降到 \(String(format: "%.2f V", tail.minVolts))：供电在往下掉"))
            } else if !recent.contains(where: { $0.tailIsFresh }), let event = recent.first(where: { $0.tail != nil }), let tail = event.tail {
                evidence.append(String(localized: "最后一次电压读数 \(String(format: "%.2f V", tail.lastVolts)) 在重新开机前约 \(PowerFormat.duration(event.bootAt.timeIntervalSince(tail.lastSeenAt)))，之后没有采样：断电时电压怎么变的没有记录"))
            }
            if quick > 0 {
                evidence.append(String(localized: "\(quick) 次是开机后 15 分钟内又断：开机阶段负载高，更容易触发"))
            }
            let weeklyRate = Double(last7d) / 7
            if last24h >= 3, Double(last24h) >= weeklyRate * 2 {
                evidence.append(String(localized: "近 24 小时断了 \(last24h) 次，7 天平均每天 \(String(format: "%.1f", weeklyRate)) 次：越来越频繁"))
            }
        }
        return PowerDiagnosis(generatedAt: now, since: entries.first?.at, events: events, orderlyCount: orderly,
                              last24h: last24h, last7d: last7d, last30d: last30d, currentReason: currentReason,
                              dominant: dominant, knownCount: known.count, dominantCount: dominant.flatMap { tally[$0] } ?? 0,
                              quickRepeatCount: quick, peakSurvived: peak, maxBeforeCut: before,
                              verdict: verdict, evidence: evidence, advice: advice, loadNote: loadNote)
    }
}
