# Air ↔ Mini 直连／中转速度 · 2026-10-08

最终交付：Air／Mini均已正式安装并运行0.6.1(21)，固定两行“直／转”、路径不可用显示—，各行显示Air↔Mini现有文件同步连接的实时收发合计速率。Air原固定软件安装任务done、execution_count=1；双机运行身份、主可执行哈希、公证票据与原设置全部回读通过。证据build/link-speeds-20261008/final-air.json、final-mini.json、software-owner-final.json，正式ZIP／DMG及公证记录build/release/。本轮不涉及公开发布或官网部署。

开始 22:32，预算 45 分钟。用户明确要在轻仪显示 Air↔Mini 直连与经 VPS 中转两项速度，标明当前路径。口径为两机文件同步连接的实时收发合计 B/s，空闲读实际速率，未连接／过期显示 —，不测速下载、不改路由或同步开关。

原 Syncthing 本机只读 connections API 已提供 primary/secondary 每条连接累计字节与起始时间。复用原 2 秒采样节奏，轻仪仅访问已配置的回环接口，不访问外网、不创建新 daemon/timer 或 shell 采集。路径从真实连接判定；VPS SSH 转发回环优先于 isLocal，不能把中转误作局域网。未知/断线/计数器重置/新连接独立显示未知，不沿用上条路线的速率。

固定阶段：同源计数差值与连接校验 → 菜单栏紧凑双行速度块及详情两列 → CLI link status → 核心/离屏必要回归 → Mini 构建装机 → 原 Air 签名/装机入口与双机回读。原 Air/Mini 资源块各 56 pt 原布局保持，新增速度块单列，不扩各机资源标签。

共享 handoff/Cadence 项目仍被软件同步会话持有 project_has_writer；未修改它们，也不另外起采集服务。只消费 Syncthing 已有统计。证据位于 build/link-speeds-20261008/，保留原 CarePolicy、保护名单和开关。

用户进一步确认固定两行：直连不可用时“直 —”，中转处显示实测速度，不把中转速度冒充直连。

代码及 Mini 交付完成：0.6.1(21)，342 核心、130 生产AppKit离屏、6隐私边界检查通过。新模块进入 build.sh 两处与 capture-media.sh 编译清单；新增旧策略兼容字段 CarePolicy.linkSpeedsEnabled，菜单勾选项、详情NSSwitch、设置窗口和 link on|off 同源。CPU/内存/磁盘与两机AI仍原口径，没有新计时器、传输测试、外网采样或路由修改。原代码的 XML 读取有上限、外部实体关闭；仅允许显式127.0.0.1/::1端点、拒绝重定向与代理，不输出API密钥或设备ID。

同源纯逻辑回归覆盖直连→中转、双路径并存、独立计数器重置、首采样、断线、过期、未知传输、异常计数、重复连接、唤醒间隔、回环与IPv6分类；真实两机目前在同一LAN，只实测当前直连数据，未切用户现有线路或冒称物理外网实测。

Mini 已由原 scripts/install.sh --restart 装机并后台重启：PID57543、0.6.1(21)，原运行版已移至废纸篓。已装 link status 返回 direct fresh / 当前direct、中转inactive且速率null；两机资源/AI均ok。care-policy.json 与用户偏好域 SHA256 装前装后完全相同，预算、自动处理、保护名单和开关保持。源码冻结可执行hash c14d04ee86f820a428ebd642d27432971d0d0649930f6b953800405a34ea676c；frozen-build.json 参与源指纹再次核对无变化。此时是项目原本机ad-hoc构建，Developer ID签名与公证尚未完成。

离屏真实数据面板 installed-mini-panel.png，公开确定性素材 docs/media/panel.png 与 menubar.png 已更新并看图（同源AppKit离屏，不是桌面点击录屏）；保留旧视频，未公开推送或部署。中英文README/变更记录/CLI/help/project.yaml已同步本轮功能；未把旧 perf/lightweight.json 0.1.2 实测改称新版测量。

Air 签名受阻：同一候选及原 package-release.sh/install.sh 已送达 Air 私有目录 ~/Library/Application Support/macmini-handoff/litegauge-link-speeds-20261008/input/，封存候选SHA已核。原 package-release.sh 增加可复用已测试Mini包的环境入口 LITEGAUGE_PREBUILT_APP/LITEGAUGE_PREBUILT_SHA256/LITEGAUGE_RELEASE_OUT，防止Air重复编译；原签名、公证和Gatekeeper检查完整保留。SSH Background会话codesign返回 errSecInternalComponent，security钥匙串查询为 User interaction is not allowed，package-task.json PID37185已退出，保留原 package.log，未改钥匙串权限或访问策略。

依 [macmini 原流程](/Users/tianli/Dev/tools/cc-home/skills/macmini/SKILL.md) 创建唯一固定签名任务 20261008-2255-litegauge-link-sign（原件 mac-pair/tasks/litegauge-link-speeds-20261008-sign/）。原Air owner准入显示缺少已核验apple-release能力，未执行；已在实际执行机沿原CLI取消，不改能力闸、不改工作类型、不重发业务。用户已收到解锁Air登录钥匙串的异步请求；这是系统本人动作，不是再次请求安装授权。

23:10接续：本人确认Air已解锁；SSH Background仍被钥匙串拒绝，改由Air原生GUI域的一次性launchd任务执行同一package-release.sh，未改钥匙串权限、未重编候选。签名及App/DMG公证全部成功，App公证ID 2dff4dec-e212-4c9f-97ca-247993c75f06、DMG公证ID 54c9824a-fb11-45a9-a54d-cf953df2f1dd。LaunchOnlyOnce作业完成后已从gui域自动移除，回读显示service不存在；私有脚本/日志保留。

Mini已通过原install.sh换为正式公证0.6.1(21)，PID66387、主可执行SHA256 8c795ddd53fc1e4573ef37c54c6f1616bc7f258c9f7989f0f266178ffb476aff、CDHash 6b55500d9481539e9ed8d229b2fc743639aded72、Team B9LJH93LA4，唯一运行实例及真实直连CLI回读通过。正式包在Air私有stage/release及本机build/release，ZIP SHA256 1e354a029c9c06f44d31095eda46d67bd7a5c5085b4863fd1985ebea39d02666、DMG SHA256 757d1d63e1967fe2390859be6ec9265226117aa01a51abf7ce1b9c113c129ea7；没有公开发布。

Air交付沿Cadence software register和原固定软件owner自动任务20261008-0000-software-93fda92e8c6f6a9abe1e-air。固定候选ZIP 93fda92e…是相同签名App重新封装，主可执行与正式公证包一致。释放本会话源码claims后，原任务通过准入、调用产品install.sh --restart装机；运行PID58872。中间监督状态曾报告“执行已结束／副作用未知”，立即只读核验发现安装已完成并有真实回执，没有重装；同一任务仅接续outputs回传，最后done且execution_count=1。双机主可执行SHA/CDHash、唯一运行版、签名/staple/spctl一致；两机link/resources/sessions均ok，当前direct fresh，relay inactive/null；各自care-policy.json与偏好域装前装后SHA不变。原软件看板有缓存TTL，交付证据以实际两机CLI及动态运行身份为准。

资源观测：已装实例原生footprint约21.1MB；短窗10秒CPU约0.40%、30秒约0.37%，不能将它写成正式60秒性能验收或宣称0.3%目标通过。perf/lightweight.json仍为历史公开实测，未替换；本轮功能要求的核心、离屏与隐私检查已完成。真实当前LAN线路通过；外出/VPS物理路线未切换，离线／中转切换仅由同源逻辑夹具覆盖。
