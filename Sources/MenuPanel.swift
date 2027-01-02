import AppKit
import SwiftUI

// What the menu-bar item opens (2026-01-02, after Tally's panel): how this Mac is doing, what can be given back with one
// button, who holds the memory, the AI sessions, and a row of icons with the way into the main window. Everything acts on
// the same HomeModel the window shows.

struct MenuPanel: View {
    static let width: CGFloat = 404
    private static var nameWidth: CGFloat { HotData.english ? 74 : 62 }
    @ObservedObject var model: HomeModel
    @ObservedObject var live: LiveReadings
    var open: @MainActor (HomePage) -> Void = { _ in }
    var settings: @MainActor () -> Void = {}
    var refresh: @MainActor () -> Void = {}
    var quit: @MainActor () -> Void = {}
    var close: @MainActor () -> Void = {}
    /// The refresh key as it is set now, for the tooltip.
    var refreshKey: String? = nil
    @State private var turns = 0.0

    var body: some View {
        VStack(spacing: 8) {
            header
            state
            give
            memory
            if let link = live.snapshot?.link, link.state != "paused" { links(link) }
            SessionsButton(live: live, opened: close)
            footer
        }
        .padding(12).frame(width: Self.width).background(Paper.page).foregroundStyle(Paper.ink).font(.system(size: 13)).environment(\.colorScheme, .light)
        .background { keys }
    }

    /// Return does what the main button says, Esc closes.
    private var keys: some View {
        ZStack {
            SwiftUI.Button("") { main() }.keyboardShortcut(.defaultAction)
            SwiftUI.Button("") { if model.question != nil { model.question = nil } else { close() } }.keyboardShortcut(.cancelAction)
            SwiftUI.Button("") { model.undo() }.keyboardShortcut("z", modifiers: .command)
        }.focusable(false).opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
    private func main() {
        if let question = model.question { model.question = nil; question.go() }
        else if !model.suggested(.home).isEmpty { model.act(model.suggested(.home).map(\.id)) }
        else { open(.home) }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: 19, height: 19)
            Text(SlimText.pick("LiteGauge", "LiteGauge · 轻仪")).fontWeight(.semibold)
            Spacer()
            if !model.scanning.isEmpty { ProgressView().controlSize(.mini) }
            Text(model.report.map { SlimText.pick("Read at \(HomeView.clock($0.scannedAt))", "\(HomeView.clock($0.scannedAt)) 读的") } ?? model.scanning).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(Paper.soft)
        }.padding(.horizontal, 4).padding(.bottom, 1)
    }

    private func card<Content: View>(_ tone: Tone, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content).padding(.horizontal, 10).padding(.top, 9).padding(.bottom, 8).frame(maxWidth: .infinity, alignment: .leading)
            .background(tone.fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    private func title(_ text: Text, _ note: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            text.font(.system(size: 15, weight: .bold)).foregroundStyle(color).monospacedDigit().layoutPriority(1)
            Text(note).font(.system(size: 11.5)).foregroundStyle(Paper.soft).monospacedDigit().truncationMode(.tail)
        }.lineLimit(1).padding(.horizontal, 4).padding(.bottom, 6)
    }

    // MARK: How it is doing

    private var state: some View {
        let trouble = live.trouble
        let words = trouble.isEmpty ? SlimText.pick("This Mac is fine", "这台 Mac 现在正常") : SlimText.pick(trouble.joined(separator: ", ").prefix(1).uppercased() + trouble.joined(separator: ", ").dropFirst(), trouble.joined(separator: "，"))
        let busy = trouble.isEmpty && live.snapshot?.cpuLevel != nil && live.snapshot?.cpuLevel != .normal
        return card(trouble.isEmpty ? .green : .yellow) {
            title(Text(words), busy ? SlimText.pick("the processor is busy right now", "处理器这会儿很忙") : live.swap > 1 << 30 ? SlimText.pick("\(Amount.memory(live.swap)) of memory is on the disk", "有 \(Amount.memory(live.swap)) 内存挤在硬盘上") : SlimText.pick("memory all fits", "内存都装得下"), trouble.isEmpty ? Tone.green.title : Paper.warn)
            line(.cpu, SlimText.pick("Processor", "处理器"), live.cpu / 100, MetricFormat.percent(live.snapshot?.cpuPercent), live.snapshot?.cpuLevel)
            line(.memory, SlimText.pick("Memory", "内存"), Double(live.memoryUsed) / Double(max(1, live.memoryTotal)), String(format: "%.1f / %.0f GB", Double(live.memoryUsed) / 1_073_741_824, Double(live.memoryTotal) / 1_073_741_824), live.snapshot?.memory?.displayLevel)
            line(.disk, SlimText.pick("Disk", "硬盘"), live.diskTotal == 0 ? 0 : 1 - Double(live.diskFree) / Double(live.diskTotal), SlimText.pick("\(Amount.disk(live.diskFree)) free", "剩 \(Amount.disk(live.diskFree))"), live.snapshot?.disk?.level)
            if let power = live.snapshot?.power {
                HStack(spacing: 10) {
                    Text(SlimText.pick("Power in", "供电")).fontWeight(.semibold).frame(width: Self.nameWidth, alignment: .leading)
                    Text(String(format: "%.2f V", power.volts) + (power.watts.map { String(format: " · %.0f W", $0) } ?? "")).monospacedDigit().foregroundStyle(power.level == nil || power.level == .normal ? Paper.mid : Paper.warn)
                    Spacer()
                }.padding(.horizontal, 5).frame(height: 27)
            }
        }
    }
    private func line(_ page: HomePage, _ name: String, _ part: Double, _ value: String, _ level: MetricLevel?) -> some View {
        HoverRow(action: { open(page) }) {
            HStack(spacing: 10) {
                Text(name).fontWeight(.semibold).frame(width: Self.nameWidth, alignment: .leading)
                UseBar(part: part, color: Paper.bar(level, page.tone.solid))
                Text(value).fontWeight(.semibold).monospacedDigit().foregroundStyle(Paper.ink(level)).frame(width: 96, alignment: .trailing)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Paper.faint)
            }.padding(.horizontal, 5).frame(height: 29)
        }.batchID("panel.\(page.rawValue)")
    }

    // MARK: What can be given back

    private var give: some View {
        let all = model.suggested(.home), n = all.count
        let parts: [(HomePage, String, String, [SlimItem])] = [
            (.disk, SlimText.pick("Caches", "缓存"), SlimText.pick("", " 处"), model.suggested(.disk)), (.apps, SlimText.pick("Duplicate apps", "重复的 App"), SlimText.pick("", " 个"), model.suggested(.apps)),
            (.memory, SlimText.pick("Open, not in use", "开着没在用"), SlimText.pick("", " 个"), all.filter { $0.tab == .memory || $0.tab == .cpu })].filter { !$0.3.isEmpty }
        return card(.blue) {
            if n > 0 { title(Text(SlimText.pick("Can give back ", "能腾出 ") + Amount.disk(model.space)), SlimText.pick("\(n) picked for you", "\(n) 项，先替你挑好了"), Tone.blue.title) }
            else if model.report == nil { title(Text(SlimText.pick("Reading this Mac…", "正在看这台 Mac…")), "", Tone.blue.title) }
            else if model.reading(.home) { title(Text(SlimText.pick("Measuring folders…", "正在量硬盘…")), SlimText.pick("then it says what can go", "量完告诉你能清多少"), Tone.blue.title) }
            else { title(Text(model.freed > 0 ? SlimText.pick("All done, ", "都办完了，腾出 ") + Amount.disk(model.freed) : SlimText.pick("Nothing to suggest", "没有要你办的")), SlimText.pick("the rest needs a look first", "剩下的要你看一眼才能动"), Tone.blue.title) }
            if let question = model.question { asking(question) }
            else if n > 0 {
                HStack(spacing: 8) {
                    SwiftUI.Button { main() } label: { HStack(spacing: 7) { Text(SlimText.pick("Do all \(n)", "照建议办 \(n) 项")); Text("↩").opacity(0.75) } }.buttonStyle(SolidButton(tone: .blue, height: 31, radius: 16)).batchID("panel.primary")
                    SwiftUI.Button(SlimText.pick("One by one", "逐条看")) { open(.home) }.buttonStyle(SoftButton(fill: .white.opacity(0.85), height: 31, radius: 16)).batchID("panel.look")
                }.disabled(model.busy).padding(.horizontal, 4).padding(.bottom, 8)
            }
            if let toast = model.toast, model.question == nil {
                HStack(spacing: 8) {
                    if model.busy { ProgressView().controlSize(.small) }
                    Text(toast).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    if model.canUndo { SwiftUI.Button(SlimText.pick("Undo ⌘Z", "撤销 ⌘Z")) { model.undo() }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Tone.blue.title).batchID("panel.undo") }
                }.padding(.horizontal, 11).padding(.vertical, 7).background(.white.opacity(0.8), in: RoundedRectangle(cornerRadius: 10, style: .continuous)).padding(.horizontal, 2).padding(.bottom, 8)
            }
            ForEach(parts.indices, id: \.self) { i in
                let part = parts[i]
                if i > 0 { Divider().opacity(0.5) }
                HStack(spacing: 8) {
                    if let art = HomeIcon.art(part.0.art) { Image(nsImage: art).resizable().scaledToFit().frame(width: 23, height: 23) }
                    Text(part.1).fontWeight(.semibold); Text("\(part.3.count)\(part.2)").font(.system(size: 11.5)).foregroundStyle(Paper.soft)
                    Spacer()
                    Text(part.0 == .memory ? Amount.memory(part.3.reduce(0) { $0 + ($1.memory ?? 0) }) : Amount.total(part.3)).fontWeight(.medium).monospacedDigit()
                    SwiftUI.Button(HomeModel.verb(part.3[0])) { model.act(part.3.map(\.id)) }.buttonStyle(SoftButton(fill: .white, height: 22, radius: 7, size: 12, pad: 9)).fixedSize().frame(minWidth: 56).disabled(model.busy || model.question != nil).batchID("panel.do.\(part.0.rawValue)")
                }.lineLimit(1).padding(.horizontal, 4).frame(height: 32)
            }
        }
    }
    private func asking(_ question: HomeModel.Question) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(question.title).font(.system(size: 12.5, weight: .semibold))
            Text(question.text).font(.system(size: 11.5)).foregroundStyle(Paper.mid).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                SwiftUI.Button { main() } label: { HStack(spacing: 7) { Text(SlimText.pick("Go ahead", "确定")); Text("↩").opacity(0.75) } }.buttonStyle(SolidButton(tone: .blue, height: 27, radius: 14)).batchID("panel.yes")
                SwiftUI.Button(SlimText.pick("Cancel", "取消")) { model.question = nil }.buttonStyle(SoftButton(fill: .black.opacity(0.06), height: 27, radius: 14)).batchID("panel.no")
            }
        }.padding(11).frame(maxWidth: .infinity, alignment: .leading).background(.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 11, style: .continuous)).padding(.horizontal, 2).padding(.bottom, 8)
    }

    // MARK: Who holds the memory

    private var memory: some View {
        let top = Array(model.items(.memory).sorted { ($0.memory ?? 0) > ($1.memory ?? 0) }.prefix(5)), most = Double(top.first?.memory ?? 1)
        return card(.purple) {
            title(Text(SlimText.pick("Who holds the memory", "谁占着内存")), SlimText.pick("all need \(Amount.memory(max(model.memoryNeeded, live.memoryUsed + live.swap))) of \(Int(Double(live.memoryTotal) / 1_073_741_824)) GB", "一共要 \(Amount.memory(max(model.memoryNeeded, live.memoryUsed + live.swap)))，这台 \(Int(Double(live.memoryTotal) / 1_073_741_824)) GB"), Tone.purple.title)
            ForEach(top) { item in
                if item.id != top.first?.id { Divider().opacity(0.5) }
                HStack(spacing: 8) {
                    ItemIcon(item: item, size: 21)
                    Text(item.name).fontWeight(.semibold).truncationMode(.tail).frame(width: 106, alignment: .leading)
                    UseBar(part: Double(item.memory ?? 0) / max(most, 1), color: Tone.purple.solid)
                    Text(Amount.memory(item.memory)).fontWeight(.medium).monospacedDigit().frame(width: 58, alignment: .trailing)
                    if item.action == .none { Text(SlimText.pick("Leave", "别动")).font(.system(size: 11.5)).foregroundStyle(Paper.faint).frame(width: 46) }
                    else { SwiftUI.Button(HomeModel.verb(item)) { model.act([item.id]) }.buttonStyle(SoftButton(fill: .white, height: 22, radius: 7, size: 12, pad: 9)).fixedSize().frame(width: 46).disabled(model.busy || model.question != nil).batchID("panel.quit.\(item.id)") }
                }.lineLimit(1).padding(.horizontal, 4).frame(height: 32).help(item.note)
            }
        }
    }

    private func links(_ link: PairLinkReading) -> some View {
        let words = ConnectionWords.load()
        func color(_ level: MetricLevel?) -> Color { level == .normal ? Tone.green.title : level == nil ? Paper.soft : level == .warning ? Paper.warn : Paper.bad }
        return card(.sky) {
            title(Text(words["header"] ?? SlimText.pick("The two Macs", "两机连接")), link.routeSummary(words: words), Tone.sky.title)
            ForEach(link.routes, id: \.id) { row in
                HStack(spacing: 8) {
                    Text(words[row.id] ?? row.id).fontWeight(link.selectedRoute == row.id ? .bold : .medium).frame(width: 92, alignment: .leading)
                    Text(row.latencyText(words: words)).foregroundStyle(color(row.latencyLevel)).frame(width: 70, alignment: .leading)
                    Spacer()
                    Text("↓ " + PairLinkReading.format(row.lane.incomingBytesPerSecond)).foregroundStyle(color(row.lane.incomingSpeedLevel))
                    Text("↑ " + PairLinkReading.format(row.lane.outgoingBytesPerSecond)).foregroundStyle(color(row.lane.outgoingSpeedLevel)).frame(width: 84, alignment: .trailing)
                }.font(.system(size: 12)).monospacedDigit().lineLimit(1).padding(.horizontal, 5).frame(height: 24)
            }
        }
    }

    // MARK: Foot

    private var footer: some View {
        HStack(spacing: 8) {
            round("power", SlimText.pick("Quit LiteGauge", "退出轻仪"), "panel.power", quit)
            round("arrow.clockwise", SlimText.pick("Read again", "立即刷新") + (refreshKey.map { " " + $0 } ?? ""), "panel.refresh", turn: turns) { withAnimation(.easeInOut(duration: 0.6)) { turns += 360 }; refresh() }
            round("gearshape", SlimText.pick("Settings ⌘,", "设置 ⌘,"), "panel.settings", settings)
            Spacer()
            SwiftUI.Button { open(.home) } label: { HStack(spacing: 7) { Image(systemName: "macwindow"); Text(SlimText.pick("Open LiteGauge", "打开轻仪")) } }.buttonStyle(SolidButton(tone: .green, height: 33, radius: 17)).batchID("panel.open")
        }.padding(.top, 2)
    }
    private func round(_ symbol: String, _ help: String, _ id: String, turn: Double = 0, _ action: @escaping () -> Void) -> some View {
        SwiftUI.Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).rotationEffect(.degrees(turn)).foregroundStyle(Color(hex: 0x3b3731)).frame(width: 31, height: 31)
                .background(.white, in: Circle()).shadow(color: .black.opacity(0.14), radius: 1.5, y: 0.5).contentShape(Circle())
        }.buttonStyle(.plain).help(help).accessibilityLabel(help).batchID(id)
    }
}

private struct HoverRow<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var over = false
    var body: some View {
        SwiftUI.Button(action: action) { content.background(.white.opacity(over ? 0.6 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle()) }
            .buttonStyle(.plain).onHover { over = $0 }
    }
}
