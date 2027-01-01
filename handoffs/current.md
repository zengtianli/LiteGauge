# 轻仪 LiteGauge · 当前交付

更新：2027-01-01（新加坡时间）

2026-12-22 以前的逐次记录整份在 [archive/current-至20261222.md](archive/current-至20261222.md)，查某次改动的经过、验证和回执去那里搜日期或版本号。菜单栏布局、阈值和自动处理的规矩在 [../CLAUDE.md](../CLAUDE.md)，这里不重复。

## 现状（2027-01-01 23:40）：新增「精简」窗口，已装本机

- 一个窗口四页：重叠的 App、自家要改的、现在谁在吃、硬盘。入口是菜单栏图标 → 面板「精简…」，或 App 菜单「精简…」。每行能直接办、能勾选批量、系统先挑一批建议；卸 App 和挪文件夹进废纸篓能撤，清缓存不能撤，窗口里写明。
- 命令同源：`litegauge slim scan|status|act|decide|restore`（都带 `--json`；`act`、`restore` 要 `--dry-run` 或 `--yes`）。
- 代码：`Sources/Slim.swift`（扫描、动作、安全边界，只用 Foundation）、`Sources/SlimUI.swift`（窗口、命令）、`Resources/slim-catalog.json`（通用分组，走热更新）。本人对每款的评语只在本机 support 目录 `slim-notes.json`，**不进本仓**（本仓公开、提交即推）。
- 验过：核心测试随三次装机构建都过；界面自检 289 项过，四页用本机真实扫描结果画出来看过；用一个自造的空壳 App 经系统启动的轻仪移进废纸篓再撤销，通过，没被系统的“App 管理”权限拦；热更新检查三项过；装机回执与源码一致。
- 途中修了一处：命令经 `~/.local/bin` 软链跑时读不到包里的数据、语言也认错，扫描直接失败。现在先回到真正的 App 路径，测试里守住。
- 23:50 又用自造的缓存、程序、应用把清缓存、退出应用、结束进程、应用开着时卸掉各真跑一遍，四种都成，测试物已收走。
- 窗口的点击没用真鼠标走过：本人正在用机、这个窗口里的按钮会真卸真清，不让自动点击去抢；界面自检和命令走的是同一段动作代码。

## 怎么接着做（精简）

- 看哪里：窗口本身，或 `litegauge slim status --tab apps|own|now|disk`；私有样板 `~/Apps/handoffs/litegauge-精简App样板-20270101.html`。
- 等本人：在窗口里逐项卸、退、清；「自家的」那页点了“排进去做”只是记下，活要在各款自己的仓里开。
- 怎么核：`litegauge slim scan` 重扫看数变没变；`chapter sop verify-build-receipt --app litegauge --artifact /Applications/LiteGauge.app --json`。
- 没做：截图、官网、README 还没写精简这一块，发版时一起补；升版、发版等本人说。

## 同一天早些时候（2027-01-01）：GitHub 上的 Core tests 恢复，机器换成 macos-26

- `.github/workflows/ci.yml` 的 `macos-14` 换成 `macos-26`（`e39ee81`），已推。GitHub 在 2026-11-02 停掉了 macOS 14，报错是 `The configuration 'macos-14-arm64-us-default' is not supported`。本仓只有这一个 workflow。
- 跑过的那次：[run 53070345834](https://github.com/zengtianli/LiteGauge/actions/runs/53070345834)，通过，470 项。本机是 472 项，差的 2 项在 `Tests/main.swift:42`，要读得到主板直流输入电压才跑，虚拟机没有。
- 型号依据：[GitHub 官方型号表](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)、[macOS 14 停用公告](https://github.com/actions/runner-images/issues/13518)。没选 `macos-15`：[2027-08-02 开始停用、11-29 下线](https://github.com/actions/runner-images/issues/15456)。没用 `macos-latest`：它会自己换系统版本。
- 只改 `ci.yml` 不会触发测试（触发路径里没有它），改完要手动跑：`gh workflow run ci.yml --ref main`。
- `actions/checkout@v4` 有一条 Node 20 弃用警告，GitHub 已强制改用 Node 24 跑，不影响结果，没动。

## 上一次记录（2026-12-25）：启动不再等域名解析

- 判断这台是 Mini 还是 Air 时，原来用的取名方式会去查 DNS，解析不通时主线程卡半分钟。改成读系统里的本机名（`41c424b`），核心测试 472 项通过。
- `ui.hidden_no_dock` 没过不是因为 DNS：自检要求激活策略必须是 `.prohibited`，机器忙时系统登记晚到会把它变回 `.accessory`（12-25 03:10 的回执记着策略 1、没有可见窗口）。两种都不进程序坞，断言改成“不是 `.regular` 且没有可见窗口”（`bd0e2fb`）。
- 公开仓从 `803476d` 起的提交都没推：推送前扫描拦下 `scripts/accept/clean_env.py` 里一行路径名（只有路径，没有凭据内容），扫描按提交逐个看，后面再改也清不掉，等本人决定放不放行。
- 面板里的「设置…」改用共享入口 `AppLifecycleUI.settingsMenuItem()`（`a4b6833`），⌘, 不再手写；动作仍经 `openSettings`，先收起面板再开窗。界面自检 240 项过，截图和视频已按新源码重拍（`c7839cf`）。
- 10:11 装机，0.8.2 (27)，回执与当前源码一致。性能已排队，等机器安静；测完再更新产品页数字：`chapter sop run --app litegauge --stage promo`。

## 上一次记录（2026-12-23）：Mini 装的是仓里当前源码

- 装的是 0.8.2 (27)，源码 `1775d08`，没升版、没发版；签名由临时签名换回 Developer ID；回执通过，在运行。核：`chapter sop verify-build-receipt --app litegauge --artifact /Applications/LiteGauge.app --json`。
- `project.yaml` 登记了 `sop.install`，以后装机跑 `chapter install --app litegauge`。
- 这个登记提交本来只打算留在本地，01:45 被 Chapter 的自动推送推到了公开仓（`push_public` 授权，`machine_work.py`）。只多了 5 行装机登记，没有凭证。在本仓提交就等于公开推送。

怎么接着做：再装跑 `chapter install --app litegauge`，装完用上面那条核回执。`push_public` 授权保留（本人 2026-12-24：“以后就自动更新了，不要问我了；推送也是”）。

## 现在怎样

- 公开版也是 0.8.2 (27)（12-16 发，GitHub Release 标为 Latest，官网同步）。GitHub 上的包、私有更新渠道的包和本机装的是同一版本号的不同构建，主程序哈希不同，下次发版升构建号后对齐。
- 性能 12-22 按 0.8.2 (27) 测过，但冷启动中位数没测成（没等到安静）。
- 供电与断电诊断（12-13 起）：`litegauge power status`。12-23 读回的结论是主供电欠压、供电链的问题，不是负载过重。
- `scripts/promise.py` 12-23 四项读数都对上。

## 没做完的

- 冷启动中位数没测成，12-25 已重新排队。
- 官网没换成 12-22 的实测数字，也没写供电电压和断电诊断。
- 空闲 CPU 目标 0.3% 一直没达到，目标没抬高。能试的是图片按实际条形像素高度去重，收益未知。
- 菜单栏 2 秒刷新一次，抓不到断电那一瞬间的电压；黑匣子只有 0.8.2 之后的记录。
- 12-07 取消归档时列的待办在 [restart-20261207.md](restart-20261207.md)。

## 怎么接着做

- 构建和自检一律 `nice -n 15` 放后台跑：`bash build.sh`，只测 `bash build.sh --test-only`；超过 2–3 分钟就查卡在哪个文件。
- 补性能：`chapter sop run --app litegauge --stage perf --retry`。
- 发版（本人说发才做）：升构建号 → `bash scripts/package-release.sh` → appship。DMG 公证上传 12-13 连续超时过，超时就换网络重交。回执样子见 `~/Apps/appship/handoffs/litegauge-0.8.2-20261216.md`。
- AI 一格出现 `?` 或 `—`：先查数据源 `litegauge sessions status --json`，不改轻仪。
