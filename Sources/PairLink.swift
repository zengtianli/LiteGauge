import Foundation
import CoreFoundation

enum ConnectionWords {
    static let defaults = ["direct":String(localized: "直连"), "easytier":"EasyTier", "vps":"VPS", "unknown":String(localized: "未知"),
                           "unavailable":String(localized: "离线"), "stale":String(localized: "过期"), "skipped":String(localized: "VPS承载"), "automatic":String(localized: "自动"),
                           "sync":String(localized: "同步"), "header":String(localized: "两机连接"), "latency":String(localized: "响应延迟"),
                           "note":String(localized: "延迟为 SSH 响应耗时 · 未使用路线速度为 —")]
    /// The production parser, also HotData's check before a published file is taken.
    static func parse(_ data: Data) -> [String: String]? {
        guard data.count <= HotData.maximumBytes, let values = try? JSONDecoder().decode([String: String].self, from: data),
              !values.isEmpty else { return nil }
        return values.filter { !$0.value.isEmpty && $0.value.count <= 100 }
    }
    /// Support folder first, then the bundled copy (HotData); the English UI reads connection-words.en.json.
    static func load() -> [String: String] {
        var words = defaults
        for name in Set(["connection-words.json", HotData.localized("connection-words.json")]).sorted(by: { $0.count < $1.count }) {
            if let found = HotData.data(name), let values = parse(found.data) { words.merge(values) { _, new in new } }
        }
        return words
    }
}

/// Connection quality has the same semantic levels as resource readings. These are observed
/// transfer rates, not a measurement of link capacity; an idle or missing sample has no grade.
enum PairLinkThresholds {
    // Defaults 100 ms / 300 ms, 1 MB/s / 100 KB/s; thresholds.json (HotData) may change them without a new build.
    static var latencyNormalThroughMilliseconds: Double { HotThresholds.current.latencyNormalThroughMilliseconds }
    static var latencyWarningThroughMilliseconds: Double { HotThresholds.current.latencyWarningThroughMilliseconds }
    static var speedNormalAtBytesPerSecond: Double { HotThresholds.current.speedNormalAtBytesPerSecond }
    static var speedWarningAtBytesPerSecond: Double { HotThresholds.current.speedWarningAtBytesPerSecond }

    static func latencyLevel(milliseconds: Double?) -> MetricLevel? {
        guard let milliseconds, milliseconds.isFinite, milliseconds >= 0 else { return nil }
        if milliseconds <= latencyNormalThroughMilliseconds { return .normal }
        return milliseconds <= latencyWarningThroughMilliseconds ? .warning : .critical
    }

    static func speedLevel(bytesPerSecond: Double?) -> MetricLevel? {
        guard let bytesPerSecond, bytesPerSecond.isFinite, bytesPerSecond > 0 else { return nil }
        if bytesPerSecond >= speedNormalAtBytesPerSecond { return .normal }
        return bytesPerSecond >= speedWarningAtBytesPerSecond ? .warning : .critical
    }
}

struct PairRouteReading: Encodable, Equatable {
    var id: String
    var availability = "unknown"
    var responseMilliseconds: Double?
    var lane = LinkLane(state: "inactive")
    var latencyLevel: MetricLevel? {
        if availability == "unavailable" { return .critical }
        guard availability == "available" else { return nil }
        return PairLinkThresholds.latencyLevel(milliseconds: responseMilliseconds)
    }
    func latencyText(words: [String:String], compact: Bool = false) -> String {
        guard availability == "available", let milliseconds = responseMilliseconds, milliseconds.isFinite, milliseconds >= 0 else {
            return compact ? "—" : words[availability] ?? "—"
        }
        if milliseconds >= 1000 { return String(format: compact ? "%.1fs" : "%.2fs", milliseconds / 1000) }
        return String(format: compact ? "%.0f" : "%.0fms", milliseconds)
    }
    private enum Keys: String, CodingKey { case id, availability, responseMilliseconds, latencyLevel, lane }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(id, forKey: .id); try c.encode(availability, forKey: .availability)
        try c.encodeIfPresent(responseMilliseconds, forKey: .responseMilliseconds)
        try c.encode(latencyLevel?.rawValue, forKey: .latencyLevel); try c.encode(lane, forKey: .lane)
    }
}

/// Both machines consume the same Air-owned route authority. No shell, SSH or extra sampling in the app.
struct PairRouteSnapshot {
    var state = "missing"
    var selected: String?
    var forward: String?
    var forwardState: String?
    var observedAt: Date?
    var routes = [PairRouteReading(id: "direct"), PairRouteReading(id: "easytier"), PairRouteReading(id: "vps")]
    static func family(_ raw: String?) -> String? {
        switch raw { case "lan", "lan_return": return "direct"
        case "easytier", "vps": return raw
        default: return nil }
    }
    static func parse(_ data: Data?, now: Date = Date()) -> PairRouteSnapshot {
        var result = PairRouteSnapshot()
        guard let data, data.count <= 65_536, let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String:Any],
              (obj["schema"] as? Int) == 1, let at = number(obj["observed_at"]),
              let source = obj["routes"] as? [String:[String:Any]] else { return result }
        result.observedAt = Date(timeIntervalSince1970: at)
        guard (0...30).contains(now.timeIntervalSince(result.observedAt!)) else {
            result.state = "stale"
            result.routes = result.routes.map { var row = $0; row.availability = "stale"; return row }
            return result
        }
        result.state = "fresh"
        if obj["ready"] as? Bool == true { result.selected = family(obj["selected"] as? String) }
        for index in result.routes.indices {
            let id = result.routes[index].id
            let candidates = (id == "direct" ? ["lan", "lan_return"] : [id]).compactMap { source[$0] }
            let healthy = candidates.filter { $0["ok"] as? Bool == true && number($0["score_s"]) != nil }
            if let best = healthy.min(by: { number($0["score_s"])! < number($1["score_s"])! }),
               let seconds = number(best["score_s"]), seconds >= 0, seconds <= 60 {
                result.routes[index].availability = "available"
                result.routes[index].responseMilliseconds = seconds * 1000
            } else if candidates.contains(where: { $0["skipped"] as? Bool == true }) {
                result.routes[index].availability = "skipped"
            } else if !candidates.isEmpty && candidates.allSatisfy({ $0["ok"] as? Bool == false }) {
                result.routes[index].availability = "unavailable"
            }
        }
        if !result.routes.contains(where: { $0.id == result.selected && $0.availability == "available" }) { result.selected = nil }
        if let f = obj["data_forward"] as? [String:Any], let at = number(f["observed_at"]),
           (0...30).contains(now.timeIntervalSince1970 - at) {
            result.forwardState = f["state"] as? String
            if ["connected", "lan_direct"].contains(result.forwardState ?? "") { result.forward = family(f["route"] as? String) }
        }
        return result
    }
    private static func number(_ raw: Any?) -> Double? {
        guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }
    static func read(home: URL, now: Date = Date()) -> PairRouteSnapshot {
        let cache = home.appendingPathComponent("Library/Caches/macmini-handoff")
        let local = cache.appendingPathComponent("network.json")
        let peer = cache.appendingPathComponent("network-air.json")
        let isMini = MacRole.local(home: home) == "mini"
        var data = try? Data(contentsOf: isMini ? peer : local)
        if !isMini, let raw = data, var obj = (try? JSONSerialization.jsonObject(with: raw)) as? [String:Any],
           let f = try? Data(contentsOf: home.appendingPathComponent("Library/Application Support/macmini-handoff/data-forward.json")),
           let forward = (try? JSONSerialization.jsonObject(with: f)) as? [String:Any] {
            obj["data_forward"] = forward
            data = try? JSONSerialization.data(withJSONObject: obj)
        }
        return parse(data, now: now)
    }
    func applying(to value: PairLinkReading) -> PairLinkReading {
        var reading = value
        reading.routes = routes; reading.routeState = state; reading.routeObservedAt = observedAt
        reading.selectedRoute = selected
        // Non-loopback Syncthing connections are native direct streams. A forwarded stream must be
        // attributed to its actual data-forward owner, never to the gate's newer SSH choice.
        reading.syncRoute = value.currentRoute == "direct" ? "direct" : value.currentRoute == "relay" && value.relayIsSSHForward ? forward : nil
        for i in reading.routes.indices {
            let id = reading.routes[i].id
            if id == "direct" { reading.routes[i].lane = value.direct }
            else if value.relayIsSSHForward && id == forward { reading.routes[i].lane = value.relay }
        }
        return reading
    }
}

/// Syncthing's existing per-connection byte counters, read only through its local API.
/// No route changes, test traffic, processes or timer. The original metric tick owns sampling.
struct LinkLane: Encodable, Equatable {
    var state = "unavailable"
    var bytesPerSecond: Double?
    var incomingBytesPerSecond: Double?
    var outgoingBytesPerSecond: Double?
    var connections = 0
    var text: String { PairLinkReading.format(bytesPerSecond) }
    var speedLevel: MetricLevel? { level(bytesPerSecond) }
    var incomingSpeedLevel: MetricLevel? { level(incomingBytesPerSecond) }
    var outgoingSpeedLevel: MetricLevel? { level(outgoingBytesPerSecond) }
    private func level(_ bytesPerSecond: Double?) -> MetricLevel? {
        guard state == "fresh" else { return nil }
        return PairLinkThresholds.speedLevel(bytesPerSecond: bytesPerSecond)
    }
    private enum Keys: String, CodingKey {
        case state, bytesPerSecond, incomingBytesPerSecond, outgoingBytesPerSecond, connections
        case speedLevel, incomingSpeedLevel, outgoingSpeedLevel
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(state, forKey: .state); try c.encode(bytesPerSecond, forKey: .bytesPerSecond)
        try c.encode(incomingBytesPerSecond, forKey: .incomingBytesPerSecond)
        try c.encode(outgoingBytesPerSecond, forKey: .outgoingBytesPerSecond); try c.encode(connections, forKey: .connections)
        try c.encode(speedLevel?.rawValue, forKey: .speedLevel)
        try c.encode(incomingSpeedLevel?.rawValue, forKey: .incomingSpeedLevel)
        try c.encode(outgoingSpeedLevel?.rawValue, forKey: .outgoingSpeedLevel)
    }
}

struct PairLinkReading: Encodable, Equatable {
    var state = "missing"
    var sampledAt: Date?
    var currentRoute: String?
    var direct = LinkLane(), relay = LinkLane()
    var relayIsSSHForward = false
    var routes = [PairRouteReading(id: "direct"), PairRouteReading(id: "easytier"), PairRouteReading(id: "vps")]
    var routeState = "missing"
    var routeObservedAt: Date?
    var selectedRoute: String?
    var syncRoute: String?
    var ok: Bool { state == "fresh" }
    static func format(_ value: Double?, compact: Bool = false) -> String {
        guard let value, value.isFinite, value >= 0 else { return "—" }
        let suffix = compact ? "" : "B/s"
        for (scale, unit) in [(1e9, "G"), (1e6, "M"), (1e3, "K")] where value >= scale {
            return String(format: value / scale >= 100 ? "%.0f" : "%.1f", value / scale) + unit + suffix
        }
        return String(format: "%.0f", value) + (compact ? "B" : " B/s")
    }
    var note: String {
        switch state {
        case "fresh": return String(localized: "两机文件同步 · 收发合计 · 每2秒更新")
        case "warming": return String(localized: "正在取得第二次读数")
        case "paused": return String(localized: "速度显示已关闭")
        case "disconnected": return String(localized: "两机未连接")
        case "missing": return String(localized: "未配置两机文件同步")
        default: return String(localized: "连接统计暂不可用")
        }
    }
    var lines: [String] {
        let words = ConnectionWords.load()
        return ["Air ↔ Mini · " + note, routeSummary(words: words)] + routes.map {
            (words[$0.id] ?? $0.id) + " " + $0.lane.text + " · " + $0.latencyText(words: words)
            + (syncRoute == $0.id ? String(localized: " · 同步当前") : "")
        }
    }
    func routeSummary(words: [String:String]) -> String {
        (words["automatic"] ?? String(localized: "自动")) + "：" + (selectedRoute.flatMap { words[$0] } ?? "—")
        + "  ·  " + (words["sync"] ?? String(localized: "同步")) + "：" + (syncRoute.flatMap { words[$0] } ?? "—")
    }
    private enum Keys: String, CodingKey { case ok, state, sampledAt, currentRoute, direct, relay, routes, routeState, routeObservedAt, selectedRoute, syncRoute }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(ok, forKey: .ok); try c.encode(state, forKey: .state)
        try c.encode(sampledAt, forKey: .sampledAt); try c.encode(currentRoute, forKey: .currentRoute)
        try c.encode(direct, forKey: .direct); try c.encode(relay, forKey: .relay)
        try c.encode(routes, forKey: .routes); try c.encode(routeState, forKey: .routeState)
        try c.encode(routeObservedAt, forKey: .routeObservedAt); try c.encode(selectedRoute, forKey: .selectedRoute)
        try c.encode(syncRoute, forKey: .syncRoute)
    }
}

/// Pure counter maths: route switches and individual connection resets start a new baseline.
final class PairLinkCounter {
    struct Counter { let route: String, incoming: UInt64, outgoing: UInt64 }
    private var previous: [String: Counter] = [:]
    private var previousAt: Date?
    private var last: PairLinkReading?
    func reset() { previous = [:]; previousAt = nil; last = nil }
    static func loopback(_ address: String) -> Bool {
        address.hasPrefix("127.") || address.hasPrefix("[::1]:") || address.hasPrefix("[::ffff:127.")
    }
    static func route(address: String, type: String) -> String? {
        let kind = type.lowercased()
        if kind.hasPrefix("relay") { return "relay" }
        guard kind.hasPrefix("tcp") || kind.hasPrefix("quic") else { return nil }
        // SSH forwards look local to Syncthing. Test this before any LAN classification.
        if loopback(address) {
            return "relay"
        }
        guard !address.isEmpty else { return nil }
        return "direct"
    }
    func sample(_ data: Data, peer: String, now: Date) -> PairLinkReading {
        var result = PairLinkReading(state: "unavailable")
        guard data.count <= 1_048_576,
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let peers = obj["connections"] as? [String: [String: Any]], peers.count <= 64,
              let value = peers[peer] else { reset(); return result }
        guard value["connected"] as? Bool == true, value["paused"] as? Bool != true else {
            reset(); return PairLinkReading(state: "disconnected", sampledAt: now)
        }
        let rows: [[String: Any]]
        if let primary = value["primary"] as? [String: Any] {
            // Syncthing omits secondary when only the primary connection exists.
            let secondary: [[String: Any]]
            if let raw = value["secondary"] {
                guard let connections = raw as? [[String: Any]], connections.count <= 32 else { reset(); return result }
                secondary = connections
            } else { secondary = [] }
            rows = [primary] + secondary
        } else { rows = [value] }
        var counters: [String: Counter] = [:]
        func number(_ raw: Any?) -> UInt64? {
            guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
            return UInt64(n.stringValue)
        }
        let clock = ISO8601DateFormatter()
        for row in rows {
            guard let address = row["address"] as? String, let type = row["type"] as? String,
                  let route = Self.route(address: address, type: type),
                  let start = row["startedAt"] as? String, let stamp = row["at"] as? String,
                  let at = clock.date(from: stamp), (-2...6).contains(now.timeIntervalSince(at)),
                  let incoming = number(row["inBytesTotal"]), let outgoing = number(row["outBytesTotal"]) else { reset(); return result }
            let key = type + "|" + address + "|" + start
            guard counters[key] == nil else { reset(); return result }
            counters[key] = Counter(route: route, incoming: incoming, outgoing: outgoing)
        }
        let interval = previousAt.map { now.timeIntervalSince($0) } ?? 0
        result.sampledAt = now
        result.currentRoute = (rows.first?["address"] as? String).flatMap { address in
            (rows.first?["type"] as? String).flatMap { Self.route(address: address, type: $0) }
        }
        // A forced sample right after the timer's (menu opened, refresh): too short to measure, so the last reading
        // and its baseline stand. Any changed or reset connection still starts over below.
        if var last, interval >= 0, interval < 0.5, counters.count == previous.count,
           counters.allSatisfy({ key, counter in
               guard let old = previous[key] else { return false }
               return old.route == counter.route && counter.incoming >= old.incoming && counter.outgoing >= old.outgoing
           }) {
            last.currentRoute = result.currentRoute
            return last
        }
        func lane(_ route: String) -> LinkLane {
            let current = counters.filter { $0.value.route == route }
            guard !current.isEmpty else { return LinkLane(state: "inactive") }
            var lane = LinkLane(state: "warming", connections: current.count)
            guard interval >= 0.5 && interval <= 6 else { return lane }
            var incoming = 0.0, outgoing = 0.0
            for (key, counter) in current {
                guard let old = previous[key], old.route == route,
                      counter.incoming >= old.incoming, counter.outgoing >= old.outgoing else { return lane }
                incoming += Double(counter.incoming - old.incoming) / interval
                outgoing += Double(counter.outgoing - old.outgoing) / interval
            }
            guard incoming.isFinite, outgoing.isFinite, incoming + outgoing <= 1e12 else { return lane }
            lane.state = "fresh"; lane.incomingBytesPerSecond = incoming; lane.outgoingBytesPerSecond = outgoing
            lane.bytesPerSecond = incoming + outgoing
            return lane
        }
        result.direct = lane("direct"); result.relay = lane("relay")
        result.relayIsSSHForward = result.relay.connections > 0 && rows.allSatisfy { row in
            guard let address = row["address"] as? String, let type = row["type"] as? String else { return false }
            return Self.route(address: address, type: type) != "relay" || (Self.loopback(address) && !type.lowercased().hasPrefix("relay"))
        }
        result.state = result.direct.state == "fresh" || result.relay.state == "fresh" ? "fresh" : "warming"
        previous = counters; previousAt = now; last = result
        return result
    }
}

/// Reads only GUI address/key and the paired folder's device IDs; none is exported.
final class PairLinkConfiguration: NSObject, XMLParserDelegate {
    var address = "", key = "", tls = false
    var devices: [String] = []
    private var stack: [String] = [], text = "", folder = false
    private let pairPath: String
    init(home: URL) { pairPath = home.appendingPathComponent("mac-pair").path }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        stack.append(name); text = ""
        if name == "gui" { tls = attributes["tls"] == "true" }
        if name == "folder" { folder = attributes["path"] == pairPath }
        if name == "device", folder, let id = attributes["id"] { devices.append(id) }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if stack.contains("gui"), name == "address" { address = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        if stack.contains("gui"), name == "apikey" { key = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        if name == "folder" { folder = false }
        _ = stack.popLast(); text = ""
    }
    static func loopbackURL(address: String, tls: Bool) -> URL? {
        guard let c = URLComponents(string: (tls ? "https://" : "http://") + address),
              let host = c.host, ["127.0.0.1", "::1", "[::1]"].contains(host),
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              c.path.isEmpty, let port = c.port, (1...65535).contains(port) else { return nil }
        return c.url
    }
}

private final class LoopbackSessionGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

struct PairLinkPolling {
    private var lastAttempt: TimeInterval = -.infinity
    private var retryDelay: TimeInterval = 0
    private var last: PairLinkReading?

    mutating func sample(panelOpen: Bool, now: TimeInterval, read: () -> PairLinkReading) -> PairLinkReading {
        // Two ticks leave headroom below the counter's 6 s limit. Allow timer leeway.
        let interval = retryDelay > 0 ? retryDelay : (panelOpen ? 0 : 3.8)
        if let last, now - lastAttempt < interval { return last }
        lastAttempt = now
        let reading = read()
        switch reading.state {
        case "fresh", "warming", "disconnected": retryDelay = 0
        default: retryDelay = min(60, max(2, retryDelay * 2))
        }
        last = reading
        return reading
    }
}

final class PairLinkSampler {
    private let home: URL
    private var config: PairLinkConfiguration?
    private var modified: Date?
    private var ownDevice: String?
    private let counter = PairLinkCounter()
    private let session: URLSession
    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
        let options = URLSessionConfiguration.ephemeral
        options.connectionProxyDictionary = [:]; options.urlCache = nil
        options.timeoutIntervalForRequest = 0.6; options.timeoutIntervalForResource = 0.8
        options.httpMaximumConnectionsPerHost = 1
        session = URLSession(configuration: options, delegate: LoopbackSessionGuard(), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }
    func reset() { counter.reset() }
    private func get(_ url: URL, key: String) -> Data? {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 0.6)
        request.setValue(key, forHTTPHeaderField: "X-API-Key")
        let semaphore = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var bytes: Data?
        let task = session.dataTask(with: request) { data, response, error in
            lock.lock(); defer { lock.unlock(); semaphore.signal() }
            if error == nil, (response as? HTTPURLResponse)?.statusCode == 200,
               let data, data.count <= 1_048_576 { bytes = data }
        }
        task.resume()
        guard semaphore.wait(timeout: .now() + 0.8) == .success else { task.cancel(); return nil }
        lock.lock(); defer { lock.unlock() }; return bytes
    }
    func sample() -> PairLinkReading {
        PairRouteSnapshot.read(home: home).applying(to: sampleCounters())
    }
    private func sampleCounters() -> PairLinkReading {
        let path = home.appendingPathComponent("Library/Application Support/MacMiniSync/config.xml")
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path.path),
              let stamp = attrs[.modificationDate] as? Date else { reset(); return PairLinkReading() }
        if config == nil || modified != stamp {
            reset(); ownDevice = nil; config = nil
            guard ((attrs[.size] as? NSNumber)?.intValue ?? Int.max) <= 1_048_576,
                  let data = try? Data(contentsOf: path), data.range(of: Data("<!DOCTYPE".utf8)) == nil else { return PairLinkReading(state: "unavailable") }
            let value = PairLinkConfiguration(home: home), parser = XMLParser(data: data)
            parser.shouldResolveExternalEntities = false; parser.delegate = value
            guard parser.parse(), value.devices.count == 2, Set(value.devices).count == 2,
                  !value.key.isEmpty, PairLinkConfiguration.loopbackURL(address: value.address, tls: value.tls) != nil else { return PairLinkReading(state: "missing") }
            config = value; modified = stamp
        }
        guard let config, let base = PairLinkConfiguration.loopbackURL(address: config.address, tls: config.tls) else { reset(); return PairLinkReading(state: "unavailable") }
        if ownDevice == nil {
            guard let data = get(base.appendingPathComponent("rest/system/status"), key: config.key),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let id = obj["myID"] as? String, config.devices.contains(id) else { reset(); return PairLinkReading(state: "unavailable") }
            ownDevice = id
        }
        guard let peer = config.devices.first(where: { $0 != ownDevice }),
              let data = get(base.appendingPathComponent("rest/system/connections"), key: config.key) else { reset(); return PairLinkReading(state: "unavailable") }
        return counter.sample(data, peer: peer, now: Date())
    }
}
