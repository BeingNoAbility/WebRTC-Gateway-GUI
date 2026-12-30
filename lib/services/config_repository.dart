import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:yaml/yaml.dart';

import '../core/i18n.dart';
import '../models/agent_profile.dart';
import '../models/app_settings.dart';
import '../models/issued_share_record.dart';
import '../models/signal_profile.dart';
import 'config_crypto_service.dart';
import 'secret_protector.dart';

part 'config_repository_secrets.dart';
part 'config_repository_transfer.dart';

enum CredentialStorageMode { windowsDpapi, portablePlaintext, posixFilePermissions }

class ResolvedDataDir {
  final Directory directory;
  final bool isPortable;

  const ResolvedDataDir(this.directory, this.isPortable);
}

class ConfigRepository {
  static const int currentSchemaVersion = 3;
  static const int maxImportFileBytes = 16 * 1024 * 1024;

  final Directory? baseDirOverride;
  final bool inMemory;
  final SecretProtector? _injectedProtector;

  SecretProtector _protector = const NoopSecretProtector();
  List<AgentProfile> _profiles = [];
  SignalServerConfig _signalConfig = SignalServerConfig();
  AppSettings _settings = AppSettings();
  List<IssuedShareRecord> _issuedShares = [];
  ResolvedDataDir? _location;
  bool _canWrite = true;
  Future<void>? _activeSave;
  bool _savePending = false;

  ConfigRepository({this.baseDirOverride, this.inMemory = false, SecretProtector? secretProtector})
    : _injectedProtector = secretProtector;

  List<AgentProfile> get profiles => List.unmodifiable(_profiles);
  SignalServerConfig get signalConfig => _signalConfig;
  AppSettings get settings => _settings;
  List<IssuedShareRecord> get issuedShares => List.unmodifiable(_issuedShares);
  Directory? get dataDirectory => _location?.directory ?? baseDirOverride;
  bool get isPortable => _location?.isPortable ?? false;
  bool get isWriteDisabled => !_canWrite;
  CredentialStorageMode get credentialStorageMode {
    if (_protector.isActive) {
      return CredentialStorageMode.windowsDpapi;
    }
    if (isPortable || Platform.isWindows) {
      return CredentialStorageMode.portablePlaintext;
    }
    return CredentialStorageMode.posixFilePermissions;
  }

  String? lastLoadError;
  String? lastSaveError;

  static Future<ResolvedDataDir> resolveDataDir() async {
    final applicationDir = p.dirname(Platform.resolvedExecutable);
    final portableData = Directory(p.join(applicationDir, 'data'));
    final existingConfig = File(p.join(portableData.path, 'webrtc_gateway_config.json'));
    if (await existingConfig.exists() ||
        await File(p.join(applicationDir, 'portable.flag')).exists()) {
      await portableData.create(recursive: true);
      return ResolvedDataDir(portableData, true);
    }
    final supportDir = await getApplicationSupportDirectory();
    await supportDir.create(recursive: true);
    return ResolvedDataDir(supportDir, false);
  }

  File get _configFile => File(p.join(dataDirectory!.path, 'webrtc_gateway_config.json'));

  Future<void> init() async {
    if (_injectedProtector != null) {
      _protector = _injectedProtector;
    }
    if (inMemory) {
      _seedDefaults();
      return;
    }
    final base = baseDirOverride;
    _location = base == null ? await resolveDataDir() : ResolvedDataDir(base, true);
    if (_injectedProtector == null) {
      _protector = Platform.isWindows && !isPortable
          ? WindowsDpapiProtector()
          : const NoopSecretProtector();
    }
    final file = _configFile;
    if (!await file.exists()) {
      _seedDefaults();
      await save();
      return;
    }
    try {
      final decoded = jsonDecode(await file.readAsString());
      final bundle = _asMap(decoded);
      _checkLocalVersion(bundle);
      if (!bundle.containsKey('agents')) {
        throw const FormatException('Missing agents list.');
      }
      final rawAgentMaps = _asProfileMaps(bundle['agents']);
      final hasSignal = bundle.containsKey('signal');
      final rawSignalMap = hasSignal ? _asMap(bundle['signal']) : null;
      final settings = bundle.containsKey('settings')
          ? AppSettings.fromJson(_asMap(bundle['settings']))
          : AppSettings();

      final List<Map<String, dynamic>> mergedAgentMaps;
      final Map<String, dynamic>? mergedSignalMap;
      final String? decryptedSignalSecret;
      final Object? rawShares;

      if (_protector.isActive) {
        final decrypted = _unprotectSecrets(bundle);
        decryptedSignalSecret = decrypted.signalSecret;
        mergedSignalMap = rawSignalMap == null
            ? null
            : (Map<String, dynamic>.from(rawSignalMap)..['signal_secret'] = decrypted.signalSecret);
        mergedAgentMaps = _mergeProtectedAgentMaps(rawAgentMaps, decrypted.agentSecrets);
        rawShares = decrypted.rawShares;
      } else {
        if (bundle.containsKey('protected_secrets')) {
          throw SecretProtectionException(
            AppI18n().pick(
              '检测到受 Windows DPAPI 保护的本地配置文件，无法在当前环境（非 Windows 或便携模式）解密。请在原设备导出加密迁移包（.enc.json）后导入，或在设置中保留备份并重置。',
              'This config file is protected by Windows DPAPI and cannot be decrypted here (non-Windows or portable mode). Export an encrypted migration bundle (.enc.json) on the original machine, or reset with backup in Settings.',
            ),
          );
        }
        decryptedSignalSecret = null;
        mergedSignalMap = rawSignalMap;
        mergedAgentMaps = rawAgentMaps;
        rawShares = bundle['issued_shares'];
      }

      final profiles = mergedAgentMaps.map(AgentProfile.fromJson).toList();
      final signal = mergedSignalMap != null
          ? SignalServerConfig.fromJson(mergedSignalMap)
          : SignalServerConfig(signalSecret: decryptedSignalSecret ?? '');
      final shares = _parseIssuedShares(rawShares);
      _checkProfiles(profiles);
      _profiles = profiles;
      _signalConfig = signal;
      _settings = settings;
      _issuedShares = shares;
      _canWrite = true;
      lastLoadError = null;
    } on SecretProtectionException catch (error) {
      _canWrite = false;
      lastLoadError = error.message;
    } catch (error) {
      _canWrite = false;
      lastLoadError = AppI18n().pick(
        '无法加载本地配置文件（$error）。已进入只读保护以防止覆盖原文件；请导入备份或在设置中保留备份并重置。',
        'Could not load settings from ${file.path} ($error). Saving is disabled to protect the original file; import a backup or reset with backup in Settings.',
      );
    }
  }

  /// Backs up an unreadable/locked config file, restores defaults, and
  /// re-enables saving.
  Future<void> resetUnreadableConfig() async {
    if (!inMemory) {
      final file = _configFile;
      if (await file.exists()) {
        final backupPath =
            '${file.path}.unreadable-'
            '${DateTime.now().microsecondsSinceEpoch}';
        await file.copy(backupPath);
      }
    }
    _seedDefaults();
    _signalConfig = SignalServerConfig();
    _settings = AppSettings();
    _issuedShares = [];
    _canWrite = true;
    lastLoadError = null;
    lastSaveError = null;
    await save();
  }

  void _seedDefaults() {
    _profiles = [
      AgentProfile(
        id: 'default_home',
        name: AppI18n().pick('本地应用反代 (Home NAS / Web)', 'Local Reverse Proxy (Home NAS / Web)'),
      ),
    ];
  }

  Future<void> save() {
    if (inMemory || !_canWrite) return Future.value();
    _savePending = true;
    return _activeSave ??= _drainSaveQueue().whenComplete(() {
      _activeSave = null;
    });
  }

  Future<void> _drainSaveQueue() async {
    while (_savePending) {
      _savePending = false;
      await _writeConfig();
    }
  }

  Future<void> flush() async {
    while (_activeSave != null) {
      await _activeSave;
    }
  }

  Map<String, dynamic> _bundle({
    required bool includeSecrets,
    required bool includeIssuedShares,
    bool? includeLocalPaths,
  }) => {
    'version': currentSchemaVersion,
    'settings': _settings.toJson(),
    'signal': _signalConfig.toJson(includeSecrets: includeSecrets),
    'agents': _profiles
        .map(
          (profile) =>
              profile.toJson(includeSecrets: includeSecrets, includeLocalPaths: includeLocalPaths),
        )
        .toList(),
    if (includeIssuedShares && _issuedShares.isNotEmpty)
      'issued_shares': _issuedShares.map((r) => r.toJson()).toList(),
  };

  /// Best-effort POSIX `chmod 600` for files containing plaintext credentials.
  /// Returns `true` only when `chmod 600` exits with code 0.
  static Future<bool> applyPosixSecretPermissions(String filePath) async {
    if (Platform.isWindows) return false;
    try {
      final res = await Process.run('chmod', ['600', filePath]);
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _writeSecretAwareFile(
    File target,
    String content, {
    required bool protectPosixPermissions,
  }) async {
    if (protectPosixPermissions && !Platform.isWindows) {
      // Pre-create empty file and lock down 0600 before writing plaintext secrets
      // to eliminate the POSIX write-before-chmod TOCTOU window.
      await target.writeAsBytes(const [], flush: true);
      await applyPosixSecretPermissions(target.path);
    }
    await target.writeAsString(content, flush: true);
  }

  Future<void> _writeConfig() async {
    final file = _configFile;
    final temporary = File('${file.path}.tmp');
    try {
      final Map<String, dynamic> payload;
      if (_protector.isActive) {
        payload = _buildProtectedPayload();
      } else {
        payload = _bundle(includeSecrets: true, includeIssuedShares: true, includeLocalPaths: true);
      }
      final content = const JsonEncoder.withIndent('  ').convert(payload);
      await file.parent.create(recursive: true);
      await _writeSecretAwareFile(temporary, content, protectPosixPermissions: true);
      await temporary.rename(file.path);
      lastSaveError = null;
    } on FileSystemException catch (error) {
      lastSaveError = error.toString();
    } on SecretProtectionException catch (error) {
      lastSaveError = error.toString();
    }
  }

  /// Resolves the managed per-profile identity/state directory under [dataDirectory].
  Directory? agentDataDir(String profileId) {
    final base = dataDirectory;
    if (base == null || profileId.isEmpty) return null;
    return Directory(
      p.join(base.path, 'agents', sha256.convert(utf8.encode(profileId)).toString()),
    );
  }

  /// Deletes the managed per-profile Ed25519 key & capability state directory if present.
  Future<void> deleteAgentDataDir(String profileId) async {
    final dir = agentDataDir(profileId);
    if (dir == null) return;
    try {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {}
  }

  /// Read-only inspection of upstream `<state_file>` JSON so the GUI share ledger
  /// stays synchronized with revocations performed via CLI or the Web Portal.
  static Future<Set<String>> readRevokedCapabilityIds(String stateFilePath) async {
    if (stateFilePath.trim().isEmpty) return const {};
    try {
      final file = File(stateFilePath);
      if (!await file.exists()) return const {};
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return const {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return const {};
      final revoked = decoded['revoked'];
      if (revoked is! Map) return const {};
      final nowUnix = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final activeRevoked = <String>{};
      for (final entry in revoked.entries) {
        final jti = entry.key;
        final exp = entry.value;
        if (jti is String && jti.isNotEmpty) {
          final expInt = exp is num ? exp.toInt() : 0;
          if (expInt == 0 || expInt > nowUnix) {
            activeRevoked.add(jti);
          }
        }
      }
      return activeRevoked;
    } catch (_) {
      return const {};
    }
  }

  void addProfile(AgentProfile profile) {
    _checkProfiles([..._profiles, profile]);
    _profiles.add(profile);
    unawaited(save());
  }

  void updateProfile(AgentProfile profile) {
    final index = _profiles.indexWhere((item) => item.id == profile.id);
    if (index == -1) return;
    final updated = [..._profiles]..[index] = profile;
    _checkProfiles(updated);
    _profiles = updated;
    unawaited(save());
  }

  void removeProfile(String id) {
    _profiles.removeWhere((profile) => profile.id == id);
    _issuedShares.removeWhere((share) => share.profileId == id);
    unawaited(save());
  }

  List<IssuedShareRecord> issuedSharesFor(String profileId) =>
      _issuedShares.where((r) => r.profileId == profileId).toList();

  void recordIssuedShare(IssuedShareRecord record) {
    _issuedShares.removeWhere((r) => r.id == record.id);
    _issuedShares.insert(0, record);
    if (_issuedShares.length > 200) {
      _issuedShares = _issuedShares.sublist(0, 200);
    }
    unawaited(save());
  }

  void markShareRevoked(String jti) {
    final idx = _issuedShares.indexWhere((r) => r.id == jti);
    if (idx == -1) return;
    _issuedShares[idx] = _issuedShares[idx].copyWith(revoked: true);
    unawaited(save());
  }

  void removeIssuedShare(String jti) {
    _issuedShares.removeWhere((r) => r.id == jti);
    unawaited(save());
  }

  int pruneInactiveShares(String profileId) {
    final before = _issuedShares.length;
    _issuedShares.removeWhere((r) => r.profileId == profileId && (r.revoked || r.isExpired));
    final removed = before - _issuedShares.length;
    if (removed > 0) unawaited(save());
    return removed;
  }

  int applyExternalRevocations(String profileId, Set<String> revokedJtis) {
    if (revokedJtis.isEmpty) return 0;
    var updated = 0;
    for (var i = 0; i < _issuedShares.length; i++) {
      final rec = _issuedShares[i];
      if (rec.profileId == profileId && !rec.revoked && revokedJtis.contains(rec.id)) {
        _issuedShares[i] = rec.copyWith(revoked: true);
        updated++;
      }
    }
    if (updated > 0) unawaited(save());
    return updated;
  }

  AgentProfile? getById(String id) => _profiles.where((profile) => profile.id == id).firstOrNull;

  void updateSignalConfig(SignalServerConfig config) {
    _signalConfig = config;
    unawaited(save());
  }

  void updateSettings(AppSettings settings) {
    _settings = settings;
    unawaited(save());
  }

  Future<void> _exportJson(String path, Object data) async {
    await File(path).writeAsString(const JsonEncoder.withIndent('  ').convert(data));
  }

  String exportBundleJson({bool includeSecrets = false}) => const JsonEncoder.withIndent('  ')
      .convert(
        _bundle(
          includeSecrets: includeSecrets,
          includeIssuedShares: false,
          includeLocalPaths: false,
        ),
      );

  Future<String> exportEncryptedBundleJson(
    String passphrase, {
    Argon2idParams kdfParams = Argon2idParams.defaultParams,
  }) {
    final bundle = _bundle(
      includeSecrets: true,
      includeIssuedShares: false,
      includeLocalPaths: false,
    );
    return ConfigCryptoService.encryptBundleMap(bundle, passphrase, kdfParams: kdfParams);
  }

  Future<void> exportAllToFile(String targetPath, {bool includeSecrets = false}) =>
      _writeSecretAwareFile(
        File(targetPath),
        exportBundleJson(includeSecrets: includeSecrets),
        protectPosixPermissions: includeSecrets,
      );

  Future<void> exportAgentsToFile(String targetPath) => _exportJson(
    targetPath,
    _profiles
        .map((profile) => profile.toJson(includeSecrets: false, includeLocalPaths: false))
        .toList(),
  );

  Future<void> exportSignalToFile(String targetPath) =>
      _exportJson(targetPath, _signalConfig.toJson(includeSecrets: false));

  Future<void> exportUpstreamAgentYaml(
    String profileId,
    String targetPath, {
    bool includeSecrets = false,
  }) async {
    final profile = getById(profileId);
    if (profile == null) throw StateError('Unknown profile.');
    await _writeSecretAwareFile(
      File(targetPath),
      profile.toYamlString(includeSecrets: includeSecrets),
      protectPosixPermissions: includeSecrets,
    );
  }

  Future<void> exportUpstreamSignalYaml(String targetPath, {bool includeSecrets = false}) =>
      _writeSecretAwareFile(
        File(targetPath),
        _signalConfig.toYamlString(includeSecrets: includeSecrets),
        protectPosixPermissions: includeSecrets,
      );

  Future<Map<String, dynamic>> importFromFile(
    String filePath, {
    void Function()? beforeApply,
    Future<String?> Function()? onPassphraseRequired,
  }) => _importFromFileImpl(
    filePath,
    beforeApply: beforeApply,
    onPassphraseRequired: onPassphraseRequired,
  );
}
