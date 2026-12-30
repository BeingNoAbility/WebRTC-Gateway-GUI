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
import 'package:webrtc_gateway_gui/services/secret_protector.dart';

final class _FakeDpapiProtector implements SecretProtector {
  @override
  final String scheme;
  bool failProtect = false;
  bool failUnprotect;

  _FakeDpapiProtector({
    this.scheme = WindowsDpapiProtector.dpapiScheme,
    this.failUnprotect = false,
  });

  @override
  bool get isActive => true;

  @override
  Uint8List protect(Uint8List plaintext) {
    if (failProtect) {
      throw const SecretProtectionException('Simulated protect failure');
    }
    final out = Uint8List(plaintext.length + 4);
    out[0] = 0x44;
    out[1] = 0x50;
    out[2] = 0x41;
    out[3] = 0x50;
    for (var i = 0; i < plaintext.length; i++) {
      out[i + 4] = plaintext[i] ^ 0xA5;
    }
    return out;
  }

  @override
  Uint8List unprotect(Uint8List ciphertext) {
    if (failUnprotect) {
      throw const SecretProtectionException('Simulated unprotect failure');
    }
    if (ciphertext.length < 4 ||
        ciphertext[0] != 0x44 ||
        ciphertext[1] != 0x50 ||
        ciphertext[2] != 0x41 ||
        ciphertext[3] != 0x50) {
      throw const SecretProtectionException('Corrupted fake DPAPI header');
    }
    final out = Uint8List(ciphertext.length - 4);
    for (var i = 0; i < out.length; i++) {
      out[i] = ciphertext[i + 4] ^ 0xA5;
    }
    return out;
  }
}

void main() {
  tearDown(() => AppI18n().setLocale('zh'));

  group('DPAPI Credential Storage Security Tests', () {
    test('DPAPI envelope protocol persists version 3 with zero plaintext secrets, enforces fail-closed lock, and recovers cleanly', () async {
      final dir = Directory.systemTemp.createTempSync('wg_dpapi_proto_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      final protector = _FakeDpapiProtector();
      final repo = ConfigRepository(baseDirOverride: dir, secretProtector: protector);
      await repo.init();
      expect(repo.credentialStorageMode, CredentialStorageMode.windowsDpapi);
      expect(repo.isWriteDisabled, isFalse);

      repo.updateSignalConfig(
        SignalServerConfig(addr: '127.0.0.1:8899', signalSecret: 'dpapi-signal-secret-0123456789'),
      );
      repo.updateProfile(
        repo.profiles.single.copyWith(
          signalSecret: 'dpapi-agent-sig-0123456789',
          accessSecret: 'dpapi-visitor-secret',
          turnPass: 'dpapi-turn-pass',
          proxy: 'socks5://user:dpapi-proxy-pass@127.0.0.1:1080',
          customBinaryPath: r'C:\Tools\agent.exe',
        ),
      );
      repo.addProfile(
        AgentProfile(
          id: 'plain_proxy_node',
          name: 'Plain Proxy Node',
          nodeId: 'plain-proxy',
          proxy: 'socks5://127.0.0.1:1080',
        ),
      );
      repo.recordIssuedShare(
        IssuedShareRecord(
          id: 'dpapi-share-jti',
          profileId: 'default_home',
          nodeId: 'homeserver',
          url: 'https://portal.example.com/#homeserver?pk=abc&cap=dpapi-bearer-secret',
          createdAt: DateTime.utc(2026, 12, 10),
          expiresAt: DateTime.utc(2026, 12, 20),
        ),
      );
      await repo.flush();

      // Inspect on-disk JSON: version 3 + protected_secrets, ZERO plaintext secrets, retains customBinaryPath & plain proxy
      final cfgFile = File(p.join(dir.path, 'webrtc_gateway_config.json'));
      final rawOnDisk = await cfgFile.readAsString();
      final diskJson = jsonDecode(rawOnDisk) as Map<String, dynamic>;
      expect(diskJson['version'], 3);
      expect(diskJson.containsKey('protected_secrets'), isTrue);
      expect(diskJson.containsKey('issued_shares'), isFalse);
      expect(rawOnDisk, isNot(contains('dpapi-signal-secret-0123456789')));
      expect(rawOnDisk, isNot(contains('dpapi-agent-sig-0123456789')));
      expect(rawOnDisk, isNot(contains('dpapi-visitor-secret')));
      expect(rawOnDisk, isNot(contains('dpapi-turn-pass')));
      expect(rawOnDisk, isNot(contains('dpapi-proxy-pass')));
      expect(rawOnDisk, isNot(contains('dpapi-bearer-secret')));
      expect(rawOnDisk, contains('socks5://127.0.0.1:1080'));
      expect(rawOnDisk, contains(r'C:\\Tools\\agent.exe'));

      // Reload with matching protector restores all fields intact (including plain proxy + customBinaryPath + issuedShares)
      final reloaded = ConfigRepository(
        baseDirOverride: dir,
        secretProtector: _FakeDpapiProtector(),
      );
      await reloaded.init();
      expect(reloaded.lastLoadError, isNull);
      expect(reloaded.isWriteDisabled, isFalse);
      expect(reloaded.signalConfig.signalSecret, 'dpapi-signal-secret-0123456789');
      final home = reloaded.getById('default_home')!;
      expect(home.signalSecret, 'dpapi-agent-sig-0123456789');
      expect(home.accessSecret, 'dpapi-visitor-secret');
      expect(home.turnPass, 'dpapi-turn-pass');
      expect(home.proxy, 'socks5://user:dpapi-proxy-pass@127.0.0.1:1080');
      expect(home.customBinaryPath, r'C:\Tools\agent.exe');
      final plainProxyNode = reloaded.getById('plain_proxy_node')!;
      expect(plainProxyNode.proxy, 'socks5://127.0.0.1:1080');
      expect(reloaded.issuedSharesFor('default_home').single.id, 'dpapi-share-jti');

      // protect() failure during save must NOT fall back to plaintext or clobber existing file
      final failingSaveProtector = _FakeDpapiProtector();
      final saveFailRepo = ConfigRepository(
        baseDirOverride: dir,
        secretProtector: failingSaveProtector,
      );
      await saveFailRepo.init();
      failingSaveProtector.failProtect = true;
      saveFailRepo.updateProfile(
        saveFailRepo.getById('default_home')!.copyWith(accessSecret: 'must-never-leak-plaintext'),
      );
      await saveFailRepo.flush();
      expect(saveFailRepo.lastSaveError, isNotNull);
      final afterFailedSave = await cfgFile.readAsString();
      expect(afterFailedSave, rawOnDisk);
      expect(afterFailedSave, isNot(contains('must-never-leak-plaintext')));

      // Export an encrypted backup before testing cross-machine failure & recovery
      final recoveryBackup = File(p.join(dir.path, 'recovery.enc.json'));
      await recoveryBackup.writeAsString(
        await reloaded.exportEncryptedBundleJson(
          'Recovery-Pass-2026!',
          kdfParams: Argon2idParams.fastTestParams,
        ),
      );

      // 1. Cross-machine DPAPI unprotect() failure -> read-only lock, zero backup spam across restarts
      for (var attempt = 0; attempt < 2; attempt++) {
        final locked = ConfigRepository(
          baseDirOverride: dir,
          secretProtector: _FakeDpapiProtector(failUnprotect: true),
        );
        await locked.init();
        expect(locked.isWriteDisabled, isTrue);
        expect(locked.lastLoadError, isNotNull);
        await locked.save(); // must be no-op
      }
      expect(await cfgFile.readAsString(), rawOnDisk);
      expect(
        dir.listSync().whereType<File>().where((f) => p.basename(f.path).contains('.unreadable-')),
        isEmpty,
      );

      // 2. Mode mismatch & scheme mismatch -> read-only lock, zero backup spam
      final wrongSchemeRepo = ConfigRepository(
        baseDirOverride: dir,
        secretProtector: _FakeDpapiProtector(scheme: 'windows-dpapi-v99'),
      );
      await wrongSchemeRepo.init();
      expect(wrongSchemeRepo.isWriteDisabled, isTrue);
      expect(wrongSchemeRepo.lastLoadError, isNotNull);

      final nonDpapiRepo = ConfigRepository(
        baseDirOverride: dir,
        secretProtector: const NoopSecretProtector(),
      );
      await nonDpapiRepo.init();
      expect(nonDpapiRepo.isWriteDisabled, isTrue);
      expect(nonDpapiRepo.lastLoadError, isNotNull);
      expect(
        dir.listSync().whereType<File>().where((f) => p.basename(f.path).contains('.unreadable-')),
        isEmpty,
      );

      // 3. Recovery via importFromFile backs up original, re-enables saving, and writes fresh DPAPI config
      final recoverViaImport = ConfigRepository(
        baseDirOverride: dir,
        secretProtector: _FakeDpapiProtector(failUnprotect: true),
      );
      await recoverViaImport.init();
      expect(recoverViaImport.isWriteDisabled, isTrue);
      await recoverViaImport.importFromFile(
        recoveryBackup.path,
        onPassphraseRequired: () async => 'Recovery-Pass-2026!',
      );
      expect(recoverViaImport.isWriteDisabled, isFalse);
      expect(recoverViaImport.lastLoadError, isNull);
      expect(recoverViaImport.getById('default_home')!.accessSecret, 'dpapi-visitor-secret');
      final backupsAfterImport = dir
          .listSync()
          .whereType<File>()
          .where((f) => p.basename(f.path).contains('.unreadable-'))
          .toList();
      expect(backupsAfterImport.length, 1);
      expect(await backupsAfterImport.single.readAsString(), rawOnDisk);

      // 4. Mode mismatch reverse: plaintext v3 file loaded under active DPAPI -> read-only lock -> resetUnreadableConfig() recovers
      await cfgFile.writeAsString(
        jsonEncode({
          'version': 3,
          'agents': [AgentProfile(id: 'a1', name: 'A1').toJson()],
        }),
      );
      final missingDpapiRepo = ConfigRepository(
        baseDirOverride: dir,
        secretProtector: _FakeDpapiProtector(),
      );
      await missingDpapiRepo.init();
      expect(missingDpapiRepo.isWriteDisabled, isTrue);
      expect(missingDpapiRepo.lastLoadError, isNotNull);

      await missingDpapiRepo.resetUnreadableConfig();
      expect(missingDpapiRepo.isWriteDisabled, isFalse);
      expect(missingDpapiRepo.lastLoadError, isNull);
      expect(missingDpapiRepo.profiles.single.id, 'default_home');
      final resetDiskJson = jsonDecode(await cfgFile.readAsString()) as Map<String, dynamic>;
      expect(resetDiskJson['version'], 3);
      expect(resetDiskJson.containsKey('protected_secrets'), isTrue);

      // 5. inMemory mode never touches Win32 FFI and reports accurate storage mode
      final memRepo = ConfigRepository(inMemory: true);
      await memRepo.init();
      expect(
        memRepo.credentialStorageMode,
        Platform.isWindows
            ? CredentialStorageMode.portablePlaintext
            : CredentialStorageMode.posixFilePermissions,
      );
    });

    test('DPAPI init strips unauthenticated outer secrets, malformed-JSON recovery clears lastLoadError, and non-4p Argon2id memory_kib interoperates', () async {
      // 1. Protocol-relative proxy with '@' in authority fails closed
      expect(
        AgentProfile(id: 'pr', name: 'PR', proxy: '//@127.0.0.1:8080').hasProxyCredentials,
        isTrue,
      );

      // 2. DPAPI active load must ignore unauthenticated secrets smuggled in outer JSON
      final dpapiDir = Directory.systemTemp.createTempSync('wg_dpapi_smuggle_');
      addTearDown(() {
        if (dpapiDir.existsSync()) dpapiDir.deleteSync(recursive: true);
      });
      final fakeProtector = _FakeDpapiProtector();
      final sealedEmpty = base64Encode(
        fakeProtector.protect(
          Uint8List.fromList(
            utf8.encode(
              jsonEncode({'version': 1, 'signal_secret': '', 'agents': <String, dynamic>{}}),
            ),
          ),
        ),
      );
      await File(p.join(dpapiDir.path, 'webrtc_gateway_config.json')).writeAsString(
        jsonEncode({
          'version': 3,
          'signal': {'addr': '127.0.0.1:8888', 'signal_secret': 'smuggled-signal-secret'},
          'agents': [
            {
              'id': 'a1',
              'name': 'Node',
              'node_id': 'node-1',
              'signal_secret': 'smuggled-agent-sig',
              'access_secret': 'smuggled-access',
              'turn_pass': 'smuggled-turn',
              'proxy': 'socks5://evil:pass@127.0.0.1:1080',
            },
            {
              'id': 'a2',
              'name': 'Safe Proxy Node',
              'node_id': 'node-2',
              'proxy': 'socks5://127.0.0.1:1080',
            },
          ],
          'protected_secrets': {'scheme': WindowsDpapiProtector.dpapiScheme, 'blob': sealedEmpty},
        }),
      );
      final smuggleRepo = ConfigRepository(
        baseDirOverride: dpapiDir,
        secretProtector: fakeProtector,
      );
      await smuggleRepo.init();
      expect(smuggleRepo.lastLoadError, isNull);
      expect(smuggleRepo.signalConfig.signalSecret, isEmpty);
      final a1 = smuggleRepo.getById('a1')!;
      expect(a1.signalSecret, isEmpty);
      expect(a1.accessSecret, isEmpty);
      expect(a1.turnPass, isEmpty);
      expect(a1.proxy, isEmpty);
      // Non-credentialed proxy in outer JSON is still preserved
      expect(smuggleRepo.getById('a2')!.proxy, 'socks5://127.0.0.1:1080');

      // 3. Recovering from malformed JSON (locked read-only) via importFromFile clears lastLoadError
      final corruptDir = Directory.systemTemp.createTempSync('wg_corrupt_rec_');
      addTearDown(() {
        if (corruptDir.existsSync()) corruptDir.deleteSync(recursive: true);
      });
      await File(p.join(corruptDir.path, 'webrtc_gateway_config.json'))
          .writeAsString('{"version": 3, "agents": [BROKEN');
      final corruptRepo = ConfigRepository(baseDirOverride: corruptDir);
      await corruptRepo.init();
      expect(corruptRepo.lastLoadError, isNotNull);
      expect(corruptRepo.isWriteDisabled, isTrue);

      final validImport = File(p.join(corruptDir.path, 'valid.json'));
      await validImport.writeAsString(
        jsonEncode({
          'version': 3,
          'agents': [AgentProfile(id: 'restored', name: 'Restored', nodeId: 'restored').toJson()],
        }),
      );
      await corruptRepo.importFromFile(validImport.path);
      expect(corruptRepo.isWriteDisabled, isFalse);
      expect(corruptRepo.lastLoadError, isNull);
      expect(corruptRepo.getById('restored'), isNotNull);

      // 4. Non-4p-aligned memory_kib (8193) within bounds round-trips cleanly and matches standard RFC 9106 Argon2id
      final nonAligned = await ConfigCryptoService.encryptBundleMap(
        {'version': 3, 'agents': <Object>[]},
        'NonAligned-Pass-2026!',
        kdfParams: const Argon2idParams(memoryKib: 8193, iterations: 1, parallelism: 1),
      );
      final decryptedNonAligned = await ConfigCryptoService.decryptBundleJson(
        nonAligned,
        'NonAligned-Pass-2026!',
      );
      expect(decryptedNonAligned['version'], 3);

      // Cross-check ConfigCryptoService output against independent standard Argon2id + AesGcm decryption
      final stdEnvelope = jsonDecode(
        await ConfigCryptoService.encryptBundleMap(
          {
            'version': 3,
            'settings': {'locale': 'en'},
          },
          'Interop-Pass-2026!',
          kdfParams: Argon2idParams.fastTestParams,
        ),
      ) as Map<String, dynamic>;
      final stdKdf = Argon2id(
        memory: Argon2idParams.fastTestParams.memoryKib,
        iterations: Argon2idParams.fastTestParams.iterations,
        parallelism: Argon2idParams.fastTestParams.parallelism,
        hashLength: 32,
      );
      final stdKey = await stdKdf.deriveKey(
        secretKey: SecretKey(utf8.encode('Interop-Pass-2026!')),
        nonce: base64Decode(stdEnvelope['salt'] as String),
      );
      final stdClear = await AesGcm.with256bits().decrypt(
        SecretBox(
          base64Decode(stdEnvelope['ciphertext'] as String),
          nonce: base64Decode(stdEnvelope['nonce'] as String),
          mac: Mac(base64Decode(stdEnvelope['mac'] as String)),
        ),
        secretKey: stdKey,
        aad: utf8.encode(
          ConfigCryptoService.buildAadString(
            memoryKib: Argon2idParams.fastTestParams.memoryKib,
            iterations: Argon2idParams.fastTestParams.iterations,
            parallelism: Argon2idParams.fastTestParams.parallelism,
          ),
        ),
      );
      final stdDecoded = jsonDecode(utf8.decode(stdClear)) as Map<String, dynamic>;
      expect(stdDecoded['settings'], {'locale': 'en'});
    });

    test('WindowsDpapiProtector real crypt32.dll round-trip and tamper rejection', () {
      final protector = WindowsDpapiProtector();
      expect(protector.scheme, WindowsDpapiProtector.dpapiScheme);
      expect(protector.isActive, isTrue);

      final plaintext = Uint8List.fromList(
        utf8.encode('{"signal_secret":"win-dpapi-real-secret-123456"}'),
      );
      final protected = protector.protect(plaintext);
      expect(protected, isNotEmpty);
      expect(
        utf8.decode(protected, allowMalformed: true),
        isNot(contains('win-dpapi-real-secret')),
      );

      final restored = protector.unprotect(protected);
      expect(restored, equals(plaintext));

      // Empty plaintext round-trip must not dereference null
      final emptyProtected = protector.protect(Uint8List(0));
      expect(protector.unprotect(emptyProtected), isEmpty);

      // Empty ciphertext must fail closed
      expect(() => protector.unprotect(Uint8List(0)), throwsA(isA<SecretProtectionException>()));

      // Tampered ciphertext must fail closed
      final tampered = Uint8List.fromList(protected);
      tampered[tampered.length - 1] ^= 0xFF;
      expect(() => protector.unprotect(tampered), throwsA(isA<SecretProtectionException>()));
    }, skip: !Platform.isWindows);
  });
}
