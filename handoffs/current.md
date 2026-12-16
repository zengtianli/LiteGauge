# 轻仪 LiteGauge · 当前交付

## 2026-12-16 · 0.8.2 (27) 公开发版

本人 2026-12-16 说“发”。在 Air 上经 appship 发。

- GitHub Release v0.8.2 已发布并标为 Latest：zip、dmg、SHA256SUMS 三件，App 与 DMG 公证 Accepted，源码提交 `7f95e3e`，zip SHA256 `62213286…`，下载回读一致。
- 官网 https://litegauge.tianli.cyou 已是 0.8.2：`release/latest.json` 改为 0.8.2（`b990f97`），经 Lintel 上线，逐文件哈希回读一致，VPS 本机回读下载包哈希一致。
- 私有更新渠道没动：12-13 已有 0.8.2 (27) 的公证包，同版本同构建号不能覆盖；12-13 以来源码没变，两台装的就是那份，所以不升构建号。GitHub 上的包是同一份源码的另一次构建，主程序哈希不同，下次发版升构建号后对齐。
- 没做：官网正文没加供电电压、断电诊断的介绍；0.8.2 的性能没测；`perf/acceptance/*` 等 9 个别的进程留下的未提交改动没动。
- 发布记录全文：`~/Apps/appship/handoffs/litegauge-0.8.2-20261216.md`。

## 2026-12-13 · 断电原因与次数显示、诊断，⌃⌥L 开面板，0.8.2 (27)

本人 2026-12-13：“断电的原因 次数 啥的 显示出来 诊断出来原因”；“litegauge 的显示的电压 我打开也没显示”（面板里没有，只在菜单栏）；“加一个菜单栏打开的快捷键”。

- 做了什么：`Sources/PowerEvents.swift`（wtmp 断电判定、原因码、PowerLog 负载、黑匣子、诊断规则）、`Sources/PowerEventsUI.swift`（断电诊断窗口）；面板加「供电与断电」块（实时电压功率、次数、结论、按钮）；`litegauge power status [--json]`；⌃⌥L 用共享 `MenuBarHotKey`。
- 本机诊断结果（12-13 09:50）：9-30 起异常断电 94 次、正常关机 29 次；24 小时 11 次、7 天 19 次、30 天 61 次。原因码存下来的 2 次（12-06 23:04、12-13 00:58）都是主供电欠压 `vddmain_uvlo`，其余没有关机记录也没有崩溃报告。有负载读数的 12 次断前整机 4–28 W，12-12 15:30 跑到 49 W 没断，所以不是负载过重；7 次是开机后 15 分钟内又断。结论：供电链（充电宝、USB-C 线、诱骗/降压板）。
- 验证：核心 423 项通过（新增 12 项：原因分类、断电判定、原因来源、黑匣子落盘与启动归档、负载依据、命令解析、实时 wtmp）；`--ui-self-test` 220 项全过（新增窗口报告、面板块、菜单动作）；离屏面板图目视；实机按 ⌃⌥L 弹出、再按关上（截图核过），另起进程注册同一组合，轻仪运行时被拒、退出后可注册，确认是轻仪持有。`chapter l10n strings` 缺英文 0。
- 局限：黑匣子从 0.8.2 起才有，之前的断电没有断前电压；锁屏、睡眠时采样暂停，断前读数是暂停前的。原因码内核只留最近一次，之前的大多没存（只有 PowerLog 偶尔记的）。
- 签名公证：App 第二次提交 Accepted（549477ae-c8a7-45c6-8d79-0b55357d691c）并装订，已重装，`spctl` 认 Notarized Developer ID，运行 PID 86703，程序哈希与构建一致（850ff212…）。DMG（`build/release/LiteGauge-0.8.2-arm64.dmg`，已签名）公证上传连续 3 次 `HTTPClientError.deadlineExceeded`（含 `--no-s3-acceleration`；公证接口和 S3 都能连通，第一次 App 上传也是这样超时），没公证，`release.json`/`SHA256SUMS` 还是 0.8.1 的。发版前重跑 `scripts/package-release.sh`，或换个网络再交 DMG。
- 没做：Air 没装；公开仓没推、没发版；截图没重拍。

## 2026-12-13 · 菜单栏加供电电压，0.8.1 (26) 已装在 Mini

本人 2026-12-13：Mini 用移动电源 + USB-C 供电后反复主供电欠压断电（排查见 `~/Dev/wiki/topics/infra/mac.md`「Mini 断电（2026-12-12～13）」），要求“做成个可以显示出来，在菜单栏即可”。

- 做了什么：`Sources/PowerInput.swift` 经 AppleSMC 读 `VD0R`（直流输入电压）、`ID0R`（电流），随原 2 秒采样；菜单栏 Mini 组右侧 32pt 一块，上行 `DC 32W`、下行 `12.48V`，12 V 轨 <12.0 黄、<11.5 红。开关「菜单栏显示供电电压」默认开（菜单、设置、`litegauge menubar power on|off`）；`litegauge status --json` 多出 `power`。
- 验证：核心 411 项通过（新增 5 项，含本机实时读数）；`--ui-self-test` ok；装到 /Applications，运行实例 PID 62446 是 0.8.1 (26)，可执行文件哈希与构建一致；实机截图菜单栏显示 `DC 32W / 12.48V` 绿色；`scripts/promise.py` 4 项对上（Air 连不上，只核了本机）。
- 签名公证：`CODE_SIGN_IDENTITY="Developer ID Application: tianli Zeng (B9LJH93LA4)" bash scripts/package-release.sh`（notary 用环境里的 ASC_KEY_ID/ASC_ISSUER_ID），App 与 DMG 均 accepted 并装订，产物在 `build/release/`；公证后的构建已重装，`spctl` 认 Notarized Developer ID，运行 PID 73880。
- 没做：`chapter l10n check` 为 retest（只因截图输入变了，字符串齐全），截图没重拍；Air 没装；公开仓没推、没发版。
- 局限：菜单栏 2 秒刷新一次，抓不到断电那一瞬间的电压；实测这块降压板稳压很硬（30 秒内 2.1–3.1 A，电压 12.483–12.489 V），断电是突然掉没，不是慢慢降。

## 2026-12-07 · 取消归档，在 Air 上重建，0.8.0 (25) 已装机

源码由 Air 同步备份重建；进程序坞与 ⌘Tab、中英界面与双名、资源建议窗口勾选批量与撤销、立即刷新快捷键可关可换、阈值文案热更新、更新改走私有渠道。Chapter 的基础四项、热更新、多语言、界面功能对照四项验收通过，测试阶段通过。12-09 已推公开仓（`0a01261`），没发版、没部署官网。全文与待办见 [restart-20261207.md](restart-20261207.md)。

## 2026-10-11 · C 款 0.7.1(24) 已在双机正式运行

用户回复“c”，采用当前独立HTML的C款：总204pt，原资源区116pt不变，三路线宽26/28/30pt，延迟与速率红黄绿、未知/空闲灰，自动选择用短线。沿原任务litegauge-routes-20261011接续，新增本轮产物在output/compact-c；Mini实现/核心与静默渲染验证，Air原登录会话签名公证同一冻结包，再沿原私有更新/安装入口使双机同版。完成谓词为核心与离屏检查通过、原资源像素保留、深浅色实际渲染检查、正式发行包与双机运行程序SHA一致。仅本次界面/状态模型增量，不重测已完成的路由/双向网络功能；单轮25分钟，公证超时沿原回执接续，不重复提交。

已通过400核心检查、142离屏检查与独立只读源码核对，原资源像素保持、三色与选中短线/空闲/未知/等级独立刷新全部通过；浅深色真实同源图已目视。菜单栏从284pt收紧到204pt，原116pt资源区未改。延迟≤100ms绿、≤300ms黄、更高红；新鲜的正速率≥1MB/s绿、≥100KB/s黄、更低红，空闲/未知灰。菜单栏、详情与CLI共用PairLink等级，选中短线不盖状态色。README与原截图管线、带示例数据标记的同源静态素材均已更新。

冻结包build/compact-c-20261011/LiteGauge.app，签前SHA 811994f2920ec7bf8e94aee070842432c284b9246a203a9dfc3e1e98819dbfe9；Air原login_run litegauge-compact-c-20261011一次性完成App/DMG签名公证（均Accepted），正式包在原任务output/compact-c/release，private/bundle更新源双机一致。本轮未公开发布。

Mini PID51927、Air PID66184均实际运行0.7.1(24)，原bundle-install-helper核动态/静态/bundle代码身份一致，主可执行SHA均为ffeadb64a442d54e2bd2758ac012c261bfe553bb6f24fe5c431a898904f867d6。原发行/更新源单产品审计1/1通过，原策略及偏好指纹不变。Mini沿原install.sh --restart，Air沿原签名software-install任务20261011-0000-software-c4ded273cd118a8970d3-air，done/verified、execution_count=1；产物回传后仅续验回执，无重复安装。最终证据output/compact-c/acceptance.json及两机installed.json。

本次发现现有冻结Cadence后台用sys.executable调用claims子脚本时，实际解释器为tl-automation，导致paired-admission-deferred；并且Air原自动取件未及时收到本任务。沿正常Python调用原固定软件owner、原push和同ID完成回执核验收口；未改后台、未新建安装器、未扩大为Cadence修复。此运行缺口留给原Cadence责任源后续处理。工作树含历史未提交改动，本轮不混提；保留冻结来源指纹与本轮增量证据。

## 2026-10-11 · 只收紧连接三列，保留原资源与状态色，待本人选择

最新纠正：本人只要求三条连接紧凑，不能破坏原Air/Mini资源区、负载红黄绿；延迟越低越绿、越高越红，中间黄，速度也按好坏着色。要求参考已经做好的实现，将这类产品思维govern到harness。当前原任务output/design-preview/index.html为完整离线HTML，A清楚三列228pt、B紧凑三列214pt、C更紧三列204pt同页对比，全部保留原116pt资源区和三条延迟/速度。原CPU60/90%、磁盘>90/97%、内存压力判定与StatusRenderer色板、PairLink速率格式已对照复用；新增延迟/速度门槛标为预览提议，空闲/未知灰，自动选路用短线而非蓝色盖状态。可切三色、ET最快、空闲、未知、资源告警及深浅色。1280/736/320px、颜色/选择/告警/未知/文字列界检查通过，两色整页已目视。Lumen原成果v5已读回、标题更新，旧四款不再是当前方案。

永久CLI交付规程e8d1e8f9已收口；本轮通用状态原则在HARNESS、products原产品流程、app技能与五平台入口同步，私有原仓限定提交83bed14f，双机maintain apply/check与共享体积9996B通过。原装机0.7.0及后台仍保留，待本人选择后实现，不重新询问已明确的颜色/原资源约束。

用户继续明确“写到harness是agent、claude md、hooks、memory这些”。现已补原correction-recall的状态设计与govern范围提醒、原Home user-preferences及topic-index，并在harness技能和口头信号规程注明整套责任范围，限定提交764a99cd。Claude生成正文直接含状态原则；Codex生成AGENTS沿唯一HARNESS加载；记忆仍在原namespace，SessionStart可发现索引。Air/Mini同源SHA一致、maintain check通过，Codex原生UserPromptSubmit均enabled/trusted，Claude/Codex真实注册命令路径的设计/govern提醒触发及邻近正常查询安静通过，7组stdin/stdout回归通过；未加阻断hook。当前证据state-govern-full-{air,mini}-check.json与state-govern-result.json。

## 2026-10-11 · 三路线界面，0.7.0(23)

两机已实际安装并运行0.7.0(23)，主可执行SHA一致、发行等级及私有更新源审计通过，原设置不变。直连 / EasyTier / VPS 三列菜单栏、三行延迟与收发明细、自动选路与同步当前路线已实现；358核心、131离屏、41网络回归、双向4MiB SHA及亮暗/真实离屏图目视通过。原连接服务按最低平滑SSH响应延迟选路，保留防抖和传输保护。原Air软件owner done/verified且只执行一次；cc-home本轮原版已提交推私有823e9538。见 [本轮交接](three-routes-20261011.md) 和任务output/acceptance.json。

## 2026-10-09 · 实际中转测试通过，双机0.6.2(22)已装机

直连状态下临时强制两机同步经原VPS通道，4MB随机文件传输及SHA校验通过；两机单条中转连接均显示「直—／转实测速率」，同源真实离屏面板中转116KB/s。测试后原peer配置全量恢复、临时隧道退出，两台已装CLI均direct/fresh。实测发现Syncthing省略空secondary数组时的解析漏洞，已修复并通过348核心、130离屏、6隐私检查；Air／Mini均正式运行公证0.6.2(22)，主可执行0f44f71b…一致，动态运行身份与Gatekeeper通过，保留本轮既有用户设置。正式包build/release，未公开发布。见 [中转实测与修复证据](relay-test-20261008.md)。

## 2026-10-08 · 直连／中转双速度，Air／Mini 已同版公证装机

两台均正式运行0.6.1(21)：Mini PID66387、Air PID58872，主可执行SHA256 8c795ddd…逐字节相同，运行代码身份、Developer ID签名、公证票据与Gatekeeper均通过。固定“直／转”两行，直连不可用显示—，中转显示自身实测收发速率；菜单、详情、设置及CLI可关闭。342核心、130离屏、6隐私检查通过；两机真实直连、资源／AI回读均ok，原策略与偏好指纹不变。Air由原固定software-install owner装机，回执done且只执行一次；签名钥匙串问题已用原生GUI域一次性任务解决，没有改钥匙串权限。公证包已保存build/release，本轮未公开发布。物理外网中转未切换实测，计数差值及切换逻辑已测试。见 [交付与证据](link-speeds-20261008.md)。

## 2026-10-08 · Mini 的 Air 读数已恢复，原后台自动续采通过

修复 Mini 缺少 device.macair 来源及 Air 缺少原会话 reader 两个运行配置漏项；已装轻仪两台资源／AI 均 fresh，原 collector 下一轮自然更新通过。无需重新安装或重启，LiteGauge 仍为 0.6.0(20)，两台原运行实例保留，Mini 配置/策略与可执行指纹不变。真实数据离屏面板已看图核验。见 [本轮原因和证据](air-readings-20261008.md)。

## 2026-10-08 · 两机实际装上0.6.0(20)，后台自动对齐已接Cadence

用户指出Mini仍旧版后，本轮已沿原签名任务和install.sh --restart更新Mini；Air/Mini均实际运行0.6.0(20)，主可执行ffe9c5da…逐字节一致，Mini新PID45785，固定Air/Mini两组116pt。用户策略/保护名单不变。安装器首轮报启动等待超时，但实际新版随后就绪，已回读唯一实例和公证签名，没有重复安装。原件在 mac-pair/tasks/litegauge-dual-install-20261008/。

两机Cadence亦已更新1.5.0(40)并启用原独立后台的软件自动对齐；关闭界面继续，正常软件差异不需要本人提醒。全链说明见 [Cadence交接](/Users/tianli/Apps/cadence/handoffs/software-sync-20261008.md)；双机证据在 `/Users/tianli/mac-pair/tasks/mac-software-sign-install-20261008/output/acceptance.json`。本轮没有公开发布。

## 2026-10-08 · Air／Mini 各自资源与 AI，0.6.0 (20) 已装机并公证

用户批准 HTML：两组各 56 pt，含分隔 116 pt，每台 CPU／内存／磁盘／各自 AI 工作主会话比例，界面没有 AI 合计。两台独立过期、离线和部分覆盖，不使另一台有效数据失效。312 核心、120 离屏检查通过；原 Cadence 1.4.4 (36) 已配套安装并自然产出 hosts 摘要，安装版两台资源／AI 回读通过，用户策略配置保持。公证 App／DMG Accepted，已装版 stapler 与 spctl 通过。详见 [交接与证据](dual-mac-20261008.md)。本轮仅装 Air，Mini 路径以隔离回归验证；未公开发布。

## 2026-10-08 · 不同 Wi-Fi 时 Mini 与 AI 会话恢复

已修复本机 SSH 局域网探测信号退出导致外网回退被中断的问题；探测超时现在以普通失败进入既有 VPS 通道。原 Cadence 自然周期和已装轻仪 0.5.6 (19) 已回读 Mini 资源／会话均 fresh、ok:true，未改 App 包或用户策略，无需重装。真实跨网新连接及 OpenSSH 路由分支回归完成，详见 [本轮交接](away-network-20261008.md)。

## 2026-10-07 · Mini 资源对照，0.5.6 (19) 已装机并公证

本机／Mini CPU、内存压力、交换和磁盘已在详情面板并排显示；Agent 读 `litegauge resources status --json`。正式冻结 Cadence 引擎真实 Mini 采样与 LiteGauge 已装 CLI 消费通过；299 核心、113 离屏检查通过，配置和历史保持。原 Cadence collector 负责采样，未加服务或定时器。详见 [本轮交接](mini-resources-20261007.md)。mac-pair 原 Mini writer 未释放，验收原件暂存 build/mini-resources，未绕过项目写入准入。

## 2026-10-07 18:40 · Agent 命令入口第二轮：「升级到新版」与同步状态那句有命令，0.5.5 (18) 公证装机

来源：全产品「每项功能都能不点界面完成」第二轮。共用层定稿后「升级到新版」和「配置同步状态那句话」都有命令，轻仪的帮助、测试、自检、登记跟上并装机。声明会话 `agentcli2-litegauge`。这个单元由两个执行者接力：前一个 17:46 开工，18:05 随主会话重启被结束，没有留下回报；本节由接续者写，前任留下的每处改动都读过、测试都重跑过才沿用。

结果：

- 装上了。0.5.5 (17) → 0.5.5 (18)，装前装后 `spctl -a -vv` 都是 accepted / Notarized Developer ID，`stapler validate` 通过。可执行 SHA256 `f9e5752f72363008…` → `c9c64e456d5d79e7…`。菜单栏实例后台重启，pid 87514 → 55540，装机前后最前面的应用都是 Ghostty。
- 换下的 0.5.5 (17) 在 `~/.Trash/litegauge-0.5.5-20261007-183441/LiteGauge.app`（安装脚本自己放的）。
- `chapter agent-cli`：上次验收（12:03）未通过，35 项 = 命令 30、仅在窗口 3、暂缺 2；现在 `passed`，37 项 = 命令 34、仅在窗口 3、暂缺 0（多出的 2 项是下午 D 布局那轮加的 AI 会话摘要与跳转，不是本轮加的）。

新命令（都来自共用层，轻仪只接线）：

- `litegauge update install --yes [--dry-run] [--json]`：设置窗口「升级到新版…」那条路。没有新版退出 0、`installed:false`；`--dry-run` 报 `would_install{from,to}`；有新版缺 `--yes` 退出 2（`confirmation_required`）；窗口里是「下载新版…」的情形退出 1（`manual_install`，带安装包地址）；成功时旧 App 移到废纸篓（`old_app_cleanup:"trashed"`、`backup` 为 null）。
- `litegauge config status` 多了 `sync_status{text, at, from, live}`：开关下面那句同步状态。原有字段没变。
- `update check` 的 `upgrade` 多了 `command`。

改了什么：

- `Sources/CLI.swift`：顶层帮助删掉「暂无命令」两行，加 `update install` 的用法、`--json` 形状、error.code（`manual_install`、`needs_product_installer`、`upgrade_failed`、`app_busy`、`replace_failed`、`cleanup_failed`）和退出码说明；`update install --yes` 列进「有真实后果的写命令」。
- `Sources/ProductLifecycle.swift`：帮助直接拼共用层的 `helpRead` / `helpWrite`；`runningApp` 交给共用层（升级前退出的就是它）；隔离运行（设了 `APP_LIFECYCLE_SUPPORT_DIR`）且 `LITEGAUGE_UPDATE_CHANNEL` 以 `test.` 开头时才换成一次性的本地渠道，其余情况一律是 GitHub 正式发行；隔离运行只认 `LITEGAUGE_LIFECYCLE_APP_PID` 指的那个进程，不看也不退出本人正在运行的实例。
- 生命周期自检 `--lifecycle-self-test` 从 43 项加到 56 项：同步状态那句（初值、运行中的 App 此刻那句与窗口逐字相同、App 没在运行时取记录、关闭后回到「已关闭」）；`update install` 没有发行记录、没有新版、`--dry-run`、缺 `--yes`、多余参数；`update check` 的 `upgrade.command` 与窗口入口名；全程不带 `--yes`，核对被测 App 没被替换、没有下载任何东西。
- `Tests/main.swift`：核心测试 276 → 278 项（帮助不再有「暂无命令」、登记里没有 missing、新形状与 error.code）。
- `project.yaml` `sop.agent_cli`：「升级到新版… / 下载新版…」改 `command: litegauge update install`，「同步状态那句话」改 `command: litegauge config status`，「设置…」的说明去掉「暂缺的两项另列」。
- `Info.plist` 构建号 17 → 18（版本号 0.5.5 没动；没有跑发版脚本）。
- README 中英文、CHANGELOG、`scripts/accept/lifecycle.sh` 的说明同步。
- 四份共用副本（AppLifecycle / AppConfiguration / AppLifecycleUI / AppLifecycleCLI）与总部现版逐字节相同（`3033bc6f… / ba4d6aa1… / fb946d73… / f33393d9…`，开工时、构建后各核一次），没有产品自己的本地改动。

怎么验的：

- `CODE_SIGN_IDENTITY=Developer ID Application… bash build.sh`：核心测试 278 项通过。
- 对构建产物：`bash scripts/accept/lifecycle.sh` 56 项通过，背靠背回退 0 次，共跑命令 417 条；`--ui-self-test` 108 项通过。两个都是离屏，没有窗口上屏、没有状态栏图标。
- 另在隔离环境里手工跑了一遍公证过的那份（临时策略目录、测试偏好域、临时「云」目录里的一次性渠道，没有联网）：`config status --json` 带 `sync_status`、退出 0；没有发行记录退出 1（`check_incomplete`）；同版本退出 0、`installed:false`；更高版本 `--dry-run` 退出 0 并给出 `would_install`，缺 `--yes` 退出 2（`confirmation_required`），`--no-such` 与多余参数退出 2（`usage`）；被测 App 的可执行前后哈希相同。
- 公证：另存一份提交，提交号 `3e24145b-0fc8-495c-975e-e748738ec416`，Accepted，装订后 `spctl` 与 `stapler validate` 通过，可执行与跑过自检的构建逐字节相同。只做了提交与装订，没有跑 `scripts/package-release.sh`；`build/release/`、`release/latest.json`、GitHub、官网都没动。
- 装机：`bash scripts/install.sh --restart <公证过的副本>`，18:34。装前（18:34:39）装后比对：`defaults export cyou.tianli.litegauge` 相同（空域）；`~/Library/Application Support/LiteGauge/` 141 个文件内容、修改时间、大小全部相同；`care status` 的策略与历史、`care budget status` 的设置、`care protect list` 的 20 条规则全部相同；`~/.local/bin/litegauge` 与 keys.d 软链未变；`TianliApps/Configuration` 下仍没有轻仪的目录。系统后台项列表（`sfltool dumpbtm`）与 LaunchAgents 里装前装后都没有轻仪：产品不自动加登录项。
- 装机版只读验证：`--help` 有 `update install` 各行、没有「暂无命令」；`config status --json` 有 `sync_status`（同步关着：`text` 为「iCloud 配置同步已关闭」）；`update install --no-such --json` 退出 2、`error.code` 为 `usage`。17 条只读或错误参数调用的退出码 18 与 17 逐条相同，其中 15 条 JSON 输出的键也逐条相同（另两条是帮助与不带参数的用法）。
- `chapter sop accept --app litegauge --check agent_cli`：passed。

冲突副本：共 18 个，全部是 10-05 的旧版，当前文件都比它们新，没有「新内容只在冲突副本里」的。落在编译或打包路径里的 13 个由前任移到 `handoffs/sync-conflicts-20261007/`（保留相对路径，不提交）；其余 5 个（CHANGELOG、两份 README、CLAUDE、本文件的冲突副本）没动。

没做或没验证：

- 没有对装机版跑过 `update install --yes`，也没有跑联网的 `update check`。真实替换一次 App 只有共用层自己在夹具 App 上的测试；轻仪这边验的是到替换之前的每一步。GitHub 上的正式发行还是 0.4.1，现在跑 `update install` 只会回「不需要升级」。
- 同步开着时装机版的 `sync_status`（`from: app` 那句）只在离屏自检里验过，没有对本人真实的 iCloud Drive 拨过开关。
- 没跑性能测量，`perf/lightweight.json`、构建与装机回执都没动；`scripts/accept/*` 里会重新构建的四个（functionality、recovery、privacy、native_ui）没跑。
- `scripts/accept/lifecycle.sh` 仍没有登记进 `sop.accept`。

留在磁盘上的：留底与日志在 `build/agentcli2-20261007/`（`before-2/`、`before-3/`、`after/`、`isolated-manual/`、构建与公证记录）；`build/LiteGauge.app` 是签过名、未装订的 18（可执行与装机版相同）；公证过的那份装完后移到了 `~/.Trash/litegauge-agentcli2-notarized-copy-0.5.5-18-20261007-183623/`；前任开工时把上一轮留在 build 里的 0.5.5 (17) 移到了 `~/.Trash/litegauge-build-0.5.5-17-20261007-175920/`。

提交（本机，未推送）：一次提交，信息以 `Agent CLI round 2:` 开头。提交里有登记的两项改动与「设置…」那行、`Sources/ProductLifecycle.swift`、三份有变化的共用副本、`scripts/accept/lifecycle.sh`、agent_cli 验收记录和本节。`Sources/CLI.swift`、`Tests/main.swift`、`Info.plist`、两份 README、`CHANGELOG.md` 带着 0.4.4 到 0.5.5 别的轮次的未提交改动，本轮的修改叠在上面，仍未提交，留给发版流程；`project.yaml` 里 D 布局那轮加的两行 AI 会话登记和本文件里它的 16:42 一节同样没有带进这次提交。

## 2026-10-07 16:42 · D 菜单栏布局与资源负载配色，0.5.5 (17) 已装机并公证

- 用户选定 HTML 方案 D，并明确颜色跟硬盘、内存、CPU 负载变化。固定 56 pt：CPU 上下两行、内存与磁盘竖条在左，AI 工作主会话/全部主会话在右，AI 保持中性色。
- 本轮范围：原生状态项、同源资源等级与 CLI、增量核心/离屏验收、对应静态素材与说明、0.5.5 (17) 签名装机。用户策略不改；不推送、不发 GitHub Release、不部署官网。
- 颜色口径：CPU 60% 黄、90% 红；内存正常/升高/紧张按系统压力；磁盘超过 90% 黄、97% 起红。缺失/未知灰色。部分会话覆盖显示工作数/?，过期或缺失显示 —。
- 完成条件：核心与实际 AppKit 离屏渲染通过，安装后读回版本、唯一运行实例、可执行哈希和用户策略保持；公证沿原打包入口后台执行。

本轮结果：

- StatusRenderer 输出固定 56×18 pt / 112×36 px 的彩色位图，关闭模板着色；CPU 两行、两根资源竖条、AI 两行按 D 排列。CPU 与内存/磁盘各自用同源等级，AI 用中性色。状态按钮自己的 NSView 外观回调触发重绘，不加定时器；观察视图不截获点击。可见文字、半点填充、等级、比例或外观变化时才重绘。
- 核心 276 项通过；最终安装候选的离屏自检 108 项通过，包含实际像素配色、AI 中性色、浅深色、外观回调、压力/会话数独立变化、两位数、缺失和部分来源。验收没有创建状态项、上屏窗口或合成输入。原生图标对照看过；面板与菜单栏静态截图沿原 capture-media.sh --panel-only 更新，manifest 源码哈希一致。原视频沿旧版本保留。
- 16:42 用 scripts/install.sh --restart 安装已验收候选，后台实例 pid 87514；旧 0.5.4 (16) 在 ~/.Trash/litegauge-0.5.4-20261007-164212/LiteGauge.app。已装可执行 SHA256 f9e5752f72363008fa823042f2c88a414e853d35a27f024a1e5151ee9fb1b1ee，与验收候选逐字节相同。
- package-release.sh 在后台重建并完成 App/DMG 公证。App 提交号 b4e47ee9-3f6d-4093-8337-0c016f829621；DMG f4052b4f-746d-4d56-816a-ee3312b96f66。已装候选与公证包的 CDHash 都为 4b84d0516020557337906b700ea90db1a83d0ab3，向已装 App 装订同一公证票据，可执行哈希不变。codesign 的 notarized 要求和 spctl 均通过（Notarized Developer ID）。本地 ZIP/DMG 在 build/release/，没有公开上传或改 release/latest.json。
- 装前/装后 care status 的 policy 与 defaults 域哈希相同，用户策略和开关保留。已装 CLI 的 status 返回 cpuLevel、memory.displayLevel 与 disk.criticalAtPercent，sessions status 返回同源 menuBarRatio。回读时 Cadence 为部分来源：工作 3、已核主会话 7、未知 5，所以菜单栏显示 3/?；不能把 7 当完整总数。
- 短采样（已运行实例，5 秒 CPU 窗口，含辅助进程）footprint 28 MiB、CPU 0.75%；这是用户使用中短样本，不能当正式空闲性能验收，也没有与旧版作同条件比较。30 MB 内存预算内；完整性能重测沿原调度在适当窗口执行，perf/lightweight.json 未改。
- 验收原件在 build/accept-d-layout-20261007/：ui-final-result.json、ui-final/ 图、installed.json、before-install.json、runtime-short.json、package-release.log、sop-check.json。app_sop run --stage test --stage ship --check-only 已执行：原 SOP 的测试绑定/构建 receipt 仍旧，公开发行仍是 0.4.1；其历史账号登记、推广与性能欠项没有扩大成这轮工作。实际构建、验收和安装由上述原件证明，未把原 SOP 标成全绿。
- README 中英文、CLI 字段说明、CHANGELOG、D 的 HTML 预览与项目原版说明已同步。原工作树包含此前多个版本的未提交改动，本轮叠加保留；未提交、未推送、未部署。

验收中修正了本轮新测试的抛出调用/缺少内存行索引，以及旧指示器测试接线。早期重用同一自检目录会碰到前次导航夹具，最终改用新的 ui-final 目录；最终 108 项全部通过。未运行完整生命周期自检、实际用户点击或全量 SOP 验收。

## 2026-10-07 12:10 · 共享「配置与更新」命令层完整接入，回写隐患实测并在共享模块修掉，公证装机

来源：全产品“每项功能都能不点界面完成”。轻仪是第一个 `config` 与 `update` 都走共享命令层的产品，后面的产品照这里铺开（接入办法在 app 技能 `references/platforms.md`「配置迁移与版本更新」，本轮补了一段“完整接入时的几处”）。版本号没动，仍是 0.5.2 (14)；现在装着的是本轮的公证构建，与 10-05 那份 0.5.2 (14) 不是同一个二进制。

做了什么：

- 新文件 `Sources/ProductLifecycle.swift`：产品名、更新源（`.github("zengtianli/LiteGauge")`）、可迁移配置只在这里定义一处。App 启动（`installApp()`）和命令分发（`run()`）都用它，窗口和命令读写同一份。`Sources/AppLifecycleCLI.swift` 是共享层的逐字节副本（`build.sh` 每次构建从原版覆盖）。
- 新命令：`litegauge config status | export -o <文件> [--force] | import <文件> --yes | sync on|off --yes [--dry-run]`、`litegauge update check`。设置窗口因此多出「配置」一组：「使用 iCloud 记住配置」开关（默认关）、「导出配置…」「导入配置…」和一句同步状态。
- 可迁移的配置只有保护名单（`care-policy.json` 的 `protectedApps`、`unprotectedBuiltins`）。自动处理开关、内存预算、是否关闭应用、闲置阈值、异常恢复开关不迁移：预算按本机内存定，开关即同意本机自动关应用或重启后台。这是我定的范围，要放宽在 `ProductLifecycle.portableKeys` 加键；注意共享层的 `validateValue` 拿不到键名，同一个文件里放不同 JSON 类型的键时校验分不清，写错位置会让整份策略读不出，所以目前两个键都是字符串列表。
- App 侧接了 `AppLifecycleCLI.follow`。导入或云端改了保护名单时，沿原有的 `CareStore.policyChanged` 通知让菜单、两个窗口和常驻控制器重读；只拨开关不触发重载（常驻控制器重载会取消进行中的回收，所以先比对可迁移内容）。
- 帮助、登记、README 中英文、CHANGELOG 同步。README 的隐私说明补了一句：开关默认关，打开后只有保护名单存到本人 iCloud Drive。

回写隐患（本轮重点）：

- 新增离屏自检 `--lifecycle-self-test [目录]`，包一层 `bash scripts/accept/lifecycle.sh [LiteGauge.app] [输出目录]`（不构建，测给它的那个 App，跑完删测试偏好域）。本进程就是运行中的 App：跑的是 `installApp()` 这条生产接线，`.prohibited`，不上屏、不进 Dock、没有状态栏图标；真实的 `litegauge config …` 作为子进程经名为 litegauge 的软链执行；每次都另起进程读回存储值。隔离用 `APP_LIFECYCLE_SUPPORT_DIR`、`APP_LIFECYCLE_CLOUD_DIR`、`APP_LIFECYCLE_FOLLOW_CHANNEL` 和一个测试偏好域，本人的策略、偏好、iCloud 不碰。
- 实测发现问题：共享层当时的 `follow` 在收到通知 0.3 秒后把通知里的目标值写回存储。`sync on` 紧接 `sync off` 时，这次写入落在第二条命令之后，`sync off` 返回后另起进程读到的开关又变回开：轻仪上 4 次里 4 次，共享夹具上 8 对里 5 对。单条命令之间留出间隔时不出现，所以上一轮“三轮开关”的测试测不到。
- 修法在共享模块（`swift-shared/AppLifecycleCLI.swift`）：开关只有命令一个写入方，App 跟随时不落盘，等本进程读到的存储值与最新一条通知一致后调 `reconcile()`，只认最新一条通知。修后轻仪自检 43 项通过、背靠背回退 0 次，连续多次运行一致（每次约 1100 条命令）；共享测试 `test_app_lifecycle_cli.py` 66 项通过，新增背靠背一段。
- 自检覆盖：开、关各三轮（跟随、保持 1.2 秒、另起进程读回）；背靠背 on→off 与 off→on 各四组；窗口开关拨动后命令读到、命令拨回后窗口跟随；导入后 App 重读、开关不动、非可迁移字段保留、先备份、文件权限 0600；三种坏文件被拒且策略不变；同步开着时导入到达「云」目录；导出、用法错误、帮助。

装机：

- 构建用与原装机版相同的身份（Developer ID Application，团队 B9LJH93LA4），Apple 公证通过（提交号 3c2420f1-5068-4697-8e26-7b5c544f9879，约 20 秒），装订票据，`spctl -a -vv` 判 accepted / Notarized Developer ID。公证只单独执行了提交与装订，没有跑 `scripts/package-release.sh`，`build/release/`、`release/latest.json`、GitHub、官网都没动。
- `bash scripts/install.sh --restart <公证过的副本>`，11:59 装到 `/Applications/LiteGauge.app`。可执行 SHA256 `ad7b1f8497257cdb41b4eaf579f7e2b3e1520f1d59f28c0c5f0242c06b033cdb`（就是跑过生命周期自检的那个二进制）。旧包（10-05 的公证版，SHA256 `83f5bd2b…`）在 `~/.Trash/litegauge-0.5.2-20261007-115901/`。菜单栏实例后台重启，pid 15945。
- 装前装后比对（装前快照取于安装前一分钟）：`defaults export cyou.tianli.litegauge` 相同（空域，装后也没有生成偏好文件）；`~/Library/Application Support/LiteGauge/` 141 个文件内容、修改时间、大小全部相同；`care status` 的策略与历史相同；`~/.local/bin/litegauge` 与 keys.d 软链未变；启动新版没有创建 `TianliApps/Configuration/cyou.tianli.litegauge`。
- 常驻占用（产品的测法 `measure.py idle <pid> --seconds 60 --with-helpers`）：内存装前 16.0 MB（三次），装后 17.0 MB（四次），高 1.0 MB，在 30 MB 预算内；原因没有分离（本轮代码、上一轮的命令行改动、实例运行时长三者都变了）。CPU 装前 0.73 / 0.71 / 0.80%，装后 0.68 / 0.86 / 0.88 / 0.0%，样本重叠、波动大，分不出高低；装前装后多数样本都高于登记的 0.3% 预算，这一点装前就存在。完整测量（含启动测试实例）要等本人离开时跑 `scripts/measure-sop.py`，本轮没跑；`perf/lightweight.json` 没动。

自查：

- `chapter sop accept --app litegauge --check agent_cli`：退出 1，唯一原因是暂缺 2 项。`chapter agent-cli --json --app litegauge`：status missing，35 项，命令 30、仅在窗口 3、暂缺 2，problems 为空，读回 `litegauge care status`。
- 已装命令实跑（经 `~/.local/bin/litegauge`）：`config status --json` 退出 0（`has_settings` true、`sync_enabled` false、`keys` 只有 `file.0.protectedApps`）；`update check --json` 退出 0（当前 0.5.2 (14)，渠道 0.4.1，`ahead_of_channel`）；`config status --bogus --json`、`update check --bogus --json` 退出 2，stdout 有 `error.code: usage`，stderr 有原因。读命令之后数据目录与偏好仍未变。
- 核心测试 240 项通过（原 236 + 4）。`scripts/capture-media.sh` 的编译清单只做了类型检查，脚本没跑。

暂缺 2 项（按 platforms.md 的口径如实留着）：

- 「导入与导出」一行下的配置同步状态那句话：由运行中的 App 持有，命令读不到。
- 升级到新版… / 下载新版…：命令不做静默安装。

没做或没验证：

- 没有对着本人真实的 iCloud Drive 和真实偏好域拨过开关，真实窗口也没点过；窗口跟随只有上面的离屏自检。
- `--ui-self-test` 与 `scripts/accept/*`（functionality、recovery、privacy、native_ui）本轮没跑：它们会重新构建并覆盖 `build/LiteGauge.app`。`privacy.sh` 的源码排除规则已加上两个生命周期文件，按它的规则手工核过无命中。
- 共享帮助里“升级仍在「配置与更新…」窗口确认”这句对轻仪不准：轻仪的入口是菜单「设置…」。改它要动共享串并再发一轮公证，没有做。
- 源码未提交的部分见下。没有推送，没有发版，没有改发行记录。

提交（都在本机，未推送）：

- 本仓 `e290639`：登记、两个新源码文件、自检包装脚本、agent_cli 验收记录。`Sources/CLI.swift`、`main.swift`、`App.swift`、`Tests/main.swift`、`build.sh`、`scripts/capture-media.sh`、`scripts/accept/privacy.sh`、两份 README、`CHANGELOG.md` 和本文件带着 0.4.4 到 0.5.2 的未提交改动，本轮的修改叠在上面，仍未提交，留给发版流程。所以 HEAD 上的新文件依赖的接线还在工作树里。
- 共享模块（Dev/tools/dev）`7bcf88f`；app 技能 platforms.md（cc-home）`a27b3c65`；Clip 的 `AppLifecycleCLI.swift` 副本刷新 `e7f9b01`（只为让它的 `--check` 通过；Clip 不调 `follow`，没有重新构建或装机）。

过程里两件事：自检中途被我停过一次，留下一个测试偏好域（`appLifecycle.configuration.enabled = true`），已删；试过把测试开关放进临时目录的路径型偏好文件，结果两个运行中的进程之间不同步，自检大面积失败，已改回具名测试域。本机偏好目录里现在没有本产品测试域的文件。

## 2026-10-07 01:10 · 命令行给 Agent：界面功能对照、帮助约定、失败 JSON，已装机

来源：全产品统一要求“每项功能都能不点界面完成”（约定见 app 技能 `references/agent-cli.md`，缺口清单见 Chapter `docs/PRD-agent-cli.md`）。版本号没动，仍是 0.5.2 (14)；源码除 `project.yaml` 外未提交（这些文件本来就带着 0.4.4 到 0.5.2 的未提交改动）。

做了什么：

- 从 `App.swift`（菜单栏与菜单）、`DiagnosticsUI.swift`（诊断窗口）、`SettingsUI.swift` 与 `AppLifecycleUI.swift`（设置窗口）逐项列出 31 项功能，登记在 `project.yaml` 的 `sop.agent_cli`，读回命令 `litegauge care status`。
- 顶层 `--help` 新增四段：读命令与写命令（有真实后果、须 `--yes` 的单列）、各命令的 `--json` 形状、退出码表、“仅在窗口中”三项；另写明暂无命令的两项。窗口项的名字在 `Sources/CLI.swift` 的 `CLI.windowOnly`，核心测试核对它与登记里的 human 项一致。
- 带 `--json` 的参数错误：stdout 输出 `{"ok": false, "error": {"code": "usage", "message": …}}`，stderr 原因与退出码 2 不变。`--json` 的失败结果（status、diagnose、care run、care reclaim、process、app quit 以及设置读写失败）在原有各键之外加 `error.code` / `error.message`；成功输出逐字节照旧。
- `care status --json` 增加 `version`、`build`、`menuBarAppRunning`、`inProgress`、`inProgressPid`；文本输出在有处理进行时多一行。`inProgress` 的来源：`CareLease` 拿到锁后把持有者的进程身份写进 `care-action.lock`，释放时清空；读的一方只读这行字并核对进程还在（pid 与启动时间），不碰锁本身。常驻进程只在真的处理时多写一次几十字节，平时没有新增开销。

对照结果（31 项）：命令 26，仅在窗口 3，暂缺 2。

- 仅在窗口：「资源建议与自动处理…」「设置…」「打开活动监视器…」，都只是把窗口打开，窗口里的每一项另有命令。
- 暂缺：「检查更新…」「升级到新版…」，原因是共享生命周期模块暂无命令入口，由共享模块那边统一做，本仓不各自实现。轻仪调用共享窗口时 `configuration: nil`，所以 iCloud 记住配置、导出、导入三项在轻仪界面里不存在，没有登记。
- 本轮没有新增命令：其余界面功能原有命令已经覆盖，差的是约定（帮助、失败 JSON、读回）。

怎么验的：

- `bash build.sh --test-only` 236 项通过（原 221 + 新增 15：帮助四段与子命令、窗口项与登记一致、失败对象形状、已有键保留、非 JSON 原样返回、租约持有者的写入 / 释放 / 残留判定）。离屏自检 `--ui-self-test` 38 项通过。
- 装机：`CODE_SIGN_IDENTITY=Developer ID Application… bash build.sh`（没有公证），`bash scripts/install.sh --restart`。旧版在 `~/.Trash/litegauge-0.5.2-20261007-010418/`，新可执行 SHA256 `b67107505bb19cab968f3526bcd14b827dc3589b54c73abd22ea3afbc941074a`，菜单栏实例后台重启（pid 32751，计账内存 16.0 MiB，CPU 0.05%）。装前装后比对：`defaults export cyou.tianli.litegauge` 一致（本来就是空的），`~/Library/Application Support/LiteGauge/` 141 个文件哈希全部一致，`care status` 的 policy 与 history 一致。
- `chapter sop accept --app litegauge --check agent_cli`：未通过，唯一原因是暂缺 2 项；登记与帮助无问题（problems 为空，读回命令实际运行退出 0 并输出 JSON）。`chapter agent-cli --json --app litegauge`：status missing，features_total 31、command 26、human 3、missing 2。
- 实跑：`litegauge care status --json` 退出 0；`litegauge care budget bogus --json` 退出 2 且 stdout 有 `error.code: usage`；`process restart --pid 2 --token 2:1:0 --yes --json` 退出 1 且带 `error`（身份不符，在动手前拒绝）。
- 只用命令完成一项界面功能并读回：在隔离的家目录里（`CFFIXED_USER_HOME=<临时目录>`，先用只读命令确认读到的是空策略）执行 `care budget set 6`、`keep-apps`、`idle 30`、`protect add`，`care status --json` 读到对应四个值，`budget off` 后读到记住的 6 GiB；移除锁定保护项退出 1 并带 `error.code: failed`。真实策略与数据目录在这之后仍与装前一致。

没做或没验证：

- 检查更新、升级到新版没有命令（见上）。
- `inProgress` 为 true 的情形只有核心测试（临时目录里的真实租约），没有在真实数据目录里等到一次自动处理来观察。装机前的旧常驻进程不写这行字，所以只对本次装机之后的处理有效。
- 没有在真实设置上做写入（不改本人现有设置）；“界面里改、命令读到”与“命令改、界面跟着变”沿用 0.5.2 的离屏自检和 `CareStore.policyChanged` 通知，没有真实点击。
- 没跑 `scripts/accept/*`、没更新 `docs/media`、没公证、没发版、没推送。`README` 中英文与 `CHANGELOG` 已补一句，随其余未提交改动一起留给发版流程。

## 2026-10-06 00:10 · govern：装机不再询问，开关与设置窗口成为共享标准

证据：0.5.2 改完后我按本项目旧规则“装到 /Applications 须按当前会话授权”停下来用选择题问是否装机。用户原话：“以后不要问我了，直接安装 磨磨唧唧的快点 /govern”。

责任源与改动：

- 本项目 `CLAUDE.md`：旧规则改为改完直接装机再汇报，公证放后台，装机不改用户现有设置；发 Release、部署官网、推公开仓、替换 Stats、开机启动不在此列。
- `~/Apps/CLAUDE.md`：“本机修改不自动发布、装机或推送”拆开，装机改为通过测试后直接装到本机。把轻仪这句话推广到所有自有 Mac App 是我的理解，不是用户原话。
- harness 产品细则 `skills/harness/references/products.md`：加两条，直接装机；自动行为必须是看得见关得掉的开关，设置与更新窗口用原生分组表单并看过实际渲染。
- app 技能 `skills/app/SKILL.md`：写明设置与更新共用共享窗口外壳及接入方法（`productGroups`、`group` / `row` / `detailLabel`、`offscreenSnapshot`）。
- 能力登记 `hq_capabilities.yaml` 的 `app_configuration_updates` 摘要补上共享窗口外壳。
- 本项目记忆新增 `install-without-asking`，并把漏登记的 `time-is-the-priority` 补进索引。

消费者与验证：

- `maintain.py plan / apply / check` 均 PASS；Codex 端 `~/.codex/skills/app/SKILL.md` 已含新段落。`codex_projects.py /Users/tianli/Apps --install-guidance` 后 `--check-guidance --check-workflows` PASS。
- 共享 `AppLifecycleUI.swift` 的其他使用方：clip mac（30 个源文件）与 doctools mac（8 个）各用新的三份共享文件做了类型检查，通过。两者的本地副本还没换成新版（`vendor-lifecycle.py --check` 报漂移；clip 另有此前就存在的 `AppLifecycle.swift` 漂移），doctools 的 `build.sh` 下次构建自动取用，clip 需要手动分发。没有构建、运行或装机这两个 App，新窗口在它们里面没有看过渲染。
- 提交与推送见各仓：cc-home、devtools、apps 三个私有仓限定路径提交并推送。本项目（公开仓）未提交未推送：工作树里有 0.4.4 到 0.5.2 多轮改动和含本机情况的交接文件，留给发版流程。

## 2026-10-05 23:30 · 0.5.2：自动处理改成开关，重做设置窗口，公证装机

用户原话：“你做个app 做的不好，设置，还有更新 窗口都很丑”“我看你会让我 自动关闭高负载app，做个是个选项，可以控制的才是 toggle 这样”。核实两点都成立：原「配置与更新」窗口 510×230、只有一行标题一行字一个按钮、没有任何设置项、开在屏幕左下角；内存预算在本机是开着的（5 GiB），界面上没有开关，只能 `care budget off`。源码未提交、未推送；GitHub 下载与官网仍是 0.4.1。

做了什么：

- 策略（`CarePolicy`）加两个可选字段：`pausedBudgetBytes`（关掉预算时记住数值，再开时恢复；第一次开取本机内存一半，`MemoryBudget.suggested`）、`budgetClosesApps`（false 时预算触发的自动处理不关应用，只清后台和压力回收；nil 即默认关闭闲置应用）。旧策略文件照常读取。`CareStore.setBudgetEnabled` / `setBudgetClosesApps` 是开关的唯一写入口。
- 三处入口改同一份设置：菜单新增可勾选的「内存超预算时自动处理」；设置窗口（菜单「设置…」⌘,）；命令行 `care budget on | keep-apps | close-apps`（`status --json` 增加 `closesApps`、`pausedBudgetGiB`）。任一处修改，其余两处经 `CareStore.policyChanged` 通知同步。
- 设置窗口：共享的 `AppLifecycleUI.swift` 重写了窗口部分（图标 + 名称 + 版本的页头，分组卡片，行内标题/说明/控件，居中，打开时激活），并加了 `productGroups` / `willShow` 接入点与 `group` / `row` / `detailLabel` 三个构件；升级安装逻辑（`AppUpgradeInstaller`）没动。轻仪自己的分组在新文件 `Sources/SettingsUI.swift`：超预算自动处理开关、内存预算（按本机内存给出的整数 GiB 选项，命令行设的其他数值会插进列表）、自动关闭闲置应用开关、闲置多久后可以关闭、异常恢复开关、始终保留的应用说明。
- 诊断窗口：会变标题的「开启 / 暂停异常恢复」按钮去掉（开关移到设置），顶部改为开关 + 「设置…」+「按建议处理」；状态行缩成一句。菜单状态行改为直说现状，修掉了预算开着却显示「自动处理已暂停」。
- 版本 0.5.2 (14)。CHANGELOG、中英文 README、项目 CLAUDE.md 已同步；`SettingsUI.swift` 加进 `build.sh` 的 App 编译清单与 `scripts/capture-media.sh`。

共享源改动（影响其他 App）：`~/Dev/tools/dev/lib/tools/macapp/swift-shared/AppLifecycleUI.swift` 已改，未提交。clip mac、doctools、doc-tools-oss 下次构建时窗口外观会跟着变；公开接口（`install`、`menuItems`、`show`、`checkForUpdates`、`offscreenSnapshot` 的返回键）保持不变，菜单标题仍是「配置与更新…」（轻仪自己的菜单用「设置…」）。三份共享文件单独类型检查通过（macOS 13 目标），共享的 `test_app_upgrade.py`（临时目录里的假 App，签名发布、校验、原子替换、回退）通过；没有构建或运行其他 App。iCloud 配置一组（开关由复选框改成 NSSwitch、导入导出一行）轻仪用不到，没有渲染验证过。

实测：

- `bash build.sh` 核心测试 221 项通过（原 211 + 新增 10：开关记忆与恢复、首次取一半内存、预算选项、keep-apps、命令解析）。离屏自检 `--ui-self-test` 38 项通过（原 31 + 新增 7：设置窗口离屏构造、默认关时下属控件禁用、开关写入临时策略目录并读回、浅色与深色渲染、诊断窗口开关跟随策略）。自检用临时策略目录，没有动本机真实策略。
- 截图（离屏渲染，2x）：`build/ui-0.5.2/native-ui-settings.png`、`native-ui-settings-dark.png`、`native-ui-settings-off.png`、`native-ui-diagnosis-automatic.png`。离屏窗口不是活动窗口，打开的开关在图里是灰色，真实窗口里是强调色。
- 新版只读读取本机现有策略正常：`care budget status` 显示预算 5.00 GiB、关闭闲置应用，与 0.5.1 一致。
- 核心测试里 `native CPU clock matches a real getrusage burst` 是计时类测试，负载高时偶发失败（本次打包第一次因此中止，当时 load 8.7；单独重跑 5 次都过）。与本次改动无关，未改。

没做或没验证：

- 没有真实点击过任何新控件：开关、弹出菜单、菜单勾选项、「设置…」都只有离屏自检（直接调用同一个 action）和截图。窗口居中、打开时激活到前台、⌘, 没有在真实菜单里验证。
- 装机：用户在本会话选择「装，并先关掉自动处理」。Developer ID 签名、App 与 DMG 公证通过并 staple；`bash scripts/install.sh --restart` 装到 `/Applications/LiteGauge.app` 0.5.2 (14)，可执行 SHA256 `83f5bd2bc4e9d6d706823a56f214ecac5bf60b7b05baaf2d9290c0d6c075c490`，后台重启后菜单栏实例在运行；旧版在 `~/.Trash/litegauge-0.5.1-20261005-232935/`。公证版离屏自检 38 项通过。
- 本机现状：装完后执行了 `care budget off`，超预算自动处理已关闭，记住的预算 5 GiB，自动关闭闲置应用开关仍为开、空闲 10 分钟。重新打开在菜单勾选或 `care budget on`。
- `docs/media` 截图与视频未更新（诊断窗口布局又变了），没跑 `scripts/accept/*`、Chapter SOP、GitHub CI；`perf/` 下证据未动。
- 没有 commit、push、发 Release、部署官网。

## 2026-10-05 20:25 · 0.5.1：回收改为默认全关、只保留保护名单，公证装机

用户看完 0.5.0 后纠正方向（原话）：“什么都可以关，就是不可以关 claude codex 这些终端。明白吗，你还不够激进 改”。本节覆盖下面 19:40 一节里关于 apps 允许清单和“轻仪不会关闭正在使用的应用”的说法。源码未提交、未推送；GitHub 下载与官网仍是 0.4.1。

做了什么：

- 应用处理反过来：`care reclaim --yes`、「按建议处理」和 `care run --yes` 先正常关闭当前用户所有 regular / accessory 应用（含菜单栏工具），减去保护项，再清空闲系统后台、做压力回收。只用 `NSRunningApplication.terminate()`，发前重读 pid、启动时间、属主、bundle id；12 秒内没退出的记为 `pending_save`（「等待保存确认，未关闭」），不强制。嵌套在别的应用包里的辅助应用、XPC 服务、扩展、background-only 进程和读不到身份的进程不作为目标。
- 保护名单 `care protect add | remove | list | reset` 取代 `care apps`（后者现在报用法错误）。内置锁定项（不能移除）：七个终端、`com.anthropic.*`、`com.openai.codex`、轻仪自身、Shadowrocket、`org.pqrs.*`、yabai、skhd；结构判定的系统界面（`/System/Library/` 下及 Finder、Dock、Siri AI 等固定 id）与输入法；内置可移除项：`com.sangfor.*`、`com.infogo.*`（移除记在 `unprotectedBuiltins`，reset 恢复）。动态保护：进程路径或前三个参数含 claude / codex 的进程，其自身、全部祖先、以及由它启动的进程所在的应用包。父子关系取自内核进程表（`kern.proc.all`），因为 libproc 读不到 root 的 `login`，只用 libproc 时链条会在 shell 与终端之间断开（实测出现过，已修并加测试）。
- `care reclaim` 新增 `--keep-apps`（等同 0.5.0）、`--only <bundle id>`（可重复；锁定项在解析时拒绝、退出码 2，其余保护项在执行前拒绝、退出码 1，不做任何操作）、`--keep-background`（不清后台、不做压力回收；这类运行不计入 8 分钟间隔，也不改退避）。
- 预算自动回收：超预算持续 10 秒后，关闭不在前台且超过空闲阈值没到过前台的未保护应用，再清后台、压力回收。阈值默认 10 分钟，`care budget idle <分钟>`，0 只保留前台。菜单栏 App 用 NSWorkspace 的激活与失活通知记录时间，启动后没到过前台的用应用自己的启动时间。
- 浏览器不再是专项服务（`CarePlanner.service` 不再匹配 Dia / Chrome），按普通应用关闭；`care browsers` 只记录开关、不影响行为，界面去掉了「允许关闭浏览器」按钮。Shadowrocket 受保护，只剩原有的异常重连；OrbStack 按普通应用关闭。
- `care plan` 与诊断窗口新增两行：将关闭的应用及合计占用、受保护的应用；按钮标题写明关闭数量。
- 版本 0.5.1 (13)。CHANGELOG、中英文 README（特性、说明段、命令行一节、对照表）、项目 CLAUDE.md、`scripts/accept/privacy.sh` 范围说明已同步；新文件 `Sources/AppClosure.swift` 加进了 `build.sh` 两处与 `scripts/capture-media.sh`。

规格之外我加的三处：睡眠或锁屏回来后空闲时间从回来那一刻重新算（否则早上唤醒 10 秒后会把前台以外的应用全关掉）；真实点击「按建议处理」前弹确认，写明将关闭的数量；由 claude / codex 进程启动的应用也受动态保护。另：原 `care enable` 对 OrbStack 的异常重启逻辑没有删，和“按普通应用关闭”并存。

实测（本机，已装公证版）：

- `bash build.sh --test-only` 211 项通过。相对 0.5.0 的 187 项：删去已不成立的浏览器专项与允许清单检查，新增保护规则、claude/codex 宿主识别、选目标（保护项永不入选、前台与空闲规则、`--only` 与保护冲突、内置项移除与 reset）、结果分类等。已装版离屏自检 31 项通过。
- Developer ID 签名、App 与 DMG 公证 Accepted 并 staple。已装 `/Applications/LiteGauge.app` 0.5.1 (13)，可执行 SHA256 `acf65bddc66785c8e303e46d68c87bff88000c743dae97b6f154f80fe6970524`，与 `build/LiteGauge.app` 一致。
- `care reclaim --dry-run --json`（`build/reclaim-0.5.1-dryrun.json`）将关闭 11 个：WeChat 789 MiB、Sift 644、moomoo 610、Safari 355、Music 315、Messages 126、System Settings 71、TextEdit 40、Itsycal 34、BLEUnlock 17、Initials 17。受保护 4 个：Ghostty、Shadowrocket、Karabiner-Core-Service、轻仪，另有系统界面进程 26 个。用 `ps` 独立核对：claude / codex 进程祖先链上的应用只有 Ghostty，目标里没有任何终端、保护 id 或这些链上的进程。Claude.app 与 Codex / ChatGPT 桌面应用当时没在运行，所以只出现在规则里（`care protect list`），不在运行中的受保护清单里。
- 定点实测：`open -g -j -a Calculator` 后台隐藏启动，`care reclaim --yes --only com.apple.calculator --keep-background --json` 返回 `completed`、`closedAppCount: 1`、Calculator `closed`，进程已退出，没有清后台、没有压力回收，退避时间未变（`build/reclaim-0.5.1-only-calculator.json`）。没有用 TextEdit：测试前 TextEdit 已经在运行（20:11:02 启动，父为 Ghostty），无法确认不是别人开的，没有动它。
- `--only com.mitchellh.ghostty` 退出码 2，`--only com.apple.finder` 退出码 1、`status: refused`，都没有任何操作。
- 0.5.0 一节里“自动预算回收没有观察到”已过时：19:41:42 自动触发过一次（13.11 → 10.64 GiB）；20:21:42 又触发一次，被本次装机时的正常退出中断，记录为 `interrupted`，没有残留 `memory_pressure`。用户 19:49、19:51 点过两次「按建议处理」（12.31 → 11.88、12.17 → 12.28 GiB）。

现状：预算 5 GiB、空闲阈值 10 分钟、保护名单为默认，保持开启。当前已用约 11.5 GiB，下一次自动回收最早在 20:29:42 之后，那将是 0.5.1 第一次自动关应用：按当时状态，上面 11 个里不在前台、且 20:22:49（新版启动）之后没被切到前台过的都会被请求退出。

没做或没验证：

- 自动关应用还没有真实触发过；NSWorkspace 前台时间记录只有逻辑测试，没有在运行的 App 里核对过。
- 「等待保存确认，未关闭」没有用真带未保存内容的应用验证。判定依据只是“接受了退出请求、12 秒后仍在运行”，分不清保存提示和应用单纯不响应。
- 没有执行不带 `--only` 的真实 `care reclaim --yes`，没有点按钮，确认弹窗没有真实点击过。
- `/Applications/ChatGPT.app` 与 `/Applications/Codex.app` 的 bundle id 都是 `com.openai.codex`（两者 CFBundleName 都是 ChatGPT，只是版本不同），所以两者都受保护，做不到“只保护 Codex、不保护 ChatGPT”。
- 默认会被关、可能需要 `care protect add` 的常驻工具：Sift、BLEUnlock、Itsycal、Initials；当时没在运行的 Raycast、Hammerspoon、CleanShot X 等同理。
- 在 tmux / screen 里跑 claude / codex 时父链在 tmux server 处断开，这时只靠终端的内置保护；编辑器内置终端加 tmux 的组合下编辑器不会被动态保护。动态识别按路径或参数含 claude / codex 判断，偏宽，会多保护（当时 Xcode.app 因 claude 会话在用它的工具链而入选）。
- 没更新 `docs/media` 截图（界面少了一个按钮、多了两行建议）；没跑 `scripts/accept/*`、Chapter SOP 和 GitHub CI；没动 `perf/acceptance/`、`perf/delivery-evidence.json`，`perf/build-receipt.json` 仍是 0.4.3 的。
- 没有 commit、push、发 Release、部署官网。

## 2026-10-05 19:40 · 0.5.0：内存回收与预算已内置，公证装机，临时守护已移除

本节覆盖下面 17:53「已装内存预算守护」一节的现状：临时 LaunchAgent 已停并删除，功能由已装的 0.5.0 (12) 承担。源码未提交、未推送；GitHub 下载与官网仍是 0.4.1，本轮没有发布或部署。

做了什么：

- 新模块 `Sources/MemoryReclaim.swift`（仅 Foundation，核心测试编译），其余沿用现有 care 结构：预算与应用清单是 `CarePolicy` 的两个可选字段，回收记录是 `CareJournal.reclaims`（最多 20 条）和原有的最近结果 `summary`，互斥用原 `CareLease`，后台执行在原 `AutomaticCareController`。
- `litegauge care reclaim (--dry-run | --yes) [--json]`：白名单照搬 `build/reclaim_sweep.py` 的 156 个文件名；只对当前用户、路径在 `/System/`、`/usr/libexec/`、`/usr/sbin/` 下的进程发一次 SIGTERM，发前重读进程身份（pid、启动时间、路径、属主）核对，未退出的不追加处理。之后启动 `/usr/bin/memory_pressure -Q -l warn`，每秒读内核压力，到 warn 保持 12 秒、总上限 100 秒；开始前压力不是 normal 就跳过。子进程用 posix_spawn 直接启动（无 shell、空环境、默认信号处置、不继承租约文件描述符），完成、超时、提前退出、SIGINT/SIGTERM/SIGHUP、App 退出各路径都会被结束；SIGTERM 5 秒不退才对这个自己的子进程用 SIGKILL。上一轮被强杀留下的孤儿 `memory_pressure`（父进程为 launchd、属当前用户）在下次回收开始时结束。零动作返回 `no_action`、`ok:false`、退出码 1。
- `litegauge care budget set <GiB> | off | status [--json]`：默认关。菜单栏 App 每 2 秒的采样里判断，已用 ≥ 预算持续 10 秒后执行一次；两次至少隔 8 分钟；回收后仍 ≥ 预算则 30 分钟内不再回收。命令行做的回收同样计入间隔。锁屏、睡眠时采样暂停，守护也暂停，进行中的回收会被中止并结束压力工具。
- `litegauge care apps add | remove | list [--json]`：清单默认空。超预算时先经原有正常退出路径（`ResourceActions.perform` 的 quit：唯一主实例、真实身份、不强制）请求退出清单内应用，自动触发时正在前台的保留。`add` 只接受本机已装、不在 `/System/` 下的应用，拒绝轻仪自身、aTrust、OrbStack、Shadowrocket。
- `care plan` 与诊断窗口建议：已用 ≥ 预算时首行说明下一步（将回收 / 间隔内 / 退避到几点），第二行列出系统层 wired、压缩器和占用最多的三个应用；上次回收后仍超预算时直接写明剩余占用主要来自系统层和正在使用的应用。「按建议处理」和 `care run --yes` 在超预算时一并回收，不受间隔与退避限制。预算行的状态是 `reclaim`，不是 `ready`，原有「ready 必属已允许服务」的验收断言不受影响。
- `status --json` 的 `memory` 增加 `wiredBytes`。版本 0.5.0 (12)；CHANGELOG、中英文 README（三条命令、「自上次公开版 0.4.1 之后加入」、缓存说明改为如实）、项目 CLAUDE.md、`scripts/accept/privacy.sh` 的范围说明已同步；`build.sh` 两处与 `scripts/capture-media.sh` 的编译清单加入新文件。

实测（本机，已装公证版）：

- 核心测试 `bash build.sh --test-only`：187 项通过（原 125 项 + 新增 62 项：参数解析、预算/间隔/退避判定、白名单身份、子进程清理、结果与存储、计划文字）。已装版离屏自检 `--ui-self-test` 29 项通过（新增 4 项：超预算建议行、按钮可用、按钮触发回收并显示读数、结果在面板内）。
- 签名公证：Developer ID + hardened runtime，App 与 DMG 公证均 Accepted 并已 staple，`spctl` 为 Notarized Developer ID。已装 `/Applications/LiteGauge.app` 0.5.0 (12)，可执行 SHA256 `14ad3a1005588f22a27d2500a055bd06742c44e30572b75e49618a68438a01e7`，与 `build/LiteGauge.app` 一致；菜单栏实例由 `scripts/install.sh --restart` 后台重启。回执在 `build/release/release.json`（忽略入库）。
- 公证过两次：第一版（可执行 SHA256 `b719302f…5d9c2`）装机后做了下面的实跑与中断验证；随后只改了 `care plan` 取「上次完成的回收」这一处（被中断的尝试不再顶掉它）并补一项测试，重新公证装机即现在的版本。现版本复核了版本号、`care reclaim --dry-run`（111 个候选）、离屏自检和只读回归（`care status` 前后一致），没有再实跑第三次回收。
- `care reclaim --dry-run --json`：列出 139 个候选，`status: preview`，未发信号。
- `care reclaim --yes --json` 实跑一次（19:31:56–19:32:42，46 秒）：已用 10.17 → 8.19 GiB（降 1.97 GiB），压缩器 2.06 → 2.94 GiB；139 个候选全部发出结束信号，6 秒内 44 个退出、95 个仍在运行未追加处理；压力回收 25 秒到 warn，共 37 秒结束；结束后 `pgrep -x memory_pressure` 为空。原始结果 `build/reclaim-0.5.0-run.json`。
- 中断验证：回收进行到压力工具已启动时对 `litegauge` 发 SIGINT，命令退出码 1、`status: interrupted`，`memory_pressure` 子进程随即消失（`build/reclaim-0.5.0-interrupt.json`）。
- `care budget set 5` 后：`care plan` 首两行为预算行与占用构成行（系统层 2.42 GiB、压缩器 2.90 GiB；Chrome 1.0 GiB、微信 789 MiB、moomoo 598 MiB），不再只有 Shadowrocket 一行。

切换：

- 预算已设为 5 GiB（`~/Library/Application Support/LiteGauge/care-policy.json`），应用清单为空。
- `launchctl bootout gui/502/cyou.tianli.litegauge.reclaim` 成功，`~/Library/LaunchAgents/cyou.tianli.litegauge.reclaim.plist` 已删，project.yaml surfaces 里的对应条目已删（该条目本来就是未提交改动，删除后 project.yaml 与 HEAD 一致）。`build/reclaim_sweep.py`、`build/reclaim_pressure.py`、`build/reclaim-guard.sh` 保留未删，已无任何入口调用。

没做或没验证：

- 菜单栏 App 的自动预算回收没有观察到一次真实触发：设预算时距命令行回收不足 8 分钟，首次自动回收最早在 19:41。判定与调度有纯逻辑测试，App 内的真实执行未验证。核对方法：`litegauge care status --json`，看 `history.reclaims` 里是否出现 `trigger: budget` 的记录。
- 5 GiB 没有达到。回收后是 8.19 GiB，几分钟内回到 9.6–11.5 GiB（Chrome、微信、moomoo、多个 Claude 会话在用，期间还有本次的编译与公证）。按规则，回收后仍超预算会退避 30 分钟，所以在当前负载下守护大约每 30 分钟回收一次、每次约 40 秒机器变慢且清掉文件缓存；嫌打扰用 `litegauge care budget set <更高的值>` 或 `care budget off`。
- 自动回收没有空闲条件（按本次给定规则实现），用机时也会触发。
- 预算守护只在菜单栏 App 运行时生效，锁屏和睡眠期间暂停；旧临时守护是登录即跑的 LaunchAgent，不受这两点限制。轻仪是否随登录启动没有核实（源码里没有登录项注册，系统登录项记录里没搜到 litegauge；17:26 重启后旧实例是自己起来的，来源未查）。
- apps 清单的真实退出路径没有实测：清单保持空，只测了解析、存储和拒绝项。
- 「按建议处理」触发回收只有离屏自检（注入结果），没有真实点击。本机已允许关闭浏览器，真实点击该按钮或 `care run --yes` 会按原规则关闭 Chrome；本轮没有执行这两者。
- 白名单进程多数不退：实跑 139 个里 95 个收到 SIGTERM 后 6 秒内仍在运行，按规则不追加处理；之后每次回收还会再对它们各发一次信号。
- 没跑 `scripts/accept/*` 与 Chapter SOP，没动 `perf/acceptance/`、`perf/delivery-evidence.json`；`perf/build-receipt.json` 仍是 0.4.3 的回执，`perf/lightweight.json` 未重测（只读到菜单栏实例计账约 16.7 MiB），`docs/media` 截图未更新，GitHub CI 未跑。
- 没有 commit、push、发 Release、部署官网。工作树里 0.4.4 的未提交改动保留并在其上继续。上面 17:48 一节记的 `process quit` 对 Raycast 误报 not_completed 的线索未处理。

## 2026-10-05 16:41 · 用户停止本轮操作，交接 Claude

用户要求 Codex 结束，仅生成交接。实际内存目标未达成：最终快照9.37 GiB；曾一分钟低于8 GiB，后来回涨，不能称为已解决。0.4.4(11)已装机，125项核心测试通过，源码未提交；全应用最低内存自动模式尚未实现。23项后台入口、5项Finder扩展、输入法与桌面设置有暂停/变更，必须保留恢复入口。

完整实测、已做/失败动作、用户授权变化、恢复方法、共享Codex接口和下一步缺口见 [Claude内存恢复交接](claude-memory-recovery-20261005.md)。此段覆盖下方历史阶段的当前状态；业务迁移仅写方案，未部署。

## 2026-10-05 17:53 · 已装内存预算守护，自动保持低于 5 GiB

- LaunchAgent `cyou.tianli.litegauge.reclaim`（已登记 project.yaml surfaces）：每 120 秒检查，已用 ≥4.8 GiB 时运行 `build/reclaim-guard.sh`（清空闲按需代理 + 一次 `memory_pressure -l warn` 受控回收，约 45 秒，冷却 8 分钟），登录时也会跑。首次自动触发实测 4.92 → 4.64 GiB，无残留进程。回收进行中读数会短暂升到约 12 GiB、压力显示偏高，属该工具的正常过程。日志 `build/reclaim-guard.log`。脚本在忽略入库的 build/，是临时形态，待并入 LiteGauge care；`bash build.sh` 不清 build/ 其余文件，但清理 build/ 会让守护失效。
- 用户 17:50 明确“我的时间是第一要义，钱和代价无所谓，所有 agent 的指引都要记住”：已写入共享原版 `~/Dev/tools/cc-home/HARNESS.md` 第 1 节首条，`maintain.py apply` 生成后 `~/.claude/CLAUDE.md` 已含该条；Codex 的 AGENTS.md 指向 HARNESS.md 入场先读。cc-home 仓未提交。
- 17:49 另退出了 CleanShot X、TextSniper、MonitorControl（用户说过这三类长期要用，需要时直接打开；下次登录自启）。

## 2026-10-05 17:48 · 重启后目标改为低于 5 GiB：实测 4.77–4.90 GiB，属当前配置的下限

- 用户 17:26 重启。开机 4 分钟读数 8.7–8.9 GiB：690 个进程全部重新常驻（Apple 用户级代理 371 个、账面 3.8 GiB，重启前多数已被压缩），登录项全部回来，WindowServer 开机即 866 MiB（内屏 + 5K 外屏的基线，不是累积）。此前“重启后 6–7 GiB”的估计是错的。
- 用户纠正与新目标（原话）：“wps可以留，但是残留的这些后台多，一直占用内存的，删了”“就认为我是 8g 好了”“你的任务就是把内存降到5g以下，用什么都可以”“我时间很敏感”。我曾把 WPS 整个应用移进废纸篓，属误解，已放回 /Applications。
- 实际有效的做法与读数：退出 Raycast 8.70 → 8.19；正常结束空闲按需代理 8.21 → 7.65；关闭 Initials、Karabiner 菜单栏图标与通知窗并再清一轮 7.84 → 7.46；`memory_pressure -l warn` 受控压力回收一次 7.47 → 5.06（我随后的诊断操作让它回到 5.75）；结束本会话的两个 MCP 服务后第二次压力回收 5.55 → 4.75，之后不做任何操作被动观察 150 秒为 4.77–4.83，缓慢上行；17:47 为 4.9。交换 0。
- 下限构成：wired 约 2.16 GiB、压缩器 0.93 GiB（存 2.8 GiB）、常驻匿名约 1.7–1.9 GiB（WindowServer 518 MiB、本 Claude 会话 276、Ghostty 144，563 个小进程合计约 1.05 GiB）。再往下只能动显示器配置或关掉当前工作会话。读数会随使用回升，没有验证长时间保持。
- 可重复入口：`bash ~/Apps/litegauge/build/reclaim-now.sh`（清空闲代理 + 一次压力回收，约 1 分钟，期间机器短暂变慢并清掉文件缓存）。属本机私有脚本，未入库，LiteGauge 尚无对应功能；产品化方向是空闲时且超预算才触发、带冷却。
- 持久改动追加：WPS 后台助手可执行位已去掉（codesign 校验仍通过），小组件扩展 pluginkit ignore。`launchctl disable` 对 SMAppService 登录项（WPS 助手、Karabiner 用户层）重启后会被重新启用，不能当作持久手段；Apple 自带代理的 disable（studentd、tipsd、assessmentagent）与 arkaudiod 重启后仍然有效。恢复命令见 `build/claude-resume-20261005.txt`。
- 未持久：Raycast、Initials、Karabiner 菜单栏图标下次登录仍会自启。本会话的 Blender 与知识库 MCP 服务已被我结束，下次启动 Claude 恢复。
- LiteGauge 缺陷线索：`process quit` 对 Raycast 返回 not_completed，但进程 3 秒内已退出；提示文案写的是“浏览器仍在等待确认”，对非浏览器应用不适用。

## 2026-10-05 17:24 · Claude 接手：小进程清理后 7.42–7.54 GiB，未验证长期稳定

- 最后 3 分钟 13 次读数 7.42–7.54 GiB（均值 7.47）；此前 17:04–17:14 的 10 分钟在 7.34–8.11 之间摆，26/41 次低于 8。只证明当下低于 8，没有验证数小时稳定，也没有重启。
- 672 个常驻进程已分 8 片只读分类并做安全复核（14 个子代理），原始结果在会话临时目录，未入库。结论：小进程账面 4.1 GiB 里约一半已是压缩页；绝大多数是会话必需或“按需拉起、内存紧时系统自动回收”的代理，逐个结束只有暂时效果。
- 一次性动作（无持久影响）：SIGTERM 结束 117 个空闲按需辅助进程，实际读数只降约 0.1–0.2 GiB；另有 100 个收到 SIGTERM 未退出（有未结束事务或属主在用），没有强杀。记录 `build/claude-small-helpers-stop-{1,2}.json`。
- 用户勾选后执行的持久改动，恢复命令在 `build/claude-resume-20261005.txt`：`launchctl disable`+`bootout` 四项（com.rogueamoeba.arkaudiod、com.apple.studentd、com.apple.tipsd、com.apple.assessmentagent），`pluginkit -e ignore` WPS recentfiles 小组件扩展。原计划第 6 项 replicatord（iPhone 小组件同步）被复核推翻（有在用迹象），没有停。
- 用户勾选后退出 Codex：终端会话 SIGTERM 正常退出，共享服务用 `codex app-server daemon stop` 停止，CUA 辅助随之退出；更新循环进程（约 15 MiB）仍在，未见它重新拉起服务。关闭了 4 个空闲 Ghostty 标签页（SIGHUP 空闲 shell）。
- 墙纸：用 NSWorkspace 接口换成系统静态图后实测更差（WallpaperImageExtension 8 → 140 MiB，WindowServer +约 80 MiB），已用备份恢复为原默认配置并重启 WallpaperAgent；备份 `build/claude-wallpaper-Index.plist.bak`。“默认航拍墙纸更占内存”的推断在本机不成立，不要再试。
- 仍占大头且本会话处理不了的：WindowServer 约 1260 MiB、smd 357 MiB、相机注册助手 199 MiB、mds 183 MiB、loginwindow 172 MiB、coreaudiod 146 MiB，均为开机 9 天累积，需重启或 sudo。重启后的读数未实测。
- 需本人在系统设置里决定、未动的功能：通知中心与桌面共 6 个小组件实例（桌面两个已隐藏仍在刷新）、屏幕使用时间、Apple 智能与 Siri（有使用记录）、家庭（在用）、查找（建议保留）。
- 产品缺口不变：以上都是一次性命令行操作，LiteGauge 没有对应功能；`care plan` 仍只输出 Shadowrocket 一行。

## 2026-10-05 · 0.4.3 关闭浏览器已装机；实际内存目标仍未达到

- 用户明确纠正：Dia 等浏览器直接关闭即可，不要恢复重启；最终标准是实际释放内存，并由 LiteGauge 一次处理，无需逐个点击。该约束覆盖 GUI、CLI、规划、动作、策略、结果、测试和当前说明；aTrust 保留。旧重启模式停止使用。
- 已用已安装 CLI 实际正常关闭 Dia，未再打开；Chrome 已不运行。复查证明浏览器进程退出、系统已用内存实际下降。个人机器原始证据仅存忽略的 build/browser-close-*.json；不能把暂时下降当作持续降低到一半。
- 主动浏览器关闭不受旧高占用阈值、重启冷却、前台/CPU 条件限制；核权限、内存读数和真实身份，保存提示仍由应用处理。后台关闭保留高压力、持续高占用、空闲与低负载保护。旧重启许可不能自动授权保持关闭，本次用户已明确授权，装机后沿实际 CLI 开启关闭策略。
- 0.4.3 (10) 已签名、公证、安装并后台运行。最终源码 72f08ddb0d2c77538989731335e6099858f77eaf，核心 124 项通过；已安装可执行 SHA256 b9228b98f19d51160a030065d45f32efec68f1551d0c907033c9146add2eaacf 与构建回执一致。真实已安装 CLI 零项路径返回 no_action / ok=false / 退出码 1，没有假报成功；关闭许可、后台开关保留。
- 实际正常关闭 Dia、Sift、未播放的 Music；停止确认无连接且已结束用途的旧 WrongBook fixture 和邮件 mock 服务，保留工作应用与后台业务。用户进一步授权停用京东羊毛；青龙 48 个京东及 1 个顺丰积分任务、本机订阅与探活已暂停，容器和 OrbStack 服务、App 已正常停止，开机启动关闭；配置与数据保留，VPS 未动。现行暂停和回退入口在 Qinglong 原仓 handoffs/resource-pause-20261005.md。
- 用户最终标准明确为 16 GiB 机器实际已用内存低于 8 GiB。停用青龙/OrbStack 后约 11.2 GiB / 70%；随后用户明确允许关闭微信，已用装机 CLI 正常退出并保持关闭，微信进程组计账 1.0 GiB → 0，整机即时 11.32 → 11.01 GiB、后续约 10.9 GiB / 68%。仍未达到，不能称高内存已解决。当前 Codex/终端工作和 aTrust 保留；是否允许处理完后关闭当前 Codex 客户端正待答复。应用计账内存不能直接相加作为物理 RAM 收益。
- 仅更新此次受影响的资源诊断截图与中英文说明，沿用 CPU/内存/磁盘视频。公开下载和官网仍为 0.4.1，本轮没有发布/部署；不将推广流程作为本机内存处理的前置。已安装版离屏 UI 25 项曾通过；最后冷却修正不改变界面，不把离屏核验写作实际用户点击验收。
- 最终修正及交付证据已推送；GitHub Core tests 37269568389（8d7da8a）成功。其他后台 SOP 写入的 perf/acceptance 与 delivery-evidence 差异保留，不纳入本轮提交。
- 14:35 用户自行关闭 Codex 客户端后追问负载仍高。现场确认桌面主程序已退出，4 个终端 Codex（本任务及另 3 个工作区）和共享 app-server 仍在；其他工作有活跃声明。单次 CPU 6% 不能代表持续状态，后续连续采样出现 20–42% 波动；top 抓到同步、Spotlight 索引、媒体分析等间歇活动，随后单次 CPU 约 5%。整机内存仍约 10–11 GiB，压力正常，其中系统/驱动 wired 约 3 GiB、物理压缩约 1.7–1.8 GiB；LiteGauge 已排除约 4 GiB 文件缓存，不能再归因为纯缓存。回收了本会话不再使用的 CUA JS 运行环境；其他工作保留。中断其他开发任务以优先清理的选择正待用户答复，不能暗中关闭共享 daemon 或把单次低 CPU 写作负载已解决。独立 RPC 代理的 thread/list 返回 notLoaded，仅说明该代理未加载线程，不能用它判定现有 daemon 的工作已结束。
- 15 时继续检查其他闲置占用：确认本机旧京东 CK 中转无连接，正常 SIGTERM 停止并回读无监听；Siri AI 经原生正常退出并复查消失。Home 仅剩系统辅助进程，未强杀。用户随后明确 CleanShot X、Deck、TextSniper 三款都需要，全部保留，要求合并应用的 PRD；原生 Clip Mac 已有剪贴板与 Deck 导入基础，PRD 写到 ~/Apps/clip/mac/docs/PRD-capture-ocr-clipboard.md。ASM 属于终端管理客户端，CoreDevice 有已配对 iPhone，均保留；aTrust 不动。后续 5 次采样内存 10.03–10.04 GiB / 62.7–62.8%，CPU 11.3–17.5%；仍未低于 8 GiB，不能把正常压力写作目标达成。
- 用户要求继续清理并将青龙 / OrbStack 的 VPS 安排写入 BeanDeck 和青龙项目。VPS 只读核实：已有青龙瞬时约 341 MiB、可用内存约 3.62 GiB，CK 中转 active。已记录移植 CK 消费、执行队列和报表生产的完整方案；京东后台尚未迁移。方案事实源为 Qinglong 原仓 handoffs/vps-migration-20261005.md，BeanDeck 根目录 VPS迁移方案.md 为摘要。
- VPS 方案副本已写入 /opt/qinglong/docs/mac-offload-plan-20261005.md，服务器回读 SHA256 与本机原文一致。用户继续要求梳理 Cadence 能否替代 jobs / 青龙；已核实 jobs/ctl 软链到 Cadence engine/automation.py，本机管理同源，远端 / 容器适配未实现。主方案在 ~/Apps/cadence/docs/automation-consolidation-plan.md，jobs 与 Qinglong 各有接续摘要。用户最后明确“不要执行，只把 MD 写好”；此后仅补齐文档，实施由用户切到对应目录继续。
- 16:42 用户追问仍未低于 8 GiB。已装 0.4.4 (11) 连续 5 次读数 9.3–9.4 GiB / 58–59%，压力正常，交换 1.0 GiB，开机 9 天 5 小时。构成：常驻应用内存约 5.0 GiB（686 个进程，其中 637 个 30 MB 以下小进程计账合计 4.1 GiB）、wired 2.9 GiB、压缩器物理占用 1.5 GiB（存 3.3 GiB）。应用层已无可关大项：剩余可关的只有保留的工作工具（Ghostty 557 MiB、Codex daemon + 1 个会话约 610 MiB、Shadowrocket、ASM）。系统层长期累积：WindowServer 1151 MiB、smd 357 MiB（几乎全在压缩器）、cmio 199、mds 187、loginwindow 172、coreaudiod 147、Karabiner 111，无 sudo 不能处理。结论：再关应用到不了 8 GiB，剩下的手段是重启整机；重启会中断在跑的 Codex 会话与共享 daemon，待用户决定，未执行。重启后能否低于 8 GiB 是推测，需开机后实测。`care plan` 目前只输出 Shadowrocket 保留一行，没有说明剩余占用来自系统层，属于产品缺口，未改代码（工作树有 0.4.4 未提交改动）。

## 2026-10-05 · 0.4.2 本机按钮与 CLI 真实核验

- 用户反馈按钮仍无效果，已通过 CUA 读取实际已安装 0.4.1 窗口：自动处理暂停，当前零项，按钮禁用；顶部还展示已不在运行的浏览器历史失败。实际 CLI `care run --yes --json` 零动作却返回成功。修复手动权限与后台开关耦合、零项不能重新扫描、历史结果与当前状态混淆、零动作假成功四处问题。
- 0.4.2 (9) 已 Developer ID 签名、公证并安装到 /Applications；后台唯一菜单栏实例与 CLI 均为新版。已安装可执行 SHA256 f1d91c848e39e0b8d8e3b16d394da32bd3190595edd73eb938d9738287658757，与 perf/build-receipt.json 及全部 17 个源码输入一致；源码 56663b491bc687dac27a9268bcddbbcfa86731ca。
- 核心 118 项、已安装版离屏 UI 24 项通过，macos-14 CI 37267410496 成功。已安装 CLI 实际返回 no_action / ok=false / attemptedCount=0 / performedCount=0 / 退出码 1；预览独立标记 preview、退出码 0。单次手动点击即使后台暂停且当前零项，也能在已有允许范围内重新诊断；没有允许时仍不可执行。
- 本轮实际执行过一次 Dia 正常会话备份、正常退出与后台恢复，随后独立等待并复测，收益有限且使用后回升。原生实操使用的是升级前 0.4.1 适配器；0.4.2 安装后测试的是实际 CLI 零项路径，不能将其写成新版真实重启成功。没有核验恢复标签数，没有强杀浏览器或确认丢弃表单，aTrust 和工作应用保留。
- 新版浏览器退出等待 30 秒，并区分拒绝与未退出；恢复后等 30 秒再复测。身份读取失败不能直接当成进程已退出。保持成功冷却与低收益保护，明确手动重试可略过失败冷却，后台仍保留保护。
- 本机后台当前暂停，原有四项允许保留；未自动覆盖当前暂停状态。个人机器内存、进程和操作原始证据仅存忽略的 build/。总内存明显下降尚未达成，不能宣称已解决高占用或达到 50%；当前内存压力正常。公开证据见 perf/cli-care-verification.json。
- GitHub 下载与官网仍为 0.4.1；0.4.2 签名候选包位于 build/release/，本轮以修复与装机验证为主，未发布新版下载或部署官网。同源离屏素材已更新为 0.4.2；不能称为实际用户点击录像。正式性能仍为历史 0.1.2。交付前 SOP test-only 已调用，返回增量状态待检查，不代表全量验收通过；保留其他后台作业的证据原件。

## 2026-10-05 · 0.4.1 修复「按建议处理」无效果

- 实际原因：旧按钮在主动点击时仍要求系统高压力；正常压力下仅返回等待。主动操作现在略过压力、空闲与第二次读数条件，保持既有权限、完整读数、身份、前台、CPU 与冷却保护；后台自动规则不变。一次点击按初始可执行计划逐项处理，每项前复查条件。
- 按钮显示可处理项数，仅存在可执行项时启用；进度、完成项数、内存变化和失败/略过原因置于顶部。真实 AppKit 按钮直接激活的离屏回归覆盖成功、零项、多项与条件变化，实际窗口结果布局可见。
- 已实际走浏览器原生恢复路径：Dia 完成；Chrome 因未保存页面的 Leave site 提示未退出，保留页面，记录失败并按原规则暂停重试。没有强制结束、没有自动确认丢弃表单；不能声称两者均处理成功，也未核验恢复标签数。个人机器占用与进程证据只在忽略的 build/。
- 110 核心、22 离屏 UI、14 CLI 计数器、4 只读规划、4 动作身份检查通过；macos-14 CI 37258707299 成功。源码 dbd2d2e，0.4.1 (8) 签名/公证发行版已装机运行；可执行 acc4e3379ffc 与回执及全部 17 个源码输入一致。本机原有四项权限保留，aTrust 保留。
- GitHub Latest 和官网已发布 0.4.1；14 个公开文件、ZIP/DMG SHA256、视频 Range 206 验证通过；Chrome 当前 683 px 视口、诊断图加载及 24 秒视频实际完整播放通过，核验标签关闭，原用户 5 个标签保留。证据见 perf/manual-care-verification.json。
- 正式性能仍为 0.1.2 历史实测；不在本次按钮修复中扩展账号/冷启动任务。增量 SOP test-only 曾返回；最终 check-only 更新遇另一轮 SOP 锁，保留后台作业和原件，不能据此宣称全部 SOP 通过。

## 2026-10-05 · 0.4.0 浏览器恢复

- 用户再次反馈总内存仍高；基本后台照料覆盖不足。新增 Dia / Chrome 另行一次允许的恢复重启，不再把主要占用未处理泛称为无需重启。当前会话用户已明确允许空闲时自动恢复，本机策略已开启；不能绕过空闲条件立即重启。
- App 保留普通 SNSS 会话备份后正常退出，请求 `--restore-last-session`。不核验恢复标签数量，不保证无痕页面、未提交表单、下载或页面任务恢复。两份 owner-only 本地备份；6 小时观察，降幅不足 10% 时暂停 24 小时，允许单独撤销浏览器恢复。
- 107 项核心、17 项离屏 UI、14 项 CLI 读数、5 项隐私检查通过；两个本机浏览器正常会话及原生适配器预检通过。常驻实例已按新规则记录第一次高占用，仍等二次读数与用户空闲；本轮尚未证明实际浏览器降幅/标签完整恢复。
- 0.4.0 (7) 已签名、公证、装机（可执行 2fb39f3001de），GitHub Latest 与官网已同步。构建源码 14aad69；两次 macos-14 CI 均通过。详见 perf/browser-recovery-verification.json；个人机器原始调查、进程身份、标签记录只在忽略的 build/，不公开。
- 演示素材为同源 AppKit 离屏渲染；诊断截图挂载真实离屏窗口以正确布局，无前台窗口或输入。正式空闲性能仍受 in_use:false 限制，0.1.2 为历史实测；SOP 原账号形态和冷启动缺口未在本次内存功能中扩展处理。

## 2026-10-05 · 0.3.0 具体建议与自动处理

- 用户纠正逐个点击的处理流程。资源面板先给具体建议，主流程改为一次允许后的后台照料，aTrust 与工作应用保留。0.2.0 的逐项手动操作已被此流程替代。
- 自动处理仅支持 Shadowrocket / OrbStack；公开默认关闭。本机会沿当前会话授权直接开启，用户无需逐个选择。持续高压力、两次高占用、空闲/前台/CPU/覆盖与身份共同约束，成功/失败有冷却，本机保留最近 20 条结果。
- 已通过 91 项核心检查、17 项离屏界面检查、CLI 与隐私边界；0.3.0 (6) 已 Developer ID 签名、公证、装机与后台重启。本机自动处理已开启，常驻实例已自行写入后台检查结果。构建来源 bfc9edc，GitHub CI 成功。
- GitHub v0.3.0 已设为 Latest，官网已同步，14 个公开文件与 ZIP/DMG 哈希一致。Chrome 当前 683px 视口完整页面已审阅，演示视频实际播放至 24/24 秒；本轮没有重复 1440px / 390px 视口。验证范围见 perf/resource-care-verification.json 与 perf/promotion-verification.json。
- 正式空闲性能重测仍需等待符合项目 in_use:false 门；历史 v0.1.2 实测明确标注，不能代表 0.3.0。个人机器调查在忽略入库的 build/，不公开。

## 0.2.0 历史诊断版本

- 新增原生按需诊断、应用进程合并、内存/CPU 排行、正常退出和受控重启后复查；OrbStack 官方命令与 Shadowrocket 系统连接适配。保留 56 pt 菜单栏与原采样节奏。
- 核心检查 65 项、离屏界面检查 15 项、CLI 检查及隐私边界通过。公开截图使用固定示例值，真实动作与个人机器调查记录仅保存在本机 build/。
- 新版正式性能待空闲重测，保留 perf/lightweight.json 原版历史实测；当前发布与装机事实以 release/latest.json 和 perf/build-receipt.json 为准。
- 0.2.0 (5) 已 Developer ID 签名并完成 ZIP/DMG 公证、装机及后台重启；源码 5b8e39c，GitHub CI 通过，发行入口为 v0.2.0。本机 CLI 已核版本、诊断输出和唯一菜单栏实例。

2026-09-26。用户要求极简 CPU/内存/磁盘监控、紧凑菜单栏、改名且保留 Stats；随后授权 GitHub 与 product-homepage 推广。

## 当前入口

- 官网：<https://litegauge.tianli.cyou/>
- 源码：<https://github.com/zengtianli/LiteGauge>，MIT，中文 README / 对应英文 README。
- 公开正式版：<https://github.com/zengtianli/LiteGauge/releases/tag/v0.4.1>（Latest）；本机 0.4.3 尚未公开发版，旧版本资产仍在。
- 目录：<https://apps.tianli.cyou/mac.html>，轻仪卡片跳独立官网。
- 安装 /Applications/LiteGauge.app（0.4.3 (10)），普通模式运行；后台启用，正常关闭浏览器许可已开启。升级用 `bash scripts/install.sh --restart`；CLI `~/.local/bin/litegauge` 链到包内主程序，project.yaml 以 sop.cli 声明。Stats 的安装、运行与登录项保留。
- 源目录 ~/Apps/litegauge（2026-09-27 由 tlstats 改名），登记 id/family 为 litegauge。

## 发行与验证

当前公开发布 0.4.1，本机装机 0.4.3 (10)，bundle cyou.tianli.litegauge，Apple Silicon / macOS 14+，中文界面。已安装构建来源与 SHA256 见本页顶部及 perf/build-receipt.json；公开发布元数据仍以 release/latest.json 为准。0.3.0 历史构建来源 bfc9edc，ZIP 1,909,034 bytes、DMG 1,967,263 bytes；0.2.0 历史构建来源 5b8e39c，ZIP 1,851,270 bytes、DMG 2,191,584 bytes，均曾 Developer ID 签名、公证。

历史：0.1.0 (1) ZIP 1,626,948 bytes，DMG 2,129,632 bytes，可执行 SHA256 5f86b966…。perf/build-receipt.json 包围实际 bash scripts/package-release.sh 构建生成；独立解包、Gatekeeper、公证票据、DMG 内容、CLI JSON/错误码、干净源码副本构建已验；核心测试和 GitHub CI 通过。未在真实 macOS 14 设备运行。

注意 bash build.sh 会覆盖 build/LiteGauge.app 为 ad-hoc 本机包。app_sop build-receipt 会真正执行传入命令；发行包必须传实际签名公证构建，不能给旧包填来源。

## 实测

最新正式实测为 0.1.2 (3)，2026-10-01：安装包 1.7 MB / 装后 1.9 MB、内存 15.7 MB、空闲 CPU 0%、首个 CPU 读数 1.2 s。0.3.0 待符合条件的空闲重测，官网明确标注上述数据属于历史版本。唯一事实源为 perf/lightweight.json。以下为 0.1.0 首测记录：

M4 / 16 GiB，macOS 27.2，最终公证版菜单收起，启动后静置 45 秒，CPU 采样 60 秒，footprint 在窗口后取 3 次。

- ZIP 1.6 MB，安装约 1.8 MB。
- phys_footprint 14.0 MiB，即十进制 14.7 MB。
- CPU 平均 0.86%，100% 为一个核心。
- 同源码版本进程初始化至首个 CPU 差分单次约 1.3 秒，含 1 秒采样等待；完整冷启动多次统计未测。

唯一事实源 perf/lightweight.json；官网、README、目录卡片均读取。早期与 Stats 的不同刷新设置样本不作为公开竞品基准。共享 perf_block 的 MiB/MB 与 CPU 精度修复通过门户 76 项测试、20 个子测试，由工作区自动同步提交 203a6b5 收录。

## 界面与素材

菜单栏 56 pt：CPU 上下两行，内存/磁盘各一根竖条。CPU/内存 2 秒、磁盘 60 秒；睡眠/锁屏暂停。bash scripts/capture-media.sh 使用正式 StatusRenderer、SummaryView、MetricsSampler 离屏制作，不创建窗口或合成输入。

截图为固定示例值；24 秒视频是实时采样的同源原生界面演示，分 CPU/内存/磁盘三段，有中文烧录字幕、VTT、海报。页面明确不是鼠标操作录屏。原片/样本在忽略入库的 build/media/，公开产物/记录在 docs/media/。浏览器已确认线上视频播放至 24 秒、readyState 4、无错误，HTTP Range 206。

原生 CUA 获取 LiteGauge 仍超时，未自动验证真实菜单点击、键盘动作或真实睡眠/唤醒。逻辑测试和离屏界面不证明这些动作已测。

## 发布维护

- App：scripts/package-release.sh（凭据走环境和标准私钥路径）→ 实测 → README 数字块 → 提交 → GitHub Release。
- 官网：python3 scripts/build-site.py → dist/site/（2026-10-09 起默认读 release/latest.json，站内带 downloads/ZIP 与 site-manifest.json，做法见 site/README.md）。scripts/deploy-site.sh 上传临时目录后切换，保留 previous。
- scripts/verify-site.py 逐文件核线上内容、ZIP/DMG SHA256、视频 206；浏览器播放独立验证。
- 首次 DNS / 8443 Origin Rule / 受管 nginx / 分类与部署登记已完成。CF 写接口曾截断响应，回读确认生效后续跑后续步骤，没有重复创建。
- 本机代理偶发截断 urllib 响应；verifier 用系统 curl 有界重试只读 GET，完整哈希检查仍保留。
- 门户沿 apps-portal/site/deploy.sh；上线前 VPS 备份 /var/backups/litegauge-launch-20260926-153646/。

## 未达到的目标

初始 CPU 预算 0.3% 仍未达到，project.yaml 保留目标，不能为标绿抬高预算。保持两秒采样没有发现足以保证达到 0.3% 的低风险改动。

perf/raw/sample.txt 是旧 TLStats 横排标题版本，不能据它断言最终 bitmap 版热点或归因 accessibility。当前 image/AX 更新已有整数值去重，详情只在菜单展开时更新。后续可独立测按实际条形像素高度去重图片；CPU 数字仍常变，收益未知，不在推广发布中临时改渲染方案。

机器 SOP 的性能预算仍需处理；不宣称全部轻量化目标已达成。

## 2026-09-27 装机核对（Chapter 授权装机）

- 用户决定本次接受空闲 CPU 0.86% 超出 0.3% 目标，不修。会话中途试做的菜单栏原地重绘改动已撤回，未提交、未测定收益；如以后要优化，热点线索是每 2 秒换 NSImage 触发状态项布局与 3 块屏幕 replicant 快照（sample 所见）。
- 源码自 26b0fe1 起未变，/Applications/LiteGauge.app 已是当前版本的公证发行版：可执行 SHA256 与 build-receipt 一致，codesign/spctl（Notarized Developer ID）/stapler 通过，安装包 AppIcon.icns 与 icon/AppIcon.icns 字节一致。因此未重装，没有退出或替换正在运行的实例（PID 30165），CLI 软链与登录项未动。
- installed_icon 待用户在 Chapter 确认 Dock/Finder 实际显示；未代写通过。当前 installed_icon 绑定 cb805e27…e40e。
- build/LiteGauge.app 已按 HEAD 重建为本机 ad-hoc 包（忽略入库）。

## 2026-09-28 工程质量实际验收

- functionality / recovery / privacy 已对已安装公证版（可执行 SHA256 5f86b966…）真实执行，原件在 perf/acceptance/{functionality,recovery,privacy}.txt，已写入 perf/delivery-evidence.json（business 绑定 97cce2d7…8740）。Chapter monitor 回读：这三项已不在缺项 coverage 中。
- perf/delivery-evidence.json 同时含 Chapter 记录的本人 installed_icon 确认（及 perf/installed-icon-review.json），两者都未由本会话提交，留工作树。
- native_ui 未过：本会话没有 Computer Use，按硬约束不能合成点击/按键；打开状态栏菜单会接管用户的鼠标键盘输入。需在有 Computer Use 的会话里点状态项、看面板、⌘R 刷新、Esc 关闭、⌘Q 前停下，再写 method ui_automation 或由本人手测后写 manual。

## 2026-09-28 资源与性能 input-binding

- 成因：2026-09-27 23:46 监测看到了我临时（未提交、已撤回）的渲染实验，app_sop 记下 perf/media 的 input-binding 失效；该标记在证据文件本身更新前不会自动清除，即使源码已回到发布版。
- media：核对 docs/media/manifest.json 的 sources_sha256 与当前源码逐字节一致、26b0fe1 后无源码变更，写入 manifest 的 reverified 记录（manifest 不发布到官网）。随后 `app_sop.py run --stage media --stage promo --check-only` 通过，media/promo 均 ok。
- perf：未处理。perf/lightweight.json 被官网直接链接，只为清标记改它会让线上副本过期；需要真实重测。重测受空闲门限制（接电源、HID 空闲 ≥600 s）；本会话用户在用机（HID 空闲约 2 s），未采样。条目带 auto=measure，定时 monitor --fix-changed 在空闲时会自动重测已安装版；或空闲时手动 `~/Dev/.venv/bin/python ~/Apps/chapter/engine/app_sop.py run --app litegauge --stage perf --now`。重测后官网的 lightweight.json 与数字需按既有授权重新部署。

## 2026-09-28 图标审阅 icon_review

- 模型逐张查看 1024 原图与 icns 实际 16/32/64/128/256 px（深浅四种底色，16/32 另放大 6 倍），记录与图片在 perf/acceptance/icon-review*.{json,png}；已写 delivery-evidence icon_review（icon 绑定 86e77dbb…9850），monitor 回读后不再列为缺项。
- 观察：32 px 起三柱清晰，16 px 可辨；浅底小尺寸瓷砖边缘对比弱。provenance 显示为 Seedream 失败后的 OpenAI 生图兜底，与共享默认提供方不同，如需统一可以后用 Seedream 重做（不在本次范围）。
- perf/delivery-evidence.json 混有 Chapter 写入的 installed_icon 记录，仍未提交，留工作树。

## 2026-09-28 产品材料：主页与演示播放

- 新增 scripts/page-probe.swift：WebKit 离屏检查线上页（屏幕外无边框窗口、忽略鼠标、.prohibited 策略，不抢焦点）。纯无窗口 WKWebView 不加载 <video>（readyState 0），必须挂在窗口里。
- 实测线上 https://litegauge.tianli.cyou/：1280 桌面与 390 iPhone UA 整页截图逐段目视正常、无横向溢出；页面内 video 静音播放至 24/24 s、ended、无错误，三段字幕按时切换。记录 perf/acceptance/homepage-media.json（截图 png 仅本机，被 .git/info/exclude 忽略）。已写 delivery-evidence homepage_desktop/homepage_mobile/media_playback；monitor 回读 coverage 只剩 native_ui。
- 相邻问题（未修，不在本仓库）：demo.zh.vtt 以 application/octet-stream 下发，WebKit 能读，Firefox 等可能要求 text/vtt；应在 VPS nginx 的 MIME 映射补 vtt。页脚 AppIcon.png 708 KB 用于 44/88 px 显示，可在下次站点构建时出小尺寸图。
- 00:11 另一写入方（Chapter 自动验收）在 perf/acceptance/ 生成 homepage_*/media_playback/icon_review 的 .json/.log/.png，并把 delivery-evidence 对应四项改指向它们；本会话未改动、未提交这些文件。本会话的 homepage-media.json、icon-review.json 仍保留为独立原件。

## 2026-09-28 固定验收脚本（sop.accept）

- App 新增 `LiteGauge --ui-self-test [目录]`（Sources/App.swift 扩展 + main.swift 入口）：不建状态项、不开窗、不合成输入；离屏构建真实菜单/面板/指示器，直接调用 menuWillOpen、「立即刷新」动作（NSApp.sendAction）、menuDidClose、暂停/恢复，断言 12 项并存截图。反向验证：把刷新改成不强制读磁盘时 refresh_updates_cpu_and_disk 失败、退出 1。
- scripts/accept/{functionality,recovery,privacy,native_ui}.sh 登记于 project.yaml sop.accept（只提交了 accept 块；他人对 project.yaml 的整文件缩进改动仍未提交）。四个脚本经 scripts/accept/_build.sh 加锁构建当前源码一次、各用临时副本，因为 app_sop accept 并行运行，直接共用 build/LiteGauge.app 会互相覆盖签名。
- `app_sop.py accept --app litegauge --all`：除 installed_icon（本人确认）外 8 项 passed；monitor coverage 为空。`--benchmark` 测试实例 GUI 启动冒烟正常（首个 CPU 读数约 1.07 s，随即结束）。
- 代价：源码变了，ship 阶段显示当前源码与装机/发布 0.1.0 不同，perf 的 input-binding 再次失效（被测装机版其实未变）。需要发 0.1.1（公证）+ 装机后重测；均需授权。media 已在 manifest 记 reverified（绘制代码未改）。
- 收尾回读：coverage 为空（media_playback 在 manifest 变更后重跑 accept 通过）。剩余 stale：perf input-binding（需重测）、media「录制后界面源码又改了 1 次」（按提交时间判断，需 capture-media.sh 重录并重新部署官网）、ship 三项（需发版+装机；「未提交改动」来自他人未提交的 project.yaml 缩进）。

## 2026-09-28 重录素材

- `bash scripts/capture-media.sh`（离屏、同源渲染）重录：menubar.png / panel.png 与旧版逐字节相同（渲染未变），demo.mp4 / demo-poster.jpg / manifest 按当前源码与实时采样重新生成，提交 c8e0f99。check-only 回读 media 阶段 ok，media_playback accept 通过，coverage 为空。
- 线上官网仍是旧视频（线上 sha 462f46aa… = 旧版；本地新版 dbe5c61e…）；需按授权 `python3 scripts/build-site.py && bash scripts/deploy-site.sh` 后线上一致。
- 仍需授权：装机（build-receipt stale）、发版 0.1.1（带 --ui-self-test）、装机后空闲重测 perf。

## 2026-09-28 维护：build-receipt / 发版前置

- 仅剩 ship.build-receipt（需装机）与 release（本人决定）；本轮禁止装机/发版，未做。验收 coverage 为空，perf input-binding 待装机后空闲重测。
- 0.1.0 之后唯一源码变更：0337de4（`--ui-self-test` 离屏自检 + 固定验收脚本），用户可见行为不变。
- 若发 0.1.1：版本号在 Info.plist（CFBundleShortVersionString 0.1.0、CFBundleVersion 1）、Sources/main.swift `let version`、scripts/capture-media.sh 的 manifest version；release-notes 草稿一句即可：「新增内置离屏界面自检 `LiteGauge --ui-self-test`，用于自动验收；菜单栏、面板与采样行为不变。」随后 `bash scripts/package-release.sh` → 装机 → `app_sop.py run --app litegauge --stage ship --check-only` → 空闲时 `--stage perf --now` → 官网 build/deploy（同时带上已重录的视频）。
- 若不发版只装自用：`bash build.sh` 后替换 /Applications（需先退出运行中的轻仪），再按 app_sop build-receipt 以实际构建命令生成 receipt；此时装机版与公开发布版不同，需在 receipt 中如实标注。

## 2026-09-28 发布 0.1.1 (2) 并装机（本人长期授权）

- 版本：Info.plist 0.1.1 / build 2、main.swift、capture-media 清单版本、README 下载文件名、release-notes（3d47e2a）。`app_sop.py build-receipt ... --build-command "bash scripts/package-release.sh"` 包裹签名公证打包：App 与 DMG 公证 Accepted（473cf45c…、66bcc693…），receipt commit 3d47e2a、dirty=false，可执行 e5dca53e…。
- 装机：TERM 退出旧实例（PID 30165）→ 旧包移到 ~/.Trash/litegauge-0.1.0-20260928/ → ditto 新包 → `open -g -j` 后台重启；CLI 软链不变，无登录项。已装 `--version` 0.1.1，可执行哈希与 receipt 一致。install.sh 在已安装时拒绝覆盖，所以按其步骤手工替换。
- 推送 2371333..779f30b（17 个本组件提交，无本机路径）；触发 GitHub「Core tests」CI，779f30b 已 success；无部署触发。GitHub Release v0.1.1 为 Latest，含 ZIP/DMG/SHA256SUMS，下载 ZIP 哈希与 release/latest.json 一致。gh 的 --target 须传完整 SHA，短 SHA 报 422。
- app_sop check-only：ship 全部 ok（build-receipt/install/release），test ok；accept 8/9 passed，homepage_desktop 在系统负载均值 300–900 时两次“无界面浏览器超时”。
- 未做：官网部署。build-site.py 拒绝在 release 与 perf 版本不一致时生成（“measure this release first”），需先对已装 0.1.1 空闲低负载实测 → 更新 README 数字块 → `bash scripts/deploy-site.sh`（同时上线已重录视频与 0.1.1 下载）。当前官网仍指向 0.1.0 下载（v0.1.0 资产仍在，链接有效）。

## 2026-09-28 13:5x 复查

- 系统负载均值 702/489/292（10 核），HID 空闲 3 s；占用靠前的是 diskimagesiod、Microsoft Word、Shadowrocket、iOS 模拟器运行时进程，均与本产品无关。
- perf（0.1.1 重测）与 homepage_desktop（builtin 无界面浏览器超时）仍卡在同一环境条件，未重试、未改验收方式；官网部署依赖 perf 重测。条件满足后依次：`app_sop.py run --app litegauge --stage perf --now` → `app_sop.py accept --app litegauge --check homepage_desktop --json` → `bash scripts/deploy-site.sh`。

## 2026-09-29 0.1.1 性能重测与官网上线

- 01:56 空闲门满足（HID 空闲 ≥600 s，负载 ~4）。首次 `app_sop run --stage perf` 失败：sop.measure 为 launch:false 但缺 `running`，batch_measure 拿不到 PID；补 `running: /Applications/LiteGauge.app/Contents/MacOS/LiteGauge` 后成功，app_sop 自动提交并推送 6312872（仅 perf/lightweight.json，无 CI 触发）。
- 结果（已装公证 0.1.1，已连续运行约 13 小时的常驻实例）：空闲 CPU 0.98%（目标 0.3%，用户已接受超标），footprint 23.0 MiB = 24.1 MB（0.1.0 刚启动 45 s 时 14.0 MiB；差异来自长时间运行，未查是否增长型问题）。安装包 ZIP 1.64 MB、安装后 1.85 MB；首个 CPU 读数 5 次中位 1238 ms（--benchmark 测试实例）。data/data_en 改为如实描述“常驻约 13 小时、非刚启动”。
- README 数字块由 perf_block.py 重新生成；`bash scripts/deploy-site.sh` 两次（第二次为改正说明），verify-site 逐文件、ZIP/DMG 哈希与视频 206 通过；线上 demo.mp4 与本地重录版一致。
- 相邻：内存随运行时间从 14 → 23 MiB，可在空闲时对新启动实例做 1 小时/12 小时两点对照，确认是否持续增长。apps.tianli.cyou 产品卡由门户组件消费本仓库 perf，门户部署不在本组件范围。
- 收尾：`accept --all` 9 项 passed（含 cli_entry），check-only 仅剩 promo.card：apps.tianli.cyou 目录卡片仍显示 0.1.0 数字，需门户组件 apps-portal 用 `bash ~/Apps/apps-portal/site/deploy.sh` 重新部署（本组件以外，未做）。

## 2026-09-29 facts.json 上线

- 另一会话提交 757c0d1：build-site.py 从本产品 perf/lightweight.json 与 release 记录生成站点根 facts.json，门户卡片与 Chapter 读取它。本轮按授权 `bash scripts/deploy-site.sh` 重新部署，verify-site 含 facts.json 逐文件通过；线上 facts.json 为 0.1.1 (2)：安装包 1.6 MB / 装后 1.9 MB、内存 24.1 MB、CPU 0.98%、速度 1.2 s。以后重测只需重新部署本主页，门户卡片随之更新。

## 2026-09-30 面向 agent 的命令行

- 目标（本人原则「GUI 给人，CLI 给 agent」）：菜单栏里能看、能做的都能经 `litegauge` 驱动；GUI、CLI 共用 Sources/Metrics.swift，不另写实现。
- 新增：`watch [--interval <秒>] [--count <次>] [--json]`（一个 sampler、1 秒 CPU 预热，之后按 2 秒默认节奏，磁盘沿用 60 秒缓存，NDJSON 每行一次 write；SIGINT/SIGTERM 干净结束）；`app status [--json]`（NSRunningApplication 按 bundle id 列实例、排除自身 pid，经 ~/.local/bin 软链调用时从解析后的可执行文件反推所在 .app）；`app quit (--dry-run | --yes) [--json]`（SIGTERM 后最多等 5 秒，沿 0.1.1 装机时实际用过的 TERM 路径；不带确认参数退出 2）；`--version --json`；`-h`/`help`/`<子命令> --help` 退出 0；`--help` 列开发参数；经小写 `litegauge` 不带参数只打印用法、退出 2（大写包内路径、LaunchServices、`--background`/`--benchmark` 行为不变）。
- `status --json` 只加键：`ok`、`memory.percent/pressureLevel/level`、`disk.usedPercent/level/warnAbovePercent/mountPoint`、`errorCodes`；原 `pressure`、`volume`、`errors` 保留，缺失读数写 null。模型改为 Encodable + 自定义 encode；MemoryReading 保留 `pressure:` 标签初始化器，scripts/capture/main.swift 夹具照常编译。
- 共享判断：PressureLevel、MetricLevel、MetricThresholds.diskWarnPercent=90、MetricsSampler.sampleInterval、MetricFormat.cadence、AppIdentity.bundleID；App.swift 面板配色、计时器、底部说明、单实例保护（RunningInstances.others()）改读这些。18 个面板夹具（4 种压力 × 磁盘 50/90/90.1/90.5%、错误态、空态）新旧源码离屏渲染逐字节相同，docs/media/manifest.json 记 `reused_for: 0.1.1` 及依据，录像不必重录。
- 验证：`bash build.sh --test-only` 43 项通过（新增等级/阈值/JSON/参数解析/watch 流式与停止；阈值改 95、短命令改回启动 GUI 两个变异均被测试拦下）；`bash build.sh` 产出 build/LiteGauge.app（未装机）；functionality（14/14，新增 JSON 字段、watch、app status 对 ps、短命令用法）、privacy 8/8、native_ui 12/12 通过。recovery.sh 未跑：它在已有实例时会启动一个重复 GUI 进程（本轮禁止启动 GUI），其非法参数部分已手工核对（均退出 2、stdout 为空）。cli_entry 以 sop.cli 声明对已装 0.1.1 通过，链接缺失时判失败（退出 1，不再是 78）。
- 独立复核后修正：① `--help`/`-h` 出现在任何位置都只显示帮助——此前 `--benchmark --help` 会启动测试菜单栏实例并把 ready_ms 写进名为 `--help` 的文件，`--snapshot -h`、`--ui-self-test --help` 会写文件；② `app status`/`app quit` 改用 `RunningInstances.menuBar()`（`.accessory` 且 `isFinishedLaunching`），离屏自检、渲染进程不再被列出或退出——探针实测自检进程启动后前 2–4 次采样仍是 `.accessory` 但从未完成启动，单实例保护仍用 `others()` 不变；③ `app quit` 加 `--pid <pid>`，只退出指定实例；SIGTERM 与等待逻辑移入 CLI.swift `CLIProcess.terminate`，核心测试在真实子进程上验证（正常退出、TERM 被屏蔽时到时报告仍在运行、已退出 pid 幂等）；④ `--version`（含 `--json`）与 `app status` 的 cli 版本、构建号都读自所在 App 的 Info.plist，核心测试把 `version` 常量钉到 Info.plist；⑤ 两份 README 补「-h/help/命令后 --help、不带参数只打印用法」也是 0.1.1 之后的变化。
- 复核后验证：核心测试 48 项通过（变异：还原旧 help 判断、版本常量改 0.1.2、不发 SIGTERM、去掉子进程回收、允许 `--pid 0` 均被拦下）；连跑 5 次均通过；build/LiteGauge.app 可执行文件 300,704 字节；16 种 help 写法（含 4 个开发参数后加 --help）全部退出 0、无文件写出、无新进程；19 种参数错误退出 2；5 轮离屏自检期间 195 次轮询，`app status` 与 `app quit --dry-run` 均未列出自检进程，常驻 13299 始终列出、启动时间不变；functionality 14/14、native_ui 12/12、privacy 8/8。
- 未实测：`app quit --yes` 对真实菜单栏实例（会移除本人的菜单栏图标）；只验了 `--dry-run`（含 `--pid`）、拒绝路径和核心测试里对子进程的 SIGTERM 路径。授权窗口里可先 `LiteGauge --benchmark <文件>` 起测试实例，再 `litegauge app quit --yes --pid <测试 pid>` 实测并回读 `app status`，不碰常驻实例。
- 待发版：已装 0.1.1 不含新命令。发 0.1.2 时改 Info.plist、Sources/CLI.swift 的 `version`（两者不一致时核心测试失败）、scripts/capture-media.sh 清单版本、README 下载文件名与「0.1.1 之后加入」一句、CHANGELOG「未发布」标题、manifest reused_for 键；随后 package-release → 装机（可先 `litegauge app quit --yes`，再 `open -g -j`）→ 空闲 perf 重测 → deploy-site。

## 2026-10-01 发布 0.1.2 (3) 并装机（Chapter 修复轮，本人长期授权）

- 版本：Info.plist 0.1.2 / build 3、CLI.swift `version`、README 下载文件名与「自 0.1.2 起」说明、CHANGELOG、release-notes、manifest `reused_for.0.1.2`（App.swift/Metrics.swift 自 0.1.1 沿用核对后未变）；capture-media.sh 改从 Info.plist 读版本，不再手改（1d780db）。
- `chapter sop build-receipt ... --build-command "bash scripts/package-release.sh"`（receipt 的 6 个 glob）：App 与 DMG 公证 Accepted（e50d750e…、e29f0441…），receipt commit 1d780db、dirty=false，可执行 66ed618b…。独立解包 ZIP：可执行哈希一致、stapler/spctl 通过。
- install.sh 新增升级路径：已装时把旧包移到 `~/.Trash/litegauge-<旧版本>-<时间>/`；已装实例在运行时须 `--restart`，由新包自己的 `app quit --yes --pid` 退出（只退出 /Applications 那份菜单栏实例），替换后 `open -g -j` 后台重启；复制/校验失败放回旧包。CLI 软链已存在且指向本 App 时保留，指向别处则拒绝。实跑：退出 13299（0.1.1）→ 旧包在 ~/.Trash/litegauge-0.1.1-20261001-103726/ → 新实例 64459 为 0.1.2 (3)，可执行哈希与 receipt 一致。这也是 `app quit --yes` 第一次对真实菜单栏实例实测。
- 推送 46c5e54..4c9f64d（含上轮未推的 agent CLI 两个提交；触发 Core tests CI）；GitHub Release v0.1.2 为 Latest，target 4c9f64d，ZIP/DMG 下载哈希与 SHA256SUMS 一致。
- `chapter sop accept --app litegauge --all`：10 项全部 passed，installed_icon 由 builtin 离屏 IconServices 比对判定（256px 均差 5.3、512px 均差 7.42），不再需要本人确认。
- 未做：perf 重测（本轮禁止测量，留给后续统一测量阶段）；官网部署依赖它——build-site.py 在 release 与 perf 版本不一致时拒绝生成，所以官网/facts.json 仍是 0.1.1 数字与 0.1.1 下载（v0.1.1 资产仍在，链接有效）。测量后：README 数字块 → `python3 scripts/build-site.py && bash scripts/deploy-site.sh`。
