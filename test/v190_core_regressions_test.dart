import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webrtc_gateway_gui/core/i18n.dart';
import 'package:webrtc_gateway_gui/core/validators.dart';
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/models/app_settings.dart';
import 'package:webrtc_gateway_gui/models/runtime_state.dart';
import 'package:webrtc_gateway_gui/models/signal_profile.dart';
import 'package:webrtc_gateway_gui/services/binary_manager.dart';
import 'package:webrtc_gateway_gui/services/config_repository.dart';
import 'package:webrtc_gateway_gui/services/diagnostic_service.dart';
import 'package:webrtc_gateway_gui/services/gateway_share_service.dart';
import 'package:webrtc_gateway_gui/services/metrics_service.dart';
import 'package:webrtc_gateway_gui/services/process_supervisor.dart';
import 'package:webrtc_gateway_gui/state/app_state.dart';

typedef _V = GatewayValidators;

class _GatedSignalManager extends BinaryManager {
  final signalPath = Completer<String>();
  int inspections = 0;

  _GatedSignalManager(super.preferences);

  @override
  Future<String> resolveSignalPath() => signalPath.future;

  @override
  Future<BinaryInfo> inspectBinary(
    String path, {
    bool useCache = true,
    CoreRole? expectedRole,
  }) async {
    inspections++;
    return BinaryInfo(path: path, exists: false);
  }
}

class _MutableSupervisor extends ProcessSupervisor {
  final Set<String> runningIds = {};
  final Set<String> pendingRestartIds = {};

  _MutableSupervisor(super.binaryManager);

  @override
  bool isRunning(String profileId) => runningIds.contains(profileId);

  @override
  bool isSignalRunning() => runningIds.contains('__signal__');

  @override
  bool hasPendingRestart(String id) => pendingRestartIds.contains(id);
}

Future<({AppState state, ConfigRepository repo, _MutableSupervisor supervisor})> _buildAppState({
  bool enableAutoWizard = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final repo = ConfigRepository(inMemory: true);
  await repo.init();
  final bin = BinaryManager(prefs, disableProcessProbe: true);
  final sup = _MutableSupervisor(bin);
  final state = AppState(
    configRepo: repo,
    binaryManager: bin,
    supervisor: sup,
    metricsService: MetricsService(),
    diagnosticService: DiagnosticService(),
    enableAutoWizard: enableAutoWizard,
  );
  return (state: state, repo: repo, supervisor: sup);
}

void main() {
  tearDown(() => AppI18n().setLocale('zh'));

  group('v1.9.0 new network, SNI, path-type, and ::ffff: validators', () {
    test('validateTargetUrl and validateSignalUrl enforce strict scheme, host, and port rules', () {
      for (final ok
          in 'http://127.0.0.1:8080|https://127.0.0.1:8443/app/v1|http://localhost:3000/|https://[::1]:8443/api|http://service.internal'
              .split('|')) {
        expect(_V.validateTargetUrl(ok), isNull, reason: ok);
      }
      for (final bad
          in '|   |ws://127.0.0.1:8080|ftp://127.0.0.1:21|http://127.0.0.1:99999|http://127.0.0.1:0|http://127.0.0.1:08080|http://127.0.0.1:|http://user:pass@127.0.0.1:8080|http://127.0.0.1:8080/api?k=v|http://127.0.0.1:8080/api#frag|http://127.0.0.1:8080\r\n|http://[::1%25lo]:8080'
              .split('|')) {
        expect(_V.validateTargetUrl(bad), isNotNull, reason: bad);
      }
      for (final ok
          in 'ws://127.0.0.1:8888/ws|wss://portal.example.com/ws|wss://portal.example.com:8443/ws|ws://[::1]:8888/ws|wss://signal.example.com'
              .split('|')) {
        expect(_V.validateSignalUrl(ok), isNull, reason: ok);
      }
      for (final bad
          in '|http://127.0.0.1:8888/ws|https://portal.example.com/ws|ws://127.0.0.1:99999/ws|ws://127.0.0.1:0/ws|ws://127.0.0.1:08888/ws|ws://127.0.0.1:/ws|ws://user:pass@127.0.0.1:8888/ws|ws://127.0.0.1:8888/ws?t=1|ws://127.0.0.1:8888/ws#f|ws://127.0.0.1:8888/ws\n'
              .split('|')) {
        expect(_V.validateSignalUrl(bad), isNotNull, reason: bad);
      }

      AppI18n().setLocale('en');
      final hasChinese = RegExp(r'[\u4e00-\u9fff]');
      expect(_V.validateTargetUrl('http://127.0.0.1:99999'), isNot(matches(hasChinese)));
      expect(_V.validateSignalUrl('http://127.0.0.1:8888'), isNot(matches(hasChinese)));
    });

    test('validateSni enforces RFC 6066 bare DNS hostname (rejects ports, IPs, schemes, CTLs)', () {
      for (final ok in '|   |app.internal.example|sub-1.my-host.local|backend'.split('|')) {
        expect(_V.validateSni(ok), isNull, reason: ok);
      }
      for (final bad
          in 'app.example.com:443|https://app.example.com|app.example.com/p|app..example.com|.app.example.com|app.example.com.|127.0.0.1|192.168.1.10|::1|[::1]|bad host.example|app.example.com\n'
              .split('|')) {
        expect(_V.validateSni(bad), isNotNull, reason: bad);
      }
      AppI18n().setLocale('en');
      expect(_V.validateSni('app.example.com:443'), contains('port'));
      expect(_V.validateSni('127.0.0.1'), contains('IP'));
    });

    test('validateLocalPathType blocks opposite existing entity types without false positives', () {
      final dir = Directory.systemTemp.createTempSync('gw_path_type_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File(p.join(dir.path, 'cert.pem'))..writeAsStringSync('pem');
      final missing = p.join(dir.path, 'does_not_exist_yet');

      expect(_V.validateLocalPathType(dir.path, expectDirectory: true), isNull);
      expect(_V.validateLocalPathType(dir.path, expectDirectory: false), isNotNull);
      expect(_V.validateLocalPathType(file.path, expectDirectory: false), isNull);
      expect(_V.validateLocalPathType(file.path, expectDirectory: true), isNotNull);
      expect(_V.validateLocalPathType(missing, expectDirectory: true), isNull);
      expect(_V.validateLocalPathType(missing, expectDirectory: false), isNull);
      expect(_V.validateLocalPathType('/tmp/virtual/', expectDirectory: false), isNotNull);
      expect(_V.validateLocalPathType('bad\u0000path', expectDirectory: true), isNotNull);
    });

    test('listenAddrsConflict and isLoopbackListenAddr unmap IPv4-mapped IPv6 (::ffff:)', () {
      expect(_V.isLoopbackListenAddr('[::ffff:127.0.0.1]:8888'), isTrue);
      expect(_V.isLoopbackListenAddr('[::ffff:127.0.0.2]:8888'), isTrue);
      expect(_V.isLoopbackListenAddr('[::ffff:0.0.0.0]:8888'), isFalse);
      expect(_V.isLoopbackListenAddr('[::ffff:192.168.1.5]:8888'), isFalse);

      expect(_V.listenAddrsConflict('[::ffff:127.0.0.1]:8888', '127.0.0.1:8888'), isTrue);
      expect(_V.listenAddrsConflict('[::ffff:127.0.0.1]:8888', 'localhost:8888'), isTrue);
      expect(_V.listenAddrsConflict('[::ffff:0.0.0.0]:8888', '127.0.0.1:8888'), isTrue);
      expect(_V.listenAddrsConflict('[::ffff:0.0.0.0]:8888', 'localhost:8888'), isTrue);
      expect(_V.listenAddrsConflict('[::ffff:192.168.1.5]:8888', '0.0.0.0:8888'), isTrue);
      expect(_V.listenAddrsConflict('[::ffff:192.168.1.5]:8888', '192.168.1.5:8888'), isTrue);
      expect(_V.listenAddrsConflict('[::ffff:0.0.0.0]:8888', '[::1]:8888'), isFalse);
      expect(_V.listenAddrsConflict('[::ffff:127.0.0.1]:8888', '127.0.0.1:9090'), isFalse);
    });
  });

  group('validateSignalConfigDraft Fail-Closed rules & proxy iron rule', () {
    const sec = '0123456789abcdef';

    test(
      'flags basic vs advanced errors accurately and allows clientIpHeader with empty proxies',
      () {
        final dir = Directory.systemTemp.createTempSync('gw_sig_draft_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final dummyFile = File(p.join(dir.path, 'static_file.txt'))..writeAsStringSync('x');

        final basicCases = <String, SignalServerConfig>{
          'bad_addr': SignalServerConfig(addr: 'not-an-addr', signalSecret: sec),
          'zero_port': SignalServerConfig(addr: '127.0.0.1:0', signalSecret: sec),
          'bad_metrics': SignalServerConfig(metricsAddr: 'bad-metrics', signalSecret: sec),
          'port_conflict': SignalServerConfig(
            addr: '[::ffff:127.0.0.1]:8888',
            metricsAddr: '127.0.0.1:8888',
            signalSecret: sec,
          ),
          'dev_non_loopback': SignalServerConfig(
            addr: '0.0.0.0:8888',
            dev: true,
            signalSecret: sec,
          ),
          'missing_creds': SignalServerConfig(addr: '127.0.0.1:8888', signalSecret: ''),
          'short_secret': SignalServerConfig(addr: '127.0.0.1:8888', signalSecret: 'too-short'),
          'static_is_file': SignalServerConfig(staticDir: dummyFile.path, signalSecret: sec),
        };
        basicCases.forEach((k, cfg) {
          final err = _V.validateSignalConfigDraft(cfg);
          expect(err, isNotNull, reason: k);
          expect(err!.isAdvanced, isFalse, reason: '$k: ${err.message}');
        });

        final advCases = <String, SignalServerConfig>{
          'cert_only': SignalServerConfig(signalSecret: sec, tlsCert: '/tmp/fullchain.pem'),
          'key_only': SignalServerConfig(signalSecret: sec, tlsKey: '/tmp/privkey.pem'),
          'cert_is_dir': SignalServerConfig(
            signalSecret: sec,
            tlsCert: dir.path,
            tlsKey: dummyFile.path,
          ),
          'node_secrets_is_dir': SignalServerConfig(signalSecret: sec, nodeSecretsFile: dir.path),
          'anon_secret': SignalServerConfig(allowAnonymousAgents: true, signalSecret: sec),
          'anon_rekey': SignalServerConfig(allowAnonymousAgents: true, allowForceRekey: true),
          'public_no_origins': SignalServerConfig(
            addr: '0.0.0.0:8888',
            dev: false,
            signalSecret: sec,
          ),
          'unpaired': SignalServerConfig(
            dev: false,
            portalOrigin: 'https://portal.example.com',
            signalSecret: sec,
          ),
          'scheme_mismatch': SignalServerConfig(
            dev: false,
            portalOrigin: 'https://portal.example.com',
            sandboxOrigin: 'http://*.sandbox.example.net',
            signalSecret: sec,
          ),
          'same_site_no_flag': SignalServerConfig(
            dev: false,
            portalOrigin: 'https://portal.example.com',
            sandboxOrigin: 'https://*.sbx.example.com',
            signalSecret: sec,
          ),
          'cross_site_with_flag': SignalServerConfig(
            dev: false,
            portalOrigin: 'https://portal.example.com',
            sandboxOrigin: 'https://*.sandbox.example.net',
            allowSameSiteSandbox: true,
            signalSecret: sec,
          ),
          'fixed_same_site': SignalServerConfig(
            dev: false,
            portalOrigin: 'https://portal.example.com',
            sandboxOrigin: 'https://app.example.com',
            signalSecret: sec,
          ),
          'tls_auto_http': SignalServerConfig(
            dev: false,
            tlsAuto: true,
            portalOrigin: 'http://portal.example.com',
            sandboxOrigin: 'http://*.sandbox.example.net',
            signalSecret: sec,
          ),
          'tls_auto_public_empty': SignalServerConfig(
            addr: '0.0.0.0:8443',
            dev: false,
            tlsAuto: true,
            allowAllOrigins: true,
            signalSecret: sec,
          ),
          'bad_conns': SignalServerConfig(signalSecret: sec, maxIpConns: 0),
          'bad_msgs': SignalServerConfig(signalSecret: sec, maxIpMsgs: 100001),
        };
        advCases.forEach((k, cfg) {
          final err = _V.validateSignalConfigDraft(cfg);
          expect(err, isNotNull, reason: k);
          expect(err!.isAdvanced, isTrue, reason: '$k: ${err.message}');
        });

        // Iron rule (#101/#104): clientIpHeader with empty trustedProxies MUST pass.
        expect(
          _V.validateSignalConfigDraft(
            SignalServerConfig(
              dev: false,
              portalOrigin: 'https://portal.example.com',
              sandboxOrigin: 'https://*.sandbox.example.net',
              signalSecret: sec,
              clientIpHeader: 'CF-Connecting-IP',
              trustedProxies: '',
            ),
          ),
          isNull,
        );
        // tlsAuto ignores stale hidden tlsCert.
        expect(
          _V.validateSignalConfigDraft(
            SignalServerConfig(
              dev: true,
              tlsAuto: true,
              tlsCert: '/stale/c.pem',
              signalSecret: sec,
            ),
          ),
          isNull,
        );
      },
    );
  });

  group('ProcessSupervisor redactor, error clearing, activeSignalConfig, and file-mode flags', () {
    test('redactor masks raw, URL-encoded, JSON/slog-escaped, and PROXY_URL passwords', () {
      const secretWithQuotes = r'Sec"Ret\Pass&<123>';
      const proxyPassDecoded = 'MyP@ss"Word/99!';
      final proxyPassEncoded = Uri.encodeComponent(proxyPassDecoded);
      final proxyUrl = 'socks5://alice:$proxyPassEncoded@127.0.0.1:1080';

      final redact = ProcessSupervisor.createRedactor({
        'SIGNAL_SECRET': secretWithQuotes,
        'PROXY_URL': proxyUrl,
      });

      final jsonEscaped = jsonEncode(secretWithQuotes);
      final slogToken = jsonEscaped.substring(1, jsonEscaped.length - 1);
      final htmlEscaped = slogToken
          .replaceAll('&', r'\u0026')
          .replaceAll('<', r'\u003c')
          .replaceAll('>', r'\u003e');
      final proxyPassJson = jsonEncode(proxyPassDecoded);
      final proxyPassSlog = proxyPassJson.substring(1, proxyPassJson.length - 1);

      final leaky =
          'raw=$secretWithQuotes | url=${Uri.encodeComponent(secretWithQuotes)} | '
          'slog="$slogToken" | json="$htmlEscaped" | proxy=$proxyUrl | '
          'enc=$proxyPassEncoded | dec=$proxyPassDecoded | pjson="$proxyPassSlog"';
      final clean = redact(leaky);
      for (final canary in [
        secretWithQuotes,
        Uri.encodeComponent(secretWithQuotes),
        slogToken,
        htmlEscaped,
        proxyUrl,
        proxyPassEncoded,
        proxyPassDecoded,
        proxyPassSlog,
      ]) {
        expect(clean, isNot(contains(canary)), reason: 'Leaked $canary in $clean');
      }
      expect(clean, contains('***'));
    });

    test('TunnelMode.file keeps -hide-dotfiles=false and -follow-symlinks for v5.1.1 parity', () {
      final args = ProcessSupervisor.buildAgentArgs(
        AgentProfile(
          id: 'file1',
          name: 'File',
          nodeId: 'file-node',
          mode: TunnelMode.file,
          filePath: '/srv/archive.tar.gz',
          allowPublic: true,
          hideDotfiles: false,
          followSymlinks: true,
          fileInlineActive: true,
        ),
        metricsPort: 9091,
      );
      expect(
        args,
        containsAll([
          '-file',
          '/srv/archive.tar.gz',
          '-hide-dotfiles=false',
          '-follow-symlinks',
          '-file-inline-active',
        ]),
      );
    });

    test(
      'startSignalServer enforces draft validator, tracks activeSignalConfig, and clears errors',
      () async {
        SharedPreferences.setMockInitialValues({});
        final manager = _GatedSignalManager(await SharedPreferences.getInstance());
        final sup = ProcessSupervisor(manager);
        addTearDown(sup.dispose);

        expect(
          await sup.startSignalServer(
            SignalServerConfig(signalSecret: '0123456789abcdef', tlsCert: '/tmp/only-cert.pem'),
          ),
          isFalse,
        );
        expect(manager.inspections, 0);
        expect(sup.getSignalState().status, ProcessStatus.error);
        expect(sup.activeSignalConfig, isNull);

        final events = <String>[];
        final sub = sup.onStateChange.listen(events.add);
        addTearDown(sub.cancel);
        sup.clearSignalError();
        expect(sup.getSignalState().status, ProcessStatus.stopped);
        expect(sup.getSignalState().lastError, isNull);
        await Future<void>.delayed(Duration.zero);
        expect(events, contains('__signal__'));

        final starting = sup.startSignalServer(
          SignalServerConfig(addr: '127.0.0.1:18888', signalSecret: '0123456789abcdef'),
        );
        expect(sup.activeSignalConfig?.addr, '127.0.0.1:18888');
        final stopping = sup.stopSignalServer();
        manager.signalPath.complete('/nonexistent/signal');
        await stopping;
        expect(await starting, isFalse);
        expect(sup.activeSignalConfig, isNull);
      },
    );

    test(
      'clearProfileError respects running/pending-restart guards and GatewayShareException formats',
      () async {
        SharedPreferences.setMockInitialValues({});
        final bin = BinaryManager(await SharedPreferences.getInstance(), disableProcessProbe: true);
        final sup = _MutableSupervisor(bin);
        addTearDown(sup.dispose);

        final st = sup.getOrCreateState('p1')
          ..status = ProcessStatus.error
          ..lastError = 'boom';

        sup.pendingRestartIds.add('p1');
        sup.clearProfileError('p1');
        expect(st.status, ProcessStatus.error);
        sup.pendingRestartIds.remove('p1');

        sup.runningIds.add('p1');
        sup.clearProfileError('p1');
        expect(st.status, ProcessStatus.error);
        sup.runningIds.remove('p1');

        sup.getSignalState()
          ..status = ProcessStatus.error
          ..lastError = 'sig';
        sup.clearProfileError('__signal__');
        expect(sup.getSignalState().status, ProcessStatus.error);

        sup.clearProfileError('p1');
        expect(st.status, ProcessStatus.stopped);
        expect(st.lastError, isNull);
        expect(const GatewayShareException('denied').toString(), 'denied');
      },
    );
  });

  group('Strict model fromJson & transfer import throw FormatException without catching Error', () {
    test('malformed field types in models and imported bundles throw FormatException', () async {
      for (final badAgent in <Map<String, dynamic>>[
        {'mode': 42},
        {'mode': 'unknown_mode'},
        {'node_id': 123},
        {'allow_public': 'true'},
        {'max_streams': '512'},
        {'stun_servers': 'not-a-list'},
        {
          'stun_servers': [123],
        },
      ]) {
        expect(() => AgentProfile.fromJson(badAgent), throwsFormatException, reason: '$badAgent');
      }
      for (final badSignal in <Map<String, dynamic>>[
        {'addr': 8888},
        {'dev': 'yes'},
        {'max_ip_conns': '64'},
        {'allow_force_rekey': 1},
      ]) {
        expect(
          () => SignalServerConfig.fromJson(badSignal),
          throwsFormatException,
          reason: '$badSignal',
        );
      }
      for (final badSettings in <Map<String, dynamic>>[
        {'locale': 99},
        {'font_scale': '1.0'},
        {'quick_start_dismissed': 'no'},
        {'close_action': 0},
      ]) {
        expect(
          () => AppSettings.fromJson(badSettings),
          throwsFormatException,
          reason: '$badSettings',
        );
      }

      final dir = await Directory.systemTemp.createTemp('gw_transfer_types_');
      addTearDown(() => dir.delete(recursive: true));
      final repo = ConfigRepository(baseDirOverride: dir);
      await repo.init();

      final badBundle = File(p.join(dir.path, 'bad_bundle.json'))
        ..writeAsStringSync(
          jsonEncode({
            'version': 3,
            'settings': {'quick_start_dismissed': 1},
          }),
        );
      await expectLater(repo.importFromFile(badBundle.path), throwsFormatException);

      final badSignalFile = File(p.join(dir.path, 'bad_signal.json'))
        ..writeAsStringSync(jsonEncode({'addr': '127.0.0.1:8888', 'tls_auto': 'yes'}));
      await expectLater(repo.importFromFile(badSignalFile.path), throwsFormatException);
    });
  });

  group('AppState v1.9.0 contracts and DiagnosticService bilingual errors', () {
    test('quickStartDismissed persists independently of onboardingCompleted', () async {
      final restored = AppSettings.fromJson(AppSettings(quickStartDismissed: true).toJson());
      expect(restored.quickStartDismissed, isTrue);
      expect(AppSettings.fromJson(const {}).quickStartDismissed, isFalse);

      final h = await _buildAppState(enableAutoWizard: true);
      addTearDown(h.state.dispose);
      expect(h.state.quickStartDismissed, isFalse);
      expect(h.state.shouldShowFirstRunWizard, isTrue);
      expect(h.state.shouldShowQuickStart, isTrue);

      h.state.setOnboardingCompleted(true);
      expect(h.state.shouldShowFirstRunWizard, isFalse);
      expect(h.state.shouldShowQuickStart, isTrue);

      h.state.setQuickStartDismissed(true);
      expect(h.state.quickStartDismissed, isTrue);
      expect(h.state.shouldShowQuickStart, isFalse);
      h.state.setQuickStartDismissed(false);
      expect(h.state.shouldShowQuickStart, isTrue);
    });

    test(
      'initializeLocalLoopbackDemo blocks active signal and aligns loopback nodes when idle',
      () async {
        final h = await _buildAppState();
        addTearDown(h.state.dispose);

        h.state.signalConfig
          ..addr = '0.0.0.0:9999'
          ..dev = false
          ..portalOrigin = 'https://portal.example.com';
        for (final status in [
          ProcessStatus.running,
          ProcessStatus.starting,
          ProcessStatus.stopping,
        ]) {
          h.supervisor.getSignalState().status = status;
          final res = h.state.initializeLocalLoopbackDemo();
          expect(res.blocked, isTrue, reason: '$status');
          expect(h.state.signalConfig.portalOrigin, 'https://portal.example.com');
          expect(h.state.quickStartDismissed, isFalse);
        }
        h.supervisor.getSignalState().status = ProcessStatus.stopped;

        final defaultNode = h.state.profiles.first;
        final staleNode = AgentProfile(
          id: 'loop_old',
          name: 'Loop Old',
          nodeId: 'loop-old',
          signalUrl: 'ws://localhost:7777/ws',
        );
        final runningNode = AgentProfile(
          id: 'loop_run',
          name: 'Loop Running',
          nodeId: 'loop-run',
          signalUrl: 'ws://127.0.0.1:7777/ws',
        );
        final publicNode = AgentProfile(
          id: 'pub_node',
          name: 'Public',
          nodeId: 'pub-node',
          signalUrl: 'wss://signal.example.com/ws',
        );
        h.state
          ..addProfile(staleNode)
          ..addProfile(runningNode)
          ..addProfile(publicNode);
        h.supervisor.runningIds.add(runningNode.id);
        h.supervisor.getOrCreateState(defaultNode.id)
          ..status = ProcessStatus.error
          ..lastError = 'old error';

        h.state.signalConfig
          ..addr = '0.0.0.0:8888'
          ..dev = false
          ..portalOrigin = 'https://portal.example.com'
          ..sandboxOrigin = 'https://*.sbx.example.com'
          ..allowSameSiteSandbox = true
          ..allowAnonymousAgents = true
          ..signalSecret = 'short';

        final revBefore = h.state.signalConfigRevision;
        final res = h.state.initializeLocalLoopbackDemo();
        expect(res.blocked, isFalse);
        expect(res.effectiveSignalUrl, 'ws://127.0.0.1:8888/ws');
        expect(res.syncedNodes, 2);
        expect(res.skippedRunningNodes, 1);
        expect(h.state.signalConfigRevision, revBefore + 1);
        expect(h.state.signalConfig.dev, isTrue);
        expect(h.state.signalConfig.addr, '127.0.0.1:8888');
        expect(h.state.signalConfig.portalOrigin, isEmpty);
        expect(h.state.signalConfig.sandboxOrigin, isEmpty);
        expect(h.state.signalConfig.allowSameSiteSandbox, isFalse);
        expect(h.state.signalConfig.allowAnonymousAgents, isFalse);
        expect(h.state.signalConfig.signalSecret.length, greaterThanOrEqualTo(16));
        expect(h.state.quickStartDismissed, isTrue);

        final byId = {for (final prof in h.state.profiles) prof.id: prof};
        expect(byId[defaultNode.id]!.signalSecret, h.state.signalConfig.signalSecret);
        expect(byId[staleNode.id]!.signalUrl, 'ws://127.0.0.1:8888/ws');
        expect(byId[staleNode.id]!.signalSecret, h.state.signalConfig.signalSecret);
        expect(byId[runningNode.id]!.signalUrl, 'ws://127.0.0.1:7777/ws');
        expect(byId[publicNode.id]!.signalUrl, 'wss://signal.example.com/ws');
        expect(byId[publicNode.id]!.signalSecret, isEmpty);
        expect(h.state.getRuntimeState(defaultNode.id).status, ProcessStatus.stopped);

        final keptSecret = h.state.signalConfig.signalSecret;
        h.state.signalConfig
          ..addr = '127.0.0.1:18888'
          ..tlsAuto = true;
        final res2 = h.state.initializeLocalLoopbackDemo();
        expect(res2.blocked, isFalse);
        expect(res2.effectiveSignalUrl, 'wss://127.0.0.1:18888/ws');
        expect(h.state.signalConfig.signalSecret, keptSecret);
        expect(
          h.state.profiles.firstWhere((prof) => prof.id == staleNode.id).signalUrl,
          'wss://127.0.0.1:18888/ws',
        );
      },
    );

    test(
      'updateProfile/syncSignalConfig clear errors and logSearchFocusNotifier pings safely',
      () async {
        final h = await _buildAppState();
        final p1 = h.state.profiles.first;
        h.supervisor.getOrCreateState(p1.id)
          ..status = ProcessStatus.error
          ..lastError = 'bad target';
        h.supervisor.getSignalState()
          ..status = ProcessStatus.error
          ..lastError = 'bad tls';

        h.state.updateProfile(p1.copyWith(target: 'http://127.0.0.1:8080'));
        expect(h.state.getRuntimeState(p1.id).status, ProcessStatus.stopped);
        expect(h.state.getRuntimeState(p1.id).lastError, isNull);

        h.state.syncSignalConfig();
        expect(h.state.signalState.status, ProcessStatus.stopped);
        expect(h.state.signalState.lastError, isNull);

        var focusPings = 0;
        h.state.logSearchFocusNotifier.addListener(() => focusPings++);
        h.state.requestLogSearchFocus();
        expect(focusPings, 1);

        h.state.dispose();
        h.state.requestLogSearchFocus();
        expect(focusPings, 1);
      },
    );

    test(
      'DiagnosticService emits bilingual probe errors listing ws://, wss://, turn:, turns:',
      () async {
        final diag = DiagnosticService();
        final hasChinese = RegExp(r'[\u4e00-\u9fff]');

        for (final locale in const ['zh', 'en']) {
          AppI18n().setLocale(locale);
          final sig = await diag.probeSignalEndpoint('ftp://bad');
          final turn = await diag.probeTurnEndpoint(
            locale == 'zh' ? 'ftp://bad' : 'turn:host:99999',
          );
          final target = await diag.probeLocalTarget('ws://127.0.0.1:8080');
          expect([sig.reachable, turn.reachable, target.reachable], [false, false, false]);
          expect(
            sig.detail,
            allOf(contains('ws://'), contains('wss://'), contains('turn:'), contains('turns:')),
          );
          expect(
            turn.detail,
            allOf(contains('turn:'), contains('turns:'), contains('ws://'), contains('wss://')),
          );
          expect(target.detail, allOf(contains('http://'), contains('https://')));
          if (locale == 'en') {
            expect(sig.detail, isNot(matches(hasChinese)));
            expect(turn.detail, isNot(matches(hasChinese)));
            expect(target.detail, isNot(matches(hasChinese)));
          }
        }
      },
    );
  });
}
