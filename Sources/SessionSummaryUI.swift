import AppKit

/// The AI sessions entry opens Tally's main window; the counts themselves still come from Cadence's summary.
enum SessionNavigation {
    static let url = URL(string: "tally://open")!
    static let applicationURL = URL(fileURLWithPath: "/Applications/Tally.app")
    static func availability(at app: URL = applicationURL) -> String? {
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) else { return "tallyMissing" }
        let types = info["CFBundleURLTypes"] as? [[String: Any]] ?? []
        let supports = types.contains { ($0["CFBundleURLSchemes"] as? [String] ?? []).contains("tally") }
        return info["CFBundleIdentifier"] as? String == "cyou.tianli.Tally" && supports ? nil : "routeMissing"
    }
    static func open(dryRun: Bool = false, completion: @escaping (Bool, String) -> Void) {
        if let issue = availability() { completion(false, issue); return }
        if dryRun { completion(true, "preview"); return }
        NSWorkspace.shared.open([url], withApplicationAt: applicationURL, configuration: NSWorkspace.OpenConfiguration()) { app, error in
            DispatchQueue.main.async { completion(app != nil && error == nil, app != nil && error == nil ? "requested" : "openFailed") }
        }
    }
}
