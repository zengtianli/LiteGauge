# 内存清理交接给 Claude · 2026-10-05

## 结论与用户要求

**尚未解决。最终实测仍为 9.37 GiB，未稳定降到 8 GiB 以下。** 用户已要求 Codex 停止操作，写本交接后结束；后续由 Claude 接手。不要把“内存压力正常”、进程数量减少或某一刻低于 8 GiB 写成任务完成。

用户目标是实际降低常驻内存，16 GiB 机器低于一半，并让 LiteGauge 能一次处理、随后自动维持，不要让用户逐个点击。用户也在追问：8 GB 电脑如何承受这些常驻负担。

授权顺序：先保留工作应用；后来要求只留当前 Codex、其他能停的全部停。中途曾要求保留三个 Codex 工作，Codex此前已经向另外两个终端发了退出信号，这是范围判断失误；之后用户明确“现在已经都关了……随便，你自己别关”，据此暂停了其他后台任务。最终用户取消本次继续操作，交给 Claude。

始终保留 aTrust。ASM 是终端管理客户端，未关闭或削弱其安全保护。当前 Codex、共享服务和 Ghostty 保留，Shadowrocket 保留以维持当前网络。CleanShot X、Deck、TextSniper 三款用户长期都需要；只在此次最低占用尝试中临时退出，配置保留，不能据此卸载。

## 最终实测与不能夸大的结果

机器：Apple Silicon M4，物理内存 16 GiB，macOS 27.2。最终快照时间 **2026-10-05 16:41:21 +08:00**：

- LiteGauge 整机已用内存 **9.3657 GiB / 58.5%**，交换约 **0.965 GiB**。CPU 8.55% 是单次采样。
- 最后一个完整一分钟观察区间（暂停可选索引后台后）：**9.08–9.17 GiB**，CPU **2.15%–6.09%**。仍不达标。
- 曾有一个完整约一分钟区间 **7.817–7.888 GiB**，但随后又回涨。不能宣称稳定解决，也不能据最终失败断言“无论如何不能低于 8 GiB”。
- 本阶段开始约 12.5 GiB；降低了部分负担，但一轮轮退出、重新初始化服务、后台索引以及用户重新打开监控等因素让数值变化，**尚未证明各因素的物理 RAM 因果收益**。
- 进程数一度由约 980 降到约 670；最终快照枚举 685 个进程、352 个可读分组。数量下降不等于同等比例的物理内存下降。

整机读数已排除可回收文件缓存；不能再用“都是缓存”解释。进程 phys_footprint、压缩/交换、共享内存不能直接相加当作整机 RAM 收益。

最终可读分组部分（MiB，约数）：Ghostty 587、Codex共享服务/更新器 451、当前 Codex终端 134、Codex CUA辅助 68、Shadowrocket 186、loginwindow 172、ASM 143、ControlCenter 127、Finder 102。此时用户已经启动 **Claude 2.1.287，约171 MiB**；另有两项 uv Python 合计约111 MiB，**未继续调查、未停止，交接后应判断是否属于新 Claude**。

系统 root 等进程不都能由 LiteGauge读取。16:37 的原生 `top` 补充：WindowServer 1139 MiB、smd 357 MiB、摄像头注册服务199 MiB、mds184 MiB、coreaudiod147 MiB、root Karabiner核心111 MiB。不是最终16:41快照，别混成同一时间点。

## WindowServer

原生 CoreGraphics 检查发现两块活动屏幕：内屏 **2560×1664 / 60 Hz**；外屏 **5120×2880 / 60 Hz**。这是显示负担的线索，**未证明其能解释全部1.1 GiB占用**。未更改屏幕分辨率、刷新率或显示器连接。

直接终止 WindowServer 会结束图形登录会话，不符合当时保留当前工作的要求，因此没有做。未注销、未重启机器。CGWindowList 的窗口内存字段返回几 KiB的值，不适合拿来计算真实窗口/GPU占用，不能据它做精确归因。

曾正常关闭活动监视器，用户后来又打开了它；最终仍有活动监视器约66 MiB。不要无差别与用户正在观察的窗口反复对抗。

## 实际已执行的应用/任务处理

- 之前已正常关闭 Dia、Chrome、微信、Music 等；青龙/JD业务暂停，容器、OrbStack正常停，数据保留。Setapp此前已可逆地移入回收站。
- 本阶段正常退出 Typora、CleanShot X、Deck、TextSniper、Hammerspoon、Itsycal、FastZip主程序、iRightMouse主程序、Initials、MonitorControl、Keyboard Maestro Engine、Safari、系统设置等。部分通过装机CLI，嵌套/系统主应用通过一次性原生 AppKit 辅助脚本处理。
- Raycast原生正常退出请求超时，最后通过其自身菜单退出。一次重启前后未发现持续内存改善（约555 MiB，重启后约461–688 MiB波动），用户要求关闭并保持关闭后已关闭。不能把支持发请求写成保证成功退出。
- Sift曾重新出现且CPU很高，组计账达到约742 MiB；装机CLI正常关闭后复查为0。没有测定相对Cardinal的性能优劣；没有删索引/资料。
- 已确认闲置 CoreDevice/DeviceFS 大进程、旧JD中转、WrongBook fixtures/邮件mock、多个SOP/性能测试进程树后正常SIGTERM。部分系统开发辅助会按需以较小占用重新出现。
- 官方 `xcrun simctl shutdown all` 执行成功；最后一次检查启动中的模拟器为0。随后正常停止几个闲置CoreSimulator辅助。
- 尝试正常卸载4个闲置模拟器运行时挂载，**全部返回 Resource busy，没有强制卸载，没有删除运行时或安装镜像**。之后不要用“已卸载”描述它们。

## 停用的服务：有持久影响，必须可恢复

以下23个 launchd 入口执行了 `launchctl disable gui/502/<label>` 与 `bootout`，保留原plist/配置。早期JSON有 pending deletion，所以其中个别 `unloaded:false` 是中间状态；后来首批8个回读均已卸载。最后没有对全部23个逐一再验，接手时应核验现状。

首批8个：

```text
com.tianli.app-sop
cyou.tianli.product-workbench
com.tianli.md-index-graph
com.tianli.macmini-sync
com.tianli.automation-monitor
com.tianli.inbox
com.notifhub.daemon
com.tianli.wxdukou-watch
```

后续6个：

```text
com.asmvik.yabai
com.koekeishiya.skhd
com.tianli.ds-store-cleanup
com.tianli.downloads-router
com.tianli.always-latest
com.tianli.auto-git-sync
```

Karabiner用户层5个：

```text
org.pqrs.service.agent.karabiner_console_user_server
org.pqrs.service.agent.Karabiner-NotificationWindow
org.pqrs.service.agent.Karabiner-Menu
org.pqrs.service.agent.karabiner_session_monitor
org.pqrs.service.agent.Karabiner-Core-Service-rev2
```

可选索引/输入法4个：

```text
com.apple.spotlightknowledged.updater
com.apple.mediaanalysisd
com.apple.photoanalysisd
com.sogou.SogouTaskManager
```

这些会暂停同步、照料/通知、窗口/热键、键盘映射、媒体与照片分析等功能。root Karabiner服务/虚拟HID驱动仍在，未关闭系统键盘；系统root Spotlight mds仍在。没有改SIP或终端保护。

完整已记录恢复命令在本机忽略文件：

`/Users/tianli/Apps/litegauge/build/codex-only-resume-jobs.txt`

按需要选择恢复；**不要全量运行它，否则本轮暂停的重任务又会全部回来**。该文件含原plist的绝对路径，恢复通常先 `enable`，再 `bootstrap`。`launchctl print-disabled gui/502` 的本机输出是 `=> disabled`，不是布尔 `=> true`。

## Finder扩展、输入法、桌面设置

五个原来已启用的Finder扩展，已使用原生 `pluginkit -e ignore -i <id>` 暂停，并停止已存在的扩展实例：

```text
com.bot.pc.doubao.FinderSyncExtension
cn.better365.iRightMouse.Extension
cn.better365.FastZip.Extension
com.aone.keka.KekaFinderIntegration
com.alibaba.DingTalkMac.DTFinderSyncExt
```

恢复命令：`build/codex-only-resume-extensions.txt`（`pluginkit -e use`）。未删除主应用和配置。

输入法：通过Carbon TIS启用并选择系统简体拼音 `com.apple.inputmethod.SCIM.ITABC`，并禁用搜狗输入源/模式。搜狗仍曾被原来的文档输入上下文重新拉起，因此最后又停用其缓存launchd应用入口：

```text
application.com.sogou.inputmethod.sogou.250498728.250499075
```

这个动态应用标签的行为/重启后持久性**未彻底验证**。接手时检查用户实际中文输入和重开原因，不要只信本进程的TIS读数。搜狗配置没有删除。恢复时需要重新启用搜狗父输入源与拼音模式、解除上述动态label的disable；原生查询/选择脚本在 `build/input-source-status.swift`、`build/select-system-pinyin.swift`，后者恢复搜狗父源的处理需补齐，不能直接当成完整一键恢复工具。

桌面小组件：原来的两个偏好值都是0，现设为true：

```sh
defaults write com.apple.WindowManager StandardHideWidgets -bool true
defaults write com.apple.WindowManager StageManagerHideWidgets -bool true
```

对原生小组件实例正常退出，并SIGTERM闲置的WidgetKit扩展、chronod、WindowManager以重读配置。未删小组件布局。**偏好已回读为1，尚无GUI核验，也未证明持续RAM收益**。原值在 `build/desktop-widgets-pause-rollback.json`；恢复将这两个值写回false。

一个长期闲置文件选择器XPC PID43170在SIGTERM后仍不退出，复核用户、路径和启动token后SIGKILL结束。这是此次少数强制停止辅助进程的操作；不能宣称所有动作都是正常退出。原始记录 `build/idle-file-panel-stop.json`。未强杀主浏览器、未确认丢弃未保存表单。

## Codex真正的后台任务与接口

关键发现：**终端客户端退出后，任务可继续在共享 app-server里执行**，并继续拉起SOP/模拟器。仅杀终端客户端不够。

后续经实际共享daemon原生接口对Chapter、BeanDeck两个仍在执行的turn调用 `turn/interrupt`，回读均idle。六个已完成的辅助线程通过“archive后立即unarchive”释放加载状态，日志恢复到活动会话目录，同一thread ID、状态notLoaded；没有删除会话。最后一次 `thread/loaded/list` 只有本线程：

`01a107d6-ce73-76a1-adde-7924503795c7`

共享服务PID23180、更新器50326、当前终端47465在本轮保留。PID会变，**不要硬编码后直接kill**。

接口经验：`codex_rpc.py` 默认新建独立 `app-server --stdio`；它返回notLoaded不能代表正在工作的共享服务。`codex app-server proxy`只是字节代理；本机共享Unix socket是 **WebSocket over Unix、HTTP Upgrade握手**，直接JSONL不会收到initialize响应。用现有 `~/Dev/.venv` 的 `websockets.asyncio.client.unix_connect` 成功连接。先initialize/initialized，再thread/read、thread/turns/list（itemsView:notLoaded）、turn/interrupt；不要开启新turn来代替暂停。

发现当前socket可用 `lsof -a -p <daemonPID> -U`；本轮是 `/private/tmp/codex-daemon-502/1f88598ae885cb25a69242a06c29c64298c8f2e24563ed815330353e63d4fb67`，不是固定配置。可参考[官方App Server文档](https://learn.chatgpt.com/docs/app-server)。现有API没有直接thread/unload；unsubscribe仅作用当前连接，30分钟无订阅且无活动后才卸载。

一次性接口操作记录在 `build/other-codex-tasks-paused-native-api.json`、`build/completed-helper-threads-unloaded.json`。完成辅助线程的backgroundTerminals/list返回data为空，没有额外终端需要清；不能把它写成释放了原不存在的后台终端。

CUA访问Ghostty被工具明确拒绝（安全原因），没有使用其他UI自动化绕过。当前CUA运行环境已reset；首次再用要按工具入口文档初始化。

## LiteGauge代码与装机状态

已安装 **0.4.4 (11)**，Developer ID签名、公证、staple，实际可执行SHA256：

`b8f24b0cfc01a3f08244a479a93f6adb1b7c9b6e8575a4d488a09d23c4b9c3b5`

旧0.4.3备份：`~/.Trash/litegauge-0.4.3-20261005-155304/LiteGauge.app`。CLI `~/.local/bin/litegauge` 指向已安装App。

未提交修改：`Sources/CLI.swift`、`Sources/main.swift`、`Sources/ResourceActions.swift`、`Tests/main.swift`、`Info.plist`、`CHANGELOG.md`、`handoffs/current.md`，以及本交接。

- CLI新增 `diagnose --limit all`，JSON增加totalGroupCount/returnedGroupCount/truncated。数字limit仍1..50。完整诊断并不保证root进程内存可读。
- 菜单栏accessory应用可发起正常退出请求，仍核唯一主实例、真实身份；不保证Raycast实际退出。CHANGELOG已纠正此前过度表述。
- 核心测试125项通过，既有构建测试已运行，后面又执行已生成的 `build/tests` 通过。最后文档更改不影响二进制。没有在用户催促降RAM期间再做重型全量重建。
- **当前自动照料仍只覆盖Shadowrocket/OrbStack/Dia/Chrome。全应用最低内存模式、23项服务暂停、桌面/输入法/Codex卸载等并未实现为LiteGauge产品功能。** 本轮大部分最低占用处理是一次性CLI/原生操作，不要将其宣传为已实现“一键停干净”。
- 公开GitHub下载和官网仍0.4.1，本轮未发版/部署。
- 交付前已调用 `app_sop.py run --app litegauge --check-only --json`。返回增量观察，测试/性能/素材/装机回执等有stale或missing，**没有全量通过**。性能实测仍历史0.1.2；不要为标绿重跑会拉起模拟器的全量SOP。
- `perf/acceptance/*`、attempts目录和delivery-evidence有其他后台作业写入的未提交差异；没有回滚或纳入提交。当前没有为本轮创建新提交。

## 下一步建议与证据位置

先读取本交接与共享HARNESS/项目指导，重新采样；用户已经启动新Claude，区分新工作负载与旧残留。不要再把用户交接时的新进程关掉。

本轮不足：缺少停用前后的稳定对照、任务退出后物理内存回涨的完整归因；过度追着临时读数清理/重启服务，尚未找到稳定低于8GiB的方法。继续调查kernel/wired、WindowServer/双屏、真实匿名/压缩计账与剩余后台，不能只按进程账面MiB相加。绝对最低值未知；若需改变屏幕或注销/重启，应明确会影响当前工作。

产品方向应围绕预算与真实收益：完整覆盖、受保护项、统一一次处理、阻断重开来源、持续复测、低收益不反复重启、可恢复配置。不能再把“压力正常/无需清缓存”的通用建议当作用户内存预算目标达成。

私人原始证据全部在本机忽略入库的 `build/`，不要公开进程信息：

```text
claude-handoff-final-state-private.json       # 最终16:41快照
memory-stability-after-tests.jsonl           # 曾7.817–7.888 GiB
memory-after-index-pause-stability.jsonl      # 最后完整区间9.08–9.17
codex-only-resume-jobs.txt                    # 23项服务的选择性恢复命令
codex-only-resume-extensions.txt              # 5项Finder扩展恢复
desktop-widgets-pause-rollback.json          # 桌面原偏好
sogou-cached-launcher-paused.json             # 搜狗动态服务
sop-0.4.4-check-only.json                     # SOP未通过全部项目
```

业务方案此前已按用户“只写MD、不部署”的要求写好：Cadence `docs/automation-consolidation-plan.md`；Qinglong原仓 `handoffs/vps-migration-20261005.md`；BeanDeck `VPS迁移方案.md`；Clip Mac `docs/PRD-capture-ocr-clipboard.md`。本轮没有执行VPS迁移。青龙路径曾迁到BeanDeck backend，接手时解析软链和实际原仓，不要依赖旧目录名。
