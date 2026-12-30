part of 'config_repository.dart';

Map<String, dynamic> _asMap(Object? value) {
  if (value is Map && value.keys.every((key) => key is String)) {
    return Map<String, dynamic>.from(value);
  }
  throw const FormatException('Expected a configuration object.');
}

List<Map<String, dynamic>> _asProfileMaps(Object? value) {
  if (value is List) return value.map(_asMap).toList();
  throw const FormatException('Expected a list of agent profiles.');
}

void _checkLocalVersion(Map<String, dynamic> map) {
  final version = map['version'];
  if (version is! int || version != ConfigRepository.currentSchemaVersion) {
    throw const FormatException('Unsupported GUI configuration version (expected version 3).');
  }
}

void _checkImportBundleVersion(Map<String, dynamic> map) {
  final version = map['version'];
  if (version != null && (version is! int || version != ConfigRepository.currentSchemaVersion)) {
    throw const FormatException('Unsupported GUI configuration version (expected version 3).');
  }
}

void _checkProfiles(List<AgentProfile> profiles) {
  final ids = <String>{'__signal__'};
  final nodes = <String>{};
  for (final profile in profiles) {
    if (profile.id.isEmpty ||
        profile.nodeId.isEmpty ||
        !ids.add(profile.id) ||
        !nodes.add(profile.nodeId.toLowerCase())) {
      throw const FormatException('Agent profile IDs and node IDs must be unique.');
    }
  }
}

const _agentYamlKeys = {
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
const _signalYamlKeys = {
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

const _signalJsonKeys = {..._signalYamlKeys, 'auto_start'};

void _checkAllowedKeys(Map<String, dynamic> map, Set<String> supported, {required bool isJson}) {
  final unsupported = map.keys.where((key) => !supported.contains(key));
  if (unsupported.isNotEmpty) {
    throw FormatException(
      'Unsupported ${isJson ? 'JSON' : 'YAML'} fields: ${unsupported.join(', ')}',
    );
  }
}

extension _ConfigRepositoryTransfer on ConfigRepository {
  Future<Map<String, dynamic>> _importFromFileImpl(
    String filePath, {
    void Function()? beforeApply,
    Future<String?> Function()? onPassphraseRequired,
  }) async {
    final file = File(filePath);
    final fileLength = await file.length();
    if (fileLength > ConfigRepository.maxImportFileBytes) {
      throw const FormatException('Configuration file exceeds maximum supported size (16 MiB).');
    }
    final content = await file.readAsString();
    final isJson = p.extension(filePath).toLowerCase() == '.json';
    final Object? raw;
    try {
      raw = isJson ? jsonDecode(content) : loadYaml(content);
    } on YamlException catch (error) {
      throw FormatException('Invalid YAML near line ${(error.span?.start.line ?? 0) + 1}.');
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
        effectiveRaw = await ConfigCryptoService.decryptEnvelope(envelope, passphrase);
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
      final incoming = upstream ? AgentProfile.fromUpstreamMap(map) : AgentProfile.fromJson(map);
      final byId = stagedProfiles.indexWhere((profile) => profile.id == incoming.id);
      final byNode = stagedProfiles.indexWhere(
        (profile) => profile.nodeId.toLowerCase() == incoming.nodeId.toLowerCase(),
      );
      if (byId != -1 && byNode != -1 && byId != byNode) {
        throw const FormatException('An imported ID and node refer to different profiles.');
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
        signalSecret: map.containsKey('signal_secret') ? null : existing?.signalSecret,
        accessSecret: incoming.allowPublic || map.containsKey('access_secret')
            ? null
            : existing?.accessSecret,
        turnPass: map.containsKey('turn_pass') ? null : existing?.turnPass,
        proxy: map.containsKey('proxy') || map.containsKey('proxy_url') ? null : existing?.proxy,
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
      final rawAutoStart = map['auto_start'];
      if (rawAutoStart != null && rawAutoStart is! bool) {
        throw const FormatException('auto_start must be a boolean.');
      }
      final result = SignalServerConfig.fromUpstreamMap(map);
      if (rawAutoStart is bool) {
        result.autoStart = rawAutoStart;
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

    try {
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
            _checkAllowedKeys(map, _agentYamlKeys, isJson: effectiveIsJson);
            if (map.containsKey('ready_file')) ignoredReadyFile = true;
            mergeProfile(map, upstream: true);
          }
        } else if (map.containsKey('addr')) {
          type = 'upstream_signal';
          _checkAllowedKeys(
            map,
            effectiveIsJson ? _signalJsonKeys : _signalYamlKeys,
            isJson: effectiveIsJson,
          );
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
    } on TypeError {
      throw FormatException(
        AppI18n().pick(
          '配置文件包含类型错误的字段，请检查内容后重试。',
          'Configuration contains fields with invalid types; please check the file and try again.',
        ),
      );
    } on ArgumentError {
      throw FormatException(
        AppI18n().pick(
          '配置文件包含无效的参数值，请检查内容后重试。',
          'Configuration contains invalid parameter values; please check the file and try again.',
        ),
      );
    }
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
