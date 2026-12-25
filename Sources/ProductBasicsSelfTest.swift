import AppKit
import CryptoKit
import Darwin
import Foundation
import Security

/// `--product-basics-self-test <dir>`: the four basics (settings, shortcuts, iCloud, updates) on this build's own code,
/// offscreen (.prohibited), with throwaway preference domains, policy folders, cloud folder and release channel. Writes
/// product-basics.raw.json with {schema_version, passed, checks: {"settings.interaction": true, …}} — the names are the
/// ones Chapter's product-basics.json requires. Pattern taken from IPSafer's ProductBasicsSelfTest (same shared layer).
enum ProductBasicsSelfTest {
    static func command(_ executable: URL, _ arguments: [String], environment: [String: String]? = nil, timeout: TimeInterval = 20) throws -> Data {
        let process = Process(), output = Pipe(), errors = Pipe()
        process.executableURL = executable; process.arguments = arguments; process.environment = environment
        process.standardOutput = output; process.standardError = errors
        try process.run()
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        if process.isRunning { process.terminate(); usleep(100_000); if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        process.waitUntilExit()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let error = errors.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0 else { throw AppUpdateError("隔离子进程失败：" + String(decoding: error + data, as: UTF8.self)) }
        return data
    }

    /// SHA-1 of the leaf certificate that signed `bundle` (what codesign --sign accepts); "-" when ad-hoc or unsigned.
    static func signingIdentity(of bundle: URL) -> String {
        var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let certificates = (info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certificates.first else { return "-" }
        return Insecure.SHA1.hash(data: SecCertificateCopyData(leaf) as Data).map { String(format: "%02X", $0) }.joined()
    }

    static func hex(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    /// An isolated copy of this app is upgraded through the shared installer: a deliberately failed verification rolls
    /// back, then the real replacement succeeds; configuration and the policy file stay byte-identical, and the new
    /// copy's own command reads the same shortcut settings back.
    static func upgradePreservesData(root: URL, configuration: AppConfiguration, policy: URL, suite: String) throws -> (Bool, [String: Any]) {
        let manager = FileManager.default
        let installed = root.appendingPathComponent("installed/LiteGauge.app"), source = root.appendingPathComponent("source/LiteGauge.app")
        for url in [installed, source] { try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true) }
        try manager.copyItem(at: Bundle.main.bundleURL, to: installed)
        try manager.copyItem(at: Bundle.main.bundleURL, to: source)
        let infoPath = source.appendingPathComponent("Contents/Info.plist")
        var info = try PropertyListSerialization.propertyList(from: Data(contentsOf: infoPath), format: nil) as! [String: Any]
        let oldBuild = info["CFBundleVersion"] as? String ?? "1", newBuild = String((Int(oldBuild) ?? 1) + 1)
        let identifier = info["CFBundleIdentifier"] as! String, version = info["CFBundleShortVersionString"] as! String
        info["CFBundleVersion"] = newBuild
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: infoPath)
        let identity = ProcessInfo.processInfo.environment["APP_PRODUCT_BASICS_SIGN_IDENTITY"] ?? signingIdentity(of: Bundle.main.bundleURL)
        _ = try command(URL(fileURLWithPath: "/usr/bin/codesign"), ["--force", "--sign", identity, source.path])
        let archive = root.appendingPathComponent("LiteGauge.zip")
        _ = try command(URL(fileURLWithPath: "/usr/bin/ditto"), ["-c", "-k", "--sequesterRsrc", "--keepParent", source.path, archive.path])
        let package = try Data(contentsOf: archive)
        let release = AppRelease(version: version, build: newBuild, downloadURL: archive, releaseURL: nil, sha256: hex(package),
                                 size: Int64(package.count), bundleID: identifier)
        let preferences = try configuration.exportData(), policyBytes = try Data(contentsOf: policy)
        let oldSupport = getenv("APP_LIFECYCLE_SUPPORT_DIR").map { String(cString: $0) }
        setenv("APP_LIFECYCLE_SUPPORT_DIR", root.path, 1); setenv("APP_LIFECYCLE_NO_RELAUNCH", "1", 1)
        defer { if let oldSupport { setenv("APP_LIFECYCLE_SUPPORT_DIR", oldSupport, 1) }; unsetenv("APP_LIFECYCLE_NO_RELAUNCH") }
        func prepare() throws -> AppUpgradeInstaller.Prepared {
            var outcome: Result<AppUpgradeInstaller.Prepared, Error>?
            AppUpgradeInstaller.prepare(release: release, currentBundle: installed, stagingRoot: root) { outcome = $0 }
            let deadline = Date().addingTimeInterval(30)
            while outcome == nil && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
            guard let outcome else { throw AppUpdateError("隔离升级准备超时") }
            return try outcome.get()
        }
        func wait(_ process: Process) throws -> Int32 {
            let deadline = Date().addingTimeInterval(20)
            while process.isRunning && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
            guard !process.isRunning else { process.terminate(); throw AppUpdateError("隔离替换超时") }
            process.waitUntilExit(); return process.terminationStatus
        }
        func build() throws -> String {
            let value = try PropertyListSerialization.propertyList(from: Data(contentsOf: installed.appendingPathComponent("Contents/Info.plist")), format: nil) as! [String: Any]
            return value["CFBundleVersion"] as? String ?? ""
        }
        let failTool = root.appendingPathComponent("reject-verification.sh")
        try Data("#!/bin/sh\nexit 1\n".utf8).write(to: failTool)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: failTool.path)
        let rejected = try AppUpgradeInstaller.launchReplacement(prepare(), currentBundle: installed, pid: 0, relaunch: false,
                                                                 verificationTool: failTool, expectedContentHash: "deliberate-isolated-verification-failure")
        let rejectedStatus = try wait(rejected.process)
        let rollbackBuild = try build(), rollbackPrefs = try configuration.exportData(), rollbackPolicy = try Data(contentsOf: policy)
        let rolledBack = rejectedStatus != 0 && rollbackBuild == oldBuild && rollbackPrefs == preferences && rollbackPolicy == policyBytes
        let applied = try AppUpgradeInstaller.launchReplacement(prepare(), currentBundle: installed, pid: 0, relaunch: false)
        let appliedStatus = try wait(applied.process)
        _ = try command(URL(fileURLWithPath: "/usr/bin/codesign"), ["--verify", "--deep", "--strict", installed.path])
        var environment = ProcessInfo.processInfo.environment
        environment["LITEGAUGE_PREFERENCES_SUITE"] = suite
        let readback = try JSONSerialization.jsonObject(with: command(installed.appendingPathComponent("Contents/MacOS/LiteGauge"),
                                                                      ["shortcuts", "status", "--json"], environment: environment)) as? [String: Any] ?? [:]
        let fresh = readback["build"] as? String == newBuild && readback["enabled"] as? Bool == false
        let after = try configuration.exportData(), appliedBuild = try build(), afterPolicy = try Data(contentsOf: policy)
        let passed = rolledBack && appliedStatus == 0 && appliedBuild == newBuild && after == preferences
            && afterPolicy == policyBytes && !applied.reopens && fresh
        return (passed, ["old_build": oldBuild, "new_build": newBuild, "rollback_exit": rejectedStatus, "replacement_exit": appliedStatus,
                         "configuration_sha256_before": hex(preferences), "configuration_sha256_after": hex(after),
                         "policy_preserved": (try? Data(contentsOf: policy)) == policyBytes, "new_copy_readback": readback])
    }

    static func run(outDir: URL) -> Int32 {
        NSApp.setActivationPolicy(.prohibited)
        let root = outDir.appendingPathComponent("product-basics-\(UUID().uuidString)")
        var checks: [String: Bool] = [:]
        var facts: [String: Any] = [:]
        let suiteA = ProductLifecycle.isolatedSuitePrefix + "basics-a-" + UUID().uuidString
        let suiteB = ProductLifecycle.isolatedSuitePrefix + "basics-b-" + UUID().uuidString
        defer { for suite in [suiteA, suiteB] { UserDefaults.standard.removePersistentDomain(forName: suite) } }
        do {
            let cloud = root.appendingPathComponent("cloud")
            try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
            setenv("APP_LIFECYCLE_SUPPORT_DIR", root.appendingPathComponent("a").path, 1)
            setenv("APP_LIFECYCLE_CLOUD_DIR", cloud.path, 1)
            let prefsA = UserDefaults(suiteName: suiteA)!, prefsB = UserDefaults(suiteName: suiteB)!
            let storeA = CareStore(directory: root.appendingPathComponent("home/Library/Application Support/LiteGauge"))
            let storeB = CareStore(directory: root.appendingPathComponent("b-policy"))
            // A second Mac where LiteGauge has run once: a full policy file of its own, with no protection list added yet.
            try storeB.setDockIcon(true)
            func configuration(_ store: CareStore, _ prefs: UserDefaults) -> AppConfiguration {
                AppConfiguration(productID: "test.litegauge.basics", defaultsKeys: RefreshShortcut.keys,
                                 files: [AppConfigurationFile(url: store.directory.appendingPathComponent(ProductLifecycle.policyFile),
                                                              keys: ProductLifecycle.portableKeys, validateValue: ProductLifecycle.validate)],
                                 defaults: prefs, validateDefault: RefreshShortcut.validate)
            }
            try storeA.changeProtection { try $0.add("com.example.basics") }
            let a = configuration(storeA, prefsA)

            // Settings: the real settings controls write the policy and the shortcut preferences; a separate process
            // of this build reads them back; a broken import is refused and leaves everything as it was.
            let settings = CareSettings(store: storeA, totalBytes: 16 << 30, usedBytes: { 8 << 30 })
            _ = settings.groups()
            settings.setDockForTest(false)
            var calls = 0
            RefreshShortcut.perform = { calls += 1 }
            let shortcut = RefreshShortcut.make(defaults: prefsA)
            let row = ShortcutSettings(shortcut: shortcut)
            _ = row.group()
            row.choice.selectItem(at: 1); _ = NSApp.sendAction(row.choice.action!, to: row.choice.target, from: row.choice)
            checks["settings.interaction"] = (try? storeA.policy())?.showsDockIcon == false && shortcut.binding.modifiers == [.command, .shift]
            var environment = ProcessInfo.processInfo.environment
            environment["CFFIXED_USER_HOME"] = root.appendingPathComponent("home").path; environment["HOME"] = environment["CFFIXED_USER_HOME"]
            environment["LITEGAUGE_PREFERENCES_SUITE"] = suiteA
            let exe = Bundle.main.executableURL!
            let menubar = try JSONSerialization.jsonObject(with: command(exe, ["menubar", "status", "--json"], environment: environment)) as? [String: Any] ?? [:]
            let shortcuts = try JSONSerialization.jsonObject(with: command(exe, ["shortcuts", "status", "--json"], environment: environment)) as? [String: Any] ?? [:]
            checks["settings.persisted_readback"] = menubar["dock"] as? Bool == false && shortcuts["combo"] as? String == "⇧⌘R"
            facts["settings_readback"] = ["menubar": menubar, "shortcuts": shortcuts]
            let preserved = try a.exportData()
            var refused = false
            do { try a.importData(Data("{broken".utf8)) } catch { refused = true }
            let afterRefused = try a.exportData()
            checks["settings.error_preserves_data"] = refused && afterRefused == preserved
            settings.setDockForTest(true)

            // Shortcuts: the real application menu item, switched off and back on, conflicts and reserved keys refused.
            NSApp.mainMenu = NSMenu()
            row.choice.selectItem(at: 0); _ = NSApp.sendAction(row.choice.action!, to: row.choice.target, from: row.choice)
            shortcut.installMenu()
            if let item = shortcut.menuItem { _ = NSApp.sendAction(item.action!, to: item.target, from: item) }
            checks["shortcuts.action_path"] = calls == 1 && shortcut.menuItem?.keyEquivalent == "r" && shortcut.menuItem?.keyEquivalentModifierMask == .command
            row.toggle.state = .off; _ = NSApp.sendAction(row.toggle.action!, to: row.toggle.target, from: row.toggle)
            let disabled = shortcut.menuItem?.keyEquivalent == "" && !shortcut.enabled
            row.toggle.state = .on; _ = NSApp.sendAction(row.toggle.action!, to: row.toggle.target, from: row.toggle)
            shortcut.performAction()
            checks["shortcuts.disable_restore"] = disabled && calls == 2 && shortcut.menuItem?.keyEquivalent == "r"
            let competing = NSMenuItem(title: "占用", action: nil, keyEquivalent: "j"); competing.keyEquivalentModifierMask = .command
            let holder = NSMenuItem(title: "", action: nil, keyEquivalent: ""); holder.submenu = NSMenu(); holder.submenu?.addItem(competing)
            NSApp.mainMenu?.addItem(holder)
            var collision = false, reserved = false
            do { try shortcut.setBinding(.init(key: "j", modifiers: .command)) } catch { collision = true }
            do { try shortcut.setBinding(.init(key: "q", modifiers: .command)) } catch { reserved = true }
            checks["shortcuts.conflict_or_reserved_keys"] = collision && reserved && shortcut.binding.key == "r" && shortcut.binding.modifiers == .command
            NSApp.mainMenu?.removeItem(holder)

            // iCloud: the shared configuration engine between two isolated preference domains and policy folders through
            // a local "cloud" folder; unavailable cloud keeps local settings; a corrupt cloud copy is refused; turning
            // sync off keeps the data.
            func sync(_ configuration: AppConfiguration) -> Bool {
                var done = false, success = false
                configuration.reconcile { error in success = error == nil; done = true }
                let until = Date().addingTimeInterval(8)
                while !done && Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
                return done && success
            }
            prefsA.set(true, forKey: "appLifecycle.configuration.enabled")
            let pushed = sync(a)
            setenv("APP_LIFECYCLE_SUPPORT_DIR", root.appendingPathComponent("b").path, 1)
            let b = configuration(storeB, prefsB)
            prefsB.set(true, forKey: "appLifecycle.configuration.enabled")
            let pulled = sync(b) && (try? storeB.policy())?.protectedApps?.contains("com.example.basics") == true
            shortcut.setEnabled(false)
            let repushed = sync(a), repulled = sync(b)
            checks["icloud.push_pull"] = pushed && pulled && repushed && repulled && prefsB.object(forKey: RefreshShortcut.keys[0]) as? Bool == false
            facts["icloud_push_pull"] = ["pushed": pushed, "pulled": pulled, "repushed": repushed, "repulled": repulled,
                                         "b_enabled_pref": prefsB.object(forKey: RefreshShortcut.keys[0]) ?? NSNull(),
                                         "b_protected": (try? storeB.policy())?.protectedApps ?? []]
            let snapshot = try a.exportData()
            unsetenv("APP_LIFECYCLE_CLOUD_DIR")
            let unavailable = !sync(a), afterUnavailable = try a.exportData()
            checks["icloud.unavailable_local_fallback"] = unavailable && afterUnavailable == snapshot
            setenv("APP_LIFECYCLE_CLOUD_DIR", cloud.path, 1)
            let cloudFile = cloud.appendingPathComponent("test.litegauge.basics.json")
            let validCloud = try Data(contentsOf: cloudFile)
            try Data("{broken".utf8).write(to: cloudFile)
            let corruptFailed = !sync(a), afterCorrupt = try a.exportData()
            let corruptRefused = corruptFailed && afterCorrupt == snapshot
            try validCloud.write(to: cloudFile)
            checks["icloud.conflict_or_corrupt_recovery"] = corruptRefused && sync(a)
            let beforeDisable = try a.exportData()
            a.setEnabled(false)
            let afterDisable = try a.exportData()
            checks["icloud.disable_preserves_data"] = !a.enabled && afterDisable == beforeDisable

            // Updates: the real private-channel checker against an isolated channel folder; a broken release record
            // fails and the next good one recovers; update options persist; an isolated upgrade keeps all settings.
            let updateID = "test.litegauge.updates." + UUID().uuidString
            let directory = try AppUpdateChecker.privateDirectory(bundleID: updateID, channel: ProductReleaseChannel.name)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let payload = Data("isolated package placeholder: the checker does not install it".utf8)
            try payload.write(to: directory.appendingPathComponent("Probe.zip"))
            let manifest: [String: Any] = ["version": "2.0", "build": "2", "bundle_id": updateID, "channel": ProductReleaseChannel.name,
                                           "filename": "Probe.zip", "sha256": hex(payload)]
            let feed = directory.appendingPathComponent("release.json")
            try JSONSerialization.data(withJSONObject: manifest).write(to: feed)
            func update() -> Result<AppRelease, Error>? {
                var answer: Result<AppRelease, Error>?
                AppUpdateChecker.check(source: .privateCloud(channel: ProductReleaseChannel.name), bundleID: updateID, version: "1.0", build: "1") { answer = $0 }
                let until = Date().addingTimeInterval(8)
                while answer == nil && Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
                return answer
            }
            if case .success(let release)? = update() {
                checks["updates.check_result"] = release.isNewer(than: "1.0", build: "1") && release.downloadURL?.lastPathComponent == "Probe.zip"
            } else { checks["updates.check_result"] = false }
            try Data("{broken".utf8).write(to: feed)
            var failed = false, recovered = false
            if case .failure? = update() { failed = true }
            try JSONSerialization.data(withJSONObject: manifest).write(to: feed)
            if case .success? = update() { recovered = true }
            checks["updates.failure_recovery"] = failed && recovered
            var options = AppUpdatePreferences.options(updateID); options.intervalHours = 12
            try AppUpdatePreferences.save(options, updateID)
            checks["updates.options_or_store_entry"] = AppUpdatePreferences.options(updateID).intervalHours == 12
                && AppUpdatePreferences.describe(ProductLifecycle.updateSource).hasSuffix(ProductReleaseChannel.name)
            do {
                let (preservedUpgrade, proof) = try upgradePreservesData(root: root.appendingPathComponent("upgrade"), configuration: a,
                    policy: storeA.directory.appendingPathComponent(ProductLifecycle.policyFile), suite: suiteA)
                checks["updates.data_preservation"] = preservedUpgrade; facts["upgrade"] = proof
            } catch { checks["updates.data_preservation"] = false; facts["upgrade_error"] = error.localizedDescription }
        } catch {
            facts["error"] = error.localizedDescription
        }
        // Only .regular shows in the Dock. The bundle is an LSUIElement: on a busy machine its late check-in with the system puts
        // .prohibited back to .accessory during the run (2026-12-25), which is still no Dock icon and no window.
        checks["ui.hidden_no_dock"] = NSApp.activationPolicy() != .regular && NSApp.windows.allSatisfy { !$0.isVisible }
        facts["ui_state"] = ["activation_policy": NSApp.activationPolicy().rawValue,
                             "visible_windows": NSApp.windows.filter(\.isVisible).map { "\(type(of: $0)) \($0.title)" }]
        let passed = checks.count >= 15 && checks.values.allSatisfy { $0 }
        var record: [String: Any] = ["schema_version": 1, "passed": passed, "checks": checks,
            "coverage": ["settings": "real settings controls (CareSettings, ShortcutSettings) on an isolated policy folder and preference domain, read back by a separate process of this build",
                         "shortcuts": "the shared AppShortcuts application menu item; off/on from the settings switch; conflict and reserved keys refused; no global hotkey",
                         "icloud": "the shared configuration engine between two isolated domains through a local cloud folder; Apple's cross-device transport not exercised",
                         "updates": "the shared private-channel checker on an isolated channel; shared installer upgrading an isolated copy of this app with a forced rollback first; nothing published, /Applications untouched"]]
        facts.forEach { record[$0.key] = $0.value }
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .prettyPrinted]) {
            try? data.write(to: outDir.appendingPathComponent("product-basics.raw.json"), options: .atomic)
            print(String(decoding: data, as: UTF8.self))
        }
        try? FileManager.default.removeItem(at: root)
        return passed ? 0 : 1
    }
}
