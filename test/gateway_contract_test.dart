import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/models/signal_profile.dart';
import 'package:webrtc_gateway_gui/services/gateway_share_service.dart';
import 'package:webrtc_gateway_gui/services/metrics_service.dart';

const agentMetrics = '''
# TYPE webrtc_agent_active_sessions gauge
webrtc_agent_active_sessions 3
webrtc_agent_active_streams 14
webrtc_agent_auth_success_total 40
webrtc_agent_auth_failure_total 2
webrtc_agent_streams_served_total 114
webrtc_agent_mux_inbound_bytes 2048
''';

void main() {
  group('Version 5 observability', () {
    test(
      'parses upstream counters and gauges with their original meanings',
      () {
        final snapshot = MetricsService.parseAgentMetrics(agentMetrics)!;
        expect(snapshot.activeSessions, 3);
        expect(snapshot.activeStreams, 14);
        expect(snapshot.authSuccessTotal, 40);
        expect(snapshot.authFailureTotal, 2);
        expect(snapshot.streamsServedTotal, 114);
        expect(snapshot.muxInboundBytes, 2048);
        expect(
          MetricsService.parseAgentMetrics('webrtc_agent_active_sessions 0'),
          isNull,
        );
      },
    );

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
      final service = MetricsService(
        httpClient: MockClient((_) => response.future),
      );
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

      expect(
        await service.pollSignalMetrics(SignalServerConfig(metricsAddr: '')),
        isNull,
      );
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
        .encode(
          utf8.encode(
            jsonEncode({'v': 7, 'node': 'nas', 'jti': jti, 'exp': 1800000000}),
          ),
        )
        .replaceAll('=', '');
    final signature = base64Url
        .encode(List<int>.filled(64, 1))
        .replaceAll('=', '');
    final coreLink =
        'https://portal.example.com/#nas?pk=1qfrCuKIGT80vTePo19iGg&cap=$payload.$signature';
    final subpathPortal = AgentProfile(
      id: 'file-profile',
      name: 'NAS via subpath',
      nodeId: 'nas',
      signalUrl: 'wss://portal.example.com/ws',
      portalUrl: 'https://portal.example.com/index.html',
    );

    test(
      'mints through the core and passes the returned identifier for revoke',
      () async {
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
          [
            '-mint-link',
            '3600s',
            '-mint-path',
            '/public',
            '-mint-readonly',
            '-mint-max-conns',
            '2',
          ],
          ['-revoke-cap', jti],
        ]);
      },
    );

    test('rejects links for another node or portal', () {
      expect(
        () => GatewayShareService.parseShare(
          profile,
          coreLink.replaceFirst('#nas', '#other'),
        ),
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

    test('rejects subpath portalUrl, invalid lifetime, and invalid path prefix per upstream v5.0.2', () async {
      final service = GatewayShareService((_, _) async {
        return ProcessResult(1, 0, '$coreLink\n', '');
      });
      await expectLater(
        service.mint(subpathPortal, lifetime: const Duration(hours: 1)),
        throwsFormatException,
      );
      await expectLater(
        service.mint(profile, lifetime: Duration.zero),
        throwsFormatException,
      );
      await expectLater(
        service.mint(profile, lifetime: const Duration(days: 366)),
        throwsFormatException,
      );
      await expectLater(
        service.mint(
          profile,
          lifetime: const Duration(hours: 1),
          path: '/a/../secret',
        ),
        throwsFormatException,
      );
    });

    test('accepts only an origin-and-node matching core pin and builds offline pinned URL from pkHash', () {
      const pin = 'https://portal.example.com/#nas?pk=1qfrCuKIGT80vTePo19iGg';
      expect(GatewayShareService.pinnedAccessUrl(profile, pin), pin);
      expect(
        GatewayShareService.extractPkHash(pin),
        '1qfrCuKIGT80vTePo19iGg',
      );
      expect(
        GatewayShareService.pinnedUrlFromPkHash(
          profile,
          '1qfrCuKIGT80vTePo19iGg',
        ),
        pin,
      );
      for (final invalid in [
        pin.replaceFirst('#nas', '#other'),
        pin.replaceFirst('https:', 'http:'),
        pin.replaceFirst('.com/', '.com:8443/'),
        pin.replaceFirst('.com/', '.com/elsewhere/'),
        pin.replaceFirst('.com/', '.other/'),
        '$pin&cap=unexpected',
      ]) {
        expect(
          GatewayShareService.pinnedAccessUrl(profile, invalid),
          isNull,
        );
      }
    });
  });
}
