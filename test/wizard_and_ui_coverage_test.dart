import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webrtc_gateway_gui/core/i18n.dart';
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/models/runtime_state.dart';
import 'package:webrtc_gateway_gui/models/signal_profile.dart';
import 'package:webrtc_gateway_gui/services/binary_manager.dart';
import 'package:webrtc_gateway_gui/services/config_repository.dart';
import 'package:webrtc_gateway_gui/services/diagnostic_service.dart';
import 'package:webrtc_gateway_gui/services/metrics_service.dart';
import 'package:webrtc_gateway_gui/services/process_supervisor.dart';
import 'package:webrtc_gateway_gui/state/app_state.dart';
import 'package:webrtc_gateway_gui/ui/agents/agent_list_view.dart';
import 'package:webrtc_gateway_gui/ui/diagnostics/diagnostics_view.dart';
import 'package:webrtc_gateway_gui/ui/signal/signal_server_view.dart';
import 'package:webrtc_gateway_gui/ui/wizard/setup_wizard_dialog.dart';

class _FakeUiSupervisor extends ProcessSupervisor {
  final Set<String> runningIds = {};
  final List<String> startedAgentIds = [];
  bool signalRunning = false;
  bool signalHealthOk = true;
  int startSignalCalls = 0;
  int stopSignalCalls = 0;
  bool stopAllAgentsCalled = false;
  SignalServerConfig? activeSignal;

  _FakeUiSupervisor(super.binaryManager);

  @override
  bool isRunning(String profileId) =>
      profileId == '__signal__' ? signalRunning : runningIds.contains(profileId);

  @override
  bool isSignalRunning() => signalRunning;

  @override
  SignalServerConfig? get activeSignalConfig => activeSignal;

  @override
  Future<bool> startAgent(AgentProfile profile, {bool isAutoRestart = false}) {
    startedAgentIds.add(profile.id);
    runningIds.add(profile.id);
    final st = getOrCreateState(profile.id);
    st.status = ProcessStatus.running;
    st.pid = 4242;
    st.metricsPort = 18080;
    return Future<bool>.value(true);
  }

  @override
  Future<bool> stopAgent(String profileId) {
    runningIds.remove(profileId);
    getOrCreateState(profileId).status = ProcessStatus.stopped;
    return Future<bool>.value(true);
  }

  @override
  Future<void> stopAllAgents() {
    stopAllAgentsCalled = true;
    for (final id in List<String>.from(runningIds)) {
      getOrCreateState(id).status = ProcessStatus.stopped;
    }
    runningIds.clear();
    return Future<void>.value();
  }

  @override
  Future<bool> startSignalServer(SignalServerConfig config) {
    startSignalCalls++;
    signalRunning = true;
    activeSignal = config;
    final st = getSignalState();
    st.status = ProcessStatus.running;
    st.pid = 9001;
    return Future<bool>.value(true);
  }

  @override
  Future<bool> stopSignalServer() {
    stopSignalCalls++;
    signalRunning = false;
    activeSignal = null;
    getSignalState().status = ProcessStatus.stopped;
    return Future<bool>.value(true);
  }

  @override
  Future<bool> probeSignalHealth(
    SignalServerConfig config, [
    String? activeAddrOverride,
  ]) => Future<bool>.value(signalHealthOk);
}

class _FakeDiagnosticService extends DiagnosticService {
  TargetProbeResult targetResult = const TargetProbeResult(
    reachable: true,
    statusCode: 200,
    latencyMs: 12,
    detail: 'HTTP 200 (12ms)',
  );
  SignalProbeResult signalResult = const SignalProbeResult(
    reachable: true,
    latencyMs: 25,
    detail: 'TLS OK (25ms)',
  );
  SignalProbeResult turnResult = const SignalProbeResult(
    reachable: false,
    detail: 'TURN UDP timeout',
  );
  NatDetectionDetail natDetail = const NatDetectionDetail(
    type: NatType.fullCone,
    mappedAddress: StunMappedAddress('203.0.113.10', 54321),
    serverUsed: 'stun.cloudflare.com:3478',
    hasGlobalIPv6: true,
  );
  List<StunLatencyResult> stunRanking = const [
    StunLatencyResult(
      server: 'stun.cloudflare.com:3478',
      latencyMs: 18,
      available: true,
    ),
    StunLatencyResult(
      server: 'stun.qq.com:3478',
      latencyMs: 180,
      available: true,
    ),
    StunLatencyResult(
      server: 'stun.miwifi.com:3478',
      latencyMs: -1,
      available: false,
    ),
  ];

  @override
  Future<TargetProbeResult> probeLocalTarget(
    String rawUrl, {
    bool allowSelfSigned = false,
    Duration timeout = const Duration(seconds: 3),
  }) => Future<TargetProbeResult>.value(targetResult);

  @override
  Future<SignalProbeResult> probeSignalEndpoint(
    String rawUrl, {
    Duration timeout = const Duration(seconds: 4),
  }) => Future<SignalProbeResult>.value(signalResult);

  @override
  Future<SignalProbeResult> probeTurnEndpoint(
    String rawUrl, {
    Duration timeout = const Duration(seconds: 4),
  }) => Future<SignalProbeResult>.value(turnResult);

  @override
  Future<NatDetectionDetail> detectNatTypeDetailed({
    void Function(String stage)? onProgress,
  }) {
    onProgress?.call('STUN #1');
    return Future<NatDetectionDetail>.value(natDetail);
  }

  @override
  Future<List<StunLatencyResult>> rankStunServers([List<String>? servers]) =>
      Future<List<StunLatencyResult>>.value(stunRanking);
}

Future<({
  AppState state,
  _FakeUiSupervisor supervisor,
  _FakeDiagnosticService diag,
})> _createUiHarness({List<AgentProfile>? extraProfiles}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final repo = ConfigRepository(inMemory: true);
  await repo.init();
  if (extraProfiles != null) {
    for (final profile in extraProfiles) {
      repo.addProfile(profile);
    }
  }
  final binaryManager = BinaryManager(prefs, disableProcessProbe: true);
  final supervisor = _FakeUiSupervisor(binaryManager);
  final diag = _FakeDiagnosticService();
  final state = AppState(
    configRepo: repo,
    binaryManager: binaryManager,
    supervisor: supervisor,
    metricsService: MetricsService(),
    diagnosticService: diag,
    enableAutoWizard: false,
  );
  return (state: state, supervisor: supervisor, diag: diag);
}

Future<void> _pumpDesktop(
  WidgetTester tester,
  AppState state,
  Widget child,
) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);

  await tester.pumpWidget(
    MultiProvider(
      providers: [ChangeNotifierProvider<AppState>.value(value: state)],
      child: MaterialApp(home: Scaffold(body: child)),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openWizardDialog(WidgetTester tester, AppState state) async {
  await _pumpDesktop(
    tester,
    state,
    Builder(
      builder: (ctx) => Center(
        child: FilledButton(
          onPressed: () => unawaited(SetupWizardDialog.show(ctx)),
          child: const Text('OPEN_WIZARD'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('OPEN_WIZARD'));
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() => AppI18n().setLocale('zh'));

  group('SetupWizardDialog choose screen and loopback demo', () {
    testWidgets('initializes local loopback demo and syncs secret', (
      WidgetTester tester,
    ) async {
      final h = await _createUiHarness();
      addTearDown(h.state.dispose);
      await _openWizardDialog(tester, h.state);

      expect(find.text('WebRTC Gateway 配置向导'), findsOneWidget);
      await tester.tap(
        find.text('暂无公网信令？点此初始化本机回环体验（仅限本机测试）'),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SetupWizardDialog), findsNothing);
      expect(h.state.onboardingCompleted, isTrue);
      expect(h.state.signalConfig.signalSecret, isNotEmpty);
      expect(
        h.state.profiles.first.signalSecret,
        h.state.signalConfig.signalSecret,
      );
    });

    testWidgets('missing core banner navigates to settings and skip dismisses', (
      WidgetTester tester,
    ) async {
      final h = await _createUiHarness();
      addTearDown(h.state.dispose);
      await _openWizardDialog(tester, h.state);

      final openSettings = find.text('前往设置');
      if (openSettings.evaluate().isNotEmpty) {
        await tester.tap(openSettings);
        await tester.pumpAndSettle();
        expect(h.state.selectedTabIndex, 5);
        expect(h.state.onboardingCompleted, isTrue);
        expect(find.byType(SetupWizardDialog), findsNothing);
      } else {
        await tester.tap(find.text('跳过，直接进入主界面'));
        await tester.pumpAndSettle();
        expect(h.state.onboardingCompleted, isTrue);
      }
    });
  });

  group('SetupWizardDialog Agent track', () {
    testWidgets('walks all 3 Agent steps with validation, probes and save', (
      WidgetTester tester,
    ) async {
      final h = await _createUiHarness();
      addTearDown(h.state.dispose);
      await _openWizardDialog(tester, h.state);

      await tester.tap(find.text('分享本机服务或文件（Agent）'));
      await tester.pumpAndSettle();
      expect(find.text('第 1 步 / 共 3 步'), findsOneWidget);

      // Switch modes dir -> file (verify directory validation error) -> target.
      await tester.tap(find.text('静态目录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('单文件直传'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '/tmp/folder/');
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);

      await tester.tap(find.text('本地服务反代'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ollama (11434)'));
      await tester.pumpAndSettle();

      // Local target probe reachable and unreachable branches.
      await tester.tap(find.text('测试服务'));
      await tester.pumpAndSettle();
      expect(find.textContaining('本地服务响应正常'), findsOneWidget);
      h.diag.targetResult = const TargetProbeResult(
        reachable: false,
        detail: 'Connection refused',
      );
      await tester.tap(find.text('测试服务'));
      await tester.pumpAndSettle();
      expect(find.textContaining('本地服务探测失败'), findsOneWidget);

      // Step 0 duplicate nodeId & invalid target validation.
      final existingNode = h.state.profiles.first.nodeId;
      await tester.enterText(find.byType(TextField).at(2), existingNode);
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.textContaining('已存在'), findsOneWidget);

      await tester.enterText(find.byType(TextField).at(2), 'wizard-agent-1');
      await tester.enterText(find.byType(TextField).first, 'ftp://bad');
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.textContaining('http:// 或 https://'), findsOneWidget);

      await tester.enterText(
        find.byType(TextField).first,
        'http://127.0.0.1:11434',
      );
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.text('第 2 步 / 共 3 步'), findsOneWidget);

      // Step 1 validation + signal probe.
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.textContaining('WebSocket'), findsOneWidget);

      await tester.enterText(
        find.byType(TextField).first,
        'wss://signal.example.com/ws',
      );
      await tester.tap(find.text('测试连通性'));
      await tester.pumpAndSettle();
      expect(find.textContaining('信令端点可达'), findsOneWidget);

      await tester.enterText(
        find.byType(TextField).at(1),
        'https://portal.example.com',
      );
      await tester.enterText(find.byType(TextField).at(2), 'short');
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);

      await tester.enterText(
        find.byType(TextField).at(2),
        'cluster-secret-0123456789',
      );
      await tester.tap(find.byIcon(Icons.visibility_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.text('第 3 步 / 共 3 步'), findsOneWidget);

      // Step 2 validation, password generator, back/forward, save & start.
      await tester.tap(find.text('保存并立即启动'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);

      await tester.tap(find.byIcon(Icons.casino_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text('上一步'));
      await tester.pumpAndSettle();
      expect(find.text('第 2 步 / 共 3 步'), findsOneWidget);
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();

      final countBefore = h.state.profiles.length;
      await tester.tap(find.text('保存并立即启动'));
      await tester.pumpAndSettle();

      expect(find.byType(SetupWizardDialog), findsNothing);
      expect(h.state.profiles.length, countBefore + 1);
      expect(h.state.profiles.last.nodeId, 'wizard-agent-1');
      expect(h.state.selectedTabIndex, 1);
      expect(h.supervisor.startedAgentIds, contains(h.state.profiles.last.id));
    });
  });

  group('SetupWizardDialog Signal track', () {
    testWidgets('walks all 3 Signal steps across tiers, templates and save', (
      WidgetTester tester,
    ) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') return null;
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final h = await _createUiHarness();
      addTearDown(h.state.dispose);
      await _openWizardDialog(tester, h.state);

      await tester.tap(find.text('自建公网信令服务（Signal）'));
      await tester.pumpAndSettle();
      expect(find.text('部署公网信令（Signal）'), findsOneWidget);

      // Step 0: test sandbox tiers, auto-suggest and validation errors.
      await tester.enterText(
        find.byType(TextField).at(1),
        'https://portal.example.com',
      );
      await tester.tap(find.text('双域无泛域 (Tier 2)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('单域泛域 (Tier 2)'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.auto_fix_high_rounded).last);
      await tester.pumpAndSettle();

      // Trigger scheme mismatch error then fix.
      await tester.enterText(
        find.byType(TextField).at(2),
        'http://*.sbx.example.com',
      );
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.textContaining('相同协议'), findsOneWidget);

      await tester.enterText(
        find.byType(TextField).at(2),
        'https://*.sbx.example.com',
      );
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.text('第 2 步 / 共 3 步'), findsOneWidget);

      // Step 1: test short secret error, regenerate, copy, toggle auto-start.
      await tester.enterText(find.byType(TextField).first, 'short');
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);

      await tester.tap(find.byIcon(Icons.refresh_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.copy_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.text('第 3 步 / 共 3 步'), findsOneWidget);

      // Step 2: switch Caddy -> Nginx, copy snippet, save only.
      await tester.tap(find.text('Nginx'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('复制配置'));
      await tester.pumpAndSettle();

      final revBefore = h.state.signalConfigRevision;
      await tester.tap(find.text('仅保存配置'));
      await tester.pumpAndSettle();

      expect(find.byType(SetupWizardDialog), findsNothing);
      expect(h.state.signalConfig.portalOrigin, 'https://portal.example.com');
      expect(h.state.signalConfig.allowSameSiteSandbox, isTrue);
      expect(h.state.signalConfig.dev, isFalse);
      expect(h.state.signalConfigRevision, revBefore + 1);
      expect(h.state.selectedTabIndex, 2);
    });
  });

  group('SignalServerView, AgentListView and DiagnosticsView interactions', () {
    testWidgets('SignalServerView edits options, checks health and stops', (
      WidgetTester tester,
    ) async {
      final h = await _createUiHarness();
      addTearDown(h.state.dispose);
      await _pumpDesktop(tester, h.state, const SignalServerView());

      // Generate secret, toggle autoStart, start signal server.
      await tester.tap(find.byIcon(Icons.casino_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CheckboxListTile).first);
      await tester.pumpAndSettle();

      await tester.tap(find.text(AppI18n().t('signal_start_btn')));
      await tester.pumpAndSettle();
      expect(h.supervisor.startSignalCalls, 1);
      expect(find.textContaining('PID: 9001'), findsOneWidget);

      // Run health check (pass then fail) and stop.
      await tester.tap(find.text(AppI18n().t('signal_health_btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('200 OK'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      h.supervisor.signalHealthOk = false;
      await tester.tap(find.text(AppI18n().t('signal_health_btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('探针未响应'), findsOneWidget);

      await tester.tap(find.text(AppI18n().t('signal_stop_btn')));
      await tester.pumpAndSettle();
      expect(h.supervisor.stopSignalCalls, 1);
    });

    testWidgets('AgentListView clones, deletes, confirms password and toggles', (
      WidgetTester tester,
    ) async {
      final dirProfile = AgentProfile(
        id: 'p_dir',
        name: 'Static Docs',
        nodeId: 'static-docs',
        mode: TunnelMode.dir,
        dirPath: '/tmp/docs',
        accessSecret: '',
        allowPublic: false,
        autoStart: true,
        autoRestart: true,
      );
      final h = await _createUiHarness(extraProfiles: [dirProfile]);
      addTearDown(h.state.dispose);
      h.state.getRuntimeState(dirProfile.id)
        ..status = ProcessStatus.error
        ..lastError = 'Simulated bind error';

      await _pumpDesktop(tester, h.state, const AgentListView());

      // Open error detail dialog from error text.
      await tester.tap(find.text('Simulated bind error'));
      await tester.pumpAndSettle();
      expect(find.text('启动错误详情'), findsOneWidget);
      await tester.tap(find.text(AppI18n().t('common_close')));
      await tester.pumpAndSettle();

      // Toggle switch on unprotected profile -> security dialog -> generate password.
      await tester.tap(find.byType(Switch).last);
      await tester.pumpAndSettle();
      expect(find.textContaining('安全确认'), findsOneWidget);
      await tester.tap(find.text('自动生成密码并启动'));
      await tester.pumpAndSettle();
      expect(h.supervisor.startedAgentIds, contains(dirProfile.id));

      // Clone first stopped profile, then delete the clone via confirmation dialog.
      final countBefore = h.state.profiles.length;
      await tester.tap(find.byIcon(Icons.content_copy_rounded).first);
      await tester.pumpAndSettle();
      expect(h.state.profiles.length, countBefore + 1);

      await tester.tap(find.byIcon(Icons.delete_outline).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(AppI18n().t('common_delete')));
      await tester.pumpAndSettle();
      expect(h.state.profiles.length, countBefore);

      // Stop all running agents.
      await tester.tap(find.text(AppI18n().t('agent_stop_all')));
      await tester.pumpAndSettle();
      expect(h.supervisor.stopAllAgentsCalled, isTrue);
    });

    testWidgets('DiagnosticsView runs NAT, STUN ranking, apply and endpoint probes', (
      WidgetTester tester,
    ) async {
      final h = await _createUiHarness(
        extraProfiles: [
          AgentProfile(
            id: 'p_turn',
            name: 'Relay Node',
            nodeId: 'relay-node',
            signalUrl: 'wss://signal.example.com/ws',
            turnUrl: 'turn:relay.example.com:3478?transport=udp',
          ),
        ],
      );
      addTearDown(h.state.dispose);
      await _pumpDesktop(tester, h.state, const DiagnosticsView());

      // NAT detection -> fullCone with mapped IP + IPv6 badge, then symmetric.
      await tester.tap(find.text(AppI18n().t('diag_nat_btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('203.0.113.10:54321'), findsOneWidget);
      expect(find.text('检测到公网 IPv6'), findsOneWidget);

      h.diag.natDetail = const NatDetectionDetail(type: NatType.symmetric);
      await tester.tap(find.text(AppI18n().t('diag_nat_btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('对称型'), findsWidgets);

      // STUN ping & apply fastest STUN servers to all profiles.
      await tester.tap(find.text(AppI18n().t('diag_stun_btn')));
      await tester.pumpAndSettle();
      expect(find.text('18 ms'), findsOneWidget);
      expect(find.text('连接超时'), findsOneWidget);

      await tester.tap(find.text(AppI18n().t('diag_apply_stun_btn')));
      await tester.pumpAndSettle();
      expect(
        h.state.profiles.first.stunServers,
        contains('stun:stun.cloudflare.com:3478'),
      );

      // Probe both ws(s):// signaling and turn: relay presets.
      final turnChip = find.text('turn:relay.example.com:3478?transport=udp');
      await tester.ensureVisible(turnChip);
      await tester.tap(turnChip);
      await tester.pumpAndSettle();
      await tester.tap(find.text('测试连通性'));
      await tester.pumpAndSettle();
      expect(find.textContaining('TURN UDP timeout'), findsOneWidget);

      final sigChip = find.text('wss://signal.example.com/ws');
      await tester.ensureVisible(sigChip);
      await tester.tap(sigChip);
      await tester.pumpAndSettle();
      await tester.tap(find.text('测试连通性'));
      await tester.pumpAndSettle();
      expect(find.textContaining('TLS OK'), findsOneWidget);
    });
  });
}
