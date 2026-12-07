# 跨 Wi-Fi 连接修复 · 2026-10-08

开始：10:06（Asia/Shanghai）；预算：20 分钟。范围仅为用户截图中的 Mini 连接不可用及 Cadence 会话摘要过期；不扩展既有性能或发行欠项。

有限阶段：定位 SSH 路由失败 → 修复原路由 → 验证局域网／外网分支及原采集器自然恢复 → 回读已装 LiteGauge。交付在本 handoff 与 `build/away-network-20261008/`。

实际原因：`~/.ssh/config` 的局域网 `Match !exec` 使用 `perl alarm 2; exec nc`。不在同一 Wi-Fi 时 mDNS 探测超过 2 秒，命令被 SIGALRM 终止；OpenSSH 将信号退出视为配置错误，返回 255，未进入既有 VPS 反向隧道。强制别名 `macmini-away` 实际可返回 Mini 主机名，隧道可用。

修复：只在探测后增加 `|| exit 1`，由外层 shell 将信号终止转换为普通失败，`!exec` 即选用原 VPS 路由。保留 2 秒探测预算、20 秒外网连接预算、严格 Mini 主机指纹检查与现有服务、设置。原 SSH 配置备份在 `build/away-network-20261008/ssh-config.before`（私有诊断，不提交）。

10:10 已回读：`ssh -G macmini`、`mac-mini` 均退出 0，选择 `127.0.0.1:22022 / ProxyJump vps`，`ssh macmini` 返回 `TianliMac-Mini`。LiteGauge 原安装版 0.5.6 (19) 的 `resources status --json` 已为 `ok:true`、Mini `state:fresh`。

完成条件：路由回归通过，原 Cadence 自然周期刷新资源和会话，已装 LiteGauge 读到对应缓存；涉及来源部分覆盖仍按真实未知显示。

10:12 收口：原 Cadence 自然周期已刷新两种缓存，没有执行显式采样或重启。已装 LiteGauge 的资源、会话、运行实例查询均退出 0、`ok:true`；Mini 资源及会话 `state:fresh`，会话读数当时为工作 1／主会话 10（动态值），已核 10。原运行实例 pid 30050、版本 0.5.6 (19)，可执行 SHA256 `0a5c598b177b3dde79cfa383714579462e823ce494791981175d453d2e1e8781`。修复仅为机器路由配置，App 源码和包未变化，无需重新构建／安装／公证。

证据：`build/away-network-20261008/installed-readback.json`；`routing-regression.json` 与 `verify-routing.py` 用真实 OpenSSH Match 解析器复现旧超时退出 255，并验证修复后的超时回退、普通失败回退、LAN 成功保留直连、兼容别名及显式 away 跳过探测，共 6 项。另一次禁用连接复用的新连接经自动 `macmini` 路由真实返回 Mini 主机名，证明不是仅靠已有连接恢复。LAN 分支为模拟可达性测试，本次身处异网，未冒称实际家中直连验收。

策略和开关保持原状；未修改或重启通道、同步、采集器等后台服务。备份为机器私有 SSH 配置，仅留本地 build 诊断目录，不进入公开仓。首轮路由回归的 LAN 主机名断言未考虑 OpenSSH 转为小写，按 DNS 名大小写不敏感修正断言后重跑，产品配置未因此再改。
