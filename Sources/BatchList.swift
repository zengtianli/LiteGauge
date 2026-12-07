import SwiftUI

// 做事的列表页共用的那一套：勾选、连选、整组选、底部动作条、系统先给的建议、能撤销的提示。
// 本人 2026-11-27 评 Docket：“可以 checkbox 勾选，一并处理……批量处理的思路”“更多的智能化，人性化操作”。
// 不带方框、只是能选中能用键盘走的清单（允许清单、快捷键表、冲突总表、任务列表）也在这里：`BatchList(style: .rows(multiple:))`，
// 或者产品自己画的表外面挂 `.batchKeys(…)`、每行挂 `.batchRow(id)`。键盘那一层（`BatchKey` → `BatchCursor.press`）只有一张表，
// 带方框的、不带方框的、产品自己接键的地方共用，不在单款里再手写一份。
// 规矩在产品细则“做事的列表页”一节（~/Dev/tools/cc-home/skills/harness/references/products.md）；
// 接法在同目录 README「BatchList.swift」。产品只给：分组（每组一个颜色）、每行怎么画、能做哪些动作、动作怎么办。
// 这里的类型都带 Batch 前缀，SwiftUI 的常用类型写全名（产品里可能有同名类型）。

// MARK: - 文字（自带中英，产品的字符串表不用加条目）

enum BatchText {
    /// 产品自己在 App 里切语言的，把它换成自己的判断。
    static var chinese: () -> Bool = { (Bundle.main.preferredLocalizations.first ?? "zh").hasPrefix("zh") }
    static func pick(_ zh: String, _ en: String) -> String { chinese() ? zh : en }
    static func picked(_ count: Int) -> String { pick("已选 \(count) 条", "\(count) selected") }
    static func more(_ count: Int) -> String { pick("还有 \(count) 条，这里不列", "\(count) more not listed") }
    static var cancel: String { pick("取消", "Cancel") }
    static var undo: String { pick("撤销", "Undo") }
    static var peek: String { pick("选中看看", "Select to review") }
    static var expand: String { pick("展开", "Show") }
    static var collapse: String { pick("收起", "Hide") }
    static var pickRow: String { pick("勾选这一条（按住 Shift 连选）", "Select this row (Shift-click for a range)") }
    static var pickGroup: String { pick("选这一整组", "Select the whole group") }
    static var preview: String { pick("预览", "Preview") }
    /// 键位提示按产品实际绑了什么拼：没绑的不印。`primary` 是“办这条”绑的键（“⌘↩”“回车”），nil = 只在行上点。
    /// 不带方框的清单传 `pick: false`（没有 X 勾选、Esc 取消），多选的再传 `all: true`；`open` 回车打开、`delete` ⌘⌫、`fold` ←→ 收起展开。
    static func keys(primary: String? = nil, preview: Bool = false, undo: Bool = false, pick: Bool = true, all: Bool? = nil,
                     open: Bool = false, delete: Bool = false, fold: Bool = false) -> String {
        var zh = ["↑↓ 移动"], en = ["↑↓ move"]
        if fold { zh.append("←→ 收起 / 展开"); en.append("←→ fold") }
        if preview { zh.append("空格 预览"); en.append("Space preview") }
        if open { zh.append("↩ 打开"); en.append("↩ open") }
        if let primary { zh.append("\(primary) 办这条"); en.append("\(primary) act") }
        if delete { zh.append("⌘⌫ 删除"); en.append("⌘⌫ delete") }
        if pick { zh.append("X 勾选"); en.append("X select") }
        if all ?? pick { zh.append("⌘A 全选"); en.append("⌘A all") }
        if undo { zh.append("⌘Z 撤销"); en.append("⌘Z undo") }
        if pick { zh.append("Esc 取消"); en.append("Esc clear") }
        return BatchText.pick(zh.joined(separator: "　"), en.joined(separator: "   "))
    }
}

// MARK: - 撤销（⌘Z）

/// 办完的那一步登记进窗口的撤销管理器：⌘Z 和菜单「编辑 → 撤销」都走它，提示条收掉之后也能撤；
/// 写进日历、已经发出去这类撤不了的不登记，提示里明说。产品在 SwiftUI 里取 `@Environment(\.undoManager)`，或用主窗口的 `undoManager`。
@MainActor enum BatchUndo {
    static func register(on manager: UndoManager?, name: String, _ run: @escaping @MainActor () -> Void) {
        guard let manager else { return }
        let box = BatchUndoBox(run)
        // 用选择子登记、把 box 自己当 object 交给撤销管理器留着（它不留 target）。
        // 不用带闭包的泛型 registerUndo：闭包属性带 @MainActor 时撤销那一下会崩（macOS 26 SDK 实测，2026-11-27）
        manager.registerUndo(withTarget: box, selector: #selector(BatchUndoBox.fire(_:)), object: box)
        manager.setActionName(name)
    }
}

@MainActor final class BatchUndoBox: NSObject {
    let run: @MainActor () -> Void
    init(_ run: @escaping @MainActor () -> Void) { self.run = run }
    @objc func fire(_ sender: Any?) { run() }
}

// MARK: - 窗口探针（测试在真窗口里点）

#if os(macOS)
/// 测试在真窗口里点这些控件用的。产品在测试模式里先把 `on` 打开再建窗口：带 batch.* 标识的控件记下自己在窗口里的位置，
/// `click` / `key` 在那个位置投递进程内事件（不动真鼠标和键盘、不抢焦点；窗口可以是透明、排在最后、App 不激活）。
/// 2026-11-27 实测：按钮点得中，Shift 随事件带进去；点行（onTapGesture）、双击合成事件触发不了，测不到。
/// `on` 不开时这里什么都不做。范例：Docket `--click-probe`（Sources/main.swift）与 scripts/test_window_acts.py。
@MainActor enum BatchProbe {
    static var on = false
    static var frames: [String: CGRect] = [:]
    /// 投递的事件要经运行循环派发，按钮动作里的 `NSApp.currentEvent` 才是这一下（带着 Shift）。
    static func pump(_ seconds: Double) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
        }
    }
    /// 点一下标识为 `id` 的控件；它没画出来（不在 frames 里）返回 false。
    @discardableResult static func click(_ id: String, in window: NSWindow, flags: NSEvent.ModifierFlags = []) -> Bool {
        guard let frame = frames[id] else { return false }
        let point = NSPoint(x: frame.midX, y: window.frame.height - frame.midY)  // .global 从窗口左上角量，窗口坐标从左下角
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                 pressure: type == .leftMouseDown ? 1 : 0) else { return false }
            NSApp.postEvent(event, atStart: false); pump(0.06)
        }
        pump(0.3)
        return true
    }
    /// 按一下键：Esc 是 53；⌘Z 是 6 加 `.command`。
    static func key(_ code: UInt16, _ characters: String, in window: NSWindow, flags: NSEvent.ModifierFlags = []) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, characters: characters,
                                            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) {
                NSApp.postEvent(event, atStart: false); pump(0.06)
            }
        }
        pump(0.3)
    }
}
#endif

// MARK: - 滚到哪还在哪

#if os(macOS)
/// 换页签、重画之后滚到哪还在哪（owner-standard 功能表“重画不丢状态”）。SwiftUI 换页是把离开的那页整个销毁，
/// 回来时 ScrollView 是新的、在顶上；这里按名字记下每个滚动区滚到的位置，新的滚动区一挂上窗口就滚回去。
/// 只记在内存里（退出重开从顶上开始）。用法：`.keepScroll("tasks")`，写在 ScrollView 的内容上或 ScrollView / List 外面都行。
@MainActor enum ScrollMemory {
    static var offsets: [String: CGFloat] = [:]
    fileprivate static var live: [String: WeakScroll] = [:]
    fileprivate final class WeakScroll { weak var view: NSScrollView?; init(_ view: NSScrollView) { self.view = view } }
    /// 现在挂着这个名字的滚动区（测试用：滚一下、读回位置）。
    static func view(_ key: String) -> NSScrollView? { live[key]?.view }
}

private struct ScrollKeeper: NSViewRepresentable {
    let key: String
    func makeNSView(context: Context) -> Keeper { Keeper(key: key) }
    func updateNSView(_ view: Keeper, context: Context) { view.rekey(key) }

    final class Keeper: NSView {
        private var key: String
        private weak var scroll: NSScrollView?
        /// 滚回去之前不记：新滚动区刚挂上时在顶上，那一下不能把记着的位置冲掉。
        private var armed = false
        init(key: String) { self.key = key; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func rekey(_ new: String) {
            guard new != key else { return }
            key = new; detach()
            if window != nil { attach(tries: 10) }
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in self?.attach(tries: 10) }
        }
        private func detach() { NotificationCenter.default.removeObserver(self); armed = false; scroll = nil }
        private func later(_ tries: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.attach(tries: tries - 1) }
        }
        /// 写在滚动内容上时就是包着自己的那个；写在外面时找和自己占同一块地方的滚动区（重叠面积除以两者里大的那个，最接近 1 的）。
        private func find() -> NSScrollView? {
            if let inside = enclosingScrollView { return inside }
            guard let window else { return nil }
            let mine = convert(bounds, to: nil)
            var best: (NSScrollView, CGFloat)?
            func walk(_ view: NSView) {
                if let found = view as? NSScrollView {
                    let theirs = found.convert(found.bounds, to: nil)
                    let overlap = theirs.intersection(mine)
                    let larger = max(theirs.width * theirs.height, mine.width * mine.height)
                    let score = overlap.isNull || larger <= 0 ? 0 : overlap.width * overlap.height / larger
                    if score > (best?.1 ?? 0.5) { best = (found, score) }
                }
                view.subviews.forEach(walk)
            }
            if let root = window.contentView { walk(root) }
            return best?.0
        }
        private func attach(tries: Int) {
            guard window != nil, !armed else { return }
            guard let found = find() else { if tries > 0 { later(tries) }; return }
            let clip = found.contentView
            if let want = ScrollMemory.offsets[key], abs(want - clip.bounds.origin.y) > 0.5 {
                // 懒加载的内容一开始没那么高：先滚到够得着的地方，等它长出来再滚
                let reach = max(0, (found.documentView?.frame.height ?? 0) - clip.bounds.height)
                clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: min(want, reach)))
                found.reflectScrolledClipView(clip)
                if reach < want, tries > 0 { later(tries); return }
            }
            scroll = found; armed = true
            ScrollMemory.live[key] = ScrollMemory.WeakScroll(found)
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: clip)
        }
        @objc private func moved() {
            guard armed, window != nil, let clip = scroll?.contentView else { return }
            ScrollMemory.offsets[key] = clip.bounds.origin.y
        }
    }
}
#endif

extension View {
    /// 这个滚动区滚到哪，换页签、重画回来还在哪。名字空着就不记。
    @MainActor @ViewBuilder func keepScroll(_ key: String) -> some View {
        #if os(macOS)
        if key.isEmpty { self } else { background(ScrollKeeper(key: key)) }
        #else
        self
        #endif
    }

    /// batch.* 的辅助功能标识；窗口探针开着时顺带记下这个控件在窗口里的位置。
    @MainActor @ViewBuilder func batchID(_ id: String) -> some View {
        #if os(macOS)
        if BatchProbe.on, !id.isEmpty {
            accessibilityIdentifier(id).background(GeometryReader { geo in
                SwiftUI.Color.clear
                    .onAppear { BatchProbe.frames[id] = geo.frame(in: .global) }
                    .onChange(of: geo.frame(in: .global)) { _, frame in BatchProbe.frames[id] = frame }
                    .onDisappear { BatchProbe.frames[id] = nil }
            })
        } else {
            accessibilityIdentifier(id)
        }
        #else
        accessibilityIdentifier(id)
        #endif
    }
}

// MARK: - 选中了哪些

/// 一页列表里勾了（不带方框时：选中了）哪些行。行号是字符串（任务编号、“人|项目”这类），页面上从上到下的顺序由调用方给。
@MainActor final class BatchSelection: ObservableObject {
    @Published private(set) var picked: Set<String> = []
    /// 上一次点的那行：按住 Shift 再点，从它连选到新点的那行。
    private var anchor: String?
    enum Mark { case none, some, all }

    var count: Int { picked.count }
    var isEmpty: Bool { picked.isEmpty }
    func contains(_ id: String) -> Bool { picked.contains(id) }
    /// 选中的那些，按页面上的先后。
    func ordered(_ order: [String]) -> [String] { order.filter(picked.contains) }

    /// 点一行的方框。`extend`（按住 Shift）时把上次点的那行到这行之间的都勾上；`order` 是页面上看得见的行，从上到下。
    func toggle(_ id: String, in order: [String], extend: Bool = false) {
        if extend, let from = anchor.flatMap({ order.firstIndex(of: $0) }), let to = order.firstIndex(of: id) {
            picked.formUnion(order[min(from, to)...max(from, to)])
        } else if picked.contains(id) { picked.remove(id) } else { picked.insert(id) }
        anchor = id
    }
    /// 不带方框的清单里 ⇧ 点、⇧↑↓：选中换成从连选起点到这一行的这一段，起点不动（再 ⇧ 点别处是从同一个起点重连，照访达）。
    /// 起点没有或已不在页面上时从 `from` 起（没给就是这一行自己）。
    func extend(to id: String, in order: [String], from: String? = nil) {
        let start = anchor.flatMap { order.contains($0) ? $0 : nil } ?? from ?? id
        guard let a = order.firstIndex(of: start), let b = order.firstIndex(of: id) else { set([id]); return }
        picked = Set(order[min(a, b)...max(a, b)]); anchor = start
    }
    /// 组名前的方框是三态：一条没勾、勾了一部分、全勾。
    func mark(of ids: [String]) -> Mark {
        let hit = ids.filter(picked.contains).count
        return hit == 0 ? .none : hit == ids.count ? .all : .some
    }
    /// 点组名前的方框：全勾着就全去掉，否则全勾上。
    func toggleGroup(_ ids: [String]) {
        if mark(of: ids) == .all { picked.subtract(ids) } else { picked.formUnion(ids) }
    }
    /// 系统建议的“选中看看”：换成这一批。
    func set(_ ids: [String]) { picked = Set(ids); anchor = ids.last }
    func selectAll(_ order: [String]) { picked = Set(order) }
    func remove(_ ids: [String]) { picked.subtract(ids) }
    func clear() { picked.removeAll(); anchor = nil }
    /// 数据变了：已经不在页面上的行（办完了、被别处改了）从选中里拿掉。
    func keep(only valid: Set<String>) {
        if !picked.isSubset(of: valid) { picked.formIntersection(valid) }
        if let anchor, !valid.contains(anchor) { self.anchor = nil }
    }

    /// 产品的离屏自检里调：连选、三态、整组、数据变了之后的收敛；键盘那一层（`BatchCursor.selfTest`，batch.nav.* / batch.rows.*）一并在里面。
    static func selfTest() -> [String: Bool] {
        let order = ["a", "b", "c", "d", "e"], s = BatchSelection()
        s.toggle("b", in: order); s.toggle("d", in: order, extend: true)
        let range = s.picked == ["b", "c", "d"]
        let some = s.mark(of: ["a", "b"]) == .some && s.mark(of: ["b", "c"]) == .all && s.mark(of: ["a", "e"]) == .none
        s.toggleGroup(["a", "b"]); let filled = s.picked == ["a", "b", "c", "d"]
        s.toggleGroup(["a", "b"]); let emptied = s.picked == ["c", "d"]
        s.toggle("c", in: order); let single = s.picked == ["d"]
        s.keep(only: ["a", "b"]); let pruned = s.isEmpty
        s.set(["a", "e"]); let setOK = s.picked == ["a", "e"]
        s.selectAll(order); let all = s.picked == Set(order)
        s.remove(["a", "b"]); let removed = s.picked == ["c", "d", "e"]
        s.keep(only: ["a", "b", "c", "d"]); let kept = s.picked == ["c", "d"]
        s.toggle("e", in: order); s.keep(only: ["a", "b", "c", "d"]); s.toggle("a", in: order, extend: true)
        let anchorGone = s.picked == ["a", "c", "d"]  // 连选的起点被拿掉了，Shift 点就只是单点
        s.clear()
        let manager = UndoManager(); manager.groupsByEvent = false
        var undone = false
        manager.beginUndoGrouping(); BatchUndo.register(on: manager, name: "x") { undone = true }; manager.endUndoGrouping()
        manager.undo()
        let groups = [BatchGroup(id: "g1", title: "", ids: ["a", "b", "c"], tint: .gray, cap: 2), BatchGroup(id: "g2", title: "", ids: ["d"], tint: .gray, folds: true)]
        let shut = BatchGroup.visible(groups, open: []) == ["a", "b"], opened = BatchGroup.visible(groups, open: ["g2"]) == ["a", "b", "d"]
        var out = ["batch.range": range, "batch.tristate": some, "batch.group": filled && emptied, "batch.single": single, "batch.prune": pruned && s.isEmpty,
                   "batch.visible": shut && opened, "batch.set_all_remove": setOK && all && removed, "batch.keep_part": kept && anchorGone,
                   "batch.undo": undone,
                   "batch.keys": BatchText.keys().contains("X") && !BatchText.keys().contains(BatchText.pick("空格", "Space"))]
        out.merge(BatchCursor.selfTest()) { $1 }
        return out
    }
}

// MARK: - 方框（选）

/// 行首和组名前的方框。方的是“选”（批量用），和产品自己的圆圈（一点就办完）分开。
struct BatchBox: View {
    let mark: BatchSelection.Mark
    var tint: SwiftUI.Color = .accentColor
    var size: CGFloat = 14
    var help: String = BatchText.pickRow
    /// 给辅助功能和窗口测试按的：行是 batch.box.<行号>，组是 batch.group.<组号>。
    var identifier: String = ""
    /// 参数是点的时候有没有按住 Shift。
    let action: (Bool) -> Void
    @State private var hovering = false
    var body: some View {
        SwiftUI.Button {
            #if os(macOS)
            // 读这一下点击自己带的 Shift（合成的点击也对）；没有当前事件时才看键盘此刻的状态
            action((NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags).contains(.shift))
            #else
            action(false)
            #endif
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(mark == .none ? SwiftUI.Color(nsColor: .controlBackgroundColor).opacity(0.7) : tint)
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(mark == .none ? (hovering ? tint : SwiftUI.Color.primary.opacity(0.28)) : tint, lineWidth: 1.5)
                if mark == .all { SwiftUI.Image(systemName: "checkmark").font(.system(size: size * 0.6, weight: .bold)).foregroundStyle(.white) }
                if mark == .some { Capsule().fill(.white).frame(width: size * 0.55, height: 1.8) }
            }.frame(width: size, height: size).padding(3).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(help)
        .batchID(identifier)
        .accessibilityLabel(help).accessibilityValue(mark == .none ? "0" : mark == .all ? "1" : "mixed")
    }
}

// MARK: - 动作、建议

/// 一件能对一批行做的事。`lead` 是动作条上它前面的小字（“改截止”“别的”），用来把动作分段；右键菜单里它前面画一条分隔线。
struct BatchAction: Identifiable, Equatable {
    let id: String
    let title: String
    var lead: String? = nil
    var help: String? = nil
    /// 现在办不了（右键菜单里置灰，动作条上的按钮也灰）。
    var disabled = false
}

/// 系统先挑好的一批：一句话说挑了什么，给一两个照办的动作；本人也可以先“选中看看”。
struct BatchSuggestion: Identifiable, Equatable {
    let id: String
    let text: String
    let ids: [String]
    let actions: [BatchAction]
}

struct BatchSuggestionRow: View {
    let suggestion: BatchSuggestion
    var disabled = false
    let run: (BatchAction) -> Void
    let peek: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            SwiftUI.Image(systemName: "sparkle").font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange)
            SwiftUI.Text(suggestion.text).font(.system(size: 12.5)).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            ForEach(suggestion.actions) { action in
                SwiftUI.Button(action.title) { run(action) }.buttonStyle(.borderedProminent).controlSize(.small).disabled(disabled || action.disabled).help(action.help ?? "")
                    .batchID("batch.suggest.\(suggestion.id).\(action.id)")
            }
            SwiftUI.Button(BatchText.peek) { peek() }.controlSize(.small).batchID("batch.peek.\(suggestion.id)")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(SwiftUI.Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SwiftUI.Color.primary.opacity(0.08)))
    }
}

// MARK: - 底部动作条

/// 勾了至少一条才出现，浮在列表底部：已选几条、能做的动作、取消。
struct BatchBar: View {
    let count: Int
    let actions: [BatchAction]
    var disabled = false
    let run: (BatchAction) -> Void
    let cancel: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            SwiftUI.Text(BatchText.picked(count)).font(.system(size: 12.5, weight: .semibold)).monospacedDigit().lineLimit(1).fixedSize().padding(.trailing, 4)
            ForEach(actions) { action in
                if let lead = action.lead { SwiftUI.Text(lead).font(.system(size: 11)).opacity(0.6).lineLimit(1).fixedSize().padding(.leading, 6) }
                SwiftUI.Button { run(action) } label: {
                    SwiftUI.Text(action.title).font(.system(size: 12.5)).lineLimit(1).fixedSize().padding(.horizontal, 11).padding(.vertical, 4)
                        .background(SwiftUI.Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous)).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(disabled || action.disabled).help(action.help ?? "").batchID("batch.action.\(action.id)")
            }
            SwiftUI.Button { cancel() } label: { SwiftUI.Text(BatchText.cancel).font(.system(size: 12.5)).opacity(0.7).lineLimit(1).fixedSize().padding(.horizontal, 6).padding(.vertical, 4).contentShape(Rectangle()) }
                .buttonStyle(.plain).keyboardShortcut(.cancelAction).batchID("batch.cancel")
        }
        .foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 9)
        .background(SwiftUI.Color(.sRGB, red: 0.17, green: 0.20, blue: 0.25, opacity: 0.96), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
        .accessibilityElement(children: .contain).accessibilityLabel(BatchText.picked(count))
    }
}

// MARK: - 办完的提示（带撤销）

/// 办完说结果（办了几条、还剩几条），能撤销的给「撤销」。产品已有自己的提示条就用自己的，这个给没有的用。
struct BatchToast: View {
    let text: String
    var undo: (() -> Void)? = nil
    var body: some View {
        HStack(spacing: 12) {
            SwiftUI.Text(text).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
            if let undo { SwiftUI.Button(BatchText.undo) { undo() }.buttonStyle(.link).font(.system(size: 12.5, weight: .semibold)).batchID("batch.undo") }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(SwiftUI.Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SwiftUI.Color.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
    }
}

// MARK: - 分组

/// 一组行：一组一个颜色（`fill` 整块的淡色底，`tint` 组名和方框的颜色）。
struct BatchGroup: Identifiable {
    let id: String
    var title: String
    var ids: [String]
    var fill: SwiftUI.Color? = nil
    var tint: SwiftUI.Color
    /// 能收起、默认收着的组（办完的、明天再说的）：不占地方，要看再点开。
    var folds = false
    /// 最多列几条，其余只写“还有 N 条”。
    var cap: Int? = nil
    /// 组名右边的动作（“都照办”）：对这一整组做。
    var actions: [BatchAction] = []
    /// false：不画组名那一行（一串不归组的行，例如 Cadence 里没进折叠组的任务）；这样的组不能收起，键盘也不停在组名上。
    var showsHeader = true

    /// 能收起的组：组名那一行能点开收起，给了 `groupFocus` 时键盘也停得住。
    var foldable: Bool { folds && showsHeader }

    /// 页面上看得见的行，从上到下：键盘上下、Shift 连选、⌘A 都按它。
    static func visible(_ groups: [BatchGroup], open: Set<String>) -> [String] {
        groups.flatMap { group in group.foldable && !open.contains(group.id) ? [] : Array(group.ids.prefix(group.cap ?? group.ids.count)) }
    }
    /// 键盘能停的地方，从上到下：`headers` 时可收起组的组名那一行也算一站（照访达的文件夹行）。
    static func stops(_ groups: [BatchGroup], open: Set<String>, headers: Bool) -> [BatchStop] {
        groups.flatMap { group -> [BatchStop] in
            let rows = visible([group], open: open).map(BatchStop.row)
            return headers && group.foldable ? [.group(group.id)] + rows : rows
        }
    }
    /// 不分组的一张表：一组、不画组名。
    static func flat(_ ids: [String], id: String = "rows") -> BatchGroup {
        BatchGroup(id: id, title: "", ids: ids, tint: .secondary, showsHeader: false)
    }
}

// MARK: - 键盘那一层（按键到动作只有这一张表）

/// 列表认的一下按键。SwiftUI 的按键（KeyPress）和 AppKit 的 NSEvent 都先变成它，再交给 `BatchCursor.press`。
struct BatchKey: Equatable {
    enum Name: Equatable { case up, down, left, right, home, end, enter, space, delete, forwardDelete, escape, text(String) }
    var name: Name
    var command = false
    var shift = false
    var option = false
    var control = false
    /// 按住不放的连发。
    var isRepeat = false

    init(_ name: Name, command: Bool = false, shift: Bool = false, option: Bool = false, control: Bool = false, isRepeat: Bool = false) {
        self.name = name; self.command = command; self.shift = shift; self.option = option; self.control = control; self.isRepeat = isRepeat
    }
    /// SwiftUI 那边：`key` 是哪个键，`characters` 是打出来的字。认不得的键（Tab、翻页、功能键）是 nil，交回窗口。
    init?(key: SwiftUI.KeyEquivalent, characters: String, modifiers: SwiftUI.EventModifiers, isRepeat: Bool = false) {
        let name: Name
        switch key {
        case .upArrow: name = .up
        case .downArrow: name = .down
        case .leftArrow: name = .left
        case .rightArrow: name = .right
        case .home: name = .home
        case .end: name = .end
        case .return: name = .enter
        case .space: name = .space
        // ⌫ 在 SwiftUI 的按键里是 U+007F（和 NSEvent 的字一样），不是 KeyEquivalent.delete（U+0008）：两个都认（2026-11-27 离屏窗口实测）
        case .delete, "\u{7f}": name = .delete
        case .deleteForward: name = .forwardDelete
        case .escape: name = .escape
        default:
            let typed = modifiers.contains(.command) || modifiers.contains(.control) || characters.isEmpty ? String(key.character) : characters
            guard Self.printable(typed) else { return nil }
            name = .text(typed)
        }
        self.init(name, command: modifiers.contains(.command), shift: modifiers.contains(.shift), option: modifiers.contains(.option),
                  control: modifiers.contains(.control), isRepeat: isRepeat)
    }
    init?(_ press: SwiftUI.KeyPress) {
        self.init(key: press.key, characters: press.characters, modifiers: press.modifiers, isRepeat: press.phase == .repeat)
    }
    #if os(macOS)
    /// AppKit 那边（表格的 keyDown、QuickPreview 面板开着时交回来的键）。
    init?(event: NSEvent) {
        guard event.type == .keyDown else { return nil }
        let flags = event.modifierFlags
        let name: Name
        switch event.keyCode {
        case 126: name = .up
        case 125: name = .down
        case 123: name = .left
        case 124: name = .right
        case 115: name = .home
        case 119: name = .end
        case 36, 76: name = .enter
        case 49: name = .space
        case 51: name = .delete
        case 117: name = .forwardDelete
        case 53: name = .escape
        default:
            let typed = (flags.contains(.command) || flags.contains(.control) ? event.charactersIgnoringModifiers : event.characters) ?? ""
            guard Self.printable(typed) else { return nil }
            name = .text(typed)
        }
        self.init(name, command: flags.contains(.command), shift: flags.contains(.shift), option: flags.contains(.option),
                  control: flags.contains(.control), isRepeat: event.isARepeat)
    }
    /// 文本框正在打字（第一响应者是字段编辑器或文本视图）：列表的键一个都不接，空格、⌫、回车、字母照旧归文本框。
    static func typing(_ responder: NSResponder?) -> Bool { responder is NSText }
    #endif
    static func printable(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value) && $0 != " " }
    }
}

/// 键盘停在哪：一行，或可收起组的组名那一行。
enum BatchStop: Hashable { case group(String), row(String) }

/// 列表长什么样。
enum BatchListStyle: Equatable {
    /// 行首方框（默认，做事的列表页）：方框勾的是要一起办的，键盘停的那行另算。
    case checkboxes
    /// 不带方框（只是能选中、能用键盘走的清单）：点哪行选哪行、↑↓ 走到哪选到哪（照访达）；
    /// `multiple` 时 ⌘ 点加减一行、⇧ 点和 ⇧↑↓ 连选、⌘A 全选。选中的那些就是回车以外各个键要办的。
    case rows(multiple: Bool)
    var boxes: Bool { self == .checkboxes }
    var many: Bool { self == .rows(multiple: true) }
}

/// 一下按键要产品办的事（产品给的那几个回调之一）。
enum BatchEffect: Equatable {
    case open(String), primary(String), preview(String), previewGroup(String), delete([String]), copy([String])
}

/// `BatchCursor.press` 的结果：交回窗口、这里办了、要产品办一件事。
enum BatchKeyResult: Equatable { case ignored, handled, run(BatchEffect) }

/// 列表上各个键、点按交给产品的事。没给的那件事就不接那个键（交回窗口）。
struct BatchHandlers {
    /// 办这条：⌘↩ 总是它；`primaryKey` 是另外再绑的键（`.return`，或本人定过的 `.space`）。
    var primary: ((String) -> Void)? = nil
    var primaryKey: SwiftUI.KeyEquivalent? = nil
    /// 空格 = 预览（配 QuickPreview：文件看原件，没有文件的写一页大字）。给了它，空格就不做别的。
    var preview: ((String) -> Void)? = nil
    /// 键盘停在组名那一行时按空格（预览这一组的小结）。
    var previewGroup: ((String) -> Void)? = nil
    /// 回车、双击、⌘↓ = 打开（看详情、打开文件、就地编辑）。
    var open: ((String) -> Void)? = nil
    /// ⌘C：选中的那些，按页面先后（没选就是键盘停着的那行）。
    var copy: (([String]) -> Void)? = nil
    /// ⌘⌫ / ⌘⌦：删除、移除、移到废纸篓这一类，收的是哪几行（同 ⌘C）。能撤回的不弹确认框：办完用 `BatchToast` 说“已… N 项 · 撤销”，
    /// `BatchUndo` 登记进窗口的撤销管理器（⌘Z）；撤不回来的产品自己先问。单按 ⌫ 照访达不接，`deleteOnBackspace` 才接。
    var delete: (([String]) -> Void)? = nil
    var deleteOnBackspace = false
    /// 右键菜单：参数是这一下作用到哪几行（点在选中的行上是选中的全部，点在别的行上只是那一行，照访达），给出菜单项。
    var menu: (([String]) -> [BatchAction])? = nil
    var onMenu: ((BatchAction, [String]) -> Void)? = nil
    /// 打字跳行：每行拿来比的那段字（名称、地址、键名）。有汉字的拼音全拼、首字母也认。只在不带方框的清单里接（带方框的 X 是勾选）。
    var typeSelect: ((String) -> String)? = nil
    /// 引擎在忙：办这条、删除不接（移动、预览、拷贝照常）。
    var disabled = false

    func run(_ effect: BatchEffect) {
        switch effect {
        case .open(let id): open?(id)
        case .primary(let id): primary?(id)
        case .preview(let id): preview?(id)
        case .previewGroup(let id): previewGroup?(id)
        case .delete(let ids): delete?(ids)
        case .copy(let ids): copy?(ids)
        }
    }
}

/// 打字跳行比的是什么：不分大小写、全半角、声调；有汉字的另认拼音全拼和每个字的首字母（“自序”打 zixu 或 zx）。
enum BatchTypeSelect {
    static func fold(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }
    static func keys(_ text: String) -> [String] {
        let plain = fold(text)
        guard text.unicodeScalars.contains(where: { $0.properties.isIdeographic }),
              let latin = text.applyingTransform(.mandarinToLatin, reverse: false) else { return [plain] }
        let words = fold(latin).split(whereSeparator: \.isWhitespace)
        return [plain, words.joined(), String(words.compactMap(\.first))]
    }
}

/// 键盘那一层：一张列表的光标（停在哪一行、哪个组名）、选中、展开随键怎么变，这一下要产品办哪件事。
/// BatchList 和 `.batchKeys` 都只调这里；产品自己接键的地方（QuickPreview 面板开着时交回来的方向键）也拿现在的状态调它。
/// 纯值、不碰界面：自检把键逐个喂进去（`BatchCursor.selfTest`，并在 `BatchSelection.selfTest` 里）。
struct BatchCursor: Equatable {
    /// 键盘停着的行（产品多半也拿它定详情栏显示哪条）。停到组名上时它不变。
    var focus: String? = nil
    /// 键盘停着的组名（可收起的组）；nil = 停在行上。
    var group: String? = nil
    /// 展开了的可收起组。
    var open: Set<String> = []
    /// 停的那行不在了时落回的位置（看得见的行里的第几个）。
    var lastIndex = 0
    /// 打字跳行：这一串打了什么、最后一下在什么时候；停顿超过 `typePause` 秒重新开始。
    var typed = ""
    var typedAt = Date.distantPast
    static let typePause: TimeInterval = 1.0

    func here(_ stops: [BatchStop]) -> BatchStop? {
        if let group, stops.contains(.group(group)) { return .group(group) }
        if let focus, stops.contains(.row(focus)) { return .row(focus) }
        return nil
    }
    /// 一并办哪几行：选中了就是选中的（按页面先后），没选就是键盘停着的那行。不带方框时键盘停在组名上，什么都不办。
    @MainActor func targets(rows: [String], stops: [BatchStop], selection: BatchSelection, style: BatchListStyle) -> [String] {
        let at = here(stops)
        if !style.boxes, case .group? = at { return [] }
        let picked = selection.ordered(rows)
        if !picked.isEmpty { return picked }
        if case .row(let id)? = at { return [id] }
        return []
    }
    /// 右键点在 `id` 上，菜单作用到哪几行：点在选中的行上是选中的全部，点在别的行上只是那一行（照访达）。
    @MainActor static func menuTargets(_ id: String, rows: [String], selection: BatchSelection) -> [String] {
        selection.contains(id) ? selection.ordered(rows) : [id]
    }

    /// 一下按键。`headers`：可收起组的组名那一行停得住、←→ 收起展开（BatchList 给了 `groupFocus` 才开）。
    @MainActor mutating func press(_ key: BatchKey, groups: [BatchGroup], selection: BatchSelection, style: BatchListStyle = .checkboxes,
                                   headers: Bool = false, handlers: BatchHandlers = BatchHandlers(), now: Date = Date()) -> BatchKeyResult {
        let rows = BatchGroup.visible(groups, open: open)
        let stops = BatchGroup.stops(groups, open: open, headers: headers)
        let at = here(stops)
        let plain = !style.boxes
        let row: String? = { if case .row(let id)? = at { return id }; return nil }()
        // 不带方框的清单里，办事的键（回车、空格、⌘↓）按住不连发，移动照走。带方框的回车、⌘↩ 也不连发（按住只算第一下，
        // 主会话 2026-11-28 定，和 WeChatUnrevoke、不带方框的一致）；带方框的空格、⌘↓ 照旧。
        let held = plain && key.isRepeat
        switch key.name {
        case .up, .down:
            let down = key.name == .down
            // ⌘↑ 回到所在组的组名，⌘↓ 进入（组 = 展开并落到第一行，行 = 打开）。带方框、不停组名的列表照旧当 ↑↓。
            if key.command && (headers || plain) {
                return down ? enter(at, groups: groups, selection: selection, style: style, handlers: handlers, held: held) : parent(at, groups: groups, headers: headers)
            }
            if style.many && key.shift { extend(down ? 1 : -1, rows: rows, stops: stops, at: at, selection: selection); return .handled }
            move(down ? 1 : -1, stops: stops, rows: rows, selection: selection, plain: plain)
            return .handled
        case .home, .end:
            guard plain, let to = key.name == .home ? stops.first : stops.last else { return .ignored }
            land(to, rows: rows, selection: selection, plain: plain)
            return .handled
        case .left, .right:
            guard headers else { return .ignored }
            fold(key.name == .right, at: at, groups: groups, selection: selection, plain: plain)
            return .handled
        case .enter:
            guard let at else { return .ignored }
            if key.isRepeat { return .handled }
            if case .group(let id) = at {
                guard !key.command, groups.contains(where: { $0.id == id && $0.foldable }) else { return .ignored }
                toggle(id); return .handled
            }
            guard let row else { return .ignored }
            // ⌘↩ 总是“办这条”：空格给了预览、回车给了打开，办这条也还有一个键（本人 2026-11-27 定空格是预览）
            if key.command { guard handlers.primary != nil, !handlers.disabled else { return .ignored }; return .run(.primary(row)) }
            if handlers.primaryKey == .return, handlers.primary != nil, !handlers.disabled { return .run(.primary(row)) }
            return handlers.open != nil ? .run(.open(row)) : .ignored
        case .space:
            guard let at else { return .ignored }
            if held { return .handled }
            if case .group(let id) = at { return handlers.previewGroup != nil ? .run(.previewGroup(id)) : .ignored }
            guard let row else { return .ignored }
            if handlers.preview != nil { return .run(.preview(row)) }
            guard handlers.primaryKey == .space, handlers.primary != nil, !handlers.disabled else { return .ignored }
            return .run(.primary(row))
        case .escape:
            // 带方框：勾着几条时 Esc 取消勾选。不带方框的不接，交回窗口（关面板、清搜索、返回）。
            guard !plain, !selection.isEmpty else { return .ignored }
            selection.clear(); return .handled
        case .delete, .forwardDelete:
            guard handlers.delete != nil, !handlers.disabled, !key.option, !key.control, !key.shift, key.command || handlers.deleteOnBackspace else { return .ignored }
            let ids = targets(rows: rows, stops: stops, selection: selection, style: style)
            guard !ids.isEmpty else { return .ignored }
            return key.isRepeat ? .handled : .run(.delete(ids))
        case .text(let text):
            let letter = text.lowercased()
            if key.command {
                if letter == "a" {
                    if plain && !style.many { return .ignored }
                    selection.selectAll(rows); return .handled
                }
                guard letter == "c", !key.option, !key.control, !key.shift else { return .ignored }
                let ids = targets(rows: rows, stops: stops, selection: selection, style: style)
                return handlers.copy != nil && !ids.isEmpty ? .run(.copy(ids)) : .ignored
            }
            if key.option || key.control { return .ignored }
            if !plain {
                // 带方框：X 勾选键盘停着的那行（停在组名上就是整组）
                guard letter == "x", !key.shift else { return .ignored }
                switch at {
                case .row(let id)?: selection.toggle(id, in: rows); return .handled
                case .group(let id)?:
                    guard let group = groups.first(where: { $0.id == id }) else { return .ignored }
                    selection.toggleGroup(BatchGroup.visible([group], open: open)); return .handled
                case nil: return .ignored
                }
            }
            guard let label = handlers.typeSelect else { return .ignored }
            typeSelect(text, label: label, stops: stops, groups: groups, rows: rows, at: at, selection: selection, now: now)
            return .handled
        }
    }

    /// 点一行。带方框的：键盘停到这行（勾不勾在方框上）。不带方框的照访达：点 = 只选它；`multiple` 时 ⌘ 点加减这一行、⇧ 点从连选起点连到这行。
    @MainActor mutating func click(_ id: String, command: Bool = false, shift: Bool = false, rows: [String], selection: BatchSelection, style: BatchListStyle) {
        group = nil; focus = id
        if let index = rows.firstIndex(of: id) { lastIndex = index }
        guard !style.boxes else { return }
        if style.many && command { selection.toggle(id, in: rows) }
        else if style.many && shift { selection.extend(to: id, in: rows) }
        else { selection.set([id]) }
    }
    /// 点组名那一行：能收起的组收起或展开；组名停得住时键盘也停到它上面。
    mutating func clickHeader(_ id: String, groups: [BatchGroup], headers: Bool) {
        guard groups.contains(where: { $0.id == id && $0.foldable }) else { return }
        toggle(id)
        if headers { group = id }
    }
    /// 行变了（办完、刷新、收起展开）：选中里拿掉已经不在页面上的行；键盘停的那行走了，落到它原来位置的下一行
    /// （键盘停在组名上时不挪：收起自己那一组是常事）；停的组名没了就回到行上。不带方框时选中跟着落下的那行；
    /// 不带方框时产品给的那行本来就看不见（在收着的组里），不替它换一行（详情栏不跳）。
    @MainActor mutating func settle(old: [String], now: [String], groups: [BatchGroup], selection: BatchSelection, style: BatchListStyle, headers: Bool) {
        selection.keep(only: Set(now))
        if let id = group, !(headers && groups.contains { $0.id == id && $0.foldable }) { group = nil }
        if group == nil, let id = focus, !now.contains(id), style.boxes || old.contains(id) {
            let at = old.firstIndex(of: id) ?? lastIndex
            focus = now.isEmpty ? nil : now[min(at, now.count - 1)]
            if !style.boxes, selection.isEmpty, let landed = focus { selection.set([landed]) }
        }
        if let id = focus, let at = now.firstIndex(of: id) { lastIndex = at }
    }
    /// 产品自己换了键盘停的那行（详情里点了别的、办完自己挑了下一条）：键盘回到行上；不带方框时选中跟过去
    /// （那行本来就在选中里就不动，多选留着）。换成 nil 不清选中，要清自己调 `selection.clear()`。
    @MainActor mutating func follow(_ id: String?, selection: BatchSelection, style: BatchListStyle) {
        focus = id; group = nil
        guard !style.boxes, let id, !selection.contains(id) else { return }
        selection.set([id])
    }

    private mutating func toggle(_ id: String) { if open.contains(id) { open.remove(id) } else { open.insert(id) } }

    @MainActor private mutating func land(_ stop: BatchStop, rows: [String], selection: BatchSelection, plain: Bool) {
        switch stop {
        case .group(let id): group = id
        case .row(let id):
            group = nil; focus = id
            if let index = rows.firstIndex(of: id) { lastIndex = index }
            if plain { selection.set([id]) }
        }
    }
    @MainActor private mutating func move(_ step: Int, stops: [BatchStop], rows: [String], selection: BatchSelection, plain: Bool) {
        guard !stops.isEmpty else { return }
        let index: Int
        if let at = here(stops), let i = stops.firstIndex(of: at) { index = min(max(i + step, 0), stops.count - 1) }
        else if focus == nil && group == nil { index = step > 0 ? 0 : stops.count - 1 }
        else {  // 停的那行不在了：落在它原来的位置，不跳回第一行
            let back = rows.isEmpty ? nil : stops.firstIndex(of: .row(rows[min(lastIndex, rows.count - 1)]))
            index = back ?? min(lastIndex, stops.count - 1)
        }
        land(stops[index], rows: rows, selection: selection, plain: plain)
    }
    @MainActor private mutating func extend(_ step: Int, rows: [String], stops: [BatchStop], at: BatchStop?, selection: BatchSelection) {
        guard case .row(let id)? = at, let i = rows.firstIndex(of: id) else { move(step, stops: stops, rows: rows, selection: selection, plain: true); return }
        let next = rows[min(max(i + step, 0), rows.count - 1)]
        selection.extend(to: next, in: rows, from: id)
        group = nil; focus = next
        if let index = rows.firstIndex(of: next) { lastIndex = index }
    }
    /// ←：组名上收起；行上回到所在组的组名（照访达：展开的文件夹里按 ← 回到文件夹）。→：组名上展开，已展开就进到第一行。
    @MainActor private mutating func fold(_ right: Bool, at: BatchStop?, groups: [BatchGroup], selection: BatchSelection, plain: Bool) {
        switch at {
        case .group(let id)?:
            guard let owner = groups.first(where: { $0.id == id }), owner.foldable else { return }
            if !right { open.remove(id); return }
            if !open.contains(id) { open.insert(id); return }
            if let first = BatchGroup.visible([owner], open: open).first {
                land(.row(first), rows: BatchGroup.visible(groups, open: open), selection: selection, plain: plain)
            }
        case .row(let id)?:
            if !right, let owner = groups.first(where: { $0.foldable && $0.ids.contains(id) }) { group = owner.id }
        case nil: return
        }
    }
    private mutating func parent(_ at: BatchStop?, groups: [BatchGroup], headers: Bool) -> BatchKeyResult {
        guard headers else { return .ignored }
        if case .row(let id)? = at, let owner = groups.first(where: { $0.foldable && $0.ids.contains(id) }) { group = owner.id }
        return .handled
    }
    @MainActor private mutating func enter(_ at: BatchStop?, groups: [BatchGroup], selection: BatchSelection, style: BatchListStyle,
                                           handlers: BatchHandlers, held: Bool) -> BatchKeyResult {
        switch at {
        case .group(let id)?:
            guard let owner = groups.first(where: { $0.id == id }), owner.foldable else { return .handled }
            open.insert(id)
            if let first = BatchGroup.visible([owner], open: open).first {
                land(.row(first), rows: BatchGroup.visible(groups, open: open), selection: selection, plain: !style.boxes)
            }
            return .handled
        case .row(let id)?:
            if held { return .handled }
            return handlers.open != nil ? .run(.open(id)) : .ignored
        case nil: return .ignored
        }
    }
    /// 打几个字跳到第一条对得上的（先比开头，再比包含）；同一个字母连按，在以它开头的几条之间轮着走（照访达）。
    @MainActor private mutating func typeSelect(_ text: String, label: (String) -> String, stops: [BatchStop], groups: [BatchGroup], rows: [String],
                                                at: BatchStop?, selection: BatchSelection, now: Date) {
        if now.timeIntervalSince(typedAt) > Self.typePause { typed = "" }
        typed += text; typedAt = now
        let want = BatchTypeSelect.fold(typed)
        let all: [(BatchStop, [String])] = stops.map { stop in
            switch stop {
            case .row(let id): return (stop, BatchTypeSelect.keys(label(id)))
            case .group(let id): return (stop, BatchTypeSelect.keys(groups.first { $0.id == id }?.title ?? ""))
            }
        }
        var hit = all.first { $0.1.contains { $0.hasPrefix(want) } }?.0
        if hit == nil, let first = want.first, want.allSatisfy({ $0 == first }) {
            let same = all.filter { $0.1.contains { $0.hasPrefix(String(first)) } }.map(\.0)
            if let at, let i = same.firstIndex(of: at) { hit = same[(i + 1) % same.count] } else { hit = same.first }
        }
        if hit == nil { hit = all.first { $0.1.contains { $0.contains(want) } }?.0 }
        if let hit { land(hit, rows: rows, selection: selection, plain: true) }
    }

    /// 键盘那一层的自检（不开窗口、不弹面板）：带方框的键和改之前一样；不带方框的单选、多选；组名停得住、←→ 收起展开；
    /// 行变了之后的收敛；打字跳行（含拼音）；NSEvent 到键的映射；文本框打字时不接。
    @MainActor static func selfTest() -> [String: Bool] {
        var out: [String: Bool] = [:]
        let flat = [BatchGroup.flat(["a", "b", "c"])]
        func handlers(_ primaryKey: SwiftUI.KeyEquivalent? = nil, preview: Bool = true, disabled: Bool = false) -> BatchHandlers {
            var h = BatchHandlers()
            h.primary = { _ in }; h.primaryKey = primaryKey; h.open = { _ in }; h.copy = { _ in }; h.disabled = disabled
            if preview { h.preview = { _ in } }
            return h
        }
        // 1. 带方框（默认）：键和改之前一样
        do {
            let s = BatchSelection(); var c = BatchCursor()
            func p(_ key: BatchKey, _ h: BatchHandlers? = nil) -> BatchKeyResult { c.press(key, groups: flat, selection: s, handlers: h ?? handlers()) }
            let first = p(.init(.down)) == .handled && c.focus == "a"
            _ = p(.init(.down)); _ = p(.init(.down)); _ = p(.init(.down))
            let clamped = c.focus == "c" && c.lastIndex == 2
            let shiftIsMove = p(.init(.up, shift: true)) == .handled && c.focus == "b" && s.isEmpty
            let commandIsMove = p(.init(.down, command: true)) == .handled && c.focus == "c"
            _ = p(.init(.up))
            let space = p(.init(.space)) == .run(.preview("b"))
            let spacePrimary = p(.init(.space), handlers(.space, preview: false)) == .run(.primary("b")) && p(.init(.space), handlers(preview: false)) == .ignored
            let enter = p(.init(.enter)) == .run(.open("b")) && p(.init(.enter, command: true)) == .run(.primary("b"))
            let busy = p(.init(.enter, command: true), handlers(disabled: true)) == .ignored
            let pick = p(.init(.text("x"))) == .handled && s.picked == ["b"] && p(.init(.text("X"), shift: true)) == .ignored
            let esc = p(.init(.escape)) == .handled && s.isEmpty && p(.init(.escape)) == .ignored
            let all = p(.init(.text("a"), command: true)) == .handled && s.picked == ["a", "b", "c"]
            let copy = p(.init(.text("c"), command: true)) == .run(.copy(["a", "b", "c"]))
            let quiet = p(.init(.left)) == .ignored && p(.init(.home)) == .ignored && p(.init(.text("b"))) == .ignored
                && p(.init(.delete, command: true)) == .ignored && p(.init(.text("c"), command: true, option: true)) == .ignored
            // 回车、⌘↩ 按住只算第一下（2026-11-28 起和不带方框的一致）；空格照旧
            let repeats = p(.init(.enter, isRepeat: true)) == .handled && p(.init(.enter, command: true, isRepeat: true)) == .handled
                && p(.init(.enter)) == .run(.open("b")) && p(.init(.space, isRepeat: true)) == .run(.preview("b"))
            out["batch.nav.boxes_unchanged"] = first && clamped && shiftIsMove && commandIsMove && space && spacePrimary && enter && busy && pick && esc && all && copy && quiet && repeats
        }
        // 2. 不带方框、单选：走到哪选到哪；⌘⌫ 删的、⌘C 拷的是这一行；回车按住不连发
        do {
            let s = BatchSelection(); var c = BatchCursor()
            var h = handlers(); h.delete = { _ in }; h.typeSelect = { ["a": "Alpha", "b": "Beta", "c": "自序 Cadence"][$0] ?? "" }
            let style = BatchListStyle.rows(multiple: false)
            func p(_ key: BatchKey, at time: Double = 0) -> BatchKeyResult { c.press(key, groups: flat, selection: s, style: style, handlers: h, now: Date(timeIntervalSince1970: time)) }
            _ = p(.init(.down)); _ = p(.init(.down))
            let follows = c.focus == "b" && s.picked == ["b"]
            let single = p(.init(.text("a"), command: true)) == .ignored && s.picked == ["b"] && p(.init(.up, shift: true)) == .handled && s.picked == ["a"]
            _ = p(.init(.down))
            let escape = p(.init(.escape)) == .ignored && s.picked == ["b"]
            let delete = p(.init(.delete)) == .ignored && p(.init(.delete, command: true)) == .run(.delete(["b"])) && p(.init(.forwardDelete, command: true)) == .run(.delete(["b"]))
                && p(.init(.delete, command: true, isRepeat: true)) == .handled && p(.init(.delete, command: true, shift: true)) == .ignored
            h.deleteOnBackspace = true
            let backspace = p(.init(.delete)) == .run(.delete(["b"]))
            let copy = p(.init(.text("c"), command: true)) == .run(.copy(["b"]))
            let held = p(.init(.enter)) == .run(.open("b")) && p(.init(.enter, isRepeat: true)) == .handled && p(.init(.space, isRepeat: true)) == .handled
            let ends = p(.init(.end)) == .handled && c.focus == "c" && s.picked == ["c"] && p(.init(.home)) == .handled && c.focus == "a"
            out["batch.rows.single"] = follows && single && escape && delete && backspace && copy && held && ends
            // 打字跳行：开头对得上、拼音全拼和首字母、停顿后重新开始、同一个字母连按轮着走
            _ = p(.init(.text("b")), at: 10); let byPrefix = c.focus == "b" && s.picked == ["b"]
            _ = p(.init(.text("z")), at: 20); _ = p(.init(.text("x")), at: 20.3); let byInitials = c.focus == "c"
            _ = p(.init(.text("Z")), at: 30); _ = p(.init(.text("i")), at: 30.2); _ = p(.init(.text("x")), at: 30.4); _ = p(.init(.text("u")), at: 30.6)
            let byPinyin = c.focus == "c" && c.typed == "Zixu"
            _ = p(.init(.text("a")), at: 40); let paused = c.focus == "a" && c.typed == "a"
            _ = p(.init(.text("e")), at: 40.5); let contains = c.focus == "a"  // “ae”开头没有，包含也没有：不动
            h.typeSelect = { ["a": "Alpha", "b": "Apple", "c": "Beta"][$0] ?? "" }
            _ = p(.init(.text("a")), at: 50); _ = p(.init(.text("a")), at: 50.2); let cycles = c.focus == "b"
            _ = p(.init(.text("a")), at: 50.4); let wraps = c.focus == "a"
            out["batch.rows.type_select"] = byPrefix && byInitials && byPinyin && paused && contains && cycles && wraps
        }
        // 3. 不带方框、多选：⌘ 点、⇧ 点、⇧↑↓、⌘A；删、拷、右键作用到选中的那些
        do {
            let s = BatchSelection(); var c = BatchCursor()
            let rows = ["a", "b", "c", "d"], groups = [BatchGroup.flat(rows)], style = BatchListStyle.rows(multiple: true)
            var h = handlers(); h.delete = { _ in }
            func p(_ key: BatchKey) -> BatchKeyResult { c.press(key, groups: groups, selection: s, style: style, handlers: h) }
            c.click("a", rows: rows, selection: s, style: style); c.click("c", shift: true, rows: rows, selection: s, style: style)
            let shiftClick = s.picked == ["a", "b", "c"] && c.focus == "c"
            c.click("b", command: true, rows: rows, selection: s, style: style)
            let commandClick = s.picked == ["a", "c"] && c.focus == "b"
            let acts = p(.init(.delete, command: true)) == .run(.delete(["a", "c"])) && p(.init(.text("c"), command: true)) == .run(.copy(["a", "c"]))
            let menu = BatchCursor.menuTargets("c", rows: rows, selection: s) == ["a", "c"] && BatchCursor.menuTargets("d", rows: rows, selection: s) == ["d"]
            c.click("b", rows: rows, selection: s, style: style)
            let plainClick = s.picked == ["b"]
            _ = p(.init(.down, shift: true)); _ = p(.init(.down, shift: true))
            let grow = s.picked == ["b", "c", "d"] && c.focus == "d"
            _ = p(.init(.up, shift: true)); _ = p(.init(.up, shift: true)); _ = p(.init(.up, shift: true))
            let flip = s.picked == ["a", "b"] && c.focus == "a"  // 起点 b 不动，越过它往上
            let all = p(.init(.text("a"), command: true)) == .handled && s.picked == Set(rows)
            _ = p(.init(.down)); let arrowResets = s.picked == ["b"]
            out["batch.rows.multiple"] = shiftClick && commandClick && acts && menu && plainClick && grow && flip && all && arrowResets
        }
        // 4. 组名停得住：←→ 收起展开、⌘↑ 回组名、⌘↓ 进组、回车收展、空格预览这一组、打字也认组名
        do {
            let s = BatchSelection(); var c = BatchCursor()
            let groups = [BatchGroup(id: "g1", title: "Gamma", ids: ["a", "b"], tint: .gray, folds: true),
                          BatchGroup(id: "g2", title: "Plain", ids: ["c"], tint: .gray),
                          BatchGroup(id: "g3", title: "Delta", ids: ["d"], tint: .gray, folds: true)]
            var h = handlers(); h.previewGroup = { _ in }; h.typeSelect = { $0 }
            let style = BatchListStyle.rows(multiple: false)
            func p(_ key: BatchKey) -> BatchKeyResult { c.press(key, groups: groups, selection: s, style: style, headers: true, handlers: h) }
            let stops = BatchGroup.stops(groups, open: [], headers: true) == [.group("g1"), .row("c"), .group("g3")]
                && BatchGroup.stops(groups, open: [], headers: false) == [.row("c")]
            _ = p(.init(.down)); let onHeader = c.group == "g1" && c.focus == nil && s.isEmpty
            _ = p(.init(.right)); let expanded = c.open == ["g1"] && c.group == "g1"
            _ = p(.init(.right)); let intoFirst = c.group == nil && c.focus == "a" && s.picked == ["a"]
            _ = p(.init(.left)); let backUp = c.group == "g1" && c.focus == "a" && s.picked == ["a"]  // 选中留着（灰）
            let noActOnHeader = p(.init(.text("c"), command: true)) == .ignored && p(.init(.enter, command: true)) == .ignored
            _ = p(.init(.left)); let collapsed = c.open.isEmpty && c.group == "g1"
            let enterToggles = p(.init(.enter)) == .handled && c.open == ["g1"] && p(.init(.space)) == .run(.previewGroup("g1"))
            _ = p(.init(.down)); _ = p(.init(.down)); _ = p(.init(.down)); _ = p(.init(.down))
            let walks = c.group == "g3" && c.focus == "c"
            _ = p(.init(.down, command: true)); let entered = c.open == ["g1", "g3"] && c.focus == "d" && c.group == nil
            _ = p(.init(.up, command: true)); let parent = c.group == "g3"
            _ = p(.init(.text("g"))); let typed = c.group == "g1"
            // 收起自己那一组（键盘在组名上）：停的那行不挪，选中里拿掉看不见的
            c.open = ["g1", "g3"]; c.group = "g1"; c.focus = "a"; s.set(["a"])
            c.open = ["g3"]; c.settle(old: ["a", "b", "c", "d"], now: ["c", "d"], groups: groups, selection: s, style: style, headers: true)
            let foldKeeps = c.focus == "a" && c.group == "g1" && s.isEmpty
            // 键盘在行上、那行办完走了：落到原位置的下一行，选中跟过去；组没了就回到行上
            c.group = nil; c.focus = "c"; s.set(["c"])
            c.settle(old: ["c", "d"], now: ["d"], groups: groups, selection: s, style: style, headers: true)
            let next = c.focus == "d" && s.picked == ["d"]
            c.group = "g9"; c.settle(old: ["d"], now: ["d"], groups: groups, selection: s, style: style, headers: true)
            let gone = c.group == nil
            c.focus = "a"; c.settle(old: ["c"], now: ["c"], groups: groups, selection: s, style: style, headers: true)
            let hiddenStays = c.focus == "a"  // 一出现就在收着的组里：不换行
            var legacy = BatchCursor(focus: "a"); legacy.settle(old: ["c"], now: ["c"], groups: groups, selection: s, style: .checkboxes, headers: false)
            let boxesMove = legacy.focus == "c"  // 带方框的照旧落到看得见的行
            // 带方框的组名上按 X：整组
            let boxes = BatchSelection(); var b = BatchCursor(group: "g1", open: ["g1"])
            let groupPick = b.press(.init(.text("x")), groups: groups, selection: boxes, headers: true) == .handled && boxes.picked == ["a", "b"]
            let noHeaders = b.press(.init(.left), groups: groups, selection: boxes) == .ignored
            out["batch.rows.headers"] = stops && onHeader && expanded && intoFirst && backUp && noActOnHeader && collapsed && enterToggles && walks && entered && parent && typed
            out["batch.rows.settle"] = foldKeeps && next && gone && hiddenStays && boxesMove && groupPick && noHeaders
            // 产品自己换了停的那行：不带方框时选中跟过去，带方框的不动勾选
            var f = BatchCursor(group: "g1"); let picks = BatchSelection(); picks.set(["a", "b"])
            f.follow("b", selection: picks, style: .rows(multiple: true)); let keepsMany = picks.picked == ["a", "b"] && f.group == nil
            f.follow("d", selection: picks, style: .rows(multiple: true)); let moves = picks.picked == ["d"]
            f.follow("a", selection: picks, style: .checkboxes); let boxStays = picks.picked == ["d"] && f.focus == "a"
            var hc = BatchCursor(); hc.clickHeader("g1", groups: groups, headers: true); let headerClick = hc.open == ["g1"] && hc.group == "g1"
            hc.clickHeader("g2", groups: groups, headers: true); let plainHeader = hc.group == "g1"
            out["batch.rows.follow"] = keepsMany && moves && boxStays && headerClick && plainHeader
            // 产品换的那行滚过去：看得见的行才滚；收着的组里的、没有的、nil 不滚（离屏真窗口里滚没滚见 ../test_batch_scroll.swift）
            let shut = BatchGroup.stops(groups, open: [], headers: true), opened = BatchGroup.stops(groups, open: ["g1"], headers: true)
            out["batch.rows.reveal"] = BatchKeysModifier.revealTarget("c", stops: shut) == "c" && BatchKeysModifier.revealTarget("a", stops: shut) == nil
                && BatchKeysModifier.revealTarget("a", stops: opened) == "a" && BatchKeysModifier.revealTarget("zz", stops: opened) == nil
                && BatchKeysModifier.revealTarget(nil, stops: opened) == nil
        }
        // 5. 按键映射：AppKit 的 NSEvent、SwiftUI 的键都变成同一个 BatchKey；文本框打字时不接
        #if os(macOS)
        func event(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags = [], repeated: Bool = false) -> BatchKey? {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                             characters: chars, charactersIgnoringModifiers: chars, isARepeat: repeated, keyCode: code).flatMap(BatchKey.init(event:))
        }
        out["batch.nav.events"] = event(51, "\u{7f}", .command) == BatchKey(.delete, command: true) && event(125, "\u{f701}", [.function, .numericPad]) == BatchKey(.down)
            && event(0, "a", .command) == BatchKey(.text("a"), command: true) && event(36, "\r", repeated: true) == BatchKey(.enter, isRepeat: true)
            && event(49, " ") == BatchKey(.space) && event(117, "\u{f728}") == BatchKey(.forwardDelete) && event(48, "\t") == nil && event(121, "\u{f72d}") == nil
            && BatchKey(key: .downArrow, characters: "", modifiers: .shift) == BatchKey(.down, shift: true)
            && BatchKey(key: "x", characters: "x", modifiers: []) == BatchKey(.text("x")) && BatchKey(key: .tab, characters: "\t", modifiers: []) == nil
            && BatchKey(key: "\u{7f}", characters: "\u{7f}", modifiers: .command) == BatchKey(.delete, command: true)
            // SwiftUI 对 ⌦、方向键这类功能键带着 function 那一位（1 << 6；这个名字 macOS 12 起弃用，写名字会报弃用警告），BatchKey 不看它
            && BatchKey(key: .deleteForward, characters: "\u{f728}", modifiers: SwiftUI.EventModifiers(rawValue: 1 << 6)) == BatchKey(.forwardDelete)
        out["batch.nav.typing"] = BatchKey.typing(NSTextView()) && !BatchKey.typing(NSView()) && !BatchKey.typing(nil)
        #endif
        out["batch.rows.keys_hint"] = !BatchText.keys(pick: false).contains("X") && BatchText.keys(pick: false, all: true).contains("⌘A")
            && BatchText.keys(open: true, delete: true, fold: true).contains("⌘⌫") && BatchTypeSelect.keys("自序").contains("zx")
        return out
    }
}

// MARK: - 列表的键盘和选中（BatchList 用它；产品自己画的表也能挂）

/// 容器（`.batchKeys`）交给每一行（`.batchRow`）、每个组名（`.batchHeader`）的东西：现在停在哪、选了哪些、点了怎么办、右键给什么。
struct BatchRowsContext {
    var style: BatchListStyle
    /// 列表现在有键盘。
    var keyboard: Bool
    var focus: String?
    var group: String?
    var picked: Set<String>
    var click: @MainActor (_ id: String, _ command: Bool, _ shift: Bool) -> Void
    var clickHeader: @MainActor (String) -> Void
    var doubleClick: (@MainActor (String) -> Void)?
    var menu: (@MainActor (String) -> [BatchAction])?
    var runMenu: @MainActor (BatchAction, String) -> Void
}

private struct BatchRowsKey: EnvironmentKey { static var defaultValue: BatchRowsContext? { nil } }
extension EnvironmentValues {
    var batchRows: BatchRowsContext? {
        get { self[BatchRowsKey.self] }
        set { self[BatchRowsKey.self] = newValue }
    }
}

/// 一张列表的键盘：接住按键（按键到动作只走 `BatchCursor.press`）、⌘A / ⌘C 菜单命令、行变了之后的收敛、产品自己换停的那行，
/// 并把“停在哪、选了哪些”交给 `.batchRow` / `.batchHeader`。写在 ScrollView 外面（或装着各行的那一层外面）。
struct BatchKeysModifier: ViewModifier {
    let groups: [BatchGroup]
    @ObservedObject var selection: BatchSelection
    @SwiftUI.Binding var focus: String?
    @SwiftUI.Binding var open: Set<String>
    let groupFocus: SwiftUI.Binding<String?>?
    let style: BatchListStyle
    let handlers: BatchHandlers
    let keyboard: FocusState<Bool>.Binding?
    @FocusState private var ownKeyboard: Bool
    @State private var memo = Memo()
    struct Memo {
        var lastIndex = 0
        var typed = ""
        var typedAt = Date.distantPast
        /// 这一层最后一次见到（或自己写进去）的 focus：和它不一样的就是产品自己换的。
        var seen: String?? = .none
    }

    private var headers: Bool { groupFocus != nil }
    private var rows: [String] { BatchGroup.visible(groups, open: open) }
    private var stops: [BatchStop] { BatchGroup.stops(groups, open: open, headers: headers) }

    private func cursor() -> BatchCursor {
        BatchCursor(focus: focus, group: groupFocus?.wrappedValue, open: open, lastIndex: memo.lastIndex, typed: memo.typed, typedAt: memo.typedAt)
    }
    private func adopt(_ next: BatchCursor) {
        if next.focus != focus { memo.seen = .some(next.focus); focus = next.focus }
        if let groupFocus, groupFocus.wrappedValue != next.group { groupFocus.wrappedValue = next.group }
        if next.open != open { open = next.open }
        if memo.lastIndex != next.lastIndex || memo.typed != next.typed || memo.typedAt != next.typedAt {
            memo.lastIndex = next.lastIndex; memo.typed = next.typed; memo.typedAt = next.typedAt
        }
    }
    static func scrollID(_ stop: BatchStop) -> String {
        switch stop {
        case .row(let id): return id
        case .group(let id): return "batch.header." + id
        }
    }
    /// 产品自己换了停的那行（查找跳到第几处、点了搜索结果、加完一条停在新的那条）：滚到哪。
    /// 那行现在看得见（不在收着的组里）才滚，滚的是让它整行露出来的最小距离；看不见的、换成没有的不滚。
    static func revealTarget(_ focus: String?, stops: [BatchStop]) -> String? {
        guard let focus, stops.contains(.row(focus)) else { return nil }
        return scrollID(.row(focus))
    }

    private func press(_ key: BatchKey, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        #if os(macOS)
        if BatchKey.typing(NSApp.keyWindow?.firstResponder) { return .ignored }
        #endif
        var next = cursor()
        let before = next.here(stops)
        let result = next.press(key, groups: groups, selection: selection, style: style, headers: headers, handlers: handlers)
        adopt(next)
        guard result != .ignored else { return .ignored }
        if let after = next.here(BatchGroup.stops(groups, open: next.open, headers: headers)),
           after != before || key.name == .up || key.name == .down { proxy.scrollTo(Self.scrollID(after)) }
        if case .run(let effect) = result { handlers.run(effect) }
        return .handled
    }

    private func context(_ bind: FocusState<Bool>.Binding) -> BatchRowsContext {
        let rows = self.rows
        return BatchRowsContext(
            style: style, keyboard: bind.wrappedValue, focus: focus, group: groupFocus?.wrappedValue, picked: selection.picked,
            click: { id, command, shift in
                var next = cursor(); next.click(id, command: command, shift: shift, rows: rows, selection: selection, style: style); adopt(next)
                bind.wrappedValue = true
            },
            clickHeader: { id in
                var next = cursor(); next.clickHeader(id, groups: groups, headers: headers); adopt(next)
                if headers { bind.wrappedValue = true }
            },
            doubleClick: handlers.open.map { open in { id in
                var next = cursor(); next.click(id, rows: rows, selection: selection, style: style); adopt(next)
                open(id)
            } },
            menu: handlers.menu.map { menu in { id in menu(BatchCursor.menuTargets(id, rows: rows, selection: selection)) } },
            runMenu: { action, id in handlers.onMenu?(action, BatchCursor.menuTargets(id, rows: rows, selection: selection)) })
    }

    func body(content: Content) -> some View {
        let bind = keyboard ?? $ownKeyboard
        ScrollViewReader { proxy in
            content
                .focusable().focused(bind).focusEffectDisabled()
                .onKeyPress(phases: [.down, .repeat]) { press in BatchKey(press).map { self.press($0, proxy) } ?? .ignored }
                #if os(macOS)
                .onCommand(#selector(NSResponder.selectAll(_:))) { _ = self.press(BatchKey(.text("a"), command: true), proxy) }
                .onCommand(#selector(NSText.copy(_:))) { _ = self.press(BatchKey(.text("c"), command: true), proxy) }
                #endif
                // 收敛不靠“行序变了”：列表刚出现（换页回来）时也按现在看得见的行收一次
                .onChange(of: rows, initial: true) { old, now in
                    var next = cursor(); next.settle(old: old, now: now, groups: groups, selection: selection, style: style, headers: headers); adopt(next)
                }
                .onChange(of: focus, initial: true) { _, _ in
                    let now = focus
                    guard memo.seen != .some(now) else { return }
                    let first = memo.seen == nil
                    memo.seen = .some(now)
                    var next = cursor()
                    if first {  // 刚出现：不带方框时选中对上产品给的那行（看得见才选），别的不动
                        if !style.boxes, next.group == nil, let now, rows.contains(now), !selection.contains(now) { selection.set([now]) }
                    } else { next.follow(now, selection: selection, style: style) }
                    adopt(next)
                    // 产品自己换的行滚过去（IPSafer 原来外面包一层 ScrollViewReader 自己滚）；刚出现时不滚，照旧停在原处
                    if !first, let target = Self.revealTarget(now, stops: stops) { proxy.scrollTo(target) }
                }
                .environment(\.batchRows, context(bind))
        }
    }
}

/// 一行：底色（选中的淡色整块、不描边；带方框的照旧）、点（⌘ / ⇧ 照访达）、双击打开、右键菜单、滚动定位用的 id。
struct BatchRowModifier: ViewModifier {
    let id: String
    @Environment(\.batchRows) private var rows
    func body(content: Content) -> some View {
        if let ctx = rows {
            let picked = ctx.picked.contains(id)
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            if ctx.style.boxes {
                content
                    .background(SwiftUI.Color(nsColor: .controlBackgroundColor).opacity(picked ? 0.95 : ctx.focus == id ? (ctx.keyboard && ctx.group == nil ? 0.8 : 0.6) : 0), in: shape)
                    .overlay(shape.strokeBorder(SwiftUI.Color.primary.opacity(picked ? 0.14 : 0)))
                    .contentShape(Rectangle())
                    .onTapGesture { ctx.click(id, false, false) }
                    .simultaneousGesture(TapGesture(count: 2).onEnded { ctx.doubleClick?(id) })
                    .batchMenu(id, ctx)
                    .id(id)
            } else {
                // 键盘在这张表上、停在行上时是淡的强调色；键盘不在（或停在组名上）时退成灰（照访达的非活动选中）
                let active = ctx.keyboard && ctx.group == nil
                content
                    .background(picked ? (active ? SwiftUI.Color.accentColor.opacity(0.18) : SwiftUI.Color.primary.opacity(0.08)) : SwiftUI.Color.clear, in: shape)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        #if os(macOS)
                        let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
                        ctx.click(id, flags.contains(.command), flags.contains(.shift))
                        #else
                        ctx.click(id, false, false)
                        #endif
                    }
                    .simultaneousGesture(TapGesture(count: 2).onEnded { ctx.doubleClick?(id) })
                    .batchMenu(id, ctx)
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(picked ? .isSelected : [])
                    .batchID("batch.row.\(id)")
                    .id(id)
            }
        } else {
            content
        }
    }
}

/// 组名那一行：点了收起 / 展开（能收起的组），组名停得住时键盘停在它上面会亮。
struct BatchHeaderModifier: ViewModifier {
    let group: String
    @Environment(\.batchRows) private var rows
    func body(content: Content) -> some View {
        if let ctx = rows {
            let here = ctx.group == group
            let tapped = content
                .background(here ? (ctx.keyboard ? SwiftUI.Color.accentColor.opacity(0.18) : SwiftUI.Color.primary.opacity(0.08)) : SwiftUI.Color.clear,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture { ctx.clickHeader(group) }
            if ctx.style.boxes {
                tapped.id(BatchKeysModifier.scrollID(.group(group)))
            } else {
                tapped.accessibilityElement(children: .contain).accessibilityAddTraits(here ? [.isHeader, .isSelected] : .isHeader)
                    .batchID("batch.header.\(group)").id(BatchKeysModifier.scrollID(.group(group)))
            }
        } else {
            content
        }
    }
}

private extension View {
    @MainActor @ViewBuilder func batchMenu(_ id: String, _ ctx: BatchRowsContext) -> some View {
        if let menu = ctx.menu {
            let items = menu(id)
            contextMenu {
                ForEach(items.indices, id: \.self) { index in
                    let action = items[index]
                    if index > 0, action.lead != nil { SwiftUI.Divider() }
                    SwiftUI.Button(action.title) { ctx.runMenu(action, id) }.disabled(action.disabled)
                }
            }
        } else {
            self
        }
    }
}

extension View {
    /// 产品自己画的一张表接上列表的键盘和选中：写在 ScrollView（或装着各行的那一层）外面，每行再写 `.batchRow(id)`，组名写 `.batchHeader(组号)`。
    /// 默认不带方框、单选；`groupFocus` 给了，可收起组的组名那一行停得住、←→ 收起展开。`keyboard` 给了，产品能自己把键盘交给这张表（进页面时）。
    func batchKeys(groups: [BatchGroup], selection: BatchSelection, focus: SwiftUI.Binding<String?>, open: SwiftUI.Binding<Set<String>> = .constant([]),
                   groupFocus: SwiftUI.Binding<String?>? = nil, style: BatchListStyle = .rows(multiple: false), handlers: BatchHandlers = BatchHandlers(),
                   keyboard: FocusState<Bool>.Binding? = nil) -> some View {
        modifier(BatchKeysModifier(groups: groups, selection: selection, focus: focus, open: open, groupFocus: groupFocus, style: style, handlers: handlers, keyboard: keyboard))
    }
    /// 不分组的一张表（Tally 的 Claude 表、Chapter 总览这类）。
    func batchKeys(rows: [String], selection: BatchSelection, focus: SwiftUI.Binding<String?>, style: BatchListStyle = .rows(multiple: false),
                   handlers: BatchHandlers = BatchHandlers(), keyboard: FocusState<Bool>.Binding? = nil) -> some View {
        batchKeys(groups: [.flat(rows)], selection: selection, focus: focus, style: style, handlers: handlers, keyboard: keyboard)
    }
    /// 一行（写在这一行的边距之后）：选中的底色、点、双击、右键、滚动定位。
    func batchRow(_ id: String) -> some View { modifier(BatchRowModifier(id: id)) }
    /// 组名那一行。
    func batchHeader(_ group: String) -> some View { modifier(BatchHeaderModifier(group: group)) }
}

// MARK: - 分组的列表

/// 分组、能用键盘走完的列表。默认每行前面是方框（选），后面是产品自己画的那一行（产品的圆圈、标签、行尾按钮都在里面）；
/// `style: .rows(multiple:)` 是不带方框的清单。组名那一行默认是组名和条数，产品要自己画就再给 `header:`（`{ group, isOpen in … }`）。
struct BatchList<Row: View, Header: View>: View {
    let groups: [BatchGroup]
    @ObservedObject var selection: BatchSelection
    /// 键盘停在哪一行（也是点了哪一行看详情）。
    @SwiftUI.Binding var focus: String?
    /// 展开了的可收起组。
    @SwiftUI.Binding var open: Set<String>
    let handlers: BatchHandlers
    var onGroupAction: ((BatchGroup, BatchAction) -> Void)?
    /// 勾了几条、底部动作条浮出来时，列表底下留出这么高，最后几行能滚到动作条上面。
    var barSpace: CGFloat
    /// 给个名字，换页签回来这张列表还停在滚到的地方（见 `keepScroll`）。
    var scrollKey: String
    /// `.checkboxes`（默认）行首方框；`.rows(multiple:)` 不带方框的清单（见 `BatchListStyle`）。
    var style: BatchListStyle
    /// 给了它，可收起组的组名那一行键盘停得住（停在组名上时它是组号、`focus` 不变）：←→ 收起展开，⌘↑ 回组名，⌘↓ 进组，回车收展。
    var groupFocus: SwiftUI.Binding<String?>?
    /// 产品要自己把键盘交给这张列表（进页面时、点了搜索结果后）就给自己的 `@FocusState`。
    var keyboard: FocusState<Bool>.Binding?
    let row: (String) -> Row
    var header: ((BatchGroup, Bool) -> Header)?
    @FocusState private var focused: Bool

    init(groups: [BatchGroup], selection: BatchSelection, focus: SwiftUI.Binding<String?>, open: SwiftUI.Binding<Set<String>>,
         onPrimary: ((String) -> Void)? = nil, primaryKey: SwiftUI.KeyEquivalent? = nil, onPreview: ((String) -> Void)? = nil,
         onOpen: ((String) -> Void)? = nil, onCopy: (([String]) -> Void)? = nil, onGroupAction: ((BatchGroup, BatchAction) -> Void)? = nil,
         disabled: Bool = false, barSpace: CGFloat = 64, scrollKey: String = "", style: BatchListStyle = .checkboxes,
         groupFocus: SwiftUI.Binding<String?>? = nil, keyboard: FocusState<Bool>.Binding? = nil, onPreviewGroup: ((String) -> Void)? = nil,
         onDelete: (([String]) -> Void)? = nil, deleteOnBackspace: Bool = false, menu: (([String]) -> [BatchAction])? = nil,
         onMenu: ((BatchAction, [String]) -> Void)? = nil, typeSelect: ((String) -> String)? = nil,
         @ViewBuilder row: @escaping (String) -> Row, @ViewBuilder header: @escaping (BatchGroup, Bool) -> Header) {
        let handlers = BatchHandlers(primary: onPrimary, primaryKey: primaryKey, preview: onPreview, previewGroup: onPreviewGroup,
                                     open: onOpen, copy: onCopy, delete: onDelete, deleteOnBackspace: deleteOnBackspace,
                                     menu: menu, onMenu: onMenu, typeSelect: typeSelect, disabled: disabled)
        self.init(groups: groups, selection: selection, focus: focus, open: open, handlers: handlers, onGroupAction: onGroupAction,
                  barSpace: barSpace, scrollKey: scrollKey, style: style, groupFocus: groupFocus, keyboard: keyboard, row: row, header: header)
    }

    init(groups: [BatchGroup], selection: BatchSelection, focus: SwiftUI.Binding<String?>, open: SwiftUI.Binding<Set<String>>,
         handlers: BatchHandlers, onGroupAction: ((BatchGroup, BatchAction) -> Void)? = nil, barSpace: CGFloat = 64,
         scrollKey: String = "", style: BatchListStyle = .checkboxes, groupFocus: SwiftUI.Binding<String?>? = nil,
         keyboard: FocusState<Bool>.Binding? = nil, @ViewBuilder row: @escaping (String) -> Row,
         @ViewBuilder header: @escaping (BatchGroup, Bool) -> Header) {
        self.groups = groups; self._selection = ObservedObject(wrappedValue: selection); self._focus = focus; self._open = open
        self.handlers = handlers; self.onGroupAction = onGroupAction; self.barSpace = barSpace; self.scrollKey = scrollKey
        self.style = style; self.groupFocus = groupFocus; self.keyboard = keyboard; self.row = row; self.header = header
    }

    private var order: [String] { BatchGroup.visible(groups, open: open) }
    private func takeKeyboard() { if let keyboard { keyboard.wrappedValue = true } else { focused = true } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(groups) { group in block(group) }
            }.padding(10).keepScroll(scrollKey)
        }
        .contentMargins(.bottom, style.boxes && !selection.isEmpty ? barSpace : 0, for: .scrollContent)
        .batchKeys(groups: groups, selection: selection, focus: $focus, open: $open, groupFocus: groupFocus, style: style, handlers: handlers,
                   keyboard: keyboard ?? $focused)
    }

    @ViewBuilder private func block(_ group: BatchGroup) -> some View {
        let shut = group.foldable && !open.contains(group.id)
        let shown = shut ? [] : Array(group.ids.prefix(group.cap ?? group.ids.count))
        let boxes = style.boxes
        LazyVStack(alignment: .leading, spacing: 2) {
            if group.showsHeader {
                HStack(spacing: 7) {
                    if boxes && !shut {
                        BatchBox(mark: selection.mark(of: shown), tint: group.tint, help: BatchText.pickGroup, identifier: "batch.group.\(group.id)") { _ in selection.toggleGroup(shown); takeKeyboard() }
                    }
                    if let header {
                        header(group, !shut)
                    } else {
                        SwiftUI.Text(group.title).font(.system(size: 13, weight: .bold)).foregroundStyle(group.tint)
                        SwiftUI.Text("\(group.ids.count)").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if !shut {
                        ForEach(group.actions) { action in
                            SwiftUI.Button(action.title) { onGroupAction?(group, action) }.controlSize(.small).disabled(handlers.disabled || action.disabled).help(action.help ?? "")
                                .batchID("batch.groupaction.\(group.id).\(action.id)")
                        }
                    }
                    if header == nil && group.folds {
                        SwiftUI.Text((shut ? BatchText.expand : BatchText.collapse) + (shut ? " ▸" : " ▾")).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 6).padding(.top, 5).padding(.bottom, shut ? 5 : 3)
                .batchHeader(group.id)
            }
            ForEach(shown, id: \.self) { id in
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    if boxes {
                        BatchBox(mark: selection.contains(id) ? .all : .none, tint: group.tint, identifier: "batch.box.\(id)") { extend in selection.toggle(id, in: order, extend: extend); focus = id; takeKeyboard() }
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 5 }
                    }
                    row(id).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 5).padding(.vertical, 4)
                .batchRow(id)
            }
            if !shut, let cap = group.cap, group.ids.count > cap {
                SwiftUI.Text(BatchText.more(group.ids.count - cap)).font(.system(size: 11.5)).foregroundStyle(.secondary).padding(.horizontal, 9).padding(.vertical, 4)
            }
        }
        .padding(6)
        .background(group.fill ?? SwiftUI.Color.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

extension BatchList where Header == EmptyView {
    init(groups: [BatchGroup], selection: BatchSelection, focus: SwiftUI.Binding<String?>, open: SwiftUI.Binding<Set<String>>,
         handlers: BatchHandlers, onGroupAction: ((BatchGroup, BatchAction) -> Void)? = nil, barSpace: CGFloat = 64,
         scrollKey: String = "", style: BatchListStyle = .checkboxes, groupFocus: SwiftUI.Binding<String?>? = nil,
         keyboard: FocusState<Bool>.Binding? = nil, @ViewBuilder row: @escaping (String) -> Row) {
        self.init(groups: groups, selection: selection, focus: focus, open: open, handlers: handlers, onGroupAction: onGroupAction,
                  barSpace: barSpace, scrollKey: scrollKey, style: style, groupFocus: groupFocus, keyboard: keyboard, row: row,
                  header: { _, _ in EmptyView() })
        self.header = nil
    }

    /// 组名那一行用自带的（组名、条数、收起展开）。
    init(groups: [BatchGroup], selection: BatchSelection, focus: SwiftUI.Binding<String?>, open: SwiftUI.Binding<Set<String>>,
         onPrimary: ((String) -> Void)? = nil, primaryKey: SwiftUI.KeyEquivalent? = nil, onPreview: ((String) -> Void)? = nil,
         onOpen: ((String) -> Void)? = nil, onCopy: (([String]) -> Void)? = nil, onGroupAction: ((BatchGroup, BatchAction) -> Void)? = nil,
         disabled: Bool = false, barSpace: CGFloat = 64, scrollKey: String = "", style: BatchListStyle = .checkboxes,
         groupFocus: SwiftUI.Binding<String?>? = nil, keyboard: FocusState<Bool>.Binding? = nil, onPreviewGroup: ((String) -> Void)? = nil,
         onDelete: (([String]) -> Void)? = nil, deleteOnBackspace: Bool = false, menu: (([String]) -> [BatchAction])? = nil,
         onMenu: ((BatchAction, [String]) -> Void)? = nil, typeSelect: ((String) -> String)? = nil,
         @ViewBuilder row: @escaping (String) -> Row) {
        self.init(groups: groups, selection: selection, focus: focus, open: open, onPrimary: onPrimary, primaryKey: primaryKey, onPreview: onPreview,
                  onOpen: onOpen, onCopy: onCopy, onGroupAction: onGroupAction, disabled: disabled, barSpace: barSpace, scrollKey: scrollKey, style: style,
                  groupFocus: groupFocus, keyboard: keyboard, onPreviewGroup: onPreviewGroup, onDelete: onDelete, deleteOnBackspace: deleteOnBackspace,
                  menu: menu, onMenu: onMenu, typeSelect: typeSelect, row: row, header: { _, _ in EmptyView() })
        self.header = nil
    }
}
