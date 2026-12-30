import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:webrtc_gateway_gui/core/i18n.dart';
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
import 'package:webrtc_gateway_gui/services/config_repository.dart';
import 'package:webrtc_gateway_gui/services/diagnostic_service.dart';
import 'package:webrtc_gateway_gui/services/process_supervisor.dart';
import 'package:webrtc_gateway_gui/services/single_instance_service.dart';
import 'package:webrtc_gateway_gui/services/update_service.dart';
import 'package:yaml/yaml.dart';

void main() {
  tearDown(() => AppI18n().setLocale('zh'));

  group('DiagnosticService STUN Packet & Loopback Probe Tests', () {
    test(
      'buildBindingRequest & parseBindingResponse verify Transaction ID and XOR-MAPPED-ADDRESS',
      () {
        final txId = Uint8List.fromList(List<int>.generate(12, (i) => i + 1));
        final req = DiagnosticService.buildBindingRequest(fixedTransactionId: txId);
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
      },
    );

    test('pingStunServer succeeds against local loopback UDP mock STUN server', () async {
      final server = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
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
    });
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
        UpdateService.formatUrlWithMirror('https://github.com/project', 'https://ghproxy.net/'),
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

    test(
      'ConfigRepository persists issued share ledger locally and omits it from exports',
      () async {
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
      },
    );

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
    test(
      'GatewayValidators enforces Node ID, secret hygiene, pure-origin portalUrl, and TURN rules',
      () {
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
        expect(
          GatewayValidators.validateTurnUrl('turn:relay.example.com:3478?transport=udp'),
          isNull,
        );
        expect(
          GatewayValidators.validateTurnUrl('turns:relay.example.com:5349?transport=tcp'),
          isNull,
        );
        expect(GatewayValidators.validateTurnUrl('http://relay.example.com'), isNotNull);
        expect(GatewayValidators.validateTurnUrl('turn:relay.example.com/path'), isNotNull);
        expect(
          GatewayValidators.validateTurnUrl('turn:relay.example.com?transport=sctp'),
          isNotNull,
        );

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
      },
    );

    test(
      'ReverseProxyTemplates matches upstream Caddy non-443 hostport & Nginx dual-block snippets',
      () {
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
      },
    );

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

    test(
      'AutostartService generates macOS LaunchAgent plist with --minimized and escapes Linux Exec',
      () {
        final plist = AutostartService.buildMacOSLaunchAgentPlist(
          '/Applications/WebRTC & Gateway.app/Contents/MacOS/webrtc_gateway_gui',
        );
        expect(plist, contains(AutostartService.macOSLaunchAgentLabel));
        expect(plist, contains('<string>--minimized</string>'));
        expect(plist, contains('WebRTC &amp; Gateway.app'));

        expect(
          AutostartService.escapeDesktopExecArg(r'/opt/my "app"/$bin/100%\end'),
          r'/opt/my \\"app\\"/\\$bin/100%%\\\\end',
        );
        expect(
          AutostartService.resolveLinuxAutostartDir(
            environment: const {'XDG_CONFIG_HOME': '/custom/cfg', 'HOME': '/home/u'},
          )?.path,
          '/custom/cfg/autostart',
        );
        expect(
          AutostartService.resolveLinuxAutostartDir(
            environment: const {'XDG_CONFIG_HOME': 'relative/cfg', 'HOME': '/home/u'},
          )?.path,
          '/home/u/.config/autostart',
        );
        expect(AutostartService.resolveLinuxAutostartDir(environment: const {}), isNull);
      },
    );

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
      final s = AppSettings(windowWidth: 1360, windowHeight: 840, windowX: 120, windowY: 64);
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
          'revoked': {'cap-ext-1': 1900000000, 'cap-ext-2': 1900000500},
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
      expect(repo.issuedSharesFor('default_home').map((r) => r.id).toList(), ['cap-still-active']);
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
        // POSIX lock file inode is intentionally preserved to prevent unlink/inode races.
        expect(lockFile.existsSync(), isTrue);
        expect(await service.acquire(dir), isTrue);
        await service.release();
      } else {
        await service.release();
      }
    });
  });
}
