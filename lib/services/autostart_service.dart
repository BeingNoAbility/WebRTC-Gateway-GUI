import 'dart:io';
import 'package:path/path.dart' as p;

class AutostartService {
  static const String appKey = 'WebRTCGatewayGUI';
  static const String macOSLaunchAgentLabel = 'com.webrtcgateway.gui';

  /// Resolves `.../App.app/Contents/MacOS/binary` to `.../App.app` for macOS
  /// bundle references, falling back to [executablePath] when not inside a bundle.
  static String resolveMacOSLoginItemPath(String executablePath) {
    final normalized = p.posix.normalize(executablePath);
    const marker = '/Contents/MacOS/';
    final idx = normalized.indexOf(marker);
    if (idx > 0) {
      final candidate = normalized.substring(0, idx);
      if (candidate.endsWith('.app')) return candidate;
    }
    return normalized;
  }

  /// Escapes a path for XDG Desktop Entry `Exec=` values inside double quotes.
  static String escapeDesktopExecArg(String raw) {
    return raw
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll(r'$', r'\$')
        .replaceAll('`', r'\`');
  }

  static String _escapeXml(String raw) => raw
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  /// Generates a macOS LaunchAgent plist that launches the GUI silently with `--minimized`,
  /// avoiding macOS 13+ AppleScript `System Events` Automation permission failures.
  static String buildMacOSLaunchAgentPlist(String executablePath) {
    final normalized = p.posix.normalize(executablePath);
    final escapedExe = _escapeXml(normalized);
    return '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$macOSLaunchAgentLabel</string>
  <key>ProgramArguments</key>
  <array>
    <string>$escapedExe</string>
    <string>--minimized</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <false/>
</dict>
</plist>
''';
  }

  File _macOSLaunchAgentFile() {
    final home = Platform.environment['HOME'] ?? '';
    return File(
      p.join(home, 'Library', 'LaunchAgents', '$macOSLaunchAgentLabel.plist'),
    );
  }

  /// Checks if start-on-boot is currently enabled on the host system.
  Future<bool> isEnabled() async {
    try {
      if (Platform.isWindows) {
        final res = await Process.run('reg', [
          'query',
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run',
          '/v',
          appKey,
        ]);
        return res.exitCode == 0;
      } else if (Platform.isLinux) {
        final home = Platform.environment['HOME'] ?? '';
        final file = File(
          p.join(home, '.config', 'autostart', 'webrtc-gateway-gui.desktop'),
        );
        return await file.exists();
      } else if (Platform.isMacOS) {
        return await _macOSLaunchAgentFile().exists();
      }
    } catch (_) {}
    return false;
  }

  /// Sets start-on-boot state, passing `--minimized` so boot launch stays unobtrusive in tray.
  Future<bool> setEnabled(bool enable) async {
    try {
      final exePath = Platform.resolvedExecutable;

      if (Platform.isWindows) {
        if (enable) {
          final res = await Process.run('reg', [
            'add',
            r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run',
            '/v',
            appKey,
            '/t',
            'REG_SZ',
            '/d',
            '"$exePath" --minimized',
            '/f',
          ]);
          return res.exitCode == 0;
        } else {
          final res = await Process.run('reg', [
            'delete',
            r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run',
            '/v',
            appKey,
            '/f',
          ]);
          return res.exitCode == 0 || res.exitCode == 1;
        }
      } else if (Platform.isLinux) {
        final home = Platform.environment['HOME'] ?? '';
        if (home.isEmpty) return false;
        final autostartDir = Directory(p.join(home, '.config', 'autostart'));
        final file = File(
          p.join(autostartDir.path, 'webrtc-gateway-gui.desktop'),
        );

        if (enable) {
          if (!await autostartDir.exists()) {
            await autostartDir.create(recursive: true);
          }
          final escapedExe = escapeDesktopExecArg(exePath);
          final exeDir = p.dirname(exePath);
          final bundledIcon = p.join(
            exeDir,
            'data',
            'flutter_assets',
            'assets',
            'icons',
            'logo.png',
          );
          final iconLine = File(bundledIcon).existsSync()
              ? bundledIcon
              : 'webrtc-gateway';
          final desktopContent = '''[Desktop Entry]
Type=Application
Version=1.0
Name=WebRTC Gateway
Comment=WebRTC Gateway GUI Desktop Client
Exec="$escapedExe" --minimized
Terminal=false
Icon=$iconLine
Categories=Network;Utility;
StartupNotify=false
''';
          await file.writeAsString(desktopContent);
          return true;
        } else {
          if (await file.exists()) {
            await file.delete();
          }
          return true;
        }
      } else if (Platform.isMacOS) {
        final plistFile = _macOSLaunchAgentFile();
        if (enable) {
          await plistFile.parent.create(recursive: true);
          await plistFile.writeAsString(buildMacOSLaunchAgentPlist(exePath));
          return true;
        } else {
          if (await plistFile.exists()) {
            await plistFile.delete();
          }
          // Best-effort cleanup of legacy AppleScript login item if present.
          try {
            final escapedBundle = resolveMacOSLoginItemPath(exePath)
                .replaceAll('"', r'\"');
            await Process.run('osascript', [
              '-e',
              'tell application "System Events" to delete (every login item whose path contains "$escapedBundle")',
            ]);
          } catch (_) {}
          return true;
        }
      }
    } catch (_) {}
    return false;
  }
}
