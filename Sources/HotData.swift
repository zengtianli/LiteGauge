import Foundation

/// Data that changes without a new build (本人 2026-11-25「壳 + 热更新」; 2026-12-07 LiteGauge restart).
///
/// The shell ships one copy of each file in Contents/Resources. A newer copy is published to the private iCloud release
/// channel's `data/` folder (TianliApps/Updates/cyou.tianli.litegauge/private/data/, the same channel the app itself
/// updates from). `refresh()` takes each published file, parses it with the production parser and only then writes it
/// to ~/Library/Application Support/LiteGauge/, where every reader looks first; a file that does not parse is rejected
/// and the previous good copy stays. A damaged copy in the support folder is skipped by the readers, which fall back to
/// the bundled one. The app refreshes at launch, on「检查更新」and every 30 minutes on the existing sampling tick (no
/// timer of its own); `litegauge data refresh|status` does the same from the command line.
///
/// Files: connection-words(.en).json and session-summary-words(.en).json (text; the plain name is the Chinese copy, the
/// format 0.7.1 already reads), thresholds.json (resource and link colour thresholds), slim-catalog.json (which apps do the
/// same job and which caches can be rebuilt, for the main window).
enum HotData {
    static let files = ["thresholds.json", "connection-words.json", "connection-words.en.json",
                        "session-summary-words.json", "session-summary-words.en.json", "slim-catalog.json"]
    static let maximumBytes = 16_384
    static let refreshInterval: TimeInterval = 30 * 60

    static var home: URL { FileManager.default.homeDirectoryForCurrentUser }
    static var supportDirectory: URL { home.appendingPathComponent("Library/Application Support/LiteGauge", isDirectory: true) }
    static var feedDirectory: URL {
        home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/TianliApps/Updates/cyou.tianli.litegauge/"
                                    + ProductReleaseChannel.name + "/data", isDirectory: true)
    }

    /// Reads at most `maximumBytes + 1` bytes, so an oversized file is recognisable without loading it whole.
    static func read(_ url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maximumBytes + 1), data.count <= maximumBytes else { return nil }
        return data
    }

    /// The production check for each file: the same parsers the readers use.
    static func valid(_ name: String, _ data: Data) -> Bool {
        switch name {
        case "thresholds.json": return HotThresholds(data: data) != nil
        case "slim-catalog.json": return SlimCatalog.parse(data) != nil
        case let n where n.hasPrefix("connection-words"): return ConnectionWords.parse(data) != nil
        case let n where n.hasPrefix("session-summary-words"): return SessionSummaryWords.parse(data) != nil
        default: return false
        }
    }

    /// Contents/Resources of the app this executable really lives in. Called through the ~/.local/bin link, Bundle.main points
    /// at the link's folder and knows none of the bundled files, so the link is followed first.
    static func resourceDirectory(executable: URL? = Bundle.main.executableURL, fallback: URL? = Bundle.main.resourceURL) -> URL? {
        guard let real = executable?.resolvingSymlinksInPath(), real.deletingLastPathComponent().lastPathComponent == "MacOS" else { return fallback }
        return real.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources", isDirectory: true)
    }

    /// The copy a reader uses: the support folder's when it parses, otherwise the bundled one.
    static func data(_ name: String) -> (data: Data, source: String)? {
        if let local = read(supportDirectory.appendingPathComponent(name)), valid(name, local) { return (local, "support") }
        if let url = resourceDirectory()?.appendingPathComponent(name), let bundled = read(url), valid(name, bundled) {
            return (bundled, "bundled")
        }
        return nil
    }

    /// The language a localized file is picked for: the app's own UI language.
    /// The same rule as the shared LifecycleText.language: a pinned APP_LIFECYCLE_LANGUAGE, else the bundle's own pick when
    /// it ships both languages (that pick follows the app's language setting and `-AppleLanguages`), else the user's order.
    static var english: Bool {
        if let pinned = ProcessInfo.processInfo.environment["APP_LIFECYCLE_LANGUAGE"], !pinned.isEmpty { return !pinned.lowercased().hasPrefix("zh") }
        let declared = Set(Bundle.main.localizations.filter { $0 != "Base" })
        let order = declared.isSuperset(of: ["en", "zh-Hans"]) ? Bundle.main.preferredLocalizations : Locale.preferredLanguages
        return !(order.first ?? "zh-Hans").lowercased().hasPrefix("zh")
    }
    static func localized(_ base: String) -> String {
        english ? base.replacingOccurrences(of: ".json", with: ".en.json") : base
    }

    struct Outcome: Equatable {
        var name: String
        var result: String   // updated | unchanged | rejected | absent
    }

    /// Takes the published copies into the support folder. Never deletes a local file; a rejected file leaves it as is.
    @discardableResult
    static func refresh(feed: URL = feedDirectory, support: URL = supportDirectory) -> [Outcome] {
        var outcomes: [Outcome] = []
        for name in files {
            let source = feed.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: source.path) else { outcomes.append(.init(name: name, result: "absent")); continue }
            guard let data = read(source), valid(name, data) else { outcomes.append(.init(name: name, result: "rejected")); continue }
            let target = support.appendingPathComponent(name)
            if read(target) == data { outcomes.append(.init(name: name, result: "unchanged")); continue }
            do {
                try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
                try data.write(to: target, options: .atomic)
                outcomes.append(.init(name: name, result: "updated"))
            } catch { outcomes.append(.init(name: name, result: "rejected")) }
        }
        if outcomes.contains(where: { $0.result == "updated" }) { HotThresholds.reload() }
        SessionSummaryWords.reload()
        return outcomes
    }

    static func status() -> [[String: Any]] {
        files.map { name in
            let current = data(name)
            return ["name": name, "source": current?.source ?? "missing",
                    "published": FileManager.default.fileExists(atPath: feedDirectory.appendingPathComponent(name).path)]
        }
    }
}

/// The release channel name, shared by the updater and the data feed.
enum ProductReleaseChannel {
    static let name = "private"
}

/// Colour thresholds. Defaults are the values the owner chose (2026-10-07 resources, 2026-10-11 links); thresholds.json
/// may override any of them, and a file whose values are out of range or out of order is rejected whole.
struct HotThresholds: Equatable {
    var cpuWarnPercent = 60.0, cpuCriticalPercent = 90.0
    var diskWarnPercent = 90.0, diskCriticalPercent = 97.0
    var latencyNormalThroughMilliseconds = 100.0, latencyWarningThroughMilliseconds = 300.0
    var speedNormalAtBytesPerSecond = 1_000_000.0, speedWarningAtBytesPerSecond = 100_000.0

    static let keys = ["cpuWarnPercent", "cpuCriticalPercent", "diskWarnPercent", "diskCriticalPercent",
                       "latencyNormalThroughMilliseconds", "latencyWarningThroughMilliseconds",
                       "speedNormalAtBytesPerSecond", "speedWarningAtBytesPerSecond"]

    init() {}
    init?(data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], !object.isEmpty,
              object.keys.allSatisfy({ $0 == "schema" || Self.keys.contains($0) }) else { return nil }
        var value = HotThresholds()
        for key in Self.keys {
            guard let raw = object[key] else { continue }
            guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else { return nil }
            let n = number.doubleValue
            switch key {
            case "cpuWarnPercent": value.cpuWarnPercent = n
            case "cpuCriticalPercent": value.cpuCriticalPercent = n
            case "diskWarnPercent": value.diskWarnPercent = n
            case "diskCriticalPercent": value.diskCriticalPercent = n
            case "latencyNormalThroughMilliseconds": value.latencyNormalThroughMilliseconds = n
            case "latencyWarningThroughMilliseconds": value.latencyWarningThroughMilliseconds = n
            case "speedNormalAtBytesPerSecond": value.speedNormalAtBytesPerSecond = n
            default: value.speedWarningAtBytesPerSecond = n
            }
        }
        guard value.sane else { return nil }
        self = value
    }
    var sane: Bool {
        0 < cpuWarnPercent && cpuWarnPercent < cpuCriticalPercent && cpuCriticalPercent <= 100
            && 0 < diskWarnPercent && diskWarnPercent < diskCriticalPercent && diskCriticalPercent <= 100
            && 0 < latencyNormalThroughMilliseconds && latencyNormalThroughMilliseconds < latencyWarningThroughMilliseconds
            && 0 < speedWarningAtBytesPerSecond && speedWarningAtBytesPerSecond < speedNormalAtBytesPerSecond
    }

    private static let lock = NSLock()
    private static var cached: HotThresholds?
    /// Read once per process and again after a refresh took a new file; a one-shot CLI run reads it fresh.
    static var current: HotThresholds {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        let value = HotData.data("thresholds.json").flatMap { HotThresholds(data: $0.data) } ?? HotThresholds()
        cached = value
        return value
    }
    static func reload() { lock.lock(); cached = nil; lock.unlock() }
}
