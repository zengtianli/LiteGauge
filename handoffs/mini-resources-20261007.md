# Mini 资源检测

本轮范围：LiteGauge 详情面板和同源 CLI 对照本机／Mini 的 CPU、内存压力、交换和磁盘；原 Cadence 采集周期在同次 SSH 内调用 Mini 现有 LiteGauge CLI。菜单栏 56 pt、用户策略与原队列保持。完成谓词：核心／原生离屏验收、本机装机回读、Mini 实读及正式后台自然周期消费通过。

原版实现：Sources/MiniResources.swift；Cadence 原 engine/automation_observation.py。构建与证据暂存 build/mini-resources。Cadence 原 build 路径由另一主会话负责，本轮使用独立构建快照，不覆盖其产物。mac-pair 项目当前有 Mini 的合法 writer，本轮未获该项目写入准入，产品原目录先保存任务说明，待原 writer 释放后归档到 mac-pair/tasks/litegauge-mini。

结果：LiteGauge 0.5.6 (19) 已安装并后台重启，唯一实例 PID 30573；核心 299 项、原生离屏 113 项通过，浅深色实际图已看过。本机安装候选与安装版可执行 SHA256 均为 0a5c598b177b3dde79cfa383714579462e823ce494791981175d453d2e1e8781。策略与历史前后相同，旧 0.5.5 (18) 沿原安装器进废纸篓。公证 Accepted（01b22a3f-4bb4-46ad-918f-28ef0c8a9ece）、安装版装订验证及 Gatekeeper accepted / Notarized Developer ID 通过。

Cadence 原版两个文件已修改并同步到独立构建快照，快照与原 Sources/engine/scripts 内容哈希逐项一致；原 build 目录未写。构建的 10 组共 352 项测试通过，原生 87 项自检通过，冻结生命周期与版本闸通过。首次快照组装因 perf 目录缺失退出，补齐临时产物目录后接续组装，没有重跑已通过测试。现有 Cadence 1.4.0 (32) 安装入口替换了同版本采样引擎，collector healthy，原暂停／偏好与业务任务不改，旧包沿原安装器进废纸篓。

正式冻结 CLI `sources collect` 实读 Mini 的 CPU、内存压力与 APFS 容量，并保存 `_reference`（原来源配置）以防变更 SSH／配置后沿用旧读数。Mini 分项 healthy；全量退出 1 来自其他 owner 的既有未知来源，不归本轮。本机已装 `litegauge resources status --json` 退出 0、mini.state=fresh；当前来源节奏 300 秒、有效期 900 秒。Mini 保留原已装 0.1.2 CLI，实读完成，不需要为提供采样重新构建 Mini App。新 CLI 与面板只读原缓存，不另建采集器或定时器；执行前的新鲜资源检查与写入准入仍由原 handoff 调度负责。

实际证据：build/mini-resources/{acceptance.json,ui-test.log,installed-resources-final.json,running.json,collector.json,policy-before.json,policy-after.json,notarization.json,gatekeeper.log,cadence-install.json,natural-cycle.json}；本轮浅深色图在 ui-final/native-ui-mini-resources*.png，静态公开素材为 docs/media/panel.png（虚构示例值）。正式原 collector 在没有再手工采样的情况下于 22:17:18 产生新的 Mini 原生读数，与前次间隔 312.018 秒；_reference 和全部资源字段保留。自然周期消费通过，不把一次周期称为长时间稳定性。Cadence 两个原版文件已本地提交 cd4a5b0，未推送；LiteGauge 原工作树有此前多轮未提交依赖，本轮保留现场，没有把其他人的修改混进提交。没有发 GitHub Release 或部署官网。

唯一待归档项：mac-pair/tasks/litegauge-mini 当前仍受 Mini 两个合法项目 writer 阻挡，本轮未改锁／owner或写入该目录。功能交付已完成，记录暂存在上述原产品交接和证据目录；等待其释放后按原 claims 准入归档。
