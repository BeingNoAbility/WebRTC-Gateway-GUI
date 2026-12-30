part of 'config_repository.dart';

List<IssuedShareRecord> _parseIssuedShares(Object? raw) => raw is List
    ? raw
          .whereType<Map<dynamic, dynamic>>()
          .map((m) => IssuedShareRecord.fromJson(Map<String, dynamic>.from(m)))
          .where((r) => r.id.isNotEmpty && r.profileId.isNotEmpty)
          .toList()
    : <IssuedShareRecord>[];

extension _ConfigRepositorySecrets on ConfigRepository {
  List<Map<String, dynamic>> _mergeProtectedAgentMaps(
    List<Map<String, dynamic>> rawAgentMaps,
    Map<String, Map<String, String>> agentSecrets,
  ) {
    return rawAgentMaps.map((agentMap) {
      final merged = Map<String, dynamic>.from(agentMap)
        ..remove('signal_secret')
        ..remove('access_secret')
        ..remove('turn_pass');
      final outerProxy = merged['proxy'];
      if (outerProxy is String &&
          AgentProfile(id: '', name: '', proxy: outerProxy).hasProxyCredentials) {
        merged.remove('proxy');
      }
      final id = merged['id'];
      if (id is String) {
        final sec = agentSecrets[id];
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
  }

  Map<String, dynamic> _buildProtectedPayload() {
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
      if (_issuedShares.isNotEmpty) 'issued_shares': _issuedShares.map((r) => r.toJson()).toList(),
    };
    final secretBytes = utf8.encode(jsonEncode(secretEnvelope));
    final Uint8List protectedBlob;
    try {
      protectedBlob = _protector.protect(secretBytes);
    } finally {
      secretBytes.fillRange(0, secretBytes.length, 0);
    }
    outer['protected_secrets'] = {'scheme': _protector.scheme, 'blob': base64Encode(protectedBlob)};
    return outer;
  }

  ({String signalSecret, Map<String, Map<String, String>> agentSecrets, List<dynamic>? rawShares})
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
          for (final field in const ['signal_secret', 'access_secret', 'turn_pass', 'proxy']) {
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
}
