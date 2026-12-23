import Foundation
import Darwin

// 0.5.1: a reclaim closes every running app except the protected ones (0.5.0 only closed apps the user had listed).
// This file is the pure part: the protection rules, finding the apps that host a running claude / codex command,
// and choosing targets. Foundation only, so the core tests compile it. Quitting itself is in ResourceCareRuntime.

struct ProtectionRule: Encodable, Equatable {
    /// An exact bundle id, a prefix written as "org.pqrs.*", or "name:yabai" for a tool without a bundle.
    let pattern: String
    let category: String
    /// builtin · user
    let source: String
    /// A locked rule cannot be removed with `care protect remove`.
    let locked: Bool
    /// A removable built-in rule the user took off the list (`care protect reset` brings it back).
    var removed = false
}

struct AppProtection: Equatable {
    static let builtins: [ProtectionRule] = {
        func rules(_ category: String, locked: Bool, _ patterns: [String]) -> [ProtectionRule] {
            patterns.map { ProtectionRule(pattern: $0, category: category, source: "builtin", locked: locked) }
        }
        return rules(String(localized: "终端"), locked: true, ["com.mitchellh.ghostty", "com.googlecode.iterm2", "com.apple.Terminal", "dev.warp.Warp-Stable",
                                          "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm"])
            + rules(String(localized: "Claude 与 Codex"), locked: true, ["com.anthropic.*", "com.openai.codex"])
            + rules(String(localized: "轻仪自身"), locked: true, [AppIdentity.bundleID])
            + rules(String(localized: "Claude / Codex 的网络通道"), locked: true, ["com.liguangming.Shadowrocket"])
            + rules(String(localized: "键盘与窗口"), locked: true, ["org.pqrs.*", "name:yabai", "name:skhd"])
            + rules(String(localized: "安全客户端"), locked: false, ["com.sangfor.*", "com.infogo.*"])
    }()
    /// Shown by `care protect list` next to the rules; these are decided from the app's location, not from a pattern.
    static let structural = ["系统界面进程（Finder、Dock、loginwindow、控制中心、通知中心、Spotlight、Siri 等，位于 /System/Library/ 之下）：永不处理",
                             String(localized: "输入法（位于 Input Methods 目录或 bundle id 含 inputmethod）：永不处理"),
                             String(localized: "正在运行的 claude / codex 命令所在的应用（沿父进程链向上找到的终端或编辑器），以及由它们启动的应用：运行期间保护")]

    var userAdded: [String] = []
    var removedBuiltins: [String] = []

    /// Bundle ids compare without case. A trailing ".*" matches the prefix itself and anything below it.
    static func matches(_ pattern: String, bundleID: String) -> Bool {
        let p = pattern.lowercased(), id = bundleID.lowercased()
        guard p.hasSuffix(".*") else { return p == id }
        let base = String(p.dropLast(2))
        return id == base || id.hasPrefix(base + ".")
    }

    static func matches(_ rule: ProtectionRule, bundleID: String?, executableName: String?) -> Bool {
        if rule.pattern.hasPrefix("name:") { return executableName.map { $0 == String(rule.pattern.dropFirst(5)) } == true }
        return bundleID.map { matches(rule.pattern, bundleID: $0) } == true
    }

    /// Built-in rules (removed ones flagged) followed by the user's.
    var rules: [ProtectionRule] {
        Self.builtins.map { rule in
            var rule = rule
            rule.removed = !rule.locked && removedBuiltins.contains { $0.lowercased() == rule.pattern.lowercased() }
            return rule
        } + userAdded.map { ProtectionRule(pattern: $0, category: String(localized: "用户添加"), source: "user", locked: false) }
    }

    /// The settings window's line about the removable built-ins: names only those still protected.
    var defaultKeptText: String {
        let removed = rules.filter(\.removed).map(\.pattern)
        let aTrust = !removed.contains("com.sangfor.*"), asm = !removed.contains("com.infogo.*")
        if aTrust && asm { return String(localized: "aTrust、ASM 默认保留。") }
        if aTrust { return String(localized: "aTrust 默认保留。") }
        return asm ? String(localized: "ASM 默认保留。") : ""
    }

    /// The rule in force for this app, if any.
    func rule(bundleID: String?, executableName: String? = nil) -> ProtectionRule? {
        rules.first { !$0.removed && Self.matches($0, bundleID: bundleID, executableName: executableName) }
    }

    /// Terminals, Claude, Codex, LiteGauge, the network channel and keyboard tools: no stored policy can unprotect them.
    static func locked(bundleID: String) -> Bool {
        builtins.contains { $0.locked && matches($0, bundleID: bundleID, executableName: nil) }
    }

    /// A bundle id, optionally ending in ".*" for everything below a prefix.
    static func validPattern(_ text: String) -> Bool {
        let base = text.hasSuffix(".*") ? String(text.dropLast(2)) : text
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        let parts = base.split(separator: ".", omittingEmptySubsequences: false)
        return base.count <= 155 && parts.count >= 2 && parts.allSatisfy { !$0.isEmpty } && base.unicodeScalars.allSatisfy(allowed.contains)
    }

    /// The user's own rules that keep these apps, exact ids and prefixes ("com.example.*") alike: what has to go for them
    /// to be unprotected. An id none of them covers stays as it is, so `remove` can say why it cannot come off.
    func userRules(for bundleIDs: [String]) -> [String] {
        let own = userAdded.filter { rule in bundleIDs.contains { Self.matches(rule, bundleID: $0) } }
        return own + bundleIDs.filter { id in !own.contains { Self.matches($0, bundleID: id) } }
    }

    enum Change: Equatable { case added, restoredBuiltin, alreadyProtected(String), removed, removedBuiltin(String) }

    mutating func add(_ pattern: String) throws -> Change {
        guard Self.validPattern(pattern) else { throw ReclaimError(message: String(localized: "不是有效的 bundle id：\(pattern)（形如 com.example.App，或 com.example.* 表示该前缀下全部）。")) }
        if let index = removedBuiltins.firstIndex(where: { removed in
            removed.lowercased() == pattern.lowercased() || Self.matches(removed, bundleID: pattern)
        }) {
            removedBuiltins.remove(at: index); return .restoredBuiltin
        }
        if let existing = rule(bundleID: pattern) ?? rules.first(where: { !$0.removed && $0.pattern.lowercased() == pattern.lowercased() }) {
            return .alreadyProtected(existing.source == "user" ? String(localized: "用户添加") : String(localized: "内置：\(existing.category)"))
        }
        userAdded.append(pattern); return .added
    }

    mutating func remove(_ pattern: String) throws -> Change {
        if let index = userAdded.firstIndex(where: { $0.lowercased() == pattern.lowercased() }) { userAdded.remove(at: index); return .removed }
        if let covering = self.rule(bundleID: pattern), covering.source == "user" {
            throw ReclaimError(message: String(localized: "\(pattern) 由你加的规则 \(covering.pattern) 保护；移出要移除这条规则，该前缀下的应用都不再受它保护：litegauge care protect remove \(covering.pattern)"))
        }
        guard let builtin = Self.builtins.first(where: { $0.pattern.lowercased() == pattern.lowercased() || Self.matches($0, bundleID: pattern, executableName: nil) }) else {
            throw ReclaimError(message: String(localized: "\(pattern) 不在保护名单里。"))
        }
        guard !builtin.locked else { throw ReclaimError(message: String(localized: "\(builtin.pattern)（内置：\(builtin.category)）不能移出保护名单。")) }
        if !removedBuiltins.contains(where: { $0.lowercased() == builtin.pattern.lowercased() }) { removedBuiltins.append(builtin.pattern) }
        return .removedBuiltin(builtin.pattern)
    }
}

/// One process for the ancestry check. Arguments are only read for processes outside an app bundle.
struct ProcessNode: Equatable {
    let pid: Int32
    let parentPID: Int32
    let executablePath: String
    var arguments: [String] = []
}

enum AgentProcesses {
    /// A claude or codex command, however it was installed: the native binary (`~/.local/share/claude/versions/2.1.x`,
    /// `~/.codex/.../bin/codex`), a wrapper named claude / codex, or a runtime started with a claude / codex script.
    /// Deliberately broad: a false match only protects one more app.
    static func isAgent(_ node: ProcessNode) -> Bool {
        func hit(_ text: String) -> Bool {
            let lower = text.lowercased()
            return lower.contains("claude") || lower.contains("codex")
        }
        return hit(node.executablePath) || node.arguments.prefix(3).contains(where: hit)
    }

    /// Outer .app bundles that must stay open while agents run: the bundle of each agent process, of every ancestor
    /// (the terminal, or an editor whose built-in terminal runs it), and of every process started beneath an agent.
    static func protectedBundles(_ nodes: [ProcessNode]) -> Set<String> {
        let byPID = Dictionary(nodes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        var bundles = Set<String>()
        for node in nodes {
            var chain = [node], seen: Set<Int32> = [node.pid], current = node
            while let parent = byPID[current.parentPID], parent.pid > 1, seen.insert(parent.pid).inserted, chain.count < 64 {
                chain.append(parent); current = parent
            }
            // chain[0] is the process, the rest its ancestors.
            if isAgent(node) { chain.compactMap { ResourceDiagnostics.outerBundle($0.executablePath) }.forEach { bundles.insert($0) } }
            else if chain.dropFirst().contains(where: isAgent), let bundle = ResourceDiagnostics.outerBundle(node.executablePath) { bundles.insert(bundle) }
        }
        return bundles
    }

    /// argv of a process this user may inspect (KERN_PROCARGS2); empty when unreadable.
    static func arguments(_ pid: Int32, limit: Int = 3) -> [String] {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        let argc = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 }     // the executable path
        while index < size, buffer[index] == 0 { index += 1 }     // padding
        var result: [String] = []
        while index < size, result.count < min(argc, limit) {
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            result.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return result
    }

    /// pid → parent pid for every process (kern.proc.all). libproc cannot read processes of other owners, and the
    /// chain from a shell to its terminal passes through root-owned `login`, so the links come from here.
    static func parents() -> [Int32: Int32] {
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return [:] }
        let capacity = size / MemoryLayout<kinfo_proc>.stride + 64
        var rows = [kinfo_proc](repeating: kinfo_proc(), count: capacity)
        size = capacity * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 3, &rows, &size, nil, 0) == 0 else { return [:] }
        var table: [Int32: Int32] = [:]
        for row in rows.prefix(size / MemoryLayout<kinfo_proc>.stride) where row.kp_proc.p_pid > 0 { table[row.kp_proc.p_pid] = row.kp_eproc.e_ppid }
        return table
    }

    /// Every process as a node: path and arguments where readable, and a bare link (empty path) for the rest so
    /// an unreadable ancestor does not cut the chain.
    static func nodes(_ observations: [ProcessObservation], parents: [Int32: Int32] = parents()) -> [ProcessNode] {
        var known = Set<Int32>()
        var result = observations.map { row -> ProcessNode in
            let path = row.identity.executablePath
            known.insert(row.identity.pid)
            // A process inside an app bundle is matched by its path; anything else may be a runtime running a script.
            let arguments = ResourceDiagnostics.outerBundle(path) == nil ? Self.arguments(row.identity.pid) : []
            return ProcessNode(pid: row.identity.pid, parentPID: parents[row.identity.pid] ?? row.parentPID, executablePath: path, arguments: arguments)
        }
        for (pid, parent) in parents where !known.contains(pid) { result.append(ProcessNode(pid: pid, parentPID: parent, executablePath: "")) }
        return result
    }
}

/// A running application as AppKit reports it, reduced to what the choice needs.
struct AppCandidate: Equatable {
    let pid: Int32
    let bundleID: String?
    let name: String
    let bundlePath: String?
    /// regular · accessory · prohibited
    let activation: String
    let userID: UInt32
    var executableName: String? = nil
    var launchedAt: Date? = nil
    /// Last time the resident App saw it frontmost (activated or deactivated); nil if never since the App started.
    var lastForegroundAt: Date? = nil
    var frontmost = false
    var footprintBytes: UInt64? = nil
    /// Native identity (pid and start time), compared again right before the quit request.
    var token: String? = nil
}

struct AppDecision: Codable, Equatable {
    let pid: Int32
    let name: String
    let bundleID: String
    let footprintBytes: UInt64?
    /// target · protected · retained
    let role: String
    /// builtin · user · agent · system · input · self (protected) · frontmost · recent · unknown_activity (retained) · all · only (target)
    let reason: String
    let detail: String
    /// candidate (preview) · closed · pending_save · interrupted (asked to quit, the wait was cut short) · refused · identity_changed · not_attempted
    var result: String? = nil
    var token: String? = nil

    private enum Keys: String, CodingKey { case pid, name, bundleID, footprintBytes, role, reason, detail, result, token }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(pid, forKey: .pid); try c.encode(name, forKey: .name); try c.encode(bundleID, forKey: .bundleID)
        try c.encode(footprintBytes, forKey: .footprintBytes); try c.encode(role, forKey: .role)
        try c.encode(reason, forKey: .reason); try c.encode(detail, forKey: .detail); try c.encode(result, forKey: .result)
    }
}

struct AppClosurePlan: Equatable {
    var targets: [AppDecision] = []
    var protected: [AppDecision] = []
    /// Automatic runs only: not protected, but frontmost or used within the idle window.
    var retained: [AppDecision] = []
    /// `--only` ids that are protected: the whole command is refused.
    var refusedOnly: [String] = []
    /// `--only` ids that are not running.
    var missingOnly: [String] = []
    var targetBytes: UInt64 { targets.compactMap(\.footprintBytes).reduce(0, +) }
}

enum AppClosurePlanner {
    static let defaultIdleMinutes: Double = 10
    static let idleRange: ClosedRange<Double> = 0...1440
    /// System interface apps that live outside /System/Library/ and must still never be closed.
    static let systemIDs: Set<String> = ["com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver",
        "com.apple.controlcenter", "com.apple.notificationcenterui", "com.apple.spotlight", "com.apple.siri", "com.apple.campo",
        "com.apple.windowmanager", "com.apple.menubaragent", "com.apple.textinputmenuagent", "com.apple.textinputswitcher"]

    /// Finder, Dock, loginwindow, Control Center and the other agents under /System/Library/ (CoreServices, frameworks).
    /// Apple apps under /System/Applications/ or /Applications/ (Safari, Music, Mail, System Settings, Notes) are ordinary apps.
    static func isSystemInterface(bundleID: String, path: String) -> Bool {
        systemIDs.contains(bundleID.lowercased()) || path.contains("/System/Library/") || path.hasPrefix("/usr/") || path.hasPrefix("/Library/Apple/")
    }

    static func isInputMethod(bundleID: String, path: String) -> Bool {
        path.contains("/Input Methods/") || bundleID.lowercased().contains("inputmethod")
    }

    /// Why this app is never a target, or nil when it may be closed.
    static func protection(_ app: AppCandidate, bundleID: String, path: String, rules: AppProtection, agentBundles: Set<String>) -> (reason: String, detail: String)? {
        if bundleID.lowercased() == AppIdentity.bundleID { return ("self", String(localized: "轻仪自身")) }
        if isSystemInterface(bundleID: bundleID, path: path) { return ("system", String(localized: "系统界面")) }
        if isInputMethod(bundleID: bundleID, path: path) { return ("input", String(localized: "输入法")) }
        if let rule = rules.rule(bundleID: bundleID, executableName: app.executableName) {
            return rule.source == "user" ? ("user", String(localized: "用户添加")) : ("builtin", String(localized: "内置：\(rule.category)"))
        }
        if agentBundles.contains(path) { return ("agent", String(localized: "正在运行 Claude / Codex")) }
        return nil
    }

    /// Targets are this user's regular and accessory apps (menu-bar tools included) with a readable identity, minus
    /// the protected ones. Helper apps nested in another bundle, XPC services and extensions end with their owner and
    /// are never asked to quit on their own. `automatic` keeps the frontmost app and anything frontmost within the
    /// idle window; an explicit run (`automatic == nil`) takes everything that is not protected.
    static func plan(_ apps: [AppCandidate], rules: AppProtection, agentBundles: Set<String>, userID: UInt32,
                     automatic: (idleMinutes: Double, now: Date)? = nil, only: [String] = []) -> AppClosurePlan {
        var plan = AppClosurePlan()
        let wanted = Set(only.map { $0.lowercased() })
        var seen = Set<String>()
        for app in apps where app.activation == "regular" || app.activation == "accessory" {
            guard app.userID == userID, let bundleID = app.bundleID, !bundleID.isEmpty, let path = app.bundlePath,
                  path.hasSuffix(".app"), ResourceDiagnostics.outerBundle(path) == path else { continue }
            seen.insert(bundleID.lowercased())
            func decision(_ role: String, _ reason: String, _ detail: String) -> AppDecision {
                AppDecision(pid: app.pid, name: app.name, bundleID: bundleID, footprintBytes: app.footprintBytes, role: role,
                            reason: reason, detail: detail, result: role == "target" ? "candidate" : nil, token: app.token)
            }
            if let protected = protection(app, bundleID: bundleID, path: path, rules: rules, agentBundles: agentBundles) {
                plan.protected.append(decision("protected", protected.reason, protected.detail))
                if wanted.contains(bundleID.lowercased()) { plan.refusedOnly.append(bundleID) }
                continue
            }
            if !wanted.isEmpty {
                if wanted.contains(bundleID.lowercased()) { plan.targets.append(decision("target", "only", String(localized: "按 --only 指定"))) }
                continue
            }
            guard let automatic else { plan.targets.append(decision("target", "all", String(localized: "未受保护"))); continue }
            if app.frontmost { plan.retained.append(decision("retained", "frontmost", String(localized: "当前前台"))); continue }
            guard let last = app.lastForegroundAt ?? app.launchedAt else {
                plan.retained.append(decision("retained", "unknown_activity", String(localized: "启动时间不可读，暂不处理"))); continue
            }
            if automatic.now.timeIntervalSince(last) < automatic.idleMinutes * 60 {
                plan.retained.append(decision("retained", "recent", String(localized: "\(minutes(automatic.idleMinutes)) 分钟内到过前台或刚启动"))); continue
            }
            plan.targets.append(decision("target", "idle", String(localized: "超过 \(minutes(automatic.idleMinutes)) 分钟未到前台")))
        }
        // An --only id that matches a locked built-in rule is refused even when that app is not running.
        for id in only where !seen.contains(id.lowercased()) {
            if AppProtection.locked(bundleID: id) || rules.rule(bundleID: id) != nil || id.lowercased() == AppIdentity.bundleID { plan.refusedOnly.append(id) }
            else { plan.missingOnly.append(id) }
        }
        func bySize(_ a: AppDecision, _ b: AppDecision) -> Bool {
            let x = a.footprintBytes ?? 0, y = b.footprintBytes ?? 0
            return x == y ? a.name < b.name : x > y
        }
        plan.targets.sort(by: bySize); plan.retained.sort(by: bySize)
        // Protected: user-visible apps first, the many system agents last.
        plan.protected = plan.protected.filter { $0.reason != "system" }.sorted(by: bySize) + plan.protected.filter { $0.reason == "system" }.sorted { $0.name < $1.name }
        return plan
    }

    static func minutes(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }
}
