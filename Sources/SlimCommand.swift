import Foundation

/// `litegauge slim …`: the main window's reading and acting for scripts and agents.
enum SlimCommand {
    private static var undoURL: URL { HotData.supportDirectory.appendingPathComponent("slim-last-trashed.json") }

    private static func finish(_ object: [String: Any], _ text: String, json: Bool, ok: Bool = true, code: String = "slim") -> Int32 {
        if json {
            var object = object; object["ok"] = ok
            if !ok { object["error"] = ["code": code, "message": text] }
            writeJSONObject(object)
        } else { CLIOutput.write(text + "\n", to: ok ? .standardOutput : .standardError) }
        return ok ? 0 : 1
    }
    private static func plain<T: Encodable>(_ value: T) -> Any {
        (try? SlimStore.encoder.encode(value)).flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? NSNull()
    }

    static func run(action: String, ids: [String], tab: String?, choice: String?, json: Bool, dryRun: Bool) -> Int32 {
        let engine = LiveSlimEngine()
        switch action {
        case "scan", "status":
            guard let report = action == "scan" ? engine.scan(.all, previous: SlimStore.report()) : SlimStore.report() else {
                return action == "scan"
                    ? finish([:], SlimText.pick("Cannot read the list of app groups. Reinstall LiteGauge.", "读不到 App 分组清单，请重装轻仪。"), json: json, ok: false, code: "no_catalog")
                    : finish([:], SlimText.pick("No scan yet. Run slim scan.", "还没扫过，先跑 slim scan。"), json: json, ok: false, code: "no_scan")
            }
            let choices = SlimChoices.load(), items = report.items.filter { tab == nil || $0.tab.rawValue == tab }
            if json {
                let rows = items.map { item -> Any in
                    guard var row = plain(item) as? [String: Any] else { return NSNull() }
                    row["choice"] = choices.active(item.id) ?? NSNull(); return row
                }
                let date = ISO8601DateFormatter()
                return finish(["scannedAt": date.string(from: report.scannedAt), "diskAt": report.diskAt.map(date.string) ?? NSNull(), "usageAt": report.usageAt.map(date.string) ?? NSNull(),
                               "diskFreeBytes": report.diskFreeBytes ?? NSNull(), "uptimeSeconds": report.uptimeSeconds, "items": rows], "", json: true)
            }
            var lines: [String] = [], group = ""
            for item in items {
                if item.group != group { group = item.group; lines.append("\n" + group) }
                let size = Amount.of(item) + (item.tab == .cpu ? " · " + Amount.memory(item.memory) : "")
                lines.append("  [\(choices.active(item.id) ?? item.verdict.rawValue)] \(item.name) · \(size) · \(item.note)\n      \(item.id)")
            }
            return finish([:], lines.joined(separator: "\n"), json: false)
        case "decide":
            var choices = SlimChoices.load()
            let known = Set(SlimStore.report()?.items.map(\.id) ?? []), missing = ids.filter { !known.contains($0) }
            guard missing.isEmpty else { return finish(["missing": missing], SlimText.pick("Not in the last scan: ", "上次扫描里没有：") + missing.joined(separator: "、"), json: json, ok: false, code: "unknown_id") }
            choices.set(choice == "reset" ? nil : choice, ids)
            do { try SlimStore.write(choices, SlimChoices.url) } catch { return finish([:], error.localizedDescription, json: json, ok: false) }
            return finish(["decided": ids, "choice": choice ?? NSNull()], SlimText.pick("Recorded.", "已记下。"), json: json)
        case "act":
            guard let report = SlimStore.report() else { return finish([:], SlimText.pick("No scan yet. Run slim scan.", "还没扫过，先跑 slim scan。"), json: json, ok: false, code: "no_scan") }
            let items = ids.compactMap { id in report.items.first { $0.id == id } }
            guard items.count == ids.count else { return finish([:], SlimText.pick("Some ids are not in the last scan.", "有 id 不在上次扫描里。"), json: json, ok: false, code: "unknown_id") }
            if dryRun {
                let text = items.map { "\(HomeModel.verb($0)) \($0.name) · \(Amount.of($0)) · \($0.reversible ? SlimText.pick("can be undone", "能撤") : SlimText.pick("cannot be undone", "不能撤"))" }
                return finish(["dryRun": true, "items": plain(items)], text.joined(separator: "\n"), json: json)
            }
            let outcomes = items.map { SlimFiles.perform($0, closing: LiveSlimEngine.close) }
            let trashed = outcomes.reduce(into: [String: String]()) { $0.merge($1.trashed) { a, _ in a } }
            if !trashed.isEmpty { try? SlimStore.write(trashed, undoURL) }
            _ = engine.scan(.only(Set(items.filter { $0.tab == .disk }.map(\.id))), previous: report)
            let bad = outcomes.filter { !$0.ok }
            let text = zip(items, outcomes).map { "\($1.ok ? "✓" : "✗") \($0.name) \($0.tab == .memory || $0.tab == .cpu ? Amount.memory($1.freed) : Amount.disk($1.freed)) \($1.message)" }.joined(separator: "\n")
            return finish(["dryRun": false, "outcomes": plain(outcomes)], text, json: json, ok: bad.isEmpty, code: "not_done")
        default:
            guard let data = try? Data(contentsOf: undoURL), let trashed = try? SlimStore.decoder.decode([String: String].self, from: data), !trashed.isEmpty else {
                return finish(["restored": []], SlimText.pick("Nothing to put back.", "没有可放回的。"), json: json)
            }
            if dryRun { return finish(["dryRun": true, "restore": trashed], trashed.values.sorted().joined(separator: "\n"), json: json) }
            let failed = SlimFiles.restore(trashed)
            if failed.isEmpty { try? FileManager.default.removeItem(at: undoURL) }
            return finish(["restored": trashed.values.sorted(), "failed": failed], failed.isEmpty ? SlimText.pick("Put back.", "已放回。") : failed.joined(separator: "\n"), json: json, ok: failed.isEmpty)
        }
    }
}

