# 轻仪 LiteGauge · 当前交付

更新：2027-01-02 14:13（新加坡时间）

## 现状：新界面做进正式 App，本机 /Applications 已装

- 主窗口按 A 版：首页、硬盘、内存、处理器、应用五页。菜单栏图标和点开的面板照 Tally 重做。「精简」窗口、原面板、断电诊断都删了，AI 会话跳 Tally。版本号没动，还是 0.8.2 (27)，记在 CHANGELOG 的 Unreleased。
- 验过：核心测试 480 项、界面自检 203 项；装好后用辅助功能在真屏上点过：面板 → 内存页 → 首页 → 选中看看。右键菜单的写法在这台系统上单独试过能开，轻仪自己的右键没有真点过。
- 没在真机上按过会动东西的键（清掉、退出、卸载）：只在自检的假引擎里走过，包括撤销。引擎本身就是 `litegauge slim act` 那一套。
- 样板：`~/Apps/handoffs/litegauge-新界面样板.html`，源在同目录 `litegauge-新界面/样板源/`（私有）。

## 下一步

- 等本人用过再调。没有要问的。
- 对外还是旧样子：README、官网、`docs/media/` 的图和视频写的是已发布的版本，发版时一起换。截图脚本 `scripts/capture-media.sh` 已经改成新面板，`--panel-only` 能出图。
- 性能没重测：主窗口开着时约 135 MB（开过以后不会全还回去），只待在菜单栏、没点开过时约 60 MB 往下走，开面板后读到 36–38 MB。登记的上限是 30 MB，还没按新界面重量；用 `chapter sop accept --app litegauge --check lightweight`。

## 改的时候注意

- 每列行高由 `PageView.plan` 算到窗口底；内存、处理器两页的条形按整页比，硬盘、应用按组内比。
- 只待菜单栏时不喂数据给界面；`HomeWindowController.onScreen` 判断窗口看不看得见。
- 新源码文件要加进 `build.sh` 和 `scripts/capture-media.sh` 两份清单。
- 装机：`chapter install --app litegauge`（带正式证书；不带证书直接 `build.sh` 装，系统会弹后台活动提示）。

## 老的记录

- 2027-01-01 以前的整份在 [archive/current-至20270101.md](archive/current-至20270101.md)：精简窗口怎么做的、CI 换机器、供电诊断结论、没做完的性能和官网数字、发版步骤。
- 退回到没有「精简」的那版：`~/.Trash/litegauge-0.8.2-20270101-232505/LiteGauge.app`，废纸篓没倒就还在。
