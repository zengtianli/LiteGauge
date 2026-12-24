import AppKit

/// Settings brought from another Mac, in the shapes people really have them: the file「导出配置…」writes, a folder, a ZIP
/// from Finder (with its __MACOSX extras) or from Windows (GBK names), RAR, 7z, and loose material (the raw
/// care-policy.json, or a text list of bundle ids). The whole change is prepared and shown before anything is written;
/// it is then applied by the shared AppConfiguration, which backs up the previous settings.
/// Archives are read through the system's bsdtar into memory; no path from an archive is ever written to disk.
struct SettingsImport {
    static let maximumBytes = 4 * 1024 * 1024, maximumEntries = 2048
    private(set) var included: [String] = []
    private(set) var skipped: [String] = []
    private var backup: Data?
    private var protected: [String] = [], unprotected: [String] = []
    private var readBytes = 0, entries = 0

    private static func problem(_ en: String, _ zh: String) -> AppUpdateError { AppUpdateError(LifecycleText.pick(en, zh)) }

    init(urls: [URL]) throws { for url in urls { try collect(url) } }

    // MARK: Collecting

    private mutating func countEntry() throws {
        entries += 1
        guard entries <= Self.maximumEntries else { throw Self.problem("Select a smaller folder or archive.", "请选择较小的文件夹或压缩包。") }
    }

    /// System leftovers and paths that leave the folder are named as skipped, never read.
    private static func ordinary(_ name: String) -> Bool {
        let parts = name.replacingOccurrences(of: "\\", with: "/").split(separator: "/")
        return !name.hasPrefix("/") && !parts.isEmpty && !parts.contains {
            ($0 != "." && $0.hasPrefix(".")) || $0 == "__MACOSX" || ["thumbs.db", "desktop.ini"].contains($0.lowercased())
        }
    }
    private static func isMaterial(_ name: String) -> Bool { ["json", "txt", "csv"].contains((name as NSString).pathExtension.lowercased()) }

    private mutating func collect(_ url: URL) throws {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey]
        let info = try url.resourceValues(forKeys: keys)
        if info.isDirectory == true {
            guard let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { throw CocoaError(.fileReadNoPermission) }
            let base = url.resolvingSymlinksInPath().path
            for case let file as URL in files {
                try countEntry()
                let path = file.resolvingSymlinksInPath().path
                let entry = try file.resourceValues(forKeys: keys)
                let name = path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : file.lastPathComponent
                if entry.isSymbolicLink == true || !Self.ordinary(name) { skipped.append(name); files.skipDescendants(); continue }
                if entry.isRegularFile == true { try readFile(file, name: name) }
            }
            return
        }
        guard info.isRegularFile == true else { skipped.append(url.lastPathComponent); return }
        let kind = url.pathExtension.lowercased()
        guard ["zip", "rar", "7z"].contains(kind) else { try readFile(url, name: url.lastPathComponent); return }
        try collectArchive(url, zip: kind == "zip")
    }

    private mutating func collectArchive(_ url: URL, zip: Bool) throws {
        var options: [String] = []
        var listing = try Self.tar(["-tf", url.path], limit: 256 * 1024)
        if zip, String(data: listing, encoding: .utf8) == nil {
            options = ["--options", "zip:hdrcharset=GBK"]
            listing = try Self.tar(options + ["-tf", url.path], limit: 256 * 1024)
        }
        guard let text = String(data: listing, encoding: .utf8) else { throw Self.problem("Unreadable archive filenames.", "无法读取包内文件名。") }
        var seen = Set<String>()
        for name in text.split(separator: "\n").map(String.init) where !name.hasSuffix("/") {
            try countEntry()
            guard Self.ordinary(name), Self.isMaterial(name), seen.insert(name).inserted else { skipped.append(name); continue }
            // bsdtar reads the member as a shell-style pattern: quote the pattern characters.
            let pattern = name.reduce(into: "") { result, character in
                if "\\*?[]".contains(character) { result.append("\\") }
                result.append(character)
            }
            try consume(Self.tar(options + ["-xOf", url.path, "--", pattern], limit: Self.maximumBytes - readBytes), name: name)
        }
    }

    private static func tar(_ arguments: [String], limit: Int) throws -> Data {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar"); task.arguments = arguments
        // Without the last entry, bsdtar's system framework reads ~/.CFUserTextEncoding to learn the text encoding.
        task.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "en_US.UTF-8",
                            "__CF_USER_TEXT_ENCODING": "0x" + String(getuid(), radix: 16, uppercase: true) + ":0x8000100:0x0"]
        task.standardInput = FileHandle.nullDevice; task.standardOutput = pipe; task.standardError = FileHandle.nullDevice
        try task.run()
        defer { if task.isRunning { task.terminate() }; task.waitUntilExit() }
        var result = Data()
        while let bytes = try pipe.fileHandleForReading.read(upToCount: 65536), !bytes.isEmpty {
            guard result.count + bytes.count <= limit else { throw problem("Settings exceed the import limit.", "配置超过导入大小上限。") }
            result.append(bytes)
        }
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            throw problem("Could not read the archive. Check its format and password protection.", "无法读取压缩包，请检查格式或密码保护。")
        }
        return result
    }

    private mutating func readFile(_ url: URL, name: String) throws {
        guard Self.isMaterial(name) else { skipped.append(name); return }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        try consume(file.read(upToCount: Self.maximumBytes - readBytes + 1) ?? Data(), name: name)
    }

    // MARK: Recognizing

    private mutating func consume(_ data: Data, name: String) throws {
        readBytes += data.count
        guard readBytes <= Self.maximumBytes else { throw Self.problem("Settings exceed the import limit.", "配置超过导入大小上限。") }
        let accepted = (name as NSString).pathExtension.lowercased() == "json" ? try takeJSON(data, name: name) : takeList(data, name: name)
        if accepted { included.append(name) } else { skipped.append(name) }
    }

    private mutating func takeJSON(_ data: Data, name: String) throws -> Bool {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        if let product = object["product"] as? String {
            guard product == AppIdentity.bundleID else { return false }
            guard backup == nil else { throw Self.problem("Select one settings backup at a time.", "有两份完整配置，请只选一份。") }
            backup = data
            return true
        }
        let keep = object["protectedApps"], release = object["unprotectedBuiltins"]
        guard keep != nil || release != nil else { return false }
        for value in [keep, release].compactMap({ $0 }) { try ProductLifecycle.validate(value) }
        protected += keep as? [String] ?? []; unprotected += release as? [String] ?? []
        return true
    }

    private mutating func takeList(_ data: Data, name: String) -> Bool {
        guard let text = String(data: data, encoding: .utf8) else { return false }
        var found = false
        for (index, line) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let id = line.trimmingCharacters(in: .whitespaces)
            if id.isEmpty { continue }
            if AppProtection.validPattern(id) { protected.append(id); found = true } else { skipped.append("\(name) · \(index + 1)") }
        }
        return found
    }

    // MARK: Applying

    /// The file AppConfiguration imports. A complete backup replaces the list; loose material is added to the current one.
    func prepared(current: Data) throws -> Data {
        guard !included.isEmpty else { throw Self.problem("No LiteGauge settings were recognized.", "没有识别出轻仪的配置。") }
        guard backup == nil || (protected.isEmpty && unprotected.isEmpty) else {
            throw Self.problem("Select either a complete backup or loose lists, not both.", "完整配置和散装名单请分开导入。")
        }
        if let backup { return backup }
        guard var object = try JSONSerialization.jsonObject(with: current) as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
        var values = object["values"] as? [String: Any] ?? [:]
        for (key, added) in zip(ProductLifecycle.portableKeys, [protected, unprotected]) where !added.isEmpty {
            var list = values["file.0." + key] as? [String] ?? []
            for id in added where !list.contains(id) { list.append(id) }
            values["file.0." + key] = list
        }
        object["values"] = values
        return try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
    }

    /// What was recognized, what will happen to it and what is left out: the text of the confirmation.
    var summary: String {
        func names(_ list: [String]) -> String { list.prefix(8).joined(separator: "\n") + (list.count > 8 ? "\n… +\(list.count - 8)" : "") }
        let effect = backup != nil
            ? LifecycleText.pick("A complete backup: it replaces the protection list and shortcuts. The current settings are backed up first.",
                                 "认出一份完整配置：替换保护名单和快捷键，现有配置先备份。")
            : LifecycleText.pick("Adds \(Set(protected).count) app(s) to the protection list. The current list stays.",
                                 "把 \(Set(protected).count) 个应用加进保护名单，现有名单保留。")
        return effect + "\n\n" + LifecycleText.pick("Will import:", "会导入：") + "\n" + names(included)
            + (skipped.isEmpty ? "" : "\n\n" + LifecycleText.pick("Left out:", "不导入：") + "\n" + names(skipped))
    }
}

/// The settings row that takes those shapes: a button, and the whole block accepts files dropped on it.
final class SettingsImportGroup: NSView {
    private let configuration: AppConfiguration
    private let detail = AppLifecycleUI.detailLabel()
    /// Asks before importing; the offscreen self-test answers in its place.
    var decide: ((SettingsImport, @escaping (Bool) -> Void) -> Void)?
    var message: String { detail.stringValue }

    init(configuration: AppConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        detail.stringValue = LifecycleText.pick("Takes an exported file, a folder, ZIP, RAR, 7z or a text list of bundle ids. You can also drop it here.",
                                                "导出的配置文件、文件夹、ZIP、RAR、7z、逐行写 bundle id 的文本都行，也可以拖到这里。")
        let button = NSButton(title: LifecycleText.pick("Choose…", "选择…"), target: self, action: #selector(choose))
        let group = AppLifecycleUI.group(LifecycleText.pick("From another Mac", "从别的 Mac 带来"), rows: [
            AppLifecycleUI.row(LifecycleText.pick("Import a file, folder or archive", "导入文件、文件夹或压缩包"), detail: detail, accessory: button)])
        group.translatesAutoresizingMaskIntoConstraints = false
        addSubview(group)
        NSLayoutConstraint.activate([group.leadingAnchor.constraint(equalTo: leadingAnchor), group.trailingAnchor.constraint(equalTo: trailingAnchor),
                                     group.topAnchor.constraint(equalTo: topAnchor), group.bottomAnchor.constraint(equalTo: bottomAnchor)])
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { nil }

    @objc private func choose() {
        guard let window else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = true; panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: window) { [weak self] answer in if answer == .OK { self?.receive(panel.urls) } }
    }

    static func urls(_ pasteboard: NSPasteboard) -> [URL] {
        pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { Self.urls(sender.draggingPasteboard).isEmpty ? [] : .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { drop(sender.draggingPasteboard) }
    func drop(_ pasteboard: NSPasteboard) -> Bool {
        let urls = Self.urls(pasteboard)
        guard !urls.isEmpty else { return false }
        receive(urls)
        return true
    }

    private func receive(_ urls: [URL]) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try SettingsImport(urls: urls) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                do {
                    let plan = try result.get(), data = try plan.prepared(current: self.configuration.exportData())
                    self.ask(plan) { [weak self] confirmed in if confirmed { self?.apply(data) } }
                } catch { self.show(error) }
            }
        }
    }

    private func ask(_ plan: SettingsImport, _ answer: @escaping (Bool) -> Void) {
        if let decide { decide(plan, answer); return }
        guard let window else { return }
        let alert = NSAlert(); alert.messageText = LifecycleText.pick("Import into LiteGauge?", "导入到轻仪？"); alert.informativeText = plan.summary
        alert.addButton(withTitle: LifecycleText.pick("Import", "导入")); alert.addButton(withTitle: LifecycleText.pick("Cancel", "取消"))
        alert.beginSheetModal(for: window) { answer($0 == .alertFirstButtonReturn) }
    }

    private func apply(_ data: Data) {
        do {
            let unknown = try configuration.importData(data)
            detail.stringValue = LifecycleText.pick("Imported; the previous settings were backed up.", "已导入；原配置已备份。") + LifecycleText.skippedSettings(unknown)
        } catch { show(error) }
    }
    private func show(_ error: Error) {
        detail.stringValue = LifecycleText.pick("Import did not finish: ", "导入未完成：") + LifecycleText.display(error.localizedDescription)
    }
}

extension SettingsImport {
    /// `config import <path>` for every shape, with a `--dry-run` preview. nil leaves the call to the shared command
    /// (wrong arguments, a missing file, --help), which already answers those.
    static func command(_ arguments: [String], configuration: AppConfiguration, product: AppLifecycleCLI.Product) -> Int32? {
        guard arguments.starts(with: ["config", "import"]) else { return nil }
        let rest = arguments.dropFirst(2), paths = rest.filter { !$0.hasPrefix("-") }, flags = rest.filter { $0.hasPrefix("-") }
        let preview = flags.contains("--dry-run"), json = flags.contains("--json")
        guard paths.count == 1, let path = paths.first, flags.allSatisfy({ ["--json", "--dry-run", "--yes"].contains($0) }),
              preview != flags.contains("--yes") else { return nil }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        func emit(_ body: [String: Any]) {
            if let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
                product.out(String(decoding: data, as: UTF8.self))
            }
        }
        do {
            let plan = try SettingsImport(urls: [url]), data = try plan.prepared(current: configuration.exportData())
            let details: [String: Any] = ["path": url.path, "included": plan.included.sorted(), "skipped": plan.skipped.sorted()]
            if preview {
                if json { emit(details.merging(["ok": true, "command": "config import", "dry_run": true]) { $1 }) } else { product.out(plan.summary) }
                return 0
            }
            // The shared command does the backup, the import, the sync and the notification, from one prepared file.
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("litegauge-import-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: folder) }
            let file = folder.appendingPathComponent("settings.json")
            try data.write(to: file, options: .atomic)
            var delegate = product
            if json {
                delegate.out = { line in
                    guard let body = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { product.out(line); return }
                    emit(body.merging(details) { $1 })
                }
            }
            return AppLifecycleCLI.run(["config", "import", file.path, "--yes"] + (json ? ["--json"] : []), product: delegate)
        } catch {
            if json { emit(["ok": false, "command": "config import", "error": ["code": "import_rejected", "message": error.localizedDescription]]) }
            else { product.err(error.localizedDescription) }
            return 1
        }
    }

    /// Offscreen: a file dropped through a private pasteboard is recognized, cancelling writes nothing, confirming adds it.
    static func selfTest(directory: URL) -> [String: Bool] {
        let root = directory.appendingPathComponent("settings-import", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        defer { try? FileManager.default.removeItem(at: root) }
        // Only in an isolated run: AppConfiguration keeps its backups in APP_LIFECYCLE_SUPPORT_DIR then, never in the owner's folder.
        guard ProductLifecycle.isolatedRoot != nil else { return ["import.isolated": false] }
        let store = CareStore(directory: root.appendingPathComponent("policy", isDirectory: true))
        let list = root.appendingPathComponent("名单.txt")
        guard (try? FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil,
              (try? Data("com.example.Dropped\n不是包名\n".utf8).write(to: list)) != nil,
              (try? JSONEncoder().encode(CarePolicy(protectedApps: ["com.example.Kept"]))
                .write(to: store.directory.appendingPathComponent(ProductLifecycle.policyFile))) != nil else { return ["import.fixture": false] }
        let configuration = AppConfiguration(productID: AppIdentity.bundleID + ".import-probe", defaultsKeys: [],
            files: [AppConfigurationFile(url: store.directory.appendingPathComponent(ProductLifecycle.policyFile), keys: ProductLifecycle.portableKeys, validateValue: ProductLifecycle.validate)])
        let group = SettingsImportGroup(configuration: configuration)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents(); pasteboard.writeObjects([list as NSURL])
        func drop(_ answer: Bool) -> SettingsImport? {
            var plan: SettingsImport?
            group.decide = { plan = $0; $1(answer) }
            guard group.drop(pasteboard) else { return nil }
            let end = Date().addingTimeInterval(20)
            while plan == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            return plan
        }
        func kept() -> [String] { (try? store.policy())?.protectedApps ?? [] }
        var checks: [String: Bool] = [:]
        let cancelled = drop(false)
        checks["import.drop_names_what_it_found"] = cancelled?.included == ["名单.txt"] && cancelled?.skipped == ["名单.txt · 2"]
        checks["import.cancel_changes_nothing"] = kept() == ["com.example.Kept"]
        _ = drop(true)
        checks["import.confirm_adds_to_the_list"] = kept().sorted() == ["com.example.Dropped", "com.example.Kept"]
        checks["import.drop_target_registered"] = group.registeredDraggedTypes.contains(.fileURL)
        return checks
    }
}
