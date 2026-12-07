# 直连时强制 VPS 中转实测 · 2026-10-08

最终完成（10月9日凌晨）：Air／Mini均实际运行正式公证0.6.2(22)，Mini PID94396、Air PID91456，主可执行SHA256 0f44f71b4cbd055c4ff33fc5115e911a1ec922d18f620fd4689dbdd8e49a22be逐字节一致，动态代码身份、签名、stapler与Gatekeeper均通过。原固定安装任务20261008-0000-software-0a2b8ced764aff438928-air为done、execution_count=1；没有重复安装Air。

最终实测通过：同源PairLinkSampler连续每2秒取样，真实单条中转连接两台均fresh、direct=null、relay非零；4,194,304字节新随机文件经VPS同步，SHA256 4e879f7e6c35b5c8c40751327a11274c8bb82907a3b28029e824841c94b943c3两台一致。Air取样峰值约13,968B/s、Mini约1,022,189B/s，不同时窗的收发量会不同；同源离屏真实面板中转显示116KB/s，直连显示—，截图已看图。原连接peer全量字段恢复相等，自有临时隧道退出；两台最后已装CLI均direct/fresh。证据build/relay-test-20261008/final-result.json、run-continuous.log、final-relay-panel.png；同源连续取样探针是有截止的一次性CLI，不是新后台监控或App计时器。

两台策略按本轮既有值保留：Air策略SHA与上一轮相同；Mini策略相对上一轮快照已变化，但文件mtime为10月8日23:43:33，早于本次中转测试和修复构建，故不拿旧快照覆盖用户当前设置。两个已装版的偏好域仍不存在。源码冻结复核通过；App公证ID311ca3bb-bcb0-4fec-af6f-ac9c79a67883、DMG公证ID4fb836b6-7512-43d9-952a-2b0376e64ea7，正式包保存build/release，未公开发布。

用户询问当前直连能否测试中转，已授权执行有限实测。只临时切换两机文件同步的peer字段，沿Air原macmini-away严格身份SSH别名建立一条自有一次性回环转发；未关Wi-Fi、未改系统代理／路由、未停现有后台。Air peer地址与allowedNetworks暂时限制为这条回环转发，短暂pause/resume让现有连接重新建立；全过程finally恢复原字段并结束仅本次拥有的SSH进程组。原配置与回滚记录在Air私有macmini-handoff/litegauge-relay-test-20261008/rollback.json。

第一轮中转连接建立，但早期CLI非零导致脚本提前结束；配置完整恢复。第二轮接受过渡期未知值后，4,194,304字节随机文件确实沿VPS同步、SHA256 fa3f7a02aef25320cd7362d5615b15dd5292d5ff366b3dfed29fd3d9b14ab111两台一致，Air／Mini同时currentRoute=relay、direct速率null、relay非零。原字段全量相等恢复通过，自有隧道已退出。Mini取样约99,514B/s，Air不同取样窗口约287B/s；数值不是链路最大带宽，也不要求两个非同时窗口相等。证据build/relay-test-20261008/before-fix-success.json与run.log；首次日志单独保留。

实测暴露真实解析问题：只有一条primary连接时，Syncthing v2会省略secondary字段，0.6.1把缺省数组误判不可用。原夹具总写secondary=[]，未覆盖这个真实格式。已修Sources/PairLink.swift：缺省数组视为空；字段存在但畸形／null／超过32条仍拒绝。回归覆盖单连接中转、单连接直连与异常数组，348核心、130生产离屏、6隐私边界检查通过；UI无新增行为。

修复版本0.6.2(22)，Mini构建冻结原可执行SHA256 73fa88041645d6898954758af872c17c0e23de5c0dc83ddacd987f8f6be72e5f，源码指纹在build/relay-fix-20261008/frozen-build.json。Air私有固定预构建包由原package-release.sh在GUI域一次性launchd任务com.tianli.litegauge-relay-sign-20261008签名，App／DMG公证完整通过，任务结束后GUI域标签已自动移除。原install.sh与Cadence software owner已双机更新并回读；未公开发布。

已装新版首次复测的4MB文件校验通过、两台单条中转也均fresh；短CLI查询每次重新建1秒基线且两台窗口不同时，未满足脚本“同一组都非零”的过强断言，留下short-window.json/log，未将它当作传输失败或再改App。最后改为同源连续2秒采样与各机窗口独立检验，明确验证实际传输期间的数值，完整通过。
