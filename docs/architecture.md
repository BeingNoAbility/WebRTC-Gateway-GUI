# Desktop GUI 架构

桌面应用通过 WebRTC-Gateway **v5.1.0**（兼容 **v5.0.x – v5.1.x**）的 CLI、原子就绪文件与本机健康/指标端点管理核心。发行流程按平台校验固定 SHA-256 后随包分发 Agent 与 Signal。设置页提供官方发布入口、直连优先的 GUI 版本比对和自定义核心选择。

## 运行边界

- `ProcessSupervisor` 持有受管子进程。单节点、批量、托盘和自启动复用同一入口，且自动退避重启时按节点 ID 重新拉取最新配置。启动前由 `BinaryManager` 检查核心角色与兼容版本（按 `^v5\.1\.\d+$` 协商 `v5.1+` 守护进程契约），隔离父环境核心变量（含 `READY_FILE` / `LOG_LEVEL` / `LOG_FORMAT`），并以实际参数和环境运行 `-check`（省略 `-log-level` 以保活上游 `INFO` 级 `Startup hint` 与 `identity=pk:...` 指纹）。凭据经子进程环境传入，GUI 从日志遮盖长度 ≥ 4 字符的已知凭据，并通过 `LogLineParser` 兼容 `log/slog`（text/JSON）与 `v5.0.x` 日志分级着色与错误摘要提取。
- 对 `v5.1+` 托管长驻进程启用 `-ready-file`（位于私有 `0700` `run/` 目录、由核心原子写入 `0600` JSON，校验 `component`/`pid`/`version`/`node`/`pk_hash`/端口后继续轮询 `/healthz`，子进程退出后同步清理）与 `-exit-on-stdin-eof`（父进程保持 stdin 管道开启，停机时先关闭 stdin 触发核心 6 秒优雅排空停机）；对手动指定的 `v5.0.x` 核心自动回退至日志正则就绪与原停机逻辑。
- 运行实例持有独立的启动快照；运行中的节点支持只读查看配置与复制密钥，停止涵盖待启动进程及分享命令，网络重连由核心处理。
- Agent 由核心在回环接口分配指标端口，GUI 据此轮询 `/healthz` 与 `/metrics`（支持带标签 Prometheus 样本解析与单遍反转义），绘制近 40 次采样的实时上下行吞吐速率（TX/RX）与并发流趋势（`v5.0.x` 自动降级），并展示累计收发、信令重连、ICE 失败、上游错误及 Signal 注册拒绝原因明细。Signal 在启用 `-metrics-addr` 时优先通过回环指标监听器的 `/healthz` 进行就绪探测（规避 LAN `-tls-auto` 自签名证书探测超时）。
- 表单校验（`GatewayValidators`）与上游 v5.1.0 黄金向量对齐：包含 Node ID 规则、原始 authority 切片校验的纯 Origin `-portal-url` 与 `-proxy`、密钥卫生规则（信令与 Agent `signal_secret` ≥ 16 字节）、RFC 7064 STUN / RFC 7065 TURN 校验、已知 `%XX` 解码的能力路径校验、尾路径分隔符校验、`http://` 禁 `-sni`/`-insecure-target`、Signal 匿名与密钥互斥、以及监听地址端口冲突检测。
- 默认身份和状态位于按节点内部 ID 区分的目录；删除节点时可按需一并清理托管 Ed25519 密钥与吊销状态目录。POSIX 平台（Linux / macOS）在原子落盘配置文件前自动设置 `0600` 权限，并通过 `SingleInstanceService` 互斥文件锁防止双开抢占配置与端口；macOS 使用 `LaunchAgents` plist 支持 `--minimized` 静默自启，并配合 `AppDelegate` 支持 Dock 图标重开窗口。
- 能力链接通过核心 `-mint-link` 签发、通过 `-revoke-cap` 吊销。GUI 仅以只读方式解析核心维护的 `<state_file>` 同步外部已吊销状态，使用核心公开的指纹显示公钥钉扎地址，并提供全量搜索/筛选/清理的本地台账。
- 本机 Signal 默认监听回环接口并启用 `-dev`。非回环部署需配置 Portal 与 Sandbox Origin（支持三档隔离：双独立域名、同站子域、固定单 Host），并提供与上游对齐的 Caddy v2 / Nginx 反代配置模板。

## 当前限制

- 配套 `v5.1+` 核心时，三端均通过 `-exit-on-stdin-eof` 实现优雅排空停机与 GUI 异常崩溃后的零孤儿进程自动回收（Windows 同时叠加 `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE` Win32 Job Object 双重兜底）；仅在使用用户手动指定的旧版 `v5.0.x` 核心时，Linux / macOS 仍依赖正常退出路径，Windows 依赖强杀退出。
- 本地配置含运行凭据。系统应用数据目录是默认存储位置（POSIX 上文件权限 `0600`），便携目录依赖宿主文件权限。
- NAT 分类取决于远端 STUN 对探测扩展的支持。实际连通性取决于浏览器 ICE，调整 STUN 无法保证对称型 NAT 环境可直连。
- v5 尚无可读取已签发能力令牌清单的 CLI；GUI 在本地配置中记录由本机签发的临时链接台账（导出配置时自动剔除），打开分享弹窗时只读比对 `<state_file>` 同步撤销状态，也支持手动粘贴任意历史链接撤销。
