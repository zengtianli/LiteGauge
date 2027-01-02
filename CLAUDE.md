# LiteGauge · 极简菜单栏监控

2027-01-02 新界面（下文与本段冲突的以本段为准）：

- 主窗口 `HomeView.swift`（五页：首页、硬盘、内存、处理器、应用，⌘1–⌘5），数据和动作在 `HomeModel.swift`，引擎 `Slim.swift`，命令 `litegauge slim …` 同源。程序坞图标、菜单「打开轻仪」、面板都进它。每列的行高由 `PageView.plan` 算到窗口底，别改成固定行高。
- 菜单栏图标 `StatusRenderer.swift`：圆环＋百分比是处理器，两条是内存、硬盘，✦ 是 AI 会话在跑/共，⚡ 是电压；正常时只用黑或白，哪一项偏离才给哪一项上色。只有 Air、Mini 两组都开时才写机器名。宽度给两位数留好，不随数字跳。
- 点图标开 `MenuPanel.swift`（第一次点才建），右键或 ⌃ 点是带开关的菜单（`buildMenu`）。面板和主窗口共用一个 `HomeModel`；不能撤的在面板里问，不弹对话框。窗口被盖住或关着时不喂数据。
- 原面板、「精简」窗口、断电诊断（`power status`、断电记录）都已删。AI 会话跳 `tally://open`。
- 自检在 `UISelfTest.swift`；要用本机真实扫描结果出图，设 `LITEGAUGE_SLIM_REPORT=~/Library/Application Support/LiteGauge/slim-scan.json` 再跑 `--ui-self-test <目录>`。
- 本仓公开：本人的评语只放 support 目录 `slim-notes.json`，仓里只有通用的 `Resources/slim-catalog.json`。能直接清空的路径写死在 `SlimFiles.clearable`，其它一律进废纸篓；不自动执行任何一项。全局快捷键 ⌃⌥L 开关面板，用共享 `MenuBarHotKey`（设置里可重录），下文“不添加全局快捷键”以此为准。

2026-12-13 本人：菜单栏加供电电压一块。`Sources/PowerInput.swift` 经 AppleSMC 读主板直流输入 `VD0R`/`ID0R`（不要 root），随 MetricsSampler 原 2 秒采样，不另起定时器；12 V 轨低于 12.0 V 黄、低于 11.5 V 红，9–14 V 以外（笔记本适配器）不分级，低于 1 V 整块不显示。开关 `CarePolicy.menuBarPowerEnabled` 默认开，菜单勾选、设置「菜单栏」组、`litegauge menubar power on|off` 同源；弹出面板没加这个开关。

2026-12-08 本人：菜单栏 Air、Mini 两组各自开关。新增 `CarePolicy.menuBarMiniEnabled`（默认开），菜单勾选、面板开关、设置窗口「菜单栏」组与 `litegauge menubar mini on|off` 同源；绘制按显示的组从左排（Air、Mini、时钟），三项都关时保留 Mini 一组。下一段「只留 Mini 一组」里 Mini 不可关的部分以本段为准。

2026-10-25 本人改定菜单栏：只留 Mini 一组资源（56pt：CPU、内存条、磁盘条、Mini AI）＋4pt 分隔＋东八区第二时钟（本人双时区：小字 `UTC+8` 加 13pt 单行 `Mon Oct 26 9:44 AM`，大小格式对齐系统时钟，固定 Asia/Shanghai，宽度按最宽星期×月份固定）；三路线不再上菜单栏，仍在弹出面板。2026-10-26 加两个显示开关：东八区时间（默认开）、Air 组（默认关，开后排在 Mini 左侧，宽度随开关变），存 `CarePolicy.menuBarClockEnabled/menuBarAirEnabled`，菜单勾选、设置窗口「菜单栏」组与 `litegauge menubar clock|air on|off` 同源。时钟随原 2 秒采样刷新，不另起定时器。下文 116/204pt 菜单栏描述为历史。

2026-10-11 用户授权增强三路线连接界面和最低延迟自动选路，随后选定独立HTML的 C 款。0.7.1(24)：Air/Mini 资源仍116pt，4pt间隔及26/28/30pt三路线，总204pt（原0.7.0为284pt）。菜单毫秒省单位、秒一位小数；PanelUI三行保留完整响应延迟及收发速率，选路与同步实际路线分别回读。PairLinkThresholds统一延迟<=100ms绿、<=300ms黄、以上红；有效非零传输>=1MB/s绿、>=100KB/s黄、其余红，空闲/未知/过期灰，明确探测失败红；菜单、面板、CLI共用等级及原资源色板，选中仅加中性短线、不盖状态色。PairLink只读原network.json（Air）、network-air.json（Mini，Air沿已认证探测连接镜像）和本机Syncthing；原network_gate按平滑SSH响应耗时最低值、连续两次候选与15秒换路间隔选路，data-forward按实际更快候选持续60秒迁移存活连接，保留45秒无应答预算。LiteGauge不另起SSH、shell、采集器或定时器。文案单源Resources/connection-words.json，可在本人support目录同名文件覆盖，损坏回落。

macOS 原生极简 App，仅显示 CPU、内存、启动磁盘容量。用户于 2026-09-26 授权公开 GitHub、发布下载版本、制作产品主页与应用目录推广；保持紧凑范围，不替换 Stats 的登录项。

- 菜单栏必须紧凑：禁止横排 CPU/MEM/SSD 全部标签与百分比。2026-10-08 用户批准双机 HTML 并授权实施：固定 Air、Mini 两组，各 56 pt，加 4 pt 分隔共 116 pt；每组 CPU 上方是机器名，内存/磁盘各一条竖向填充条，右侧该机 AI 工作主会话／该机主会话。界面不显示合计 AI。两台都可离线，过期／断连只清空对应槽；安装于 Mini 仍按 Air、Mini 排列。只读 Cadence hosts 派生摘要，不拆旧合计、不另加采集器或定时器。
- 2026-10-07 用户选定 D 布局：CPU、内存、磁盘在左，AI 工作主会话/全部主会话在右，仍为 56 pt。资源各自随负载变色，AI 保持中性色；CPU 60% 黄、90% 红，内存按系统压力，磁盘超过 90% 黄、97% 起红，未知灰色。等级只在 Metrics.swift 判断，菜单栏与面板同源。AI 只读 Cadence 派生摘要，部分覆盖显示工作数/?，过期或缺失显示 —，子 agent 不混入主会话比例。数量、等级或菜单栏外观变化都应独立刷新；不得另起采集器或定时器。

- 源码 `Sources/`；共享采集层 `Metrics.swift`（含面板配色等级、磁盘 90% 阈值、采样节奏常量）同时供 App 与命令行使用，App 不另写判断。命令解析与输出在 `CLI.swift`（版本常量 `version` 也在这里，须与 Info.plist 一致，核心测试检查），`main.swift` 只分派。命令行面向 agent：`litegauge status|watch|app status|app quit`，登记于 project.yaml `sop.cli`；`litegauge` 不带参数只打印用法，不启动菜单栏 App。
- 内存回收（0.5.0 起）与默认全关（0.5.1 起，用户 2026-10-05：“什么都可以关，就是不可以关 claude codex 这些终端”）：回收时正常关闭所有应用，只保留受保护的。纯逻辑在 `Sources/AppClosure.swift`（保护规则、claude/codex 宿主应用、选目标）与 `Sources/MemoryReclaim.swift`（白名单后台只发一次 SIGTERM、`memory_pressure` 子进程各路径必被结束、预算判定），都只用 Foundation 并进核心测试；退出应用在 `ResourceCareRuntime.swift` 的 `AppCloser`，只用 `NSRunningApplication.terminate()`，绝不强制。终端、Claude、Codex、Shadowrocket、Karabiner/yabai/skhd、输入法、轻仪自身、系统界面为锁定保护，不得做成可移除；aTrust、ASM 默认保护可移除。自动（预算）只关不在前台且超过空闲阈值没到过前台的。保护、预算、空闲阈值存 `CarePolicy`，结果存 `CareJournal.reclaims`，不另建存储；新增源码文件须同时加进 `build.sh` 两处与 `scripts/capture-media.sh` 的编译清单（只用 AppKit 的界面文件如 `SettingsUI.swift` 不进核心测试那一处）。
- 自动做的事必须是用户看得见、关得掉的开关（用户 2026-10-05：“可以控制的才是 toggle”）：超预算自动处理、自动关闭闲置应用、异常恢复都是 `CarePolicy` 里的开关，菜单勾选项、设置窗口（`Sources/SettingsUI.swift` 的 `CareSettings`）和 `care budget on|off|keep-apps|close-apps` 改的是同一份。新增自动行为时同时给这三处入口，不做只能用命令行关的自动行为，也不用会变标题的按钮表示状态。
- 设置窗口的外壳、分组卡片和更新一组在共享的 `Sources/AppLifecycleUI.swift`（原版 `~/Dev/tools/dev/lib/tools/macapp/swift-shared/`，`build.sh` 每次构建从原版覆盖本地副本，所以改它要改原版）；轻仪自己的分组经 `AppLifecycleUI.shared.productGroups` 接入。
- 构建 `bash build.sh`，产物 `build/LiteGauge.app`；测试 `bash build.sh --test-only`。构建和自检一律 `nice -n 15` 后台跑：正常约 1 分钟，超过 2–3 分钟就查 swift-frontend 卡在哪个文件、按自己的 PID 结束，不干等（本人 2026-10-25 在 Mini 上被 9 分钟编译拖进 swap：“你要害死我啊，直接卡爆了”）。起因是 Swift 闭包内多段 `+` 字符串拼接触发类型检查爆炸，改用插值或显式循环。（这条 11-18 记在归档副本里，12-07 从 Air 备份重建时丢了，12-09 补回。）
- 实测 `perf/lightweight.json`；当前状态 `handoffs/current.md`。
- 对外入口：`https://github.com/zengtianli/LiteGauge`、`https://litegauge.tianli.cyou`；中英文 README、产品主页、目录卡片消费同一实测证据。下载包在 `build/release/`，公开截图与视频在 `docs/media/`。
- 视频若由同源 AppKit 离屏渲染生成，明确标注覆盖范围，不能称为用户点击的实机屏幕录制。
- GUI 用 AppKit，无第三方运行依赖、无 shell 采集，不向外网发送资源数据。CPU/内存合并每 2 秒采样，磁盘容量每 60 秒；锁屏/睡眠停采，唤醒重置 CPU 与连接速率基线。
- 2026-10-08 用户新增 Air↔Mini 直连／VPS 中转速度：原两机资源块仍共116pt，右侧增加48pt双行速度块，总164pt。`PairLink.swift` 只读 Syncthing 已有本机回环 API（显式127.0.0.1/::1、拒绝重定向/代理），不连外网、不测速下载、不切路由；复用 MetricsSampler 原2秒节奏。primary/secondary按各连接字节差计算收发合计B/s，不再加device总计；回环SSH转发归中转，不按isLocal误认直连。未连／过期／重置／唤醒显示—，不沿用旧路径。开关存CarePolicy.linkSpeedsEnabled，菜单／详情NSSwitch／CareSettings与`link on|off`同源。
- AI 一格出现 `?`、“总数未知”或 `—` 时先查数据源，不改轻仪（2026-10-09 复盘）：`litegauge sessions status --json` 看哪台是 partial / unavailable；partial 就 `cadence sessions --json` 读 `coverage.<local|mini>.errors`，错误码在共享采样器 `~/Dev/tools/cc-home/tools/harness/session_activity.py` 里搜；unavailable 看对端 `~/Library/Application Support/AutomationMonitor/sessions-cache.json` 的 `error` 与两机 SSH 是否解析得到。采样器改完跑 `tools/harness/tests/test_session_activity.py`，并重新生成两台的 `session-reader.pyz`（Cadence `scripts/deploy-sessions-reader.py`），否则对端看到的仍是旧判定。轻仪只读 `sessions-summary.json`，分母未知按规则显示 `?` 是正确行为。
- 保持 CPU 计数器溢出、内存缓存与 APFS 容量口径正确；读取失败显示不可用，不把旧数据装作新数据。
- 不添加全局快捷键；标准菜单键盘操作、⌘R 刷新、⌘Q 退出。
- 改完直接装机，不再询问（用户 2026-10-06：“以后不要问我了，直接安装 磨磨唧唧的快点”）：构建、核心测试和离屏自检通过后，`scripts/package-release.sh` 签名公证放后台跑，随即 `bash scripts/install.sh --restart` 装到 /Applications 并后台重启，回读版本、运行实例与可执行哈希后再汇报。装机不改用户现有策略与开关；要不要顺手改设置不单独提问，保持原状并在汇报里说明怎么改。发 GitHub Release、部署官网、推送公开仓不在此列，仍按发版流程；替换/退出 Stats、开机启动须当场授权。后台验证只启动本项目测试实例，不抢焦点。
