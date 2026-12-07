# 2026-10-11 · 三路线界面与最低响应延迟选路

最新界面纠正：本人仅要求三种连接紧凑，不能破坏原资源区和红黄绿；延迟低绿、中黄、高红，速度也按好坏着色，“看颜色就知道状态”；要求借鉴原实现并govern推广同类产品思维。当前唯一交付入口原任务output/design-preview/index.html已换成三款：A228pt、B214pt、C204pt；原Air/Mini116pt、全部资源/AI、三路线延迟/速率保持。对照原MetricThresholds、StatusRenderer及PairLink.format复用原阈值/色板/速率精度。新增连接门槛为预览提议，不当作旧产品事实；空闲/未知灰，指标颜色与自动选路分离，不用蓝色覆盖状态。完整HTML、无客户端宿主依赖，提供原尺寸/放大、三色/ET最快/资源告警/空闲/未知与深浅色，数值全为演示。

独立页1280/736/320px通过，三色、原资源黄/红、选中不盖状态、未知/空闲、展开/选择、文字不越列检查通过；浅/深色整页已目视，compact-colors-check.json为当前证据。Lumen原成果doc-b0fe79dfcd36423dbfff更新v5并读回，题名“连接三列紧凑与状态色”。旧内嵌片段和四款预览只留缓存/版本历史，不作为当前入口。永久CLI交付规程e8d1e8f9已收口；通用“先借鉴原产品、紧凑保留语义、RAG好坏方向、未知/空闲分离、选中不盖状态、判定一源多处消费”已进入HARNESS与products，并接入app技能/五平台入口，限定提交83bed14f。两机maintain apply/check与体积检查通过，核心9996B；无阻断hook和第三方插件缓存修改。本阶段等待本人选A/B/C，未重新改/装App；下面仍为0.7.0历史交付。

用户授权显示直连 / EasyTier / VPS 的实时速度、自动选最低延迟并增强 LiteGauge 界面。候选 0.7.0(23) 已冻结，358 核心、131 离屏、41 网络与传输回归通过；亮/暗面板与菜单栏已目视。延迟明确为平滑 SSH 响应耗时，不称纯 RTT；未使用路线速度为未知，连接空闲为实测零。

整套治理补齐：用户进一步明确harness包含agent/claude md/hooks/memory。原correction-recall现在按相关状态设计动作提醒先借鉴原实现、保留红黄绿/原布局、独立HTML交付；明确govern动作提醒覆盖整套责任层。长期偏好及本会话出处合并到原Home user-preferences，topic-index可发现，harness技能与既有口头信号规程注明范围；无第二套记忆/提醒服务。限定提交764a99cd，Air/Mini原消费者、静态接线、原生hook信任与注册、真实注册命令正/邻近正常样本均通过；7组hook回归不拦工具，不读全库。详见当前state-govern-full两机检查与state-govern-result.json；App仍等待选样式。

菜单栏总宽284pt，Air/Mini原资源两组116pt保持，右侧三列显示路线延迟与收发合计速度。详情三行列出响应延迟与接收/发送，自动选路和同步实际路线分别显示。PairLink只消费原Air权威快照、本机Syncthing回环统计；原network_gate通过已认证probe连接镜像network-air.json给Mini，无新daemon、SSH进程或App定时器。词表Resources/connection-words.json与本人support同名覆盖文件同源，损坏回落。

network_gate取消25%快幅要求，选最低平滑响应耗时，连续两次候选且上次换路15秒防抖；data-forward按实测更低候选持续60秒迁移，探测缺失和一次控制漏答均不拆存活流，45秒预算保持，状态有5秒新鲜度心跳。Air旧SSH Match和转发plist的/opt/homebrew/bin/python3已失效，改用已验证的/usr/bin/python3；原入口与私有备份保留。EasyTier原端点发布也改用系统Python。

同一Mini候选由Air login_run原入口签名，App/DMG公证均Accepted，私有iCloud更新源已提交0.7.0(23)。签后主可执行SHA256 df6d1293201e13ac6611ff051bc91c5120ca521bea0f2225d0bbd7721b5033d5。没有公开发版/推送。

双机装机已完成：Mini PID13641、Air PID86882，均实际运行0.7.0(23)，签名程序逐字节相同、公证发行等级和两机私有更新源原审计通过，各自策略/偏好SHA不变。Air原固定software owner任务20261011-0000-software-20c3729ebf1453a711d0-air已done/verified，execution_count=1；只接续回执同步，没有重装。最终证据 /Users/tianli/mac-pair/tasks/litegauge-routes-20261011/output/acceptance.json 全部通过。

真实Syncthing双向各4MiB文件SHA逐字节一致；新CLI实读非零速率（一次Mini→Air样本，两个采样窗口各约2.07 / 3.05 MB/s，不作链路容量或路线优劣比较）。反向文件晚于最初7秒观测窗口到达，后来完整读回SHA，未把早期缺文件混称通过。测试样本归Library/Caches，业务目录删除沿原同步传播。真实安装版面板截图interface-live.png，亮/暗确定性离屏图interface-light/dark.png，均已看图无裁切；这是同源离屏图，不是桌面点击录屏。

cc-home六个本轮原版文件已限定提交并推原私有main：823e9538。两机连接实现SHA相同，Air原pair-direct和data-forward运行，端点发布恢复，三路线真实认证通过。Codex同范围指导/工作流两机均PASS；Air原handoff/Codex检查需沿已安装Python3.14和Homebrew PATH执行，系统Python3.9只用于本轮已验证纯标准库网络入口。LiteGauge原dirty历史保留，自己的精确补丁随任务output保存，没有夹带公开推送。

产物：build/routes-20261011/有正式App及ZIP/DMG；上述任务output有冻结源码SHA、精确本轮App补丁、离屏检查和最终证据。原工作树已有大批未提交/未跟踪历史，本轮不夹带它们提交公开仓。未扩展原生打洞、合盖/重启恢复、闲置路线带宽测速。
