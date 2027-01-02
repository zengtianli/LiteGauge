import AppKit

// Uses the production view and sampler. No visible windows, clicks, or desktop capture.
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
NSApp.appearance = NSAppearance(named: .aqua)
let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
// English website shots: scripts/capture-media.sh --english runs this from a bundle that carries en.lproj.
// Labels come from the app's own String Catalog; only the example values written here need both languages.
let english = CommandLine.arguments.contains("--english")
func example(_ zh: String, _ en: String) -> String { english ? en : zh }
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let frames = out.appendingPathComponent("frames", isDirectory: true)
try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)

func save(_ image: NSImage, _ url: URL) throws {
    let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

let captureDelegate = AppDelegate(benchmark: nil)
let productionPanel = captureDelegate.preparePanelForSnapshot()
productionPanel.subviews.compactMap { $0 as? NSImageView }.first?.image = NSImage(contentsOfFile: "icon/AppIcon.icns")
// Stable public sample values; neither local session paths nor the user's policy appear in media.
productionPanel.setCare(text: example("超预算自动处理已关闭", "Auto-handling over budget is off"), enabled: false)
productionPanel.subviews.compactMap { $0 as? NSTextField }
    .first(where: { $0.stringValue == "Air ↔ Mini" })?.stringValue = example("Air ↔ Mini · 示例数据", "Air ↔ Mini · example data")
// Sample outage history: this Mac's own does not appear in media.
productionPanel.setPower(diagnosis: PowerDiagnosis(generatedAt: Date(timeIntervalSince1970: 0), since: nil, events: [], orderlyCount: 0,
    last24h: 0, last7d: 0, last30d: 0, currentReason: nil, dominant: nil, knownCount: 0, dominantCount: 0, quickRepeatCount: 0,
    peakSurvived: nil, maxBeforeCut: nil, verdict: String(localized: "近 30 天没有异常断电。"), evidence: [], advice: nil, loadNote: nil))
let publicSessions = SessionSummary(hosts: [
    "air": SessionSummary(ok: true, state: "fresh", mainSessions: 5, subagents: 0, working: 1, waiting: 1, idle: 3, unknown: 0),
    "mini": SessionSummary(ok: true, state: "fresh", mainSessions: 7, subagents: 0, working: 3, waiting: 1, idle: 3, unknown: 0)])
productionPanel.sessions.update(publicSessions)
// Independent route examples illustrate the three quality levels; these are not live measurements
// or a claim that the three transports carried these rates simultaneously.
let publicRoutes = [
    PairRouteReading(id: "direct", availability: "available", responseMilliseconds: 83,
        lane: LinkLane(state: "fresh", bytesPerSecond: 4_200_000,
            incomingBytesPerSecond: 3_200_000, outgoingBytesPerSecond: 1_000_000, connections: 1)),
    PairRouteReading(id: "easytier", availability: "available", responseMilliseconds: 180,
        lane: LinkLane(state: "fresh", bytesPerSecond: 320_000,
            incomingBytesPerSecond: 160_000, outgoingBytesPerSecond: 160_000, connections: 1)),
    PairRouteReading(id: "vps", availability: "available", responseMilliseconds: 1570,
        lane: LinkLane(state: "fresh", bytesPerSecond: 4_200,
            incomingBytesPerSecond: 2_100, outgoingBytesPerSecond: 2_100, connections: 1))
]
let publicLinks = PairLinkReading(state: "fresh", currentRoute: "direct", direct: publicRoutes[0].lane,
    relay: LinkLane(state: "inactive"), routes: publicRoutes, routeState: "fresh",
    selectedRoute: "direct", syncRoute: "direct")
func panel(_ snapshot: MetricsSnapshot) -> NSImage {
    let view = productionPanel
    view.update(snapshot)
    view.resources.updateMini(MiniResources(state: "fresh", observedAt: 1791381600, expiresAt: 1791382500,
        intervalSeconds: 300, cpuPercent: 24, cpuCount: 10, load1m: 2, memoryUsedBytes: 8 * 1_073_741_824,
        memoryTotalBytes: 16 * 1_073_741_824, memoryPressure: "normal", swapUsedBytes: 0,
        diskFreeBytes: 1_600_000_000_000, diskTotalBytes: 2_000_000_000_000, diskUsedPercent: 20))
    view.links.update(publicLinks)
    let image = NSImage(size: view.bounds.size)
    image.addRepresentation(PanelSnapshotRenderer.bitmap(view, appearance: .aqua))
    return image
}

let fixture = MetricsSnapshot(sampledAt: Date(timeIntervalSince1970: 0), cpuPercent: 22,
    memory: MemoryReading(totalBytes: 16 * 1_073_741_824, usedBytes: 10 * 1_073_741_824,
        compressedBytes: 1_073_741_824, swapUsedBytes: 0, pressureLevel: .normal),
    disk: DiskReading(volume: "/System/Volumes/Data", totalBytes: 500_000_000_000,
        availableBytes: 180_000_000_000, sampledAt: Date(timeIntervalSince1970: 0)), errors: [],
    power: PowerInputReading(volts: 12.49, amps: 2.48))
try save(panel(fixture), out.appendingPathComponent("panel.png"))
let fixturePair = PairResources(local: fixture, mini: productionPanel.resources.mini)
let bar = StatusRenderer.image(StatusRenderer.Values(mini: fixturePair.mini, sessions: publicSessions, dark: false, power: fixture.power))
try save(bar, out.appendingPathComponent("menubar.png"))
if CommandLine.arguments.contains("--panel-only") { exit(0) }

// Public diagnostic screenshot: deterministic examples, no local process paths or private usage history.
let exampleApps: [(String, String, UInt64, Double)] = [
    ("Google Chrome", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", 2_600_000_000, 8),
    ("OrbStack", "/Applications/OrbStack.app/Contents/MacOS/OrbStack", 1_350_000_000, 3),
    ("Shadowrocket", "/Applications/Shadowrocket.app/Contents/MacOS/Shadowrocket", 160_000_000, 1),
    ("Notes", "/Applications/Notes.app/Contents/MacOS/Notes", 90_000_000, 0.1)
]
let groups = exampleApps.enumerated().map { index, item in
    ResourceGroup(id: "example-\(index)", name: item.0, bundlePath: ResourceDiagnostics.outerBundle(item.1),
        processes: [ProcessUsage(identity: ProcessIdentity(pid: Int32(24001 + index), startSeconds: 1, startMicroseconds: 0,
            executablePath: item.1, userID: UInt32.max), name: item.0, footprintBytes: item.2, cpuPercent: item.3)])
}
let diagnosis = ResourceDiagnosis(sampledAt: fixture.sampledAt, system: fixture, sampleSeconds: 1, groups: groups,
    enumeratedProcessCount: 4, unreadableIdentityCount: 0, errors: [])
// Give AppKit the same content layout as the real window, without ordering it onscreen.
let diagnosticWindow = DiagnosticWindowController()
let diagnosticView = diagnosticWindow.diagnosticView
diagnosticView.view.appearance = NSAppearance(named: .aqua)
let screenshotPolicy = CarePolicy(enabled: true, services: CareService.allCases, browserQuitAllowed: true)
let careReport = CarePlanner.report(diagnosis, policy: screenshotPolicy, journal: CareJournal(),
    context: CareContext(userID: UInt32.max, idleSeconds: 180, foregroundBundle: nil), batch: true)
diagnosticView.apply(diagnosis, careReport: careReport, carePolicy: screenshotPolicy)
// The decision list loads when the window opens; offscreen it gets the same public examples through the stub engine.
// No app bundle here, so the shared list kit is told the screenshot language instead of reading Bundle.main.
BatchText.chinese = { !english }
let listExamples = StubDiagnosisEngine()
func exampleDecision(_ id: String, _ name: String, _ mib: UInt64, _ reason: String) -> AppDecision {
    AppDecision(pid: Int32(24100 + name.count), name: name, bundleID: id, footprintBytes: mib << 20,
                role: reason == "all" ? "target" : "protected", reason: reason,
                detail: reason == "all" ? example("未受保护", "Not protected") : reason == "user" ? example("用户添加", "Added by you") : example("内置：终端", "Built in: terminal"), result: reason == "all" ? "candidate" : nil)
}
listExamples.running = [exampleDecision("com.google.Chrome", "Google Chrome", 2480, "all"),
                        exampleDecision("dev.kdrag0n.MacVirt", "OrbStack", 1290, "all"),
                        exampleDecision("com.apple.Music", "Music", 210, "all")]
listExamples.protected = [exampleDecision("com.apple.Notes", "Notes", 86, "user"),
                          exampleDecision("com.apple.Terminal", "Terminal", 64, "builtin")]
let listPlan = try listExamples.plan()
MainActor.assumeIsolated {
    diagnosticView.decisions.engine = listExamples
    diagnosticView.decisions.apply(listPlan)
}
diagnosticWindow.window?.contentView?.layoutSubtreeIfNeeded()
diagnosticView.view.layoutSubtreeIfNeeded()
RunLoop.current.run(until: Date().addingTimeInterval(0.1))
diagnosticView.view.layoutSubtreeIfNeeded()
let diagnosticRep = diagnosticView.view.bitmapImageRepForCachingDisplay(in: diagnosticView.view.bounds)!
diagnosticView.view.cacheDisplay(in: diagnosticView.view.bounds, to: diagnosticRep)
try diagnosticRep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("diagnosis.png"))
if CommandLine.arguments.contains("--diagnosis-only") { exit(0) }

let captions = [
    ("01 / 菜单栏，一眼读懂", "Mini 的 CPU、内存、磁盘与 AI，接着是供电和东八区时间。"),
    ("02 / 内存，看数值也看压力", "详情同时显示内存压力和交换空间；占用高不一定代表内存不足。"),
    ("03 / 磁盘，查看剩余容量", "磁盘详情显示剩余空间；日常点击菜单或按 ⌘R 可立即刷新。")
]
let sampler = MetricsSampler()
_ = sampler.sample()
Thread.sleep(forTimeInterval: 1)
var samples: [MetricsSnapshot] = []
let started = ProcessInfo.processInfo.systemUptime
var current = sampler.sample()
for second in 0..<24 {
    let target = started + Double(second)
    let remaining = target - ProcessInfo.processInfo.systemUptime
    if remaining > 0 { Thread.sleep(forTimeInterval: remaining) }
    if second > 0 && second % 2 == 0 { current = sampler.sample() }
    samples.append(current)
    let image = NSImage(size: NSSize(width: 1280, height: 900))
    image.lockFocus()
    NSColor(calibratedRed: 0.957, green: 0.969, blue: 0.953, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: 1280, height: 900).fill()
    func text(_ value: String, _ y: CGFloat, _ size: CGFloat, _ color: NSColor = .labelColor) {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: color]
        let width = (value as NSString).size(withAttributes: attrs).width
        (value as NSString).draw(at: NSPoint(x: (1280 - width) / 2, y: y), withAttributes: attrs)
    }
    text("轻仪 LiteGauge · " + captions[second / 8].0, 822, 34)
    text("同源界面离屏演示 · 本机资源实时采样；对端、AI 与连接读数为示例", 777, 21, .secondaryLabelColor)
    let pair = PairResources(local: current, mini: productionPanel.resources.mini)
    let status = StatusRenderer.image(StatusRenderer.Values(mini: pair.mini,
        sessions: productionPanel.sessions.value, dark: false, power: current.power))
    let statusWidth = status.size.width * 2
    status.draw(in: NSRect(x: (1280 - statusWidth) / 2, y: 690, width: statusWidth, height: status.size.height * 2))
    text("菜单栏：Mini 资源、供电与东八区日期时间（放大展示）", 644, 18, .secondaryLabelColor)
    let detail = panel(current)
    let detailScale = min(486 / detail.size.width, 442 / detail.size.height)
    let detailWidth = detail.size.width * detailScale
    detail.draw(in: NSRect(x: (1280 - detailWidth) / 2, y: 184, width: detailWidth, height: detail.size.height * detailScale))
    text(captions[second / 8].1, 102, 25)
    text("本片展示数据和界面；安装与菜单操作请按网页教程完成。", 59, 19, .secondaryLabelColor)
    image.unlockFocus()
    try save(image, frames.appendingPathComponent(String(format: "%03d.png", second)))
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
encoder.dateEncodingStrategy = .iso8601
try encoder.encode(samples).write(to: out.appendingPathComponent("samples.json"))
print("Captured 24 seconds using production GaugePanelView, StatusRenderer, and MetricsSampler")
