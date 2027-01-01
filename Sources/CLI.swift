import Foundation

// Command-line surface for agents and scripts. Foundation only, so the core tests compile it without AppKit.
// Readings come from the same MetricsSampler / MetricFormat / MetricThresholds the menu-bar App draws from.

let version = "0.8.2"

struct WatchOptions: Equatable {
    var interval: TimeInterval = MetricsSampler.sampleInterval
    var count: Int? = nil
    var json = false
}

enum CLICommand: Equatable {
    case help
    case usage                       // `litegauge` with no arguments: print usage, never start the menu-bar App
    case version(json: Bool)
    case status(json: Bool)
    case resources(json: Bool)
    case data(action: String, json: Bool)
    case shortcuts(action: String, value: String?, json: Bool)   // status | on | off | bind <⌘R|⇧⌘R>   // status | refresh: the hot-updatable data files (HotData)
    case link(action: String, json: Bool)
    case menubar(item: String?, on: Bool, json: Bool)   // item nil = status
    case power(json: Bool)                              // power-cut history and diagnosis (PowerEvents.swift)
    case sessions(json: Bool, open: Bool, dryRun: Bool)
    case slim(action: String, ids: [String], tab: String?, choice: String?, json: Bool, dryRun: Bool)   // scan | status | act | decide | restore
    case diagnose(json: Bool, sort: DiagnosticSort, limit: Int)
    case processAction(json: Bool, dryRun: Bool, action: String, pid: Int32, token: String)
    case care(operation: String, json: Bool, dryRun: Bool)
    case careReclaim(json: Bool, dryRun: Bool, keepApps: Bool, keepBackground: Bool, only: [String])
    case careBudget(action: String, value: Double?, json: Bool)     // set <GiB> | idle <minutes> | on | off | close-apps | keep-apps | status
    case careProtect(action: String, pattern: String?, json: Bool)  // add <id> | remove <id> | list | reset
    case careReopen(bundleIDs: [String], json: Bool)                // undo of closing: open these apps again, in the background
    case watch(WatchOptions)
    case appStatus(json: Bool)
    case appQuit(json: Bool, dryRun: Bool, pid: Int32?)
    case guide(arguments: [String])   // guide status | reset | seen | picture: the shared first-run guide (AppGuide) parses the rest
    case lifecycle(arguments: [String])   // config … | update check|install: the shared「配置与更新」command layer parses the rest
    case gui(benchmark: String?)     // no arguments via the bundle executable, --background, --benchmark <file>
    case snapshot(path: String)
    case uiSelfTest(dir: String?)
    case lifecycleSelfTest(dir: String?)
    case productBasicsSelfTest(dir: String?)
}

struct CLIUsageError: Error, Equatable {
    let message: String
}

enum CLI {
    static let shortName = "litegauge"
    static let watchIntervalRange: ClosedRange<TimeInterval> = 1...3600

    /// Help lines of the shared「配置与更新」command layer (AppLifecycleCLI, AppKit). The App binary hands in the shared
    /// module's own strings (ProductLifecycle.help); the Foundation-only core tests see this stand-in.
    struct LifecycleHelp {
        var read = "  config status\n  update check"
        var write = "  config export -o <file>\n  config import <file> --yes\n  config sync on|off --yes\n  update install --yes"
    }

    static let helpText = help()

    static func help(_ lifecycle: LifecycleHelp = LifecycleHelp()) -> String {
    """
    轻仪 LiteGauge \(version) — 极简 CPU / 内存 / 磁盘监控（菜单栏 App 与命令行共用同一采集层）

    用法：
      litegauge status [--json]
          采样约 1 秒，输出一次 CPU、内存、启动磁盘读数。
      litegauge resources status [--json]
          对照 Air 与 Mini 的 CPU、内存压力和磁盘。远端只读 Cadence 原缓存，不联网、不刷新采样。
          采样时间、过期时间与节奏随原配置；暂停、断连、过期或部分读数退出 1，未知值为 null。
      litegauge link status [--json]
      Air ↔ Mini 直连 / EasyTier / VPS 的响应延迟与实际收发速率；新连接最低延迟选路、同步当前路线。
          只访问已配置的 Syncthing 回环接口，不连接外网、不测速下载。未连接／统计不可用显示 —。
      litegauge link on|off [--json]
          与菜单及设置窗口的「两机速度监测」开关相同。关闭后不读取本机连接统计。
      litegauge shortcuts status | on | off | bind <⌘R|⇧⌘R> [--json]
          「立即刷新」的应用内快捷键（默认 ⌘R，在「操作」菜单）：开关与组合，与设置窗口「快捷键」一行同源。
      litegauge data status | data refresh [--json]
          热更新的数据（阈值 thresholds.json、连接与 AI 会话文案）：status 列出每份正在用的来源（support 本地 / bundled 随包）；
          refresh 从 iCloud 私有渠道 data/ 取新发布的文件，用生产解析器校验后才换上，校验不过的保留上一份。App 启动、检查更新和每 30 分钟也做同一件事。
      litegauge menubar status | menubar clock on|off | menubar air on|off | menubar mini on|off | menubar power on|off | menubar dock on|off [--json]
          菜单栏显示开关：东八区时间（默认开）、Air 一组（默认关）；dock 是程序坞与 ⌘Tab（默认开，关掉后只在开着窗口时出现）。与菜单及设置窗口「菜单栏」同源。
      litegauge power status [--json]
          断电记录与诊断：从系统开关机记录（wtmp）数出每次没有正常关机就断电的时间，配上电源管理芯片的原因码
          （kern.shutdownreason，轻仪每次启动记下；vddmain_uvlo 是主供电欠压）、PowerLog 的整机功耗和崩溃报告，
          给出原因、依据和建议。与面板「供电与断电」和「断电诊断」窗口同源。只读，不要 root。
      litegauge sessions status [--json] | sessions open [--dry-run] [--json]
          status 分别输出 Air 与 Mini 各自 AI 计数，不显示合计。只读 Cadence 派生摘要。
          每台独立过期；缺失、损坏、过期时该机数量为未知（JSON null），退出 1。
          open 请求已安装 Cadence 打开 AI 会话页；--dry-run 仅检查跳转入口，不打开窗口。
      litegauge slim scan | slim status [--tab apps|own|now|disk] [--json]
          精简：同一件事装了几个的 App、自家 App 的改写清单、开机以来谁最占处理器和内存、没人管的缓存。
          scan 现扫一遍（含逐个量文件夹，约一两分钟）并存下结果；status 读上次的结果。与「精简」窗口同源。
      litegauge slim act <id>... (--dry-run | --yes) [--json]
          照这一行办：卸掉和移到废纸篓的能用 slim restore 放回；退出只发正常退出；清缓存、结束程序不能撤。
      litegauge slim decide keep|later|do|skip|reset <id>... [--json]
          只记决定，不动东西。later 第二天会再出现；do、skip 用在自家 App 那一页。
      litegauge slim restore (--dry-run | --yes) [--json]
          把上一次 slim act 移进废纸篓的放回原处。
      litegauge guide status | guide reset | guide seen | guide picture --out <png> [--json]
          第一次打开时自己弹出的引导（帮助菜单 → 首次引导随时能再看）：看过没有、下次打开再弹、记成看过、画成图（不上屏）。
          改完用 litegauge guide status 读回。
      litegauge diagnose [--sort memory|cpu] [--limit 1..50|all] [--json]
          按需扫描并合并应用进程；all 返回全部可读取分组。报告覆盖范围；CPU 的 100% 表示一个核心。
      litegauge care plan|status [--json]
          汇总具体操作建议（将关闭哪些应用、哪些受保护、占用构成），或查看策略与最近结果。
      litegauge care reclaim (--dry-run | --yes) [--keep-apps] [--only <bundle id>]... [--keep-background] [--json]
          回收内存，三步：
          1. 正常关闭当前用户所有运行中的应用（含菜单栏工具），受保护的除外。只发正常退出请求，绝不强制结束；
             有未保存内容而停在保存提示的，结果里单列为「等待保存确认，未关闭」。
          2. 正常结束空闲的系统按需后台进程（内置白名单；只发结束信号，不强制）。
          3. 用系统自带的 memory_pressure 做一次受控压力回收：到 warn 后保持 \(Int(PressureReclaim.holdSeconds)) 秒，最长 \(Int(PressureReclaim.limitSeconds)) 秒；压力已不是正常时跳过。
          --dry-run 只列出将关闭的应用、受保护的应用和后台候选，不做任何操作。--keep-apps 不关应用（只做 2、3）。
          --only 只处理指定应用，可重复；指向受保护项会被拒绝。--keep-background 不做 2、3。
      litegauge care reopen <bundle id>... [--json]
          重新打开刚关掉的应用（资源建议窗口里「撤销」关闭用的就是它）：后台打开、不抢前台；窗口和没存的内容回不来。
          等系统回应后再报结果（最长 20 秒），没装或没打开时退出码 1。
      litegauge care protect add <bundle id> | remove <bundle id> | list [--json] | reset
          保护名单：名单内的应用永不关闭。内置保护终端（Ghostty、iTerm2、Terminal、Warp、kitty、Alacritty、WezTerm）、
          Claude 与 Codex、它们的网络通道 Shadowrocket、Karabiner / yabai / skhd、输入法、轻仪自身、系统界面进程，
          以及任何正在运行 claude / codex 命令的应用。aTrust（com.sangfor.*）与 ASM（com.infogo.*）默认保护、可移除；
          其余内置项不能移除。bundle id 可写成 com.example.* 表示该前缀下全部。reset 恢复默认。
      litegauge care budget set <GiB> | idle <分钟> | on | off | close-apps | keep-apps | status [--json]
          已用内存预算，默认关闭；与菜单和设置窗口里的开关是同一份设置。off 关闭并记住数值，on 按上次的数值
          （没有则取本机内存的一半）恢复。keep-apps 让自动回收不关任何应用，close-apps 恢复。
          设置后菜单栏 App 在已用 ≥ 预算持续 10 秒时自动回收：只关闭不在前台、且 idle 分钟
          （默认 \(Int(AppClosurePlanner.defaultIdleMinutes))，0 表示只保留前台应用）没有到过前台的未受保护应用，再做上面的 2、3。两次至少间隔 \(Int(MemoryBudget.minimumInterval / 60)) 分钟，
          回收后仍 ≥ 预算则 \(Int(MemoryBudget.backoffInterval / 60)) 分钟内不再回收；连续降不下来时每次加倍，最长 \(Int(MemoryBudget.maximumBackoff / 3600)) 小时。
      litegauge care run (--dry-run | --yes) [--json]
          已并入 care reclaim：--yes 等同 care reclaim --yes，另含 Shadowrocket / OrbStack 的异常恢复。
      litegauge care enable --yes [--json] | care disable [--json]
          允许/暂停压力偏高时对 Shadowrocket（重连隧道）、OrbStack（重启虚拟机后台）的异常恢复。两者不因此被关闭。
      litegauge care browsers (--yes | --disable) [--json]
          已并入统一路径：浏览器按普通应用关闭，不再需要单独许可。命令保留兼容，不再影响行为。
      litegauge process quit|restart --pid <pid> --token <诊断中的token> (--dry-run | --yes) [--json]
          正常退出或受控重启所选应用，核对进程身份，完成后复查占用；不强制结束系统进程。
      litegauge watch [--interval <秒>] [--count <次数>] [--json]
          按 App 的节奏持续输出：默认每 \(Int(MetricsSampler.sampleInterval)) 秒（1–3600），磁盘容量缓存 \(Int(MetricsSampler.diskInterval)) 秒；
          --json 时每行一个 JSON 对象（NDJSON）。次数到达或 Ctrl-C 后结束。
      litegauge app status [--json]
          菜单栏实例是否在运行：pid、bundle 路径与版本。只读；离屏自检、渲染等验收进程不计入。
      litegauge app quit (--dry-run | --yes) [--pid <pid>] [--json]
          退出运行中的菜单栏实例（与菜单 ⌘Q 结果相同，发送 SIGTERM，最多等 5 秒）。
          --dry-run 只列出将退出的实例；--yes 才实际执行；--pid 只退出该 pid 的实例。
      litegauge config status [--json] | config export -o <文件> [--force] [--json]
      litegauge config import <文件|文件夹|ZIP|RAR|7z> (--dry-run | --yes) [--json] | config sync on|off --yes [--dry-run] [--json]
          设置窗口「配置」一组，与窗口读写同一份。可迁移的配置是保护名单（care protect 加的应用、移除的可选内置项）：
          export 写出与「导出配置…」相同的文件；import 先备份再整体替换保护名单；sync 拨动「使用 iCloud 记住配置」
          （默认关；开启后保护名单存一份到你的 iCloud Drive，换机时恢复）。自动处理开关、内存预算、闲置阈值和
          异常恢复开关按每台 Mac 各自设置，不随配置迁移；处理历史也不迁移。status 另报开关下面那句同步状态（sync_status）。
      litegauge update check [--json]
          检查更新：读 iCloud 私有发行渠道（private），报当前版本、最新版本、有没有新版、怎么升级。只读，不下载、不安装。
      litegauge update install --yes [--dry-run] [--json]
          升级到新版：与设置窗口「升级到新版…」同一条路。先读发行记录；有新版时下载发行包，核对校验值与签名，
          退出运行中的菜单栏实例、替换当前 App、再在后台重新打开。策略与配置保留，替换失败回滚，换下的旧版移到废纸篓。
          没有新版时什么都不做（退出 0，installed 为 false）。--dry-run 只报会从哪个版本换到哪个版本，不下载、不替换。
          有新版而缺 --yes 时退出 2。此渠道或安装位置不能由命令替换时（窗口里是「下载新版…」）退出 1，
          error.code 为 manual_install，并给出安装包地址。用 litegauge update check 回读。
      litegauge --version [--json]
      litegauge --help | -h | help（任一命令或参数后加 --help / -h 也只显示本帮助，不执行）

    开发与验收参数：
      --ui-self-test [目录]   离屏自检完整原生浮层、动作和指示图标；stdout 输出一行 JSON，PNG 写入目录（缺省为临时目录）。
      --lifecycle-self-test [目录]  离屏把本进程当作运行中的 App，用真实的 config 命令拨开关、导入，核对 App 跟随且存储值
                              不被写回。全程用临时策略目录、测试偏好域和临时「云」目录，不碰本机设置与 iCloud；结果里的
                              preference_domain 是本次的测试偏好域，跑完用 defaults delete 删掉。
      --snapshot <png>        把详情面板渲染成 PNG。
      --benchmark <文件>      启动测试用菜单栏实例（跳过单实例检查、不自行退出），首个 CPU 读数后写入 ready_ms JSON。
      --background            启动菜单栏 App（Chapter 实测使用）。

    读命令（只读，不写任何文件或状态）：
      litegauge status | guide status | resources status | data status | shortcuts status | link status | menubar status | watch | diagnose | care plan | care status | care budget status | care protect list | app status | sessions status | --version
      预览同样只读：care reclaim --dry-run、care run --dry-run、process quit|restart --dry-run、app quit --dry-run、sessions open --dry-run。
      打开窗口：sessions open 请求 Cadence 打开 AI 会话页，只在用户主动调用时执行，不采集会话。
      配置与更新（litegauge 之后接下面的子命令）：
    \(lifecycle.read)
    写命令（与菜单、设置窗口改的是同一份设置；改完用 care status 读回）：
      litegauge data refresh、guide reset|seen、guide picture（只写指定的图）、shortcuts on|off|bind、care reopen、care budget set|idle|on|off|close-apps|keep-apps、care protect add|remove|reset、care enable|disable、care browsers、link on|off、menubar clock|air|mini|power|dock on|off
      配置与更新（改完用 litegauge config status、update check 读回）：
    \(lifecycle.write)
    有真实后果的写命令（必须显式 --yes，缺了按参数错误退出 2）：
      litegauge care reclaim --yes、care run --yes、process quit|restart --yes、app quit --yes、update install --yes

    --json 输出形状（键名稳定；缺少的读数写为 null）：
      status、watch 每行        {"ok", "sampledAt", "cpuPercent", "cpuLevel", "memory": {…}, "disk": {…}, "errors": [], "errorCodes": []}
      resources status          {"ok", "local": {…原 status 读数}, "air": {…}, "mini": {"ok", "state", "observedAt", "expiresAt", "intervalSeconds", "cpuPercent", "cpuCount", "load1m", "memoryUsedBytes", "memoryTotalBytes", "memoryPressure", "swapUsedBytes", "diskFreeBytes", "diskTotalBytes", "diskUsedPercent", "cpuLevel", "memoryLevel", "diskLevel"}}
      sessions status           {"ok", "hosts": {"air": {"ok", "state", "mainSessions", "working", "menuBarRatio", …}, "mini": {…}}}
      link status               {"ok", "state", "sampledAt", "currentRoute", "direct", "relay"}；路径含 state/bytesPerSecond/incomingBytesPerSecond/outgoingBytesPerSecond/connections，未知为 null。
      diagnose                  {"ok", "system", "groups": [{"name", "processes": […], …}], "sort", "limit", "truncated", "recommendations", …}
      care status               {"ok", "version", "build", "menuBarAppRunning", "inProgress", "inProgressPid", "policy": {…}, "history": {…}}
      care plan                 {"enabled", "checkedAt", "closeCount", "suggestions": [{"name", "state", "message", …}]}
      care budget …             {"ok", "state", "budgetGiB", "pausedBudgetGiB", "closesApps", "idleMinutes", "usedBytes", "overBudget", …}
      care protect …            {"ok", "rules": [{"pattern", "source", "locked", "removed", …}], "structural": [], "agentProtectedApps": []}
      care reopen               {"ok", "opened": […], "notInstalled": […], "failed": [{"bundleId", "message"}]}
      care reclaim、care run     {"ok", "status", "message", "apps": […], …}（status：preview、completed、not_completed、no_action、interrupted）
      care enable|disable|browsers  改后的策略对象 {"enabled", "memoryBudgetBytes", …}
      process quit|restart      {"ok", "dryRun", "status", "message", "plan", "beforeBytes", "afterBytes"}
      app status                {"ok", "running", "instances": [{"pid", "bundlePath", "version", "build", …}], "cli": {…}}
      app quit                  {"ok", "dryRun", "targets": […], "stillRunning": [], "errors": []}
      sessions open             {"ok", "state", "dryRun", "url", "message"}；requested 只表示已发送请求，不证明页面已经显示。
      --version                 {"ok", "name", "version", "build"}
      config status             {"ok", "command", "has_settings", "sync_enabled", "sync_status": {"text", "at", "from", "live"}, "keys": [], "app_running", "problem"}
                                sync_status 是设置窗口开关下面那句同步状态。from：app（运行中的菜单栏实例此刻显示的，live 为 true）、
                                record（实例没在运行，上一次同步留下的那句，at 是当时）、derived（没有可用的记录，按开关给初值）
      config export             {"ok", "command", "path", "bytes", "keys": []}
      config import             {"ok", "command", "imported", "path", "sync_enabled", "app_running", "sync": {"completed", "status"}}（sync 仅同步开着时）
      config sync               {"ok", "command", "action", "changed", "sync_enabled", "status", "app_running", "check_with"}；--dry-run 给 "would_change"
      update check              {"ok", "command", "current": {"version", "build"}, "source": {…}, "latest": {…}, "update_available",
                                "state"（update_available | up_to_date | ahead_of_channel）, "message", "upgrade": {"in_app", "button", "how", "download_url", "command"}}
      update install            {"ok", "command", "installed", "state"（installed | up_to_date | ahead_of_channel）, "message", "current", "latest", "source", "app_running"}
                                装上后另有 "previous", "backup"（成功为 null）, "old_app_cleanup", "relaunched"；
                                --dry-run 给 "dry_run", "would_install": {"from", "to"}, "installation", "will_quit_app", "will_relaunch"
      失败                      {"ok": false, "error": {"code", "message"}, …原有各键}；error.code：usage（参数错误）、
                                failed（设置读写或规则不允许）、refused（回收前被拒绝）、sample_failed（采集失败），
                                其余取该命令的 status（no_action、not_completed、interrupted、still_running 等）。
                                config、update 的 error.code：usage、confirmation_required、file_exists、not_found、
                                import_rejected、export_failed、sync_incomplete、check_incomplete、no_settings；update install 另有
                                manual_install（不能由命令替换，带 download_url）、needs_product_installer、upgrade_failed（下载或验证
                                未通过，当前 App 未动）、app_busy（运行中的实例没有退出，未替换）、replace_failed（替换未完成，旧版
                                已保留或已回滚）、cleanup_failed（新版已验证，旧包清理失败并保留）。
    退出码：
      0  成功（预览、名单为空、没有运行中的实例、没有新版可升级也算成功）
      1  采集失败、操作未完成或什么都没做（含导入被拒、文件不存在、同步未完成、检查更新未完成、升级未完成）；--json 时 ok 为 false 并带 error
      2  参数错误或缺少确认参数（--yes；config export 覆盖已有文件缺 --force）；原因写到 stderr，带 --json 时 stdout 同时输出
         {"ok": false, "error": {"code": "usage", …}}
    仅在窗口中（只是把窗口打开，命令行不需要；括号内是读到同样内容的命令）：
    \(windowOnly.map { "  \($0.name)（\($0.note)）" }.joined(separator: "\n"))

    经 litegauge 短命令不带参数时只打印用法并退出 2，不会启动菜单栏 App；
    从「应用程序」打开，或 open -g -j /Applications/LiteGauge.app。
    """
    }

    /// Menu items that only bring a window up. The names are the ones registered as `human` in project.yaml
    /// (sop.agent_cli); a core test keeps the two in step.
    static let windowOnly: [(name: String, note: String)] = [
        ("资源建议与自动处理…", "打开诊断窗口；内容用 diagnose、care plan 读"),
        ("设置…", "打开设置窗口；各项用 care status、config status、update check 读，care budget、care protect、care enable|disable、config sync|import、update install 改"),
        ("精简…", "打开精简窗口；内容用 slim status 读，slim act、slim decide、slim restore 办"),
        ("打开活动监视器…", "打开系统自带的活动监视器；进程占用用 diagnose 读"),
        ("资源建议窗口：空格预览、⌘C 拷贝、右键、⌘F 本页找", "只在窗口里有意义的键盘与预览；同样的数据由 care reclaim --dry-run、diagnose 读"),
        ("主菜单：关于、隐藏、窗口菜单", "系统标准菜单项，没有对应的数据或设置"),
    ]

    private static func slim(_ rest: [String]) -> Result<CLICommand, CLIUsageError> {
        guard let action = rest.first, ["scan", "status", "act", "decide", "restore"].contains(action) else { return fail("slim 需要 scan、status、act、decide 或 restore") }
        var args = Array(rest.dropFirst()), choice: String?
        if action == "decide" {
            guard let value = args.first, SlimChoices.values.contains(value) || value == "reset" else { return fail("slim decide 需要 keep、later、do、skip 或 reset，再跟 id") }
            choice = value; args.removeFirst()
        }
        let ids = args.prefix { !$0.hasPrefix("--") }
        let switches: Set<String> = action == "act" || action == "restore" ? ["--json", "--yes", "--dry-run"] : ["--json"]
        return options(Array(args.dropFirst(ids.count)), switches: switches, valued: action == "status" || action == "scan" ? ["--tab"] : []).flatMap { found in
            if ["act", "decide"].contains(action) && ids.isEmpty { return fail("slim \(action) 需要至少一个 id（slim status 里有）") }
            if ["scan", "status", "restore"].contains(action) && !ids.isEmpty { return fail("slim \(action) 不接 id") }
            if let tab = found["--tab"], SlimItem.Tab(rawValue: tab) == nil { return fail("--tab 须为 apps、own、now 或 disk") }
            if switches.contains("--yes") && (found["--yes"] != nil) == (found["--dry-run"] != nil) { return fail("slim \(action) 需要 --dry-run 或 --yes，任选一个") }
            return .success(.slim(action: action, ids: Array(ids), tab: found["--tab"], choice: choice, json: found["--json"] != nil, dryRun: found["--dry-run"] != nil))
        }
    }

    /// `--json` anywhere in the arguments: a usage error is then also reported as a JSON object on stdout.
    static func wantsJSON(_ args: [String]) -> Bool { args.contains("--json") }

    static let usageText = """
    用法：litegauge status [--json] | power status [--json] | care plan|status [--json] | care reclaim (--dry-run | --yes) [--keep-apps] [--only <bundle id>]... [--keep-background] [--json] | care protect add|remove <bundle id> | care protect list|reset [--json] | care budget set <GiB>|idle <分钟>|on|off|close-apps|keep-apps|status [--json] | care run|enable|disable|browsers（已并入，见 --help） | diagnose [--sort memory|cpu] [--limit 1..50|all] [--json] | process quit|restart --pid <pid> --token <token> (--dry-run | --yes) | watch [--interval <秒>] [--count <次数>] [--json] | app status [--json] | app quit (--dry-run | --yes) [--pid <pid>] [--json] | config status | config export -o <文件> [--force] | config import <文件> --yes | config sync on|off --yes [--dry-run] | update check [--json] | update install --yes [--dry-run] | --version | --help
    litegauge 不带参数不会启动菜单栏 App；从「应用程序」打开，或 open -g -j /Applications/LiteGauge.app。
    """

    /// Drops `-AppleLanguages <value>` and `-AppleLocale <value>` pairs (Cocoa argument-domain settings).
    static func withoutSystemArguments(_ args: [String]) -> [String] {
        var out: [String] = [], skip = false
        for arg in args {
            if skip { skip = false; continue }
            // `-lane_quiet YES` and the like: the hidden cold-start measurement of a copy (LaneSignal.swift).
            if ["-AppleLanguages", "-AppleLocale"].contains(arg) || arg.hasPrefix("-lane_") { skip = true; continue }
            out.append(arg)
        }
        return out
    }
    static func parse(_ args: [String], invokedAs: String) -> Result<CLICommand, CLIUsageError> {
        let helpFlags: Set<String> = ["--help", "-h"]
        guard let first = args.first else {
            let name = (invokedAs as NSString).lastPathComponent
            return .success(name == shortName ? .usage : .gui(benchmark: nil))
        }
        // --help / -h anywhere wins, so asking for help never runs an action (dev flags included).
        if first == "help" || args.contains(where: helpFlags.contains) { return .success(.help) }
        let rest = Array(args.dropFirst())
        switch first {
        case "--version":
            return options(rest, switches: ["--json"]).map { .version(json: $0["--json"] != nil) }
        case "status":
            return options(rest, switches: ["--json"]).map { .status(json: $0["--json"] != nil) }
        case "shortcuts":
            guard let action = rest.first, ["status", "on", "off", "bind"].contains(action) else { return fail("shortcuts 需要 status、on、off 或 bind <⌘R|⇧⌘R>") }
            var args = Array(rest.dropFirst()); let json = args.contains("--json"); args.removeAll { $0 == "--json" }
            if action == "bind" { guard args.count == 1 else { return fail("shortcuts bind 需要一个组合：⌘R 或 ⇧⌘R") } }
            else if !args.isEmpty { return fail("未知参数：" + args.joined(separator: " ")) }
            return .success(.shortcuts(action: action, value: args.first, json: json))
        case "data":
            guard let action = rest.first, ["status", "refresh"].contains(action) else { return fail("data 需要 status 或 refresh") }
            return options(Array(rest.dropFirst()), switches: ["--json"]).map { .data(action: action, json: $0["--json"] != nil) }
        case "resources":
            guard rest.first == "status" else { return fail("resources 需要 status") }
            return options(Array(rest.dropFirst()), switches: ["--json"]).map { .resources(json: $0["--json"] != nil) }
        case "link":
            guard let action = rest.first, ["status", "on", "off"].contains(action) else { return fail("link 需要 status、on 或 off") }
            return options(Array(rest.dropFirst()), switches: ["--json"]).map { .link(action: action, json: $0["--json"] != nil) }
        case "menubar":
            if rest.first == "status" {
                return options(Array(rest.dropFirst()), switches: ["--json"]).map { .menubar(item: nil, on: false, json: $0["--json"] != nil) }
            }
            guard rest.count >= 2, ["clock", "air", "mini", "power", "dock"].contains(rest[0]), ["on", "off"].contains(rest[1]) else {
                return fail("menubar 需要 status、clock on|off、air on|off、mini on|off、power on|off 或 dock on|off")
            }
            return options(Array(rest.dropFirst(2)), switches: ["--json"]).map {
                .menubar(item: rest[0], on: rest[1] == "on", json: $0["--json"] != nil)
            }
        case "power":
            guard rest.first == "status" else { return fail("power 需要 status") }
            return options(Array(rest.dropFirst()), switches: ["--json"]).map { .power(json: $0["--json"] != nil) }
        case "sessions":
            guard let action = rest.first, ["status", "open"].contains(action) else { return fail("sessions 需要 status 或 open") }
            return options(Array(rest.dropFirst()), switches: action == "open" ? ["--json", "--dry-run"] : ["--json"]).map {
                .sessions(json: $0["--json"] != nil, open: action == "open", dryRun: $0["--dry-run"] != nil)
            }
        case "slim":
            return slim(rest)
        case "diagnose":
            return options(rest, switches: ["--json"], valued: ["--sort", "--limit"]).flatMap { found in
                let rawLimit = found["--limit"] ?? "10"
                let limit = rawLimit == "all" ? Int.max : Int(rawLimit)
                guard let sort = DiagnosticSort(rawValue: found["--sort"] ?? "memory"),
                      let limit, rawLimit == "all" || (1...50).contains(limit) else {
                    return fail("diagnose 的 --sort 须为 memory 或 cpu，--limit 须为 1 到 50 或 all")
                }
                return .success(.diagnose(json: found["--json"] != nil, sort: sort, limit: limit))
            }
        case "care":
            if rest.first == "apps" { return fail("care apps 已在 0.5.1 改为保护名单：care protect add|remove <bundle id>、care protect list|reset") }
            guard let operation = rest.first, ["plan", "status", "enable", "disable", "browsers", "run", "reclaim", "reopen", "budget", "protect"].contains(operation) else { return fail("care 需要 plan、status、reclaim、reopen、protect、budget、run、enable、disable 或 browsers") }
            if operation == "budget" || operation == "protect" { return careList(operation, Array(rest.dropFirst())) }
            if operation == "reopen" {
                let args = Array(rest.dropFirst()), json = args.contains("--json"), ids = args.filter { $0 != "--json" }
                guard !ids.isEmpty else { return fail("care reopen 需要至少一个 bundle id") }
                if let bad = ids.first(where: { $0.hasPrefix("-") || !AppProtection.validPattern($0) || $0.hasSuffix("*") }) { return fail("不是有效的 bundle id：\(bad)") }
                return .success(.careReopen(bundleIDs: ids, json: json))
            }
            if operation == "reclaim" { return careReclaim(Array(rest.dropFirst())) }
            let switches: Set<String> = operation == "run" ? ["--json", "--yes", "--dry-run"] : operation == "browsers" ? ["--json", "--yes", "--disable"] : operation == "enable" ? ["--json", "--yes"] : ["--json"]
            return options(Array(rest.dropFirst()), switches: switches).flatMap { found in
                if operation == "enable" && found["--yes"] == nil { return fail("开启后台自动处理须加 --yes；允许已列明的短暂隧道/容器中断") }
                if operation == "browsers" && ((found["--yes"] != nil) == (found["--disable"] != nil)) { return fail("关闭浏览器需要 --yes 或 --disable；关闭后不再打开，下载和页面任务会中断") }
                if operation == "run" && ((found["--yes"] != nil) == (found["--dry-run"] != nil)) { return fail("care run 需要 --dry-run 或 --yes，任选一个") }
                return .success(.care(operation: found["--disable"] != nil ? "retain-browsers" : operation, json: found["--json"] != nil, dryRun: found["--dry-run"] != nil))
            }
        case "process":
            guard let action = rest.first, ["quit", "restart"].contains(action) else { return fail("process 需要子命令 quit 或 restart") }
            return options(Array(rest.dropFirst()), switches: ["--json", "--yes", "--dry-run"], valued: ["--pid", "--token"]).flatMap { found in
                let dry = found["--dry-run"] != nil, yes = found["--yes"] != nil
                guard dry != yes, let raw = found["--pid"], let pid = Int32(raw), pid > 1,
                      let token = found["--token"], ProcessIdentity.validToken(token, pid: pid) else {
                    return fail("process 需要 --pid、诊断中的 --token，以及 --dry-run 或 --yes（任选一个）")
                }
                return .success(.processAction(json: found["--json"] != nil, dryRun: dry, action: action, pid: pid, token: token))
            }
        case "watch":
            return options(rest, switches: ["--json"], valued: ["--interval", "--count"]).flatMap(watchOptions)
        case "app":
            guard let action = rest.first else { return fail("app 需要子命令：status 或 quit") }
            let flags = Array(rest.dropFirst())
            switch action {
            case "status":
                return options(flags, switches: ["--json"]).map { .appStatus(json: $0["--json"] != nil) }
            case "quit":
                return options(flags, switches: ["--json", "--dry-run", "--yes"], valued: ["--pid"]).flatMap { found -> Result<CLICommand, CLIUsageError> in
                    let dryRun = found["--dry-run"] != nil, confirmed = found["--yes"] != nil
                    if dryRun && confirmed { return fail("--dry-run 与 --yes 只能选一个") }
                    if !dryRun && !confirmed { return fail("app quit 会移除菜单栏图标：加 --yes 确认，或加 --dry-run 只查看") }
                    var pid: Int32?
                    if let raw = found["--pid"] {
                        guard let value = Int32(raw), value > 0 else { return fail("--pid 须为正整数（现为 \(raw)）") }
                        pid = value
                    }
                    return .success(.appQuit(json: found["--json"] != nil, dryRun: dryRun, pid: pid))
                }
            default:
                return fail("未知的 app 子命令：\(action)（可用 status、quit）")
            }
        case "guide":
            return .success(.guide(arguments: args))
        case "config", "update":
            // The shared「配置与更新」command layer parses and answers these itself, usage errors included.
            return .success(.lifecycle(arguments: args))
        case "--product-basics-self-test":
            return rest.count <= 1 ? .success(.productBasicsSelfTest(dir: rest.first)) : fail("--product-basics-self-test 最多接受一个目录")
        case "--lifecycle-self-test":
            return rest.count <= 1 ? .success(.lifecycleSelfTest(dir: rest.first)) : fail("--lifecycle-self-test 最多接受一个目录")
        case "--snapshot":
            return rest.count == 1 ? .success(.snapshot(path: rest[0])) : fail("--snapshot 需要一个 PNG 路径")
        case "--ui-self-test":
            return rest.count <= 1 ? .success(.uiSelfTest(dir: rest.first)) : fail("--ui-self-test 最多接受一个目录")
        case "--background":
            return rest.isEmpty ? .success(.gui(benchmark: nil)) : fail("--background 不接受其他参数")
        case "--benchmark":
            return rest.count == 1 ? .success(.gui(benchmark: rest[0])) : fail("--benchmark 需要一个输出文件路径")
        default:
            return fail("未知参数：\(first)")
        }
    }

    private static func fail(_ message: String) -> Result<CLICommand, CLIUsageError> {
        .failure(CLIUsageError(message: message))
    }

    /// `care reclaim`: `--only` may repeat, so it is collected before the shared flag parser sees the rest.
    private static func careReclaim(_ args: [String]) -> Result<CLICommand, CLIUsageError> {
        var only: [String] = [], others: [String] = [], index = 0
        while index < args.count {
            let arg = args[index]
            if arg == "--only" || arg.hasPrefix("--only=") {
                var value: String?
                if arg == "--only" { index += 1; value = index < args.count ? args[index] : nil } else { value = String(arg.dropFirst(7)) }
                guard let value, AppProtection.validPattern(value), !value.hasSuffix(".*") else { return fail("--only 需要一个 bundle id（形如 com.example.App）") }
                if AppProtection.locked(bundleID: value) { return fail("--only 不能指向受保护的应用：\(value)") }
                if !only.contains(where: { $0.lowercased() == value.lowercased() }) { only.append(value) }
            } else { others.append(arg) }
            index += 1
        }
        return options(others, switches: ["--json", "--yes", "--dry-run", "--keep-apps", "--keep-background"]).flatMap { found in
            let dry = found["--dry-run"] != nil, keepApps = found["--keep-apps"] != nil, keepBackground = found["--keep-background"] != nil
            guard dry != (found["--yes"] != nil) else { return fail("care reclaim 需要 --dry-run 或 --yes，任选一个；--yes 会关闭未受保护的应用、结束空闲系统后台并做一次压力回收") }
            if keepApps && !only.isEmpty { return fail("--keep-apps 与 --only 不能同时使用") }
            if keepApps && keepBackground { return fail("--keep-apps 与 --keep-background 同时使用时没有可做的事") }
            return .success(.careReclaim(json: found["--json"] != nil, dryRun: dry, keepApps: keepApps, keepBackground: keepBackground, only: only))
        }
    }

    /// `care budget set <GiB> | idle <minutes> | on | off | close-apps | keep-apps | status` and `care protect add <id> | remove <id> | list | reset`:
    /// one action word, then its value when it takes one, then flags.
    private static func careList(_ operation: String, _ args: [String]) -> Result<CLICommand, CLIUsageError> {
        let valued = operation == "budget" ? ["set", "idle"] : ["add", "remove"], plain = operation == "budget" ? ["on", "off", "close-apps", "keep-apps", "status"] : ["list", "reset"]
        let usage = operation == "budget" ? "care budget 需要 set <GiB>、idle <分钟>、on、off、close-apps、keep-apps 或 status" : "care protect 需要 add <bundle id>、remove <bundle id>、list 或 reset"
        guard let action = args.first, plain.contains(action) || valued.contains(action) else { return fail(usage) }
        let takesValue = valued.contains(action)
        guard !takesValue || args.count >= 2 else { return fail(usage) }
        let value = takesValue ? args[1] : nil
        return options(Array(args.dropFirst(takesValue ? 2 : 1)), switches: ["--json"]).flatMap { found in
            let json = found["--json"] != nil
            if operation == "protect" {
                if let value, !AppProtection.validPattern(value) { return fail("不是有效的 bundle id：\(value)（形如 com.example.App，或 com.example.* 表示该前缀下全部）") }
                return .success(.careProtect(action: action, pattern: value, json: json))
            }
            guard let value else { return .success(.careBudget(action: action, value: nil, json: json)) }
            let range = action == "idle" ? AppClosurePlanner.idleRange : MemoryBudget.gibRange
            guard let number = Double(value), number.isFinite, range.contains(number) else {
                return fail(action == "idle" ? "空闲阈值须为 \(Int(range.lowerBound)) 到 \(Int(range.upperBound)) 之间的分钟数（现为 \(value)）"
                    : "预算须为 \(Int(range.lowerBound)) 到 \(Int(range.upperBound)) 之间的 GiB 数（现为 \(value)）")
            }
            return .success(.careBudget(action: action, value: number, json: json))
        }
    }

    /// Flags as `--name` or `--name value` / `--name=value`. Unknown or repeated flags are usage errors.
    private static func options(_ args: [String], switches: Set<String>, valued: Set<String> = [])
        -> Result<[String: String], CLIUsageError> {
        var found: [String: String] = [:]
        var index = 0
        while index < args.count {
            var name = args[index], value: String?
            if let eq = name.firstIndex(of: "="), name.hasPrefix("--") {
                value = String(name[name.index(after: eq)...])
                name = String(name[..<eq])
            }
            if found[name] != nil { return .failure(CLIUsageError(message: "重复的参数：\(name)")) }
            if switches.contains(name), value == nil {
                found[name] = ""
            } else if valued.contains(name) {
                if value == nil {
                    guard index + 1 < args.count else { return .failure(CLIUsageError(message: "\(name) 需要一个值")) }
                    index += 1
                    value = args[index]
                }
                found[name] = value
            } else {
                return .failure(CLIUsageError(message: "未知参数：\(args[index])"))
            }
            index += 1
        }
        return .success(found)
    }

    private static func watchOptions(_ found: [String: String]) -> Result<CLICommand, CLIUsageError> {
        var options = WatchOptions(json: found["--json"] != nil)
        if let raw = found["--interval"] {
            guard let value = TimeInterval(raw), value.isFinite, watchIntervalRange.contains(value) else {
                return fail("--interval 须为 1 到 3600 之间的秒数（现为 \(raw)）")
            }
            options.interval = value
        }
        if let raw = found["--count"] {
            guard let value = Int(raw), value >= 1 else { return fail("--count 须为正整数（现为 \(raw)）") }
            options.count = value
        }
        return .success(.watch(options))
    }
}

// MARK: - Output

enum CLIOutput {
    static func json<T: Encodable>(_ value: T, pretty: Bool) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return String(decoding: try encoder.encode(value), as: UTF8.self) + "\n"
    }

    /// One unbuffered write per call, so streamed lines reach pipes whole and in order.
    static func write(_ text: String, to handle: FileHandle = .standardOutput) {
        handle.write(Data(text.utf8))
    }

    static func statusLines(_ s: MetricsSnapshot) -> [String] {
        var lines = [MetricFormat.status(s)]
        if let m = s.memory {
            lines.append("内存 \(MetricFormat.gib(m.usedBytes)) / \(MetricFormat.gib(m.totalBytes)) · 压力\(m.pressure) · 交换 \(m.swapUsedBytes.map(MetricFormat.gib) ?? "—")")
        }
        if let d = s.disk {
            let warn = d.level == .critical ? " · 已用达到 \(Int(MetricThresholds.diskCriticalPercent))%，空间紧张"
                : d.level == .warning ? " · 已用超过 \(Int(MetricThresholds.diskWarnPercent))%" : ""
            lines.append("磁盘剩余 \(MetricFormat.gb(d.availableBytes)) / \(MetricFormat.gb(d.totalBytes))\(warn)")
        }
        return lines
    }

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    static func watchLine(_ s: MetricsSnapshot) -> String {
        let errors = s.errors.isEmpty ? "" : "  · " + s.errors.joined(separator: " · ")
        return "\(clock.string(from: s.sampledAt))  \(MetricFormat.status(s))\(errors)\n"
    }
}

// MARK: - Failures

/// The shared failure shape for `--json`: `{"ok": false, "error": {"code", "message"}}`. Commands that already
/// printed a failure object keep every key they had; the `error` object is added next to them.
enum CLIFailure {
    static func object(code: String, message: String, extra: [String: Any] = [:]) -> [String: Any] {
        var object = extra
        object["ok"] = false
        object["error"] = ["code": code, "message": message]
        return object
    }

    /// Adds `error` to an already encoded failure result. Text that is not a JSON object is returned unchanged.
    static func annotate(_ json: String, code: String, message: String) -> String {
        guard var object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { return json }
        object["error"] = ["code": code, "message": message]
        let options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: options) else { return json }
        return String(decoding: data, as: UTF8.self) + "\n"
    }
}

// MARK: - Quitting

enum CLIProcess {
    /// SIGTERM each pid, then wait up to `timeout` for all of them to exit. A pid that is already gone is not an
    /// error. Returns the pids still alive at the deadline and any signal errors. Used by `app quit --yes`.
    static func terminate(_ pids: [pid_t], timeout: TimeInterval = 5) -> (stillRunning: [pid_t], errors: [String]) {
        var errors: [String] = []
        for pid in pids where kill(pid, SIGTERM) != 0 && errno != ESRCH {   // ESRCH: already gone
            errors.append("pid \(pid): \(String(cString: strerror(errno)))")
        }
        let deadline = Date().addingTimeInterval(timeout)
        var still = pids.filter(isAlive)
        while !still.isEmpty && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
            still = still.filter(isAlive)
        }
        return (still, errors)
    }

    /// Alive = the pid exists (EPERM also means it exists). A child of this process that has exited is reaped first,
    /// so it does not linger as a zombie; for any other pid waitpid just fails with ECHILD.
    static func isAlive(_ pid: pid_t) -> Bool {
        if waitpid(pid, nil, WNOHANG) == pid { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }
}

// MARK: - Sampling commands

enum CLISampling {
    /// A fresh reading with a CPU baseline: first sample, wait, second sample (disk read on the first).
    static func freshSnapshot(warmup: TimeInterval = 1) -> MetricsSnapshot {
        let sampler = MetricsSampler()
        _ = sampler.sample()
        Thread.sleep(forTimeInterval: warmup)
        return sampler.sample()
    }

    /// Streams readings at the App's cadence from one sampler (disk cached for diskInterval, like the App).
    /// Stops after `count` records or when `stop` is signalled. Returns the exit code: 1 if any record had errors.
    static func watch(_ options: WatchOptions, stop: DispatchSemaphore, warmup: TimeInterval = 1,
                      emit: (String) -> Void) throws -> Int32 {
        let sampler = MetricsSampler()
        _ = sampler.sample()
        if stop.wait(timeout: .now() + warmup) == .success { return 0 }
        let start = ProcessInfo.processInfo.systemUptime
        var emitted = 0, failed = false
        while true {
            let snapshot = sampler.sample()
            failed = failed || !snapshot.ok
            let line = try options.json ? CLIOutput.json(snapshot, pretty: false) : CLIOutput.watchLine(snapshot)
            emit(line)
            emitted += 1
            if let count = options.count, emitted >= count { break }
            let next = start + Double(emitted) * options.interval
            let wait = max(0, next - ProcessInfo.processInfo.systemUptime)
            if stop.wait(timeout: .now() + wait) == .success { break }
        }
        return failed ? 1 : 0
    }

    /// SIGINT/SIGTERM/SIGHUP set the returned flag instead of killing the process, so a reclaim in progress can end
    /// its pressure tool before the command exits.
    static func flagOnSignals() -> (StopFlag, [DispatchSourceSignal]) {
        let flag = StopFlag()
        let sources = [SIGINT, SIGTERM, SIGHUP].map { number -> DispatchSourceSignal in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global(qos: .userInitiated))
            source.setEventHandler { flag.set() }
            source.resume()
            return source
        }
        return (flag, sources)
    }

    /// SIGINT/SIGTERM signal the returned semaphore instead of killing the process mid-line.
    static func stopOnSignals() -> (DispatchSemaphore, [DispatchSourceSignal]) {
        let stop = DispatchSemaphore(value: 0)
        let sources = [SIGINT, SIGTERM].map { number -> DispatchSourceSignal in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global(qos: .utility))
            source.setEventHandler { stop.signal() }
            source.resume()
            return source
        }
        return (stop, sources)
    }
}
