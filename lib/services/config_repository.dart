import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:yaml/yaml.dart';

import '../core/i18n.dart';
import '../models/agent_profile.dart';
import '../models/app_settings.dart';
import '../models/issued_share_record.dart';
import '../models/signal_profile.dart';

class ResolvedDataDir {
  final Directory directory;
  final bool isPortable;

  const ResolvedDataDir(this.directory, this.isPortable);
}

class ConfigRepository {
  final Directory? baseDirOverride;
  final bool inMemory;

  List<AgentProfile> _profiles = [];
  SignalServerConfig _signalConfig = SignalServerConfig();
  AppSettings _settings = AppSettings();
  List<IssuedShareRecord> _issuedShares = [];
  ResolvedDataDir? _location;
  bool _canWrite = true;
  Future<void>? _activeSave;
  bool _savePending = false;

  ConfigRepository({this.baseDirOverride, this.inMemory = false});

  List<AgentProfile> get profiles => List.unmodifiable(_profiles);
  SignalServerConfig get signalConfig => _signalConfig;
  AppSettings get settings => _settings;
  List<IssuedShareRecord> get issuedShares => List.unmodifiable(_issuedShares);
  Directory? get dataDirectory => _location?.directory ?? baseDirOverride;
  bool get isPortable => _location?.isPortable ?? false;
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
    if (inMemory) {
      _seedDefaults();
      return;
    }
    final base = baseDirOverride;
    _location = base == null
        ? await resolveDataDir()
        : ResolvedDataDir(base, true);
    final file = _configFile;
    if (!await file.exists()) {
      _seedDefaults();
      await save();
      return;
    }
    try {
      final decoded = jsonDecode(await file.readAsString());
      final bundle = decoded is List ? {'agents': decoded} : _asMap(decoded);
      _checkVersion(bundle);
      if (!bundle.containsKey('agents')) {
        throw const FormatException('Missing agents list.');
      }
      final profiles = _parseProfiles(bundle['agents']);
      final signal = bundle.containsKey('signal')
          ? SignalServerConfig.fromJson(_asMap(bundle['signal']))
          : SignalServerConfig();
      final settings = bundle.containsKey('settings')
          ? AppSettings.fromJson(_asMap(bundle['settings']))
          : AppSettings();
      final shares = bundle['issued_shares'] is List
          ? (bundle['issued_shares'] as List<dynamic>)
                .whereType<Map<dynamic, dynamic>>()
                .map((m) => IssuedShareRecord.fromJson(Map<String, dynamic>.from(m)))
                .where((r) => r.id.isNotEmpty && r.profileId.isNotEmpty)
                .toList()
          : <IssuedShareRecord>[];
      _checkProfiles(profiles);
      _profiles = profiles;
      _signalConfig = signal;
      _settings = settings;
      _issuedShares = shares;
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

  Map<String, dynamic> _bundle({required bool includeSecrets}) => {
    'version': 2,
    'settings': _settings.toJson(),
    'signal': _signalConfig.toJson(includeSecrets: includeSecrets),
    'agents': _profiles
        .map((profile) => profile.toJson(includeSecrets: includeSecrets))
        .toList(),
    if (includeSecrets && _issuedShares.isNotEmpty)
      'issued_shares': _issuedShares.map((r) => r.toJson()).toList(),
  };

  Future<void> _writeConfig() async {
    final file = _configFile;
    final temporary = File('${file.path}.tmp');
    try {
      final content = const JsonEncoder.withIndent('  ')
          .convert(_bundle(includeSecrets: true));
      await file.parent.create(recursive: true);
      await temporary.writeAsString(content, flush: true);
      if (!Platform.isWindows) {
        try {
          await Process.run('chmod', ['600', temporary.path]);
        } catch (_) {}
      }
      await temporary.rename(file.path);
      lastSaveError = null;
    } on FileSystemException catch (error) {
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

  String exportBundleJson() =>
      const JsonEncoder.withIndent('  ')
          .convert(_bundle(includeSecrets: false));

  Future<void> exportAllToFile(String targetPath) =>
      File(targetPath).writeAsString(exportBundleJson());

  Future<void> exportAgentsToFile(String targetPath) => _exportJson(
    targetPath,
    _profiles.map((profile) => profile.toJson(includeSecrets: false)).toList(),
  );

  Future<void> exportSignalToFile(String targetPath) =>
      _exportJson(targetPath, _signalConfig.toJson(includeSecrets: false));

  Future<void> exportUpstreamAgentYaml(
    String profileId,
    String targetPath,
  ) async {
    final profile = getById(profileId);
    if (profile == null) throw StateError('Unknown profile.');
    await File(targetPath).writeAsString(profile.toYamlString());
  }

  Future<void> exportUpstreamSignalYaml(String targetPath) async {
    await File(targetPath).writeAsString(_signalConfig.toYamlString());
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

  static List<AgentProfile> _parseProfiles(Object? value) =>
      _asProfileMaps(value).map(AgentProfile.fromJson).toList();

  static void _checkVersion(Map<String, dynamic> map) {
    final version = map['version'];
    if (version != null && version != 1 && version != 2) {
      throw const FormatException('Unsupported GUI configuration version.');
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
  }) async {
    final content = await File(filePath).readAsString();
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

    SignalServerConfig parseSignal(Map<String, dynamic> map) {
      final result = SignalServerConfig.fromUpstreamMap(map);
      if (map['auto_start'] is bool) {
        result.autoStart = map['auto_start'] as bool;
      }
      if (!result.allowAnonymousAgents && !map.containsKey('signal_secret')) {
        result.signalSecret = _signalConfig.signalSecret;
      }
      return result;
    }

    if (raw is List) {
      type = 'agent_list';
      final imported = _asProfileMaps(raw);
      _checkProfiles(imported.map(AgentProfile.fromJson).toList());
      for (final map in imported) {
        mergeProfile(map, upstream: false);
      }
    } else {
      final map = _asMap(raw);
      if (map.containsKey('signal_url') ||
          (map.containsKey('node_id') && map['signal'] is String)) {
        final isGuiAgentJson =
            isJson &&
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
        if (!isJson) _checkYamlKeys(map, _signalYamlKeys);
        if (map.containsKey('ready_file')) ignoredReadyFile = true;
        signal = parseSignal(map);
      } else {
        _checkVersion(map);
        if (map.containsKey('agents')) {
          final imported = _asProfileMaps(map['agents']);
          _checkProfiles(imported.map(AgentProfile.fromJson).toList());
          for (final profile in imported) {
            mergeProfile(profile, upstream: false);
          }
        }
        if (map.containsKey('signal')) {
          signal = parseSignal(_asMap(map['signal']));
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
    _profiles = stagedProfiles;
    if (signal != null) _signalConfig = signal;
    if (settings != null) _settings = settings;
    await save();
    return {
      'agents': agentCount,
      'signal': signal != null,
      'settings': settings != null,
      'type': type,
      if (ignoredReadyFile) 'ignored_ready_file': true,
    };
  }
}
