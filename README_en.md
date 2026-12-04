# WebRTC Gateway Desktop GUI

<p align="center">
  <img src="assets/images/logo-banner.svg" alt="WebRTC Gateway" width="820">
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong>
</p>

Share local web services (such as Ollama, ComfyUI, Jellyfin, or a home NAS), folders, or single files from your computer directly to remote browsers over WebRTC—**no client app or VPN required for visitors**.

This is the official desktop manager for [WebRTC-Gateway](https://github.com/BeingNoAbility/WebRTC-Gateway). Release packages bundle verified **v5.0.0** core binaries so you can unzip and run immediately.

## Highlights

- **Three Sharing Modes**: Reverse-proxy local HTTP/HTTPS services (`-target`), serve read-only directories (`-dir`), or share single files (`-file`), complete with quick presets for common local apps.
- **Safe & Scoped Sharing**: Protect nodes with visitor passwords, share via QR codes, or mint temporary capability links with expiration, path scope, read-only restrictions, and connection limits—and revoke them at any time.
- **Built-in Local Signaling**: Connect to your public signaling server, or run a local signaling server right inside the app for quick LAN/loopback testing.
- **Full Upstream v5.0.0 Alignment**: Supports every Agent and Signal option from WebRTC-Gateway v5.0.0—common fields up front, advanced options tucked cleanly into collapsible panels—with full import/export for upstream `agent.yaml` and `server.yaml`.
- **Desktop Polish**: Light & Dark themes, native adaptive DPI scaling, Chinese/English UI toggle, system tray background mode, silent launch on boot, live log filtering, and STUN/NAT diagnostics.

## Quick Start

1. **Download & Launch**: Grab the archive for your OS from [Releases](https://github.com/BeingNoAbility/WebRTC-Gateway-GUI/releases), unzip, and run—core binaries are already included.
2. **Set Up Signaling**:
   - **Using your own public server**: Proceed to step 3 and enter your `wss://...` signaling URL and cluster secret.
   - **Trying locally**: Click **Init Local Cluster Secret** on the Dashboard and toggle on **Local signaling process**.
3. **Add a Node & Share**: Open **Agents**, click **Add Agent**, pick a local service or folder, set a visitor password, and toggle it on. Once the Dashboard shows **Registered with signaling**, click **Share** to copy the access URL or mint a temporary link.

> For public server deployments, see the [Upstream Configuration Generator](https://beingnoability.github.io/WebRTC-Gateway/guide/config-generator).

## Storage & Portable Mode

- **Standard Mode (default)**: Settings are stored in your OS application data folder.
- **Portable Mode**: Create an empty `portable.flag` file next to the executable to store all configuration in an adjacent `data/` directory.
- **Import & Export**: Supports GUI JSON bundles as well as upstream `agent.yaml` and `server.yaml`. Exports automatically strip visitor passwords, cluster secrets, TURN passwords, authenticated proxy URLs, and custom binary paths.

## Supported Platforms

| Platform | Archive | Notes |
| --- | --- | --- |
| Windows x64 | `.zip` | Windows 10 / 11 (bundles `bin/agent.exe` & `bin/signal.exe`) |
| Linux x64 | `.tar.gz` | Requires GTK3 & Ayatana AppIndicator (bundles `bin/agent` & `bin/signal`) |
| macOS Apple Silicon | `.zip` | Ad-hoc signed `.app` bundling core binaries in `Contents/Resources/bin` |

To use custom core binaries, select compatible binaries from [WebRTC-Gateway v5.0.0](https://github.com/BeingNoAbility/WebRTC-Gateway/releases/tag/v5.0.0) in **Settings → Core Binary Management**.

## Building from Source

Requires Flutter 3.50.1+ (Dart 3.14+), plus Visual Studio C++ Desktop tools on Windows, GTK3 dev packages on Linux, or Xcode on macOS.

```sh
flutter pub get
flutter analyze
flutter test -r expanded
flutter run -d windows
```

To run the Windows end-to-end integration tests with real core processes, place the official v5.0.0 `agent.exe` and `signal.exe` inside `bin/` and run:

```sh
flutter test integration_test/app_e2e_test.dart -d windows -r expanded
flutter build windows --release
```

See [Architecture & Runtime Boundaries](docs/architecture.md) for technical internals · [MIT License](LICENSE)
