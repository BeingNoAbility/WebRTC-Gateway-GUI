# WebRTC Gateway 桌面端

<p align="center">
  <img src="assets/images/logo-banner.svg" alt="WebRTC Gateway" width="820">
</p>

<p align="center">
  <strong>简体中文</strong> · <a href="README_en.md">English</a>
</p>

<p align="center">
  <a href="https://ko-fi.com/beingnoability"><img src="https://img.shields.io/badge/Ko--fi-Support-FF5E5B?logo=ko-fi&logoColor=white" alt="Ko-fi 赞助"></a>
  <a href="https://afdian.com/a/BeingNoAbility"><img src="https://img.shields.io/badge/Sponsor-%E7%88%B1%E5%8F%91%E7%94%B5-946CE6?logo=githubsponsors&logoColor=white" alt="爱发电赞助"></a>
</p>

把家里电脑或 NAS 上的本地服务（如 Ollama、ComfyUI、Jellyfin、群晖界面）、整个文件夹或单个文件，通过浏览器安全地分享给远程设备——**访客无需安装任何客户端或 VPN**，打开链接即可访问。

本程序是 [WebRTC-Gateway](https://github.com/BeingNoAbility/WebRTC-Gateway) 的官方桌面图形界面（当前版本 **v1.9.0**），发行包已内置经过校验的 **v5.1.1** 核心程序（兼容 **v5.0.x – v5.1.x** 系列），下载解压即可使用。

## 主要功能

- **三种分享模式**：支持本地 Web 服务反代（`-target`）、静态目录只读托管（`-dir`）和单文件直传（`-file`），并内置 Ollama / ComfyUI / Jellyfin / NAS 等常用端口预设。
- **安全分享与限时链接**：支持访客访问密码、二维码一键分享，以及可限制有效期、访问路径、只读权限和并发数的临时链接，随时可一键撤销。
- **内置本地信令服务**：既可以连接你部署在公网的信令服务器，也可以在软件内直接启停本地信令服务用于局域网或本机调试。
- **完整对齐上游 v5.1.1**：完整支持 WebRTC-Gateway v5.1.1 的全部 Agent 与 Signal 配置项（含 `log_level` / `log_format`，常用项直观展示，进阶项折叠收纳），内置基于 `-ready-file` 与 `-exit-on-stdin-eof` 的机器可读就绪探测与三端优雅停机/零孤儿回收（对手动指定的 `v5.0.x` 核心自动回退兼容）；前置校验对齐上游全部 8 大类黄金向量（含 `stun_url` / `turn_url`），支持 `agent.yaml` / `server.yaml` 双向导入导出及 Caddy / Nginx 反代模板生成。
- **可观测性与桌面端日常体验**：支持浅色/深色主题、自适应高分屏 DPI 缩放、三端窗口尺寸与位置记忆（含 Linux 托盘隐藏/重启几何持久化）、中英文切换、系统托盘常驻、跨平台单实例保护（含 Linux / macOS POSIX Unix Domain Socket 二次启动自动唤醒托盘窗口）、开机静默自启动（含 macOS LaunchAgent）、**实时上下行吞吐速率（TX/RX）与并发流趋势曲线**、重连/ICE/上游错误与信令注册拒绝原因明细、支持 `log/slog`（text/JSON）精准分级筛选与检索的全局日志（`Ctrl+F`），以及 STUN / NAT / 信令与 TURN 端点诊断。

## 界面预览

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/setup-wizard.png" alt="分角色配置向导" /><br />
      <sub><b>分角色配置向导</b>（Agent / Signal 双轨三步引导）</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/dashboard.png" alt="运行看板" /><br />
      <sub><b>运行看板</b>（实时指标监控与折叠本地信令）</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/agents.png" alt="穿透节点管理" /><br />
      <sub><b>穿透节点列表</b>（密码保护、自启动与自动退避重启）</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/share-ledger.png" alt="临时分享链接本地台账" /><br />
      <sub><b>安全分享与本地台账</b>（限时/只读/并发限制与一键撤销）</sub>
    </td>
  </tr>
</table>

## 使用前先了解两个角色

WebRTC Gateway 由两个独立程序组成，**通常分别运行在两台机器上**：

- **信令端（`signal`）**：运行在拥有公网 IP 与域名的 VPS 上，只负责提供浏览器门户与牵线握手（不转发业务流量）。
- **内网端（`agent`，本桌面端的主要用途）**：运行在家里电脑或 NAS 上，无需公网 IP，连接公网信令端后即可把本地服务或文件夹分享给远端浏览器。

## 快速上手

### 场景 A：公网穿透（绝大多数用户，运行 Agent）

1. **下载运行**：前往 [Releases](https://github.com/BeingNoAbility/WebRTC-Gateway-GUI/releases) 下载对应系统的压缩包并解压启动（已内置核心程序）。
2. **获取信令地址**：填写他人提供或你自己部署在 VPS 上的公网信令地址（`wss://...`）及集群密钥；如果还没有信令服务器，可使用[上游在线配置生成器](https://beingnoability.github.io/WebRTC-Gateway/guide/config-generator)快速生成服务端与客户端配置。
3. **添加节点并分享**：在「穿透节点」添加节点（或直接导入 `agent.yaml`），选择要共享的本地服务或目录、设置访客密码并打开开关；待运行看板显示**已注册信令**后，点击**分享**即可复制访问链接或生成限时免密链接。

### 场景 B：仅本机 2 分钟体验 / 自建信令

- 如果只是想在本机体验效果（**仅限本机 `127.0.0.1` 回环访问，无法公网穿透**），可在看板点击**仅本机回环体验**初始化测试密钥，并展开下方**本地信令服务**打开开关即可。
- 如果本机具备公网 IP/域名或反代环境，也可在「信令服务」页直接配置并管理自建信令实例。

## 配置存储、凭据安全与迁移

- **标准模式（默认，系统应用数据目录）**：
  - **Windows**：敏感凭据（集群密钥、访客密码、TURN 密码、带认证代理地址等）静态落盘时通过 **Windows DPAPI（CurrentUser 范围，schema v3）** 加密保护，绑定当前系统用户。
  - **Linux / macOS（POSIX）**：采用零字节临时文件先行 `chmod 0600`（仅属主可读写）再写入并原子重命名落盘，依赖操作系统账户与文件权限保护（不经系统密钥链加密）。
  - **损坏/未来版本只读保护（Fail-Closed）**：若配置文件损坏或 schema 版本高于当前客户端，程序将进入只读保护模式并拒绝覆盖原文件，直到你在设置页显式选择备份并重置。
- **绿色便携模式**：在主程序同级目录下新建一个名为 `portable.flag` 的空文件，配置将以**便携明文格式**保存在程序旁的 `data/` 目录中（不绑定 Windows DPAPI 以便跨机拷贝，依赖宿主目录权限；POSIX 仍应用 `0600` 文件权限）。
- **加密迁移包与导入导出**：
  - **加密迁移包（`.enc.json`）**：使用 **Argon2id（19,456 KiB / 2 iterations / parallelism 1）+ AES-256-GCM（含 AAD 绑定）** 加密完整配置与凭据，适合跨机器、跨系统安全迁移。
  - **脱敏导出（默认 JSON / 上游 `agent.yaml` / `server.yaml`）**：自动剥离访客密码、集群密钥、TURN 密码、带账号的代理地址与自定义核心路径（`custom_binary_path`）；非敏感的本地目录与证书路径会保留在常规导出中。如需包含明文凭据导出须二次确认，POSIX 上会在写入内容前先将目标文件权限设为 `0600`。

## 支持平台

| 平台 | 发行包 | 运行要求 |
| --- | --- | --- |
| Windows x64 | `.zip` | Windows 10 / 11（内置 `bin/agent.exe` 与 `bin/signal.exe`） |
| Linux x64 | `.tar.gz` | GTK3 与 Ayatana AppIndicator（内置 `bin/agent` 与 `bin/signal`） |
| macOS Apple Silicon | `.zip` | macOS（`.app` 内置核心，使用带 `Release.entitlements` 的临时签名） |

如需手动替换核心二进制，可在「全局设置 → 核心可执行程序管理」中指定来自 [WebRTC-Gateway v5.1.1](https://github.com/BeingNoAbility/WebRTC-Gateway/releases/tag/v5.1.1)（兼容 v5.0.x – v5.1.x）的官方文件。

## 从源码构建（开发者）

需要 Flutter 3.50.1+（Dart 3.14+）；Windows 需安装 Visual Studio C++ 桌面开发工具，Linux 需 GTK3 开发包，macOS 需 Xcode。

```sh
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed lib test integration_test tool
flutter analyze --no-pub --fatal-infos --fatal-warnings
dart run tool/check_repo_hygiene.dart
flutter test --no-pub -r expanded
flutter run -d windows
```

如需运行带真核心进程的全量测试、覆盖率门禁或桌面端到端集成测试，将官方 v5.1.1 的 `agent` / `signal`（Windows 为 `.exe`）放入仓库根目录的 `bin/` 文件夹后执行：

```sh
flutter test --no-pub --coverage --coverage-path=lcov.info -r expanded
dart run tool/check_coverage.dart --lcov lcov.info
flutter test --no-pub integration_test/app_e2e_test.dart -d windows -r expanded
flutter build windows --release
```

> 仓库启用了 `.git-blame-ignore-revs` 屏蔽批量格式化提交，可使用 `git config blame.ignoreRevsFile .git-blame-ignore-revs` 保留干净的 `git blame` 历史。

## 赞助与支持

如果这个项目帮到了你，欢迎点个 Star，或通过 [Ko-fi](https://ko-fi.com/beingnoability) / [爱发电 (Afdian)](https://afdian.com/a/BeingNoAbility) 赞助支持项目的持续维护与演进。

---

更多底层进程管理与安全边界细节请参阅 [架构与运行边界](docs/architecture.md) · [MIT License](LICENSE)
