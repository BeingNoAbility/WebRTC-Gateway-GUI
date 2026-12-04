# WebRTC Gateway Desktop GUI

<p align="center">
  <img src="assets/images/logo-banner.svg" alt="WebRTC Gateway" width="820">
</p>

这是安装在服务所在主机上的 Agent 桌面管理器。访客通过标准浏览器访问共享的应用、目录或文件。GUI 管理独立运行的核心进程，发行包随附已校验的 **WebRTC Gateway v5.0.0**。

## 快速开始

1. 在「穿透节点」添加节点并选择本地 HTTP 服务、目录或单个文件。
2. 填写信令 WebSocket 地址、信令准入密钥和访客密码。独立部署门户时，填写访客实际访问的门户地址。
3. 启动节点后，在运行看板确认「已注册信令」。通过「快速分享」复制公钥钉扎链接，或签发带有效期的临时链接。

临时链接可以限制路径、只读权限和并发连接数。保留链接可在「撤销先前分享」中吊销。节点若明确开启公开访问，常规链接仍允许免密访问。

「信令服务」可管理本机测试或自建实例。本机测试可用 `127.0.0.1:8888` 和开发模式，生成至少 16 字节的集群密钥并填入 Agent。外部访问需要访客设备能到达信令与门户地址。非回环部署需配置 Portal 与 Sandbox Origin，并设置集群密钥或节点密钥文件。启动前由核心的 `-check` 验证配置。 [上游配置指南](https://beingnoability.github.io/WebRTC-Gateway/guide/config-generator)

## 配置与存储

- 支持导入 GUI JSON、v5 `agent.yaml` 和 `server.yaml`。若 YAML 包含 GUI 尚未支持的字段，导入时会列出字段名称。
- 默认使用系统应用数据目录。在可执行文件旁创建 `portable.flag` 可启用便携存储，配置保存在相邻的 `data` 目录。
- 配置可导出为 JSON 或 YAML。导出省略访客、信令和 TURN 密码，以及带认证的出站代理地址和自定义核心路径。节点身份密钥与运行时状态由核心独立保存。

## 平台和构建

| 平台 | 发行包 | 环境 |
| --- | --- | --- |
| Windows x64 | ZIP | Windows 10/11，核心位于程序目录的 `bin`。 |
| Linux x64 | tar.gz | GTK3 与 Ayatana AppIndicator，核心位于程序目录的 `bin`。 |
| macOS arm64 | ZIP | 核心随 `.app` 放入 `Contents/Resources/bin`，分发包使用临时签名。 |

使用 Flutter 3.50.1 或兼容 SDK。Windows 桌面构建需要 Visual Studio 的 C++ 桌面开发工具，Linux 使用 GTK3 开发包，macOS 使用 Xcode。

~~~sh
flutter pub get
flutter analyze
flutter test -r expanded
flutter run -d windows
~~~

Windows 原生集成测试需要将官方 v5.0.0 `agent.exe` 和 `signal.exe` 放到开发仓的 `bin` 目录。

~~~sh
flutter test integration_test/app_e2e_test.dart -d windows -r expanded
flutter build windows --release
~~~

CI 使用仓库固定的 SHA-256 校验三个平台的官方归档。版本标签发布依赖 Windows 真核心集成测试及三个桌面目标构建。更换自定义核心请在「设置」选择兼容版本的官方二进制。 [核心发行版](https://github.com/BeingNoAbility/WebRTC-Gateway/releases/tag/v5.0.0)

[架构与运行边界](docs/architecture.md) · [MIT License](LICENSE)
