import Foundation

func runSessionSummaryTests(_ check: (Bool, String) -> Void) {
    let now = Date(timeIntervalSince1970: 1100)
    func cache(_ changed: [String: Any] = [:], counts: [String: Any] = [:]) -> Data {
        var summary: [String: Any] = ["main_sessions": 5, "subagents": 7, "known_main_sessions": 5, "known_subagents": 7,
                                     "working": 2, "waiting": 1, "idle": 1, "unknown": 1]
        summary.merge(counts) { _, value in value }
        var object: [String: Any] = ["schema": 1, "ok": true, "observed_at": 1000, "expires_at": 1120, "summary": summary]
        object.merge(changed) { _, value in value }
        return try! JSONSerialization.data(withJSONObject: object)
    }
    let fresh = SessionSummary.decode(cache(), now: now)
    check(fresh.ok && fresh.mainSessions == 5 && fresh.subagents == 7 && fresh.working == 2 && fresh.unknown == 1,
          "sessions: primary and child counts remain separate; unknown is a real state")
    check(fresh.menuBarRatio == "2/5", "sessions: menu-bar ratio counts main sessions without adding children")
    check(SessionSummary.decode(cache(), now: Date(timeIntervalSince1970: 1120)).ok
          && SessionSummary.decode(cache(), now: Date(timeIntervalSince1970: 1120.001)).state == "stale",
          "sessions: actual expires_at is inclusive; no invented TTL")
    check(SessionSummary.decode(cache(["expires_at": 1101]), now: now).ok
          && SessionSummary.decode(cache(["expires_at": 1099]), now: now).mainSessions == nil,
          "sessions: changing the producer TTL changes freshness and clears stale counts")
    check(SessionSummary.decode(cache(["observed_at": 1101]), now: now).state == "invalid",
          "sessions: future timestamps never masquerade as current observations")
    let partial = SessionSummary.decode(cache(["ok": false], counts: ["main_sessions": NSNull(), "subagents": NSNull()]), now: now)
    check(!partial.ok && partial.state == "partial" && partial.mainSessions == nil && partial.knownMainSessions == 5 && partial.knownSubagents == 7,
          "sessions: incomplete coverage keeps known counts but total remains unknown")
    check(partial.menuBarRatio == "2/?", "sessions: incomplete coverage never puts the observed lower bound in the denominator")
    check(SessionSummary.decode(cache(), now: Date(timeIntervalSince1970: 1121)).menuBarRatio == "—"
          && SessionSummary().menuBarRatio == "—", "sessions: stale or missing cache clears the menu-bar ratio")
    // One incomplete sample keeps the last complete counts until those expire by their own time.
    let blind = SessionSummary.decode(cache(["ok": false], counts: ["main_sessions": NSNull(), "subagents": NSNull(), "working": 0, "waiting": 0, "idle": 0, "unknown": 5]), now: now)
    let whole = SessionSummary(hosts: ["mini": fresh, "air": blind]), broken = SessionSummary(hosts: ["mini": blind, "air": fresh])
    check(blind.menuBarRatio == "—" && blind.holding(fresh, now: now).menuBarRatio == "2/5" && partial.holding(blind, now: now).menuBarRatio == "2/?"
          && blind.holding(fresh, now: Date(timeIntervalSince1970: 1121)).menuBarRatio == "—",
          "sessions: an incomplete sample keeps the last complete counts only until they expire")
    check(broken.holding(whole, now: now).hosts.mapValues(\.menuBarRatio) == ["mini": "2/5", "air": "2/5"]
          && broken.holding(broken.holding(whole, now: now), now: Date(timeIntervalSince1970: 1121)).forHost("mini").menuBarRatio == "—"
          && SessionSummary(hosts: ["mini": SessionSummary(state: "stale")]).holding(whole, now: now).forHost("mini").menuBarRatio == "—",
          "sessions: each machine is held on its own; a stale or missing source is never covered up")
    check(SessionSummary.decode(cache(["ok": false]), now: now).mainSessions == nil,
          "sessions: ok false never proves a total even if a producer supplied one")
    for (name, data) in [
        ("broken", Data("{".utf8)), ("unsupported", cache(["schema": 2])), ("missing expiry", cache(["expires_at": NSNull()])),
        ("negative", cache(counts: ["waiting": -1])), ("overflow", cache(counts: ["working": Int.max])),
        ("fractional", cache(counts: ["main_sessions": 1.2])), ("null state", cache(counts: ["unknown": NSNull()])),
        ("inconsistent", cache(counts: ["main_sessions": 4])), ("oversized", Data(repeating: 32, count: SessionSummary.maximumBytes + 1))
    ] {
        let value = SessionSummary.decode(data, now: now)
        check(!value.ok && value.mainSessions == nil && value.subagents == nil, "sessions: \(name) is unknown, never zero")
    }
    let zero = SessionSummary.decode(cache(counts: ["main_sessions": 0, "subagents": 0, "known_main_sessions": 0, "known_subagents": 0,
                                                  "working": 0, "waiting": 0, "idle": 0, "unknown": 0]), now: now)
    check(zero.ok && zero.mainSessions == 0 && zero.subagents == 0, "sessions: genuinely observed zero remains zero")
    check(zero.menuBarRatio == "0/0", "sessions: zero and an unavailable total remain distinct")
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("litegauge-sessions-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("summary.json")
    check(SessionSummary.read(at: file, now: now).state == "missing", "sessions: no cache is missing")
    try! cache().write(to: file)
    let before = try! Data(contentsOf: file)
    check(SessionSummary.read(at: file, now: now).ok && (try! Data(contentsOf: file)) == before,
          "sessions: bounded file read leaves owner cache unchanged")
    try! Data(repeating: 32, count: SessionSummary.maximumBytes + 1).write(to: file)
    check(SessionSummary.read(at: file, now: now).state == "invalid", "sessions: file read is bounded")
    let json = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(SessionSummary())) as! [String: Any]
    check(json["mainSessions"] is NSNull && json["subagents"] is NSNull && json["working"] is NSNull,
          "sessions: machine output emits explicit nulls for absent data")
    check(json["menuBarRatio"] as? String == "—", "sessions: CLI exports the same compact representation")
    let words = SessionSummaryWords()
    check(words.lines(fresh)[0].contains("5") && words.lines(fresh)[2].contains("7")
          && words.lines(SessionSummary())[0].contains("未知") && words.lines(partial)[2].contains("已核主会话 5"),
          "sessions: GUI and CLI text consume exactly the same counts")
    let changed = SessionSummaryWords(data: Data(#"{"title":"会话 {main}","stale":"稍后刷新"}"#.utf8))
    check(changed.lines(fresh)[0] == "会话 5" && changed["stale"] == "稍后刷新", "sessions: a wording key changes without rebuilding")
    check(SessionSummaryWords(data: Data(#"{"title":"","stale":"替换"}"#.utf8))["stale"] == words["stale"],
          "sessions: invalid wording falls back as a whole")
    // The entry opens Tally since 2027-01-02. A support or published file from before has cadenceMissing and no tallyMissing:
    // it is still taken, its other wording counts, and what it says about opening Cadence does not.
    let older = Data(#"{"title":"会话 {main}","cadenceMissing":"未安装 Cadence","routeMissing":"Cadence 没有入口","requested":"已请求 Cadence"}"#.utf8)
    check(SessionSummaryWords.parse(older) == ["title": "会话 {main}"] && HotData.valid("session-summary-words.json", older)
          && SessionSummaryWords.parse(Data(#"{"cadenceMissing":"未安装 Cadence"}"#.utf8)) != nil,
          "sessions: a wording file from before Tally is accepted without its Cadence lines")
    let bundledWords = Data(#"{"title":"AI {main}","tallyMissing":"No Tally","routeMissing":"No route"}"#.utf8)
    let overOlder = SessionSummaryWords(layers: [bundledWords, older])
    check(overOlder["tallyMissing"] == "No Tally" && overOlder["routeMissing"] == "No route" && overOlder["requested"] == words["requested"]
          && overOlder.lines(fresh)[0] == "会话 5", "sessions: a key the older file lacks comes from the bundled wording")
    check(SessionSummaryWords.parse(Data(#"{"tallyMissing":"装 Tally","requested":"已请求"}"#.utf8)) == ["tallyMissing": "装 Tally", "requested": "已请求"],
          "sessions: a current wording file may change the navigation lines")
    for name in ["session-summary-words.json", "session-summary-words.en.json"] {
        let shipped = (try? Data(contentsOf: URL(fileURLWithPath: "Resources/" + name))).flatMap(SessionSummaryWords.parse) ?? [:]
        check(["tallyMissing", "routeMissing", "openFailed", "requested", "preview"].allSatisfy { shipped[$0]?.contains("Tally") == true },
              "sessions: \(name) names Tally in every navigation line")
    }
    check((try? CLI.parse(["sessions", "status", "--json"], invokedAs: "litegauge").get()) == .sessions(json: true, open: false, dryRun: false)
          && (try? CLI.parse(["sessions", "open", "--dry-run"], invokedAs: "litegauge").get()) == .sessions(json: false, open: true, dryRun: true),
          "sessions: explicit query and navigation commands parse")
    check([[], ["refresh"], ["status", "--dry-run"], ["open", "--yes"]].allSatisfy {
        if case .failure = CLI.parse(["sessions"] + $0, invokedAs: "litegauge") { return true }; return false
    }, "sessions: wrong commands and flags are rejected")
    func pair(_ airExpiry: Double = 1120, _ miniExpiry: Double = 1120,
              changedAir: [String: Any] = [:], changedMini: [String: Any] = [:]) -> Data {
        var root = try! JSONSerialization.jsonObject(with: cache(["expires_at": min(airExpiry, miniExpiry)])) as! [String: Any]
        var air = try! JSONSerialization.jsonObject(with: cache(["expires_at": airExpiry])) as! [String: Any]
        var mini = try! JSONSerialization.jsonObject(with: cache(["expires_at": miniExpiry])) as! [String: Any]
        air["role"] = "air"; mini["role"] = "mini"
        air.merge(changedAir) { _, updated in updated }; mini.merge(changedMini) { _, updated in updated }
        root["hosts"] = [air, mini]
        return try! JSONSerialization.data(withJSONObject: root)
    }
    let both = SessionSummary.decode(pair(), now: now)
    check(both.forHost("air").menuBarRatio == "2/5" && both.forHost("mini").menuBarRatio == "2/5",
          "dual AI: two independent host counts never copy the aggregate")
    check(both == SessionSummary.decode(pair(), now: now) && both != SessionSummary.decode(pair(changedMini: ["expires_at": 1099]), now: now),
          "dual AI: the same cache compares equal, so an open panel is not rebuilt; one host going stale does not")
    check(!MacRole.menuBarShowsPeer(localRole: "mini", showsAir: false) && MacRole.menuBarShowsPeer(localRole: "mini", showsAir: true)
          && MacRole.menuBarShowsPeer(localRole: "air", showsAir: false), "dual Mac: the menu bar reads the peer only when it draws it")
    let airOffline = SessionSummary.decode(pair(1099, 1120), now: now)
    check(airOffline.forHost("air").menuBarRatio == "—" && airOffline.forHost("mini").ok,
          "dual AI: expired Air leaves Mini fresh even when aggregate expiry is old")
    let miniOffline = SessionSummary.decode(pair(1120, 1099), now: now)
    check(miniOffline.forHost("mini").menuBarRatio == "—" && miniOffline.forHost("air").ok,
          "dual AI: expired Mini leaves Air fresh")
    check(SessionSummary.decode(pair(1099, 1099), now: now).hosts.values.allSatisfy { $0.working == nil },
          "dual AI: both unavailable slots remain present and clear old counts")
    let brokenHost = SessionSummary.decode(pair(changedAir: ["summary": "broken"]), now: now)
    check(brokenHost.forHost("air").state == "invalid" && brokenHost.forHost("mini").ok,
          "dual AI: corrupt Air cannot clear valid Mini")
    let partialCounts = try! JSONSerialization.jsonObject(with: cache(["ok": false], counts: ["main_sessions": NSNull(), "subagents": NSNull()])) as! [String: Any]
    let ownPartial = SessionSummary.decode(pair(changedMini: ["ok": false, "summary": partialCounts["summary"]!]), now: now)
    check(ownPartial.forHost("mini").menuBarRatio == "2/?" && ownPartial.forHost("air").menuBarRatio == "2/5",
          "dual AI: partial denominator is unknown only for its own host")
    check(SessionSummary.decode(cache(), now: now).forHost("air").menuBarRatio == "—",
          "dual AI: legacy aggregate cannot masquerade as either host")
    let unavailable = SessionSummary.decode(pair(changedMini: ["ok": false, "observed_at": NSNull(), "expires_at": NSNull()]), now: now)
    check(unavailable.forHost("mini").state == "unavailable" && unavailable.forHost("air").ok,
          "dual AI: unobserved peer is unavailable, not zero or a format error")
    let pairJSON = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(PairSessionSummary(both))) as! [String: Any]
    check(pairJSON["mainSessions"] == nil && (pairJSON["hosts"] as? [String: Any])?.count == 2,
          "dual AI: CLI exports only each host, without aggregate AI")
    check(MacRole.local(home: root, hostname: "Example-Mini.local") == "mini"
          && MacRole.local(home: root, hostname: "Example-Air.local") == "air", "dual Mac: deterministic role fallback")
}
