import AppKit
import SwiftUI

// The main window (sample A, chosen 2027-01-02): a sidebar with five pages, then per page one pale banner with its picture,
// one number and one button, and below it the rows in pale blocks, one colour per group. Colours are the ones Docket and
// Tally use. Light only, like the sample.

struct Tone: Equatable {
    let fill: Color, title: Color, solid: Color, pick: Color, deep: Color
    private init(_ fill: UInt32, _ title: UInt32, _ solid: UInt32, _ pick: UInt32, _ deep: UInt32) {
        self.fill = Color(hex: fill); self.title = Color(hex: title); self.solid = Color(hex: solid); self.pick = Color(hex: pick); self.deep = Color(hex: deep)
    }
    static let green = Tone(0xe8f8f0, 0x0e7f57, 0x149a6b, 0xcdeedd, 0xbde6d0)
    static let blue = Tone(0xeaf3ff, 0x1f5fcc, 0x2f74e0, 0xd0e3ff, 0xbad5fb)
    static let purple = Tone(0xf2eeff, 0x6246d9, 0x7657e2, 0xdfd7ff, 0xcfc4fb)
    static let orange = Tone(0xfff1e8, 0xb8532f, 0xd4663c, 0xffdcc8, 0xfbcbb0)
    static let pink = Tone(0xfdeef6, 0xb03a7a, 0xc6508f, 0xf8d4e7, 0xf2c0da)
    static let teal = Tone(0xe0f5f1, 0x0f766e, 0x178c82, 0xc0e8e1, 0xaadfd6)
    static let lime = Tone(0xf1f8df, 0x55731a, 0x6f9426, 0xdcebb6, 0xcfe2a0)
    static let indigo = Tone(0xeceeff, 0x3f4bc0, 0x5562d8, 0xd4d9ff, 0xc1c8fb)
    static let yellow = Tone(0xfff8dc, 0x8f6a00, 0xb98a08, 0xfbeaa9, 0xf3dd8c)
    static let sky = Tone(0xe3f4f9, 0x0b6e8c, 0x1787a8, 0xc3e6f0, 0xabdbe9)
    static let grey = Tone(0xf3f1ee, 0x57534e, 0x8a847b, 0xe2ded8, 0xd6d1c9)
}

extension Color {
    init(hex: UInt32) { self.init(.sRGB, red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, opacity: 1) }
}

enum Paper {
    static func ink(_ level: MetricLevel?) -> Color { level == .critical ? bad : level == .warning ? warn : ink }
    static func bar(_ level: MetricLevel?, _ normal: Color) -> Color { level == .critical ? Color(hex: 0xd4483d) : level == .warning ? warnFill : normal }
    static let page = Color(hex: 0xfaf8f4), side = Color(hex: 0xf1eee8), ink = Color(hex: 0x1f2937), soft = Color(hex: 0x77726a), mid = Color(hex: 0x57534e), faint = Color(hex: 0xa19b91)
    static let warn = Color(hex: 0xb26a00), warnFill = Color(hex: 0xe08a00), bad = Color(hex: 0xb3261e)
    static let spring = Animation.spring(response: 0.46, dampingFraction: 0.88)
}

// MARK: - Small parts, shared with the menu-bar panel

struct UseBar: View {
    var part: Double
    var color: Color
    var track: Color = .white.opacity(0.76)
    var height: CGFloat = 7
    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(color).frame(width: max(part > 0 ? height : 0, space.size.width * min(1, max(0, part))))
            }
        }.frame(height: height).animation(Paper.spring, value: part)
    }
}

struct SolidButton: ButtonStyle {
    var tone: Tone
    var height: CGFloat = 32
    var radius: CGFloat = 8
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 15).frame(height: height)
            .background(tone.solid, in: RoundedRectangle(cornerRadius: radius, style: .continuous)).scaleEffect(configuration.isPressed ? 0.97 : 1)
            .contentShape(Rectangle()).modifier(DimWhenOff())
    }
}
struct SoftButton: ButtonStyle {
    var fill: Color
    var ink: Color = Color(hex: 0x3b3731)
    var height: CGFloat = 32
    var radius: CGFloat = 8
    var size: CGFloat = 13
    var pad: CGFloat = 13
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: size, weight: .semibold)).foregroundStyle(ink).lineLimit(1).padding(.horizontal, pad).frame(height: height)
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous)).brightness(configuration.isPressed ? -0.06 : 0)
            .scaleEffect(configuration.isPressed ? 0.97 : 1).contentShape(Rectangle()).modifier(DimWhenOff())
    }
}
private struct DimWhenOff: ViewModifier {
    @Environment(\.isEnabled) private var on
    func body(content: Content) -> some View { content.opacity(on ? 1 : 0.45) }
}

/// Number large, unit small: “99 GB”.
struct BigNumber: View {
    let text: String
    var size: CGFloat = 52
    var body: some View {
        let parts = text.split(separator: " ", maxSplits: 1).map(String.init)
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(parts.first ?? "").font(.system(size: size, weight: .bold)).tracking(-size * 0.04).contentTransition(.numericText())
            if parts.count > 1 { Text(parts[1]).font(.system(size: size * 0.42, weight: .semibold)) }
        }.monospacedDigit().lineLimit(1).fixedSize().animation(Paper.spring, value: text)
    }
}

struct ItemIcon: View {
    let item: SlimItem
    var size: CGFloat = 26
    var body: some View { Image(nsImage: HomeIcon.image(item)).resizable().interpolation(.high).frame(width: size, height: size) }
}

/// The parts that show live numbers, drawn again on every sample; everything around them, above all the long list, is not.
struct Live<Content: View>: View {
    @ObservedObject var readings: LiveReadings
    @ViewBuilder let content: () -> Content
    init(_ readings: LiveReadings, @ViewBuilder content: @escaping () -> Content) { self.readings = readings; self.content = content }
    var body: some View { content() }
}

// MARK: - Window

struct HomeView: View {
    @ObservedObject var model: HomeModel
    @ObservedObject var selection: BatchSelection
    let live: LiveReadings
    var settings: () -> Void = {}
    @Namespace private var nav
    @State private var forward = true

    init(model: HomeModel, live: LiveReadings, settings: @escaping () -> Void = {}) { self.model = model; selection = model.selection; self.live = live; self.settings = settings }

    var body: some View {
        HStack(spacing: 0) {
            side.frame(width: 236)
            ZStack {
                PageView(model: model, selection: selection, live: live, page: model.page).id(model.page)
                    .transition(.asymmetric(insertion: .offset(y: forward ? 34 : -34).combined(with: .opacity), removal: .offset(y: forward ? -34 : 34).combined(with: .opacity)))
            }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        }
        .background(Paper.page).foregroundStyle(Paper.ink).environment(\.colorScheme, .light).ignoresSafeArea()
    }

    private func go(_ page: HomePage) {
        let all = HomePage.allCases
        forward = all.firstIndex(of: page)! > all.firstIndex(of: model.page)!
        model.go(page)
    }

    private var side: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("LiteGauge").font(.system(size: 19, weight: .bold, design: .serif)).tracking(-0.2)
                    Text(SlimText.pick("This Mac, a little lighter.", "轻仪 · 这台 Mac，轻一点。")).font(.system(size: 11)).foregroundStyle(Paper.soft)
                }
            }.padding(.horizontal, 8).padding(.bottom, 14)
            VStack(spacing: 2) { ForEach(HomePage.allCases) { row($0) } }
            heading(SlimText.pick("This Mac", "这台 Mac"))
            Live(live) { gauges }
            heading(SlimText.pick("AI sessions", "AI 会话"))
            SessionsButton(live: live, compact: true)
            Spacer(minLength: 8)
            SwiftUI.Button(action: settings) {
                HStack(spacing: 10) {
                    Image(systemName: "slider.horizontal.3").frame(width: 20)
                    Text(SlimText.pick("Settings…", "设置…")); Spacer(); Text("⌘,").font(.system(size: 11)).foregroundStyle(Paper.faint)
                }.font(.system(size: 13.5, weight: .medium)).foregroundStyle(Paper.mid).padding(.horizontal, 9).frame(height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain).batchID("home.settings")
            HStack(spacing: 7) {
                if model.scanning.isEmpty { Circle().fill(Color(hex: 0x2bb673)).frame(width: 7, height: 7) } else { ProgressView().controlSize(.mini).scaleEffect(0.8).frame(width: 7, height: 7) }
                Text(model.scanning.isEmpty ? model.report.map { SlimText.pick("Read at \(Self.clock($0.scannedAt))", "\(Self.clock($0.scannedAt)) 读的") } ?? "" : model.scanning).lineLimit(1)
                Spacer(minLength: 4)
                SwiftUI.Button { model.refresh() } label: { Image(systemName: "arrow.clockwise").font(.system(size: 10.5, weight: .semibold)).frame(width: 22, height: 20).contentShape(Rectangle()) }
                    .buttonStyle(.plain).disabled(!model.scanning.isEmpty || model.busy).help(SlimText.pick("Read again", "重新读一遍")).batchID("home.refresh")
            }.font(.system(size: 11)).foregroundStyle(Paper.soft).padding(.leading, 9).padding(.trailing, 4).padding(.top, 8)
        }
        .padding(.top, 50).padding(.horizontal, 10).padding(.bottom, 12).frame(maxHeight: .infinity).background(Paper.side)
    }
    static func clock(_ date: Date) -> String {
        let f = DateFormatter(); f.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "MM-dd HH:mm"; return f.string(from: date)
    }
    private func heading(_ text: String) -> some View { Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(hex: 0x6f6a62)).padding(.horizontal, 8).padding(.top, 18).padding(.bottom, 6) }

    private func row(_ page: HomePage) -> some View {
        let on = page == model.page, count = model.suggested(page).count
        return SwiftUI.Button { go(page) } label: {
            HStack(spacing: 10) {
                Image(systemName: page.symbol).font(.system(size: 13.5, weight: .medium)).frame(width: 20).foregroundStyle(on ? page.tone.title : Color(hex: 0x6f6a62))
                Text(page.title).font(.system(size: 13.5, weight: on ? .semibold : .medium)).foregroundStyle(on ? page.tone.title : Paper.ink)
                Spacer()
                if count > 0 { Text("\(count)").font(.system(size: 12, weight: .semibold)).monospacedDigit().contentTransition(.numericText()).foregroundStyle(on ? page.tone.title : Paper.ink) }
            }
            .padding(.horizontal, 9).frame(height: 28)
            .background { if on { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(page.tone.pick).matchedGeometryEffect(id: "nav", in: nav) } }
            .contentShape(Rectangle())
        }.buttonStyle(.plain).batchID("home.page.\(page.rawValue)").accessibilityAddTraits(on ? .isSelected : [])
    }

    private var gauges: some View {
        VStack(spacing: 8) {
            gauge(.disk, SlimText.pick("Disk", "硬盘"), SlimText.pick("\(Amount.disk(live.diskFree)) free", "剩 \(Amount.disk(live.diskFree))"), live.diskTotal == 0 ? 0 : 1 - Double(live.diskFree) / Double(live.diskTotal), live.snapshot?.disk?.level)
            gauge(.memory, SlimText.pick("Memory", "内存"), "\(Amount.memory(live.memoryUsed)) / \(Int(Double(live.memoryTotal) / 1_073_741_824))", Double(live.memoryUsed) / Double(max(1, live.memoryTotal)), live.snapshot?.memory?.displayLevel)
            gauge(.cpu, SlimText.pick("Processor", "处理器"), MetricFormat.percent(live.snapshot?.cpuPercent), live.cpu / 100, live.snapshot?.cpuLevel)
            if let power = live.snapshot?.power {
                Divider()
                Text(SlimText.pick("Power in ", "供电 ") + String(format: "%.2f V", power.volts) + (power.watts.map { String(format: " · %.0f W", $0) } ?? "")).font(.system(size: 11)).monospacedDigit()
                    .foregroundStyle(power.level == nil || power.level == .normal ? Paper.soft : Paper.warn).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.padding(.horizontal, 11).padding(.vertical, 9).background(.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
    private func gauge(_ page: HomePage, _ name: String, _ value: String, _ part: Double, _ level: MetricLevel?) -> some View {
        SwiftUI.Button { go(page) } label: {
            VStack(spacing: 3) {
                HStack { Text(name); Spacer(); Text(value).fontWeight(.semibold).monospacedDigit().foregroundStyle(Paper.ink(level)) }.font(.system(size: 12))
                UseBar(part: part, color: Paper.bar(level, page.tone.solid), track: page.tone.fill, height: 5)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

/// Working / open AI main sessions on this Mac; one click opens Tally, which looks after them.
struct SessionsButton: View {
    @ObservedObject var live: LiveReadings
    var compact = false
    var opened: () -> Void = {}
    @State private var problem: String?
    var body: some View {
        let host = live.sessions.forHost(MacRole.local()), working = host.working.map(String.init) ?? "—", all = host.mainSessions.map(String.init) ?? "?"
        SwiftUI.Button {
            SessionNavigation.open { ok, key in if ok { problem = nil; opened() } else { problem = SessionSummaryWords.load()[key] } }
        } label: {
            HStack(spacing: 8) {
                Image(nsImage: HomeIcon.app(SessionNavigation.applicationURL.path)).resizable().frame(width: compact ? 19 : 20, height: compact ? 19 : 20)
                if let problem { Text(problem).font(.system(size: 11.5)).foregroundStyle(Paper.warn).lineLimit(1) }
                else {
                    Text(compact ? SlimText.pick("\(working) working", "\(working) 个在跑") : SlimText.pick("AI: \(working) working", "AI \(working) 个在跑")).font(.system(size: 12.5, weight: .bold)).foregroundStyle(Tone.teal.title)
                    if !compact { Text(SlimText.pick("of \(all) sessions", "共 \(all) 个会话")).font(.system(size: 12)).foregroundStyle(Paper.soft) }
                    Spacer(minLength: 4)
                    Text(compact ? SlimText.pick("of \(all), Tally ↗", "共 \(all)，去 Tally ↗") : SlimText.pick("Open Tally ↗", "去 Tally ↗")).font(.system(size: compact ? 11.5 : 12.5, weight: compact ? .regular : .semibold))
                        .foregroundStyle(compact ? Color(hex: 0x6f6a62) : Tone.teal.title)
                }
            }.lineLimit(1).padding(.horizontal, compact ? 9 : 12).frame(height: compact ? 32 : 40).frame(maxWidth: .infinity, alignment: .leading)
                .background(Tone.teal.fill, in: RoundedRectangle(cornerRadius: compact ? 8 : 14, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).batchID("home.tally")
    }
}

// MARK: - One page

/// The sentence, the number and the button of a page.
struct Pitch {
    var head: String, number: String, line: String, button: String?, done = false
    @MainActor static func of(_ page: HomePage, _ model: HomeModel, _ live: LiveReadings) -> Pitch {
        let list = model.suggested(page), n = list.count
        if n == 0, model.reading(page) { return unread(page, model, live) }
        switch page {
        case .home:
            if n == 0 { return Pitch(head: model.freed > 0 ? SlimText.pick("All done. Freed", "都办完了，腾出") : SlimText.pick("Nothing to suggest. Free", "没有要你办的，还剩"), number: Amount.disk(model.freed > 0 ? model.freed : live.diskFree), line: SlimText.pick("What is left needs a look from you first.", "剩下的都要你看一眼才能动。"), button: nil, done: true) }
            let parts = [(model.suggested(.disk).count, SlimText.pick("clear %d caches", "清 %d 处缓存")), (model.suggested(.apps).count, SlimText.pick("uninstall %d duplicate apps", "卸 %d 个重复的 App")), (list.filter { $0.action == .quit || $0.action == .end }.count, SlimText.pick("quit %d apps not in use", "停 %d 个没在用的程序"))]
            return Pitch(head: SlimText.pick("Do what is suggested and get back", "照建议办，能腾出"), number: Amount.disk(model.space), line: parts.filter { $0.0 > 0 }.map { String(format: $0.1, $0.0) }.joined(separator: SlimText.pick(", ", "，")), button: SlimText.pick("Do all \(n)", "照建议办 \(n) 项"))
        case .disk:
            if n == 0 { return Pitch(head: SlimText.pick("Caches are clear. Free", "缓存清完了，还剩"), number: Amount.disk(live.diskFree), line: SlimText.pick("What is below needs a look from you first.", "下面这些要你看一眼才能动。"), button: nil, done: true) }
            return Pitch(head: SlimText.pick("Safe to clear", "可以放心清掉"), number: Amount.total(list), line: SlimText.pick("All of it downloads again when needed.", "都是能重新下载的，清了不影响用。"), button: SlimText.pick("Clear \(n) caches", "清掉 \(n) 处缓存"))
        case .memory:
            let top = model.items(.memory).max { ($0.memory ?? 0) < ($1.memory ?? 0) }
            let line = top.map { SlimText.pick("\($0.name) holds the most: \(Amount.memory($0.memory)).", "最占的是 \($0.name)，一个就 \(Amount.memory($0.memory))。") } ?? ""
            return Pitch(head: n == 0 ? SlimText.pick("Nothing idle is left. In use", "没在用的都退了，用着") : SlimText.pick("In use now", "现在用着"), number: Amount.memory(live.memoryUsed), line: line,
                         button: n == 0 ? nil : SlimText.pick("Quit \(n) not in use, \(Amount.total(list)) back", "退出 \(n) 个没在用的，腾 \(Amount.total(list))"), done: n == 0)
        case .cpu:
            let first = list.first
            return Pitch(head: n == 0 ? SlimText.pick("Nothing stuck. Running at", "没有赖着不停的，现在") : SlimText.pick("Running at", "现在跑到"), number: String(format: "%.0f %%", live.cpu),
                         line: first.map { SlimText.pick("\($0.name) has used \(Amount.time($0.cpuSeconds)) in the background.", "\($0.name)在后台用掉了 \(Amount.time($0.cpuSeconds))。") + $0.note } ?? SlimText.pick("What is left is macOS and what you are using.", "剩下的是系统和你在用的。"),
                         button: first.map { n == 1 ? SlimText.pick("Quit \($0.name)", "退出\($0.name)") : SlimText.pick("Stop \(n)", "停掉这 \(n) 个") }, done: n == 0)
        case .apps:
            if n == 0 { return Pitch(head: SlimText.pick("No duplicates to remove. Installed", "重复的卸完了，还装着"), number: "\(model.items(.apps).count)" + SlimText.pick(" apps", " 个"), line: SlimText.pick("The rest of each group is in use, or yours to decide.", "剩下的每一类都有人用，或者要你定。"), button: nil, done: true) }
            return Pitch(head: SlimText.pick("Duplicates take", "重复的 App 占着"), number: Amount.total(list), line: SlimText.pick("The one you really use stays in each group. They go to the Trash and can come back.", "每一类都留了你真在用的那个；卸了进废纸篓，能撤。"), button: SlimText.pick("Uninstall these \(n)", "卸掉这 \(n) 个"))
        }
    }
    /// Nothing read yet: this Mac's own numbers, what is being read, no button and not the "all done" picture.
    @MainActor private static func unread(_ page: HomePage, _ model: HomeModel, _ live: LiveReadings) -> Pitch {
        let wait = SlimText.pick("Reading this Mac…", "正在看这台 Mac…")
        switch page {
        case .home, .disk: return Pitch(head: SlimText.pick("Free on disk", "硬盘还剩"), number: Amount.disk(live.diskFree), line: SlimText.pick("Measuring folders; what can be cleared shows up when this is done.", "正在量硬盘，量完就告诉你能清掉多少。"), button: nil)
        case .memory: return Pitch(head: SlimText.pick("In use now", "现在用着"), number: Amount.memory(live.memoryUsed), line: wait, button: nil)
        case .cpu: return Pitch(head: SlimText.pick("Running at", "现在跑到"), number: String(format: "%.0f %%", live.cpu), line: wait, button: nil)
        case .apps: return Pitch(head: wait, number: "—", line: SlimText.pick("Duplicates show up when this is done.", "看完就告诉你哪些是重复的。"), button: nil)
        }
    }
    @MainActor static func fact(_ page: HomePage, _ model: HomeModel, _ live: LiveReadings) -> String {
        let swap = live.swap > 1 << 30 ? Amount.memory(live.swap) : nil, trouble = live.trouble
        switch page {
        case .home:
            let first = SlimText.pick("\(Amount.disk(live.diskFree)) free on disk", "硬盘还剩 \(Amount.disk(live.diskFree))")
            return trouble.isEmpty ? first + (swap.map { SlimText.pick("; \($0) of memory is on the disk.", "，内存压力正常，但有 \($0) 挤到了硬盘上。") } ?? SlimText.pick("; memory all fits.", "，内存都装得下。")) : first + SlimText.pick("; ", "，") + trouble.joined(separator: SlimText.pick(", ", "，")) + SlimText.pick(".", "。")
        case .disk: return SlimText.pick("\(Amount.disk(live.diskTotal)) in all, \(Amount.disk(live.diskFree)) free.", "共 \(Amount.disk(live.diskTotal))，还剩 \(Amount.disk(live.diskFree))。")
        case .memory:
            let total = Int(Double(live.memoryTotal) / 1_073_741_824)
            return swap.map { SlimText.pick("\(total) GB is not enough: \($0) is on the disk, so switching apps waits.", "一共 \(total) GB，已经装不下：有 \($0) 挤到了硬盘上，切 App 会慢一下。") } ?? SlimText.pick("\(total) GB, and everything fits.", "一共 \(total) GB，现在都装得下。")
        case .cpu: return SlimText.pick("Up \(SlimScanner.hours(ProcessInfo.processInfo.systemUptime)). These have kept running.", "开机 \(SlimScanner.hours(ProcessInfo.processInfo.systemUptime))，下面是谁一直在跑。")
        case .apps:
            let all = model.items(.apps)
            if model.reading(.apps) { return SlimText.pick("Reading which apps are installed…", "正在看装了哪些 App…") }
            return SlimText.pick("\(all.count) apps in \(Set(all.map(\.group)).count) groups; one per job is enough.", "\(all.count) 个 App 分成 \(Set(all.map(\.group)).count) 类，同一件事留一个就够。")
        }
    }
}

struct PageView: View {
    @ObservedObject var model: HomeModel
    @ObservedObject var selection: BatchSelection
    let live: LiveReadings
    let page: HomePage
    @FocusState private var keyboard: Bool
    @State private var risen = false

    var body: some View {
        VStack(spacing: 10) {
            Live(live) { head }.padding(.horizontal, 16)
            Live(live) { banner }.padding(.horizontal, 16)
            ZStack(alignment: .bottom) {
                board
                if !selection.isEmpty {
                    BatchBar(count: selection.count, actions: model.actions(model.picked), disabled: model.busy, run: { model.run($0, model.picked) }, cancel: { selection.clear() })
                        .padding(.bottom, 14).transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }.animation(.spring(response: 0.34, dampingFraction: 0.8), value: selection.isEmpty)
        }.padding(.top, 14).onAppear { withAnimation(.spring(response: 0.5, dampingFraction: 0.72)) { risen = true }; keyboard = true }
    }

    private var head: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(page.title).font(.system(size: 23, weight: .semibold, design: .serif)).fixedSize()
            Text(Pitch.fact(page, model, live)).font(.system(size: 13)).foregroundStyle(Paper.mid).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 8)
            if model.toast == nil { Text(BatchText.keys(primary: "⌘↩", preview: true, undo: true)).font(.system(size: 11)).foregroundStyle(Paper.faint).lineLimit(1).layoutPriority(-1) }
        }
        .frame(height: 34)
        .overlay(alignment: .trailing) {
            if let toast = model.toast {
                HStack(spacing: 10) {
                    if model.busy { ProgressView().controlSize(.small) }
                    Text(toast).font(.system(size: 12.5)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    if model.canUndo { SwiftUI.Button(SlimText.pick("Undo ⌘Z", "撤销 ⌘Z")) { model.undo() }.buttonStyle(SoftButton(fill: page.tone.pick, ink: page.tone.title, height: 24, radius: 7, size: 12, pad: 10)).fixedSize().batchID("batch.undo") }
                }
                .padding(.horizontal, 12).padding(.vertical, 6).background(.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).shadow(color: .black.opacity(0.14), radius: 9, y: 3)
                .frame(maxWidth: 560, alignment: .trailing).transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private var banner: some View {
        let pitch = Pitch.of(page, model, live), tone = page.tone
        return HStack(spacing: 20) {
            if let art = HomeIcon.art(pitch.done ? "done" : page.art) {
                Image(nsImage: art).resizable().scaledToFit().frame(width: 158, height: 158).scaleEffect(risen ? 1 : 0.6).offset(y: risen ? 0 : 50).rotationEffect(.degrees(risen ? 0 : -8)).opacity(risen ? 1 : 0)
                    .id(pitch.done).transition(.scale(scale: 0.5).combined(with: .opacity))
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(pitch.head).font(.system(size: 14, weight: .semibold))
                BigNumber(text: pitch.number).padding(.vertical, 1)
                Text(pitch.line).font(.system(size: 12.5)).foregroundStyle(Color(hex: 0x6f6a62)).lineLimit(2).fixedSize(horizontal: false, vertical: true).padding(.bottom, 9)
                if let button = pitch.button {
                    HStack(spacing: 10) {
                        SwiftUI.Button(button) { model.act(model.suggested(page).map(\.id)) }.buttonStyle(SolidButton(tone: tone)).disabled(model.busy).batchID("home.primary")
                        SwiftUI.Button(SlimText.pick("Tick them", "选中看看")) { selection.set(model.suggested(page).map(\.id)); keyboard = true }.buttonStyle(SoftButton(fill: .black.opacity(0.06))).batchID("home.peek")
                    }
                }
            }.foregroundStyle(tone.title).frame(width: 330, alignment: .leading)
            Figure(model: model, live: live, page: page).frame(maxWidth: .infinity)
        }
        .padding(.leading, 8).padding(.trailing, 22).frame(height: 158).frame(maxWidth: .infinity, alignment: .leading)
        .background(tone.fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: Rows

    private struct Column: Identifiable { let id: Int; var groups: [HomeModel.Group] = []; var done = false; var row: CGFloat = 36; var calm = false }
    private struct Shape { let width: CGFloat, most: Int, low: CGFloat, high: CGFloat, header: CGFloat }
    private var shape: Shape {
        switch page {
        case .home: return Shape(width: 330, most: 3, low: 33, high: 90, header: 42)
        case .disk: return Shape(width: 330, most: 3, low: 36, high: 90, header: 42)
        case .memory: return Shape(width: 330, most: 3, low: 38, high: 90, header: 42)
        case .cpu: return Shape(width: 4000, most: 1, low: 36, high: 60, header: 42)
        case .apps: return Shape(width: 255, most: 4, low: 29, high: 48, header: 42)
        }
    }
    private static let gap: CGFloat = 10, calmRow: CGFloat = 27
    private static func calmRows(_ group: HomeModel.Group) -> CGFloat { CGFloat((group.items.count + 1) / 2) }
    private var doneRows: [HomeModel.Done] { page == .home ? Array(model.done.prefix(8)) : [] }

    /// Each block goes to the shortest column; then every column spreads its rows down to the bottom of the window, or to the
    /// bottom of the tallest column when the page scrolls.
    private func plan(_ size: CGSize) -> [Column] {
        let s = shape, count = max(1, min(s.most, Int((size.width + Self.gap) / (s.width + Self.gap))))
        var columns = (0..<count).map { Column(id: $0) }, tall = Array(repeating: CGFloat(0), count: count)
        func place(_ height: CGFloat) -> Int {
            var best = 0
            for i in columns.indices where tall[i] < tall[best] - 1 { best = i }
            tall[best] += height + s.header + Self.gap
            return best
        }
        for group in model.groups(page) { columns[place(group.calm ? Self.calmRows(group) * Self.calmRow : CGFloat(group.items.count) * s.low)].groups.append(group) }
        if !doneRows.isEmpty { columns[place(CGFloat(doneRows.count) * s.low)].done = true }
        let target = max(size.height - 14, (tall.max() ?? 0) - Self.gap)
        for i in columns.indices {
            let groups = columns[i].groups, blocks = CGFloat(groups.count + (columns[i].done ? 1 : 0)), room = target - blocks * (s.header + Self.gap) + Self.gap
            let quiet = groups.filter(\.calm), rows = CGFloat(groups.reduce(0) { $0 + $1.items.count } + (columns[i].done ? doneRows.count : 0))
            guard rows > 0 else { continue }
            // Rows nobody can act on are drawn small only when there is no room to draw them like the others.
            if quiet.isEmpty || room / rows >= s.low { columns[i].row = min(s.high, max(s.low, room / rows)) } else {
                let small = quiet.reduce(0) { $0 + Self.calmRows($1) * Self.calmRow }, loud = rows - CGFloat(quiet.reduce(0) { $0 + $1.items.count })
                columns[i].calm = true; columns[i].row = loud > 0 ? min(s.high, max(s.low, (room - small) / loud)) : s.low
            }
        }
        return columns
    }

    private var board: some View {
        GeometryReader { space in
            let columns = plan(CGSize(width: space.size.width - 32, height: space.size.height))
            ScrollView {
                HStack(alignment: .top, spacing: Self.gap) {
                    ForEach(columns) { column in
                        VStack(spacing: Self.gap) {
                            ForEach(column.groups) { block($0, column.row, calm: column.calm && $0.calm) }
                            if column.done { doneBlock(column.row) }
                        }.frame(maxWidth: .infinity, alignment: .top)
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 14)
                if columns.allSatisfy({ $0.groups.isEmpty && !$0.done }) { empty }
            }
            .scrollIndicators(.never)
            .contentMargins(.bottom, selection.isEmpty ? 0 : 56, for: .scrollContent)
            .batchKeys(groups: model.groups(page).map { BatchGroup(id: $0.id, title: $0.title, ids: $0.items.map(\.id), fill: $0.tone.fill, tint: $0.tone.title) }, selection: selection, focus: $model.focus, style: .checkboxes,
                       handlers: BatchHandlers(primary: { model.act([$0]) }, preview: { model.preview($0) }, open: { model.preview($0) }, copy: { model.copy($0) },
                                               delete: { ids in model.act(ids.filter { [.uninstall, .trash].contains(model.item($0)?.action) }) }, deleteOnBackspace: true,
                                               menu: { model.actions($0, menu: true) }, onMenu: { model.run($0, $1) }, disabled: model.busy), keyboard: $keyboard)
        }
    }
    private var empty: some View {
        VStack(spacing: 10) {
            if model.reading(page) { ProgressView() }
            Text(model.reading(page) ? (model.scanning.isEmpty ? SlimText.pick("Reading this Mac…", "正在看这台 Mac…") : model.scanning) : SlimText.pick("Nothing here.", "这里没有要办的。")).font(.system(size: 14)).foregroundStyle(Paper.soft)
        }.frame(maxWidth: .infinity).padding(.top, 80)
    }

    private func block(_ group: HomeModel.Group, _ row: CGFloat, calm small: Bool) -> some View {
        let can = group.items.filter { $0.action != .none }, act = group.suggested, dense = page == .apps
        // Memory and processor time are compared across the whole page, sizes on disk within their group.
        let most = (page == .memory || page == .cpu ? model.items(page.tab!) : group.items).map(Amount.weight).max() ?? 1
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if !can.isEmpty { BatchBox(mark: selection.mark(of: can.map(\.id)), tint: group.tone.title, help: BatchText.pickGroup, identifier: "batch.group.\(group.id)") { _ in selection.toggleGroup(can.map(\.id)); keyboard = true } }
                Text(group.title).font(.system(size: 13, weight: .bold)).foregroundStyle(group.tone.title).lineLimit(1).layoutPriority(1)
                ViewThatFits(in: .horizontal) {
                    Text(SlimText.pick("\(group.items.count) · \(Amount.total(group.items))", "\(group.items.count) 项 · \(Amount.total(group.items))"))
                    Text(SlimText.pick("\(group.items.count)", "\(group.items.count) 项"))
                }.font(.system(size: 12)).foregroundStyle(Paper.soft).monospacedDigit().lineLimit(1)
                Spacer(minLength: 4)
                if act.count > 1 { SwiftUI.Button("\(HomeModel.verb(act[0])) \(act.count)" + SlimText.pick("", " 项")) { model.act(act.map(\.id)) }.buttonStyle(SolidButton(tone: group.tone, height: 23, radius: 7)).fixedSize().disabled(model.busy).batchID("home.group.\(group.id)") }
            }.padding(.leading, can.isEmpty ? 9 : 5).padding(.trailing, 6).frame(height: 32)
            if small { calm(group) } else {
                ForEach(group.items) { item in
                    line(item, group, most: most, dense: dense, row: row).frame(height: row)
                }
            }
        }
        .padding(.horizontal, 5).padding(.top, 4).padding(.bottom, 5).frame(maxWidth: .infinity, alignment: .topLeading)
        .background(group.tone.fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .transition(.opacity.combined(with: .scale(scale: 0.97)))
    }

    private func calm(_ group: HomeModel.Group) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 2) {
            ForEach(group.items) { item in
                HStack(spacing: 7) {
                    ItemIcon(item: item, size: 19)
                    Text(item.name).font(.system(size: 12)).lineLimit(1)
                    Spacer(minLength: 2)
                    Text(Amount.of(item)).font(.system(size: 11.5)).foregroundStyle(Paper.soft).monospacedDigit().lineLimit(1).fixedSize()
                }.padding(.horizontal, 6).frame(height: 27).background(model.focus == item.id ? group.tone.pick : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous)).batchRow(item.id).help(item.note)
            }
        }
    }

    private func line(_ item: SlimItem, _ group: HomeModel.Group, most: Double, dense: Bool, row: CGFloat) -> some View {
        let wide = page == .cpu, hot = item.verdict == .act, roomy = row >= 62 && !wide
        return HStack(spacing: dense ? 7 : 9) {
            if item.action == .none { Color.clear.frame(width: 20, height: 14) }
            else { BatchBox(mark: selection.contains(item.id) ? .all : .none, tint: group.tone.title, identifier: "batch.box.\(item.id)") { extend in selection.toggle(item.id, in: model.order, extend: extend); model.focus = item.id; keyboard = true } }
            ItemIcon(item: item, size: dense ? 22 : roomy ? 34 : 27)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.system(size: dense ? 12.5 : roomy ? 13.5 : 13, weight: .semibold)).lineLimit(1)
                if !dense && !item.note.isEmpty { Text(item.note).font(.system(size: roomy ? 11.5 : 11)).foregroundStyle(Paper.soft).lineLimit(row >= 76 ? 3 : row >= 47 && !wide ? 2 : 1).truncationMode(.tail) }
            }.frame(width: wide ? 340 : nil, alignment: .leading).frame(maxWidth: wide ? nil : .infinity, alignment: .leading)
            if wide {
                UseBar(part: (item.cpuSeconds ?? 0) / max(most, 1), color: group.tone.solid, height: 12)
                Text(Amount.of(item)).font(.system(size: 12.5, weight: .medium)).monospacedDigit().frame(width: 74, alignment: .trailing)
            } else {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Amount.of(item)).font(.system(size: 12.5)).monospacedDigit().lineLimit(1)
                    UseBar(part: Amount.weight(item) / max(most, 1), color: group.tone.solid, track: .black.opacity(0.06), height: 3.5)
                }.frame(width: dense ? 54 : 66)
            }
            if item.action == .none { Text(SlimText.pick("Leave", "别动")).font(.system(size: 11.5)).foregroundStyle(Paper.faint).frame(width: 52) }
            else {
                SwiftUI.Button(HomeModel.verb(item)) { model.act([item.id]) }.buttonStyle(SoftButton(fill: hot ? group.tone.pick : .black.opacity(0.06), ink: hot ? group.tone.title : Color(hex: 0x3b3731), height: 24, radius: 7, size: 12, pad: dense ? 8 : 10))
                    .fixedSize().frame(minWidth: 46).disabled(model.busy).batchID("home.do.\(item.id)")
            }
        }
        .padding(.horizontal, 5).frame(maxHeight: .infinity)
        .background(selection.contains(item.id) || model.focus == item.id ? group.tone.pick.opacity(0.75) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .batchRow(item.id).help(item.note)
        .transition(.asymmetric(insertion: .opacity, removal: .offset(x: 36).combined(with: .opacity)))
    }

    private func doneBlock(_ row: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(SlimText.pick("Just done", "刚办掉的")).font(.system(size: 13, weight: .bold)).foregroundStyle(Tone.green.title)
                Text(SlimText.pick("\(model.done.count)", "\(model.done.count) 项")).font(.system(size: 12)).foregroundStyle(Paper.soft)
                Spacer()
            }.padding(.horizontal, 9).frame(height: 32)
            ForEach(doneRows) { one in
                HStack(spacing: 9) {
                    ItemIcon(item: one.item, size: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(one.item.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                        Text(HomeModel.past(one.item) + " · " + (one.item.tab == .memory || one.item.tab == .cpu ? Amount.memory(one.outcome.freed) : Amount.disk(one.outcome.freed))).font(.system(size: 11)).foregroundStyle(Paper.soft)
                    }
                    Spacer(minLength: 4)
                    if HomeModel.canPutBack(one) { SwiftUI.Button(SlimText.pick("Put back", "改回")) { model.putBack([one]) }.buttonStyle(SoftButton(fill: .black.opacity(0.06), height: 24, radius: 7, size: 12, pad: 10)).disabled(model.busy) }
                    else { Text(SlimText.pick("comes back when needed", "用到会自己重下")).font(.system(size: 11)).foregroundStyle(Paper.faint) }
                }.padding(.horizontal, 9).frame(height: row)
            }
            if model.done.count > 8 { Text(SlimText.pick("and \(model.done.count - 8) more", "还有 \(model.done.count - 8) 项")).font(.system(size: 11.5)).foregroundStyle(Paper.soft).padding(.horizontal, 9).padding(.vertical, 5) }
        }
        .padding(.horizontal, 5).padding(.top, 4).padding(.bottom, 5).frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Tone.green.fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).transition(.opacity.combined(with: .scale(scale: 0.97)))
    }
}

// MARK: - The picture of each page's numbers

struct Figure: View {
    @ObservedObject var model: HomeModel
    @ObservedObject var live: LiveReadings
    let page: HomePage
    private var tone: Tone { page.tone }

    private struct Slice: Identifiable { let id: String; var name: String; var value: Double; var color: Color; var icon: NSImage? }

    var body: some View {
        switch page {
        case .home: home
        case .disk: disk
        case .memory: memory
        case .cpu: cpu
        case .apps: apps
        }
    }
    private func caption(_ left: Text, _ right: Text) -> some View {
        HStack { left; Spacer(minLength: 10); right }.font(.system(size: 12.5)).foregroundStyle(Paper.mid).monospacedDigit().lineLimit(1)
    }
    private func strong(_ text: String) -> Text { Text(text).font(.system(size: 15, weight: .bold)).foregroundColor(tone.title) }
    private func bar(_ slices: [Slice], height: CGFloat) -> some View {
        GeometryReader { space in
            let total = max(1, slices.reduce(0) { $0 + $1.value })
            HStack(spacing: 2) {
                ForEach(slices) { slice in
                    let width = max(0, (space.size.width - CGFloat(slices.count - 1) * 2) * slice.value / total)
                    Rectangle().fill(slice.color).frame(width: width).overlay { if let icon = slice.icon, width > 26 { Image(nsImage: icon).resizable().frame(width: 20, height: 20) } }.help(slice.name)
                }
            }
        }.frame(height: height).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous)).animation(Paper.spring, value: slices.map(\.value))
    }
    private func legend(_ slices: [(String, Color, String?)]) -> some View {
        HStack(spacing: 14) {
            ForEach(slices.indices, id: \.self) { i in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 3).fill(slices[i].1).frame(width: 9, height: 9)
                    Text(slices[i].0).foregroundStyle(Paper.mid)
                    if let value = slices[i].2 { Text(value).fontWeight(.semibold).foregroundStyle(tone.title) }
                }
            }
            Spacer(minLength: 0)
        }.font(.system(size: 11.5)).monospacedDigit().lineLimit(1)
    }

    private var home: some View {
        let total = Double(live.diskTotal), free = Double(live.diskFree), space = Double(model.space)
        return VStack(alignment: .leading, spacing: 8) {
            caption(Text(SlimText.pick("Free on disk now ", "硬盘现在剩 ")) + strong(Amount.disk(live.diskFree)), space > 1e8 ? Text(SlimText.pick("after ", "办完剩 ")) + strong(Amount.disk(live.diskFree + model.space)) : Text(model.reading(.home) ? SlimText.pick("still reading…", "还在看…") : SlimText.pick("all done", "已经办完")))
            bar([Slice(id: "used", name: SlimText.pick("In use", "用着"), value: max(0, total - free - space), color: tone.deep), Slice(id: "back", name: SlimText.pick("Comes back", "这次能腾的"), value: space, color: tone.solid), Slice(id: "free", name: SlimText.pick("Free", "空的"), value: free, color: .white)], height: 26)
            legend([(SlimText.pick("In use", "用着"), tone.deep, nil)] + (space > 1e8 ? [(SlimText.pick("Comes back this time", "这次能腾的"), tone.solid, nil)] : []) + [(SlimText.pick("Free", "空的"), .white, nil)])
        }
    }
    private var disk: some View {
        let apps = Double(model.report?.appsBytes ?? 0), act = model.suggested(.disk).reduce(0.0) { $0 + Double($1.bytes ?? 0) }
        let ask = model.items(.disk).filter { $0.verdict != .act }.reduce(0.0) { $0 + Double($1.bytes ?? 0) }, free = Double(live.diskFree), rest = max(0, Double(live.diskTotal) - free - apps - act - ask)
        let parts: [(String, Double, Color)] = [(SlimText.pick("Safe to clear", "能清掉的"), act, tone.solid), (SlimText.pick("Yours to look at", "要你看的"), ask, Color(hex: 0xe8b64c)), (SlimText.pick("Apps", "应用"), apps, Color(hex: 0xd9679f)), (SlimText.pick("Everything else", "其余在用的"), rest, tone.deep), (SlimText.pick("Free", "空的"), free, .white)]
        return VStack(alignment: .leading, spacing: 9) {
            caption(Text(SlimText.pick("What is on this disk", "这块盘上有什么")), Text(SlimText.pick("free ", "还剩 ")) + strong(Amount.disk(live.diskFree)))
            bar(parts.map { Slice(id: $0.0, name: $0.0 + " " + Amount.disk(UInt64($0.1)), value: $0.1, color: $0.2) }, height: 26)
            legend(parts.dropLast().filter { $0.1 > 0 }.map { ($0.0, $0.2, Amount.disk(UInt64($0.1))) })
        }
    }
    private var memory: some View {
        let list = model.items(.memory).sorted { ($0.memory ?? 0) > ($1.memory ?? 0) }, top = Array(list.prefix(6)), room = Double(live.memoryTotal)
        let all = max(Double(model.memoryNeeded), Double(live.memoryUsed) + Double(live.swap)), full = max(all, room), rest = max(0, all - top.reduce(0.0) { $0 + Double($1.memory ?? 0) })
        let shades = top.enumerated().map { i, item in Slice(id: item.id, name: "\(item.name) \(Amount.memory(item.memory))", value: Double(item.memory ?? 0), color: tone.solid.opacity(0.86 - Double(i) * 0.1), icon: HomeIcon.image(item)) }
        return VStack(alignment: .leading, spacing: 8) {
            caption(Text(SlimText.pick("Who holds it (all need ", "谁占着（一共要 ")) + strong(Amount.memory(UInt64(all))) + Text(SlimText.pick(")", "）")), all > room ? Text(SlimText.pick("past the line: ", "过了线的 ")) + strong(Amount.memory(UInt64(all - room))) + Text(SlimText.pick(" squeezed or on disk", " 压缩着或挤在硬盘上")) : Text(SlimText.pick("everything fits", "现在都装得下")))
            bar(shades + [Slice(id: "rest", name: SlimText.pick("Everything else", "其余的"), value: rest, color: tone.deep), Slice(id: "room", name: SlimText.pick("Free", "空的"), value: full - all, color: .white)], height: 34)
                .overlay(alignment: .leading) { GeometryReader { space in Rectangle().fill(Paper.bad).frame(width: 2, height: 42).offset(x: space.size.width * room / full - 1, y: -4) } }
            HStack { Spacer(minLength: 0); Text(SlimText.pick("\(Int(room / 1_073_741_824)) GB: full from here", "红线是 \(Int(room / 1_073_741_824)) GB，到那儿就满了")).font(.system(size: 11.5)).foregroundStyle(Paper.bad) }
        }
    }
    private var cpu: some View {
        let cores = ProcessInfo.processInfo.processorCount, busy = live.cpu / 100 * Double(cores)
        return VStack(alignment: .leading, spacing: 9) {
            caption(Text(SlimText.pick("\(cores) cores, as if ", "\(cores) 个核，相当于 ")) + strong(String(format: "%.1f", busy)) + Text(SlimText.pick(" were busy", " 个在忙")), Text(""))
            HStack(spacing: 6) {
                ForEach(0..<cores, id: \.self) { i in
                    GeometryReader { space in
                        ZStack(alignment: .bottom) { Rectangle().fill(.white); Rectangle().fill(tone.solid.opacity(0.75)).frame(height: space.size.height * min(1, max(0, busy - Double(i)))) }
                    }.frame(height: 60).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }.animation(Paper.spring, value: busy)
        }
    }
    private var apps: some View {
        let list = model.suggested(.apps), shown = (list.isEmpty ? model.items(.apps).filter { $0.verdict == .keep } : list).sorted { ($0.bytes ?? 0) > ($1.bytes ?? 0) }, ask = model.items(.apps).filter { $0.verdict == .ask }.count
        return VStack(alignment: .leading, spacing: 9) {
            caption(list.isEmpty ? Text(SlimText.pick("These stay", "留下的这些")) : Text(SlimText.pick("These ", "重复的这 ")) + strong("\(list.count)") + Text(SlimText.pick(" repeat another", " 个")), Text(SlimText.pick("\(ask) for you to decide", "\(ask) 个要你定")))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 32), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(shown.prefix(36)) { item in Image(nsImage: HomeIcon.image(item)).resizable().frame(width: 32, height: 32).help(item.name).transition(.scale.combined(with: .opacity)) }
            }.frame(maxHeight: 76, alignment: .top).clipped()
        }
    }
}

// MARK: - Window controller

final class HomeWindowController: NSWindowController, NSWindowDelegate {
    let model: HomeModel
    var closed: (() -> Void)?
    var opened: (() -> Void)?
    init(model: HomeModel, live: LiveReadings, settings: @escaping () -> Void) {
        self.model = model
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = SlimText.pick("LiteGauge", "LiteGauge · 轻仪"); window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .aqua); window.backgroundColor = NSColor(Paper.page); window.minSize = NSSize(width: 1080, height: 640)
        window.isReleasedWhenClosed = false; window.delegate = self; window.collectionBehavior.insert(.fullScreenPrimary)
        let host = NSHostingView(rootView: HomeView(model: model, live: live, settings: settings)); host.sizingOptions = []
        window.contentView = host; model.window = window
        if let screen = NSScreen.main?.visibleFrame { window.setContentSize(NSSize(width: min(1440, screen.width - 60), height: min(900, screen.height - 60))) }
        window.center(); window.setFrameAutosaveName("litegauge.home")
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    /// Somebody can see it: not closed, in the Dock or covered by other windows.
    var onScreen: Bool { window?.isVisible == true && window?.occlusionState.contains(.visible) == true }
    func present(_ page: HomePage? = nil) {
        if let page { model.go(page) }
        NSApp.activate(ignoringOtherApps: true)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        showWindow(nil); window?.makeKeyAndOrderFront(nil)
        opened?()
        model.refreshIfStale()
    }
    /// One page read and drawn at a fixed size in a window that is never shown.
    static func picture(_ page: HomePage, model: HomeModel, live: LiveReadings, size: NSSize = NSSize(width: 1440, height: 900)) -> NSView {
        model.go(page)
        let host = NSHostingView(rootView: HomeView(model: model, live: live)); host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size); host.appearance = NSAppearance(named: .aqua)
        return host
    }
    func windowWillClose(_ notification: Notification) { QuickPreview.shared.close(); closed?() }
}
