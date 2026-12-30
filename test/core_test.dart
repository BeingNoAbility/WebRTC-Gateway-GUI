import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:webrtc_gateway_gui/core/i18n.dart';
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/models/app_settings.dart';
import 'package:webrtc_gateway_gui/models/signal_profile.dart';
import 'package:webrtc_gateway_gui/services/config_repository.dart';
import 'package:webrtc_gateway_gui/services/process_supervisor.dart';
import 'package:yaml/yaml.dart';

void main() {
  tearDown(() => AppI18n().setLocale('zh'));

  group('WebRTC Gateway v5 configuration', () {
    test('agent YAML uses the real Go schema and omits credentials by default', () {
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
    });

    test('legacy signed-only or implicit public profiles require authorization', () {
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
      expect(AgentProfile.fromJson({'allow_public': true}).allowPublic, isTrue);
    });

    test('signal defaults are local and require agent authentication', () {
      final signal = SignalServerConfig();
      expect(signal.addr, '127.0.0.1:8888');
      expect(signal.dev, isTrue);
      expect(signal.allowAnonymousAgents, isFalse);
      expect(signal.portalWebUrl, 'http://127.0.0.1:8888');
      expect(SignalServerConfig.normalizeLoopbackHostPort('[::]:8888'), '127.0.0.1:8888');
      expect(SignalServerConfig.normalizeLoopbackHostPort('[::1]:8888'), '[::1]:8888');
      final imported = SignalServerConfig.fromUpstreamMap({
        'addr': ':8888',
        'portal_origin': 'https://portal.example.com',
        'sandbox_origin': 'https://*.sandbox.example.net',
        'static_dir': r'C:\App\dist',
        'signal_secret': 'cluster-test-secret',
      });
      expect(imported.portalWebUrl, imported.portalOrigin);
      final devWithStaleOrigin = SignalServerConfig(
        addr: '0.0.0.0:8888',
        dev: true,
        portalOrigin: 'https://stale.example.com',
      );
      expect(devWithStaleOrigin.portalWebUrl, 'http://127.0.0.1:8888');
      final devTlsWithStaleOrigin = SignalServerConfig(
        addr: '127.0.0.1:8443',
        dev: true,
        tlsAuto: true,
        portalOrigin: 'https://stale.example.com',
      );
      expect(devTlsWithStaleOrigin.portalWebUrl, 'https://127.0.0.1:8443');
      final yaml = loadYaml(imported.toYamlString()) as YamlMap;
      expect(yaml['sandbox_origin'], imported.sandboxOrigin);
      expect(yaml['static_dir'], imported.staticDir);
      expect(yaml.containsKey('signal_secret'), isFalse);
    });

    test('agent & signal models and CLI args align with upstream v5.0.0 schema', () {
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

      final agentArgs = ProcessSupervisor.buildAgentArgs(staticAgent, metricsPort: 9091);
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
      expect(signalYaml['bound_keys_file'], '/var/lib/webrtc-gateway/bound-keys.json');

      final signalArgs = ProcessSupervisor.buildSignalArgs(signal);
      expect(signalArgs, contains('-allow-same-site-sandbox'));
      expect(signalArgs, contains('-allow-all-origins'));
      expect(signalArgs, contains('-allow-force-rekey=true'));
      expect(signalArgs, containsAllInOrder(['-max-ip-msgs', '240']));
      expect(signalArgs, containsAllInOrder(['-client-ip-header', 'CF-Connecting-IP']));
    });

    test('fromUpstreamMap rejects mutually exclusive ephemeral_identity and identity_key', () {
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
    });

    test(
      'generateUniqueId, fromJson and fromUpstreamMap produce unique IDs under coarse clocks',
      () {
        addTearDown(() => AgentProfile.nowMicrosecondsOverride = null);
        final idPattern = RegExp(r'^agent_\d+$');

        // Tight loop on real clock (missing id in payload).
        final realJsonIds = <String>{
          for (var i = 0; i < 32; i++) AgentProfile.fromJson({'node_id': 'json-real-$i'}).id,
        };
        expect(realJsonIds.length, 32);
        expect(realJsonIds.every(idPattern.hasMatch), isTrue);

        final realUpstreamIds = <String>{
          for (var i = 0; i < 32; i++)
            AgentProfile.fromUpstreamMap({
              'node_id': 'up-real-$i',
              'signal_url': 'ws://127.0.0.1:8888/ws',
              'target_url': 'http://127.0.0.1:8080',
            }).id,
        };
        expect(realUpstreamIds.length, 32);
        expect(realUpstreamIds.every(idPattern.hasMatch), isTrue);

        // Frozen coarse clock: consecutive default IDs stay strictly unique and monotonic.
        final baseline = AgentProfile.generateUniqueId();
        final baseStamp = int.parse(baseline.substring('agent_'.length));
        final futureStamp = baseStamp + 1000;
        AgentProfile.nowMicrosecondsOverride = () => futureStamp;

        // Avoids pre-occupied future timestamp IDs (List and Set inputs).
        final skippedFromList = AgentProfile.generateUniqueId([
          'agent_$futureStamp',
          'agent_${futureStamp + 1}',
        ]);
        expect(skippedFromList, 'agent_${futureStamp + 2}');

        final skippedFromSet = AgentProfile.generateUniqueId({
          'agent_${futureStamp + 3}',
          'agent_${futureStamp + 4}',
        });
        expect(skippedFromSet, 'agent_${futureStamp + 5}');

        // Tight loop under frozen clock for fromJson and fromUpstreamMap.
        final frozenIds = <String>{
          for (var i = 0; i < 16; i++) AgentProfile.fromJson({'node_id': 'json-frozen-$i'}).id,
          for (var i = 0; i < 16; i++)
            AgentProfile.fromUpstreamMap({
              'node_id': 'up-frozen-$i',
              'signal_url': 'ws://127.0.0.1:8888/ws',
              'target_url': 'http://127.0.0.1:8080',
            }).id,
        };
        expect(frozenIds.length, 32);

        // Clock rollback still yields strictly greater stamp.
        AgentProfile.nowMicrosecondsOverride = () => futureStamp - 5000;
        final afterRollback = AgentProfile.generateUniqueId();
        final rollbackStamp = int.parse(afterRollback.substring('agent_'.length));
        expect(rollbackStamp, futureStamp + 38);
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
        repo.addProfile(AgentProfile(id: 'node_$i', name: 'Node $i', nodeId: 'node-$i'));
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
      await expectLater(repo.importFromFile(file.path), throwsFormatException);
      expect(repo.profiles.single, same(original));
    });

    test('unreadable settings lock repo read-only without backup spam until explicit reset', () async {
      final original = File(p.join(tempDir.path, 'webrtc_gateway_config.json'));
      const malformed = '{"agents":';
      await original.writeAsString(malformed);

      // Repeated init() calls on malformed JSON fail closed and never spam .unreadable-* copies.
      for (var i = 0; i < 2; i++) {
        final repo = ConfigRepository(baseDirOverride: tempDir);
        await repo.init();
        expect(repo.isWriteDisabled, isTrue);
        expect(repo.lastLoadError, isNotNull);
        await repo.save();
        expect(await original.readAsString(), malformed);
      }
      expect(
        tempDir.listSync().whereType<File>().where(
          (file) => p.basename(file.path).contains('.unreadable-'),
        ),
        isEmpty,
      );

      // Unsupported future schema version also fails closed with zero backup spam.
      await original.writeAsString('{"version": 99, "agents": []}');
      final futureRepo = ConfigRepository(baseDirOverride: tempDir);
      await futureRepo.init();
      expect(futureRepo.isWriteDisabled, isTrue);
      expect(futureRepo.lastLoadError, isNotNull);
      await futureRepo.save();
      expect(await original.readAsString(), '{"version": 99, "agents": []}');
      expect(
        tempDir.listSync().whereType<File>().where(
          (file) => p.basename(file.path).contains('.unreadable-'),
        ),
        isEmpty,
      );

      // Explicit resetUnreadableConfig() creates one backup, restores defaults, and unlocks saving.
      await futureRepo.resetUnreadableConfig();
      expect(futureRepo.isWriteDisabled, isFalse);
      expect(futureRepo.lastLoadError, isNull);
      final backups = tempDir
          .listSync()
          .whereType<File>()
          .where((file) => p.basename(file.path).contains('.unreadable-'))
          .toList();
      expect(backups.length, 1);
      expect(await backups.single.readAsString(), '{"version": 99, "agents": []}');
      if (!Platform.isWindows) {
        final mode = (await original.stat()).mode & 0x1FF;
        expect(mode, 0x180);
      }
    });

    test(
      'POSIX secret exports enforce 0600 and single-signal JSON enforces key whitelist',
      () async {
        final repo = ConfigRepository(baseDirOverride: tempDir);
        await repo.init();
        repo.updateSignalConfig(
          SignalServerConfig(addr: '127.0.0.1:8888', signalSecret: '0123456789abcdef'),
        );
        await repo.save();

        if (!Platform.isWindows) {
          final bundlePath = p.join(tempDir.path, 'sec_bundle.json');
          final agYamlPath = p.join(tempDir.path, 'sec_agent.yaml');
          final sgYamlPath = p.join(tempDir.path, 'sec_signal.yaml');
          await repo.exportAllToFile(bundlePath, includeSecrets: true);
          await repo.exportUpstreamAgentYaml(
            repo.profiles.single.id,
            agYamlPath,
            includeSecrets: true,
          );
          await repo.exportUpstreamSignalYaml(sgYamlPath, includeSecrets: true);
          for (final path in [
            p.join(tempDir.path, 'webrtc_gateway_config.json'),
            bundlePath,
            agYamlPath,
            sgYamlPath,
          ]) {
            expect((await File(path).stat()).mode & 0x1FF, 0x180, reason: path);
          }
        }

        // Single-signal JSON rejects unknown keys and non-boolean auto_start while permitting bool.
        final rogueSignal = File(p.join(tempDir.path, 'rogue_signal.json'));
        await rogueSignal.writeAsString(jsonEncode({'addr': '127.0.0.1:8888', 'rogue_key': true}));
        await expectLater(repo.importFromFile(rogueSignal.path), throwsFormatException);

        for (final badAutoStart in <Object>['yes', 1]) {
          final badAutoSignal = File(p.join(tempDir.path, 'bad_auto_signal.json'));
          await badAutoSignal.writeAsString(
            jsonEncode({'addr': '127.0.0.1:8889', 'dev': true, 'auto_start': badAutoStart}),
          );
          await expectLater(repo.importFromFile(badAutoSignal.path), throwsFormatException);
        }
        expect(repo.signalConfig.addr, '127.0.0.1:8888');

        final validSignal = File(p.join(tempDir.path, 'valid_signal.json'));
        await validSignal.writeAsString(
          jsonEncode({'addr': '127.0.0.1:8889', 'dev': true, 'auto_start': true}),
        );
        final imported = await repo.importFromFile(validSignal.path);
        expect(imported['signal'], isTrue);
        expect(repo.signalConfig.autoStart, isTrue);
      },
    );

    test('export omits passwords and import preserves an existing ID', () async {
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
      expect(repo.exportBundleJson(), isNot(contains('fixture-proxy-secret')));
      expect(existing.toYamlString(), isNot(contains('fixture-proxy-secret')));

      await File(output).writeAsString(text.replaceAll('default_home', 'other-id'));
      await repo.importFromFile(output);
      expect(repo.profiles.single.id, existing.id);
      expect(repo.profiles.single.accessSecret, existing.accessSecret);
      expect(repo.profiles.single.proxy, existing.proxy);
    });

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
      expect(updated.id, 'default_home'); // Preserves local profile id on collision
      expect(updated.dirPath, r'C:\Users\Test\Files');
      expect(updated.maxStreams, 1024);

      final emptyFile = File(p.join(tempDir.path, 'empty.yaml'));
      await emptyFile.writeAsString('   ');
      await expectLater(repo.importFromFile(emptyFile.path), throwsA(isA<FormatException>()));
    });

    test('importFromFile accepts single GUI Agent JSON (including dir mode) while keeping YAML fail-closed', () async {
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
      final imported = repo.profiles.firstWhere((p) => p.nodeId == 'docs-node');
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
      final upstreamJsonFile = File(p.join(tempDir.path, 'upstream_agent.json'));
      await upstreamJsonFile.writeAsString(
        jsonEncode({
          'node_id': 'upstream-json-node',
          'signal_url': 'wss://signal.example.com/ws',
          'target_url': 'http://127.0.0.1:9000',
          'ready_file': '/tmp/external.ready.json',
        }),
      );
      final upstreamSummary = await repo.importFromFile(upstreamJsonFile.path);
      expect(upstreamSummary['type'], 'upstream_agent');
      expect(upstreamSummary['ignored_ready_file'], isTrue);
      expect(repo.profiles.any((p) => p.nodeId == 'upstream-json-node'), isTrue);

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
      await expectLater(repo.importFromFile(badYaml.path), throwsFormatException);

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
      await fileModeJson.writeAsString(jsonEncode(fileModeProfile.toJson(includeSecrets: true)));
      final fileSummary = await repo.importFromFile(fileModeJson.path);
      expect(fileSummary['type'], 'agent');
      final importedFile = repo.profiles.firstWhere((p) => p.nodeId == 'iso-node');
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
      await expectLater(repo.importFromFile(reservedIdJson.path), throwsFormatException);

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
      await expectLater(repo.importFromFile(emptyIdJson.path), throwsFormatException);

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
      await expectLater(repo.importFromFile(mixedJson.path), throwsFormatException);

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
      await expectLater(repo.importFromFile(typoUpstreamJson.path), throwsFormatException);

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
      await expectLater(repo.importFromFile(badModeJson.path), throwsFormatException);

      final badNodeIdJson = File(p.join(tempDir.path, 'bad_node_id.json'));
      await badNodeIdJson.writeAsString(
        jsonEncode({
          'id': 'bad_node_1',
          'node_id': 12345,
          'mode': 'target',
          'signal': 'ws://127.0.0.1:8888/ws',
        }),
      );
      await expectLater(repo.importFromFile(badNodeIdJson.path), throwsFormatException);

      final conflictingIdsJson = File(p.join(tempDir.path, 'conflicting_ids.json'));
      await conflictingIdsJson.writeAsString(
        jsonEncode({
          'id': 'default_home',
          'node_id': 'docs-node',
          'mode': 'target',
          'signal': 'ws://127.0.0.1:8888/ws',
        }),
      );
      await expectLater(repo.importFromFile(conflictingIdsJson.path), throwsFormatException);

      expect(repo.profiles, equals(snapshotBeforeFailures));
    });

    test('ConfigRepository default seeded profile name follows AppI18n locale', () async {
      addTearDown(() => AppI18n().setLocale('zh'));
      AppI18n().setLocale('en');
      final enRepo = ConfigRepository(inMemory: true);
      await enRepo.init();
      expect(enRepo.profiles.single.name, 'Local Reverse Proxy (Home NAS / Web)');
      expect(RegExp(r'[\u4e00-\u9fff]').hasMatch(enRepo.profiles.single.name), isFalse);
    });
  });
}
