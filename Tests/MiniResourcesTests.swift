import Foundation

func runMiniResourcesTests(_ check: (Bool, String) -> Void) {
    let now = Date(timeIntervalSince1970: 1100)
    let metrics: [[String: Any]] = [
        ["name":"cpu_percent", "value":42, "unit":"percent"], ["name":"cpu_count", "value":10, "unit":"count"],
        ["name":"load_1m", "value":2.5, "unit":"count"], ["name":"memory_used", "value":8_000_000_000, "unit":"bytes"],
        ["name":"memory_total", "value":16_000_000_000, "unit":"bytes"], ["name":"memory_pressure", "value":1, "unit":"count"],
        ["name":"swap_used", "value":0, "unit":"bytes"], ["name":"disk_free", "value":1_000_000_000_000, "unit":"bytes"],
        ["name":"disk_total", "value":2_000_000_000_000, "unit":"bytes"], ["name":"disk_used_percent", "value":50, "unit":"percent"]]
    func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }
    func config(_ changes: [String: Any] = [:]) -> Data {
        var e: [String: Any] = ["id":"device.macmini", "adapter":"host", "host_id":"macmini", "owner":"cadence", "notification_owner":"cadence", "ssh":"macmini", "enabled":true, "ttl_seconds":120, "interval_seconds":60]
        e.merge(changes) { _, v in v }; return json(["schema":1, "sources":[e]])
    }
    func cache(_ changes: [String: Any] = [:]) -> Data {
        let reference = (try! JSONSerialization.jsonObject(with:config()) as! [String:Any])["sources"] as! [[String:Any]]
        var r: [String: Any] = ["schema":1, "source_id":"device.macmini", "host_id":"macmini", "owner":"cadence", "notification_owner":"cadence", "observed_at":1000, "availability":"available", "state":"healthy", "metrics":metrics, "_reference":reference[0]]
        r.merge(changes) { _, v in v }; return json(["schema":1, "sources":["device.macmini":r]])
    }
    func read(_ changes: [String: Any] = [:], _ cfg: [String: Any] = [:], at: Date? = nil) -> MiniResources {
        MiniResources.decode(cache(changes), configuration: config(cfg), now: at ?? now)
    }
    let fresh = read()
    check(fresh.ok && fresh.cpuPercent == 42 && fresh.memoryUsedBytes == 8_000_000_000 && fresh.diskFreeBytes == 1_000_000_000_000,
          "mini: native CPU/memory/APFS readings survive the owner cache")
    check(fresh.cpuCount == 10 && fresh.load1m == 2.5 && fresh.swapUsedBytes == 0 && fresh.pressure == .normal,
          "mini: CPU cores, load, observed zero swap and pressure stay distinct")
    check(fresh.observedAt == 1000 && fresh.expiresAt == 1120 && fresh.intervalSeconds == 60,
          "mini: original configuration supplies TTL and sample interval")
    check(read(at: Date(timeIntervalSince1970:1120)).ok && read(at: Date(timeIntervalSince1970:1120.1)).cpuPercent == nil,
          "mini: expired readings clear instead of pretending to be current")
    check(read([:], ["ttl_seconds":90]).cpuPercent == nil, "mini: configuration changes invalidate the previous sample")
    check(read([:], ["ssh":"another"]).cpuPercent == nil, "mini: another SSH host cannot inherit old readings")
    check(read(["observed_at":1101]).state == "invalid", "mini: future sample rejected")
    check(read(["owner":"another"]).state == "invalid" && read(["host_id":"mac"]).state == "invalid",
          "mini: wrong owner and wrong host cannot look healthy")
    check(read(["observed_at":1], ["enabled":false]).state == "paused", "mini: pause wins over stale evidence")
    check(read(["availability":"unavailable", "state":"unknown"]).cpuPercent == nil,
          "mini: connection failure clears all old readings")
    let partial = read(["metrics":Array(metrics.suffix(3))])
    check(partial.state == "partial" && partial.cpuPercent == nil && partial.diskFreeBytes != nil,
          "mini: legacy disk-only evidence remains partial, CPU stays unknown")
    check(read(["metrics":metrics + [metrics[0]]]).state == "invalid", "mini: duplicate metrics rejected")
    for bad in [-1.0, 101.0] {
        var changed = metrics; changed[0]["value"] = bad
        check(read(["metrics":changed]).cpuPercent == nil, "mini: invalid CPU cannot become green")
    }
    var wrongUnit = metrics; wrongUnit[0]["unit"] = "count"
    check(read(["metrics":wrongUnit]).cpuPercent == nil, "mini: wrong units rejected")
    var impossible = metrics; impossible[3]["value"] = 17_000_000_000
    check(read(["metrics":impossible]).memoryUsedBytes == nil, "mini: used memory cannot exceed total")
    let emptyJSON = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(MiniResources())) as! [String:Any]
    check(emptyJSON["cpuPercent"] is NSNull && emptyJSON["memoryUsedBytes"] is NSNull && emptyJSON["diskFreeBytes"] is NSNull,
          "mini: machine output emits null for unknown resources")
    check((try? CLI.parse(["resources","status","--json"], invokedAs:"litegauge").get()) == .resources(json:true),
          "mini: agent CLI supports the same paired readings")
    check([[], ["refresh"], ["status","--yes"]].allSatisfy { args in
        if case .failure = CLI.parse(["resources"] + args, invokedAs:"litegauge") { return true }; return false
    }, "mini: query never accepts a refresh or write flag")
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try! FileManager.default.createDirectory(at:folder, withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:folder) }
    let configuration = folder.appendingPathComponent("sources.json"), evidence = folder.appendingPathComponent("sources-cache.json")
    try! config().write(to:configuration); try! cache().write(to:evidence)
    let before = try! Data(contentsOf:evidence)
    check(MiniResources.read(at:folder, now:now).ok && (try! Data(contentsOf:evidence)) == before,
          "mini: bounded read leaves Cadence evidence untouched")
    try! Data(repeating:32, count:MiniResources.maximumBytes+1).write(to:evidence)
    check(MiniResources.read(at:folder, now:now).state == "invalid", "mini: oversize cache rejected")
    var airConfig = try! JSONSerialization.jsonObject(with: config()) as! [String: Any]
    var airEntry = (airConfig["sources"] as! [[String: Any]])[0]
    airEntry["id"] = "device.macair"; airEntry["host_id"] = "macair"; airEntry["ssh"] = "macbook"
    airConfig["sources"] = [airEntry]
    let original = try! JSONSerialization.jsonObject(with: cache()) as! [String: Any]
    var airReceipt = (original["sources"] as! [String: [String: Any]])["device.macmini"]!
    airReceipt["source_id"] = "device.macair"; airReceipt["host_id"] = "macair"; airReceipt["_reference"] = airEntry
    let airCache = json(["schema": 1, "sources": ["device.macair": airReceipt]])
    let air = MiniResources.decode(airCache, configuration: json(airConfig), now: now, host: "air")
    check(air.ok && air.cpuPercent == 42 && air.memoryPercent == 50, "dual resources: Mini reads the Air source through the same parser")
    check(MiniResources.decode(airCache, configuration: json(airConfig), now: now, host: "mini").cpuPercent == nil,
          "dual resources: one host cannot inherit the other's cache")
    let own = MetricsSnapshot(sampledAt: now, cpuPercent: 7,
        memory: MemoryReading(totalBytes: 1000, usedBytes: 500, compressedBytes: 0, swapUsedBytes: 0, pressure: "正常"),
        disk: DiskReading(volume: "disk", totalBytes: 1000, availableBytes: 400, sampledAt: now), errors: [])
    let onMini = PairResources(local: own, mini: air, localRole: "mini")
    check(onMini.mini.cpuPercent == 7 && onMini.air.cpuPercent == 42,
          "dual resources: fixed Air/Mini ordering is preserved when the local device is Mini")
    var offline = MiniResources(); offline.state = "stale"
    let airDown = PairResources(local: own, mini: offline, localRole: "mini"), miniDown = PairResources(local: own, mini: offline, localRole: "air")
    check(!airDown.ok && airDown.problem.code == "resources_stale" && airDown.problem.message == "Air · " + offline.statusText,
          "dual resources: on Mini the error names the unavailable Air, not the healthy local reading")
    check(!miniDown.ok && miniDown.problem.code == "resources_stale" && miniDown.problem.message == "Mini · " + offline.statusText,
          "dual resources: on Air the error names the unavailable Mini")
}
