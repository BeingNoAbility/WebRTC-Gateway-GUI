import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/models/signal_profile.dart';
import 'package:webrtc_gateway_gui/services/gateway_share_service.dart';
import 'package:webrtc_gateway_gui/services/metrics_service.dart';
import 'package:webrtc_gateway_gui/services/process_supervisor.dart';

const agentMetrics = '''
# TYPE webrtc_agent_active_sessions gauge
webrtc_agent_active_sessions 3
webrtc_agent_active_streams 14
webrtc_agent_auth_success_total 40
webrtc_agent_auth_failure_total 2
webrtc_agent_streams_served_total 114
webrtc_agent_mux_inbound_bytes 2048
''';

const agentMetricsV51 = '''
# TYPE webrtc_agent_active_sessions gauge
webrtc_agent_active_sessions 3
webrtc_agent_active_streams 14
webrtc_agent_auth_success_total 40
webrtc_agent_auth_failure_total 2
webrtc_agent_streams_served_total 114
webrtc_agent_mux_inbound_bytes 2048
webrtc_agent_tx_bytes_total 524288
webrtc_agent_rx_bytes_total 1048576
webrtc_agent_signaling_connected 1
webrtc_agent_signaling_reconnects_total 2
webrtc_agent_ice_failed_total 1
webrtc_agent_upstream_errors_total 3
webrtc_agent_build_info{version="v5.1.0"} 1
''';

void main() {
  group('Version 5 observability', () {
    test('parses upstream counters and gauges with their original meanings', () {
      final snapshot = MetricsService.parseAgentMetrics(agentMetrics)!;
      expect(snapshot.activeSessions, 3);
      expect(snapshot.activeStreams, 14);
      expect(snapshot.authSuccessTotal, 40);
      expect(snapshot.authFailureTotal, 2);
      expect(snapshot.streamsServedTotal, 114);
      expect(snapshot.muxInboundBytes, 2048);
      expect(snapshot.hasTrafficCounters, isFalse);
      expect(snapshot.txBytesTotal, isNull);
      expect(snapshot.buildVersion, isNull);
      expect(MetricsService.parseAgentMetrics('webrtc_agent_active_sessions 0'), isNull);
    });

    test('parses v5.1 extended Agent & Signal Prometheus metrics including labeled samples and escapes', () {
      final agentSnap = MetricsService.parseAgentMetrics(agentMetricsV51)!;
      expect(agentSnap.hasTrafficCounters, isTrue);
      expect(agentSnap.txBytesTotal, 524288);
      expect(agentSnap.rxBytesTotal, 1048576);
      expect(agentSnap.signalingConnected, 1);
      expect(agentSnap.signalingReconnectsTotal, 2);
      expect(agentSnap.iceFailedTotal, 1);
      expect(agentSnap.upstreamErrorsTotal, 3);
      expect(agentSnap.buildVersion, 'v5.1.0');

      const signalBody = r'''
webrtc_gateway_registered_nodes 2
webrtc_gateway_active_clients 5
webrtc_gateway_signaling_messages_total 42
webrtc_gateway_ratelimit_rejected_total 3
webrtc_gateway_agent_rejections_total{code="auth_failed"} 4
webrtc_gateway_agent_rejections_total{code="key_mismatch"} 1
webrtc_gateway_agent_rejections_total{code="rate_limited"} 0
webrtc_gateway_agent_rejections_total{code="invalid_node"} 0
webrtc_gateway_agent_rejections_total{code="capacity"} 0
webrtc_gateway_agent_rejections_total{code="protocol_error"} 2
webrtc_gateway_build_info{version="v5.1.0\\n\"test\""} 1
''';
      final sigSnap = MetricsService.parseSignalMetrics(signalBody)!;
      expect(sigSnap.registeredNodes, 2);
      expect(sigSnap.activeClients, 5);
      expect(sigSnap.totalAgentRejections, 7);
      expect(sigSnap.agentRejectionsByCode['auth_failed'], 4);
      expect(sigSnap.agentRejectionsByCode['key_mismatch'], 1);
      expect(sigSnap.agentRejectionsByCode['protocol_error'], 2);
      // Single-pass unescaping must turn \\n into literal \n, NOT a newline.
      expect(sigSnap.buildVersion, r'v5.1.0\n"test"');
    });

    test('tracks registration independently of the metrics endpoint', () async {
      var registered = false;
      var node = 'nas';
      final service = MetricsService(
        httpClient: MockClient((request) async {
          if (request.url.path == '/healthz') {
            return http.Response(
              jsonEncode({
                'status': registered ? 'ok' : 'connecting',
                'version': 'v5.0.2',
                'node': node,
              }),
              registered ? 200 : 503,
            );
          }
          return http.Response(agentMetrics, 200);
        }),
      );
      addTearDown(service.dispose);

      await service.pollMetrics('profile', 9091, expectedNodeId: 'nas');
      expect(service.getLatest('profile')?.activeStreams, 14);
      expect(service.getSignalingRegistered('profile'), isFalse);
      registered = true;
      await service.pollMetrics('profile', 9091, expectedNodeId: 'nas');
      expect(service.getSignalingRegistered('profile'), isTrue);
      service.clearProfile('profile');
      node = 'other';
      await service.pollMetrics('profile', 9091, expectedNodeId: 'nas');
      expect(service.getSignalingRegistered('profile'), isNull);
    });

    test('clearing a process discards an in-flight result', () async {
      final response = Completer<http.Response>();
      final service = MetricsService(httpClient: MockClient((_) => response.future));
      addTearDown(service.dispose);

      final pending = service.pollMetrics('profile', 9091);
      service.clearProfile('profile');
      response.complete(http.Response(agentMetrics, 200));
      expect(await pending, isNull);
      expect(service.getLatest('profile'), isNull);
    });

    test('signal scraping requires a dedicated metrics address', () async {
      final requests = <Uri>[];
      final service = MetricsService(
        httpClient: MockClient((request) async {
          requests.add(request.url);
          return http.Response('''
webrtc_gateway_registered_nodes 1
webrtc_gateway_active_clients 2
webrtc_gateway_signaling_messages_total 3
webrtc_gateway_ratelimit_rejected_total 4
''', 200);
        }),
      );
      addTearDown(service.dispose);

      expect(await service.pollSignalMetrics(SignalServerConfig(metricsAddr: '')), isNull);
      expect(requests, isEmpty);
      final metrics = await service.pollSignalMetrics(
        SignalServerConfig(metricsAddr: '127.0.0.1:9090', tlsAuto: true),
      );
      expect(requests.single, Uri.parse('http://127.0.0.1:9090/metrics'));
      expect(metrics?.registeredNodes, 1);
      expect(metrics?.ratelimitRejectedTotal, 4);
    });
  });

  group('CLI-backed capability links', () {
    final profile = AgentProfile(
      id: 'profile',
      name: 'NAS',
      nodeId: 'nas',
      signalUrl: 'wss://portal.example.com/ws',
    );
    const jti = 'cap-0HlNBQDgSjJaRqQt';
    final payload = base64Url
        .encode(utf8.encode(jsonEncode({'v': 7, 'node': 'nas', 'jti': jti, 'exp': 1800000000})))
        .replaceAll('=', '');
    final signature = base64Url.encode(List<int>.filled(64, 1)).replaceAll('=', '');
    final coreLink =
        'https://portal.example.com/#nas?pk=1qfrCuKIGT80vTePo19iGg&cap=$payload.$signature';
    final subpathPortal = AgentProfile(
      id: 'file-profile',
      name: 'NAS via subpath',
      nodeId: 'nas',
      signalUrl: 'wss://portal.example.com/ws',
      portalUrl: 'https://portal.example.com/index.html',
    );

    test('mints through the core and passes the returned identifier for revoke', () async {
      final commands = <List<String>>[];
      final service = GatewayShareService((commandProfile, command) async {
        expect(commandProfile, same(profile));
        commands.add(command);
        return ProcessResult(1, 0, '$coreLink\n', '');
      });

      final share = await service.mint(
        profile,
        lifetime: const Duration(hours: 1),
        path: '/public',
        readOnly: true,
        maxConnections: 2,
      );
      expect(share.url, coreLink);
      expect(share.id, jti);
      expect(share.expiresAt.millisecondsSinceEpoch, 1800000000000);
      await service.revoke(profile, share);
      expect(commands, [
        ['-mint-link', '3600s', '-mint-path', '/public', '-mint-readonly', '-mint-max-conns', '2'],
        ['-revoke-cap', jti],
      ]);
    });

    test('rejects links for another node or portal', () {
      expect(
        () => GatewayShareService.parseShare(profile, coreLink.replaceFirst('#nas', '#other')),
        throwsFormatException,
      );
      expect(
        () => GatewayShareService.parseShare(
          profile,
          coreLink.replaceFirst('portal.example.com', 'other.example.com'),
        ),
        throwsFormatException,
      );
    });

    test(
      'rejects subpath portalUrl, invalid lifetime, and invalid path prefix per upstream v5.0.2',
      () async {
        final service = GatewayShareService((_, _) async {
          return ProcessResult(1, 0, '$coreLink\n', '');
        });
        await expectLater(
          service.mint(subpathPortal, lifetime: const Duration(hours: 1)),
          throwsFormatException,
        );
        await expectLater(service.mint(profile, lifetime: Duration.zero), throwsFormatException);
        await expectLater(
          service.mint(profile, lifetime: const Duration(days: 366)),
          throwsFormatException,
        );
        await expectLater(
          service.mint(profile, lifetime: const Duration(hours: 1), path: '/a/../secret'),
          throwsFormatException,
        );
      },
    );

    test(
      'accepts only an origin-and-node matching core pin and builds offline pinned URL from pkHash',
      () {
        const pin = 'https://portal.example.com/#nas?pk=1qfrCuKIGT80vTePo19iGg';
        expect(GatewayShareService.pinnedAccessUrl(profile, pin), pin);
        expect(GatewayShareService.extractPkHash(pin), '1qfrCuKIGT80vTePo19iGg');
        expect(GatewayShareService.pinnedUrlFromPkHash(profile, '1qfrCuKIGT80vTePo19iGg'), pin);
        for (final invalid in [
          pin.replaceFirst('#nas', '#other'),
          pin.replaceFirst('https:', 'http:'),
          pin.replaceFirst('.com/', '.com:8443/'),
          pin.replaceFirst('.com/', '.com/elsewhere/'),
          pin.replaceFirst('.com/', '.other/'),
          '$pin&cap=unexpected',
        ]) {
          expect(GatewayShareService.pinnedAccessUrl(profile, invalid), isNull);
        }
      },
    );

    test('surfaces clean slog failure summary when mint or revoke fails', () async {
      final service = GatewayShareService((_, _) async {
        return ProcessResult(
          1,
          1,
          '',
          'time=2026-12-19T12:00:00Z level=ERROR msg="Identity key error: permission denied" component=agent\n',
        );
      });
      await expectLater(
        service.mint(profile, lifetime: const Duration(hours: 1)),
        throwsA(
          isA<GatewayShareException>().having(
            (e) => e.message,
            'message',
            'Identity key error: permission denied',
          ),
        ),
      );
    });
  });

  group('Upstream v5.1.0 YAML & Fail-Closed CLI contracts', () {
    test('SignalServerConfig.toYamlString omits origin fields in dev mode while CLI builders remain Fail-Closed', () {
      final devDraft = SignalServerConfig(
        addr: '127.0.0.1:8888',
        dev: true,
        portalOrigin: 'https://portal.example.com',
        sandboxOrigin: 'https://*.sandbox.example.net',
        allowSameSiteSandbox: true,
        signalSecret: '0123456789abcdef',
      );
      final devYaml = devDraft.toYamlString(includeSecrets: true);
      expect(devYaml, contains('dev: true'));
      expect(devYaml, isNot(contains('portal_origin:')));
      expect(devYaml, isNot(contains('sandbox_origin:')));
      expect(devYaml, isNot(contains('allow_same_site_sandbox:')));

      final prodYaml = SignalServerConfig(
        addr: '127.0.0.1:8888',
        dev: false,
        portalOrigin: 'https://portal.example.com',
        sandboxOrigin: 'https://*.sandbox.example.net',
        allowSameSiteSandbox: true,
        signalSecret: '0123456789abcdef',
      ).toYamlString(includeSecrets: true);
      expect(prodYaml, contains('portal_origin: "https://portal.example.com"'));
      expect(prodYaml, contains('sandbox_origin: "https://*.sandbox.example.net"'));
      expect(prodYaml, contains('allow_same_site_sandbox: true'));

      // Fail-Closed: buildSignalArgs never silently strips nodeSecretsFile under allowAnonymousAgents,
      // and buildAgentArgs never silently strips sni/insecureTarget in target mode.
      final conflictSignalArgs = ProcessSupervisor.buildSignalArgs(
        SignalServerConfig(allowAnonymousAgents: true, nodeSecretsFile: '/tmp/nodes.txt'),
      );
      expect(
        conflictSignalArgs,
        containsAll(['-allow-anonymous-agents', '-node-secrets-file', '/tmp/nodes.txt']),
      );

      final targetAgentArgs = ProcessSupervisor.buildAgentArgs(
        AgentProfile(
          id: 'a1',
          name: 'A1',
          nodeId: 'a1',
          mode: TunnelMode.target,
          target: 'http://127.0.0.1:8080',
          sni: 'backend.local',
          insecureTarget: true,
          allowPublic: true,
        ),
        metricsPort: 0,
      );
      expect(targetAgentArgs, containsAll(['-sni', 'backend.local', '-insecure-target']));
    });

    final ext = Platform.isWindows ? '.exe' : '';
    final signalBin = File(p.join(Directory.current.path, 'bin', 'signal$ext'));
    final agentBin = File(p.join(Directory.current.path, 'bin', 'agent$ext'));
    test(
      'real v5.1.0 signal & agent binaries accept exported YAML matrix via -check',
      () async {
        final dir = await Directory.systemTemp.createTemp('gw_yaml_check_matrix_');
        addTearDown(() => dir.delete(recursive: true));

        final sampleFile = File(p.join(dir.path, 'sample.txt'))..writeAsStringSync('ok');
        final boundKeys = p.join(dir.path, 'bound-keys.json');

        Future<void> runCheck(File bin, String name, String yaml) async {
          final cfg = File(p.join(dir.path, '$name.yaml'))..writeAsStringSync(yaml);
          final res = await Process.run(bin.path, ['-config', cfg.path, '-check']);
          expect(
            res.exitCode,
            0,
            reason: '$name -check failed (exit ${res.exitCode}):\n${res.stderr}\nYAML:\n$yaml',
          );
        }

        // Signal dev mode with stale prod origins in draft must pass real signal -check.
        await runCheck(
          signalBin,
          'signal_dev',
          SignalServerConfig(
            addr: '127.0.0.1:8888',
            dev: true,
            portalOrigin: 'https://portal.example.com',
            sandboxOrigin: 'https://*.sandbox.example.net',
            allowSameSiteSandbox: true,
            signalSecret: '0123456789abcdef',
            boundKeysFile: boundKeys,
          ).toYamlString(includeSecrets: true),
        );

        // Signal prod mode with explicit cross-site origins.
        await runCheck(
          signalBin,
          'signal_prod',
          SignalServerConfig(
            addr: '127.0.0.1:8888',
            dev: false,
            portalOrigin: 'https://portal.example.com',
            sandboxOrigin: 'https://*.sandbox.example.net',
            signalSecret: '0123456789abcdef',
            boundKeysFile: boundKeys,
          ).toYamlString(includeSecrets: true),
        );

        // Agent target, dir, and file modes.
        await runCheck(
          agentBin,
          'agent_target',
          AgentProfile(
            id: 't1',
            name: 'T1',
            nodeId: 'check-target',
            mode: TunnelMode.target,
            target: 'http://127.0.0.1:8080',
            signalUrl: 'ws://127.0.0.1:8888/ws',
            allowInsecureSignal: true,
            accessSecret: 'visitor-pass-1234',
            ephemeralIdentity: true,
          ).toYamlString(includeSecrets: true),
        );
        await runCheck(
          agentBin,
          'agent_dir',
          AgentProfile(
            id: 'd1',
            name: 'D1',
            nodeId: 'check-dir',
            mode: TunnelMode.dir,
            dirPath: dir.path,
            signalUrl: 'ws://127.0.0.1:8888/ws',
            allowInsecureSignal: true,
            accessSecret: 'visitor-pass-1234',
            ephemeralIdentity: true,
          ).toYamlString(includeSecrets: true),
        );
        await runCheck(
          agentBin,
          'agent_file',
          AgentProfile(
            id: 'f1',
            name: 'F1',
            nodeId: 'check-file',
            mode: TunnelMode.file,
            filePath: sampleFile.path,
            signalUrl: 'ws://127.0.0.1:8888/ws',
            allowInsecureSignal: true,
            allowPublic: true,
            ephemeralIdentity: true,
          ).toYamlString(includeSecrets: true),
        );
      },
      skip: !signalBin.existsSync() || !agentBin.existsSync()
          ? 'Requires compiled v5.1.0 binaries under bin/signal$ext and bin/agent$ext'
          : null,
    );
  });
}
