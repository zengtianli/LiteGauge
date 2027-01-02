import Foundation
import CoreServices
import Darwin
import SQLite3

// What the main window lists: which installed apps do the same job, which programs hold memory or have kept the processor
// busy since they started, and which caches nobody looks after. Foundation only: the core tests compile it, the window
// (HomeModel.swift) and `litegauge slim` read the same report.
//
// Which apps belong together and which caches exist is data: Resources/slim-catalog.json (HotData). What its owner says
// about their own apps and folders is never shipped: ~/Library/Application Support/LiteGauge/slim-notes.json.

enum SlimText {
    static func pick(_ en: String, _ zh: String) -> String { HotData.english ? en : zh }
}

struct SlimItem: Codable, Equatable, Identifiable {
    enum Tab: String, Codable, CaseIterable { case disk, memory, cpu, apps, own }
    enum Verdict: String, Codable { case act, later, ask, keep }
    enum Action: String, Codable { case uninstall, quit, end, clear, versions, simulators, trash, reveal, record, none }
    var id: String
    var tab: Tab
    var group: String
    var name: String
    var note: String
    var verdict: Verdict
    var action: Action
    var bytes: UInt64?          // on disk
    var memory: UInt64?         // footprint, swapped-out pages included
    var cpuSeconds: Double?     // since each process started
    var lastUsed: String?       // yyyy-MM-dd in the foreground, from the system's own record
    var minutes: Int?           // in the foreground over the record's span (about 30 days)
    var running = false
    var bundleID: String?
    var paths: [String] = []
    var pid: Int32?
    var token: String?
    var now: String?
    var goal: String?
    var keep: Int?
    var tool: [String]?
    var percent: Double?        // of one core, over the second before the reading
    var count: Int?             // processes added up in this row
    var icon: String?           // a file type, `app:<bundle id>` or `trash`; without one the row shows its own path's icon
    /// Undone by putting it back (the Trash) or opening it again; everything else asks first.
    var reversible: Bool { [.uninstall, .trash, .quit, .record, .reveal].contains(action) }
}

struct SlimUsage: Codable, Equatable { var last: String; var minutes: Int; var at: Double? = nil }

struct SlimReport: Codable, Equatable {
    var scannedAt: Date
    var diskAt: Date?
    var usageAt: Date?
    var usage: [String: SlimUsage] = [:]
    var items: [SlimItem] = []
    var diskFreeBytes: Int64?
    var uptimeSeconds: Double = 0
    /// Every installed app together, from the sizes Spotlight already knows.
    var appsBytes: UInt64?
}

// MARK: - Data files

struct SlimCatalog: Codable {
    struct Group: Codable { var id: String; var zh: String; var en: String; var apps: [String] }
    struct Disk: Codable {
        var id: String; var zh: String; var en: String; var paths: [String]
        var action: String; var verdict: String
        var noteZh: String?; var noteEn: String?
        var keep: Int?
        var quit: String?           // an app that must not be running
        var tool: [String]?         // the cache owner's own command; it knows what is in use
        var children: Bool?         // one row per folder inside
        var icon: String?           // see SlimItem.icon
    }
    var groups: [Group]
    var disk: [Disk]

    static func parse(_ data: Data) -> SlimCatalog? {
        guard let value = try? JSONDecoder().decode(SlimCatalog.self, from: data), !value.groups.isEmpty,
              Set(value.groups.map(\.id)).count == value.groups.count, Set(value.disk.map(\.id)).count == value.disk.count,
              value.disk.allSatisfy({ SlimItem.Action(rawValue: $0.action) != nil && SlimItem.Verdict(rawValue: $0.verdict) != nil && !$0.paths.isEmpty })
        else { return nil }
        return value
    }
    static func load() -> SlimCatalog? { HotData.data("slim-catalog.json").flatMap { parse($0.data) } }
}

struct SlimNotes: Codable {
    struct App: Codable { var group: String?; var name: String?; var verdict: String?; var note: String? }
    /// The note for a running app: its own id, or the longest `now:com.example.*` that covers it.
    func running(_ bundleID: String) -> App? {
        if let own = apps["now:" + bundleID] { return own }
        let id = bundleID.lowercased()
        return apps.filter { $0.key.hasPrefix("now:") && $0.key.hasSuffix(".*") && id.hasPrefix($0.key.dropFirst(4).dropLast(1).lowercased()) }
            .max { $0.key.count < $1.key.count }?.value
    }
    struct Project: Codable { var id: String; var group: String; var name: String; var now: String; var goal: String; var verdict: String; var note: String }
    var writtenAt: String?
    /// By bundle id, or by path for a second copy of the same app; "now:<bundle id>" (or "now:com.example.*") is the note on the memory and processor pages.
    var apps: [String: App] = [:]
    var groups: [SlimCatalog.Group] = []
    var projects: [Project] = []
    var disk: [SlimCatalog.Disk] = []
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        writtenAt = try c.decodeIfPresent(String.self, forKey: .writtenAt)
        apps = try c.decodeIfPresent([String: App].self, forKey: .apps) ?? [:]
        groups = try c.decodeIfPresent([SlimCatalog.Group].self, forKey: .groups) ?? []
        projects = try c.decodeIfPresent([Project].self, forKey: .projects) ?? []
        disk = try c.decodeIfPresent([SlimCatalog.Disk].self, forKey: .disk) ?? []
    }
    func app(_ app: SlimInstalled) -> App? { apps[app.path] ?? apps[app.bundleID] }
    static var url: URL { HotData.supportDirectory.appendingPathComponent("slim-notes.json") }
    static func load(_ url: URL = url) -> SlimNotes {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(SlimNotes.self, from: $0) } ?? SlimNotes()
    }
}

/// What was answered on a row without acting on it. "later" comes back the next day.
struct SlimChoices: Codable, Equatable {
    struct Choice: Codable, Equatable { var choice: String; var at: Date }
    var items: [String: Choice] = [:]
    static let values: Set<String> = ["keep", "later", "do", "skip"]
    static var url: URL { HotData.supportDirectory.appendingPathComponent("slim-choices.json") }
    static func load(_ url: URL = url) -> SlimChoices {
        (try? Data(contentsOf: url)).flatMap { try? SlimStore.decoder.decode(SlimChoices.self, from: $0) } ?? SlimChoices()
    }
    func active(_ id: String, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let item = items[id] else { return nil }
        if item.choice == "later" && !calendar.isDate(item.at, inSameDayAs: now) { return nil }
        return item.choice
    }
    mutating func set(_ choice: String?, _ ids: [String], now: Date = Date()) {
        for id in ids { items[id] = choice.map { Choice(choice: $0, at: now) } }
    }
}

enum SlimStore {
    static let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]; return e
    }()
    static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
    static var reportURL: URL { HotData.supportDirectory.appendingPathComponent("slim-scan.json") }
    static func write<T: Encodable>(_ value: T, _ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(value).write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    static func report() -> SlimReport? { (try? Data(contentsOf: reportURL)).flatMap { try? decoder.decode(SlimReport.self, from: $0) } }
}

// MARK: - Reading the Mac

struct SlimInstalled: Equatable { var bundleID: String; var name: String; var path: String }
/// What only AppKit knows about a running app; the core tests and a run without AppKit leave it empty.
struct SlimOpenApp: Equatable { var path: String; var bundleID: String; var name: String; var regular: Bool; var front: Bool; var launched: Date? }
struct SlimProcess: Equatable {
    var pid: Int32; var parent: Int32; var path: String; var token: String; var user: UInt32
    var memory: UInt64; var cpuSeconds: Double; var started: Date
}

enum SlimReader {
    /// Set by the app and the command line: NSWorkspace's running apps.
    static var openApps: () -> [SlimOpenApp] = { [] }
    static var home: String { NSHomeDirectory() }
    static func expand(_ path: String) -> String { path.hasPrefix("~/") ? home + path.dropFirst(1) : path }

    static func installed(_ roots: [String] = ["/Applications", "/Applications/Utilities", NSHomeDirectory() + "/Applications"]) -> [SlimInstalled] {
        var found: [SlimInstalled] = []
        for root in roots {
            for entry in ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).sorted() where entry.hasSuffix(".app") {
                let path = root + "/" + entry
                guard let info = NSDictionary(contentsOfFile: path + "/Contents/Info.plist"), let id = info["CFBundleIdentifier"] as? String else { continue }
                found.append(SlimInstalled(bundleID: id, name: String(entry.dropLast(4)), path: path))
            }
        }
        return found
    }

    /// The size Spotlight already knows; walked only when it has none.
    static func bundleBytes(_ path: String) -> UInt64? {
        if let item = MDItemCreate(kCFAllocatorDefault, path as CFString),
           let size = MDItemCopyAttribute(item, "kMDItemPhysicalSize" as CFString) as? NSNumber { return size.uint64Value }
        return measure(path, until: Date().addingTimeInterval(20))
    }
    static func knownBytes(_ path: String) -> UInt64? {
        MDItemCreate(kCFAllocatorDefault, path as CFString).flatMap { MDItemCopyAttribute($0, "kMDItemPhysicalSize" as CFString) as? NSNumber }?.uint64Value
    }

    /// Foreground use per app from the system's own record. nil = not readable (an app without Full Disk Access).
    static func usage(_ path: String = NSHomeDirectory() + "/Library/Application Support/Knowledge/knowledgeC.db") -> [String: SlimUsage]? {
        var db: OpaquePointer?
        guard sqlite3_open_v2("file:" + (path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path) + "?mode=ro", &db,
                              SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK, let db else { sqlite3_close(db); return nil }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 2000)
        let sql = """
        select ZVALUESTRING, date(max(ZENDDATE) + 978307200, 'unixepoch', 'localtime'), sum(ZENDDATE - ZSTARTDATE) / 60, max(ZENDDATE) + 978307200
        from ZOBJECT where ZSTREAMNAME = '/app/usage' and ZVALUESTRING is not null group by 1
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        var out: [String: SlimUsage] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let id = sqlite3_column_text(statement, 0), let last = sqlite3_column_text(statement, 1) else { continue }
            out[String(cString: id)] = SlimUsage(last: String(cString: last), minutes: Int(sqlite3_column_double(statement, 2).rounded()), at: sqlite3_column_double(statement, 3))
        }
        return out.isEmpty ? nil : out
    }

    static func processes() -> [SlimProcess] {
        NativeProcessReader.scan().observations.map {
            SlimProcess(pid: $0.identity.pid, parent: $0.parentPID, path: $0.identity.executablePath, token: $0.identity.token, user: $0.identity.userID,
                        memory: $0.footprintBytes ?? 0, cpuSeconds: Double($0.cpuNanoseconds ?? 0) / 1e9,
                        started: Date(timeIntervalSince1970: Double($0.identity.startSeconds)))
        }
    }

    static func workingDirectory(_ pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafePointer(to: &info.pvi_cdir.vip_path) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) } }
    }

    /// Blocks actually used below a path, each hard-linked file once, never leaving the volume. nil = not finished in time.
    static func measure(_ path: String, until deadline: Date) -> UInt64? {
        guard let root = strdup(path) else { return nil }
        defer { free(root) }
        var arguments: [UnsafeMutablePointer<CChar>?] = [root, nil]
        guard let tree = fts_open(&arguments, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return nil }
        defer { fts_close(tree) }
        var total: UInt64 = 0, seen = Set<UInt64>(), step = 0
        while let entry = fts_read(tree) {
            step += 1
            if step % 4096 == 0 && Date() > deadline { return nil }
            let kind = Int32(entry.pointee.fts_info)
            guard kind == FTS_F || kind == FTS_D || kind == FTS_DEFAULT || kind == FTS_SL, let stat = entry.pointee.fts_statp else { continue }
            if kind != FTS_D && stat.pointee.st_nlink > 1 && !seen.insert(stat.pointee.st_ino).inserted { continue }
            total += UInt64(max(0, stat.pointee.st_blocks)) * 512
        }
        return total
    }

    static func folderBlocks(_ path: String) -> UInt64 {
        var info = stat()
        return lstat(path, &info) == 0 ? UInt64(max(0, info.st_blocks)) * 512 : 0
    }

    /// The same, split over the folders directly inside so a big tree uses several cores.
    static func measureWide(_ path: String, seconds: Double = 240) -> UInt64? {
        let deadline = Date().addingTimeInterval(seconds)
        let inside = ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).map { path + "/" + $0 }
        guard inside.count > 1 else { return measure(path, until: deadline) }
        let lock = NSLock(); var total: UInt64 = 0, complete = true
        DispatchQueue.concurrentPerform(iterations: inside.count) { index in
            let size = measure(inside[index], until: deadline)
            lock.lock(); if let size { total += size } else { complete = false }; lock.unlock()
        }
        return complete ? total : nil
    }
}

// MARK: - Judging

enum SlimScanner {
    static let diskRowMinimum: UInt64 = 500 << 20

    enum Disk: Equatable { case all, none, only(Set<String>) }

    static func verdict(_ text: String?) -> SlimItem.Verdict? { text.flatMap(SlimItem.Verdict.init(rawValue:)) }

    /// Apps that do the same job. A note decides when there is one, except that an app in use since is never suggested;
    /// without notes the one used most stays, one with no use on record and not running is suggested, anything else is asked.
    static func apps(_ installed: [SlimInstalled], catalog: SlimCatalog, notes: SlimNotes, usage: [String: SlimUsage]?,
                     running: [String: (memory: UInt64, cpu: Double)], bytes: (String) -> UInt64?) -> [SlimItem] {
        var members: [String: [SlimInstalled]] = [:]
        var groupOf: [String: String] = [:]
        let groups = catalog.groups + notes.groups
        for group in groups { for id in group.apps { groupOf[id] = group.id } }
        for (id, note) in notes.apps { if let group = note.group { groupOf[id] = group } }
        for app in installed { if let group = groupOf[app.path] ?? groupOf[app.bundleID] { members[group, default: []].append(app) } }
        var items: [SlimItem] = []
        for group in groups {
            guard let apps = members[group.id], apps.count > 1 else { continue }
            func minutes(_ app: SlimInstalled) -> Int { usage?[app.bundleID]?.minutes ?? 0 }
            let noted = apps.contains { notes.app($0)?.verdict == "keep" }
            let busiest = apps.max { minutes($0) < minutes($1) }.flatMap { minutes($0) > 0 ? $0.bundleID : nil }
            var rows: [SlimItem] = []
            for app in apps {
                let note = notes.app(app), run = running[app.path], use = usage?[app.bundleID]
                let inUse = run != nil || (use.map { $0.last > (notes.writtenAt ?? "") } ?? false)
                var verdict = self.verdict(note?.verdict)
                var text = note?.note ?? ""
                if verdict == .act && inUse {
                    verdict = .ask
                    text += SlimText.pick(" In use since this was written, so it is yours to decide.", "写完建议之后又用过它，所以改成你定。")
                }
                if verdict == nil {
                    if !noted && app.bundleID == busiest { verdict = .keep; text = SlimText.pick("The one you use most of this group.", "这一组里你用得最多的。") }
                    else if run != nil || use != nil { verdict = .ask; text = SlimText.pick("Also in use.", "也在用。") }
                    else if usage == nil || (!noted && busiest == nil) { verdict = .ask; text = SlimText.pick("No use on record to judge by.", "没有使用记录可判断。") }
                    else { verdict = .act; text = SlimText.pick("No foreground use in about 30 days; another app here does the same job.", "近 30 天没在前台用过，同组有在用的。") }
                }
                rows.append(SlimItem(id: "app:" + app.path, tab: .apps, group: SlimText.pick(group.en, group.zh), name: note?.name ?? app.name, note: text,
                                     verdict: verdict ?? .ask, action: .uninstall, bytes: bytes(app.path), memory: run?.memory, cpuSeconds: run?.cpu,
                                     lastUsed: use?.last, minutes: use?.minutes, running: run != nil, bundleID: app.bundleID, paths: [app.path]))
            }
            let order: [SlimItem.Verdict: Int] = [.keep: 0, .later: 1, .act: 2, .ask: 3]
            items += rows.sorted { (order[$0.verdict]!, $0.name.lowercased()) < (order[$1.verdict]!, $1.name.lowercased()) }
        }
        return items
    }

    static func projects(_ notes: SlimNotes) -> [SlimItem] {
        notes.projects.map {
            SlimItem(id: "own:" + $0.id, tab: .own, group: $0.group, name: $0.name, note: $0.note, verdict: verdict($0.verdict) ?? .ask,
                     action: .record, now: $0.now, goal: $0.goal)
        }
    }

    static func appBundle(_ path: String) -> String? {
        guard let bundle = ResourceDiagnostics.outerBundle(path), bundle.hasPrefix("/Applications/") || bundle.hasPrefix(NSHomeDirectory() + "/Applications/") else { return nil }
        return bundle
    }
    static func isSystem(_ path: String) -> Bool {
        ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/sbin/", "/bin/", "/Library/Apple/"].contains { path.hasPrefix($0) }
    }
    static let shells: Set<String> = ["zsh", "bash", "sh", "fish", "login", "tmux", "screen", "ssh", "node"]

    /// A program started from a session (not by launchd, not by a copy of itself), the user's own, no agent, no shell.
    static func canEnd(_ p: SlimProcess, parents: [Int32: SlimProcess], user: UInt32 = getuid()) -> Bool {
        let name = (p.path as NSString).lastPathComponent
        guard p.user == user, p.parent > 1, !isSystem(p.path), appBundle(p.path) == nil, !shells.contains(name),
              !p.path.contains("/claude/"), !name.lowercased().contains("codex"), !name.lowercased().contains("claude") else { return false }
        return parents[p.parent]?.path != p.path
    }

    /// An app with everything inside its bundle added up, or one program outside any app.
    struct Program: Equatable {
        var key: String, path: String, app: Bool, name: String
        var memory: UInt64 = 0, cpu = 0.0, percent = 0.0, count = 0
        var one: SlimProcess?
    }
    static func looseName(_ path: String) -> String {
        if path.contains("/claude/versions/") { return "Claude Code" }
        let name = (path as NSString).lastPathComponent
        return systemNames[name].map { SlimText.pick($0.0, $0.1) } ?? name
    }
    static let systemNames: [String: (String, String)] = [
        "VTDecoderXPCService": ("Video decoding", "视频解码"), "VTEncoderXPCService": ("Video encoding", "视频编码"), "com.apple.WebKit.WebContent": ("Web content", "网页内容"),
        "WindowServer": ("WindowServer (the screen)", "屏幕绘制"), "mds_stores": ("Spotlight index", "聚焦索引"), "mds": ("Spotlight", "聚焦"), "kernel_task": ("Kernel", "系统内核"),
        "duetexpertd": ("Siri suggestions", "系统智能建议"), "com.apple.appkit.xpc.openAndSavePanelService": ("Open and save panels", "打开与存储面板"),
        "coreaudiod": ("Sound", "声音"), "bluetoothd": ("Bluetooth", "蓝牙"), "launchd": ("launchd", "系统启动进程"), "fseventsd": ("File changes", "文件变动记录")]

    /// `split`: programs outside apps one by one (each can be ended on its own) instead of added up by name.
    static func programs(_ processes: [SlimProcess], percent: [String: Double] = [:], split: Bool = false) -> [Program] {
        var out: [String: Program] = [:]
        for p in processes {
            let bundle = ResourceDiagnostics.outerBundle(p.path), name = looseName(p.path)
            let key = bundle ?? (split ? p.token : name)
            var row = out[key] ?? Program(key: key, path: bundle ?? p.path, app: bundle != nil, name: bundle.map { ((($0 as NSString).lastPathComponent) as NSString).deletingPathExtension } ?? name)
            row.memory += p.memory; row.cpu += p.cpuSeconds; row.percent += percent[p.token] ?? 0; row.count += 1
            row.one = row.count == 1 ? p : nil
            out[key] = row
        }
        return Array(out.values)
    }
    static func hours(_ seconds: Double) -> String {
        seconds < 3600 ? SlimText.pick("\(max(1, Int(seconds / 60))) min", "\(max(1, Int(seconds / 60))) 分钟")
            : seconds < 48 * 3600 ? String(format: SlimText.pick("%.0f h", "%.0f 小时"), seconds / 3600) : String(format: SlimText.pick("%.0f days", "%.0f 天"), seconds / 86400)
    }

    private struct Who { var id: String?; var name: String; var system: Bool; var locked: Bool; var note: SlimNotes.App?; var open: SlimOpenApp? }
    private static func who(_ p: Program, installed: [String: SlimInstalled], open: [String: SlimOpenApp], notes: SlimNotes) -> Who {
        let live = open[p.path], id = live?.bundleID ?? installed[p.path]?.bundleID
        let system = p.app ? AppClosurePlanner.isSystemInterface(bundleID: id ?? "", path: p.path) : isSystem(p.path)
        let locked = id.map { AppProtection.locked(bundleID: $0) || AppClosurePlanner.isInputMethod(bundleID: $0, path: p.path) } ?? true
        let note = id.flatMap { notes.running($0) }
        let friendly = systemNames[p.name].map { SlimText.pick($0.0, $0.1) }
        return Who(id: id, name: note?.name ?? live?.name ?? installed[p.path]?.name ?? friendly ?? p.name, system: system, locked: locked, note: note, open: live)
    }

    static let idleHours = 1.0
    static let memoryRowMinimum: UInt64 = 80 << 20, memoryAskMinimum: UInt64 = 250 << 20

    /// Who holds memory. Suggested: an ordinary app not in front, doing nothing now, last looked at over an hour ago.
    static func memory(_ programs: [Program], installed: [SlimInstalled], open: [SlimOpenApp], notes: SlimNotes, usage: [String: SlimUsage]?, now: Date = Date()) -> [SlimItem] {
        let apps = Dictionary(installed.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a }), live = Dictionary(open.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let idle = SlimText.pick("Open but not in use", "开着但没在用"), big = SlimText.pick("Large, you decide", "占得多，你来定")
        let keep = SlimText.pick("Leave running", "不能关"), system = SlimText.pick("Part of macOS", "系统的")
        var rows: [SlimItem] = []
        for p in programs where p.memory >= memoryRowMinimum {
            let who = self.who(p, installed: apps, open: live, notes: notes)
            func row(_ group: String, _ verdict: SlimItem.Verdict, _ action: SlimItem.Action, _ note: String) {
                rows.append(SlimItem(id: "mem:" + p.key, tab: .memory, group: group, name: who.name, note: note, verdict: verdict, action: action, memory: p.memory, cpuSeconds: p.cpu,
                                     running: true, bundleID: who.id, paths: p.app ? [p.path] : [], percent: p.percent, count: p.count, icon: p.app ? nil : looseIcon(p.path)))
            }
            if who.system { if p.memory >= 100 << 20 { row(system, .keep, .none, SlimText.pick("macOS looks after it.", "系统进程，自己会收放。")) }; continue }
            if who.locked || who.id == nil {
                guard p.memory >= 100 << 20 else { continue }
                row(keep, .keep, .none, who.note?.note ?? (who.id == nil ? SlimText.pick("A program some session started.", "终端、脚本或后台服务，关了会断掉正在干的活。") : SlimText.pick("Kept running: work depends on it.", "终端、Claude、Codex、输入法这些，关了会断掉正在干的活。")))
                continue
            }
            let used = who.id.flatMap { usage?[$0]?.at }.map { Date(timeIntervalSince1970: $0) }
            let since = [used, who.open?.launched].compactMap { $0 }.max().map { now.timeIntervalSince($0) }
            let resting = usage != nil && who.open?.regular == true && who.open?.front == false && p.percent < 1 && (since ?? 0) >= idleHours * 3600
            let asleep = since.map { used == nil || (who.open?.launched ?? .distantPast) > used! ? SlimText.pick("Opened \(hours($0)) ago and not looked at since; doing nothing now.", "打开 \(hours($0))了没切过去，现在也没在动。")
                : SlimText.pick("Last looked at \(hours($0)) ago; doing nothing now.", "\(hours($0))没看过它，现在也没在动。") } ?? ""
            switch verdict(who.note?.verdict) {
            case .keep?: row(keep, .keep, .none, who.note?.note ?? "")
            case .act? where who.open?.front != true: row(idle, .act, .quit, who.note?.note ?? "")
            case .ask?, .later?: row(big, .ask, .quit, who.note?.note ?? "")
            default:
                if resting { row(idle, .act, .quit, asleep) }
                else if p.memory >= memoryAskMinimum {
                    row(big, .ask, .quit, who.note?.note ?? (p.count > 1 ? SlimText.pick("\(p.count) processes.", "\(p.count) 个进程。") : "") + (since.map { $0 < 3600 ? SlimText.pick(" Used within the hour.", "一小时内用过。") : SlimText.pick(" Last looked at \(hours($0)) ago.", "\(hours($0))前看过。") } ?? ""))
                }
            }
        }
        let order = [idle, big, keep, system]
        return distinct(rows).sorted { a, b in
            let x = order.firstIndex(of: a.group)!, y = order.firstIndex(of: b.group)!
            return x != y ? x < y : (a.memory ?? 0) > (b.memory ?? 0)
        }
    }

    /// Two apps that call themselves the same (a second copy of one) are told apart by their file names.
    static func distinct(_ items: [SlimItem]) -> [SlimItem] {
        let twice = Dictionary(grouping: items, by: \.name).filter { $0.value.count > 1 }
        return items.map { item in
            guard twice[item.name] != nil, let path = item.paths.first, path.hasSuffix(".app") else { return item }
            var item = item; item.name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            return item
        }
    }
    static func looseIcon(_ path: String) -> String {
        if path.contains("/claude/") { return "app:com.anthropic.claudefordesktop" }
        let name = (path as NSString).lastPathComponent.lowercased()
        if name.hasPrefix("python") { return "public.python-script" }
        return isSystem(path) ? "app:com.apple.systempreferences" : "public.unix-executable"
    }

    /// Who has kept the processor busy since it started: over ten minutes of it, the longest first.
    static func cpu(_ programs: [Program], all processes: [SlimProcess], installed: [SlimInstalled], open: [SlimOpenApp], notes: SlimNotes,
                    arguments: (Int32) -> [String] = { AgentProcesses.arguments($0, limit: 4) }, directory: (Int32) -> String? = { SlimReader.workingDirectory($0) }, now: Date = Date()) -> [SlimItem] {
        let parents = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let apps = Dictionary(installed.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a }), live = Dictionary(open.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let stop = SlimText.pick("Can stop", "可以停"), ask = SlimText.pick("You decide", "你来定"), keep = SlimText.pick("macOS and what you are using", "系统和你在用的，别动")
        var rows: [SlimItem] = []
        for p in programs.filter({ $0.cpu >= 600 }).sorted(by: { $0.cpu > $1.cpu }).prefix(16) {
            let who = self.who(p, installed: apps, open: live, notes: notes)
            var verdict = SlimItem.Verdict.keep, action = SlimItem.Action.none, note = ""
            if p.app {
                if who.system { note = SlimText.pick("Part of macOS.", "系统进程，关不掉，也不用管。") }
                else if who.locked { note = who.note?.note ?? SlimText.pick("Kept running: work depends on it.", "终端、Claude、Codex、输入法这些，一直要用。") }
                else {
                    verdict = self.verdict(who.note?.verdict) ?? .ask
                    if verdict == .act && who.open?.front == true { verdict = .ask }
                    action = verdict == .keep ? .none : .quit
                    note = who.note?.note ?? SlimText.pick("\(p.count) processes.", "\(p.count) 个进程。")
                }
            } else if let one = p.one {
                if who.system { note = SlimText.pick("Part of macOS.", "系统进程，关不掉，也不用管。") }
                else {
                    let end = canEnd(one, parents: parents)
                    note = SlimText.pick("Running for \(hours(now.timeIntervalSince(one.started)))", "跑了 \(hours(now.timeIntervalSince(one.started)))")
                    let command = arguments(one.pid).dropFirst().joined(separator: " ")
                    if !command.isEmpty { note += " · " + String(command.prefix(90)) }
                    if let folder = directory(one.pid), folder != "/" { note += SlimText.pick(" · in ", " · 目录 ") + (folder as NSString).abbreviatingWithTildeInPath }
                    if end { verdict = .ask; action = .end } else { note += SlimText.pick(" · kept alive by something else", " · 由别的程序看管，结束了会再起来") }
                }
            }
            rows.append(SlimItem(id: "cpu:" + p.key, tab: .cpu, group: verdict == .act ? stop : verdict == .keep ? keep : ask, name: who.name, note: note, verdict: verdict, action: action, memory: p.memory,
                                 cpuSeconds: p.cpu, running: true, bundleID: p.app ? who.id : nil, paths: p.app ? [p.path] : [], pid: p.app ? nil : p.one?.pid, token: p.app ? nil : p.one?.token,
                                 percent: p.percent, count: p.count, icon: p.app ? nil : looseIcon(p.path)))
        }
        let order: [SlimItem.Verdict: Int] = [.act: 0, .ask: 1, .later: 1, .keep: 2]
        return distinct(rows).sorted { order[$0.verdict]! != order[$1.verdict]! ? order[$0.verdict]! < order[$1.verdict]! : ($0.cpuSeconds ?? 0) > ($1.cpuSeconds ?? 0) }
    }

    static func disk(_ catalog: SlimCatalog, notes: SlimNotes, previous: [SlimItem], mode: Disk) -> [SlimItem] {
        struct Spot { var item: SlimItem; var path: [String] }
        let groups: [SlimItem.Verdict: String] = [.act: SlimText.pick("Can be rebuilt", "能重建"), .ask: SlimText.pick("Take a look", "要你看一眼"),
                                                  .later: SlimText.pick("Take a look", "要你看一眼"), .keep: SlimText.pick("Leave alone", "别动")]
        var items: [SlimItem] = []
        for spot in catalog.disk + notes.disk {
            let verdict = self.verdict(spot.verdict) ?? .ask, action = SlimItem.Action(rawValue: spot.action) ?? .reveal
            let roots = spot.paths.map(SlimReader.expand).filter { FileManager.default.fileExists(atPath: $0) }
            guard !roots.isEmpty else { continue }
            let note = SlimText.pick(spot.noteEn ?? spot.noteZh ?? "", spot.noteZh ?? "")
            var entries: [(id: String, name: String, paths: [String])] = []
            if spot.children == true {
                for root in roots {
                    for child in ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).sorted() where !child.hasPrefix(".") {
                        let path = root + "/" + child
                        var folder: ObjCBool = false
                        guard FileManager.default.fileExists(atPath: path, isDirectory: &folder), folder.boolValue else { continue }
                        entries.append(("disk:\(spot.id)/\(child)", child, [path]))
                    }
                }
            } else { entries = [("disk:" + spot.id, SlimText.pick(spot.en, spot.zh), roots)] }
            for entry in entries {
                let old = previous.first { $0.id == entry.id }
                let measured: Bool = { switch mode { case .all: return true; case .none: return false; case .only(let ids): return ids.contains(entry.id) } }()
                var size = old?.bytes
                if measured {
                    let parts = entry.paths.map { SlimReader.measureWide($0) }
                    size = parts.contains { $0 == nil } ? old?.bytes : parts.reduce(0) { $0 + ($1 ?? 0) }
                }
                if spot.children == true && (size ?? 0) < diskRowMinimum { continue }
                if size != nil && size! < 50 << 20 { continue }
                var text = note
                if spot.children == true, let date = (try? FileManager.default.attributesOfItem(atPath: entry.paths[0]))?[.modificationDate] as? Date {
                    text = SlimText.pick("Last changed ", "最后改动 ") + day(date) + SlimText.pick(". ", "。") + note
                }
                items.append(SlimItem(id: entry.id, tab: .disk, group: spot.children == true ? SlimText.pick(spot.en, spot.zh) : groups[verdict]!, name: entry.name, note: text, verdict: verdict, action: action,
                                      bytes: size, bundleID: spot.quit, paths: entry.paths, keep: spot.keep, tool: spot.tool, icon: spot.icon))
            }
        }
        let order: [SlimItem.Verdict: Int] = [.act: 0, .ask: 1, .later: 1, .keep: 2]
        let general = Set(groups.values)
        func rank(_ item: SlimItem) -> Int { general.contains(item.group) ? order[item.verdict]! * 2 : 3 }
        return items.sorted { a, b in
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            if rank(a) == 3 && a.group != b.group { return a.group < b.group }
            return (a.bytes ?? 0) > (b.bytes ?? 0)
        }
    }

    static func day(_ date: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from: date)
    }

    static func scan(disk mode: Disk, previous: SlimReport? = SlimStore.report(), catalog: SlimCatalog? = SlimCatalog.load(), notes: SlimNotes = SlimNotes.load()) -> SlimReport? {
        guard let catalog else { return nil }
        let fresh = SlimReader.usage()
        let usage = fresh ?? previous?.usage.nilIfEmpty
        let before = SlimReader.processes(), started = Date()
        let installed = SlimReader.installed(), open = SlimReader.openApps()
        let wait = 1 - Date().timeIntervalSince(started)
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        let processes = SlimReader.processes(), span = Date().timeIntervalSince(started)
        let earlier = Dictionary(before.map { ($0.token, $0.cpuSeconds) }, uniquingKeysWith: { a, _ in a })
        let percent = Dictionary(processes.compactMap { p in earlier[p.token].map { (p.token, max(0, p.cpuSeconds - $0) / span * 100) } }, uniquingKeysWith: { a, _ in a })
        var running: [String: (memory: UInt64, cpu: Double)] = [:]
        for p in processes {
            guard let bundle = appBundle(p.path) else { continue }
            let old = running[bundle] ?? (0, 0)
            running[bundle] = (old.memory + p.memory, old.cpu + p.cpuSeconds)
        }
        var report = SlimReport(scannedAt: Date(), diskAt: mode == .all ? Date() : previous?.diskAt, usageAt: fresh != nil ? Date() : previous?.usageAt, usage: usage ?? [:])
        report.items = apps(installed, catalog: catalog, notes: notes, usage: usage, running: running, bytes: SlimReader.bundleBytes)
        report.items += projects(notes)
        report.items += memory(programs(processes, percent: percent), installed: installed, open: open, notes: notes, usage: usage)
        report.items += cpu(programs(processes, percent: percent, split: true), all: processes, installed: installed, open: open, notes: notes)
        report.items += self.disk(catalog, notes: notes, previous: previous?.items ?? [], mode: mode)
        let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityKey])
        report.diskFreeBytes = values?.volumeAvailableCapacity.map(Int64.init)   // what the panel's disk reading uses
        report.uptimeSeconds = ProcessInfo.processInfo.systemUptime
        report.appsBytes = installed.reduce(UInt64(0)) { $0 + (SlimReader.knownBytes($1.path) ?? 0) }
        return report
    }
}

private extension Dictionary { var nilIfEmpty: Self? { isEmpty ? nil : self } }

// MARK: - Acting on files and processes

struct SlimOutcome: Codable, Equatable {
    var id: String
    var ok: Bool
    var message: String
    var freed: UInt64 = 0
    /// Where it is now → where it was, for undo.
    var trashed: [String: String] = [:]
    var reopen: String?
}

enum SlimFiles {
    /// What may be deleted outright, whatever a data file says: caches and old program versions. Everything else goes to the Trash.
    static let clearable = [".cache/", ".npm/", "Library/Caches/", ".local/share/claude/versions"]
    static func mayClear(_ path: String, home: String = NSHomeDirectory()) -> Bool {
        let clean = (path as NSString).standardizingPath
        guard clean == path, !path.contains(".."), (path as NSString).resolvingSymlinksInPath == ((home as NSString).resolvingSymlinksInPath + path.dropFirst(home.count)),
              path.hasPrefix(home + "/") else { return false }
        let inside = String(path.dropFirst(home.count + 1))
        return clearable.contains { inside.hasPrefix($0) && inside.count > ($0.hasSuffix("/") ? $0.count : 0) }
    }
    /// What may be moved to the Trash: an installed app, or a folder at least two levels inside the home folder's caches or movies.
    static func mayTrash(_ item: SlimItem, _ path: String, home: String = NSHomeDirectory()) -> Bool {
        guard (path as NSString).standardizingPath == path, !path.contains("..") else { return false }
        if item.action == .uninstall { return path.hasSuffix(".app") && (path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/")) }
        return path.hasPrefix(home + "/Library/Caches/") || path.hasPrefix(home + "/.cache/")
    }

    /// A process working in, or started from, one of these folders.
    static func user(of paths: [String], processes: [SlimProcess], directory: (Int32) -> String? = { SlimReader.workingDirectory($0) }) -> String? {
        for p in processes {
            let places = [p.path, directory(p.pid)].compactMap { $0 }
            if places.contains(where: { place in paths.contains { place == $0 || place.hasPrefix($0 + "/") } }) { return (p.path as NSString).lastPathComponent + " (PID \(p.pid))" }
        }
        return nil
    }

    /// Apps the system installed belong to root and only move with a password, which Finder asks for.
    static func needsAdministrator(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) && access(path, W_OK) != 0 }

    static func trash(_ item: SlimItem) -> SlimOutcome {
        var done: [String: String] = [:]
        for path in item.paths {
            guard mayTrash(item, path) else { return SlimOutcome(id: item.id, ok: false, message: SlimText.pick("\(path) is outside what LiteGauge moves.", "\(path) 不在轻仪能动的范围里。"), trashed: done) }
            if needsAdministrator(path) {
                return SlimOutcome(id: item.id, ok: false, message: SlimText.pick("It belongs to the system; macOS wants your password. It is selected in Finder: drag it to the Trash there.", "它归系统所有，要输密码。已在访达里选中，拖到废纸篓就行。"), trashed: done)
            }
            var moved: NSURL?
            do { try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &moved) }
            catch {
                let denied = (error as NSError).code == NSFileWriteNoPermissionError && item.action == .uninstall
                return SlimOutcome(id: item.id, ok: false, message: denied ? SlimText.pick("macOS did not let LiteGauge change other apps. Turn LiteGauge on in System Settings → Privacy & Security → App Management.",
                    "系统没让轻仪动别的 App。到系统设置 → 隐私与安全性 → App 管理里打开 LiteGauge 再试。") : error.localizedDescription, trashed: done)
            }
            if let to = moved?.path { done[to] = path }
        }
        return SlimOutcome(id: item.id, ok: true, message: "", freed: item.bytes ?? 0, trashed: done)
    }

    static func restore(_ trashed: [String: String]) -> [String] {
        var failed: [String] = []
        for (from, to) in trashed {
            do { try FileManager.default.moveItem(atPath: from, toPath: to) } catch { failed.append((to as NSString).lastPathComponent + "：" + error.localizedDescription) }
        }
        return failed
    }

    /// Deletes what is inside, keeps the folder itself.
    static func clear(_ item: SlimItem) -> SlimOutcome {
        var failures = 0, first = ""
        for path in item.paths {
            guard mayClear(path) else { return SlimOutcome(id: item.id, ok: false, message: SlimText.pick("\(path) is outside what LiteGauge deletes.", "\(path) 不在轻仪能删的范围里。")) }
            for child in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] {
                do { try FileManager.default.removeItem(atPath: path + "/" + child) } catch { failures += 1; if first.isEmpty { first = error.localizedDescription } }
            }
        }
        return SlimOutcome(id: item.id, ok: failures == 0, message: failures == 0 ? "" : SlimText.pick("\(failures) left: \(first)", "有 \(failures) 项没删掉：\(first)"))
    }

    /// Old versions of a program kept side by side: plain files named by version. The newest `keep` and any running one stay.
    static func oldVersions(_ folder: String, keep: Int, running: Set<String>) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        var files: [(path: String, version: String)] = []
        for name in names where name.range(of: #"^\d+(\.\d+)+$"#, options: .regularExpression) != nil {
            let path = folder + "/" + name
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: path), attributes[.type] as? FileAttributeType == .typeRegular,
                  (attributes[.size] as? NSNumber)?.int64Value ?? 0 > 0 else { continue }
            files.append((path, name))
        }
        files.sort { $0.version.compare($1.version, options: .numeric) == .orderedDescending }
        return files.dropFirst(max(1, keep)).map(\.path).filter { !running.contains($0) }
    }
    static func clearVersions(_ item: SlimItem, processes: [SlimProcess]) -> SlimOutcome {
        let running = Set(processes.map(\.path))
        var failures = 0, count = 0
        for folder in item.paths {
            guard mayClear(folder) else { return SlimOutcome(id: item.id, ok: false, message: SlimText.pick("Outside what LiteGauge deletes.", "不在轻仪能删的范围里。")) }
            for path in oldVersions(folder, keep: item.keep ?? 2, running: running) {
                do { try FileManager.default.removeItem(atPath: path); count += 1 } catch { failures += 1 }
            }
        }
        return SlimOutcome(id: item.id, ok: failures == 0, message: SlimText.pick("\(count) old versions deleted", "删了 \(count) 个旧版本") + (failures > 0 ? SlimText.pick(", \(failures) left", "，\(failures) 个没删掉") : ""))
    }

    /// Runs the cache owner's own command (`uv cache clean`, `simctl erase`), found in the usual places; nil = not installed.
    static func run(_ command: [String], seconds: Double, environment extra: [String: String] = [:]) -> (code: Int32, text: String)? {
        guard let name = command.first else { return nil }
        let places = name.hasPrefix("/") ? [name] : ["/opt/homebrew/bin/", "/usr/local/bin/", NSHomeDirectory() + "/.local/bin/", "/usr/bin/"].map { $0 + name }
        guard let executable = places.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable); process.arguments = Array(command.dropFirst())
        process.environment = ProcessInfo.processInfo.environment.merging(extra) { $1 }
        process.standardOutput = pipe; process.standardError = pipe; process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return (1, error.localizedDescription) }
        let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: stop)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit(); stop.cancel()
        return (process.terminationStatus, String(decoding: data.suffix(600), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Ends one program after checking it is still the one that was listed. SIGTERM only.
    static func end(_ item: SlimItem) -> SlimOutcome {
        guard let pid = item.pid, let token = item.token, let now = NativeProcessReader.identity(pid)?.0, now.token == token else {
            return SlimOutcome(id: item.id, ok: true, message: SlimText.pick("It had already ended.", "它已经自己结束了。"))
        }
        guard now.userID == getuid(), kill(pid, SIGTERM) == 0 else { return SlimOutcome(id: item.id, ok: false, message: SlimText.pick("Not allowed to end it.", "没有权限结束它。")) }
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline { if NativeProcessReader.identity(pid)?.0.token != token { return SlimOutcome(id: item.id, ok: true, message: "", freed: item.memory ?? 0) }; usleep(100_000) }
        return SlimOutcome(id: item.id, ok: false, message: SlimText.pick("Asked to end, still running after 6 s.", "已经请它结束，6 秒后还在。"))
    }

    /// Everything that needs no AppKit. `closing` quits an app normally and says whether it is gone.
    static func perform(_ item: SlimItem, closing: (String) -> String?) -> SlimOutcome {
        let processes = SlimReader.processes()
        switch item.action {
        case .uninstall:
            if let path = item.paths.first, processes.contains(where: { $0.path.hasPrefix(path + "/") }), let id = item.bundleID, let problem = closing(id) {
                return SlimOutcome(id: item.id, ok: false, message: problem)
            }
            return trash(item)
        case .quit:
            guard let id = item.bundleID else { return SlimOutcome(id: item.id, ok: false, message: SlimText.pick("No app to quit.", "认不出是哪个应用。")) }
            if let problem = closing(id) { return SlimOutcome(id: item.id, ok: false, message: problem) }
            return SlimOutcome(id: item.id, ok: true, message: "", freed: item.memory ?? 0, reopen: id)
        case .end: return end(item)
        case .trash:
            if let who = user(of: item.paths, processes: processes) { return SlimOutcome(id: item.id, ok: false, message: SlimText.pick("In use by \(who).", "\(who) 正在用。")) }
            return trash(item)
        case .clear, .versions:
            if let id = item.bundleID, let app = SlimReader.installed().first(where: { $0.bundleID == id }), processes.contains(where: { $0.path.hasPrefix(app.path + "/") }) {
                return SlimOutcome(id: item.id, ok: false, message: SlimText.pick("Quit \(app.name) first.", "先退出 \(app.name)。"))
            }
            let before = item.paths.reduce(UInt64(0)) { $0 + (SlimReader.measureWide($1) ?? 0) }
            var outcome: SlimOutcome
            if item.action == .versions { outcome = clearVersions(item, processes: processes) }
            else if let tool = item.tool {
                guard let result = run(tool, seconds: 600, environment: ["UV_LOCK_TIMEOUT": "15"]) else { return SlimOutcome(id: item.id, ok: false, message: SlimText.pick("\(tool[0]) is not installed.", "没找到 \(tool[0]) 命令。")) }
                outcome = SlimOutcome(id: item.id, ok: result.code == 0, message: result.code == 0 ? "" : result.text)
            } else if let who = user(of: item.paths, processes: processes) { return SlimOutcome(id: item.id, ok: false, message: SlimText.pick("In use by \(who).", "\(who) 正在用。")) }
            else { outcome = clear(item) }
            let after = item.paths.reduce(UInt64(0)) { $0 + (SlimReader.measureWide($1) ?? 0) }
            outcome.freed = before > after ? before - after : 0
            return outcome
        case .simulators:
            if processes.contains(where: { ($0.path as NSString).lastPathComponent == "launchd_sim" }) {
                return SlimOutcome(id: item.id, ok: false, message: SlimText.pick("A simulator is running. Shut it down first.", "有模拟器正开着，等它关了再清。"))
            }
            guard let result = run(["/usr/bin/xcrun", "simctl", "erase", "all"], seconds: 900) else { return SlimOutcome(id: item.id, ok: false, message: "simctl") }
            let after = item.paths.reduce(UInt64(0)) { $0 + (SlimReader.measureWide($1) ?? 0) }
            return SlimOutcome(id: item.id, ok: result.code == 0, message: result.code == 0 ? "" : result.text, freed: (item.bytes ?? 0) > after ? (item.bytes ?? 0) - after : 0)
        case .record, .reveal, .none: return SlimOutcome(id: item.id, ok: true, message: "")
        }
    }
}
