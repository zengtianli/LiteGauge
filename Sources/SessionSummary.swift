import Foundation
import SystemConfiguration

/// Cadence's bounded, derived summary only. Never reads conversations, enumerates processes or collects sessions.
struct SessionSummary: Encodable, Equatable {
    var ok = false
    var state = "missing"
    var observedAt: Double?
    var expiresAt: Double?
    var mainSessions: Int?
    var subagents: Int?
    var knownMainSessions: Int?
    var knownSubagents: Int?
    var working: Int?
    var waiting: Int?
    var idle: Int?
    var unknown: Int?
    /// Only Cadence's per-host count summaries; never split an aggregate by guessing.
    var hosts: [String: SessionSummary] = [:]

    func forHost(_ role: String) -> SessionSummary { hosts[role] ?? SessionSummary(state: "missing") }

    /// One sample that came back incomplete (a busy Mac, a session just starting) does not blank the counts: a machine keeps
    /// its last complete reading for as long as that reading itself says it holds, and only then shows the incomplete one.
    func holding(_ last: SessionSummary, now: Date = Date()) -> SessionSummary {
        func keeps(_ old: SessionSummary, over new: SessionSummary) -> Bool {
            new.state == "partial" && old.state == "fresh" && (old.expiresAt ?? 0) >= now.timeIntervalSince1970
        }
        var result = keeps(last, over: self) ? last : self
        result.hosts = hosts.reduce(into: [:]) { held, entry in
            held[entry.key] = last.hosts[entry.key].map { keeps($0, over: entry.value) ? $0 : entry.value } ?? entry.value
        }
        return result
    }

    /// Working main sessions / open main sessions. A partial source never proves a denominator.
    var menuBarRatio: String {
        guard ["fresh", "partial"].contains(state), let working else { return "—" }
        // Nothing could be told about any session: that is not "0 working".
        if state == "partial", working == 0, (unknown ?? 0) > 0 { return "—" }
        return "\(working)/\(mainSessions.map(String.init) ?? "?")"
    }

    static let maximumBytes = 65_536
    static let cacheURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/AutomationMonitor/sessions-summary.json")

    private struct Counts: Decodable {
        let main_sessions: Int?, subagents: Int?, known_main_sessions: Int?, known_subagents: Int?
        let working: Int, waiting: Int, idle: Int, unknown: Int
    }
    private struct Cache: Decodable {
        let schema: Int, ok: Bool, observed_at: Double, expires_at: Double, summary: Counts
    }

    static func read(at url: URL = cacheURL, now: Date = Date()) -> SessionSummary {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return SessionSummary(state: FileManager.default.fileExists(atPath: url.path) ? "unreadable" : "missing")
        }
        defer { try? handle.close() }
        guard let bytes = try? handle.read(upToCount: maximumBytes + 1) else { return SessionSummary(state: "unreadable") }
        return decode(bytes, now: now)
    }

    static func decode(_ data: Data, now: Date) -> SessionSummary {
        var result = decodeCounts(data, now: now)
        guard data.count <= maximumBytes,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              object["schema"] as? Int == 1,
              let entries = object["hosts"] as? [[String: Any]], entries.count <= 2 else { return result }
        for role in ["air", "mini"] {
            let matches = entries.filter { $0["role"] as? String == role }
            guard matches.count == 1, var entry = matches.first else {
                result.hosts[role] = SessionSummary(state: matches.isEmpty ? "missing" : "invalid"); continue
            }
            entry["schema"] = 1
            if entry["ok"] as? Bool == false, entry["observed_at"] is NSNull, entry["expires_at"] is NSNull {
                result.hosts[role] = SessionSummary(state: "unavailable"); continue
            }
            if entry["ok"] as? Bool == false, let counts = entry["summary"] as? [String: Any], counts["working"] is NSNull {
                result.hosts[role] = SessionSummary(state: "unavailable",
                    observedAt: entry["observed_at"] as? Double, expiresAt: entry["expires_at"] as? Double); continue
            }
            guard let bytes = try? JSONSerialization.data(withJSONObject: entry) else {
                result.hosts[role] = SessionSummary(state: "invalid"); continue
            }
            result.hosts[role] = decodeCounts(bytes, now: now)
        }
        return result
    }

    private static func decodeCounts(_ data: Data, now: Date) -> SessionSummary {
        var result = SessionSummary(state: "invalid")
        guard data.count <= maximumBytes, let cache = try? JSONDecoder().decode(Cache.self, from: data), cache.schema == 1,
              cache.observed_at.isFinite, cache.expires_at.isFinite, cache.observed_at > 0, cache.expires_at > 0,
              cache.observed_at <= now.timeIntervalSince1970 else { return result }
        result.observedAt = cache.observed_at; result.expiresAt = cache.expires_at
        guard now.timeIntervalSince1970 <= cache.expires_at else { result.state = "stale"; return result }
        let s = cache.summary
        let all = [s.main_sessions, s.subagents, s.known_main_sessions, s.known_subagents, s.working, s.waiting, s.idle, s.unknown]
        guard all.compactMap({ $0 }).allSatisfy({ (0...100_000).contains($0) }) else { return result }
        if cache.ok {
            guard let main = s.main_sessions, s.subagents != nil,
                  s.working + s.waiting + s.idle + s.unknown == main else { return result }
        }
        result.ok = cache.ok; result.state = cache.ok ? "fresh" : "partial"
        // A partial cache cannot prove a total, even if an older producer supplied one.
        result.mainSessions = cache.ok ? s.main_sessions : nil
        result.subagents = cache.ok ? s.subagents : nil
        result.knownMainSessions = s.known_main_sessions; result.knownSubagents = s.known_subagents
        result.working = s.working; result.waiting = s.waiting; result.idle = s.idle; result.unknown = s.unknown
        return result
    }

    // Always emit null for unknown counts; clients must never interpret an absent source as zero.
    enum CodingKeys: String, CodingKey {
        case ok, state, observedAt, expiresAt, mainSessions, subagents, knownMainSessions, knownSubagents, working, waiting, idle, unknown, menuBarRatio, hosts
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ok, forKey: .ok); try c.encode(state, forKey: .state)
        try c.encode(observedAt, forKey: .observedAt); try c.encode(expiresAt, forKey: .expiresAt)
        try c.encode(mainSessions, forKey: .mainSessions); try c.encode(subagents, forKey: .subagents)
        try c.encode(knownMainSessions, forKey: .knownMainSessions); try c.encode(knownSubagents, forKey: .knownSubagents)
        try c.encode(working, forKey: .working); try c.encode(waiting, forKey: .waiting)
        try c.encode(idle, forKey: .idle); try c.encode(unknown, forKey: .unknown)
        try c.encode(menuBarRatio, forKey: .menuBarRatio)
        if !hosts.isEmpty { try c.encode(hosts, forKey: .hosts) }
    }
}

/// Canonical slots stay Air, Mini even when the installed app is running on Mini.
enum MacRole {
    static func local(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                      hostname: @autoclosure () -> String = MacRole.hostname) -> String {
        let file = home.appendingPathComponent("Library/Application Support/macmini-handoff/paired-claims.json")
        if let bytes = try? Data(contentsOf: file), bytes.count <= 65_536,
           let object = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any],
           object["enabled"] as? Bool == true, object["protocol"] as? Int == 1,
           let role = object["role"] as? String, ["air", "mini"].contains(role) { return role }
        return hostname().lowercased().contains("mini") ? "mini" : "air"
    }
    /// This Mac's own name from the system configuration. ProcessInfo.hostName asks DNS for it, which held the launch on
    /// the main thread for half a minute while DNS did not answer (2026-12-25).
    static var hostname: String { (SCDynamicStoreCopyLocalHostName(nil) as String?) ?? "" }
    static var peer: String { local() == "air" ? "mini" : "air" }
    /// Mini's group is this machine's own reading when the app runs on Mini, so only a shown Air group needs the peer.
    static func menuBarShowsPeer(localRole: String, showsAir: Bool) -> Bool { localRole == "air" || showsAir }
}

struct PairSessionSummary: Encodable {
    let hosts: [String: SessionSummary]
    init(_ summary: SessionSummary) { hosts = ["air": summary.forHost("air"), "mini": summary.forHost("mini")] }
    var ok: Bool { hosts.values.allSatisfy(\.ok) }
    var lines: [String] {
        ["air", "mini"].flatMap { role in
            [role == "air" ? "Air" : "Mini"] + SessionSummaryWords.load().lines(hosts[role]!)
        }
    }
    private enum CodingKeys: String, CodingKey { case ok, hosts }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ok, forKey: .ok); try c.encode(hosts, forKey: .hosts)
    }
}

/// Runtime wording lives in data, with bundled defaults for missing or invalid overrides.
struct SessionSummaryWords {
    private var values: [String: String]
    static let defaults = [
        "title": String(localized: "AI 会话 · 主会话 {main}  ›"), "unknown": String(localized: "未知"),
        "states": String(localized: "工作 {working} · 等待 {waiting} · 空闲 {idle} · 未知 {unknown}"),
        "children": String(localized: "子 agent {subagents}"), "partial": String(localized: "总数未知 · 已核主会话 {knownMain} · 子 agent {knownSub}"),
        "missing": String(localized: "尚无 Cadence 摘要 · 状态未知"), "unreadable": String(localized: "摘要暂不可读 · 状态未知"),
        "invalid": String(localized: "摘要格式有误 · 状态未知"), "stale": String(localized: "Cadence 摘要已过期 · 状态未知"),
        "unavailable": String(localized: "连接或采样不可用 · 状态未知"),
        "tallyMissing": String(localized: "未安装 Tally，无法打开 AI 会话"), "routeMissing": String(localized: "这版 Tally 尚未提供跳转入口"),
        "openFailed": String(localized: "Tally 未接受跳转请求"), "requested": String(localized: "已请求 Tally 打开主窗口"),
        "preview": String(localized: "将请求 Tally 打开主窗口"),
        "mini.fresh": String(localized: "已采样"), "mini.sample": String(localized: "Cadence 采样"), "mini.partial": String(localized: "部分读数"),
        "mini.missing": String(localized: "等待 Cadence 采样"), "mini.invalid": String(localized: "摘要无效 · 未知"),
        "mini.unavailable": String(localized: "连接不可用 · 未知"), "mini.stale": String(localized: "采样已过期 · 未知"),
        "mini.paused": String(localized: "检测已暂停"), "mini.unreadable": String(localized: "摘要不可读 · 未知"),
        "resources.local": String(localized: "本机"), "resources.mini": "Mini"
    ]
    /// Files read one over another: a later one wins, and a key it does not have stays with the one before it.
    init(layers: [Data]) {
        values = Self.defaults
        for words in layers.compactMap(Self.parse) { values.merge(words) { _, updated in updated } }
    }
    init(data: Data? = nil) { self.init(layers: data.map { [$0] } ?? []) }
    /// The entry opened Cadence until 2027-01-02. A file written before that carries this key, is still taken, and leaves
    /// every line about opening the other app to the bundled copy, since its own name the wrong app.
    private static let retiredKey = "cadenceMissing"
    private static let navigationKeys = ["routeMissing", "openFailed", "requested", "preview"]
    /// The production parser, also HotData's check before a published file is taken.
    static func parse(_ data: Data) -> [String: String]? {
        guard data.count <= SessionSummary.maximumBytes, var words = try? JSONDecoder().decode([String: String].self, from: data),
              !words.isEmpty, words.allSatisfy({ (defaults[$0.key] != nil || $0.key == retiredKey)
                  && !$0.value.isEmpty && $0.value.count <= 160 && !$0.value.contains("\n") })
        else { return nil }
        if words.removeValue(forKey: retiredKey) != nil, words["tallyMissing"] == nil { navigationKeys.forEach { words[$0] = nil } }
        return words
    }
    /// Support folder first, then the bundled copy (HotData); the English UI reads session-summary-words.en.json.
    /// Kept per process like HotThresholds; every HotData.refresh drops it, so an edited local copy shows up then.
    static func load() -> SessionSummaryWords {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        var layers: [Data] = []
        for name in Set(["session-summary-words.json", HotData.localized("session-summary-words.json")]).sorted(by: { $0.count < $1.count }) {
            // The bundled copy goes under the support one, so a key an older local file lacks reads in the right language.
            if let bundled = HotData.resourceDirectory().flatMap({ HotData.read($0.appendingPathComponent(name)) }) { layers.append(bundled) }
            if let found = HotData.data(name), found.source == "support" { layers.append(found.data) }
        }
        let words = SessionSummaryWords(layers: layers)
        cached = words
        return words
    }
    static func reload() { lock.lock(); cached = nil; lock.unlock() }
    private static let lock = NSLock()
    private static var cached: SessionSummaryWords?
    subscript(_ key: String) -> String { values[key] ?? key }
    func text(_ key: String, counts: [String: Int?]) -> String {
        counts.reduce(self[key]) { $0.replacingOccurrences(of: "{\($1.key)}", with: $1.value.map(String.init) ?? self["unknown"]) }
    }
    func lines(_ summary: SessionSummary) -> [String] {
        let counts = ["main": summary.mainSessions, "subagents": summary.subagents, "knownMain": summary.knownMainSessions,
                      "knownSub": summary.knownSubagents, "working": summary.working, "waiting": summary.waiting,
                      "idle": summary.idle, "unknown": summary.unknown]
        return [text("title", counts: counts), summary.working == nil ? self[summary.state] : text("states", counts: counts),
                summary.state == "partial" ? text("partial", counts: counts) : text("children", counts: counts)]
    }
}
