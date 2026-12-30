# WebRTC Gateway Desktop GUI

<p align="center">
  <img src="assets/images/logo-banner.svg" alt="WebRTC Gateway" width="820">
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong>
</p>

<p align="center">
  <a href="https://ko-fi.com/beingnoability"><img src="https://img.shields.io/badge/Ko--fi-Support-FF5E5B?logo=ko-fi&logoColor=white" alt="Support on Ko-fi"></a>
  <a href="https://afdian.com/a/BeingNoAbility"><img src="https://img.shields.io/badge/Sponsor-Afdian-946CE6?logo=githubsponsors&logoColor=white" alt="Sponsor on Afdian"></a>
</p>

Share local web services (such as Ollama, ComfyUI, Jellyfin, or a home NAS), folders, or single files from your computer directly to remote browsers over WebRTC—**no client app or VPN required for visitors**.

This is the official desktop manager (**v1.9.0**) for [WebRTC-Gateway](https://github.com/BeingNoAbility/WebRTC-Gateway). Release packages bundle verified **v5.1.1** core binaries (compatible with **v5.0.x – v5.1.x**) so you can unzip and run immediately.

## Highlights

- **Three Sharing Modes**: Reverse-proxy local HTTP/HTTPS services (`-target`), serve read-only directories (`-dir`), or share single files (`-file`), complete with quick presets for common local apps.
- **Safe & Scoped Sharing**: Protect nodes with visitor passwords, share via QR codes, or mint temporary capability links with expiration, path scope, read-only restrictions, and connection limits—and revoke them at any time.
- **Built-in Local Signaling**: Connect to your public signaling server, or run a local signaling server right inside the app for quick LAN/loopback testing.
- **Full Upstream v5.1.1 Alignment**: Supports every Agent and Signal option from WebRTC-Gateway v5.1.1 (including `log_level` / `log_format`, with common fields up front and advanced options cleanly tucked into collapsible panels), machine-readable `-ready-file` startup handshakes, and `-exit-on-stdin-eof` graceful shutdown / zero-orphan process lifecycle across all three OSes (automatically falling back on `v5.0.x` custom cores). Includes upfront validation aligned with all 8 upstream golden vector categories (including `stun_url` / `turn_url`), `agent.yaml` / `server.yaml` import/export, and Caddy / Nginx reverse-proxy templates.
- **Observability & Desktop Polish**: Light & Dark themes, native adaptive DPI scaling, cross-platform window geometry persistence (including Linux bounds restoration across tray hides and restarts), Chinese/English UI toggle, system tray background mode, cross-platform single-instance guard (with POSIX Unix Domain Socket wake-from-tray on Linux/macOS), silent launch on boot (including macOS LaunchAgent), **realtime TX/RX throughput & stream activity sparklines**, reconnect/ICE/upstream-error & signal rejection reason diagnostics, `log/slog` (text/JSON) level-aware log search & export (`Ctrl+F`), and STUN / NAT / Signal & TURN endpoint diagnostics.

## Screenshots

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/setup-wizard.png" alt="Role-Split Setup Wizard" /><br />
      <sub><b>Setup Wizard</b> (Agent / Signal 3-step guided setup)</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/dashboard.png" alt="Dashboard" /><br />
      <sub><b>Dashboard</b> (live metrics &amp; collapsible local signaling)</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/agents.png" alt="Agent Nodes" /><br />
      <sub><b>Agent Nodes</b> (password protection, auto-start &amp; backoff restart)</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/share-ledger.png" alt="Local Share Ledger" /><br />
      <sub><b>Scoped Sharing &amp; Local Ledger</b> (TTL, read-only &amp; 1-click revoke)</sub>
    </td>
  </tr>
</table>

## How the Two Roles Work

WebRTC Gateway consists of two separate programs that **normally run on two different machines**:

- **Signaling Server (`signal`)**: Runs on a VPS with a public IP and domain to serve the web portal and coordinate WebRTC handshakes (it does not relay traffic).
- **Agent (`agent`, the primary use of this desktop app)**: Runs on your home PC or NAS with no public IP required, connecting to a public signaling server to share local services or files to remote browsers.

## Quick Start

### Option A: Remote Access (Most Users — Run Agent)

1. **Download & Launch**: Grab the archive for your OS from [Releases](https://github.com/BeingNoAbility/WebRTC-Gateway-GUI/releases), unzip, and run—core binaries are already included.
2. **Connect to a Signaling Server**: Enter a publicly reachable `wss://...` signaling URL and cluster secret (provided by someone else or self-hosted on your own VPS). Don't have one yet? Use the [Upstream Configuration Generator](https://beingnoability.github.io/WebRTC-Gateway/guide/config-generator) to generate server and agent configs.
3. **Add a Node & Share**: Open **Agents**, add a node (or import `agent.yaml`), pick your local service or folder, set a visitor password, and toggle it on. Once the Dashboard shows **Registered with signaling**, click **Share** to copy the access URL or mint a temporary link.

### Option B: Local Loopback Demo / Self-Hosted Signal

- To try the workflow on a single machine (**loopback `127.0.0.1` only—not for public internet access**), click **Local Loopback Demo Only** on the Dashboard to initialize a test secret and expand **Local Signaling Server** to toggle it on.
- If this machine has a public IP/domain or reverse proxy, you can also configure and manage a self-hosted signaling instance directly from the **Signal Server** tab.

## Storage, Secret Boundaries & Migration

- **Standard Mode (default, OS app data directory)**:
  - **Windows**: Sensitive credentials (cluster secrets, visitor passwords, TURN passwords, authenticated proxy URLs, etc.) are encrypted at rest via **Windows DPAPI (CurrentUser scope, schema v3)** bound to the active Windows user profile.
  - **Linux / macOS (POSIX)**: Config files are written atomically by creating a 0-byte temp file, applying `chmod 0600` (owner read/write only) before writing content, and atomically renaming into place; relies on OS account/filesystem permissions rather than an OS keychain.
  - **Fail-Closed Read-Only Guard**: If `webrtc_gateway_config.json` is corrupted or has a newer unsupported schema version, the app enters read-only protection mode without overwriting the file or spamming backups until you explicitly choose to back up and reset in Settings.
- **Portable Mode**: Create an empty `portable.flag` file next to the executable to store configuration in an adjacent `data/` directory in **portable plaintext** (intentionally omitting Windows DPAPI user binding for cross-machine portability; relies on host directory permissions while keeping POSIX `0600` permissions).
- **Encrypted Migration Bundles & Import/Export**:
  - **Encrypted Migration Bundle (`.enc.json`)**: Protects full configurations and credentials with **Argon2id (`19,456 KiB` / `2` iterations / parallelism `1`) + AES-256-GCM (with AAD binding)** for safe cross-machine and cross-OS migration.
  - **Sanitized Export (default JSON / upstream `agent.yaml` & `server.yaml`)**: Automatically strips visitor passwords, cluster secrets, TURN passwords, authenticated proxy URLs, and the custom core binary path (`custom_binary_path`), while keeping non-sensitive local directories and TLS certificate paths. Optional plaintext exports with secrets require explicit confirmation and apply POSIX `0600` permissions before writing contents.

## Supported Platforms

| Platform | Archive | Notes |
| --- | --- | --- |
| Windows x64 | `.zip` | Windows 10 / 11 (bundles `bin/agent.exe` & `bin/signal.exe`) |
| Linux x64 | `.tar.gz` | Requires GTK3 & Ayatana AppIndicator (bundles `bin/agent` & `bin/signal`) |
| macOS Apple Silicon | `.zip` | Ad-hoc signed `.app` (with `Release.entitlements`) bundling core binaries in `Contents/Resources/bin` |

To use custom core binaries, select compatible v5.0.x – v5.1.x binaries from [WebRTC-Gateway v5.1.1](https://github.com/BeingNoAbility/WebRTC-Gateway/releases/tag/v5.1.1) in **Settings → Core Binary Management**.

## Building from Source

Requires Flutter 3.50.1+ (Dart 3.14+), plus Visual Studio C++ Desktop tools on Windows, GTK3 dev packages on Linux, or Xcode on macOS.

```sh
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed lib test integration_test tool
flutter analyze --no-pub --fatal-infos --fatal-warnings
dart run tool/check_repo_hygiene.dart
flutter test --no-pub -r expanded
flutter run -d windows
```

To run the full test suite with coverage gates or desktop end-to-end integration tests using real core processes, place the official v5.1.1 `agent` and `signal` binaries (`.exe` on Windows) inside `bin/` and run:

```sh
flutter test --no-pub --coverage --coverage-path=lcov.info -r expanded
dart run tool/check_coverage.dart --lcov lcov.info
flutter test --no-pub integration_test/app_e2e_test.dart -d windows -r expanded
flutter build windows --release
```

> This repository maintains `.git-blame-ignore-revs` to hide the bulk formatting commit; run `git config blame.ignoreRevsFile .git-blame-ignore-revs` for clean `git blame` history.

## Sponsor

If you find this project helpful, feel free to star the repo or support ongoing maintenance via [Ko-fi](https://ko-fi.com/beingnoability) or [Afdian](https://afdian.com/a/BeingNoAbility).

---

See [Architecture & Runtime Boundaries](docs/architecture.md) for technical internals · [MIT License](LICENSE)
