# Desktop GUI 架构与工程边界

桌面应用（**v1.9.0**）通过 WebRTC-Gateway **v5.1.1**（兼容 **v5.0.x – v5.1.x**）的 CLI、原子就绪文件与本机健康/指标端点管理核心。发行流程按平台校验固定 SHA-256 后随包分发 Agent 与 Signal（macOS `.app` 使用 `--entitlements macos/Runner/Release.entitlements` 临时签名）。设置页提供官方发布入口、直连优先的 GUI 版本比对和自定义核心选择。

## 代码模块结构

- `lib/models/`：数据模型与上游 YAML/JSON 序列化（`agent_profile.dart`、`signal_profile.dart`、`app_settings.dart`、`runtime_state.dart`、`issued_share_record.dart`、`metrics_data.dart`）。
- `lib/core/`：纯逻辑与无状态工具（`validators.dart` + `validators_network.dart` Dart `part`、`secret_utils.dart`、`log_line_parser.dart`、`proxy_templates.dart`、`i18n.dart`、`ui_scale.dart`、`format_utils.dart`）。
- `lib/services/`：核心进程、存储、加密与系统集成层：
  - `process_supervisor.dart`（主库）+ `process_supervisor_helpers.dart` / `process_supervisor_lifecycle.dart`（Dart `part`，严格保持 `_sessions`、`_restartTimers`、`_redactor` 等并发与安全字段库私有）。
  - `config_repository.dart`（主库）+ `config_repository_secrets.dart` / `config_repository_transfer.dart`（Dart `part`，严格保持 `_protector`、`_canWrite`、`_activeSave` 库私有）。
  - `config_crypto_service.dart`（`.enc.json` Argon2id + AES-256-GCM 加密迁移包）、`secret_protector.dart`（Windows DPAPI `crypt32.dll` FFI 保护器）、`binary_manager.dart`、`gateway_share_service.dart`、`diagnostic_service.dart`（+ `diagnostic_stun_codec.dart` Dart `part` STUN 编解码）、`metrics_service.dart`、`single_instance_service.dart`、`autostart_service.dart`、`desktop_service.dart`、`update_service.dart`。
- `lib/state/`：`app_state.dart` 统一桥接服务层与 UI 状态、日志节点选择兜底与待重启状态查询。
- `lib/ui/`：模块化桌面界面，按功能域拆分为子组件（`main_window.dart` + `desktop_sidebar.dart`、`agents/`（含 `agent_edit_validator.dart` 独立表单校验模块）、`signal/`、`wizard/`、`share/`、`settings/`、`dashboard/`、`diagnostics/`、`logs/`、`common/`）；全仓文件选择调用统一收敛至 `lib/ui/common/safe_file_picker.dart`（`SafeFilePicker`），配合 `lib/main.dart` 在 macOS 启动时执行的 `FilePicker.skipEntitlementsChecks()` 防止临时签名崩溃及 Linux 缺少桌面门户崩溃。
- `tool/`：零三方依赖的工程门禁脚本（`tool/check_repo_hygiene.dart` 与 `tool/check_coverage.dart`）。

## 运行与安全边界

- **进程监管与退避守卫**：`ProcessSupervisor` 持有受管子进程，单节点、批量、托盘和自启动复用同一入口。`hasActiveProcesses` 同时覆盖活动子进程与待执行的退避重启定时器（`_restartTimers`），并通过 `hasPendingRestart(id)` 暴露给状态层与 UI；`stopAgent(id)` / `stopAllAgents()` 统一取消退避定时器并将等待重启节点置为 `stopped`；自动退避重启按节点 ID 通过 `resolveLatestProfile` 拉取最新配置，若节点已被删除（返回 `null`）则立即中止重启，杜绝幽灵复活。
- **核心启动契约与日志脱敏**：启动前由 `BinaryManager` 检查核心角色与兼容版本（按 `^v5\.1\.\d+$` 协商 `v5.1+` 守护进程契约），隔离父环境核心变量（含 `READY_FILE` / `LOG_LEVEL` / `LOG_FORMAT`），并以实际参数和环境运行 `-check`（省略 `-log-level` 以保活上游 `INFO` 级 `Startup hint` 与 `identity=pk:...` 指纹）。凭据经子进程环境传入，GUI 从日志遮盖长度 ≥ 4 字符的已知凭据（含 URL 编码变体），并通过 `LogLineParser` 兼容 `log/slog`（text/JSON）与 `v5.0.x` 日志分级着色与错误摘要提取。
- **就绪探测与优雅停机**：对 `v5.1+` 托管长驻进程启用 `-ready-file`（位于私有 `0700` `run/` 目录、由核心原子写入 `0600` JSON，校验 `component`/`pid`/`version`/`node`/`pk_hash`/端口后继续轮询 `/healthz`，子进程退出后同步清理）与 `-exit-on-stdin-eof`（父进程保持 stdin 管道开启，停机时先关闭 stdin 触发核心 6 秒优雅排空停机）；对手动指定的 `v5.0.x` 核心自动回退至日志正则就绪与原停机逻辑。
- **配置持久化与凭据分级**：
  - **Windows 标准模式**：通过 `WindowsDpapiProtector`（`CryptProtectData` / `CryptUnprotectData`，CurrentUser 范围，schema v3）加密保护本地静态凭据。
  - **POSIX 标准模式（Linux / macOS）**：无系统密钥链加密，写盘采用「先建 0 字节临时文件 → `chmod 0600` → 写内容 → 原子 `rename`」消除权限竞态窗口（TOCTOU）。
  - **便携模式（`portable.flag`）**：写入相邻 `data/` 目录并有意以便携明文落盘（不绑定 Windows DPAPI 以便跨机拷贝，依赖宿主目录权限；POSIX 仍保持 `0600`）。
  - **加密迁移包（`.enc.json`）**：使用 **Argon2id（19,456 KiB / 2 iterations / parallelism 1）+ AES-256-GCM（带 AAD 绑定）**，支持安全跨机、跨操作系统迁移完整配置与凭据。
  - **导出边界**：默认 JSON / 上游 `agent.yaml` / `server.yaml` 导出自动剥离访客密码、集群密钥、TURN 密码、带账号的代理地址与自定义核心路径（`custom_binary_path`），保留非敏感目录/证书路径；显式选择明文含密导出时，POSIX 同样在写入内容前施加 `0600` 权限。
  - **损坏/未知版本 Fail-Closed**：`ConfigRepository.init()` 遇到 JSON 损坏或未来 schema 版本时统一置 `_canWrite = false` 进入只读保护，不在启动时反复复制 `.unreadable-*` 文件，仅在用户于设置页显式调用 `resetUnreadableConfig()` 或成功导入合法配置（`importFromFile()`）时备份原文件并恢复写入。
- **单实例锁、POSIX UDS 托盘唤醒与窗口几何持久化**：`lib/main.dart` 先调用 `ConfigRepository.resolveDataDir()` 与 `SingleInstanceService.acquire(...)`，锁定成功后才执行 `configRepo.init()`。POSIX 单实例锁以 `FileMode.append` 打开后立即获取排他锁（`FileLock.exclusive`）再截断写入 PID，退出时解锁关闭句柄但**不删除锁文件 inode**，消除跨进程锁竞态；主实例同时在私有 `0700` 目录监听 `0600` POSIX Unix Domain Socket（三段 `<= 96B` `sun_path` 安全回落：`dataDir/run/ipc.sock` → `systemTemp/wgg_<hash12>/w.sock` → `/tmp/wgg_<hash12>/w.sock`，清理旧项不跟随符号链接），二次启动拿锁失败时向该 UDS 发送 `WAKE\n` 并等待 `OK\n` 确认，主实例经 `_pendingWake` 缓冲与 `onWakeRequested` 回调触发 `DesktopService.showFromTray()`（依次执行 `isMinimized -> restore -> show -> focus`）实现跨平台托盘唤醒。窗口几何持久化由 `DesktopService` 监听 `onWindowResize`/`onWindowMove`/`onWindowResized`/`onWindowMoved`（500ms 防抖），并在 `hideToTray()` 与退出清理前强制抓取窗口 Bounds；初始化阶段经带 5s 超时兜底的 `Completer` 等待 `waitUntilReadyToShow` 完成后再注册监听，**仅在 Linux 存在已存位置且非静默启动时于 `show()` 后补调 `setBounds`** 以兼容 GTK/X11 窗口管理器。三端原生入口（`windows/runner/flutter_window.cpp`、`linux/runner/my_application.cc`、`macos/Runner/MainFlutterWindow.swift` 的 `hiddenWindowAtLaunch()`）均原生识别 `--minimized` 静默启动；`macos/Runner/AppDelegate.swift` 通过 `mainFlutterWindow?.makeKeyAndOrderFront` 处理 Dock 重开，并在 `applicationShouldTerminate` 中经 `MethodChannel` 触发 Flutter 侧 `shutdownAndExit()` 落盘并清理核心子进程。
- **指标观测与表单校验**：Agent 由核心在回环接口分配指标端口，GUI 轮询 `/healthz` 与 `/metrics` 绘制近 40 次采样的实时 TX/RX 吞吐与并发流趋势。表单校验（`GatewayValidators`、`validators_network.dart` 与 `agent_edit_validator.dart`）与上游 v5.1.1 全部 8 大类黄金向量（`test/fixtures/config_validation_vectors.json`，含 `stun_url` 与扩充 `turn_url`）保持一致；`SignalServerConfig.toYamlString` 在 `dev: true` 模式下省略 `portal_origin` / `sandbox_origin` / `allow_same_site_sandbox`（与真实 `v5.1.1` `signal -check` 对齐），CLI 参数构造坚持 Fail-Closed，折叠进阶区通过 `maintainState: true` 与自动展开拦截冲突草稿。
- **能力链接与本地信令**：能力链接通过核心 `-mint-link` 签发、`-revoke-cap` 吊销，GUI 只读解析核心 `<state_file>` 同步外部吊销状态并维护本地台账。本机 Signal 默认监听回环接口并启用 `-dev`，提供与上游对齐的 Caddy v2 / Nginx（`listen 443 ssl; http2 on;`）反代模板。

## 工程质量门禁与 CI 供应链

- **代码格式与历史保洁**：`analysis_options.yaml` 配置 `formatter.page_width: 100`（Dart 3.14 tall-style），CI 强制运行 `dart format --output=none --set-exit-if-changed lib test integration_test tool`；仓库根目录 `.git-blame-ignore-revs` 记录全仓批量格式化提交 SHA。
- **静态分析与架构不变量**：`analysis_options.yaml` 启用 54 条官方零弃用 Dart/Flutter 严格规则（含 `avoid_catching_errors: true`），CI 强制执行 `flutter analyze --no-pub --fatal-infos --fatal-warnings`；`test/architecture_invariants_test.dart` 固化版本对齐、上游 SHA-256 清单、GitHub Actions 40 位 SHA 固定、`.git-blame-ignore-revs` 合法性、i18n 键对称、黄金向量一致性（8 大类含 `stun_url`）、macOS `Release.entitlements` + `FilePicker` 封装边界、启动锁顺序及原生 `--minimized`/生命周期不变量。
- **零棘轮文件卫生门禁（`tool/check_repo_hygiene.dart`）**：硬上限 `lib/** <= 800L`、`test/** & integration_test/** <= 1,200L`、`tool/** <= 400L`（CI 硬模式 0 违规拦截），并对文件软上限与超长函数发出告警。
- **零棘轮覆盖率门禁（`tool/check_coverage.dart`）**：Linux CI 携带真 `v5.1.1` 核心运行全量单测并校验目录底线（`lib/models/ >= 90%`、`lib/core/ >= 85%`、`lib/services/ >= 78%`、`lib/state/ >= 80%`、`lib/ui/ >= 65%`、`overall >= 75%`）与 **0 隐身文件**（防止新建未覆盖文件逃逸 LCOV）。
- **供应链与跨平台真机验证**：`.github/workflows/build-and-release.yml` 全量三方 Action 均固定 40 位 SHA、具备 `preflight`（发版 tag 与 `pubspec.yaml` 版本一致性校验 + 纯文档变更跳过）与常驻 `gate` 汇聚作业；Linux CI 经 `xvfb-run -a -s "-screen 0 1440x900x24"` 运行桌面实机 E2E，Windows CI 强制校验 `WindowsDpapiProtector` 实机 `crypt32.dll` 测试未被跳过并执行 Windows 桌面 E2E。

## 当前限制

- 配套 `v5.1+` 核心时，三端均通过 `-exit-on-stdin-eof` 实现优雅排空停机与 GUI 异常崩溃后的零孤儿进程自动回收（Windows 同时叠加 `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE` Win32 Job Object 双重兜底）；仅在使用用户手动指定的旧版 `v5.0.x` 核心时，Linux / macOS 仍依赖正常退出路径，Windows 依赖强杀退出。
- 本地静态凭据仅在 Windows 标准模式下经 DPAPI 加密；Linux / macOS 标准模式依赖 `0600` 属主文件权限，便携模式（`portable.flag`）为兼容跨机拷贝采用明文存储并依赖宿主目录权限。跨机安全迁移请使用 `.enc.json` 加密迁移包。
- NAT 分类取决于远端 STUN 对探测扩展的支持。实际连通性取决于浏览器 ICE，调整 STUN 无法保证对称型 NAT 环境可直连。
- v5 尚无可读取已签发能力令牌清单的 CLI；GUI 在本地配置中记录由本机签发的临时链接台账（导出配置时自动剔除），打开分享弹窗时只读比对 `<state_file>` 同步撤销状态，也支持手动粘贴任意历史链接撤销。
