import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:webrtc_gateway_gui/core/format_utils.dart';
import 'package:webrtc_gateway_gui/core/i18n.dart';
import 'package:webrtc_gateway_gui/core/log_line_parser.dart';
import 'package:webrtc_gateway_gui/core/proxy_templates.dart';
import 'package:webrtc_gateway_gui/core/secret_utils.dart';
import 'package:webrtc_gateway_gui/core/validators.dart';
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/models/app_settings.dart';
import 'package:webrtc_gateway_gui/models/issued_share_record.dart';
import 'package:webrtc_gateway_gui/models/runtime_state.dart';
import 'package:webrtc_gateway_gui/models/signal_profile.dart';
import 'package:webrtc_gateway_gui/services/autostart_service.dart';
import 'package:webrtc_gateway_gui/services/binary_manager.dart';
import 'package:webrtc_gateway_gui/services/config_crypto_service.dart';
import 'package:webrtc_gateway_gui/services/config_repository.dart';
import 'package:webrtc_gateway_gui/services/diagnostic_service.dart';
import 'package:webrtc_gateway_gui/services/process_supervisor.dart';
import 'package:webrtc_gateway_gui/services/secret_protector.dart';
import 'package:webrtc_gateway_gui/services/single_instance_service.dart';
import 'package:webrtc_gateway_gui/services/update_service.dart';
import 'package:yaml/yaml.dart';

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

  group('WebRTC Gateway v5 configuration', () {
    test(
      'agent YAML uses the real Go schema and omits credentials by default',
      () {
        final profile = AgentProfile(
          id: 'one',
          name: 'Files',
          nodeId: 'files',
          mode: TunnelMode.dir,
          dirPath: r'C:\Users\Test\Files',
          portalUrl: 'https://portal.example.com',
          accessSecret: 'visitor-secret',
          signalSecret: 'cluster-test-secret',
          turnPass: 'relay-secret',
          stunServers: ['stun:stun.example.net:3478'],
        );
        final yaml = loadYaml(profile.toYamlString()) as YamlMap;
        expect(yaml['dir_path'], profile.dirPath);
        expect(yaml['signal_url'], profile.signalUrl);
        expect(yaml['stun_servers'], 'stun:stun.example.net:3478');
        expect(yaml.containsKey('access_secret'), isFalse);
        expect(yaml.containsKey('signal_secret'), isFalse);
        expect(yaml.containsKey('turn_pass'), isFalse);
        expect(yaml.containsKey('max_trunks'), isFalse);
        expect(profile.directPortalUrl, 'https://portal.example.com/#files');
      },
    );

    test(
      'legacy signed-only or implicit public profiles require authorization',
      () {
        final profile = AgentProfile.fromJson({
          'id': 'legacy',
          'name': 'Legacy',
          'node_id': 'legacy',
          'sign_link': '1h',
          'allow_public': true,
          'insecure': true,
        });
        expect(profile.allowPublic, isFalse);
        expect(profile.allowInsecureSignal, isFalse);
        expect(AgentProfile.fromJson({'id': 'legacy'}).allowPublic, isFalse);
        expect(
          AgentProfile.fromJson({'allow_public': true}).allowPublic,
          isTrue,
        );
      },
    );

    test('signal defaults are local and require agent authentication', () {
      final signal = SignalServerConfig();
      expect(signal.addr, '127.0.0.1:8888');
      expect(signal.dev, isTrue);
      expect(signal.allowAnonymousAgents, isFalse);
      expect(signal.portalWebUrl, 'http://127.0.0.1:8888');
      expect(
        SignalServerConfig.normalizeLoopbackHostPort('[::]:8888'),
        '127.0.0.1:8888',
      );
      expect(
        SignalServerConfig.normalizeLoopbackHostPort('[::1]:8888'),
        '[::1]:8888',
      );
      final imported = SignalServerConfig.fromUpstreamMap({
        'addr': ':8888',
        'portal_origin': 'https://portal.example.com',
        'sandbox_origin': 'https://*.sandbox.example.net',
        'static_dir': r'C:\App\dist',
        'signal_secret': 'cluster-test-secret',
      });
      expect(imported.portalWebUrl, imported.portalOrigin);
      final yaml = loadYaml(imported.toYamlString()) as YamlMap;
      expect(yaml['sandbox_origin'], imported.sandboxOrigin);
      expect(yaml['static_dir'], imported.staticDir);
      expect(yaml.containsKey('signal_secret'), isFalse);
    });

    test(
      'agent & signal models and CLI args align with upstream v5.0.0 schema',
      () {
        final staticAgent = AgentProfile(
          id: 'static_node',
          name: 'Static',
          nodeId: 'static-node',
          mode: TunnelMode.dir,
          dirPath: '/srv/static',
          ephemeralIdentity: true,
          forceRekey: true,
          hideDotfiles: false,
          fileInlineActive: true,
          followSymlinks: true,
          iceMdns: false,
          crossOriginIsolated: true,
          upstreamHost: 'ignored.in.static.mode',
          sni: 'ignored.sni',
          insecureTarget: true,
          proxy: 'socks5://127.0.0.1:1080',
        );
        final staticYaml = loadYaml(staticAgent.toYamlString()) as YamlMap;
        expect(staticYaml['ephemeral_identity'], isTrue);
        expect(staticYaml['force_rekey'], isTrue);
        expect(staticYaml['hide_dotfiles'], isFalse);
        expect(staticYaml['file_inline_active'], isTrue);
        expect(staticYaml['follow_symlinks'], isTrue);
        expect(staticYaml['ice_mdns'], isFalse);
        expect(staticYaml['cross_origin_isolated'], isTrue);
        expect(staticYaml.containsKey('identity_key'), isFalse);
        expect(staticYaml.containsKey('upstream_host'), isFalse);
        expect(staticYaml.containsKey('sni'), isFalse);
        expect(staticYaml.containsKey('insecure_target'), isFalse);
        expect(staticYaml.containsKey('proxy_url'), isFalse);

        final agentArgs = ProcessSupervisor.buildAgentArgs(
          staticAgent,
          metricsPort: 9091,
        );
        expect(agentArgs, contains('-ephemeral-identity'));
        expect(agentArgs, contains('-force-rekey'));
        expect(agentArgs, contains('-hide-dotfiles=false'));
        expect(agentArgs, contains('-file-inline-active'));
        expect(agentArgs, contains('-follow-symlinks'));
        expect(agentArgs, contains('-ice-mdns=false'));
        expect(agentArgs, contains('-cross-origin-isolated'));
        expect(agentArgs, isNot(contains('-upstream-host')));
        expect(agentArgs, isNot(contains('-sni')));
        expect(agentArgs, isNot(contains('-insecure-target')));

        final signal = SignalServerConfig(
          addr: '0.0.0.0:8888',
          dev: false,
          portalOrigin: 'https://portal.example.com',
          sandboxOrigin: 'https://*.sbx.example.com',
          allowSameSiteSandbox: true,
          allowAllOrigins: true,
          allowForceRekey: true,
          maxIpConns: 128,
          maxIpMsgs: 240,
          clientIpHeader: 'CF-Connecting-IP',
          boundKeysFile: '/var/lib/webrtc-gateway/bound-keys.json',
        );
        final signalYaml = loadYaml(signal.toYamlString()) as YamlMap;
        expect(signalYaml['allow_same_site_sandbox'], isTrue);
        expect(signalYaml['allow_all_origins'], isTrue);
        expect(signalYaml['allow_force_rekey'], isTrue);
        expect(signalYaml['max_ip_msgs'], 240);
        expect(signalYaml['client_ip_header'], 'CF-Connecting-IP');
        expect(
          signalYaml['bound_keys_file'],
          '/var/lib/webrtc-gateway/bound-keys.json',
        );

        final signalArgs = ProcessSupervisor.buildSignalArgs(signal);
        expect(signalArgs, contains('-allow-same-site-sandbox'));
        expect(signalArgs, contains('-allow-all-origins'));
        expect(signalArgs, contains('-allow-force-rekey=true'));
        expect(signalArgs, containsAllInOrder(['-max-ip-msgs', '240']));
        expect(
          signalArgs,
          containsAllInOrder(['-client-ip-header', 'CF-Connecting-IP']),
        );
      },
    );

    test(
      'fromUpstreamMap rejects mutually exclusive ephemeral_identity and identity_key',
      () {
        expect(
          () => AgentProfile.fromUpstreamMap({
            'node_id': 'conflict',
            'signal_url': 'wss://signal.example.com/ws',
            'target_url': 'http://127.0.0.1:8080',
            'ephemeral_identity': true,
            'identity_key': '/tmp/id.pem',
          }),
          throwsFormatException,
        );
      },
    );
  });
  group('ConfigRepository Atomic Persistence & Import Tests', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('webrtc_gui_repo_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('Concurrent saves serialize safely into valid JSON', () async {
      final repo = ConfigRepository(baseDirOverride: tempDir);
      await repo.init();

      for (var i = 0; i < 10; i++) {
        repo.addProfile(
          AgentProfile(id: 'node_$i', name: 'Node $i', nodeId: 'node-$i'),
        );
        repo.updateSettings(AppSettings(fontScale: 1.0 + (i * 0.02)));
      }
      await repo.flush();
      expect(repo.lastSaveError, isNull);

      final reloaded = ConfigRepository(baseDirOverride: tempDir);
      await reloaded.init();
      expect(reloaded.profiles.length, 11); // 1 default + 10 added
    });

    test('an intentionally empty profile list stays empty on reload', () async {
      final repo = ConfigRepository(baseDirOverride: tempDir);
      await repo.init();
      repo.removeProfile('default_home');
      await repo.flush();

      final reloaded = ConfigRepository(baseDirOverride: tempDir);
      await reloaded.init();
      expect(reloaded.profiles, isEmpty);
    });

    test('malformed import leaves every existing profile intact', () async {
      final repo = ConfigRepository(baseDirOverride: tempDir);
      await repo.init();
      final file = File(p.join(tempDir.path, 'invalid.json'));
      await file.writeAsString(
        jsonEncode([
          {'name': 'Changed', 'id': 'other', 'node_id': 'homeserver'},
          {'mode': 3, 'node_id': 'invalid'},
        ]),
      );

      final original = repo.profiles.single;
      await expectLater(
        repo.importFromFile(file.path),
        throwsA(isA<TypeError>()),
      );
      expect(repo.profiles.single, same(original));
    });

    test('unreadable settings are retained across the next save', () async {
      final original = File(p.join(tempDir.path, 'webrtc_gateway_config.json'));
      const malformed = '{"agents":';
      await original.writeAsString(malformed);
      final repo = ConfigRepository(baseDirOverride: tempDir);
      await repo.init();
      expect(repo.lastLoadError, isNotNull);
      expect(await original.readAsString(), malformed);

      await repo.save();
      final backup = tempDir.listSync().whereType<File>().singleWhere(
        (file) => p.basename(file.path).contains('.unreadable-'),
      );
      expect(await backup.readAsString(), malformed);
    });

    test(
      'export omits passwords and import preserves an existing ID',
      () async {
        final repo = ConfigRepository(baseDirOverride: tempDir);
        await repo.init();
        final existing = repo.profiles.single.copyWith(
          accessSecret: 'fixture-secret',
          proxy: 'socks5://relay:fixture-proxy-secret@localhost:1080',
        );
        repo.updateProfile(existing);
        final output = p.join(tempDir.path, 'profiles.json');
        await repo.exportAgentsToFile(output);
        final text = await File(output).readAsString();
        expect(text, isNot(contains('fixture-secret')));
        expect(repo.exportBundleJson(), isNot(contains('fixture-secret')));
        expect(
          repo.exportBundleJson(),
          isNot(contains('fixture-proxy-secret')),
        );
        expect(
          existing.toYamlString(),
          isNot(contains('fixture-proxy-secret')),
        );

        await File(output)
            .writeAsString(text.replaceAll('default_home', 'other-id'));
        await repo.importFromFile(output);
        expect(repo.profiles.single.id, existing.id);
        expect(repo.profiles.single.accessSecret, existing.accessSecret);
        expect(repo.profiles.single.proxy, existing.proxy);
      },
    );

    test('importFromFile parses upstream YAML with Windows paths and rejects empty', () async {
      final repo = ConfigRepository(baseDirOverride: tempDir);
      await repo.init();

      final yamlFile = File(p.join(tempDir.path, 'agent.yaml'));
      await yamlFile.writeAsString(r'''
node_id: "homeserver"
signal_url: "wss://signal.example.com/ws"
dir_path: "C:\\Users\\Test\\Files"
stun_servers: "stun:stun.cloudflare.com:3478,stun:stun.qq.com:3478"
max_streams: 1024
''');

      final summary = await repo.importFromFile(yamlFile.path);
      expect(summary['agents'], 1);
      expect(summary['type'], 'upstream_agent');
      final updated = repo.profiles.firstWhere((p) => p.nodeId == 'homeserver');
      expect(
        updated.id,
        'default_home',
      ); // Preserves local profile id on collision
      expect(updated.dirPath, r'C:\Users\Test\Files');
      expect(updated.maxStreams, 1024);

      final emptyFile = File(p.join(tempDir.path, 'empty.yaml'));
      await emptyFile.writeAsString('   ');
      await expectLater(
        repo.importFromFile(emptyFile.path),
        throwsA(isA<FormatException>()),
      );
    });

    test(
      'importFromFile accepts single GUI Agent JSON (including dir mode) while keeping YAML fail-closed',
      () async {
        final repo = ConfigRepository(baseDirOverride: tempDir);
        await repo.init();

        // Single GUI-exported Agent JSON (mode=dir still carries default target field + GUI metadata)
        final exportedDirProfile = AgentProfile(
          id: 'gui_dir_1',
          name: 'Shared Docs',
          nodeId: 'docs-node',
          mode: TunnelMode.dir,
          dirPath: '/srv/docs',
          signalUrl: 'wss://signal.example.com/ws',
          accessSecret: 'should-not-be-exported',
          autoStart: true,
          autoRestart: true,
          logLevel: 'warn',
          logFormat: 'json',
        );
        final singleJsonFile = File(p.join(tempDir.path, 'single_agent.json'));
        await singleJsonFile.writeAsString(
          jsonEncode(exportedDirProfile.toJson(includeSecrets: false)),
        );

        final singleSummary = await repo.importFromFile(singleJsonFile.path);
        expect(singleSummary['agents'], 1);
        expect(singleSummary['type'], 'agent');
        final imported = repo.profiles.firstWhere(
          (p) => p.nodeId == 'docs-node',
        );
        expect(imported.id, 'gui_dir_1');
        expect(imported.name, 'Shared Docs');
        expect(imported.mode, TunnelMode.dir);
        expect(imported.dirPath, '/srv/docs');
        expect(imported.autoStart, isTrue);
        expect(imported.autoRestart, isTrue);
        expect(imported.logLevel, 'warn');
        expect(imported.logFormat, 'json');

        // Re-importing over an existing node preserves local ID and omitted secrets
        repo.updateProfile(
          imported.copyWith(
            accessSecret: 'local-visitor-secret',
            signalSecret: 'local-signal-secret-1234',
          ),
        );
        final reimportFile = File(p.join(tempDir.path, 'single_reimport.json'));
        await reimportFile.writeAsString(
          jsonEncode(
            exportedDirProfile
                .copyWith(id: 'different_id', name: 'Renamed Docs')
                .toJson(includeSecrets: false),
          ),
        );
        await repo.importFromFile(reimportFile.path);
        final merged = repo.profiles.firstWhere((p) => p.nodeId == 'docs-node');
        expect(merged.id, 'gui_dir_1');
        expect(merged.name, 'Renamed Docs');
        expect(merged.accessSecret, 'local-visitor-secret');
        expect(merged.signalSecret, 'local-signal-secret-1234');

        // Upstream JSON format (with signal_url + ready_file) still works and flags ignored_ready_file
        final upstreamJsonFile = File(
          p.join(tempDir.path, 'upstream_agent.json'),
        );
        await upstreamJsonFile.writeAsString(
          jsonEncode({
            'node_id': 'upstream-json-node',
            'signal_url': 'wss://signal.example.com/ws',
            'target_url': 'http://127.0.0.1:9000',
            'ready_file': '/tmp/external.ready.json',
          }),
        );
        final upstreamSummary = await repo.importFromFile(
          upstreamJsonFile.path,
        );
        expect(upstreamSummary['type'], 'upstream_agent');
        expect(upstreamSummary['ignored_ready_file'], isTrue);
        expect(
          repo.profiles.any((p) => p.nodeId == 'upstream-json-node'),
          isTrue,
        );

        // YAML files with GUI-only keys MUST still fail closed via _checkYamlKeys
        final badYaml = File(p.join(tempDir.path, 'gui_keys_in_yaml.yaml'));
        await badYaml.writeAsString('''
id: "sneaky"
name: "Sneaky"
mode: "target"
node_id: "sneaky-node"
signal: "wss://signal.example.com/ws"
target: "http://127.0.0.1:8080"
''');
        await expectLater(
          repo.importFromFile(badYaml.path),
          throwsFormatException,
        );

        // Single GUI Agent JSON with file mode + untrusted custom_binary_path strips customBinaryPath
        final fileModeProfile = AgentProfile(
          id: 'gui_file_1',
          name: 'Release ISO',
          nodeId: 'iso-node',
          mode: TunnelMode.file,
          filePath: '/srv/release.iso',
          signalUrl: 'wss://signal.example.com/ws',
          customBinaryPath: '/tmp/untrusted-agent',
        );
        final fileModeJson = File(p.join(tempDir.path, 'single_file_agent.json'));
        await fileModeJson.writeAsString(
          jsonEncode(fileModeProfile.toJson(includeSecrets: true)),
        );
        final fileSummary = await repo.importFromFile(fileModeJson.path);
        expect(fileSummary['type'], 'agent');
        final importedFile = repo.profiles.firstWhere(
          (p) => p.nodeId == 'iso-node',
        );
        expect(importedFile.mode, TunnelMode.file);
        expect(importedFile.filePath, '/srv/release.iso');
        expect(importedFile.customBinaryPath, isNull);

        // Malformed / adversarial single-agent JSON must fail closed and leave repo.profiles untouched
        final snapshotBeforeFailures = List<AgentProfile>.of(repo.profiles);

        // 1. Reserved id "__signal__" matching an existing node_id must still be rejected
        final reservedIdJson = File(p.join(tempDir.path, 'reserved_id.json'));
        await reservedIdJson.writeAsString(
          jsonEncode({
            'id': '__signal__',
            'name': 'Bad',
            'node_id': 'homeserver',
            'mode': 'target',
            'signal': 'ws://127.0.0.1:8888/ws',
            'target': 'http://127.0.0.1:8080',
          }),
        );
        await expectLater(
          repo.importFromFile(reservedIdJson.path),
          throwsFormatException,
        );

        // 2. Empty id "" matching an existing node_id must still be rejected
        final emptyIdJson = File(p.join(tempDir.path, 'empty_id.json'));
        await emptyIdJson.writeAsString(
          jsonEncode({
            'id': '',
            'name': 'BadEmpty',
            'node_id': 'homeserver',
            'mode': 'target',
            'signal': 'ws://127.0.0.1:8888/ws',
            'target': 'http://127.0.0.1:8080',
          }),
        );
        await expectLater(
          repo.importFromFile(emptyIdJson.path),
          throwsFormatException,
        );

        // 3. Contradictory JSON mixing upstream signal_url with GUI mode must fail closed
        final mixedJson = File(p.join(tempDir.path, 'mixed_agent.json'));
        await mixedJson.writeAsString(
          jsonEncode({
            'node_id': 'mixed-node',
            'signal_url': 'wss://signal.example.com/ws',
            'target_url': 'http://127.0.0.1:8080',
            'mode': 'dir',
            'dir_path': '',
          }),
        );
        await expectLater(
          repo.importFromFile(mixedJson.path),
          throwsFormatException,
        );

        // 4. Upstream JSON with unknown / typoed key must fail closed
        final typoUpstreamJson = File(p.join(tempDir.path, 'typo_upstream.json'));
        await typoUpstreamJson.writeAsString(
          jsonEncode({
            'node_id': 'typo-node',
            'signal_url': 'wss://signal.example.com/ws',
            'target_url': 'http://127.0.0.1:8080',
            'allow_publc': true,
          }),
        );
        await expectLater(
          repo.importFromFile(typoUpstreamJson.path),
          throwsFormatException,
        );

        // 5. Invalid mode enum & non-string node_id & conflicting id/node_id
        final badModeJson = File(p.join(tempDir.path, 'bad_mode.json'));
        await badModeJson.writeAsString(
          jsonEncode({
            'id': 'bad_mode_1',
            'node_id': 'bad-mode-node',
            'mode': 'bogus_mode',
            'signal': 'ws://127.0.0.1:8888/ws',
          }),
        );
        await expectLater(
          repo.importFromFile(badModeJson.path),
          throwsArgumentError,
        );

        final badNodeIdJson = File(p.join(tempDir.path, 'bad_node_id.json'));
        await badNodeIdJson.writeAsString(
          jsonEncode({
            'id': 'bad_node_1',
            'node_id': 12345,
            'mode': 'target',
            'signal': 'ws://127.0.0.1:8888/ws',
          }),
        );
        await expectLater(
          repo.importFromFile(badNodeIdJson.path),
          throwsA(isA<TypeError>()),
        );

        final conflictingIdsJson = File(
          p.join(tempDir.path, 'conflicting_ids.json'),
        );
        await conflictingIdsJson.writeAsString(
          jsonEncode({
            'id': 'default_home',
            'node_id': 'docs-node',
            'mode': 'target',
            'signal': 'ws://127.0.0.1:8888/ws',
          }),
        );
        await expectLater(
          repo.importFromFile(conflictingIdsJson.path),
          throwsFormatException,
        );

        expect(repo.profiles, equals(snapshotBeforeFailures));
      },
    );

    test('ConfigRepository default seeded profile name follows AppI18n locale', () async {
      addTearDown(() => AppI18n().setLocale('zh'));
      AppI18n().setLocale('en');
      final enRepo = ConfigRepository(inMemory: true);
      await enRepo.init();
      expect(enRepo.profiles.single.name, 'Local Reverse Proxy (Home NAS / Web)');
      expect(
        RegExp(r'[\u4e00-\u9fff]').hasMatch(enRepo.profiles.single.name),
        isFalse,
      );
    });
  });

  group('DiagnosticService STUN Packet & Loopback Probe Tests', () {
    test('buildBindingRequest & parseBindingResponse verify Transaction ID and XOR-MAPPED-ADDRESS', () {
      final txId = Uint8List.fromList(List<int>.generate(12, (i) => i + 1));
      final req = DiagnosticService.buildBindingRequest(
        fixedTransactionId: txId,
      );
      expect(req.packet.length, 20);
      expect(req.packet.sublist(4, 8), [0x21, 0x12, 0xa4, 0x42]);

      // Construct STUN Binding Response with XOR-MAPPED-ADDRESS (198.51.100.42:54321)
      // Magic cookie = 0x21 0x12 0xA4 0x42
      const port = 54321;
      const xorPort = port ^ 0x2112;
      final resp = <int>[
        0x01, 0x01, // Binding Response
        0x00, 0x0c, // Length = 12
        0x21, 0x12, 0xa4, 0x42, // Magic Cookie
        ...txId,
        0x00, 0x20, // XOR-MAPPED-ADDRESS
        0x00, 0x08, // Attr len
        0x00, 0x01, // Reserved + IPv4
        (xorPort >> 8) & 0xff, xorPort & 0xff,
        198 ^ 0x21, 51 ^ 0x12, 100 ^ 0xa4, 42 ^ 0x42,
      ];

      final parsed = DiagnosticService.parseBindingResponse(resp, txId);
      expect(parsed, isNotNull);
      expect(parsed!.mappedAddress?.ip, '198.51.100.42');
      expect(parsed.mappedAddress?.port, 54321);

      // Wrong Transaction ID must be rejected
      final wrongTxId = Uint8List.fromList(List<int>.filled(12, 9));
      expect(DiagnosticService.parseBindingResponse(resp, wrongTxId), isNull);
    });

    test(
      'pingStunServer succeeds against local loopback UDP mock STUN server',
      () async {
        final server = await RawDatagramSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        final sub = server.listen((event) {
          if (event == RawSocketEvent.read) {
            final dg = server.receive();
            if (dg != null && dg.data.length >= 20) {
              final txId = dg.data.sublist(8, 20);
              const xorPort = 12345 ^ 0x2112;
              final reply = Uint8List.fromList([
                0x01,
                0x01,
                0x00,
                0x0c,
                0x21,
                0x12,
                0xa4,
                0x42,
                ...txId,
                0x00,
                0x20,
                0x00,
                0x08,
                0x00,
                0x01,
                (xorPort >> 8) & 0xff,
                xorPort & 0xff,
                127 ^ 0x21,
                0 ^ 0x12,
                0 ^ 0xa4,
                1 ^ 0x42,
              ]);
              server.send(reply, dg.address, dg.port);
            }
          }
        });

        final diag = DiagnosticService();
        final res = await diag.pingStunServer('127.0.0.1:${server.port}');
        expect(res.available, isTrue);
        expect(res.latencyMs, greaterThanOrEqualTo(0));

        await sub.cancel();
        server.close();
      },
    );
  });

  group('AppSettings & UpdateService Tests', () {
    test('AppSettings JSON serialization supports themeMode, fontScale, autoDpi, and mirror', () {
      final settings = AppSettings(
        fontScale: 1.15,
        autoDpi: false,
        customDpiScale: 1.25,
        githubMirror: 'https://mirror.ghproxy.com/',
        themeMode: AppThemePreference.dark,
      );

      final json = settings.toJson();
      final parsed = AppSettings.fromJson(json);
      expect(parsed.fontScale, 1.15);
      expect(parsed.autoDpi, false);
      expect(parsed.customDpiScale, 1.25);
      expect(parsed.githubMirror, 'https://mirror.ghproxy.com/');
      expect(parsed.themeMode, AppThemePreference.dark);
    });

    test('UpdateService keeps core release downloads on the official host', () {
      expect(
        UpdateService.formatUrlWithMirror(
          'https://github.com/project',
          'https://ghproxy.net/',
        ),
        'https://ghproxy.net/https://github.com/project',
      );
    });

    test('buildSignalArgs omits non-dev origin flags when dev mode is enabled', () {
      final devSignal = SignalServerConfig(
        dev: true,
        portalOrigin: 'https://portal.example.com',
        sandboxOrigin: 'https://*.sbx.example.com',
        allowSameSiteSandbox: true,
      );
      final args = ProcessSupervisor.buildSignalArgs(devSignal);
      expect(args, contains('-dev'));
      expect(args, isNot(contains('-portal-origin')));
      expect(args, isNot(contains('-sandbox-origin')));
      expect(args, isNot(contains('-allow-same-site-sandbox')));
    });

    test('AutostartService resolves macOS .app bundle root for login items', () {
      expect(
        AutostartService.resolveMacOSLoginItemPath(
          '/Applications/webrtc_gateway_gui.app/Contents/MacOS/webrtc_gateway_gui',
        ),
        '/Applications/webrtc_gateway_gui.app',
      );
      expect(
        AutostartService.resolveMacOSLoginItemPath('/usr/local/bin/webrtc-gui'),
        '/usr/local/bin/webrtc-gui',
      );
    });

    test('UpdateService direct preset uses empty string cleanly', () {
      expect(UpdateService.presetMirrors, contains(''));
      expect(
        UpdateService.formatUrlWithMirror('https://github.com/project', ''),
        'https://github.com/project',
      );
    });

    test('AgentProfile persists autoRestart locally without emitting to upstream YAML', () {
      final profile = AgentProfile(
        id: 'nas_auto',
        name: 'NAS',
        nodeId: 'nas-auto',
        autoRestart: true,
      );
      final roundtrip = AgentProfile.fromJson(profile.toJson());
      expect(roundtrip.autoRestart, isTrue);
      final yaml = loadYaml(profile.toYamlString()) as YamlMap;
      expect(yaml.containsKey('auto_restart'), isFalse);
    });

    test('ConfigRepository persists issued share ledger locally and omits it from exports', () async {
      final dir = Directory.systemTemp.createTempSync('webrtc_share_ledger_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final repo = ConfigRepository(baseDirOverride: dir);
      await repo.init();

      final rec = IssuedShareRecord(
        id: 'cap-test-jti',
        profileId: 'default_home',
        nodeId: 'homeserver',
        url: 'https://portal.example.com/#homeserver?pk=abc&cap=secret.sig',
        note: 'Demo share',
        pathScope: '/public',
        readOnly: true,
        maxConnections: 2,
        createdAt: DateTime.utc(2026, 12, 4, 10, 0),
        expiresAt: DateTime.utc(2026, 12, 5, 10, 0),
      );
      repo.recordIssuedShare(rec);
      await repo.flush();

      // Exports must never leak bearer capability URLs
      expect(repo.exportBundleJson(), isNot(contains('cap-test-jti')));
      expect(repo.exportBundleJson(), isNot(contains('secret.sig')));

      final reloaded = ConfigRepository(baseDirOverride: dir);
      await reloaded.init();
      expect(reloaded.issuedSharesFor('default_home').length, 1);
      expect(reloaded.issuedSharesFor('default_home').single.note, 'Demo share');

      reloaded.markShareRevoked('cap-test-jti');
      expect(reloaded.issuedSharesFor('default_home').single.revoked, isTrue);

      reloaded.removeProfile('default_home');
      expect(reloaded.issuedSharesFor('default_home'), isEmpty);
    });

    test('DiagnosticService.probeSignalEndpoint checks local TCP reachability and rejects invalid URLs', () async {
      final diag = DiagnosticService();
      final bad = await diag.probeSignalEndpoint('not-a-url');
      expect(bad.reachable, isFalse);

      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final ok = await diag.probeSignalEndpoint('ws://127.0.0.1:${server.port}/ws');
      expect(ok.reachable, isTrue);
      expect(ok.latencyMs, isNotNull);
    });

    test('AppSettings persists onboardingCompleted flag', () {
      final s = AppSettings(onboardingCompleted: true);
      final restored = AppSettings.fromJson(s.toJson());
      expect(restored.onboardingCompleted, isTrue);
      expect(AppSettings.fromJson({}).onboardingCompleted, isFalse);
    });

    test('AgentRuntimeState caches immutable recentLogs snapshot per logVersion', () {
      final state = AgentRuntimeState(profileId: 'p1');
      state.addLog('line 1');
      final first = state.recentLogs;
      final second = state.recentLogs;
      expect(identical(first, second), isTrue);

      state.addLog('line 2');
      final third = state.recentLogs;
      expect(identical(first, third), isFalse);
      expect(third, ['line 1', 'line 2']);
    });

    test('generateSecureSecret returns unique alphanumeric secrets of requested length', () {
      final a = generateSecureSecret(24);
      final b = generateSecureSecret(24);
      expect(a.length, 24);
      expect(b.length, 24);
      expect(a, isNot(equals(b)));
    });
  });

  group('Phase 1 & 2 Upstream v5.0.2 Parity, Security & Lifecycle Tests', () {
    test('GatewayValidators enforces Node ID, secret hygiene, pure-origin portalUrl, and TURN rules', () {
      // Node ID
      expect(GatewayValidators.validateNodeId('home-nas-01'), isNull);
      expect(GatewayValidators.validateNodeId(''), isNotNull);
      expect(GatewayValidators.validateNodeId('bad_underscore'), isNotNull);
      expect(GatewayValidators.validateNodeId('sbx-reserved'), isNotNull);
      expect(GatewayValidators.validateNodeId('a..b'), isNotNull);
      expect(GatewayValidators.validateNodeId('a' * 64), isNotNull);

      // Secret hygiene (incl. Unicode NEL \u0085 and UTF-8 byte length)
      expect(
        GatewayValidators.validateSecretHygiene(
          '0123456789abcdef',
          fieldLabelZh: '信令密钥',
          fieldLabelEn: 'Signal secret',
          minUtf8Bytes: 16,
        ),
        isNull,
      );
      expect(
        GatewayValidators.validateSecretHygiene(
          'short-secret',
          fieldLabelZh: '信令密钥',
          fieldLabelEn: 'Signal secret',
          minUtf8Bytes: 16,
        ),
        isNotNull,
      );
      expect(
        GatewayValidators.validateSecretHygiene(
          ' leading-space-secret',
          fieldLabelZh: '信令密钥',
          fieldLabelEn: 'Signal secret',
          minUtf8Bytes: 16,
        ),
        isNotNull,
      );
      expect(
        GatewayValidators.validateSecretHygiene(
          'has\u0085nel-character-16',
          fieldLabelZh: '信令密钥',
          fieldLabelEn: 'Signal secret',
          minUtf8Bytes: 16,
        ),
        isNotNull,
      );
      expect(
        GatewayValidators.validateSecretHygiene(
          'line1\nline2-secret-16',
          fieldLabelZh: '信令密钥',
          fieldLabelEn: 'Signal secret',
          minUtf8Bytes: 16,
        ),
        isNotNull,
      );

      // Pure-Origin -portal-url (upstream v5.0.1+)
      expect(GatewayValidators.validatePortalUrl(''), isNull);
      expect(GatewayValidators.validatePortalUrl('https://portal.example.com'), isNull);
      expect(GatewayValidators.validatePortalUrl('https://portal.example.com/'), isNull);
      expect(GatewayValidators.validatePortalUrl('http://127.0.0.1:8888'), isNull);
      expect(GatewayValidators.validatePortalUrl('https://portal.example.com/app'), isNotNull);
      expect(GatewayValidators.validatePortalUrl('https://portal.example.com/?a=1'), isNotNull);
      expect(GatewayValidators.validatePortalUrl('https://portal.example.com/#frag'), isNotNull);
      expect(GatewayValidators.validatePortalUrl('https://u:p@portal.example.com'), isNotNull);

      // RFC 7065 TURN URL
      expect(GatewayValidators.validateTurnUrl(''), isNull);
      expect(GatewayValidators.validateTurnUrl('turn:relay.example.com:3478?transport=udp'), isNull);
      expect(GatewayValidators.validateTurnUrl('turns:relay.example.com:5349?transport=tcp'), isNull);
      expect(GatewayValidators.validateTurnUrl('http://relay.example.com'), isNotNull);
      expect(GatewayValidators.validateTurnUrl('turn:relay.example.com/path'), isNotNull);
      expect(GatewayValidators.validateTurnUrl('turn:relay.example.com?transport=sctp'), isNotNull);

      // Listen address conflict detection
      expect(GatewayValidators.listenAddrsConflict(':8888', '127.0.0.1:8888'), isTrue);
      expect(GatewayValidators.listenAddrsConflict('0.0.0.0:9090', '127.0.0.1:9090'), isTrue);
      expect(GatewayValidators.listenAddrsConflict('127.0.0.1:8888', '127.0.0.1:9090'), isFalse);
      expect(GatewayValidators.listenAddrsConflict('127.0.0.1:8888', '127.0.0.1:0'), isFalse);

      // Capability path prefix
      expect(GatewayValidators.validateCapPathPrefix(''), isNull);
      expect(GatewayValidators.validateCapPathPrefix('/public/docs'), isNull);
      expect(GatewayValidators.validateCapPathPrefix('/a//b'), isNotNull);
      expect(GatewayValidators.validateCapPathPrefix('/a?q=1'), isNotNull);
      expect(GatewayValidators.validateCapPathPrefix('/a/../b'), isNotNull);
      expect(GatewayValidators.validateCapPathPrefix('/a/%2e%2e/b'), isNotNull);
    });

    test('ReverseProxyTemplates matches upstream Caddy non-443 hostport & Nginx dual-block snippets', () {
      final caddyNon443 = ReverseProxyTemplates.buildCaddy(
        portalOrigin: 'https://portal.example.com:8443',
        sandboxOrigin: 'https://*.sandbox.example.net:8443',
        listenAddr: '127.0.0.1:8888',
      );
      expect(caddyNon443, contains('https://portal.example.com:8443'));
      expect(caddyNon443, contains('header_up Host {http.request.hostport}'));
      expect(caddyNon443, contains('reverse_proxy 127.0.0.1:8888'));

      final caddyPort80 = ReverseProxyTemplates.buildCaddy(
        portalOrigin: 'https://portal.example.com:80',
        sandboxOrigin: 'https://sandbox.example.net:80',
        listenAddr: ':8888',
      );
      expect(caddyPort80, contains('WARNING'));

      final nginxDual = ReverseProxyTemplates.buildNginx(
        portalOrigin: 'https://portal.example.com',
        sandboxOrigin: 'https://*.sandbox.example.net',
        listenAddr: '127.0.0.1:8888',
        separateCerts: true,
      );
      expect(nginxDual, contains('location /ws/'));
      expect(nginxDual, contains('proxy_set_header Host \$http_host;'));
      expect(nginxDual, contains('server_name *.sandbox.example.net;'));
    });

    test('BinaryManager accepts v5.0.x & v5.1.x and distinguishes v5.1 contracts', () {
      expect(BinaryManager.isCompatibleCoreVersion('v5.0.0'), isTrue);
      expect(BinaryManager.isCompatibleCoreVersion('v5.0.2'), isTrue);
      expect(BinaryManager.isCompatibleCoreVersion('v5.0.19'), isTrue);
      expect(BinaryManager.isCompatibleCoreVersion('v5.1.0'), isTrue);
      expect(BinaryManager.isCompatibleCoreVersion('v5.1.3'), isTrue);
      expect(BinaryManager.isCompatibleCoreVersion('v5.2.0'), isFalse);
      expect(BinaryManager.isCompatibleCoreVersion('v4.9.9'), isFalse);
      expect(BinaryManager.isCompatibleCoreVersion(null), isFalse);
      expect(BinaryManager.isCompatibleCoreVersion('dev'), isFalse);

      expect(BinaryManager.supportsV51Contracts('v5.1.0'), isTrue);
      expect(BinaryManager.supportsV51Contracts('v5.1.12'), isTrue);
      expect(BinaryManager.supportsV51Contracts('v5.0.0'), isFalse);
      expect(BinaryManager.supportsV51Contracts('v5.0.2'), isFalse);
      expect(BinaryManager.supportsV51Contracts('v5.2.0'), isFalse);
      expect(BinaryManager.supportsV51Contracts(null), isFalse);
    });

    test('AutostartService generates macOS LaunchAgent plist with --minimized and escapes Linux Exec', () {
      final plist = AutostartService.buildMacOSLaunchAgentPlist(
        '/Applications/WebRTC & Gateway.app/Contents/MacOS/webrtc_gateway_gui',
      );
      expect(plist, contains(AutostartService.macOSLaunchAgentLabel));
      expect(plist, contains('<string>--minimized</string>'));
      expect(plist, contains('WebRTC &amp; Gateway.app'));

      expect(
        AutostartService.escapeDesktopExecArg(r'/opt/my "app"/$bin'),
        r'/opt/my \"app\"/\$bin',
      );
    });

    test('UpdateService compares semantic versions and defaults mirror to direct', () {
      expect(AppSettings().githubMirror, isEmpty);
      expect(UpdateService.compareSemVer('v1.6.1', 'v1.6.0'), greaterThan(0));
      expect(UpdateService.compareSemVer('v1.6.0', 'v1.6.0'), 0);
      expect(UpdateService.compareSemVer('v1.5.9', 'v1.6.0'), lessThan(0));
      expect(UpdateService.compareSemVer('v2.0.0', 'v1.9.9'), greaterThan(0));
      expect(UpdateService.isNewerVersion('v1.7.0', 'v1.6.0'), isTrue);
      expect(UpdateService.isNewerVersion('v1.6.0', 'v1.6.0'), isFalse);
    });

    test('AppSettings persists window geometry bounds cleanly', () {
      final s = AppSettings(
        windowWidth: 1360,
        windowHeight: 840,
        windowX: 120,
        windowY: 64,
      );
      final roundtrip = AppSettings.fromJson(s.toJson());
      expect(roundtrip.windowWidth, 1360);
      expect(roundtrip.windowHeight, 840);
      expect(roundtrip.windowX, 120);
      expect(roundtrip.windowY, 64);
    });

    test('ConfigRepository reads revoked caps from state_file, prunes inactive shares, and sets POSIX 0600', () async {
      final dir = Directory.systemTemp.createTempSync('webrtc_phase2_repo_');
      addTearDown(() => dir.deleteSync(recursive: true));

      final repo = ConfigRepository(baseDirOverride: dir);
      await repo.init();
      await repo.save();

      if (!Platform.isWindows) {
        final cfgFile = File(p.join(dir.path, 'webrtc_gateway_config.json'));
        final stat = await cfgFile.stat();
        expect(stat.mode & 0x1ff, 0x180); // 0600
      }

      // Read-only state_file sync
      final stateFile = File(p.join(dir.path, 'state.json'));
      await stateFile.writeAsString(
        jsonEncode({
          'revoked': {
            'cap-ext-1': 1900000000,
            'cap-ext-2': 1900000500,
          },
        }),
      );
      final revoked = await ConfigRepository.readRevokedCapabilityIds(stateFile.path);
      expect(revoked, containsAll(['cap-ext-1', 'cap-ext-2']));

      final missing = await ConfigRepository.readRevokedCapabilityIds(
        p.join(dir.path, 'nonexistent.json'),
      );
      expect(missing, isEmpty);

      // External revocation + pruneInactiveShares
      repo.recordIssuedShare(
        IssuedShareRecord(
          id: 'cap-ext-1',
          profileId: 'default_home',
          nodeId: 'homeserver',
          url: 'https://portal.example.com/#homeserver?pk=abc&cap=a.b',
          createdAt: DateTime.now().toUtc(),
          expiresAt: DateTime.now().toUtc().add(const Duration(hours: 2)),
        ),
      );
      repo.recordIssuedShare(
        IssuedShareRecord(
          id: 'cap-still-active',
          profileId: 'default_home',
          nodeId: 'homeserver',
          url: 'https://portal.example.com/#homeserver?pk=abc&cap=c.d',
          createdAt: DateTime.now().toUtc(),
          expiresAt: DateTime.now().toUtc().add(const Duration(hours: 2)),
        ),
      );
      expect(repo.applyExternalRevocations('default_home', revoked), 1);
      expect(repo.pruneInactiveShares('default_home'), 1);
      expect(
        repo.issuedSharesFor('default_home').map((r) => r.id).toList(),
        ['cap-still-active'],
      );
    });

    test('SingleInstanceService acquires and releases lock file cleanly on POSIX', () async {
      final dir = Directory.systemTemp.createTempSync('webrtc_single_inst_');
      addTearDown(() => dir.deleteSync(recursive: true));

      final service = SingleInstanceService();
      expect(await service.acquire(dir), isTrue);
      if (!Platform.isWindows) {
        final lockFile = File(p.join(dir.path, 'webrtc_gateway_gui.lock'));
        expect(lockFile.existsSync(), isTrue);
        expect(lockFile.readAsStringSync().trim(), '$pid');
        await service.release();
        expect(lockFile.existsSync(), isFalse);
      } else {
        await service.release();
      }
    });
  });

  group('Upstream v5.1.0 Golden Vectors, Slog Parser, YAML Parity & Proxy Tests', () {
    test('GatewayValidators matches all 7 categories of upstream config_validation_vectors.json', () {
      final raw = File(
        p.join('test', 'fixtures', 'config_validation_vectors.json'),
      ).readAsStringSync();
      final vectors = jsonDecode(raw) as Map<String, dynamic>;

      List<String> list(String section, String key) =>
          ((vectors[section] as Map<String, dynamic>)[key] as List<dynamic>)
              .cast<String>();

      for (final v in list('node_id', 'valid')) {
        expect(GatewayValidators.validateNodeId(v), isNull, reason: 'valid node_id: $v');
      }
      for (final v in list('node_id', 'invalid')) {
        expect(GatewayValidators.validateNodeId(v), isNotNull, reason: 'invalid node_id: $v');
      }

      for (final v in list('portal_url', 'valid')) {
        expect(GatewayValidators.validatePortalUrl(v), isNull, reason: 'valid portal_url: $v');
      }
      for (final v in list('portal_url', 'invalid')) {
        expect(GatewayValidators.validatePortalUrl(v), isNotNull, reason: 'invalid portal_url: $v');
      }

      for (final v in list('secret', 'bearer_valid')) {
        expect(
          GatewayValidators.validateSecretHygiene(
            v,
            fieldLabelZh: '密钥',
            fieldLabelEn: 'Secret',
            required: true,
            minUtf8Bytes: GatewayValidators.minSignalSecretBytes,
          ),
          isNull,
          reason: 'valid bearer secret: $v',
        );
      }
      for (final v in list('secret', 'bearer_invalid')) {
        expect(
          GatewayValidators.validateSecretHygiene(
            v,
            fieldLabelZh: '密钥',
            fieldLabelEn: 'Secret',
            required: true,
            minUtf8Bytes: GatewayValidators.minSignalSecretBytes,
          ),
          isNotNull,
          reason: 'invalid bearer secret: $v',
        );
      }
      for (final v in list('secret', 'access_valid')) {
        expect(
          GatewayValidators.validateSecretHygiene(
            v,
            fieldLabelZh: '密码',
            fieldLabelEn: 'Password',
            required: true,
          ),
          isNull,
          reason: 'valid access secret: $v',
        );
      }
      for (final v in list('secret', 'access_invalid')) {
        expect(
          GatewayValidators.validateSecretHygiene(
            v,
            fieldLabelZh: '密码',
            fieldLabelEn: 'Password',
            required: true,
          ),
          isNotNull,
          reason: 'invalid access secret: $v',
        );
      }

      for (final v in list('turn_url', 'valid')) {
        expect(GatewayValidators.validateTurnUrl(v), isNull, reason: 'valid turn_url: $v');
      }
      for (final v in list('turn_url', 'invalid')) {
        expect(GatewayValidators.validateTurnUrl(v), isNotNull, reason: 'invalid turn_url: $v');
      }

      for (final v in list('proxy_url', 'valid')) {
        expect(GatewayValidators.validateProxyUrl(v), isNull, reason: 'valid proxy_url: $v');
      }
      for (final v in list('proxy_url', 'invalid')) {
        expect(GatewayValidators.validateProxyUrl(v), isNotNull, reason: 'invalid proxy_url: $v');
      }

      for (final v in list('upstream_host', 'valid')) {
        expect(
          GatewayValidators.validateHostPort(
            v,
            fieldLabelZh: 'Host',
            fieldLabelEn: 'Host',
          ),
          isNull,
          reason: 'valid upstream_host: $v',
        );
      }
      for (final v in list('upstream_host', 'invalid')) {
        expect(
          GatewayValidators.validateHostPort(
            v,
            fieldLabelZh: 'Host',
            fieldLabelEn: 'Host',
          ),
          isNotNull,
          reason: 'invalid upstream_host: $v',
        );
      }

      for (final v in list('cap_path', 'valid')) {
        expect(GatewayValidators.validateCapPathPrefix(v), isNull, reason: 'valid cap_path: $v');
      }
      for (final v in list('cap_path', 'invalid')) {
        expect(GatewayValidators.validateCapPathPrefix(v), isNotNull, reason: 'invalid cap_path: $v');
      }
    });

    test('GatewayValidators catches Dart Uri.tryParse traps, STUN, percent-decoded cap paths, and file dir paths', () {
      // Raw authority slicing traps (Dart Uri.tryParse silently drops :0 on socks5 / trailing :)
      expect(GatewayValidators.validateProxyUrl('socks5://host:0'), isNotNull);
      expect(GatewayValidators.validateProxyUrl('socks5h://host:0'), isNotNull);
      expect(GatewayValidators.validateProxyUrl('http://host:0'), isNotNull);
      expect(GatewayValidators.validateProxyUrl('http://host:'), isNotNull);
      expect(GatewayValidators.validateProxyUrl('http://bad host:8080'), isNotNull);
      expect(GatewayValidators.validateProxyUrl('http://bad;host:8080'), isNotNull);
      expect(GatewayValidators.validateProxyUrl('socks5://user:pass@127.0.0.1:1080'), isNull);
      expect(GatewayValidators.validateProxyUrl('socks5://[::1]:1080'), isNull);

      expect(GatewayValidators.validatePortalUrl('https://host:/'), isNotNull);
      expect(GatewayValidators.validatePortalUrl('https://host:'), isNotNull);
      expect(GatewayValidators.validatePortalUrl('https://@host'), isNotNull);
      expect(GatewayValidators.validatePortalUrl('https://bad host.example.com'), isNotNull);
      expect(GatewayValidators.validatePortalUrl('https://bad;host.example.com'), isNotNull);
      expect(GatewayValidators.validatePortalUrl('https://[::1]:8443/'), isNull);
      expect(GatewayValidators.validatePortalUrl('https://[::1]:0/'), isNotNull);

      // RFC 7064 STUN server list
      expect(GatewayValidators.validateStunServers(''), isNull);
      expect(GatewayValidators.validateStunServers('none'), isNull);
      expect(GatewayValidators.validateStunServers('OFF'), isNull);
      expect(
        GatewayValidators.validateStunServers(
          'stun:stun.cloudflare.com:3478,stuns:[2001:db8::1]:5349',
        ),
        isNull,
      );
      expect(GatewayValidators.validateStunServers(', ,'), isNotNull);
      expect(
        GatewayValidators.validateStunServers('none,stun:stun.cloudflare.com:3478'),
        isNotNull,
      );
      expect(
        GatewayValidators.validateStunServers('stun://stun.cloudflare.com:3478'),
        isNotNull,
      );
      expect(GatewayValidators.validateStunServers('stun:.bad.example:3478'), isNotNull);
      expect(GatewayValidators.validateStunServers('stun:bad.example:03478'), isNotNull);
      expect(GatewayValidators.validateStunServers('stun:bad.example:0'), isNotNull);
      expect(GatewayValidators.validateStunServers('stun:bad.example:70000'), isNotNull);
      expect(
        GatewayValidators.validateStunServers('stun:stun.cloudflare.com:3478\r\n'),
        isNotNull,
      );

      // decodeKnownPercentHex cap path parity
      expect(GatewayValidators.validateCapPathPrefix('/file%2etxt'), isNull);
      expect(GatewayValidators.validateCapPathPrefix('/100%'), isNull);
      expect(GatewayValidators.validateCapPathPrefix('/a/%2e%2e/b'), isNotNull);
      expect(GatewayValidators.validateCapPathPrefix('/a/%2e%2e%3bfoo/b'), isNotNull);
      expect(GatewayValidators.validateCapPathPrefix('/a%2fb'), isNotNull);
      expect(GatewayValidators.validateCapPathPrefix('/a%5cb'), isNotNull);
      expect(GatewayValidators.validateCapPathPrefix('/a%3fb'), isNotNull);
      expect(GatewayValidators.validateCapPathPrefix('/a%23b'), isNotNull);
      expect(GatewayValidators.validateCapPathPrefix('/a%0ab'), isNotNull);
      expect(GatewayValidators.validateCapPathPrefix('/a%00b'), isNotNull);

      // Trailing path separator check
      expect(
        GatewayValidators.validateFilePathNotDir(
          '/var/lib/agent/id.pem',
          fieldLabelZh: '路径',
          fieldLabelEn: 'Path',
        ),
        isNull,
      );
      expect(
        GatewayValidators.validateFilePathNotDir(
          '/var/lib/agent/',
          fieldLabelZh: '路径',
          fieldLabelEn: 'Path',
        ),
        isNotNull,
      );
      expect(
        GatewayValidators.validateFilePathNotDir(
          r'C:\agent\',
          fieldLabelZh: '路径',
          fieldLabelEn: 'Path',
        ),
        isNotNull,
      );
    });

    test('LogLineParser accurately handles slog text/JSON, escaped quotes, tags, pk_hash, and hints', () {
      // Escaped quotes & Windows path in slog text
      const slogEscaped =
          r'time=2026-12-19T12:00:00Z level=ERROR msg="Invalid node ID \"bad_id\" at C:\\Users\\dir\\" component=agent';
      expect(LogLineParser.detectLevel(slogEscaped), ParsedLogLevel.error);
      final parsed = LogLineParser.parseSlogFields(slogEscaped);
      expect(
        parsed['msg'],
        r'Invalid node ID "bad_id" at C:\Users\dir\',
      );
      expect(parsed['component'], 'agent');

      // INFO line with error-like field names must stay INFO
      const slogInfo =
          '[nas] time=2026-12-19T12:00:00Z level=INFO msg="Session stats" upstream_errors=0 failed=0';
      expect(LogLineParser.detectLevel(slogInfo), ParsedLogLevel.info);

      // JSON raw & tag-prefixed
      const jsonErr = '{"time":"2026-12-19T12:00:00Z","level":"ERROR","msg":"Dial failed","err":"timeout"}';
      const taggedJsonWarn = '[SIGNAL] {"level":"WARN","msg":"Rate limit triggered"}';
      const taggedJsonDebug = '[nas] {"level":"DEBUG","msg":"ICE candidate"}';
      expect(LogLineParser.detectLevel(jsonErr), ParsedLogLevel.error);
      expect(LogLineParser.detectLevel(taggedJsonWarn), ParsedLogLevel.warn);
      expect(LogLineParser.detectLevel(taggedJsonDebug), ParsedLogLevel.debug);

      // Legacy bracket tags must never be stripped as source tags
      expect(LogLineParser.detectLevel('[ERR] connection closed'), ParsedLogLevel.error);
      expect(LogLineParser.detectLevel('[WRN] slow peer'), ParsedLogLevel.warn);
      expect(LogLineParser.detectLevel('[INF] ready'), ParsedLogLevel.info);
      expect(LogLineParser.detectLevel('[DBG] trace'), ParsedLogLevel.debug);

      // pk_hash extraction across v5.1 text, v5.1 JSON, v5.0.x legacy
      const hash = '1qfrCuKIGT80vTePo19iGg';
      expect(
        LogLineParser.extractPkHashFromCheckLine(
          'time=2026-12-19T12:00:00Z level=INFO msg="Config check OK" identity=pk:$hash',
        ),
        hash,
      );
      expect(
        LogLineParser.extractPkHashFromCheckLine(
          '{"level":"INFO","msg":"Config check OK","identity":"pk:$hash"}',
        ),
        hash,
      );
      expect(
        LogLineParser.extractPkHashFromCheckLine(
          '[Agent] Config check OK | Node=nas Identity=pk:$hash',
        ),
        hash,
      );
      expect(
        LogLineParser.extractPkHashFromCheckLine(
          'level=INFO msg="Config check OK" identity=will-create(/tmp/id.pem)',
        ),
        isNull,
      );

      // Failure summary with Startup hint
      addTearDown(() => AppI18n().setLocale('zh'));
      AppI18n().setLocale('en');
      final summary = LogLineParser.extractFailureSummary([
        'time=2026-12-19T12:00:00Z level=INFO msg="Startup hint" component=agent hint="Use random 16+ byte secret."',
        'time=2026-12-19T12:00:00Z level=ERROR msg="SIGNAL_SECRET must be at least 16 bytes" component=agent',
      ]);
      expect(
        summary,
        'SIGNAL_SECRET must be at least 16 bytes\nHint: Use random 16+ byte secret.',
      );
      final jsonSummary = LogLineParser.extractFailureSummary([jsonErr]);
      expect(jsonSummary, 'Dial failed: timeout');
      AppI18n().setLocale('zh');
    });

    test('formatBytes and formatByteRate format edge values cleanly', () {
      expect(formatBytes(-5), '0 B');
      expect(formatBytes(0), '0 B');
      expect(formatBytes(842), '842 B');
      expect(formatBytes(12700), '12.4 KB');
      expect(formatBytes(1415578), '1.35 MB');
      expect(formatBytes(2254857830), '2.10 GB');

      expect(formatByteRate(double.nan), '0 B/s');
      expect(formatByteRate(double.infinity), '0 B/s');
      expect(formatByteRate(-1), '0 B/s');
      expect(formatByteRate(0), '0 B/s');
      expect(formatByteRate(512), '512 B/s');
      expect(formatByteRate(49152), '48 KB/s');
      expect(formatByteRate(2516582.4), '2.4 MB/s');
    });

    test('v5.1 YAML import/export handles log_level, log_format, ready_file ignore, and Fail-Closed rules', () async {
      final dir = Directory.systemTemp.createTempSync('webrtc_v51_yaml_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final repo = ConfigRepository(baseDirOverride: dir);
      await repo.init();

      // Agent YAML with ready_file + log_level + log_format
      final agentYaml = File(p.join(dir.path, 'agent_v51.yaml'));
      await agentYaml.writeAsString('''
node_id: "v51-node"
signal_url: "wss://signal.example.com/ws"
target_url: "https://127.0.0.1:8443"
ready_file: "/var/run/external.ready.json"
log_level: "WARN"
log_format: "JSON"
max_streams: 256
''');
      final agentSummary = await repo.importFromFile(agentYaml.path);
      expect(agentSummary['agents'], 1);
      expect(agentSummary['ignored_ready_file'], isTrue);
      final importedAgent = repo.profiles.firstWhere((p) => p.nodeId == 'v51-node');
      expect(importedAgent.logLevel, 'warn');
      expect(importedAgent.logFormat, 'json');
      final exportedAgent = loadYaml(importedAgent.toYamlString()) as YamlMap;
      expect(exportedAgent['log_level'], 'warn');
      expect(exportedAgent['log_format'], 'json');
      expect(exportedAgent.containsKey('ready_file'), isFalse);

      // Default log_level/log_format omitted from YAML
      final defaultYaml = loadYaml(
        AgentProfile(id: 'd', name: 'D', nodeId: 'd-node').toYamlString(),
      ) as YamlMap;
      expect(defaultYaml.containsKey('log_level'), isFalse);
      expect(defaultYaml.containsKey('log_format'), isFalse);

      // CLI args v5.1 vs -check vs v5.0.x
      final v51DaemonArgs = ProcessSupervisor.buildAgentArgs(
        importedAgent,
        metricsPort: 0,
        includeV51LogFlags: true,
        includeLogLevel: true,
        readyFile: '/tmp/r.json',
        exitOnStdinEof: true,
      );
      expect(v51DaemonArgs, containsAllInOrder(['-log-level', 'warn']));
      expect(v51DaemonArgs, containsAllInOrder(['-log-format', 'json']));
      expect(v51DaemonArgs, containsAllInOrder(['-ready-file', '/tmp/r.json']));
      expect(v51DaemonArgs, contains('-exit-on-stdin-eof'));

      final v51CheckArgs = ProcessSupervisor.buildAgentArgs(
        importedAgent,
        metricsPort: 0,
        includeV51LogFlags: true,
        includeLogLevel: false,
      );
      expect(v51CheckArgs, isNot(contains('-log-level')));
      expect(v51CheckArgs, containsAllInOrder(['-log-format', 'json']));
      expect(v51CheckArgs, isNot(contains('-ready-file')));
      expect(v51CheckArgs, isNot(contains('-exit-on-stdin-eof')));

      final v50Args = ProcessSupervisor.buildAgentArgs(
        importedAgent,
        metricsPort: 0,
      );
      expect(v50Args, isNot(contains('-log-level')));
      expect(v50Args, isNot(contains('-log-format')));
      expect(v50Args, isNot(contains('-ready-file')));
      expect(v50Args, isNot(contains('-exit-on-stdin-eof')));

      // Signal YAML with ready_file + log_level + allow_anonymous_agents (must not inherit stale secret)
      repo.signalConfig.signalSecret = 'existing-stale-secret-1234';
      final sigYaml = File(p.join(dir.path, 'server_v51.yaml'));
      await sigYaml.writeAsString('''
addr: "127.0.0.1:8888"
dev: true
allow_anonymous_agents: true
ready_file: "/tmp/ignored.ready.json"
log_level: "debug"
log_format: "json"
''');
      final sigSummary = await repo.importFromFile(sigYaml.path);
      expect(sigSummary['signal'], isTrue);
      expect(sigSummary['ignored_ready_file'], isTrue);
      expect(repo.signalConfig.logLevel, 'debug');
      expect(repo.signalConfig.logFormat, 'json');
      expect(repo.signalConfig.allowAnonymousAgents, isTrue);
      expect(repo.signalConfig.signalSecret, isEmpty);

      // Fail-Closed invalid YAML rejections
      final badCases = <String, String>{
        'exit_on_stdin_eof': '''
node_id: "bad1"
signal_url: "wss://signal.example.com/ws"
target_url: "http://127.0.0.1:8080"
exit_on_stdin_eof: true
''',
        'max_streams_zero': '''
node_id: "bad2"
signal_url: "wss://signal.example.com/ws"
target_url: "http://127.0.0.1:8080"
max_streams: 0
''',
        'bad_log_level': '''
node_id: "bad3"
signal_url: "wss://signal.example.com/ws"
target_url: "http://127.0.0.1:8080"
log_level: "trace"
''',
        'bad_log_format': '''
node_id: "bad4"
signal_url: "wss://signal.example.com/ws"
target_url: "http://127.0.0.1:8080"
log_format: "xml"
''',
        'http_with_sni': '''
node_id: "bad5"
signal_url: "wss://signal.example.com/ws"
target_url: "http://127.0.0.1:8080"
sni: "app.example.com"
''',
        'http_with_insecure': '''
node_id: "bad6"
signal_url: "wss://signal.example.com/ws"
target_url: "http://127.0.0.1:8080"
insecure_target: true
''',
        'short_agent_secret': '''
node_id: "bad7"
signal_url: "wss://signal.example.com/ws"
target_url: "http://127.0.0.1:8080"
signal_secret: "too-short"
''',
        'signal_max_ip_conns_zero': '''
addr: "127.0.0.1:8888"
max_ip_conns: 0
''',
        'signal_max_ip_msgs_zero': '''
addr: "127.0.0.1:8888"
max_ip_msgs: 0
''',
        'signal_anon_plus_secret': '''
addr: "127.0.0.1:8888"
allow_anonymous_agents: true
signal_secret: "0123456789abcdef"
''',
        'dir_with_sni': '''
node_id: "bad8"
signal_url: "wss://signal.example.com/ws"
dir_path: "/tmp/public"
sni: "app.example.com"
''',
        'file_with_proxy': '''
node_id: "bad9"
signal_url: "wss://signal.example.com/ws"
file_path: "/tmp/demo.txt"
proxy_url: "http://127.0.0.1:8080"
''',
        'dir_with_upstream_host': '''
node_id: "bad10"
signal_url: "wss://signal.example.com/ws"
dir_path: "/tmp/public"
upstream_host: "app.example.com"
''',
        'agent_invalid_stun_yaml': '''
node_id: "bad11"
signal_url: "wss://signal.example.com/ws"
target_url: "http://127.0.0.1:8080"
stun_servers: "http://not-stun:3478"
''',
        'agent_non_string_sni': '''
node_id: "bad12"
signal_url: "wss://signal.example.com/ws"
target_url: "http://127.0.0.1:8080"
sni: 12345
''',
        'signal_non_string_node_secrets': '''
addr: "127.0.0.1:8888"
allow_anonymous_agents: true
node_secrets_file: 12345
''',
      };
      for (final entry in badCases.entries) {
        final f = File(p.join(dir.path, '${entry.key}.yaml'));
        await f.writeAsString(entry.value);
        await expectLater(
          repo.importFromFile(f.path),
          throwsFormatException,
          reason: 'Should fail closed on ${entry.key}',
        );
      }
    });

    test('GatewayValidators rejects percent-encoded URL hosts, proxy userinfo spaces, and handles edge cases', () {
      // Percent-encoded characters in non-IPv6 portal/proxy hosts must be rejected (matches Go v5.1.0).
      for (final badPortal in [
        'https://portal.example.com%20',
        'https://portal.example.com%3b',
        'https://portal.example.com%2f',
        'https://portal.example.com%09',
        'https://[fe80::1%25eth0]:8443',
        'https://[fe80::1%eth0]:8443',
      ]) {
        expect(
          GatewayValidators.validatePortalUrl(badPortal),
          isNotNull,
          reason: 'portal should reject $badPortal',
        );
      }
      expect(GatewayValidators.validatePortalUrl('https://[::1]:8443'), isNull);

      // Proxy userinfo cannot contain literal whitespace, while percent-encoded userinfo is valid.
      expect(
        GatewayValidators.validateProxyUrl('http://user:pa ss@127.0.0.1:8080'),
        isNotNull,
      );
      expect(
        GatewayValidators.validateProxyUrl('http://proxy.example.com%20:8080'),
        isNotNull,
      );
      expect(
        GatewayValidators.validateProxyUrl('http://proxy%3b.example.com:8080'),
        isNotNull,
      );
      expect(
        GatewayValidators.validateProxyUrl('http://user%20name:pass@127.0.0.1:8080'),
        isNull,
      );
      expect(
        GatewayValidators.validateProxyUrl('socks5://[::1]:1080'),
        isNull,
      );

      // Cap path uppercase percent escapes and double-encoded literal segment parity.
      expect(GatewayValidators.validateCapPathPrefix('/a/%2E%2E/b'), isNotNull);
      expect(GatewayValidators.validateCapPathPrefix('/a/%252e%252e/b'), isNull);

      // formatByteRate must never round into 1024 B/s, 1024 KB/s, 1024 MB/s, or 100.0 KB/s.
      expect(formatByteRate(1023.4), '1023 B/s');
      expect(formatByteRate(1023.6), '1.0 KB/s');
      expect(formatByteRate(99.96 * 1024), '100 KB/s');
      expect(formatByteRate(1024 * 1024 - 10), '1.0 MB/s');
      expect(formatByteRate(1024 * 1024 * 1024 - 10000), '1.0 GB/s');

      // Truncated (>4096B) slog JSON line with ERROR inside msg must still classify as INFO.
      const truncatedJson =
          '[homeserver] {"time":"2026-12-19T12:00:00Z","level":"INFO","msg":"Previous ERROR recovered and very long payload without closing brace';
      expect(LogLineParser.detectLevel(truncatedJson), ParsedLogLevel.info);

      // Non-string node_id in fromUpstreamMap throws FormatException (not TypeError).
      expect(
        () => AgentProfile.fromUpstreamMap({
          'node_id': 123,
          'signal_url': 'ws://127.0.0.1:8888/ws',
          'target_url': 'http://127.0.0.1:8080',
        }),
        throwsFormatException,
      );
    });

    test('ReverseProxyTemplates.buildNginx splits non-443 portal + 443 sandbox and aligns cert paths', () {
      final splitSameCert = ReverseProxyTemplates.buildNginx(
        portalOrigin: 'https://portal.example.com:8443',
        sandboxOrigin: 'https://*.sbx.example.com',
        listenAddr: '127.0.0.1:8888',
        separateCerts: false,
      );
      expect('server {'.allMatches(splitSameCert).length, 2);
      expect(splitSameCert, contains('listen 8443 ssl http2;'));
      expect(splitSameCert, contains('listen 443 ssl http2;'));
      expect(
        '/etc/letsencrypt/live/portal.example.com/fullchain.pem'
            .allMatches(splitSameCert)
            .length,
        2,
      );
      expect(splitSameCert, contains('proxy_set_header X-Forwarded-Proto \$scheme;'));
      expect(splitSameCert, contains('proxy_buffering off;'));
    });
  });

  group('Credential Storage, Encrypted Migration & DPAPI Security Tests', () {
    test(
      'ConfigCryptoService real default Argon2id(19456, 2, 1) round-trips and enforces auth & AAD',
      () async {
        final payload = <String, dynamic>{
          'version': 3,
          'signal': {'addr': '127.0.0.1:8888', 'signal_secret': 'cluster-secret-0123456789'},
          'agents': [
            {
              'id': 'agent_1',
              'node_id': 'nas',
              'access_secret': 'visitor-pass-123',
            },
          ],
        };
        const pass = 'Correct-Horse-42!';

        // Real production Argon2id(19456, 2, 1) parameters
        final encryptedJson = await ConfigCryptoService.encryptBundleMap(
          payload,
          pass,
        );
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

        final decrypted = await ConfigCryptoService.decryptBundleJson(
          encryptedJson,
          pass,
        );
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
        badKdf['kdf_params'] = {
          'memory_kib': 8192,
          'iterations': 1,
          'parallelism': 1,
        };
        await expectLater(
          ConfigCryptoService.decryptBundleMap(badKdf, pass),
          throwsA(isA<EncryptedConfigAuthException>()),
        );
      },
    );

    test(
      'ConfigCryptoService validates export passphrases, DoS bounds, YamlMap, and inner payload rules',
      () async {
        // Passphrase validation: no silent trim, rune count >= 8
        expect(ConfigCryptoService.validateExportPassphrase(''), isNotNull);
        expect(ConfigCryptoService.validateExportPassphrase('1234567'), isNotNull);
        expect(ConfigCryptoService.validateExportPassphrase('🔐🔐🔐🔐'), isNotNull); // 4 runes (8 UTF-16 code units)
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
          utf8.encode(jsonEncode({'version': 3, 'protected_secrets': {'scheme': 'windows-dpapi-v1', 'blob': 'AA=='}})),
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
      },
    );

    test(
      'hasProxyCredentials fails closed and toYamlString(includeSecrets: true) avoids conflicts & leaks',
      () {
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
            (loadYaml(p.toYamlString(includeSecrets: false)) as YamlMap)
                .containsKey('proxy_url'),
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
        final dpapiOuter = localAgent.toJson(
          includeSecrets: false,
          includeLocalPaths: true,
        );
        expect(dpapiOuter['custom_binary_path'], '/opt/custom/agent');
        expect(dpapiOuter.containsKey('access_secret'), isFalse);
        expect(dpapiOuter.containsKey('proxy'), isFalse);

        final exportPlain = localAgent.toJson(
          includeSecrets: true,
          includeLocalPaths: false,
        );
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
      },
    );

    test(
      'Encrypted bundle export/import round-trips all secrets, rejects DPAPI files & >16MiB, and preserves draft Signal config',
      () async {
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
          dstRepo.importFromFile(
            encFile.path,
            onPassphraseRequired: () async => 'wrong-passphrase',
          ),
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
        await v2Bundle.writeAsString(
          jsonEncode({'version': 2, 'agents': <Object>[]}),
        );
        await expectLater(
          dstRepo.importFromFile(v2Bundle.path),
          throwsFormatException,
        );

        // Direct import of a DPAPI file containing protected_secrets must be rejected
        final dpapiFile = File(p.join(dstDir.path, 'dpapi_local.json'));
        await dpapiFile.writeAsString(
          jsonEncode({
            'version': 3,
            'agents': <Object>[],
            'protected_secrets': {'scheme': 'windows-dpapi-v1', 'blob': 'AAAA'},
          }),
        );
        await expectLater(
          dstRepo.importFromFile(dpapiFile.path),
          throwsFormatException,
        );

        // Oversized (>16 MiB) file must be rejected before reading
        final hugeFile = File(p.join(dstDir.path, 'huge.json'));
        final raf = await hugeFile.open(mode: FileMode.write);
        await raf.setPosition(ConfigRepository.maxImportFileBytes);
        await raf.writeByte(0x20);
        await raf.close();
        await expectLater(
          dstRepo.importFromFile(hugeFile.path),
          throwsFormatException,
        );
      },
    );

    test(
      'DPAPI envelope protocol persists version 3 with zero plaintext secrets, enforces fail-closed lock, and recovers cleanly',
      () async {
        final dir = Directory.systemTemp.createTempSync('wg_dpapi_proto_');
        addTearDown(() {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        });

        final protector = _FakeDpapiProtector();
        final repo = ConfigRepository(
          baseDirOverride: dir,
          secretProtector: protector,
        );
        await repo.init();
        expect(repo.credentialStorageMode, CredentialStorageMode.windowsDpapi);
        expect(repo.isWriteDisabled, isFalse);

        repo.updateSignalConfig(
          SignalServerConfig(
            addr: '127.0.0.1:8899',
            signalSecret: 'dpapi-signal-secret-0123456789',
          ),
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
          saveFailRepo.getById('default_home')!.copyWith(
            accessSecret: 'must-never-leak-plaintext',
          ),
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
          dir
              .listSync()
              .whereType<File>()
              .where((f) => p.basename(f.path).contains('.unreadable-')),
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
          dir
              .listSync()
              .whereType<File>()
              .where((f) => p.basename(f.path).contains('.unreadable-')),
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
        expect(
          recoverViaImport.getById('default_home')!.accessSecret,
          'dpapi-visitor-secret',
        );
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
        final resetDiskJson =
            jsonDecode(await cfgFile.readAsString()) as Map<String, dynamic>;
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
      },
    );

    test(
      'DPAPI init strips unauthenticated outer secrets, malformed-JSON recovery clears lastLoadError, and non-4p Argon2id memory_kib interoperates',
      () async {
        // 1. Protocol-relative proxy with '@' in authority fails closed
        expect(
          AgentProfile(id: 'pr', name: 'PR', proxy: '//@127.0.0.1:8080')
              .hasProxyCredentials,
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
                jsonEncode({
                  'version': 1,
                  'signal_secret': '',
                  'agents': <String, dynamic>{},
                }),
              ),
            ),
          ),
        );
        await File(p.join(dpapiDir.path, 'webrtc_gateway_config.json'))
            .writeAsString(
              jsonEncode({
                'version': 3,
                'signal': {
                  'addr': '127.0.0.1:8888',
                  'signal_secret': 'smuggled-signal-secret',
                },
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
                'protected_secrets': {
                  'scheme': WindowsDpapiProtector.dpapiScheme,
                  'blob': sealedEmpty,
                },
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

        // 3. Recovering from malformed JSON (where _canWrite remained true) via importFromFile clears lastLoadError
        final corruptDir = Directory.systemTemp.createTempSync('wg_corrupt_rec_');
        addTearDown(() {
          if (corruptDir.existsSync()) corruptDir.deleteSync(recursive: true);
        });
        await File(p.join(corruptDir.path, 'webrtc_gateway_config.json'))
            .writeAsString('{"version": 3, "agents": [BROKEN');
        final corruptRepo = ConfigRepository(baseDirOverride: corruptDir);
        await corruptRepo.init();
        expect(corruptRepo.lastLoadError, isNotNull);
        expect(corruptRepo.isWriteDisabled, isFalse);

        final validImport = File(p.join(corruptDir.path, 'valid.json'));
        await validImport.writeAsString(
          jsonEncode({
            'version': 3,
            'agents': [AgentProfile(id: 'restored', name: 'Restored', nodeId: 'restored').toJson()],
          }),
        );
        await corruptRepo.importFromFile(validImport.path);
        expect(corruptRepo.lastLoadError, isNull);
        expect(corruptRepo.getById('restored'), isNotNull);

        // 4. Non-4p-aligned memory_kib (8193) within bounds round-trips cleanly and matches standard RFC 9106 Argon2id
        final nonAligned = await ConfigCryptoService.encryptBundleMap(
          {'version': 3, 'agents': <Object>[]},
          'NonAligned-Pass-2026!',
          kdfParams: const Argon2idParams(
            memoryKib: 8193,
            iterations: 1,
            parallelism: 1,
          ),
        );
        final decryptedNonAligned = await ConfigCryptoService.decryptBundleJson(
          nonAligned,
          'NonAligned-Pass-2026!',
        );
        expect(decryptedNonAligned['version'], 3);

        // Cross-check ConfigCryptoService output against independent standard Argon2id + AesGcm decryption
        final stdEnvelope = jsonDecode(
          await ConfigCryptoService.encryptBundleMap(
            {'version': 3, 'settings': {'locale': 'en'}},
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
      },
    );

    test(
      'WindowsDpapiProtector real crypt32.dll round-trip and tamper rejection',
      () {
        final protector = WindowsDpapiProtector();
        expect(protector.scheme, WindowsDpapiProtector.dpapiScheme);
        expect(protector.isActive, isTrue);

        final plaintext = Uint8List.fromList(
          utf8.encode('{"signal_secret":"win-dpapi-real-secret-123456"}'),
        );
        final protected = protector.protect(plaintext);
        expect(protected, isNotEmpty);
        expect(utf8.decode(protected, allowMalformed: true), isNot(contains('win-dpapi-real-secret')));

        final restored = protector.unprotect(protected);
        expect(restored, equals(plaintext));

        // Empty plaintext round-trip must not dereference null
        final emptyProtected = protector.protect(Uint8List(0));
        expect(protector.unprotect(emptyProtected), isEmpty);

        // Empty ciphertext must fail closed
        expect(
          () => protector.unprotect(Uint8List(0)),
          throwsA(isA<SecretProtectionException>()),
        );

        // Tampered ciphertext must fail closed
        final tampered = Uint8List.fromList(protected);
        tampered[tampered.length - 1] ^= 0xFF;
        expect(
          () => protector.unprotect(tampered),
          throwsA(isA<SecretProtectionException>()),
        );
      },
      skip: !Platform.isWindows,
    );
  });
}
