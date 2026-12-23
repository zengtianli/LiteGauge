import Foundation

/// Read Cadence's original device cache and configuration. No SSH, processes,
/// timers or writes: sampling remains owned by Cadence's existing collector.
struct MiniResources: Encodable {
    var state = "missing"
    var observedAt: Double?
    var expiresAt: Double?
    var intervalSeconds: Double?
    var cpuPercent: Double?
    var cpuCount: Int?
    var load1m: Double?
    var memoryUsedBytes: UInt64?
    var memoryTotalBytes: UInt64?
    var memoryPressure: String?
    var swapUsedBytes: UInt64?
    var diskFreeBytes: UInt64?
    var diskTotalBytes: UInt64?
    var diskUsedPercent: Double?
    var ok: Bool { state == "fresh" }
    var cpuLevel: MetricLevel? { cpuPercent.flatMap(MetricThresholds.cpuLevel) }
    var pressure: PressureLevel { PressureLevel(rawValue: memoryPressure ?? "unknown") ?? .unknown }
    var memoryLevel: MetricLevel? { pressure == .unknown ? nil : MetricThresholds.memoryLevel(pressure) }
    var diskLevel: MetricLevel? { diskUsedPercent.map(MetricThresholds.diskLevel) }
    static let maximumBytes = 262_144
    static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AutomationMonitor")
    private struct Metric: Decodable { let name: String, value: Double, unit: String }
    private struct Receipt: Decodable {
        let schema: Int, source_id: String, host_id: String, owner: String, notification_owner: String
        let observed_at: Double?, availability: String, state: String, metrics: [Metric]
        let _reference: Entry?
    }
    private struct Cache: Decodable { let schema: Int, sources: [String: Receipt] }
    private struct Entry: Decodable {
        let id: String, adapter: String, host_id: String, owner: String, notification_owner: String
        let enabled: Bool?, interval_seconds: Double?, ttl_seconds: Double?
        let ssh: String?
        func matches(_ other: Entry) -> Bool {
            id == other.id && adapter == other.adapter && host_id == other.host_id && owner == other.owner
                && notification_owner == other.notification_owner && ssh == other.ssh
                && (enabled ?? true) == (other.enabled ?? true)
                && (interval_seconds ?? 300) == (other.interval_seconds ?? 300)
                && (ttl_seconds ?? 900) == (other.ttl_seconds ?? 900)
        }
    }
    private struct Configuration: Decodable { let schema: Int, sources: [Entry] }
    static func read(at root: URL = Self.root, now: Date = Date()) -> MiniResources {
        read(host: "mini", at: root, now: now)
    }
    static func read(host: String, at root: URL = Self.root, now: Date = Date()) -> MiniResources {
        func bytes(_ name: String) -> Data? {
            guard let file = try? FileHandle(forReadingFrom: root.appendingPathComponent(name)) else { return nil }
            defer { try? file.close() }
            return try? file.read(upToCount: maximumBytes + 1)
        }
        guard let config = bytes("sources.json") else {
            return MiniResources(state: FileManager.default.fileExists(atPath: root.appendingPathComponent("sources.json").path) ? "unreadable" : "missing")
        }
        // A pause takes precedence over cache absence or age.
        guard let cache = bytes("sources-cache.json") else {
            return decode(Data(#"{"schema":1,"sources":{}}"#.utf8), configuration: config, now: now, host: host)
        }
        return decode(cache, configuration: config, now: now, host: host)
    }
    static func decode(_ data: Data, configuration: Data, now: Date, host: String = "mini") -> MiniResources {
        var result = MiniResources(state: "invalid")
        guard ["air", "mini"].contains(host) else { return result }
        let sourceID = host == "mini" ? "device.macmini" : "device.macair"
        let hostID = host == "mini" ? "macmini" : "macair"
        guard data.count <= maximumBytes, configuration.count <= maximumBytes,
              let config = try? JSONDecoder().decode(Configuration.self, from: configuration), config.schema == 1,
              config.sources.count <= 64 else { return result }
        let entries = config.sources.filter { $0.id == sourceID }
        guard entries.count == 1, let entry = entries.first else { return MiniResources(state: "missing") }
        guard entry.adapter == "host", entry.host_id == hostID, entry.owner == "cadence",
              entry.notification_owner == "cadence" else { return result }
        guard entry.enabled != false else { return MiniResources(state: "paused") }
        let ttl = entry.ttl_seconds ?? 900, interval = entry.interval_seconds ?? 300
        guard ttl.isFinite, interval.isFinite, (30...86400).contains(ttl), (30...86400).contains(interval),
              let cache = try? JSONDecoder().decode(Cache.self, from: data), cache.schema == 1 else { return result }
        guard let receipt = cache.sources[entry.id] else { return MiniResources(state: "missing") }
        guard let reference = receipt._reference, reference.matches(entry) else { return MiniResources(state: "partial") }
        guard receipt.schema == 1, receipt.source_id == entry.id, receipt.host_id == entry.host_id,
              receipt.owner == entry.owner, receipt.notification_owner == entry.notification_owner,
              let stamp = receipt.observed_at, stamp.isFinite, stamp > 0, stamp <= now.timeIntervalSince1970 else { return result }
        result.observedAt = stamp; result.expiresAt = stamp + ttl; result.intervalSeconds = interval
        guard now.timeIntervalSince1970 <= stamp + ttl else { result.state = "stale"; return result }
        guard receipt.state != "paused", receipt.availability != "paused" else { result.state = "paused"; return result }
        guard receipt.availability == "available", ["healthy", "degraded"].contains(receipt.state) else {
            result.state = "unavailable"; return result
        }
        guard receipt.metrics.count <= 128, Set(receipt.metrics.map(\.name)).count == receipt.metrics.count else { return result }
        func number(_ name: String, unit: String, range: ClosedRange<Double>) -> Double? {
            guard let metric = receipt.metrics.first(where: { $0.name == name }), metric.unit == unit,
                  metric.value.isFinite, range.contains(metric.value) else { return nil }
            return metric.value
        }
        func bytes(_ name: String) -> UInt64? {
            guard let n = number(name, unit: "bytes", range: 0...1e16), n.rounded(.down) == n else { return nil }
            return UInt64(n)
        }
        result.cpuPercent = number("cpu_percent", unit: "percent", range: 0...100)
        if let count = number("cpu_count", unit: "count", range: 1...1024), count.rounded() == count { result.cpuCount = Int(count) }
        result.load1m = number("load_1m", unit: "count", range: 0...100_000)
        if let used = bytes("memory_used"), let total = bytes("memory_total"), total > 0, used <= total {
            result.memoryUsedBytes = used; result.memoryTotalBytes = total
        }
        if let raw = number("memory_pressure", unit: "count", range: 1...4), [1, 2, 4].contains(raw) {
            result.memoryPressure = PressureLevel(kernelLevel: Int32(raw)).rawValue
        }
        result.swapUsedBytes = bytes("swap_used")
        result.diskFreeBytes = bytes("disk_free"); result.diskTotalBytes = bytes("disk_total")
        result.diskUsedPercent = number("disk_used_percent", unit: "percent", range: 0...100)
        if let free = result.diskFreeBytes, let total = result.diskTotalBytes, total == 0 || free > total {
            result.diskFreeBytes = nil; result.diskTotalBytes = nil; result.diskUsedPercent = nil
        }
        result.state = result.cpuPercent != nil && result.memoryUsedBytes != nil && result.memoryPressure != nil
            && result.diskFreeBytes != nil && result.diskUsedPercent != nil ? "fresh" : "partial"
        return result
    }
    static func local(_ snapshot: MetricsSnapshot?) -> MiniResources {
        guard let snapshot else { return MiniResources() }
        return MiniResources(state: snapshot.ok ? "fresh" : "partial", observedAt: snapshot.sampledAt.timeIntervalSince1970,
            cpuPercent: snapshot.cpuPercent, memoryUsedBytes: snapshot.memory?.usedBytes,
            memoryTotalBytes: snapshot.memory?.totalBytes, memoryPressure: snapshot.memory?.pressureLevel.rawValue,
            swapUsedBytes: snapshot.memory?.swapUsedBytes, diskFreeBytes: snapshot.disk?.availableBytes,
            diskTotalBytes: snapshot.disk?.totalBytes, diskUsedPercent: snapshot.disk?.usedPercent)
    }
    var memoryPercent: Double? {
        guard let used = memoryUsedBytes, let total = memoryTotalBytes, total > 0 else { return nil }
        return Double(used) / Double(total) * 100
    }
    var statusText: String {
        let words = SessionSummaryWords.load()
        if ["fresh", "partial"].contains(state), let observedAt {
            let clock = DateFormatter(); clock.dateFormat = "HH:mm:ss"
            return clock.string(from: Date(timeIntervalSince1970: observedAt)) + " · "
                + (state == "partial" ? words["mini.partial"] : words["mini.sample"])
        }
        return words["mini." + state]
    }
    var lines: [String] {
        lines(name: "Mini")
    }
    func lines(name: String) -> [String] {
        [name + " · " + statusText, "CPU " + MetricFormat.percent(cpuPercent),
         String(localized: "内存 ") + (memoryUsedBytes.map(MetricFormat.gib) ?? "—") + " / " + (memoryTotalBytes.map(MetricFormat.gib) ?? "—") + String(localized: " · 压力") + pressure.label,
         String(localized: "磁盘剩余 ") + (diskFreeBytes.map(MetricFormat.gb) ?? "—")]
    }
    private enum Keys: String, CodingKey {
        case ok, state, observedAt, expiresAt, intervalSeconds, cpuPercent, cpuCount, load1m, memoryUsedBytes, memoryTotalBytes
        case memoryPressure, swapUsedBytes, diskFreeBytes, diskTotalBytes, diskUsedPercent, cpuLevel, memoryLevel, diskLevel
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(ok, forKey: .ok); try c.encode(state, forKey: .state)
        try c.encode(observedAt, forKey: .observedAt); try c.encode(expiresAt, forKey: .expiresAt); try c.encode(intervalSeconds, forKey: .intervalSeconds)
        try c.encode(cpuPercent, forKey: .cpuPercent); try c.encode(cpuCount, forKey: .cpuCount); try c.encode(load1m, forKey: .load1m)
        try c.encode(memoryUsedBytes, forKey: .memoryUsedBytes); try c.encode(memoryTotalBytes, forKey: .memoryTotalBytes)
        try c.encode(memoryPressure, forKey: .memoryPressure); try c.encode(swapUsedBytes, forKey: .swapUsedBytes)
        try c.encode(diskFreeBytes, forKey: .diskFreeBytes); try c.encode(diskTotalBytes, forKey: .diskTotalBytes); try c.encode(diskUsedPercent, forKey: .diskUsedPercent)
        try c.encode(cpuLevel?.rawValue, forKey: .cpuLevel); try c.encode(memoryLevel?.rawValue, forKey: .memoryLevel); try c.encode(diskLevel?.rawValue, forKey: .diskLevel)
    }
}

struct PairResources: Encodable {
    let local: MetricsSnapshot
    let mini: MiniResources
    let air: MiniResources
    init(local: MetricsSnapshot, mini: MiniResources, localRole: String = MacRole.local()) {
        self.local = local
        self.mini = localRole == "mini" ? .local(local) : mini
        self.air = localRole == "air" ? .local(local) : mini
    }
    var ok: Bool { local.ok && mini.ok && air.ok }
    /// The side to report when `ok` is false: the one that is not fresh, whichever machine this runs on.
    var problem: (code: String, message: String) {
        let (name, side) = air.ok ? ("Mini", mini) : ("Air", air)
        return ("resources_" + side.state, name + " · " + side.statusText)
    }
    private enum Keys: String, CodingKey { case ok, local, mini, air }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(ok, forKey: .ok); try c.encode(local, forKey: .local); try c.encode(mini, forKey: .mini); try c.encode(air, forKey: .air)
    }
}
