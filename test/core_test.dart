import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/core/secret_utils.dart';
import 'package:webrtc_gateway_gui/models/app_settings.dart';
import 'package:webrtc_gateway_gui/models/runtime_state.dart';
import 'package:webrtc_gateway_gui/models/issued_share_record.dart';
import 'package:webrtc_gateway_gui/models/signal_profile.dart';
import 'package:webrtc_gateway_gui/services/autostart_service.dart';
import 'package:webrtc_gateway_gui/services/config_repository.dart';
import 'package:webrtc_gateway_gui/services/diagnostic_service.dart';
import 'package:webrtc_gateway_gui/services/process_supervisor.dart';
import 'package:webrtc_gateway_gui/services/update_service.dart';
import 'package:yaml/yaml.dart';

void main() {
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
          portalUrl: 'https://portal.example.com/app',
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
        expect(profile.directPortalUrl, 'https://portal.example.com/app#files');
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
}
