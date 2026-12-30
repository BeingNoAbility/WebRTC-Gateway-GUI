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
  ///
  /// Applies Exec argument + `%` field-code escaping followed by Desktop Entry
  /// general string-value backslash escaping (Freedesktop Desktop Entry Spec).
  static String escapeDesktopExecArg(String raw) {
    final execEscaped = raw
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll(r'$', r'\$')
        .replaceAll('`', r'\`')
        .replaceAll('%', '%%');
    return execEscaped.replaceAll(r'\', r'\\');
  }

  /// Resolves the Linux XDG autostart directory, preferring an absolute
  /// `$XDG_CONFIG_HOME` over `$HOME/.config/autostart`.
  static Directory? resolveLinuxAutostartDir({Map<String, String>? environment}) {
    final env = environment ?? Platform.environment;
    final xdg = (env['XDG_CONFIG_HOME'] ?? '').trim();
    if (xdg.isNotEmpty && p.posix.isAbsolute(xdg)) {
      return Directory(p.posix.join(xdg, 'autostart'));
    }
    final home = (env['HOME'] ?? '').trim();
    if (home.isEmpty) return null;
    return Directory(p.posix.join(home, '.config', 'autostart'));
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
    return File(p.join(home, 'Library', 'LaunchAgents', '$macOSLaunchAgentLabel.plist'));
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
        final autostartDir = resolveLinuxAutostartDir();
        if (autostartDir == null) return false;
        final file = File(p.join(autostartDir.path, 'webrtc-gateway-gui.desktop'));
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
        final autostartDir = resolveLinuxAutostartDir();
        if (autostartDir == null) return false;
        final file = File(p.join(autostartDir.path, 'webrtc-gateway-gui.desktop'));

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
          final iconLine = File(bundledIcon).existsSync() ? bundledIcon : 'webrtc-gateway';
          final desktopContent =
              '''[Desktop Entry]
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
          return true;
        }
      }
    } catch (_) {}
    return false;
  }
}
