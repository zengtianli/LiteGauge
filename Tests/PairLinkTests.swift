import Foundation

func runPairLinkTests(_ check: (Bool, String) -> Void) {
    var polling = PairLinkPolling()
    var requests = 0
    func poll(_ time: Double, open: Bool = false, state: String = "fresh") {
        _ = polling.sample(panelOpen: open, now: time) {
            requests += 1
            return PairLinkReading(state: state)
        }
    }
    poll(0); poll(2); poll(4)
    check(requests == 2, "link: closed panel skips alternate ticks")
    poll(4.2, open: true)
    check(requests == 3, "link: opening panel samples immediately")
    var time = 6.0
    for delay in [2.0, 4, 8, 16, 32, 60, 60] {
        let before = requests
        poll(time, open: true, state: "unavailable")
        check(requests == before + 1, "link: retry due")
        time += delay
        poll(time - 0.1, open: true)
        check(requests == before + 1, "link: backoff \(delay) survives forced refresh")
    }
    poll(time, state: "warming")
    poll(time + 2, open: true, state: "unavailable")
    poll(time + 4)
    check(requests == 13, "link: successful warmup restores cadence and resets backoff")
    let now = Date(timeIntervalSince1970: 1_000)
    let formatter = ISO8601DateFormatter()
    func row(_ incoming: Any, _ outgoing: Any, address: String = "192.168.1.2:22001", type: String = "tcp-client", start: String = "session-1", at: Date = now) -> [String: Any] {
        ["address": address, "type": type, "startedAt": start, "at": formatter.string(from: at),
         "inBytesTotal": incoming, "outBytesTotal": outgoing]
    }
    func bytes(_ primary: [String: Any], _ secondary: [[String: Any]] = [], connected: Bool = true) -> Data {
        try! JSONSerialization.data(withJSONObject: ["connections": ["peer": ["connected": connected, "paused": false,
            "inBytesTotal": 999999999, "outBytesTotal": 999999999, "primary": primary, "secondary": secondary]]])
    }
    let sampler = PairLinkCounter()
    check(sampler.sample(bytes(row(100, 200)), peer: "peer", now: now).direct.bytesPerSecond == nil,
          "link: first sample never invents a zero or speed")
    let next = now.addingTimeInterval(2)
    let sample = sampler.sample(bytes(row(1100, 3200, at: next)), peer: "peer", now: next)
    check(sample.direct.bytesPerSecond == 2000 && sample.direct.incomingBytesPerSecond == 500
          && sample.direct.outgoingBytesPerSecond == 1500 && sample.relay.state == "inactive"
          && sample.relay.bytesPerSecond == nil && sample.currentRoute == "direct", "link: per-connection deltas, no aggregate double count")
    let forced = next.addingTimeInterval(0.3)
    check(sampler.sample(bytes(row(1200, 3300, at: next)), peer: "peer", now: forced) == sample,
          "link: a forced sample within half a second keeps the last speed")
    let switched = now.addingTimeInterval(4)
    let quick = PairLinkCounter()
    _ = quick.sample(bytes(row(100, 200)), peer: "peer", now: now)
    _ = quick.sample(bytes(row(1100, 3200, at: next)), peer: "peer", now: next)
    _ = quick.sample(bytes(row(1200, 3300, at: next)), peer: "peer", now: forced)
    check(quick.sample(bytes(row(2100, 4200, at: switched)), peer: "peer", now: switched).direct.bytesPerSecond == 1000,
          "link: the next timed sample measures from the kept baseline")
    let hopped = quick.sample(bytes(row(5, 5, address: "127.0.0.1:22003", at: switched)), peer: "peer", now: switched.addingTimeInterval(0.3))
    check(hopped.direct.bytesPerSecond == nil && hopped.relay.state == "warming" && hopped.currentRoute == "relay",
          "link: a route change within half a second never keeps the old path's speed")
    let relayRow = row(1, 2, address: "127.0.0.1:22003", at: switched)
    let relay = sampler.sample(bytes(relayRow), peer: "peer", now: switched)
    check(relay.direct.bytesPerSecond == nil && relay.relay.bytesPerSecond == nil && relay.currentRoute == "relay",
          "link: direct to VPS switch clears direct and starts independent relay baseline")
    let later = now.addingTimeInterval(6)
    let relaySpeed = sampler.sample(bytes(row(1001, 2002, address: "127.0.0.1:22003", at: later)), peer: "peer", now: later)
    check(relaySpeed.relay.bytesPerSecond == 1500 && relaySpeed.relay.connections == 1,
          "link: loopback SSH forward measured as transit even if Syncthing says local")
    func singleton(_ primary: [String: Any], secondary: Any? = nil) -> Data {
        var peer: [String: Any] = ["connected": true, "paused": false, "primary": primary]
        if let secondary { peer["secondary"] = secondary }
        return try! JSONSerialization.data(withJSONObject: ["connections": ["peer": peer]])
    }
    sampler.reset()
    _ = sampler.sample(singleton(row(100, 200, address: "127.0.0.1:22004")), peer: "peer", now: now)
    let singleRelay = sampler.sample(singleton(row(1100, 3200, address: "127.0.0.1:22004", at: next)), peer: "peer", now: next)
    check(singleRelay.ok && singleRelay.relay.bytesPerSecond == 2000 && singleRelay.relay.connections == 1
          && singleRelay.direct.bytesPerSecond == nil && singleRelay.currentRoute == "relay",
          "link: live Syncthing single primary omits secondary; relay still reports actual speed")
    sampler.reset()
    _ = sampler.sample(singleton(row(100, 200)), peer: "peer", now: now)
    let singleDirect = sampler.sample(singleton(row(1100, 3200, at: next)), peer: "peer", now: next)
    check(singleDirect.ok && singleDirect.direct.bytesPerSecond == 2000 && singleDirect.relay.bytesPerSecond == nil,
          "link: single direct connection also accepts omitted secondary")
    for invalid in [NSNull(), "bad", ["bad"], Array(repeating: row(1, 2), count: 33)] as [Any] {
        check(!sampler.sample(singleton(row(1, 2), secondary: invalid), peer: "peer", now: now).ok,
              "link: present malformed or oversized secondary remains unavailable")
    }
    check(PairLinkCounter.route(address: "[::1]:22003", type: "tcp-server") == "relay"
          && PairLinkCounter.route(address: "[::ffff:127.0.0.1]:12345", type: "tcp-server") == "relay"
          && PairLinkCounter.route(address: "12.34.56.78:22000", type: "relay-client") == "relay"
          && PairLinkCounter.route(address: "12.34.56.78:22000", type: "quic-client") == "direct",
          "link: IPv6 forwards and relay transport are classified independently of LAN flag")
    check(sampler.sample(bytes(relayRow, connected: false), peer: "peer", now: later).state == "disconnected",
          "link: disconnect clears both speeds")
    sampler.reset()
    _ = sampler.sample(bytes(row(100, 100), [row(200, 200, address: "127.0.0.1:22003")]), peer: "peer", now: now)
    let both = sampler.sample(bytes(row(300, 500, at: next), [row(300, 500, address: "127.0.0.1:22003", at: next)]), peer: "peer", now: next)
    check(both.direct.bytesPerSecond == 300 && both.relay.bytesPerSecond == 200,
          "link: primary and secondary connections retain distinct simultaneous path speeds")
    let reset = sampler.sample(bytes(row(10, 10, at: switched), [row(500, 700, address: "127.0.0.1:22003", at: switched)]), peer: "peer", now: switched)
    check(reset.direct.bytesPerSecond == nil && reset.relay.bytesPerSecond == 200,
          "link: one connection counter reset does not corrupt the other path")
    for (name, data) in [("negative", bytes(row(-1, 10))), ("boolean", bytes(row(true, 10))),
                         ("fraction", bytes(row(1.5, 10))), ("duplicate", bytes(row(1, 1), [row(1, 1)])),
                         ("broken", Data("{".utf8)), ("oversized", Data(repeating: 32, count: 1_048_577)),
                         ("unknown transport", bytes(row(10, 10, type: "other"))),
                         ("stale", bytes(row(10, 10, at: now.addingTimeInterval(-20))))] {
        let value = sampler.sample(data, peer: "peer", now: now)
        check(value.direct.bytesPerSecond == nil && value.relay.bytesPerSecond == nil && !value.ok, "link: \(name) remains unknown")
    }
    _ = sampler.sample(bytes(row(1, 1)), peer: "peer", now: now)
    check(sampler.sample(bytes(row(2, 2, at: now.addingTimeInterval(20))), peer: "peer", now: now.addingTimeInterval(20)).state == "warming",
          "link: wake or long sampling gap takes a new baseline")
    check(PairLinkReading.format(1_250_000) == "1.2MB/s" && PairLinkReading.format(nil) == "—"
          && PairLinkReading.format(0) == "0 B/s", "link: decimal byte units distinguish observed zero from unknown")
    for (rate, expected) in [(0.01, MetricLevel.critical), (99_999.0, .critical),
                             (100_000.0, .warning), (999_999.0, .warning), (1_000_000.0, .normal)] {
        check(LinkLane(state: "fresh", bytesPerSecond: rate).speedLevel == expected,
              "link quality: active \(rate) B/s follows decimal speed thresholds")
    }
    for rate in [nil, 0, -1, .infinity, .nan] as [Double?] {
        check(LinkLane(state: "fresh", bytesPerSecond: rate).speedLevel == nil,
              "link quality: zero, unknown and invalid rates have no failure colour")
    }
    for state in ["inactive", "warming", "unavailable", "paused", "disconnected"] {
        check(LinkLane(state: state, bytesPerSecond: 2_000_000).speedLevel == nil,
              "link quality: \(state) never colours a retained speed as current")
    }
    let directionalLane = LinkLane(state: "fresh", bytesPerSecond: 1_104_200,
                                   incomingBytesPerSecond: 1_100_000, outgoingBytesPerSecond: 4_200)
    check(directionalLane.speedLevel == .normal && directionalLane.incomingSpeedLevel == .normal
          && directionalLane.outgoingSpeedLevel == .critical,
          "link quality: each direction uses its own value, not aggregate colour")
    let idleLane = LinkLane(state: "fresh", bytesPerSecond: 0, incomingBytesPerSecond: 0, outgoingBytesPerSecond: 0)
    check(idleLane.speedLevel == nil && idleLane.incomingSpeedLevel == nil && idleLane.outgoingSpeedLevel == nil,
          "link quality: observed idle stays neutral in all views")
    let words = ConnectionWords.load()
    for (delay, expected) in [(0.0, MetricLevel.normal), (100.0, .normal), (100.01, .warning),
                              (300.0, .warning), (300.01, .critical), (1570.0, .critical)] {
        check(PairRouteReading(id: "direct", availability: "available", responseMilliseconds: delay).latencyLevel == expected,
              "route quality: \(delay) ms follows lower-is-better latency boundaries")
    }
    for delay in [nil, -1, .infinity, .nan] as [Double?] {
        let value = PairRouteReading(id: "direct", availability: "available", responseMilliseconds: delay)
        check(value.latencyLevel == nil && value.latencyText(words: words, compact: true) == "—",
              "route quality: absent and invalid delay remain neutral")
    }
    for state in ["unknown", "stale", "skipped"] {
        let value = PairRouteReading(id: "direct", availability: state, responseMilliseconds: 83)
        check(value.latencyLevel == nil && value.latencyText(words: words, compact: true) == "—",
              "route quality: \(state) neither colours nor presents an old delay")
    }
    check(PairRouteReading(id: "direct", availability: "unavailable").latencyLevel == .critical,
          "route quality: verified probe failure is red without inventing a delay")
    let shortDelay = PairRouteReading(id: "direct", availability: "available", responseMilliseconds: 83)
    let longDelay = PairRouteReading(id: "vps", availability: "available", responseMilliseconds: 1570)
    check(shortDelay.latencyText(words: words, compact: true) == "83"
          && shortDelay.latencyText(words: words) == "83ms"
          && longDelay.latencyText(words: words, compact: true) == "1.6s"
          && longDelay.latencyText(words: words) == "1.57s",
          "route display: C removes ms and rounds seconds, full detail retains units and precision")
    check(PairRouteReading(id: "vps", availability: "available", responseMilliseconds: 1000)
            .latencyText(words: words, compact: true) == "1.0s"
          && PairLinkReading.format(320_000, compact: true) == "320K",
          "route display: seconds boundary and compact speed fit the tight columns")
    for address in ["example.com:8385", "192.168.1.1:8385", "127.0.0.1:8385/path", "127.0.0.1:8385?x=1", "user@127.0.0.1:8385", "127.0.0.1:99999"] {
        check(PairLinkConfiguration.loopbackURL(address: address, tls: false) == nil, "link privacy: reject \(address)")
    }
    check(PairLinkConfiguration.loopbackURL(address: "127.0.0.1:8385", tls: false) != nil
          && PairLinkConfiguration.loopbackURL(address: "[::1]:8385", tls: false) != nil, "link: explicit loopback endpoints accepted")
    check((try? CLI.parse(["link", "status", "--json"], invokedAs: "litegauge").get()) == .link(action: "status", json: true)
          && (try? CLI.parse(["link", "off"], invokedAs: "litegauge").get()) == .link(action: "off", json: false), "link: CLI read and switch share the same surface")
    check((try? CLI.parse(["menubar", "status"], invokedAs: "litegauge").get()) == .menubar(item: nil, on: false, json: false)
          && (try? CLI.parse(["menubar", "air", "on", "--json"], invokedAs: "litegauge").get()) == .menubar(item: "air", on: true, json: true)
          && (try? CLI.parse(["menubar", "clock", "off"], invokedAs: "litegauge").get()) == .menubar(item: "clock", on: false, json: false)
          && (try? CLI.parse(["menubar", "air"], invokedAs: "litegauge").get()) == nil, "menubar: CLI switches for clock and Air")
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = CareStore(directory: home)
    defer { try? FileManager.default.removeItem(at: home) }
    check((try? store.policy().monitorsLinkSpeeds) == true, "link: older absent policy preserves care and enables requested statistics")
    try! store.setLinkSpeedsEnabled(false)
    check((try? store.policy().monitorsLinkSpeeds) == false && (try? store.policy().enabled) == false
          && (try? store.policy().memoryBudgetBytes) == nil, "link: switch persists without enabling resource handling")
    let missing = PairLinkSampler(home: home).sample()
    check(missing.state == "missing" && !missing.ok, "link: missing sync config never probes an external endpoint")
    let encoded = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(missing)) as! [String: Any]
    check((encoded["direct"] as! [String: Any])["bytesPerSecond"] is NSNull
          && encoded["currentRoute"] is NSNull, "link: CLI serializes unavailable numbers and route as null")

    func snapshot(_ selected: String = "easytier", forward: String = "vps", at: Double = 1000) -> Data {
        try! JSONSerialization.data(withJSONObject: ["schema":1,"observed_at":at,"ready":true,"selected":selected,
            "routes":["lan":["ok":false], "lan_return":["ok":true,"score_s":0.03],
                      "easytier":["ok":true,"score_s":0.02],"vps":["ok":true,"score_s":1.5]],
            "data_forward":["state":"connected","route":forward,"observed_at":at]])
    }
    let routeState = PairRouteSnapshot.parse(snapshot(), now: now)
    check(routeState.selected == "easytier" && routeState.forward == "vps"
          && routeState.routes[0].responseMilliseconds == 30, "routes: LAN and return merge into one measured direct route")
    let viaVPS = routeState.applying(to: relaySpeed)
    check(viaVPS.selectedRoute == "easytier" && viaVPS.syncRoute == "vps" && viaVPS.routes[1].lane.bytesPerSecond == nil
          && viaVPS.routes[2].lane.bytesPerSecond == 1500, "routes: forward's actual VPS owner wins over new SSH EasyTier selection")
    let viaET = PairRouteSnapshot.parse(snapshot(forward: "easytier"), now: now).applying(to: relaySpeed)
    check(viaET.routes[1].lane.bytesPerSecond == 1500 && viaET.routes[2].lane.bytesPerSecond == nil,
          "routes: forwarded EasyTier traffic is not mislabeled VPS")
    var genericRelay = relaySpeed; genericRelay.relayIsSSHForward = false
    let unrelated = routeState.applying(to: genericRelay)
    check(unrelated.syncRoute == nil && unrelated.routes[2].lane.bytesPerSecond == nil,
          "routes: Syncthing's own relay is not falsely attributed to a VPS SSH tunnel")
    let secondaryForward = routeState.applying(to: both)
    check(secondaryForward.routes[0].lane.bytesPerSecond == 300 && secondaryForward.routes[2].lane.bytesPerSecond == 200,
          "routes: primary native direct and secondary owned forward each retain real speed")
    let directReading = routeState.applying(to: sample)
    check(directReading.syncRoute == "direct" && directReading.routes[0].lane.bytesPerSecond == 2000,
          "routes: actual native direct traffic independent of selection")
    for at in [900.0, 1100.0] {
        let stale = PairRouteSnapshot.parse(snapshot(at: at), now: now)
        check(stale.state == "stale" && stale.selected == nil && stale.forward == nil
              && stale.routes.allSatisfy { $0.responseMilliseconds == nil }, "routes: expired and future snapshots clear route and latency")
    }
    check(PairRouteSnapshot.parse(Data("{".utf8), now: now).state == "missing"
          && PairRouteSnapshot.parse(Data(repeating: 32, count: 65_537), now: now).selected == nil,
          "routes: malformed and oversized telemetry cannot choose a route")
    func incompleteRoutes(_ routes: [String:[String:Any]]) -> PairRouteSnapshot {
        let data = try! JSONSerialization.data(withJSONObject: ["schema":1, "observed_at":1000, "routes":routes])
        return PairRouteSnapshot.parse(data, now: now)
    }
    for input in [[:], ["easytier":["ok":true]], ["easytier":["ok":true,"score_s":"broken"]],
                  ["easytier":["ok":true,"score_s":-1]], ["easytier":["ok":true,"score_s":true]],
                  ["lan":["ok":false],"lan_return":[:]]] as [[String:[String:Any]]] {
        check(incompleteRoutes(input).routes.allSatisfy { $0.latencyLevel == nil },
              "route quality: missing or malformed probe evidence remains unknown, never a red failure")
    }
    let failures = incompleteRoutes(["easytier":["ok":false], "vps":["ok":false,"skipped":true]])
    check(failures.routes[0].availability == "unknown" && failures.routes[0].latencyLevel == nil
          && failures.routes[1].availability == "unavailable" && failures.routes[1].latencyLevel == .critical
          && failures.routes[2].availability == "skipped" && failures.routes[2].latencyLevel == nil,
          "route quality: missing, verified failure and deliberately skipped probes remain distinct")
    let body = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(viaVPS)) as! [String:Any]
    check((body["routes"] as? [[String:Any]])?.count == 3 && body["selectedRoute"] as? String == "easytier"
          && body["syncRoute"] as? String == "vps", "routes: CLI exposes three routes and independent selection/stream")
    let routeBodies = body["routes"] as! [[String:Any]]
    check(routeBodies[1]["latencyLevel"] as? String == "normal"
          && routeBodies[2]["latencyLevel"] as? String == "critical"
          && (routeBodies[1]["lane"] as! [String:Any])["speedLevel"] is NSNull,
          "route quality: CLI shares latency grades with the UI and keeps unused speeds null")
    let laneBody = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(directionalLane)) as! [String:Any]
    check(laneBody["speedLevel"] as? String == "normal" && laneBody["incomingSpeedLevel"] as? String == "normal"
          && laneBody["outgoingSpeedLevel"] as? String == "critical",
          "link quality: CLI serializes each directional grade from the same model")
}
