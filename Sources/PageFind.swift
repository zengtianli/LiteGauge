// PageFind · 页内查找（共享原版：~/Dev/tools/dev/lib/tools/macapp/swift-shared/PageFind.swift，
// 由 vendor-lifecycle.py --find 分发到各产品；不要在产品里改副本）。网页侧是 ../web-shared/find.js。
//
// 本人 2026-11-03（Lookback 把 ⌘F 绑成了跳去全局搜索）：“耽误事……参考苹果备忘录，它就很清楚，什么是全局搜索，什么是本文件搜索”。
// 所以（~/Apps/docs/owner-standard.md 第 6 条）：⌘F 找当前这一页，⌥⌘F 才是找全部，⌘G / ⇧⌘G 下一处 / 上一处，Esc 关。
// ⌘F 不换页、不跳去别的页签；当前页没有可找的东西，菜单变灰。抽自 Lookback 的 FindBar.swift。
//
// 产品给两样：现在找的是谁（target），找全部怎么办（searchAll，可以没有）。
//   let find = PageFindModel()
//   find.target = PageFindWeb(webView)                       // 网页（WKWebView）：高亮全部、当前那处换色并滚到中间
//   find.target = PageFindRows(matches: { q in 命中几处 }, show: { i in 滚到并选中第 i 处；i < 0 = 清掉 })   // 原生列表、对话
//   find.target = nil                                         // 这一页没有可找的：菜单变灰
//   find.target = PageFindHandover(field: { 光标进本页搜索框 })    // 本页自己就是边打边筛的搜索框：⌘F、⌘G 都是光标进去，不开共享查找条
//   find.target = PageFindHandover(textView: { 编辑器 })          // 文字编辑器（usesFindBar）用它自己的系统查找条：直接转给它，不挪光标
// 查找条：
//   SwiftUI   PageFindBar(model: find) 放在页面顶上（find.active 时显示）
//   AppKit    PageFindAccessory.install(in: window, model: find)   // 标题栏下面一条，开着才占地方
// 菜单和键：
//   AppKit    let c = PageFindController(model: find, window: window); c.searchAll = { … }
//             editMenu.addItem(.separator()); c.menuItems().forEach(editMenu.addItem)   // 查找… ⌘F、查找下一个 ⌘G、查找上一个 ⇧⌘G、（全部里查找… ⌥⌘F）
//   SwiftUI   .commands { PageFindCommands(model: find, searchAll: { … }) }
//   ⌥⌘F 那一项要叫别的字（Chapter“搜索全部产品…”）：PageFindController(model:window:searchAllTitle:) 或 c.searchAllTitle = …；
//             SwiftUI PageFindCommands(model:searchAll:searchAllTitle:)。不给照旧是“全部里查找…”，不要拿到菜单项再改字。
// 菜单和键只管查找条所在的那个窗口：设置窗口、另一个窗口在前面时按 ⌘F，不会把后面主窗口的查找条打开
// （查找条自己记下所在窗口 `model.window`；那个窗口里有用系统查找条的文本框就转给它，没有就不做事）。
// 纯文字编辑器（NSTextView）用系统自己的查找条：textView.usesFindBar = true、isIncrementalSearchingEnabled = true；
// 焦点在这样的文本框里、或在它的系统查找条的输入框里（刚按过 ⌘F 正在打字）时，上面的菜单项自动转给它（performTextFinderAction，
// 不挪光标：在查找条里按 ⌘G 光标还在查找条里），不用产品分两套菜单。焦点在别处（侧栏）时按 ⌘F 也要开编辑器的查找条，
// 就把这一页的 target 设成 PageFindHandover(textView:)。
// ⌘G 因此是保留键：产品自己的功能不要占（AppShortcuts 录制时拒收）。
// 产品 `--self-test` 里并入 `PageFind.selfTest()`；网页那一层另有 `PageFind.selfTestWeb { checks in … }`（离屏 WKWebView，不上屏）。
import AppKit
import Combine
import SwiftUI
import WebKit

/// 能被查找的东西。`query` 为空 = 清掉高亮；`direction` 1 下一处、-1 上一处、0 就地重找。回报（第几处，共几处），没有就是 (0, 0)。
/// 找得慢的（查后端）可以晚点才回报，没回报之前查找条写“正在找…”。
protocol PageFindTarget: AnyObject {
    func pageFind(_ query: String, direction: Int, done: @escaping (_ current: Int, _ total: Int) -> Void)
    /// 下一处在屏幕上是往上走的（聊天记录：第 1 处是最新的，回车往更早）：上下箭头跟着对调，箭头指哪就往哪走。
    var forwardGoesUp: Bool { get }
}
extension PageFindTarget { var forwardGoesUp: Bool { false } }

enum PageFindText {
    static func chinese() -> Bool { (Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "zh").hasPrefix("zh") }
    static func pick(_ zh: String, _ en: String) -> String { chinese() ? zh : en }
    static var find: String { pick("查找", "Find") }
    static var findMenu: String { pick("查找…", "Find…") }
    static var next: String { pick("查找下一个", "Find Next") }
    static var previous: String { pick("查找上一个", "Find Previous") }
    static var all: String { pick("全部里查找…", "Find in All…") }
    /// ⌥⌘F 那一项菜单上的字：产品给了（非空）就用产品的（Chapter“搜索全部产品…”），不给是“全部里查找…”
    static func allTitle(_ custom: String?) -> String { custom.flatMap { $0.isEmpty ? nil : $0 } ?? all }
    static var none: String { pick("没有找到", "Not found") }
    static var looking: String { pick("正在找…", "Searching…") }
    static var done: String { pick("完成", "Done") }
    static var closeHelp: String { pick("关掉查找（Esc）", "Close find (Esc)") }
    static var nextHelp: String { pick("下一处（回车 / ⌘G）", "Next (Return / ⌘G)") }
    static var previousHelp: String { pick("上一处（⇧回车 / ⇧⌘G）", "Previous (⇧Return / ⇧⌘G)") }
}

/// 一条查找的状态：开着没有、找什么、第几处 / 共几处。一个窗口（或一页）一份。
final class PageFindModel: ObservableObject {
    @Published var active = false
    @Published var text = ""
    @Published private(set) var current = 0
    @Published private(set) var total = 0
    /// 换了词还没等到回报：上一个词的数不能拿来当这个词的，也还不能说没有
    @Published private(set) var looking = false
    /// 每次要把光标放回查找框时加一（查找条盯着它）
    @Published private(set) var focusTick = 0
    /// 现在找的是谁；这一页没有可找的就是 nil（菜单变灰）。换页时产品重设；换了就按现在的词重找。
    var target: PageFindTarget? {
        didSet {
            guard oldValue !== target else { return }
            if active { oldValue?.pageFind("", direction: 0) { _, _ in } }
            if target == nil || target is PageFindHandover { end() } else if active { run(0) }
        }
    }

    var canFind: Bool { target != nil }
    /// 查找条在哪个窗口（SwiftUI 的查找条自己记，AppKit 的由 PageFindAccessory.install 记；产品也可以直接设）。
    /// 不知道就不拦，和以前一样。
    weak var window: NSWindow?
    /// 菜单和键来的时候问：前面那个窗口是不是查找条所在的窗口。没有钥匙窗口（自检、离屏）算是。
    func isFront(key: NSWindow? = NSApp?.keyWindow) -> Bool {
        guard let window, let key else { return true }
        return key === window
    }
    /// 查找条知道自己在哪个窗口了：开着、而前面是别的窗口（设置窗口里按的 ⌘F），就关掉。
    func adopt(_ found: NSWindow?, key: NSWindow? = NSApp?.keyWindow) {
        guard let found else { return }
        window = found
        if active, !isFront(key: key) { end() }
    }
    /// 菜单和键（SwiftUI 的 PageFindCommands）：前面是别的窗口就不替它找，那个窗口里有用系统查找条的文本框就转给它；
    /// 是自己的窗口，焦点又在用系统查找条的文本框里，也转给文本框。返回这一下落到了谁手里（自检看）。
    @discardableResult
    func menu(_ action: PageFindController.Action, key: NSWindow? = NSApp?.keyWindow) -> String {
        if PageFind.forward(action, in: key ?? window) { return "system" }
        guard isFront(key: key) else { return "other" }
        switch action {
        case .show: begin()
        case .next: step(forward: true)
        case .previous: step(forward: false)
        }
        return "page"
    }
    var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// “3 / 12”、“正在找…”、“没有找到”；没输词时是空的
    var status: String { query.isEmpty ? "" : looking ? PageFindText.looking : total == 0 ? PageFindText.none : "\(current) / \(total)" }
    /// 找完了、真没有（查找条标红）
    var missed: Bool { !query.isEmpty && !looking && total == 0 }
    var forwardGoesUp: Bool { target?.forwardGoesUp ?? false }
    /// 这个箭头按下去是不是“下一处”：往上走的页面，上箭头才是下一处
    func isNext(up: Bool) -> Bool { up == forwardGoesUp }

    /// ⌘F：开查找条、光标进去（已经开着就只是把光标放回去并全选）。`seed`：选中的那几个字，有就先填上。
    func begin(seed: String? = nil) {
        guard canFind else { if !PageFind.silent { NSSound.beep() }; return }
        if let handover = target as? PageFindHandover { handover.hand(.show); return }   // 交给页面自己的：共享查找条不开
        if let seed = seed?.trimmingCharacters(in: .whitespacesAndNewlines), !seed.isEmpty, seed.count <= 80, !seed.contains("\n") { text = seed }
        active = true
        focusTick += 1
        run(0)
    }

    /// 回车、⌘G（forward）和 ⇧回车、⇧⌘G：没开就先开。
    func step(forward: Bool) {
        if let handover = target as? PageFindHandover { handover.hand(forward ? .next : .previous); return }
        guard active else { begin(); return }
        run(forward ? 1 : -1)
    }

    /// 查找框里的字变了：就地重找。
    func textChanged() { if active { run(0) } }

    /// Esc、“完成”：关掉并清高亮；词留着，下次 ⌘F 还在。
    func end() {
        guard active else { return }
        active = false
        current = 0; total = 0; looking = false; asked = ""
        target?.pageFind("", direction: 0) { _, _ in }
    }

    private var ticket = 0
    private var asked = ""
    private func run(_ direction: Int) {
        ticket += 1
        let mine = ticket, q = query
        guard let target else { current = 0; total = 0; looking = false; return }
        if q != asked { asked = q; looking = !q.isEmpty }   // 同一个词走下一处不闪“正在找”
        target.pageFind(q, direction: direction) { [weak self] current, total in
            guard let self, self.ticket == mine, self.active else { return }   // 晚到的旧结果不盖新结果
            self.looking = false
            self.current = total == 0 ? 0 : current
            self.total = total
        }
    }
}

// MARK: - 找的是网页

/// WKWebView 里找：高亮全部命中、当前那处换色并滚到中间；合起来的 <details> 自动展开。`root`：只在这个选择器里找。
final class PageFindWeb: PageFindTarget {
    weak var web: WKWebView?
    var root: String
    init(_ web: WKWebView, root: String = "") { self.web = web; self.root = root }

    func pageFind(_ query: String, direction: Int, done: @escaping (Int, Int) -> Void) {
        guard let web else { done(0, 0); return }
        web.evaluateJavaScript(PageFind.coreScript + "\n__pageFind(\(PageFind.literal(query)), \(direction), \(PageFind.literal(root)));") { result, _ in
            let pair = (result as? [Any])?.compactMap { ($0 as? NSNumber)?.intValue } ?? []
            done(pair.first ?? 0, pair.count > 1 ? pair[1] : 0)
        }
    }
}

// MARK: - 找的是原生列表、对话

/// 原生内容里找：产品说命中几处、第 i 处怎么亮出来（滚到、选中、高亮）。`show(-1)` = 清掉。
/// 词变了从第 1 处起；回车往后一处，到头回到第 1 处。
final class PageFindRows: PageFindTarget {
    private let matches: (String) -> Int
    private let show: (Int) -> Void
    private var query = "", index = -1, count = 0
    init(matches: @escaping (String) -> Int, show: @escaping (Int) -> Void) { self.matches = matches; self.show = show }

    func pageFind(_ query: String, direction: Int, done: @escaping (Int, Int) -> Void) {
        if query.isEmpty {
            self.query = ""; index = -1; count = 0
            show(-1); done(0, 0); return
        }
        let fresh = matches(query)   // 每次重数：列表在后台变了，条数跟着变
        if query != self.query || fresh != count || index < 0 {
            let restart = query != self.query || index < 0
            self.query = query; count = fresh
            index = fresh == 0 ? -1 : restart ? 0 : min(index, fresh - 1)
            if !restart, direction != 0, fresh > 0 { index = (index + direction + fresh) % fresh }
        } else if direction != 0, count > 0 {
            index = (index + direction + count) % count
        }
        show(index)
        done(index + 1, count)
    }
}

// MARK: - 交给页面自己的东西

/// 这一页的 ⌘F、⌘G、⇧⌘G 交给页面自己的东西，不开共享查找条（菜单照样亮着，⌥⌘F 照旧是找全部）。抽自 MacKit 的 PageFindHandoff。
///   PageFindHandover(field: { 光标进本页的搜索框 })   本页本来就是边打边筛的搜索框（MacKit 快捷键页、应用设置页）：三个键都是光标进去
///   PageFindHandover(textView: { 那个编辑器 })        文字编辑器自己的系统查找条（usesFindBar）：⌘F 开它的查找条，⌘G / ⇧⌘G 下一处 / 上一处。
///                                                    直接 performTextFinderAction，不把光标挪进编辑器（挪进去以后再打字会盖掉选中的那一处）
///   PageFindHandover { action in … }                 别的，按动作（.show / .next / .previous）办
/// 焦点已经在那个编辑器或它的查找条里时，菜单和键先转给它（PageFind.forward），走不到这里。
final class PageFindHandover: PageFindTarget {
    let hand: (PageFindController.Action) -> Void
    init(_ hand: @escaping (PageFindController.Action) -> Void) { self.hand = hand }
    convenience init(field focus: @escaping () -> Void) { self.init { _ in focus() } }
    convenience init(textView: @escaping () -> NSTextView?) {
        self.init { action in if let view = textView() { PageFind.perform(action, on: view) } }
    }
    /// 不高亮、不计数（PageFindModel 遇到它不开共享查找条，走不到这里）
    func pageFind(_ query: String, direction: Int, done: @escaping (Int, Int) -> Void) { done(0, 0) }
}

// MARK: - 查找条

/// 查找条（SwiftUI）：放在页面顶上；`model.active` 为假时什么都不画。回车下一处，⇧回车上一处，Esc 关。
struct PageFindBar: View {
    @ObservedObject var model: PageFindModel
    var placeholder: String = PageFindText.find
    @FocusState private var focused: Bool

    private func arrow(up: Bool) -> some View {
        let forward = model.isNext(up: up)
        return Button { model.step(forward: forward) } label: { Image(systemName: up ? "chevron.up" : "chevron.down") }
            .buttonStyle(.borderless).disabled(model.total < 2).help(forward ? PageFindText.nextHelp : PageFindText.previousHelp)
            .accessibilityIdentifier(forward ? "pageFind.next" : "pageFind.previous")
    }

    var body: some View {
        if model.active {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(placeholder, text: $model.text)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { model.step(forward: !NSEvent.modifierFlags.contains(.shift)) }
                    .onChange(of: model.text) { _, _ in model.textChanged() }
                    .onExitCommand { model.end() }
                    .accessibilityIdentifier("pageFind.field")
                Text(model.status).font(.caption).monospacedDigit().lineLimit(1)
                    .foregroundStyle(model.missed ? Color.red : Color.secondary)
                    .accessibilityIdentifier("pageFind.count")
                arrow(up: true)
                arrow(up: false)
                Button(PageFindText.done) { model.end() }.buttonStyle(.borderless).help(PageFindText.closeHelp)
                    .accessibilityIdentifier("pageFind.done")
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.accentColor.opacity(focused ? 0.6 : 0.25), lineWidth: 1))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(PageFindWindowReader { [weak model] window in model?.adopt(window) })
            .onAppear { focused = true }
            .onChange(of: model.focusTick) { _, _ in focused = true }
        }
    }
}

/// 查找条知道自己落在哪个窗口（不占地方、不接鼠标）。
struct PageFindWindowReader: NSViewRepresentable {
    let found: (NSWindow?) -> Void
    final class Probe: NSView {
        var found: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let window = self.window
            DispatchQueue.main.async { [weak self] in self?.found?(window) }   // 不在视图更新的当口改模型
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Probe { let v = Probe(); v.found = found; return v }
    func updateNSView(_ nsView: Probe, context: Context) { nsView.found = found }
}

/// 查找条（AppKit 窗口）：标题栏下面一条，开着才占地方。产品留着返回值（窗口不留它）。
final class PageFindAccessory: NSTitlebarAccessoryViewController {
    private var watch: AnyCancellable?

    @discardableResult
    static func install(in window: NSWindow, model: PageFindModel, placeholder: String = PageFindText.find) -> PageFindAccessory {
        let a = PageFindAccessory()
        a.layoutAttribute = .bottom
        let host = NSHostingView(rootView: PageFindBar(model: model, placeholder: placeholder))
        host.frame = NSRect(x: 0, y: 0, width: 400, height: 40)
        a.view = host
        a.isHidden = !model.active
        model.window = window
        window.addTitlebarAccessoryViewController(a)
        a.watch = model.$active.removeDuplicates().sink { [weak a, weak window] on in
            a?.isHidden = !on
            if !on, let window, window.firstResponder is NSText { window.makeFirstResponder(window.initialFirstResponder ?? window.contentView) }
        }
        return a
    }
}

// MARK: - 菜单和键

/// AppKit 的菜单项：查找… ⌘F、查找下一个 ⌘G、查找上一个 ⇧⌘G、（全部里查找… ⌥⌘F）。target 是它自己，产品留着它。
/// 焦点在用系统查找条的文本框（usesFindBar）里时转给文本框；当前页没有可找的，查找那几项变灰。
final class PageFindController: NSObject, NSMenuItemValidation {
    enum Action: Int { case show = 1, next = 2, previous = 3 }   // 和 NSTextFinder.Action 同值
    let model: PageFindModel
    weak var window: NSWindow?
    /// ⌥⌘F：找全部（全库、全部聊天、全部产品）。不给就没有这一项。
    var searchAll: (() -> Void)?
    /// ⌥⌘F 那一项菜单上的字（产品已本地化好的，Chapter“搜索全部产品…”）；nil、空是“全部里查找…”
    var searchAllTitle: String?
    /// ⌘F 时先填进查找框的字（选中的那几个字），产品可给
    var seed: (() -> String?)?

    init(model: PageFindModel, window: NSWindow? = nil, searchAllTitle: String? = nil) {
        self.model = model; self.window = window; self.searchAllTitle = searchAllTitle
    }

    func menuItems() -> [NSMenuItem] {
        func item(_ title: String, _ action: Selector, _ key: String, _ mods: NSEvent.ModifierFlags, tag: Int = 0) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods; i.target = self; i.tag = tag
            return i
        }
        var items = [item(PageFindText.findMenu, #selector(find(_:)), "f", [.command], tag: Action.show.rawValue),
                     item(PageFindText.next, #selector(findNext(_:)), "g", [.command], tag: Action.next.rawValue),
                     item(PageFindText.previous, #selector(findPrevious(_:)), "g", [.command, .shift], tag: Action.previous.rawValue)]
        if searchAll != nil { items.append(item(PageFindText.allTitle(searchAllTitle), #selector(findAll(_:)), "f", [.command, .option])) }
        return items
    }

    /// 焦点在用系统查找条的文本框里：这几个动作归它
    private var systemFinder: NSTextView? { PageFind.systemFinder(in: window ?? NSApp?.keyWindow) }
    private func forward(_ action: Action) -> Bool { PageFind.forward(action, in: window ?? NSApp?.keyWindow) }

    @objc func find(_ sender: Any?) { if !forward(.show) { model.begin(seed: seed?()) } }
    @objc func findNext(_ sender: Any?) { if !forward(.next) { model.step(forward: true) } }
    @objc func findPrevious(_ sender: Any?) { if !forward(.previous) { model.step(forward: false) } }
    @objc func findAll(_ sender: Any?) { searchAll?() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(findAll(_:)) { return searchAll != nil }
        if let window, !window.isKeyWindow, NSApp?.keyWindow != nil { return false }   // 别的窗口在前：不替它找
        return systemFinder != nil || model.canFind
    }
}

/// SwiftUI 的菜单：`.commands { PageFindCommands(model: find, searchAll: { … }) }`；⌥⌘F 那一项要叫别的字给 `searchAllTitle:`
struct PageFindCommands: Commands {
    @ObservedObject var model: PageFindModel
    var searchAll: (() -> Void)?
    /// ⌥⌘F 那一项菜单上的字；nil、空是“全部里查找…”（同 PageFindController.searchAllTitle）
    var searchAllTitle: String? = nil
    /// 菜单上实际写的字（body 用它，自检核它）
    var allTitle: String { PageFindText.allTitle(searchAllTitle) }

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Button(PageFindText.findMenu) { model.menu(.show) }.keyboardShortcut("f", modifiers: .command).disabled(!model.canFind)
            Button(PageFindText.next) { model.menu(.next) }.keyboardShortcut("g", modifiers: .command).disabled(!model.canFind)
            Button(PageFindText.previous) { model.menu(.previous) }.keyboardShortcut("g", modifiers: [.command, .shift]).disabled(!model.canFind)
            if let searchAll {
                Button(allTitle) { searchAll() }.keyboardShortcut("f", modifiers: [.command, .option])
            }
        }
    }
}

// MARK: - 网页里的高亮（和 web-shared/find.js 的 PF-CORE 段逐字节相同，test_find.py 核）

enum PageFind {
    /// 自检时不响提示音
    static var silent = false
    /// 这个窗口里焦点所在的、用系统查找条的文本框：焦点在文本框本身，或在它的系统查找条上（查找条输入框的 field editor
    /// NSFindPatternFieldEditor、查找条上的按钮），都回那个文本框
    static func systemFinder(in window: NSWindow?) -> NSTextView? {
        guard let responder = window?.firstResponder else { return nil }
        if let tv = responder as? NSTextView, tv.usesFindBar { return tv }
        return findBarOwner(of: responder)
    }
    /// 焦点在哪个文本框的系统查找条里：从焦点（field editor 就从它替哪个框打字算）往上找挂着这条查找条的滚动视图，回它里面的文本框
    static func findBarOwner(of responder: NSResponder) -> NSTextView? {
        let field = (responder as? NSTextView).flatMap { $0.isFieldEditor ? $0.delegate as? NSView : nil }
        guard let start = field ?? responder as? NSView else { return nil }
        var view: NSView? = start
        while let current = view {
            if let scroll = current as? NSScrollView, let bar = scroll.findBarView, start.isDescendant(of: bar),
               let tv = scroll.documentView as? NSTextView, tv.usesFindBar { return tv }
            view = current.superview
        }
        return nil
    }
    /// 把查找动作转给那个文本框自己的查找条；没有这样的文本框返回 false
    static func forward(_ action: PageFindController.Action, in window: NSWindow?) -> Bool {
        guard let tv = systemFinder(in: window) else { return false }
        perform(action, on: tv)
        return true
    }
    /// 直接交给这个文本框自己的查找条（performTextFinderAction）：不挪光标、不换焦点
    static func perform(_ action: PageFindController.Action, on tv: NSTextView) {
        let proxy = NSMenuItem(); proxy.tag = action.rawValue
        tv.performTextFinderAction(proxy)
    }
    static func literal(_ s: String) -> String {
        (try? JSONEncoder().encode(s)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
    }

    static let coreScript = #"""
(function(){
if (window.__pageFind) return;
var S={q:'',root:'',marks:[],i:-1};
var st=document.createElement('style');
st.textContent='mark.__pf{background:#ffe066;color:inherit;border-radius:2px;padding:0}mark.__pf.__cur{background:#ff9632;box-shadow:0 0 0 2px #ff9632}';
(document.head||document.documentElement).appendChild(st);
function clear(){S.marks.forEach(function(m){var p=m.parentNode;if(!p)return;p.replaceChild(document.createTextNode(m.textContent),m);p.normalize();});S.marks=[];S.i=-1;}
function ok(el){
  if(!el||el.closest('script,style,noscript,template,textarea,[data-find-skip],.pf-bar'))return false;
  if(el.getClientRects().length)return true;
  return !!el.closest('details:not([open])');
}
function build(q,root){
  var keep=S.q===q&&S.root===root?S.i:-1;
  clear();S.q=q;S.root=root;if(!q)return;
  var base=(root&&document.querySelector(root))||document.body;if(!base)return;
  var lq=q.toLowerCase(),w=document.createTreeWalker(base,NodeFilter.SHOW_TEXT,null),nodes=[],n;
  while((n=w.nextNode())){var v=n.nodeValue.toLowerCase();if(v.length===n.nodeValue.length&&v.indexOf(lq)>=0&&ok(n.parentElement))nodes.push(n);}
  nodes.forEach(function(t){
    var s=t.nodeValue,ls=s.toLowerCase(),pos=0,k,f=document.createDocumentFragment();
    while((k=ls.indexOf(lq,pos))>=0){
      if(k>pos)f.appendChild(document.createTextNode(s.slice(pos,k)));
      var m=document.createElement('mark');m.className='__pf';m.textContent=s.slice(k,k+q.length);f.appendChild(m);S.marks.push(m);pos=k+q.length;
    }
    if(pos<s.length)f.appendChild(document.createTextNode(s.slice(pos)));
    t.parentNode.replaceChild(f,t);
  });
  if(!S.marks.length)return;
  if(keep>=0){S.i=Math.min(keep,S.marks.length-1);return;}
  var j=S.marks.findIndex(function(m){return m.getBoundingClientRect().top>=0;});S.i=j<0?0:j;
}
function show(){
  S.marks.forEach(function(m,j){m.classList.toggle('__cur',j===S.i);});
  var m=S.marks[S.i];if(!m)return;
  var d;while((d=m.closest('details:not([open])')))d.open=true;
  m.scrollIntoView({block:'center'});
}
window.__pageFind=function(q,dir,root){
  q=q||'';root=root||'';
  var stale=S.marks.some(function(m){return !m.isConnected;});
  if(q!==S.q||root!==S.root||stale||(q&&!S.marks.length&&!dir)){
    if(stale)S.marks=S.marks.filter(function(m){return m.isConnected;});
    build(q,root);
    if(stale&&dir&&S.marks.length)S.i=(S.i+dir+S.marks.length)%S.marks.length;
  }
  else if(S.marks.length&&dir)S.i=(S.i+dir+S.marks.length)%S.marks.length;
  show();return [S.marks.length?S.i+1:0,S.marks.length];
};
})();
"""#

    // MARK: 自检

    /// 产品自检里并入：状态机、原生列表的走法、菜单项和置灰、文字转义（不建窗口、不碰屏幕）。
    static func selfTest() -> [String: Bool] {
        var checks: [String: Bool] = [:]
        let wasSilent = silent
        silent = true
        defer { silent = wasSilent }
        final class Probe: PageFindTarget {
            var calls: [(String, Int)] = []
            var hits = 3, at = 0
            func pageFind(_ query: String, direction: Int, done: @escaping (Int, Int) -> Void) {
                calls.append((query, direction))
                if query.isEmpty { at = 0; done(0, 0); return }
                if direction == 0 { at = hits > 0 ? 1 : 0 } else if hits > 0 { at = (at - 1 + direction + hits) % hits + 1 }
                done(at, hits)
            }
        }
        let model = PageFindModel(), probe = Probe()
        checks["pageFind.noTargetGrey"] = !model.canFind
        model.begin()
        checks["pageFind.noTargetStaysClosed"] = !model.active
        model.target = probe
        model.text = "  报告 "
        model.begin()
        checks["pageFind.begin"] = model.active && model.focusTick == 1 && probe.calls.last?.0 == "报告" && model.status == "1 / 3"
        model.step(forward: true); model.step(forward: true); model.step(forward: true)
        checks["pageFind.wraps"] = model.status == "1 / 3" && probe.calls.last?.1 == 1
        model.step(forward: false)
        checks["pageFind.previous"] = model.status == "3 / 3" && probe.calls.last?.1 == -1
        probe.hits = 0
        model.text = "没有的词"; model.textChanged()
        checks["pageFind.none"] = model.status == PageFindText.none && model.total == 0 && model.missed
        final class Slow: PageFindTarget {   // 查后端的：晚点才回报；第 1 处是最新的，下一处往上走
            var reply: ((Int, Int) -> Void)?
            func pageFind(_ query: String, direction: Int, done: @escaping (Int, Int) -> Void) { if query.isEmpty { done(0, 0) } else { reply = done } }
            var forwardGoesUp: Bool { true }
        }
        let slowly = PageFindModel(), slow = Slow()
        slowly.target = slow; slowly.text = "词"; slowly.begin()
        let before = slowly.status == PageFindText.looking && !slowly.missed
        slow.reply?(1, 4)
        slowly.step(forward: true)
        let stepping = slowly.status == "1 / 4"   // 同一个词走下一处：旧的数留着，不闪
        slow.reply?(2, 4)
        slowly.text = "另一个"; slowly.textChanged()
        let changed = slowly.status == PageFindText.looking
        slow.reply?(0, 0)
        checks["pageFind.saysLookingUntilAnswered"] = before && stepping && changed && slowly.missed && slowly.status == PageFindText.none
        checks["pageFind.arrowsFollowTheScreen"] = slowly.isNext(up: true) && !slowly.isNext(up: false) && !model.isNext(up: true) && model.isNext(up: false)
        model.begin(seed: "选中的字")
        checks["pageFind.seed"] = model.text == "选中的字" && model.focusTick == 2
        model.begin(seed: "两行\n的字")
        checks["pageFind.seedOneLineOnly"] = model.text == "选中的字"
        model.end()
        checks["pageFind.endClears"] = !model.active && probe.calls.last?.0 == "" && model.total == 0
        model.step(forward: true)
        checks["pageFind.stepReopens"] = model.active && model.text == "选中的字"
        model.target = nil
        checks["pageFind.targetGoneCloses"] = !model.active && probe.calls.last?.0 == ""

        // 菜单和键只管查找条所在的窗口：别的窗口在前面时不开后面窗口的查找条
        let mine = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        mine.isReleasedWhenClosed = false; other.isReleasedWhenClosed = false
        let windowed = PageFindModel(), windowedProbe = Probe()
        windowed.target = windowedProbe
        checks["pageFind.windowUnknownActsAsBefore"] = windowed.isFront(key: other) && windowed.menu(.show, key: other) == "page" && windowed.active
        windowed.end()
        windowed.adopt(mine, key: mine)
        checks["pageFind.otherWindowInFrontDoesNothing"] = !windowed.isFront(key: other) && windowed.menu(.show, key: other) == "other" && !windowed.active
            && windowed.menu(.next, key: other) == "other" && !windowed.active
        checks["pageFind.ownWindowInFrontFinds"] = windowed.isFront(key: mine) && windowed.menu(.show, key: mine) == "page" && windowed.active
            && windowed.isFront(key: nil)
        windowed.adopt(mine, key: other)   // 查找条开着才发现前面是别的窗口：关掉
        checks["pageFind.barClosesWhenOpenedBehind"] = !windowed.active
        let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        field.usesFindBar = true
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        scroll.documentView = field
        other.contentView = scroll
        other.makeFirstResponder(field)
        checks["pageFind.otherWindowTextViewGetsIt"] = systemFinder(in: other) === field && systemFinder(in: mine) == nil
            && windowed.menu(.show, key: other) == "system" && !windowed.active

        var shown: [Int] = []
        let rows = ["山塘报告", "水库", "报告书", "报告"]
        let list = PageFindRows(matches: { q in rows.filter { $0.contains(q) }.count }, show: { shown.append($0) })
        var got: [(Int, Int)] = []
        let note: (Int, Int) -> Void = { got.append(($0, $1)) }
        list.pageFind("报告", direction: 0, done: note)
        list.pageFind("报告", direction: 1, done: note)
        list.pageFind("报告", direction: 1, done: note)
        list.pageFind("报告", direction: 1, done: note)
        list.pageFind("报告", direction: -1, done: note)
        checks["pageFind.rowsWalk"] = got.map(\.0) == [1, 2, 3, 1, 3] && got.allSatisfy { $0.1 == 3 } && shown == [0, 1, 2, 0, 2]
        list.pageFind("坝", direction: 1, done: note)
        checks["pageFind.rowsNone"] = got.last! == (0, 0) && shown.last == -1
        list.pageFind("", direction: 0, done: note)
        checks["pageFind.rowsClear"] = got.last! == (0, 0) && shown.last == -1

        let controller = PageFindController(model: PageFindModel())
        let plain = controller.menuItems()
        checks["pageFind.menuKeys"] = plain.map(\.keyEquivalent) == ["f", "g", "g"]
            && plain.map(\.keyEquivalentModifierMask) == [[.command], [.command], [.command, .shift]]
            && plain.allSatisfy { $0.target === controller }
        checks["pageFind.menuGreyWithoutTarget"] = plain.allSatisfy { !controller.validateMenuItem($0) }
        controller.model.target = probe
        checks["pageFind.menuLiveWithTarget"] = plain.allSatisfy { controller.validateMenuItem($0) }
        var all = 0
        controller.searchAll = { all += 1 }
        let withAll = controller.menuItems()
        withAll.last.map { controller.findAll($0) }
        checks["pageFind.findAllIsOptionCommandF"] = withAll.count == 4 && withAll.last?.keyEquivalent == "f"
            && withAll.last?.keyEquivalentModifierMask == [.command, .option] && all == 1
        // ⌥⌘F 那一项的字：不给是“全部里查找…”；产品给了（init 参数或之后设）就用产品的，键、动作不变；空的当没给
        var namedRuns = 0
        let named = PageFindController(model: PageFindModel(), searchAllTitle: "搜索全部产品…")
        named.searchAll = { namedRuns += 1 }
        let namedAll = named.menuItems().last
        let later = PageFindController(model: PageFindModel())
        later.searchAll = {}; later.searchAllTitle = "搜索全部聊天…"
        let blank = PageFindController(model: PageFindModel(), searchAllTitle: "")
        blank.searchAll = {}
        namedAll.map { named.findAll($0) }
        checks["pageFind.findAllTitle"] = withAll.last?.title == PageFindText.all && namedAll?.title == "搜索全部产品…"
            && namedAll?.keyEquivalent == "f" && namedAll?.keyEquivalentModifierMask == [.command, .option] && namedRuns == 1
            && later.menuItems().last?.title == "搜索全部聊天…" && blank.menuItems().last?.title == PageFindText.all
            && named.menuItems().prefix(3).map(\.title) == plain.map(\.title)
            && PageFindCommands(model: PageFindModel(), searchAll: {}).allTitle == PageFindText.all
            && PageFindCommands(model: PageFindModel(), searchAll: {}, searchAllTitle: "搜索全部产品…").allTitle == "搜索全部产品…"
        controller.find(nil)
        checks["pageFind.commandFOpensHere"] = controller.model.active && all == 1   // ⌘F 开的是本页查找，不是找全部

        // 交给页面自己的搜索框：⌘F、⌘G、⇧⌘G 都是光标进去，共享查找条不开；菜单照样亮着；开着的查找条换成它就收起
        var focused = 0
        let handed = PageFindModel(), handedProbe = Probe()
        handed.target = handedProbe
        handed.text = "报告"; handed.begin()
        let wasOpen = handed.active
        handed.target = PageFindHandover(field: { focused += 1 })
        let closedOnSwitch = wasOpen && !handed.active && handedProbe.calls.last?.0 == ""
        handed.begin(); handed.step(forward: true); handed.step(forward: false)
        let viaMenu = handed.menu(.next, key: nil)
        let handedController = PageFindController(model: handed)
        checks["pageFind.handoverField"] = closedOnSwitch && focused == 4 && !handed.active && viaMenu == "page" && handed.canFind
            && handedController.menuItems().allSatisfy { handedController.validateMenuItem($0) }

        // 交给编辑器自己的系统查找条：直接 performTextFinderAction，焦点留在原处（不挪进编辑器）
        final class FinderProbe: NSTextView {
            var tags: [Int] = []
            override func performTextFinderAction(_ sender: Any?) { tags.append((sender as? NSMenuItem)?.tag ?? -1) }
        }
        let editorWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        editorWindow.isReleasedWhenClosed = false
        let editorScroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 240))
        let editor = FinderProbe(frame: NSRect(x: 0, y: 0, width: 400, height: 240))
        editor.usesFindBar = true
        editorScroll.documentView = editor
        let side = NSTextField(frame: NSRect(x: 0, y: 250, width: 200, height: 24))
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        holder.addSubview(editorScroll); holder.addSubview(side)
        editorWindow.contentView = holder
        editorWindow.makeFirstResponder(side)
        let sideEditor = editorWindow.firstResponder
        let byEditor = PageFindModel()
        byEditor.target = PageFindHandover(textView: { editor })
        byEditor.begin(); byEditor.step(forward: true); byEditor.step(forward: false)
        checks["pageFind.handoverTextView"] = editor.tags == [1, 2, 3] && !byEditor.active && editorWindow.firstResponder === sideEditor
            && systemFinder(in: editorWindow) == nil   // 焦点在侧栏的框里：不是系统查找条

        // 焦点在编辑器的系统查找条输入框里（刚按过 ⌘F 正在打字）：⌘G 转给编辑器，光标还在查找条里
        let bar = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 28)), barField = NSSearchField(frame: NSRect(x: 4, y: 2, width: 200, height: 24))
        bar.addSubview(barField)
        editorScroll.findBarView = bar
        editorScroll.isFindBarVisible = true
        if bar.superview == nil { editorScroll.addSubview(bar) }
        editorWindow.makeFirstResponder(barField)
        let typing = editorWindow.firstResponder
        let fieldIsEditing = (typing as? NSTextView)?.isFieldEditor == true && ((typing as? NSTextView)?.delegate as AnyObject?) === barField
        editor.tags = []
        let forwarded = forward(.next, in: editorWindow)
        let menuWay = PageFindModel()
        menuWay.target = PageFindRows(matches: { _ in 3 }, show: { _ in })
        let through = menuWay.menu(.previous, key: editorWindow)
        checks["pageFind.findBarFieldIsSystem"] = fieldIsEditing && systemFinder(in: editorWindow) === editor && forwarded && through == "system"
            && editor.tags == [2, 3] && editorWindow.firstResponder === typing && !menuWay.active
        editorWindow.contentView = nil

        checks["pageFind.literal"] = literal("a\"b\\c\n</script>").hasPrefix("\"") && !literal("a\"b").contains("a\"b")
        checks["pageFind.coreGuard"] = coreScript.contains("window.__pageFind=function(q,dir,root)") && coreScript.contains("createTreeWalker")
        return checks
    }

    /// 网页那一层（离屏 WKWebView，不上屏）：命中数、第几处、合着的 details 自动展开、不碰脚注角标、清掉后 DOM 还原、重画后自动重找。
    /// 异步：结果在主线程回给 `done`。产品的 `--self-test` 有运行循环时并入。
    static func selfTestWeb(done: @escaping ([String: Bool]) -> Void) {
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let html = """
        <!doctype html><meta charset=utf-8><body><main id=m><p id=a>水库报告<sup><a href="#fn1" id=fn>1</a></sup>与山塘报告 12</p>
        <details id=d><summary>更多</summary><p>合着的报告</p></details><p style="display:none">藏着的报告</p>
        <textarea>框里的报告</textarea></main><aside id=s>侧栏报告</aside></body>
        """
        final class Loader: NSObject, WKNavigationDelegate {
            var go: (() -> Void)?
            func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { go?(); go = nil }
        }
        let loader = Loader()
        web.navigationDelegate = loader
        var checks: [String: Bool] = [:]
        let all = PageFindWeb(web), main = PageFindWeb(web, root: "#m")
        func js(_ source: String, _ then: @escaping (Any?) -> Void) { web.evaluateJavaScript(source) { r, _ in then(r) } }
        loader.go = {
            _ = loader   // 留住代理直到跑完
            all.pageFind("报告", direction: 0) { c, t in
                checks["pageFind.web.count"] = c == 1 && t == 4   // 两处正文 + 合着的 + 侧栏；藏着的、文本框里的不算
                all.pageFind("报告", direction: 1) { c, _ in
                    all.pageFind("报告", direction: 1) { c2, _ in
                        js("document.getElementById('d').open") { open in
                            checks["pageFind.web.step"] = c == 2 && c2 == 3
                            checks["pageFind.web.opensDetails"] = (open as? Bool) == true
                            main.pageFind("1", direction: 0) { _, t1 in
                                js("document.getElementById('fn').getAttribute('href') + '|' + document.querySelectorAll('sup a').length") { link in
                                    checks["pageFind.web.keepsFootnote"] = (link as? String) == "#fn1|1" && t1 == 2
                                    main.pageFind("报告", direction: 0) { _, tm in
                                        checks["pageFind.web.root"] = tm == 3
                                        js("document.getElementById('a').innerHTML='新的报告和报告';1") { _ in
                                            main.pageFind("报告", direction: 1) { _, tr in
                                                checks["pageFind.web.refindsAfterRedraw"] = tr == 3
                                                main.pageFind("", direction: 0) { c0, t0 in
                                                    js("document.querySelectorAll('mark').length + '|' + document.getElementById('a').textContent") { left in
                                                        checks["pageFind.web.clearRestores"] = c0 == 0 && t0 == 0 && (left as? String) == "0|新的报告和报告"
                                                        web.navigationDelegate = nil
                                                        done(checks)
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        web.loadHTMLString(html, baseURL: nil)
    }
}
