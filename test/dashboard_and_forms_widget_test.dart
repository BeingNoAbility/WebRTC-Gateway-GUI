import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:webrtc_gateway_gui/core/i18n.dart';
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/models/runtime_state.dart';
import 'package:webrtc_gateway_gui/models/signal_profile.dart';
import 'package:webrtc_gateway_gui/services/metrics_service.dart';
import 'package:webrtc_gateway_gui/state/app_state.dart';
import 'package:webrtc_gateway_gui/ui/agents/agent_edit_dialog.dart';
import 'package:webrtc_gateway_gui/ui/dashboard/activity_sparkline_card.dart';
import 'package:webrtc_gateway_gui/ui/dashboard/dashboard_view.dart';
import 'package:webrtc_gateway_gui/ui/dashboard/stream_inspector_view.dart';
import 'package:webrtc_gateway_gui/ui/logs/log_viewer_view.dart';
import 'package:webrtc_gateway_gui/ui/signal/signal_server_view.dart';

import 'helpers/widget_test_helpers.dart';

void main() {
  tearDown(() => AppI18n().setLocale('zh'));

  testWidgets(
    'ActivitySparklineCard charts v5.1 TX/RX throughput, toggles to streams, and degrades on v5.0.x',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(640, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      AppI18n().setLocale('zh');
      var pollCount = 0;
      final metricsService = MetricsService(
        httpClient: MockClient((request) async {
          pollCount++;
          if (request.url.port == 9091) {
            final tx = pollCount * 131072;
            final rx = pollCount * 262144;
            return http.Response('''
webrtc_agent_active_sessions 2
webrtc_agent_active_streams 4
webrtc_agent_auth_success_total 5
webrtc_agent_auth_failure_total 0
webrtc_agent_streams_served_total ${pollCount * 10}
webrtc_agent_mux_inbound_bytes 1024
webrtc_agent_tx_bytes_total $tx
webrtc_agent_rx_bytes_total $rx
webrtc_agent_signaling_connected 1
webrtc_agent_signaling_reconnects_total 2
webrtc_agent_ice_failed_total 1
webrtc_agent_upstream_errors_total 3
webrtc_agent_build_info{version="v5.1.0"} 1
''', 200);
          }
          return http.Response('''
webrtc_agent_active_sessions 1
webrtc_agent_active_streams 2
webrtc_agent_auth_success_total 3
webrtc_agent_auth_failure_total 0
webrtc_agent_streams_served_total 5
webrtc_agent_mux_inbound_bytes 512
''', 200);
        }),
      );

      final v51Agent = AgentProfile(
        id: 'agent_v51',
        name: 'V51 Node',
        nodeId: 'v51-node',
        accessSecret: 'secret',
      );
      final appState = await createTestAppState(
        activeAgent: v51Agent,
        metricsService: metricsService,
      );
      addTearDown(appState.dispose);
      appState.setAutoDpi(false);
      appState.setCustomDpiScale(1.5);
      appState.addProfile(v51Agent);
      appState.getRuntimeState(v51Agent.id).status = ProcessStatus.running;

      await tester.runAsync(() async {
        await metricsService.pollMetrics(v51Agent.id, 9091);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await metricsService.pollMetrics(v51Agent.id, 9091);
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [ChangeNotifierProvider<AppState>.value(value: appState)],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [ActivitySparklineCard(), SizedBox(height: 12), StreamInspectorView()],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default mode on v5.1+ is real TX/RX throughput with toggle chips.
      expect(find.text('实时吞吐趋势'), findsOneWidget);
      expect(find.text('流量速率'), findsOneWidget);
      expect(find.text('并发流趋势'), findsOneWidget);
      expect(find.textContaining('发送 TX:'), findsOneWidget);
      expect(find.textContaining('接收 RX:'), findsOneWidget);
      expect(find.textContaining('累计穿透:'), findsOneWidget);

      // StreamInspectorView renders cumulative traffic & v5.1 diagnostic counters.
      expect(find.textContaining('累计流量 ↑'), findsOneWidget);
      expect(find.text('信令重连 2'), findsOneWidget);
      expect(find.text('ICE 失败 1'), findsOneWidget);
      expect(find.text('上游错误 3'), findsOneWidget);

      // Switch to Streams mode via ChoiceChip.
      await tester.tap(find.text('并发流趋势'));
      await tester.pumpAndSettle();
      expect(find.text('实时流趋势曲线'), findsOneWidget);
      expect(find.textContaining('活跃并发流:'), findsOneWidget);

      // Degrade cleanly to stream mode on v5.0.x core (no tx/rx counters).
      await tester.runAsync(() async {
        await metricsService.pollMetrics(v51Agent.id, 9092);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await metricsService.pollMetrics(v51Agent.id, 9092);
      });
      // Test-only manual notification to verify metricsNotifier listener wiring.
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      appState.metricsNotifier.notifyListeners();
      await tester.pumpAndSettle();

      expect(find.text('实时流趋势曲线'), findsOneWidget);
      expect(find.text('流量速率'), findsNothing);
    },
  );

  testWidgets('DashboardView renders signal agent rejection reason breakdown', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1160, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    AppI18n().setLocale('zh');
    final metricsService = MetricsService(
      httpClient: MockClient((_) async {
        return http.Response('''
webrtc_gateway_registered_nodes 1
webrtc_gateway_active_clients 2
webrtc_gateway_signaling_messages_total 10
webrtc_gateway_ratelimit_rejected_total 0
webrtc_gateway_agent_rejections_total{code="auth_failed"} 3
webrtc_gateway_agent_rejections_total{code="key_mismatch"} 1
webrtc_gateway_agent_rejections_total{code="future_reason"} 2
webrtc_gateway_build_info{version="v5.1.0"} 1
''', 200);
      }),
    );

    final appState = await createTestAppState(metricsService: metricsService);
    addTearDown(appState.dispose);
    appState.signalState.status = ProcessStatus.running;
    await tester.runAsync(() async {
      await metricsService.pollSignalMetrics(SignalServerConfig(metricsAddr: '127.0.0.1:9090'));
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [ChangeNotifierProvider<AppState>.value(value: appState)],
        child: const MaterialApp(home: Scaffold(body: DashboardView())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Agent 注册拒绝明细'), findsOneWidget);
    expect(find.text('密钥鉴权失败: 3'), findsOneWidget);
    expect(find.text('公钥绑定冲突: 1'), findsOneWidget);
    expect(find.text('future_reason: 2'), findsOneWidget);
  });

  testWidgets('LogViewerView accurately filters slog text and JSON without false positives', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    AppI18n().setLocale('zh');
    final appState = await createTestAppState();
    addTearDown(appState.dispose);
    final runtime = appState.getRuntimeState(appState.profiles.first.id);
    runtime.addLog('time=2026-12-19T12:00:00Z level=INFO msg="Periodic stats" upstream_errors=0');
    runtime.addLog('time=2026-12-19T12:00:01Z level=WARN msg="Signaling backoff"');
    runtime.addLog('{"time":"2026-12-19T12:00:02Z","level":"ERROR","msg":"JSON dial boom"}');

    await tester.pumpWidget(
      MultiProvider(
        providers: [ChangeNotifierProvider<AppState>.value(value: appState)],
        child: const MaterialApp(home: Scaffold(body: LogViewerView())),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('仅错误'));
    await tester.pumpAndSettle();
    expect(find.textContaining('JSON dial boom'), findsOneWidget);
    expect(find.textContaining('Periodic stats'), findsNothing);
    expect(find.textContaining('Signaling backoff'), findsNothing);

    await tester.tap(find.text('仅警告'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Signaling backoff'), findsOneWidget);
    expect(find.textContaining('JSON dial boom'), findsNothing);
    expect(find.textContaining('Periodic stats'), findsNothing);
  });

  testWidgets('AgentEditDialog enforces v5.1 Fail-Closed guards and persists logLevel/logFormat', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    AppI18n().setLocale('zh');
    AgentProfile? saved;
    final initial = AgentProfile(
      id: 'p_guard',
      name: 'Guard Test',
      nodeId: 'guard-node',
      target: 'http://127.0.0.1:8080',
      accessSecret: 'visitor-pass-123',
      signalSecret: 'short', // < 16 bytes
      sni: 'app.example.com', // invalid on http://
      logLevel: 'warn',
      logFormat: 'json',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AgentEditDialog(initialProfile: initial, onSave: (p) => saved = p),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Saving must fail due to short signal_secret and -sni on http:// target.
    await tester.tap(find.text(AppI18n().t('common_save')));
    await tester.pumpAndSettle();
    expect(saved, isNull);
    expect(find.textContaining('-sni 仅适用于 https://'), findsOneWidget);
    expect(find.textContaining('长度至少为 16 字节'), findsOneWidget);

    // Fix target to https:// and signalSecret to >= 16 bytes, then save.
    final targetField = find.ancestor(
      of: find.text('本地目标 URL (-target)'),
      matching: find.byType(TextFormField),
    );
    await tester.enterText(targetField, 'https://127.0.0.1:8443');
    final secretField = find.ancestor(
      of: find.text('集群准入密钥 (-signal-secret)'),
      matching: find.byType(TextFormField),
    );
    await tester.ensureVisible(secretField);
    await tester.enterText(secretField, '0123456789abcdef');
    await tester.pumpAndSettle();

    await tester.tap(find.text(AppI18n().t('common_save')));
    await tester.pumpAndSettle();
    expect(saved, isNotNull);
    expect(saved!.logLevel, 'warn');
    expect(saved!.logFormat, 'json');
  });

  testWidgets('SignalServerView flags anonymous+secret conflict and syncs logLevel/logFormat', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    AppI18n().setLocale('zh');
    final appState = await createTestAppState();
    addTearDown(appState.dispose);
    appState.signalConfig.allowAnonymousAgents = true;
    appState.signalConfig.signalSecret = '0123456789abcdef';
    appState.signalConfig.logLevel = 'debug';
    appState.signalConfig.logFormat = 'json';

    await tester.pumpWidget(
      MultiProvider(
        providers: [ChangeNotifierProvider<AppState>.value(value: appState)],
        child: const MaterialApp(home: Scaffold(body: SignalServerView())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('配置冲突：启用匿名节点注册'), findsOneWidget);

    // Expand advanced section to verify log_level/log_format controls render cleanly.
    final advHeader = find.textContaining('高级配置');
    await tester.ensureVisible(advHeader);
    await tester.tap(advHeader);
    await tester.pumpAndSettle();
    expect(find.textContaining('日志级别 (-log-level)'), findsOneWidget);
    expect(find.textContaining('日志格式 (-log-format)'), findsOneWidget);
  });

  testWidgets(
    'ActivitySparklineCard handles mixed v5.1+v5.0 agents, counter resets, and dropdown downgrade',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(900, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      AppI18n().setLocale('zh');
      var v51Poll = 0;
      final metricsService = MetricsService(
        httpClient: MockClient((request) async {
          if (request.url.port == 9101) {
            v51Poll++;
            // Poll 1: 20000 -> Poll 2: 5000 (simulates monotonic counter drop after restart).
            final tx = v51Poll == 1 ? 20000 : 5000;
            final rx = v51Poll == 1 ? 40000 : 8000;
            return http.Response('''
webrtc_agent_active_sessions 1
webrtc_agent_active_streams 2
webrtc_agent_auth_success_total 3
webrtc_agent_auth_failure_total 0
webrtc_agent_streams_served_total 5
webrtc_agent_mux_inbound_bytes 1024
webrtc_agent_tx_bytes_total $tx
webrtc_agent_rx_bytes_total $rx
webrtc_agent_build_info{version="v5.1.0"} 1
''', 200);
          }
          // Port 9102: v5.0.x core without traffic counters.
          return http.Response('''
webrtc_agent_active_sessions 1
webrtc_agent_active_streams 4
webrtc_agent_auth_success_total 2
webrtc_agent_auth_failure_total 0
webrtc_agent_streams_served_total 10
webrtc_agent_mux_inbound_bytes 256
''', 200);
        }),
      );

      final v51Agent = AgentProfile(
        id: 'mix_v51',
        name: 'Mix V51',
        nodeId: 'mix-v51',
        accessSecret: 'secret-1',
      );
      final v50Agent = AgentProfile(
        id: 'mix_v50',
        name: 'Mix V50',
        nodeId: 'mix-v50',
        accessSecret: 'secret-2',
      );
      final appState = await createTestAppState(metricsService: metricsService);
      addTearDown(appState.dispose);
      appState.addProfile(v51Agent);
      appState.addProfile(v50Agent);
      appState.getRuntimeState(v51Agent.id).status = ProcessStatus.running;
      appState.getRuntimeState(v50Agent.id).status = ProcessStatus.running;

      await tester.runAsync(() async {
        await metricsService.pollMetrics(v51Agent.id, 9101);
        await metricsService.pollMetrics(v50Agent.id, 9102);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await metricsService.pollMetrics(v51Agent.id, 9101);
        await metricsService.pollMetrics(v50Agent.id, 9102);
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [ChangeNotifierProvider<AppState>.value(value: appState)],
          child: const MaterialApp(home: Scaffold(body: ActivitySparklineCard())),
        ),
      );
      await tester.pumpAndSettle();

      // Aggregate view has traffic counters (from v51Agent) and handles counter drop safely as 0 B/s.
      expect(find.text('实时吞吐趋势'), findsOneWidget);
      expect(find.textContaining('发送 TX: 0 B/s'), findsOneWidget);
      expect(find.textContaining('接收 RX: 0 B/s'), findsOneWidget);

      // Switch dropdown directly to v50Agent -> automatically degrades to Streams mode without crash.
      await tester.tap(find.textContaining('全部运行中节点'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mix V50 (mix-v50)').last);
      await tester.pumpAndSettle();

      expect(find.text('实时流趋势曲线'), findsOneWidget);
      expect(find.text('流量速率'), findsNothing);
      expect(find.textContaining('活跃并发流: 4'), findsOneWidget);
    },
  );

  testWidgets(
    'AgentEditDialog blocks save on invalid collapsed TURN config and SignalServerView catches non-leading wildcard',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      AppI18n().setLocale('zh');
      AgentProfile? saved;
      final badCollapsedTurn = AgentProfile(
        id: 'p_turn_collapsed',
        name: 'Collapsed Turn',
        nodeId: 'collapsed-turn',
        target: 'http://127.0.0.1:8080',
        accessSecret: 'visitor-pass-123',
        turnUrl: 'turn:relay.example.com:3478?transport=udp',
        // Missing turnUser & turnPass inside collapsed AgentAdvancedSection!
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AgentEditDialog(initialProfile: badCollapsedTurn, onSave: (p) => saved = p),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(AppI18n().t('common_save')));
      await tester.pumpAndSettle();
      expect(saved, isNull);
      expect(find.textContaining('TURN 用户名'), findsOneWidget);

      // SignalServerView must flag non-leading wildcard `https://bad.*.example.com` as sameSiteSandboxConflict.
      final appState = await createTestAppState();
      addTearDown(appState.dispose);
      appState.signalConfig.dev = false;
      appState.signalConfig.allowSameSiteSandbox = true;
      appState.signalConfig.signalSecret = '0123456789abcdef';
      appState.signalConfig.portalOrigin = 'https://portal.example.com';
      appState.signalConfig.sandboxOrigin = 'https://bad.*.example.com';

      await tester.pumpWidget(
        MultiProvider(
          providers: [ChangeNotifierProvider<AppState>.value(value: appState)],
          child: const MaterialApp(home: Scaffold(body: SignalServerView())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('配置冲突：-allow-same-site-sandbox'), findsOneWidget);
    },
  );

  testWidgets(
    'LogViewerView uses a single AnimatedBuilder on logNotifier and keeps counts synced',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final appState = await createTestAppState();
      addTearDown(appState.dispose);
      final runtime = appState.getRuntimeState(appState.profiles.first.id);
      runtime.addLog('INFO initial boot ok');
      runtime.addLog('WARN initial retry');

      await tester.pumpWidget(
        MultiProvider(
          providers: [ChangeNotifierProvider<AppState>.value(value: appState)],
          child: const MaterialApp(home: Scaffold(body: LogViewerView())),
        ),
      );
      await tester.pumpAndSettle();

      // Verify single AnimatedBuilder subscribed to state.logNotifier (no 3x scan duplication).
      final logBuilders = tester
          .widgetList<AnimatedBuilder>(find.byType(AnimatedBuilder))
          .where((w) => identical(w.listenable, appState.logNotifier))
          .toList();
      expect(logBuilders.length, 1);
      expect(find.text('共 2 条'), findsOneWidget);

      // Push a new ERROR log and notify logNotifier directly; both count and list update.
      runtime.addLog('ERROR tunnel handshake failed');
      // Test-only manual notification to verify logNotifier listener wiring.
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      appState.logNotifier.notifyListeners();
      await tester.pump();
      expect(find.text('共 3 条'), findsOneWidget);
      expect(find.textContaining('tunnel handshake failed'), findsOneWidget);

      // Switch filter to Errors only: count badge and list stay in lockstep.
      await tester.tap(find.text('仅错误'));
      await tester.pumpAndSettle();
      expect(find.text('显示 1 / 3 条'), findsOneWidget);
      expect(find.textContaining('tunnel handshake failed'), findsOneWidget);
      expect(find.textContaining('initial boot ok'), findsNothing);
    },
  );

  testWidgets(
    'AgentEditDialog uses localized English default name when creating a node in en locale',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 840);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());
      addTearDown(() => AppI18n().setLocale('zh'));

      AppI18n().setLocale('en');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AgentEditDialog(onSave: (_) {})),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('New Tunnel Agent'), findsOneWidget);
      expect(find.text('新穿透节点'), findsNothing);
      final chinesePattern = RegExp(r'[\u4e00-\u9fff]');
      for (final text in tester.widgetList<Text>(find.byType(Text))) {
        final content = text.data ?? text.textSpan?.toPlainText() ?? '';
        expect(
          chinesePattern.hasMatch(content),
          isFalse,
          reason: 'Unexpected Chinese text in en locale AgentEditDialog: $content',
        );
      }
    },
  );
}
