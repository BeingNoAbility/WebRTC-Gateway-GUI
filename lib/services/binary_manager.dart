import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/i18n.dart';

enum CoreRole { agent, signal }

class BinaryInfo {
  final String path;
  final bool exists;
  final String? version;
  final String? error;
  final CoreRole? role;

  const BinaryInfo({
    required this.path,
    required this.exists,
    this.version,
    this.error,
    this.role,
  });

  bool get isValid => exists && error == null && version != null;

  bool get supportsV51 => BinaryManager.supportsV51Contracts(version);
}

class _CachedBinaryEntry {
  final DateTime modified;
  final int size;
  final BinaryInfo info;

  const _CachedBinaryEntry(this.modified, this.size, this.info);
}

class BinaryManager {
  /// Bundled / recommended upstream core release tag.
  static const supportedReleaseTag = 'v5.1.0';

  /// Compatible upstream SemVer display range (v5.0.x – v5.1.x).
  static const compatibleVersionLabel = 'v5.0.x – v5.1.x';

  static final RegExp _compatibleVersionPattern = RegExp(r'^v5\.[01]\.\d+$');
  static final RegExp _v51ContractPattern = RegExp(r'^v5\.1\.\d+$');

  /// Returns true when [version] matches the supported WebRTC-Gateway v5.0.x / v5.1.x contract.
  static bool isCompatibleCoreVersion(String? version) =>
      version != null && _compatibleVersionPattern.hasMatch(version.trim());

  /// Returns true when [version] supports WebRTC-Gateway v5.1+ daemon contracts
  /// (-ready-file, -exit-on-stdin-eof, -log-level, -log-format, /healthz pk_hash).
  static bool supportsV51Contracts(String? version) =>
      version != null && _v51ContractPattern.hasMatch(version.trim());

  static const _keyCustomAgent = 'custom_agent_binary_path';
  static const _keyCustomSignal = 'custom_signal_binary_path';

  // These settings belong to the selected profile, never to the GUI's parent
  // process. Normalize key casing for Windows before applying the filter.
  static const _inheritedCoreSettings = {
    'CONFIG_FILE',
    'NODE_ID',
    'SIGNAL_URL',
    'SIGNAL_SECRET',
    'SIGNAL_SECRET_FILE',
    'ALLOW_INSECURE_SIGNAL',
    'FORCE_REKEY',
    'ACCESS_SECRET',
    'ACCESS_SECRET_FILE',
    'ALLOW_PUBLIC',
    'IDENTITY_KEY',
    'STATE_FILE',
    'EPHEMERAL_IDENTITY',
    'TARGET_URL',
    'DIR_PATH',
    'FILE_PATH',
    'HIDE_DOTFILES',
    'FILE_INLINE_ACTIVE',
    'FOLLOW_SYMLINKS',
    'UPSTREAM_HOST',
    'PROXY_URL',
    'SNI',
    'INSECURE_TARGET',
    'ICE_MDNS',
    'STUN_SERVERS',
    'TURN_URL',
    'TURN_USER',
    'TURN_PASS',
    'TURN_PASS_FILE',
    'MAX_STREAMS',
    'METRICS_ADDR',
    'PORTAL_URL',
    'CROSS_ORIGIN_ISOLATED',
    'ADDR',
    'STATIC_DIR',
    'TLS_AUTO',
    'TLS_CERT',
    'TLS_KEY',
    'NODE_SECRETS_FILE',
    'ALLOW_FORCE_REKEY',
    'ALLOW_ANONYMOUS_AGENTS',
    'BOUND_KEYS_FILE',
    'PORTAL_ORIGIN',
    'SANDBOX_ORIGIN',
    'DEV_MODE',
    'ALLOW_SAME_SITE_SANDBOX',
    'ALLOW_ALL_ORIGINS',
    'MAX_IP_CONNS',
    'MAX_IP_MSGS',
    'TRUSTED_PROXIES',
    'CLIENT_IP_HEADER',
    'HEALTH_URL',
    'READY_FILE',
    'LOG_LEVEL',
    'LOG_FORMAT',
  };

  static Map<String, String> coreEnvironment({
    Map<String, String>? parent,
    Map<String, String> profileSecrets = const {},
  }) => {
    for (final entry in (parent ?? Platform.environment).entries)
      if (!_inheritedCoreSettings.contains(entry.key.toUpperCase()))
        entry.key: entry.value,
    ...profileSecrets,
  };

  final SharedPreferences _prefs;
  final bool disableProcessProbe;
  final Map<String, _CachedBinaryEntry> _inspectCache = {};

  BinaryManager(this._prefs, {this.disableProcessProbe = false});

  static Future<BinaryManager> init() async =>
      BinaryManager(await SharedPreferences.getInstance());

  String? get customAgentPath => _prefs.getString(_keyCustomAgent);
  String? get customSignalPath => _prefs.getString(_keyCustomSignal);

  Future<void> setCustomAgentPath(String? path) =>
      _setPath(_keyCustomAgent, path);

  Future<void> setCustomSignalPath(String? path) =>
      _setPath(_keyCustomSignal, path);

  Future<void> _setPath(String key, String? path) async {
    _inspectCache.clear();
    if (path == null || path.trim().isEmpty) {
      await _prefs.remove(key);
    } else {
      await _prefs.setString(key, p.normalize(p.absolute(path.trim())));
    }
  }

  void clearInspectCache() => _inspectCache.clear();

  Future<String> resolveAgentPath([String? profileOverride]) =>
      _resolvePath(CoreRole.agent, profileOverride, customAgentPath);

  Future<String> resolveSignalPath() =>
      _resolvePath(CoreRole.signal, null, customSignalPath);

  Future<String> _resolvePath(
    CoreRole role,
    String? profileOverride,
    String? globalOverride,
  ) async {
    for (final override in [profileOverride, globalOverride]) {
      if (override != null && override.trim().isNotEmpty) {
        return p.normalize(p.absolute(override.trim()));
      }
    }

    final executableDir = p.dirname(Platform.resolvedExecutable);
    final name = '${role.name}${Platform.isWindows ? '.exe' : ''}';
    final packagedDir = Platform.isMacOS
        ? p.join(p.dirname(executableDir), 'Resources', 'bin')
        : p.join(executableDir, 'bin');
    final packagedPath = p.join(packagedDir, name);
    if (await File(packagedPath).exists()) return packagedPath;

    if (kDebugMode) {
      final localPath = p.join(Directory.current.path, 'bin', name);
      if (await File(localPath).exists()) return localPath;
    }
    return packagedPath;
  }

  Future<BinaryInfo> inspectBinary(
    String path, {
    bool useCache = true,
    CoreRole? expectedRole,
  }) async {
    if (disableProcessProbe) {
      return BinaryInfo(
        path: path,
        exists: true,
        version: supportedReleaseTag,
        role: expectedRole,
      );
    }

    final i18n = AppI18n();
    final file = File(path);
    if (!await file.exists()) {
      return BinaryInfo(
        path: path,
        exists: false,
        error: i18n.pick('核心程序不存在: $path', 'Core binary not found: $path'),
      );
    }

    BinaryInfo checkRole(BinaryInfo info) {
      if (expectedRole == null ||
          info.role == null ||
          info.role == expectedRole) {
        return info;
      }
      return BinaryInfo(
        path: info.path,
        exists: true,
        version: info.version,
        role: info.role,
        error: i18n.pick(
          '需要 ${expectedRole.name} 核心，找到 ${info.role!.name}',
          'Expected ${expectedRole.name} core, found ${info.role!.name}',
        ),
      );
    }

    try {
      final stat = await file.stat();
      final cached = _inspectCache[path];
      if (useCache &&
          cached != null &&
          cached.modified == stat.modified &&
          cached.size == stat.size) {
        return checkRole(cached.info);
      }

      final process = await Process.start(
        path,
        ['-version'],
        environment: coreEnvironment(),
        includeParentEnvironment: false,
        runInShell: false,
      );
      final output = StringBuffer();
      final stdoutDone = Completer<void>();
      var invalidOutput = false;
      final stdout = process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen(
            (chunk) {
              if (output.length + chunk.length > 1024) invalidOutput = true;
              if (!invalidOutput) output.write(chunk);
            },
            onDone: stdoutDone.complete,
            onError: (Object _) {
              invalidOutput = true;
              stdoutDone.complete();
            },
            cancelOnError: true,
          );
      final stderr = process.stderr.listen(null, onError: (Object _) {});
      final exit = process.exitCode;
      final int exitCode;
      try {
        exitCode = await exit.timeout(const Duration(seconds: 5));
        await stdoutDone.future.timeout(const Duration(seconds: 1));
      } on TimeoutException {
        process.kill(ProcessSignal.sigkill);
        await exit;
        throw TimeoutException(
          i18n.pick('核心版本检查超时', 'Core version probe timed out'),
        );
      } finally {
        await Future.wait([stdout.cancel(), stderr.cancel()])
            .timeout(const Duration(seconds: 1), onTimeout: () => const []);
      }
      final match = invalidOutput
          ? null
          : RegExp(r'^webrtc-gateway-(agent|signal) (\S+)$')
                .firstMatch(output.toString().trim());
      final role = switch (match?.group(1)) {
        'agent' => CoreRole.agent,
        'signal' => CoreRole.signal,
        _ => null,
      };
      final version = match?.group(2);
      final error = exitCode != 0 || role == null
          ? i18n.pick('未识别为 WebRTC Gateway 核心', 'Not a recognized WebRTC Gateway binary')
          : !isCompatibleCoreVersion(version)
          ? i18n.pick(
              '核心版本 $version 不兼容，需要 $compatibleVersionLabel（推荐 $supportedReleaseTag）',
              'Core version $version is incompatible (requires $compatibleVersionLabel, recommended $supportedReleaseTag)',
            )
          : null;
      final info = BinaryInfo(
        path: path,
        exists: true,
        role: role,
        version: version,
        error: error,
      );
      _inspectCache[path] = _CachedBinaryEntry(stat.modified, stat.size, info);
      return checkRole(info);
    } on TimeoutException {
      return BinaryInfo(
        path: path,
        exists: true,
        error: i18n.pick('核心版本检查超时', 'Core version probe timed out'),
      );
    } catch (_) {
      return BinaryInfo(
        path: path,
        exists: true,
        error: i18n.pick('无法执行核心版本检查', 'Could not run core version check'),
      );
    }
  }
}
