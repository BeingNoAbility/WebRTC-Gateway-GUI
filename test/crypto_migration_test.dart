import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:webrtc_gateway_gui/core/i18n.dart';
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/models/issued_share_record.dart';
import 'package:webrtc_gateway_gui/models/signal_profile.dart';
import 'package:webrtc_gateway_gui/services/config_crypto_service.dart';
import 'package:webrtc_gateway_gui/services/config_repository.dart';
import 'package:yaml/yaml.dart';

void main() {
  tearDown(() => AppI18n().setLocale('zh'));

  group('Credential Storage, Encrypted Migration & DPAPI Security Tests', () {
    test(
      'ConfigCryptoService real default Argon2id(19456, 2, 1) round-trips and enforces auth & AAD',
      () async {
        final payload = <String, dynamic>{
          'version': 3,
          'signal': {'addr': '127.0.0.1:8888', 'signal_secret': 'cluster-secret-0123456789'},
          'agents': [
            {'id': 'agent_1', 'node_id': 'nas', 'access_secret': 'visitor-pass-123'},
          ],
        };
        const pass = 'Correct-Horse-42!';

        // Real production Argon2id(19456, 2, 1) parameters
        final encryptedJson = await ConfigCryptoService.encryptBundleMap(payload, pass);
        final envelope = jsonDecode(encryptedJson) as Map<String, dynamic>;
        expect(envelope['format'], ConfigCryptoService.envelopeFormat);
        expect(envelope['version'], 1);
        expect(envelope['kdf'], 'argon2id');
        expect(envelope['cipher'], 'aes-256-gcm');
        final kdfParams = envelope['kdf_params'] as Map<String, dynamic>;
        expect(kdfParams['memory_kib'], 19456);
        expect(kdfParams['iterations'], 2);
        expect(kdfParams['parallelism'], 1);
        expect(encryptedJson, isNot(contains('cluster-secret-0123456789')));
        expect(encryptedJson, isNot(contains('visitor-pass-123')));

        final decrypted = await ConfigCryptoService.decryptBundleJson(encryptedJson, pass);
        expect(decrypted, equals(payload));

        // Wrong passphrase & untrimmed whitespace mismatch must fail auth
        await expectLater(
          ConfigCryptoService.decryptBundleJson(encryptedJson, 'Wrong-Pass-99!'),
          throwsA(isA<EncryptedConfigAuthException>()),
        );
        await expectLater(
          ConfigCryptoService.decryptBundleJson(encryptedJson, ' $pass '),
          throwsA(isA<EncryptedConfigAuthException>()),
        );
        await expectLater(
          ConfigCryptoService.decryptBundleJson(encryptedJson, ''),
          throwsA(isA<EncryptedConfigAuthException>()),
        );

        // Tamper ciphertext
        final badCt = Map<String, dynamic>.from(envelope);
        final ctBytes = base64Decode(badCt['ciphertext'] as String);
        ctBytes[0] ^= 0xFF;
        badCt['ciphertext'] = base64Encode(ctBytes);
        await expectLater(
          ConfigCryptoService.decryptBundleMap(badCt, pass),
          throwsA(isA<EncryptedConfigAuthException>()),
        );

        // Tamper MAC
        final badMac = Map<String, dynamic>.from(envelope);
        final macBytes = base64Decode(badMac['mac'] as String);
        macBytes[0] ^= 0x01;
        badMac['mac'] = base64Encode(macBytes);
        await expectLater(
          ConfigCryptoService.decryptBundleMap(badMac, pass),
          throwsA(isA<EncryptedConfigAuthException>()),
        );

        // Tamper kdf_params (valid bounds, triggers AAD + key mismatch)
        final badKdf = Map<String, dynamic>.from(envelope);
        badKdf['kdf_params'] = {'memory_kib': 8192, 'iterations': 1, 'parallelism': 1};
        await expectLater(
          ConfigCryptoService.decryptBundleMap(badKdf, pass),
          throwsA(isA<EncryptedConfigAuthException>()),
        );
      },
    );

    test('ConfigCryptoService validates export passphrases, DoS bounds, YamlMap, and inner payload rules', () async {
      // Passphrase validation: no silent trim, rune count >= 8
      expect(ConfigCryptoService.validateExportPassphrase(''), isNotNull);
      expect(ConfigCryptoService.validateExportPassphrase('1234567'), isNotNull);
      expect(
        ConfigCryptoService.validateExportPassphrase('🔐🔐🔐🔐'),
        isNotNull,
      ); // 4 runes (8 UTF-16 code units)
      expect(ConfigCryptoService.validateExportPassphrase(' validpass'), isNotNull);
      expect(ConfigCryptoService.validateExportPassphrase('validpass\t'), isNotNull);
      expect(ConfigCryptoService.validateExportPassphrase('validpass'), isNull);
      expect(ConfigCryptoService.validateExportPassphrase('🔐🔐🔐🔐🔐🔐🔐🔐'), isNull);

      await expectLater(
        ConfigCryptoService.encryptBundleMap(
          {'version': 3},
          ' short ',
          kdfParams: Argon2idParams.fastTestParams,
        ),
        throwsFormatException,
      );

      final validJson = await ConfigCryptoService.encryptBundleMap(
        {'version': 3, 'settings': <String, dynamic>{}},
        'test-passphrase-1',
        kdfParams: Argon2idParams.fastTestParams,
      );
      final validMap = jsonDecode(validJson) as Map<String, dynamic>;

      // YamlMap compatibility (outer + nested kdf_params)
      final yamlEnvelope = loadYaml(validJson) as YamlMap;
      final decryptedFromYaml = await ConfigCryptoService.decryptBundleMap(
        yamlEnvelope,
        'test-passphrase-1',
      );
      expect(decryptedFromYaml['version'], 3);

      // DoS / type / size rejections (pre-decryption)
      Map<String, dynamic> mutate(void Function(Map<String, dynamic>) fn) {
        final copy = Map<String, dynamic>.from(validMap);
        copy['kdf_params'] = Map<String, dynamic>.from(
          validMap['kdf_params'] as Map<String, dynamic>,
        );
        fn(copy);
        return copy;
      }

      final invalidEnvelopes = <String, Map<String, dynamic>>{
        'product_exceeded_65536x3': mutate((m) {
          (m['kdf_params'] as Map<String, dynamic>)['memory_kib'] = 65536;
          (m['kdf_params'] as Map<String, dynamic>)['iterations'] = 3;
        }),
        'product_exceeded_32768x5': mutate((m) {
          (m['kdf_params'] as Map<String, dynamic>)['memory_kib'] = 32768;
          (m['kdf_params'] as Map<String, dynamic>)['iterations'] = 5;
        }),
        'memory_too_low': mutate((m) {
          (m['kdf_params'] as Map<String, dynamic>)['memory_kib'] = 4096;
        }),
        'memory_too_high': mutate((m) {
          (m['kdf_params'] as Map<String, dynamic>)['memory_kib'] = 65537;
        }),
        'iterations_too_high': mutate((m) {
          (m['kdf_params'] as Map<String, dynamic>)['iterations'] = 7;
        }),
        'parallelism_too_high': mutate((m) {
          (m['kdf_params'] as Map<String, dynamic>)['parallelism'] = 5;
        }),
        'float_memory': mutate((m) {
          (m['kdf_params'] as Map<String, dynamic>)['memory_kib'] = 19456.5;
        }),
        'float_version': mutate((m) {
          m['version'] = 1.0;
        }),
        'empty_ciphertext': mutate((m) {
          m['ciphertext'] = '';
        }),
        'oversized_ciphertext': mutate((m) {
          m['ciphertext'] = 'A' * (ConfigCryptoService.maxCiphertextBase64Length + 1);
        }),
        'bad_salt_len': mutate((m) {
          m['salt'] = base64Encode(Uint8List(8));
        }),
        'bad_nonce_len': mutate((m) {
          m['nonce'] = base64Encode(Uint8List(16));
        }),
        'bad_mac_len': mutate((m) {
          m['mac'] = base64Encode(Uint8List(12));
        }),
      };

      for (final entry in invalidEnvelopes.entries) {
        expect(
          () => ConfigCryptoService.parseAndValidateEnvelope(entry.value),
          throwsA(isA<EncryptedConfigFormatException>()),
          reason: 'Envelope should be rejected: ${entry.key}',
        );
      }

      // Craft raw AEAD envelopes carrying forbidden inner payloads to verify post-decrypt checks
      Future<Map<String, dynamic>> craftRawEnvelope(List<int> rawPlaintext) async {
        final salt = Uint8List.fromList(List<int>.generate(16, (i) => i + 3));
        final nonce = Uint8List.fromList(List<int>.generate(12, (i) => i + 7));
        const params = Argon2idParams.fastTestParams;
        final kdf = Argon2id(
          memory: params.memoryKib,
          iterations: params.iterations,
          parallelism: params.parallelism,
          hashLength: 32,
        );
        final key = await kdf.deriveKey(
          secretKey: SecretKey(utf8.encode('test-passphrase-1')),
          nonce: salt,
        );
        final aad = utf8.encode(
          ConfigCryptoService.buildAadString(
            memoryKib: params.memoryKib,
            iterations: params.iterations,
            parallelism: params.parallelism,
          ),
        );
        final box = await AesGcm.with256bits().encrypt(
          rawPlaintext,
          secretKey: key,
          nonce: nonce,
          aad: aad,
        );
        return {
          'format': ConfigCryptoService.envelopeFormat,
          'version': 1,
          'kdf': 'argon2id',
          'kdf_params': {
            'memory_kib': params.memoryKib,
            'iterations': params.iterations,
            'parallelism': params.parallelism,
          },
          'cipher': 'aes-256-gcm',
          'salt': base64Encode(salt),
          'nonce': base64Encode(nonce),
          'ciphertext': base64Encode(box.cipherText),
          'mac': base64Encode(box.mac.bytes),
        };
      }

      // Inner nested encrypted envelope rejected
      final nestedEnv = await craftRawEnvelope(utf8.encode(validJson));
      await expectLater(
        ConfigCryptoService.decryptBundleMap(nestedEnv, 'test-passphrase-1'),
        throwsA(isA<EncryptedConfigFormatException>()),
      );

      // Inner protected_secrets rejected
      final dpapiInner = await craftRawEnvelope(
        utf8.encode(
          jsonEncode({
            'version': 3,
            'protected_secrets': {'scheme': 'windows-dpapi-v1', 'blob': 'AA=='},
          }),
        ),
      );
      await expectLater(
        ConfigCryptoService.decryptBundleMap(dpapiInner, 'test-passphrase-1'),
        throwsA(isA<EncryptedConfigFormatException>()),
      );

      // Inner non-object JSON & invalid UTF-8 rejected
      final listInner = await craftRawEnvelope(utf8.encode('[1, 2, 3]'));
      await expectLater(
        ConfigCryptoService.decryptBundleMap(listInner, 'test-passphrase-1'),
        throwsA(isA<EncryptedConfigFormatException>()),
      );
      final badUtf8Inner = await craftRawEnvelope(const [0xFF, 0xFE, 0xFD]);
      await expectLater(
        ConfigCryptoService.decryptBundleMap(badUtf8Inner, 'test-passphrase-1'),
        throwsA(isA<EncryptedConfigFormatException>()),
      );
    });

    test('hasProxyCredentials fails closed and toYamlString(includeSecrets: true) avoids conflicts & leaks', () {
      for (final withCreds in [
        'socks5://user:pass@127.0.0.1:1080',
        'http://token@proxy.local:8080',
        'http://@127.0.0.1:8080',
        'http://user:p@ss@127.0.0.1:8080',
        'http://user:pass@bad host:8080',
        'user:pass@127.0.0.1:8080',
      ]) {
        final p = AgentProfile(id: 'a', name: 'A', proxy: withCreds);
        expect(p.hasProxyCredentials, isTrue, reason: 'Should detect creds in $withCreds');
        expect(p.toJson(includeSecrets: false).containsKey('proxy'), isFalse);
        expect(
          (loadYaml(p.toYamlString(includeSecrets: false)) as YamlMap).containsKey('proxy_url'),
          isFalse,
        );
      }

      for (final withoutCreds in [
        '',
        'http://127.0.0.1:8080',
        'socks5://[::1]:1080',
        'http://127.0.0.1:8080/path@safe',
      ]) {
        final p = AgentProfile(id: 'a', name: 'A', proxy: withoutCreds);
        expect(p.hasProxyCredentials, isFalse, reason: 'No creds in $withoutCreds');
        expect(p.toJson(includeSecrets: false)['proxy'], withoutCreds);
      }

      // includeLocalPaths split preserves custom_binary_path on DPAPI write while omitting on export
      final localAgent = AgentProfile(
        id: 'p1',
        name: 'Node',
        accessSecret: 'visitor-secret-1',
        allowPublic: true, // conflicting draft state
        turnUrl: '', // TURN disabled
        turnUser: 'stale-turn-user',
        turnPass: 'stale-turn-pass',
        customBinaryPath: '/opt/custom/agent',
        proxy: 'socks5://u:p@127.0.0.1:1080',
      );
      final dpapiOuter = localAgent.toJson(includeSecrets: false, includeLocalPaths: true);
      expect(dpapiOuter['custom_binary_path'], '/opt/custom/agent');
      expect(dpapiOuter.containsKey('access_secret'), isFalse);
      expect(dpapiOuter.containsKey('proxy'), isFalse);

      final exportPlain = localAgent.toJson(includeSecrets: true, includeLocalPaths: false);
      expect(exportPlain.containsKey('custom_binary_path'), isFalse);
      expect(exportPlain['access_secret'], 'visitor-secret-1');
      expect(exportPlain['proxy'], 'socks5://u:p@127.0.0.1:1080');

      // Agent toYamlString(includeSecrets: true): no allow_public+access_secret conflict, no stale TURN leak
      final agentYaml = loadYaml(localAgent.toYamlString(includeSecrets: true)) as YamlMap;
      expect(agentYaml['access_secret'], 'visitor-secret-1');
      expect(agentYaml.containsKey('allow_public'), isFalse);
      expect(agentYaml.containsKey('turn_user'), isFalse);
      expect(agentYaml.containsKey('turn_pass'), isFalse);
      expect(agentYaml['proxy_url'], 'socks5://u:p@127.0.0.1:1080');

      final turnAgent = localAgent.copyWith(turnUrl: 'turn:relay.example.com:3478');
      final turnYaml = loadYaml(turnAgent.toYamlString(includeSecrets: true)) as YamlMap;
      expect(turnYaml['turn_url'], 'turn:relay.example.com:3478');
      expect(turnYaml['turn_user'], 'stale-turn-user');
      expect(turnYaml['turn_pass'], 'stale-turn-pass');

      // Signal toYamlString(includeSecrets: true): omits signal_secret when allowAnonymousAgents == true
      final anonSignal = SignalServerConfig(
        allowAnonymousAgents: true,
        signalSecret: 'stale-cluster-secret-0123456789',
      );
      final anonYaml = loadYaml(anonSignal.toYamlString(includeSecrets: true)) as YamlMap;
      expect(anonYaml['allow_anonymous_agents'], isTrue);
      expect(anonYaml.containsKey('signal_secret'), isFalse);

      final authSignal = SignalServerConfig(
        allowAnonymousAgents: false,
        signalSecret: 'real-cluster-secret-0123456789',
      );
      final authYaml = loadYaml(authSignal.toYamlString(includeSecrets: true)) as YamlMap;
      expect(authYaml['signal_secret'], 'real-cluster-secret-0123456789');
    });

    test('Encrypted bundle export/import round-trips all secrets, rejects DPAPI files & >16MiB, and preserves draft Signal config', () async {
      final srcDir = Directory.systemTemp.createTempSync('wg_export_src_');
      final dstDir = Directory.systemTemp.createTempSync('wg_export_dst_');
      addTearDown(() {
        if (srcDir.existsSync()) srcDir.deleteSync(recursive: true);
        if (dstDir.existsSync()) dstDir.deleteSync(recursive: true);
      });

      final srcRepo = ConfigRepository(baseDirOverride: srcDir);
      await srcRepo.init();
      srcRepo.updateSignalConfig(
        SignalServerConfig(
          addr: '0.0.0.0:9888',
          dev: false,
          allowAnonymousAgents: true, // draft conflicting state with signalSecret
          signalSecret: 'draft-cluster-secret-0123456789',
        ),
      );
      srcRepo.updateProfile(
        srcRepo.profiles.single.copyWith(
          signalSecret: 'agent-sig-secret-0123456789',
          accessSecret: 'agent-visitor-secret',
          turnUrl: 'turn:relay.example.com:3478',
          turnUser: 'turn-u',
          turnPass: 'turn-p-secret',
          proxy: 'socks5://puser:ppass@127.0.0.1:1080',
          customBinaryPath: '/local/only/agent',
        ),
      );
      srcRepo.recordIssuedShare(
        IssuedShareRecord(
          id: 'share-jti-1',
          profileId: 'default_home',
          nodeId: 'homeserver',
          url: 'https://portal.example.com/#homeserver?pk=abc&cap=secret-token',
          createdAt: DateTime.utc(2026, 12, 10),
          expiresAt: DateTime.utc(2026, 12, 20),
        ),
      );
      await srcRepo.flush();

      // Plaintext export with secrets still omits issued_shares and custom_binary_path and applies 0600 on POSIX
      final plainWithSecretsPath = p.join(srcDir.path, 'plain_secrets.json');
      await srcRepo.exportAllToFile(plainWithSecretsPath, includeSecrets: true);
      final plainText = await File(plainWithSecretsPath).readAsString();
      final plainDecoded = jsonDecode(plainText) as Map<String, dynamic>;
      expect(plainDecoded['version'], 3);
      expect(plainText, contains('agent-visitor-secret'));
      expect(plainText, contains('draft-cluster-secret-0123456789'));
      expect(plainText, isNot(contains('share-jti-1')));
      expect(plainText, isNot(contains('secret-token')));
      expect(plainText, isNot(contains('/local/only/agent')));
      if (!Platform.isWindows) {
        final stat = await File(plainWithSecretsPath).stat();
        expect(stat.mode & 0x1ff, 0x180);
      }

      // Encrypted migration bundle export (.enc.json)
      final encText = await srcRepo.exportEncryptedBundleJson(
        'Migration-Pass-2026!',
        kdfParams: Argon2idParams.fastTestParams,
      );
      expect(encText, isNot(contains('agent-visitor-secret')));
      expect(encText, isNot(contains('share-jti-1')));
      final encFile = File(p.join(dstDir.path, 'backup.enc.json'));
      await encFile.writeAsString(encText);

      // Also test YAML extension holding encrypted envelope (YamlMap compatibility)
      final encYamlFile = File(p.join(dstDir.path, 'backup.yaml'));
      await encYamlFile.writeAsString(encText);

      final dstRepo = ConfigRepository(baseDirOverride: dstDir);
      await dstRepo.init();

      // Cancel leaves destination untouched
      final cancelSummary = await dstRepo.importFromFile(
        encFile.path,
        onPassphraseRequired: () async => null,
      );
      expect(cancelSummary['cancelled'], isTrue);
      expect(dstRepo.profiles.single.accessSecret, isEmpty);

      // Wrong passphrase throws EncryptedConfigAuthException and leaves destination untouched
      await expectLater(
        dstRepo.importFromFile(encFile.path, onPassphraseRequired: () async => 'wrong-passphrase'),
        throwsA(isA<EncryptedConfigAuthException>()),
      );
      expect(dstRepo.profiles.single.accessSecret, isEmpty);

      // Correct passphrase restores all credentials + draft Signal config, omitting local path & issued shares
      final okSummary = await dstRepo.importFromFile(
        encYamlFile.path,
        onPassphraseRequired: () async => 'Migration-Pass-2026!',
      );
      expect(okSummary['agents'], 1);
      expect(okSummary['signal'], isTrue);
      expect(okSummary['encrypted'], isTrue);
      expect(dstRepo.signalConfig.addr, '0.0.0.0:9888');
      expect(dstRepo.signalConfig.allowAnonymousAgents, isTrue);
      expect(dstRepo.signalConfig.signalSecret, 'draft-cluster-secret-0123456789');
      final imported = dstRepo.profiles.single;
      expect(imported.signalSecret, 'agent-sig-secret-0123456789');
      expect(imported.accessSecret, 'agent-visitor-secret');
      expect(imported.turnPass, 'turn-p-secret');
      expect(imported.proxy, 'socks5://puser:ppass@127.0.0.1:1080');
      expect(imported.customBinaryPath, isNull);
      expect(dstRepo.issuedShares, isEmpty);

      // Clean-slate: version 2 bundle import must be rejected
      final v2Bundle = File(p.join(dstDir.path, 'legacy_v2.json'));
      await v2Bundle.writeAsString(jsonEncode({'version': 2, 'agents': <Object>[]}));
      await expectLater(dstRepo.importFromFile(v2Bundle.path), throwsFormatException);

      // Direct import of a DPAPI file containing protected_secrets must be rejected
      final dpapiFile = File(p.join(dstDir.path, 'dpapi_local.json'));
      await dpapiFile.writeAsString(
        jsonEncode({
          'version': 3,
          'agents': <Object>[],
          'protected_secrets': {'scheme': 'windows-dpapi-v1', 'blob': 'AAAA'},
        }),
      );
      await expectLater(dstRepo.importFromFile(dpapiFile.path), throwsFormatException);

      // Oversized (>16 MiB) file must be rejected before reading
      final hugeFile = File(p.join(dstDir.path, 'huge.json'));
      final raf = await hugeFile.open(mode: FileMode.write);
      await raf.setPosition(ConfigRepository.maxImportFileBytes);
      await raf.writeByte(0x20);
      await raf.close();
      await expectLater(dstRepo.importFromFile(hugeFile.path), throwsFormatException);
    });
  });
}
