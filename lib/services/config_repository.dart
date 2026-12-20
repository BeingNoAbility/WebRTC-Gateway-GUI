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

enum CredentialStorageMode {
  windowsDpapi,
  portablePlaintext,
  posixFilePermissions,
}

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

  ConfigRepository({
    this.baseDirOverride,
    this.inMemory = false,
    SecretProtector? secretProtector,
  }) : _injectedProtector = secretProtector;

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
    final existingConfig = File(
      p.join(portableData.path, 'webrtc_gateway_config.json'),
    );
    if (await existingConfig.exists() ||
        await File(p.join(applicationDir, 'portable.flag')).exists()) {
      await portableData.create(recursive: true);
      return ResolvedDataDir(portableData, true);
    }
    final supportDir = await getApplicationSupportDirectory();
    await supportDir.create(recursive: true);
    return ResolvedDataDir(supportDir, false);
  }

  File get _configFile =>
      File(p.join(dataDirectory!.path, 'webrtc_gateway_config.json'));

  Future<void> init() async {
    if (_injectedProtector != null) {
      _protector = _injectedProtector;
    }
    if (inMemory) {
      _seedDefaults();
      return;
    }
    final base = baseDirOverride;
    _location = base == null
        ? await resolveDataDir()
        : ResolvedDataDir(base, true);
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
            : (Map<String, dynamic>.from(rawSignalMap)
                ..['signal_secret'] = decrypted.signalSecret);
        mergedAgentMaps = rawAgentMaps.map((agentMap) {
          final merged = Map<String, dynamic>.from(agentMap)
            ..remove('signal_secret')
            ..remove('access_secret')
            ..remove('turn_pass');
          final outerProxy = merged['proxy'];
          if (outerProxy is String &&
              AgentProfile(
                id: '',
                name: '',
                proxy: outerProxy,
              ).hasProxyCredentials) {
            merged.remove('proxy');
          }
          final id = merged['id'];
          if (id is String) {
            final sec = decrypted.agentSecrets[id];
            if (sec != null) {
              if (sec.containsKey('signal_secret')) {
                merged['signal_secret'] = sec['signal_secret'];
              }
              if (sec.containsKey('access_secret')) {
                merged['access_secret'] = sec['access_secret'];
              }
              if (sec.containsKey('turn_pass')) {
                merged['turn_pass'] = sec['turn_pass'];
              }
              if (sec.containsKey('proxy')) {
                merged['proxy'] = sec['proxy'];
              }
            }
          }
          return merged;
        }).toList();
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
    } catch (_) {
      final backupPath =
          '${file.path}.unreadable-'
          '${DateTime.now().microsecondsSinceEpoch}';
      try {
        await file.copy(backupPath);
        lastLoadError =
            'Could not load settings. Original saved to $backupPath';
      } on FileSystemException {
        _canWrite = false;
        lastLoadError =
            'Could not read or back up ${file.path}. Saving is disabled.';
      }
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

  ({
    String signalSecret,
    Map<String, Map<String, String>> agentSecrets,
    List<dynamic>? rawShares,
  })
  _unprotectSecrets(Map<String, dynamic> bundle) {
    final i18n = AppI18n();
    if (!bundle.containsKey('protected_secrets')) {
      throw SecretProtectionException(
        i18n.pick(
          '本地配置文件缺少 Windows DPAPI 凭据保护信封（protected_secrets），已进入只读保护以防止覆盖。请导入加密备份或在设置中保留备份并重置。',
          'Local configuration is missing the Windows DPAPI protected_secrets envelope. Saving is disabled to protect the file; import an encrypted backup or reset with backup in Settings.',
        ),
      );
    }
    final rawEnvelope = bundle['protected_secrets'];
    if (rawEnvelope is! Map || !rawEnvelope.keys.every((k) => k is String)) {
      throw SecretProtectionException(
        i18n.pick(
          '本地配置文件的 protected_secrets 信封格式无效，已进入只读保护。请导入加密备份或在设置中保留备份并重置。',
          'Invalid protected_secrets envelope in local configuration. Saving is disabled; import an encrypted backup or reset with backup in Settings.',
        ),
      );
    }
    final envelope = Map<String, dynamic>.from(rawEnvelope);
    final scheme = envelope['scheme'];
    if (scheme is! String || scheme != _protector.scheme) {
      throw SecretProtectionException(
        i18n.pick(
          '本地配置文件的凭据保护方案（$scheme）与当前环境不匹配，已进入只读保护。请导入加密备份或在设置中保留备份并重置。',
          'Local configuration protection scheme ($scheme) does not match this environment. Saving is disabled; import an encrypted backup or reset with backup in Settings.',
        ),
      );
    }
    final blobB64 = envelope['blob'];
    if (blobB64 is! String || blobB64.isEmpty) {
      throw SecretProtectionException(
        i18n.pick(
          '本地配置文件的 protected_secrets 密文为空或格式错误，已进入只读保护。',
          'Local configuration protected_secrets blob is empty or malformed. Saving is disabled.',
        ),
      );
    }
    final Uint8List blobBytes;
    try {
      blobBytes = base64Decode(blobB64);
    } on FormatException {
      throw SecretProtectionException(
        i18n.pick(
          '本地配置文件的 protected_secrets Base64 编码损坏，已进入只读保护。',
          'Local configuration protected_secrets base64 encoding is corrupted. Saving is disabled.',
        ),
      );
    }

    final Uint8List plainBytes;
    try {
      plainBytes = _protector.unprotect(blobBytes);
    } on SecretProtectionException catch (error) {
      throw SecretProtectionException(
        i18n.pick(
          '无法使用当前 Windows 用户凭据解密本地配置（可能来自其他电脑或账户）。已暂停写入以保护原文件；请导入加密备份或在设置中保留备份并重置。（${error.message}）',
          'Could not decrypt local configuration with current Windows user credentials (it may belong to another machine or account). Saving is disabled to protect the original file; import an encrypted backup or reset with backup in Settings. (${error.message})',
        ),
      );
    }

    try {
      final Object? decoded;
      try {
        decoded = jsonDecode(utf8.decode(plainBytes));
      } on FormatException {
        throw SecretProtectionException(
          i18n.pick(
            '解密后的本地凭据数据损坏，已进入只读保护。请导入加密备份或在设置中保留备份并重置。',
            'Decrypted local secrets payload is corrupted. Saving is disabled; import an encrypted backup or reset with backup in Settings.',
          ),
        );
      }
      if (decoded is! Map || !decoded.keys.every((k) => k is String)) {
        throw SecretProtectionException(
          i18n.pick(
            '解密后的本地凭据结构无效，已进入只读保护。',
            'Decrypted local secrets structure is invalid. Saving is disabled.',
          ),
        );
      }
      final map = Map<String, dynamic>.from(decoded);
      final version = map['version'];
      if (version != null && (version is! int || version != 1)) {
        throw SecretProtectionException(
          i18n.pick(
            '不支持的本地凭据信封版本，已进入只读保护。',
            'Unsupported local secrets envelope version. Saving is disabled.',
          ),
        );
      }
      final rawSignalSecret = map['signal_secret'];
      if (rawSignalSecret != null && rawSignalSecret is! String) {
        throw SecretProtectionException(
          i18n.pick(
            '解密后的 signal_secret 字段类型无效，已进入只读保护。',
            'Decrypted signal_secret field has invalid type. Saving is disabled.',
          ),
        );
      }
      final signalSecret = rawSignalSecret as String? ?? '';

      final agentSecrets = <String, Map<String, String>>{};
      final rawAgents = map['agents'];
      if (rawAgents != null) {
        if (rawAgents is! Map || !rawAgents.keys.every((k) => k is String)) {
          throw SecretProtectionException(
            i18n.pick(
              '解密后的节点凭据映射无效，已进入只读保护。',
              'Decrypted agent secrets map is invalid. Saving is disabled.',
            ),
          );
        }
        for (final entry in rawAgents.entries) {
          final id = entry.key as String;
          final rawSec = entry.value;
          if (rawSec is! Map || !rawSec.keys.every((k) => k is String)) {
            throw SecretProtectionException(
              i18n.pick(
                '解密后的节点凭据项无效，已进入只读保护。',
                'Decrypted agent secret entry is invalid. Saving is disabled.',
              ),
            );
          }
          final secMap = <String, String>{};
          for (final field in const [
            'signal_secret',
            'access_secret',
            'turn_pass',
            'proxy',
          ]) {
            if (rawSec.containsKey(field)) {
              final value = rawSec[field];
              if (value is! String) {
                throw SecretProtectionException(
                  i18n.pick(
                    '解密后的凭据字段 $field 类型无效，已进入只读保护。',
                    'Decrypted secret field $field has invalid type. Saving is disabled.',
                  ),
                );
              }
              secMap[field] = value;
            }
          }
          agentSecrets[id] = secMap;
        }
      }

      final rawShares = map['issued_shares'];
      if (rawShares != null && rawShares is! List) {
        throw SecretProtectionException(
          i18n.pick(
            '解密后的分享记录结构无效，已进入只读保护。',
            'Decrypted issued_shares field is invalid. Saving is disabled.',
          ),
        );
      }

      return (
        signalSecret: signalSecret,
        agentSecrets: agentSecrets,
        rawShares: rawShares as List<dynamic>?,
      );
    } finally {
      plainBytes.fillRange(0, plainBytes.length, 0);
    }
  }

  static List<IssuedShareRecord> _parseIssuedShares(Object? raw) => raw is List
      ? raw
            .whereType<Map<dynamic, dynamic>>()
            .map(
              (m) => IssuedShareRecord.fromJson(Map<String, dynamic>.from(m)),
            )
            .where((r) => r.id.isNotEmpty && r.profileId.isNotEmpty)
            .toList()
      : <IssuedShareRecord>[];

  void _seedDefaults() {
    _profiles = [
      AgentProfile(
        id: 'default_home',
        name: AppI18n().pick(
          '本地应用反代 (Home NAS / Web)',
          'Local Reverse Proxy (Home NAS / Web)',
        ),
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
          (profile) => profile.toJson(
            includeSecrets: includeSecrets,
            includeLocalPaths: includeLocalPaths,
          ),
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

  Future<void> _writeConfig() async {
    final file = _configFile;
    final temporary = File('${file.path}.tmp');
    try {
      final Map<String, dynamic> payload;
      if (_protector.isActive) {
        final outer = _bundle(
          includeSecrets: false,
          includeIssuedShares: false,
          includeLocalPaths: true,
        );
        final agentSecrets = <String, Map<String, String>>{};
        for (final profile in _profiles) {
          agentSecrets[profile.id] = {
            'signal_secret': profile.signalSecret,
            'access_secret': profile.accessSecret,
            'turn_pass': profile.turnPass,
            if (profile.hasProxyCredentials) 'proxy': profile.proxy,
          };
        }
        final secretEnvelope = <String, dynamic>{
          'version': 1,
          'signal_secret': _signalConfig.signalSecret,
          'agents': agentSecrets,
          if (_issuedShares.isNotEmpty)
            'issued_shares': _issuedShares.map((r) => r.toJson()).toList(),
        };
        final secretBytes = utf8.encode(jsonEncode(secretEnvelope));
        final Uint8List protectedBlob;
        try {
          protectedBlob = _protector.protect(secretBytes);
        } finally {
          secretBytes.fillRange(0, secretBytes.length, 0);
        }
        outer['protected_secrets'] = {
          'scheme': _protector.scheme,
          'blob': base64Encode(protectedBlob),
        };
        payload = outer;
      } else {
        payload = _bundle(
          includeSecrets: true,
          includeIssuedShares: true,
          includeLocalPaths: true,
        );
      }
      final content = const JsonEncoder.withIndent('  ').convert(payload);
      await file.parent.create(recursive: true);
      await temporary.writeAsString(content, flush: true);
      if (!Platform.isWindows) {
        await applyPosixSecretPermissions(temporary.path);
      }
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
      p.join(
        base.path,
        'agents',
        sha256.convert(utf8.encode(profileId)).toString(),
      ),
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
  static Future<Set<String>> readRevokedCapabilityIds(
    String stateFilePath,
  ) async {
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
    _issuedShares.removeWhere(
      (r) => r.profileId == profileId && (r.revoked || r.isExpired),
    );
    final removed = before - _issuedShares.length;
    if (removed > 0) unawaited(save());
    return removed;
  }

  int applyExternalRevocations(String profileId, Set<String> revokedJtis) {
    if (revokedJtis.isEmpty) return 0;
    var updated = 0;
    for (var i = 0; i < _issuedShares.length; i++) {
      final rec = _issuedShares[i];
      if (rec.profileId == profileId &&
          !rec.revoked &&
          revokedJtis.contains(rec.id)) {
        _issuedShares[i] = rec.copyWith(revoked: true);
        updated++;
      }
    }
    if (updated > 0) unawaited(save());
    return updated;
  }

  AgentProfile? getById(String id) =>
      _profiles.where((profile) => profile.id == id).firstOrNull;

  void updateSignalConfig(SignalServerConfig config) {
    _signalConfig = config;
    unawaited(save());
  }

  void updateSettings(AppSettings settings) {
    _settings = settings;
    unawaited(save());
  }

  Future<void> _exportJson(String path, Object data) async {
    await File(path)
        .writeAsString(const JsonEncoder.withIndent('  ').convert(data));
  }

  String exportBundleJson({bool includeSecrets = false}) =>
      const JsonEncoder.withIndent('  ').convert(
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
    return ConfigCryptoService.encryptBundleMap(
      bundle,
      passphrase,
      kdfParams: kdfParams,
    );
  }

  Future<void> exportAllToFile(
    String targetPath, {
    bool includeSecrets = false,
  }) async {
    await File(targetPath).writeAsString(
      exportBundleJson(includeSecrets: includeSecrets),
    );
    if (includeSecrets) {
      await applyPosixSecretPermissions(targetPath);
    }
  }

  Future<void> exportAgentsToFile(String targetPath) => _exportJson(
    targetPath,
    _profiles
        .map(
          (profile) => profile.toJson(
            includeSecrets: false,
            includeLocalPaths: false,
          ),
        )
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
    await File(targetPath).writeAsString(
      profile.toYamlString(includeSecrets: includeSecrets),
    );
    if (includeSecrets) {
      await applyPosixSecretPermissions(targetPath);
    }
  }

  Future<void> exportUpstreamSignalYaml(
    String targetPath, {
    bool includeSecrets = false,
  }) async {
    await File(targetPath).writeAsString(
      _signalConfig.toYamlString(includeSecrets: includeSecrets),
    );
    if (includeSecrets) {
      await applyPosixSecretPermissions(targetPath);
    }
  }

  static Map<String, dynamic> _asMap(Object? value) {
    if (value is Map && value.keys.every((key) => key is String)) {
      return Map<String, dynamic>.from(value);
    }
    throw const FormatException('Expected a configuration object.');
  }

  static List<Map<String, dynamic>> _asProfileMaps(Object? value) {
    if (value is List) return value.map(_asMap).toList();
    throw const FormatException('Expected a list of agent profiles.');
  }

  static void _checkLocalVersion(Map<String, dynamic> map) {
    final version = map['version'];
    if (version is! int || version != currentSchemaVersion) {
      throw const FormatException(
        'Unsupported GUI configuration version (expected version 3).',
      );
    }
  }

  static void _checkImportBundleVersion(Map<String, dynamic> map) {
    final version = map['version'];
    if (version != null &&
        (version is! int || version != currentSchemaVersion)) {
      throw const FormatException(
        'Unsupported GUI configuration version (expected version 3).',
      );
    }
  }

  static void _checkProfiles(List<AgentProfile> profiles) {
    final ids = <String>{'__signal__'};
    final nodes = <String>{};
    for (final profile in profiles) {
      if (profile.id.isEmpty ||
          profile.nodeId.isEmpty ||
          !ids.add(profile.id) ||
          !nodes.add(profile.nodeId.toLowerCase())) {
        throw const FormatException(
          'Agent profile IDs and node IDs must be unique.',
        );
      }
    }
  }

  static const _agentYamlKeys = {
    'node_id',
    'signal_url',
    'signal',
    'target_url',
    'target',
    'dir_path',
    'dir',
    'file_path',
    'file',
    'signal_secret',
    'access_secret',
    'allow_public',
    'portal_url',
    'identity_key',
    'state_file',
    'ephemeral_identity',
    'force_rekey',
    'hide_dotfiles',
    'file_inline_active',
    'follow_symlinks',
    'ice_mdns',
    'cross_origin_isolated',
    'max_streams',
    'stun_servers',
    'turn_url',
    'turn_user',
    'turn_pass',
    'insecure_target',
    'allow_insecure_signal',
    'proxy_url',
    'proxy',
    'sni',
    'upstream_host',
    'metrics_addr',
    'ready_file',
    'log_level',
    'log_format',
  };
  static const _signalYamlKeys = {
    'addr',
    'static_dir',
    'static',
    'tls_auto',
    'tls_cert',
    'tls_key',
    'dev',
    'portal_origin',
    'sandbox_origin',
    'allow_same_site_sandbox',
    'allow_all_origins',
    'allow_anonymous_agents',
    'allow_force_rekey',
    'node_secrets_file',
    'bound_keys_file',
    'signal_secret',
    'trusted_proxies',
    'client_ip_header',
    'max_ip_conns',
    'max_ip_msgs',
    'metrics_addr',
    'ready_file',
    'log_level',
    'log_format',
  };

  static void _checkYamlKeys(Map<String, dynamic> map, Set<String> supported) {
    final unsupported = map.keys.where((key) => !supported.contains(key));
    if (unsupported.isNotEmpty) {
      throw FormatException(
        'Unsupported YAML fields: ${unsupported.join(', ')}',
      );
    }
  }

  Future<Map<String, dynamic>> importFromFile(
    String filePath, {
    void Function()? beforeApply,
    Future<String?> Function()? onPassphraseRequired,
  }) async {
    final file = File(filePath);
    final fileLength = await file.length();
    if (fileLength > maxImportFileBytes) {
      throw const FormatException(
        'Configuration file exceeds maximum supported size (16 MiB).',
      );
    }
    final content = await file.readAsString();
    final isJson = p.extension(filePath).toLowerCase() == '.json';
    final Object? raw;
    try {
      raw = isJson ? jsonDecode(content) : loadYaml(content);
    } on YamlException catch (error) {
      throw FormatException(
        'Invalid YAML near line ${(error.span?.start.line ?? 0) + 1}.',
      );
    } on FormatException {
      throw const FormatException('Invalid JSON configuration.');
    }

    var effectiveRaw = raw;
    var decryptedFromEncrypted = false;
    if (effectiveRaw is! List) {
      final topMap = _asMap(effectiveRaw);
      if (topMap.containsKey('protected_secrets')) {
        throw FormatException(
          AppI18n().pick(
            '无法直接导入受 Windows DPAPI 保护的本地配置文件。请在原设备通过“导出配置 -> 口令加密迁移包 (.enc.json)”导出后再导入。',
            'Cannot import a local Windows DPAPI-protected config file directly. Export an encrypted migration bundle (.enc.json) from the original machine instead.',
          ),
        );
      }
      if (ConfigCryptoService.isEncryptedEnvelope(topMap)) {
        final envelope = ConfigCryptoService.parseAndValidateEnvelope(topMap);
        if (onPassphraseRequired == null) {
          throw EncryptedConfigAuthException(
            AppI18n().pick(
              '此文件是加密迁移包，需要输入口令才能解密导入。',
              'This file is an encrypted migration bundle and requires a passphrase.',
            ),
          );
        }
        final passphrase = await onPassphraseRequired();
        if (passphrase == null) {
          return {
            'agents': 0,
            'signal': false,
            'settings': false,
            'type': 'encrypted_bundle',
            'cancelled': true,
          };
        }
        effectiveRaw = await ConfigCryptoService.decryptEnvelope(
          envelope,
          passphrase,
        );
        decryptedFromEncrypted = true;
      }
    }

    final effectiveIsJson = isJson || decryptedFromEncrypted;
    final stagedProfiles = [..._profiles];
    SignalServerConfig? signal;
    AppSettings? settings;
    var agentCount = 0;
    var type = 'bundle';
    var ignoredReadyFile = false;

    void mergeProfile(Map<String, dynamic> map, {required bool upstream}) {
      final incoming = upstream
          ? AgentProfile.fromUpstreamMap(map)
          : AgentProfile.fromJson(map);
      final byId = stagedProfiles.indexWhere(
        (profile) => profile.id == incoming.id,
      );
      final byNode = stagedProfiles.indexWhere(
        (profile) =>
            profile.nodeId.toLowerCase() == incoming.nodeId.toLowerCase(),
      );
      if (byId != -1 && byNode != -1 && byId != byNode) {
        throw const FormatException(
          'An imported ID and node refer to different profiles.',
        );
      }
      final index = byId == -1 ? byNode : byId;
      final existing = index == -1 ? null : stagedProfiles[index];
      final profile = incoming.copyWith(
        id: existing?.id,
        name: upstream ? existing?.name : null,
        autoStart: upstream ? existing?.autoStart : null,
        autoRestart: upstream ? existing?.autoRestart : null,
        customBinaryPath: existing?.customBinaryPath,
        clearCustomBinaryPath: existing?.customBinaryPath == null,
        signalSecret: map.containsKey('signal_secret')
            ? null
            : existing?.signalSecret,
        accessSecret: incoming.allowPublic || map.containsKey('access_secret')
            ? null
            : existing?.accessSecret,
        turnPass: map.containsKey('turn_pass') ? null : existing?.turnPass,
        proxy: map.containsKey('proxy') || map.containsKey('proxy_url')
            ? null
            : existing?.proxy,
        identityKey: incoming.ephemeralIdentity || map.containsKey('identity_key')
            ? null
            : existing?.identityKey,
        stateFile: map.containsKey('state_file') ? null : existing?.stateFile,
      );
      if (index == -1) {
        stagedProfiles.add(profile);
      } else {
        stagedProfiles[index] = profile;
      }
      agentCount++;
    }

    SignalServerConfig parseUpstreamSignal(Map<String, dynamic> map) {
      final result = SignalServerConfig.fromUpstreamMap(map);
      if (map['auto_start'] is bool) {
        result.autoStart = map['auto_start'] as bool;
      }
      if (!result.allowAnonymousAgents && !map.containsKey('signal_secret')) {
        result.signalSecret = _signalConfig.signalSecret;
      }
      return result;
    }

    SignalServerConfig parseBundleSignal(Map<String, dynamic> map) {
      final result = SignalServerConfig.fromJson(map);
      if (!result.allowAnonymousAgents && !map.containsKey('signal_secret')) {
        result.signalSecret = _signalConfig.signalSecret;
      }
      return result;
    }

    if (effectiveRaw is List) {
      type = 'agent_list';
      final imported = _asProfileMaps(effectiveRaw);
      _checkProfiles(imported.map(AgentProfile.fromJson).toList());
      for (final map in imported) {
        mergeProfile(map, upstream: false);
      }
    } else {
      final map = _asMap(effectiveRaw);
      if (map.containsKey('protected_secrets')) {
        throw FormatException(
          AppI18n().pick(
            '无法直接导入包含 protected_secrets 的配置文件。',
            'Cannot import a configuration containing protected_secrets.',
          ),
        );
      }
      if (map.containsKey('signal_url') ||
          (map.containsKey('node_id') && map['signal'] is String)) {
        final isGuiAgentJson =
            effectiveIsJson &&
            !map.containsKey('signal_url') &&
            (map.containsKey('mode') ||
                map.containsKey('id') ||
                map.containsKey('name') ||
                map.containsKey('auto_start') ||
                map.containsKey('auto_restart') ||
                map.containsKey('custom_binary_path') ||
                map.containsKey('sign_link'));
        if (isGuiAgentJson) {
          type = 'agent';
          _checkProfiles([AgentProfile.fromJson(map)]);
          mergeProfile(map, upstream: false);
        } else {
          type = 'upstream_agent';
          _checkYamlKeys(map, _agentYamlKeys);
          if (map.containsKey('ready_file')) ignoredReadyFile = true;
          mergeProfile(map, upstream: true);
        }
      } else if (map.containsKey('addr')) {
        type = 'upstream_signal';
        if (!effectiveIsJson) _checkYamlKeys(map, _signalYamlKeys);
        if (map.containsKey('ready_file')) ignoredReadyFile = true;
        signal = parseUpstreamSignal(map);
      } else {
        _checkImportBundleVersion(map);
        if (map.containsKey('agents')) {
          final imported = _asProfileMaps(map['agents']);
          _checkProfiles(imported.map(AgentProfile.fromJson).toList());
          for (final profile in imported) {
            mergeProfile(profile, upstream: false);
          }
        }
        if (map.containsKey('signal')) {
          signal = parseBundleSignal(_asMap(map['signal']));
        }
        if (map.containsKey('settings')) {
          settings = AppSettings.fromJson(_asMap(map['settings']));
        }
        if (!map.containsKey('agents') && signal == null && settings == null) {
          throw const FormatException('Unrecognized configuration structure.');
        }
      }
    }

    _checkProfiles(stagedProfiles);
    beforeApply?.call();
    if (!_canWrite) {
      if (!inMemory) {
        final existing = _configFile;
        if (await existing.exists()) {
          final backupPath =
              '${existing.path}.unreadable-'
              '${DateTime.now().microsecondsSinceEpoch}';
          await existing.copy(backupPath);
        }
      }
      _canWrite = true;
    }
    lastLoadError = null;
    _profiles = stagedProfiles;
    if (signal != null) _signalConfig = signal;
    if (settings != null) _settings = settings;
    await save();
    return {
      'agents': agentCount,
      'signal': signal != null,
      'settings': settings != null,
      'type': type,
      if (decryptedFromEncrypted) 'encrypted': true,
      if (ignoredReadyFile) 'ignored_ready_file': true,
    };
  }
}
