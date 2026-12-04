# WebRTC Gateway 桌面端

<p align="center">
  <img src="assets/images/logo-banner.svg" alt="WebRTC Gateway" width="820">
</p>

<p align="center">
  <strong>简体中文</strong> · <a href="README_en.md">English</a>
</p>

把家里电脑或 NAS 上的本地服务（如 Ollama、ComfyUI、Jellyfin、群晖界面）、整个文件夹或单个文件，通过浏览器安全地分享给远程设备——**访客无需安装任何客户端或 VPN**，打开链接即可访问。

本程序是 [WebRTC-Gateway](https://github.com/BeingNoAbility/WebRTC-Gateway) 的官方桌面图形界面，发行包已内置经过校验的 **v5.0.0** 核心程序，下载解压即可使用。

## 主要功能

- **三种分享模式**：支持本地 Web 服务反代（`-target`）、静态目录只读托管（`-dir`）和单文件直传（`-file`），并内置 Ollama / ComfyUI / Jellyfin / NAS 等常用端口预设。
- **安全分享与限时链接**：支持访客访问密码、二维码一键分享，以及可限制有效期、访问路径、只读权限和并发数的临时链接，随时可一键撤销。
- **内置本地信令服务**：既可以连接你部署在公网的信令服务器，也可以在软件内直接启停本地信令服务用于局域网或本机调试。
- **完整对齐上游配置**：完整支持 WebRTC-Gateway v5.0.0 的全部 Agent 与 Signal 配置项（常用项直观展示，进阶项折叠收纳），支持与上游 `agent.yaml` / `server.yaml` 双向导入导出。
- **桌面端日常体验**：支持浅色/深色主题、自适应高分屏 DPI 缩放、中英文切换、系统托盘常驻、开机静默自启动、实时日志检索与 STUN 网络诊断。

## 三步快速上手

1. **下载运行**：前往 [Releases](https://github.com/BeingNoAbility/WebRTC-Gateway-GUI/releases) 下载对应系统的压缩包并解压启动（内置核心，无需单独下载）。
2. **准备信令连接**：
   - **已有公网信令服务器**：直接进入下一步，填写你的 `wss://...` 地址和集群密钥即可。
   - **仅做本机快速体验**：在「运行看板」点击**一键初始化本地密钥**，再打开下方**本地信令进程**开关即可。
3. **添加节点并分享**：在「穿透节点」点击**添加穿透节点**，选择要共享的本地服务或目录、设置访客密码并打开开关；待运行看板显示**已注册信令**后，点击**分享**即可复制访问链接或生成限时免密链接。

> 公网部署信令与门户的详细配置可参考[上游在线配置生成器](https://beingnoability.github.io/WebRTC-Gateway/guide/config-generator)。

## 配置存储与便携模式

- **默认存储**：配置保存在系统应用数据目录。
- **绿色便携模式**：在主程序同级目录下新建一个名为 `portable.flag` 的空文件，配置将自动保存在程序旁的 `data/` 目录中，方便 U 盘或整包拷贝。
- **导入与导出**：支持导入导出 GUI 全量 JSON 以及上游标准 `agent.yaml` / `server.yaml`。导出时会自动省略访客密码、集群密钥、TURN 密码、带账号的代理地址与自定义核心路径，避免敏感信息外泄。

## 支持平台

| 平台 | 发行包 | 运行要求 |
| --- | --- | --- |
| Windows x64 | `.zip` | Windows 10 / 11（内置 `bin/agent.exe` 与 `bin/signal.exe`） |
| Linux x64 | `.tar.gz` | GTK3 与 Ayatana AppIndicator（内置 `bin/agent` 与 `bin/signal`） |
| macOS Apple Silicon | `.zip` | macOS（`.app` 内置核心，使用临时签名） |

如需手动替换核心二进制，可在「全局设置 → 核心可执行程序管理」中指定来自 [WebRTC-Gateway v5.0.0](https://github.com/BeingNoAbility/WebRTC-Gateway/releases/tag/v5.0.0) 的兼容文件。

## 从源码构建（开发者）

需要 Flutter 3.50.1+（Dart 3.14+）；Windows 需安装 Visual Studio C++ 桌面开发工具，Linux 需 GTK3 开发包，macOS 需 Xcode。

```sh
flutter pub get
flutter analyze
flutter test -r expanded
flutter run -d windows
```

如需运行 Windows 端到端真进程测试，将官方 v5.0.0 的 `agent.exe` 和 `signal.exe` 放入仓库根目录的 `bin/` 文件夹后执行：

```sh
flutter test integration_test/app_e2e_test.dart -d windows -r expanded
flutter build windows --release
```

更多底层进程管理与安全边界细节请参阅 [架构与运行边界](docs/architecture.md) · [MIT License](LICENSE)
