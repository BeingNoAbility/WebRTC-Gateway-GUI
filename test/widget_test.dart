import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webrtc_gateway_gui/core/i18n.dart';
import 'package:webrtc_gateway_gui/main.dart';
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/models/app_settings.dart';
import 'package:webrtc_gateway_gui/models/issued_share_record.dart';
import 'package:webrtc_gateway_gui/models/runtime_state.dart';
import 'package:webrtc_gateway_gui/services/binary_manager.dart';
import 'package:webrtc_gateway_gui/services/config_repository.dart';
import 'package:webrtc_gateway_gui/services/diagnostic_service.dart';
import 'package:webrtc_gateway_gui/services/metrics_service.dart';
import 'package:webrtc_gateway_gui/services/process_supervisor.dart';
import 'package:webrtc_gateway_gui/services/update_service.dart';
import 'package:webrtc_gateway_gui/state/app_state.dart';
import 'package:webrtc_gateway_gui/ui/agents/agent_edit_dialog.dart';
import 'package:webrtc_gateway_gui/ui/agents/agent_list_view.dart';
import 'package:webrtc_gateway_gui/ui/diagnostics/diagnostics_view.dart';
import 'package:webrtc_gateway_gui/ui/logs/live_log_dialog.dart';
import 'package:webrtc_gateway_gui/ui/logs/log_viewer_view.dart';
import 'package:webrtc_gateway_gui/ui/settings/settings_view.dart';
import 'package:webrtc_gateway_gui/ui/share/share_dialog.dart';
import 'package:webrtc_gateway_gui/ui/wizard/setup_wizard_dialog.dart';

class _ActiveAgentSupervisor extends ProcessSupervisor {
  final AgentProfile profile;

  _ActiveAgentSupervisor(super.binaryManager, this.profile);

  @override
  AgentProfile? activeAgentProfile(String profileId) =>
      profile.id == profileId ? profile : null;
}

void main() {
  Future<AppState> createTestAppState({
    AppThemePreference themeMode = AppThemePreference.light,
    AgentProfile? activeAgent,
    bool enableAutoWizard = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final configRepo = ConfigRepository(inMemory: true);
    await configRepo.init();
    configRepo.settings.themeMode = themeMode;

    final binaryManager = BinaryManager(prefs, disableProcessProbe: true);
    final supervisor = activeAgent == null
        ? ProcessSupervisor(binaryManager)
        : _ActiveAgentSupervisor(binaryManager, activeAgent);
    final metricsService = MetricsService();
    final diagnosticService = DiagnosticService();

    return AppState(
      configRepo: configRepo,
      binaryManager: binaryManager,
      supervisor: supervisor,
      metricsService: metricsService,
      diagnosticService: diagnosticService,
      enableAutoWizard: enableAutoWizard,
    );
  }

  testWidgets('App navigates all 6 views in Light and Dark mode without overflow', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1024, 680);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final appState = await createTestAppState(themeMode: AppThemePreference.light);
    addTearDown(appState.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: appState),
        ],
        child: const WebRTCGatewayApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('WebRTC'), findsOneWidget);
    expect(find.text('Gateway'), findsOneWidget);
    expect(find.text(AppI18n().t('dashboard_title')), findsOneWidget);

    await tester.tap(find.text(AppI18n().t('nav_agents')));
    await tester.pumpAndSettle();
    expect(find.text(AppI18n().t('agent_list_title')), findsOneWidget);
    expect(find.text(AppI18n().t('dashboard_title')), findsNothing);

    await tester.tap(find.text(AppI18n().t('nav_signal')));
    await tester.pumpAndSettle();
    expect(find.text(AppI18n().t('signal_server_title')), findsOneWidget);
    expect(find.text(AppI18n().t('agent_list_title')), findsNothing);

    await tester.tap(find.text(AppI18n().t('nav_diagnostics')));
    await tester.pumpAndSettle();
    expect(find.text(AppI18n().t('diag_nat_title')), findsOneWidget);
    expect(find.text(AppI18n().t('signal_server_title')), findsNothing);
    expect(find.textContaining('尚未检测'), findsOneWidget);

    await tester.tap(find.text(AppI18n().t('nav_logs')));
    await tester.pumpAndSettle();
    expect(find.text(AppI18n().t('logs_empty')), findsOneWidget);
    expect(find.text(AppI18n().t('diag_nat_title')), findsNothing);

    await tester.tap(find.text(AppI18n().t('nav_settings')));
    await tester.pumpAndSettle();
    expect(find.text(AppI18n().t('settings_theme_label')), findsOneWidget);
    expect(find.text(AppI18n().t('logs_empty')), findsNothing);

    // Switch to Dark Mode and rapid-click across all tabs while metrics notify
    appState.setThemePreference(AppThemePreference.dark);
    await tester.pumpAndSettle();

    final rapidKeys = [
      'nav_dashboard',
      'nav_agents',
      'nav_signal',
      'nav_diagnostics',
      'nav_logs',
      'nav_settings',
      'nav_logs',
      'nav_diagnostics',
      'nav_agents',
      'nav_signal',
      'nav_dashboard',
      'nav_settings',
    ];
    for (final k in rapidKeys) {
      await tester.tap(find.text(AppI18n().t(k)).first);
      // Notify metrics mid-transition to verify zero frame/layout exceptions
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      appState.metricsNotifier.notifyListeners();
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();

    // Only the final selected tab (Settings) must remain visible onstage
    expect(find.text(AppI18n().t('settings_theme_label')), findsOneWidget);
    expect(find.text(AppI18n().t('dashboard_title')), findsNothing);
    expect(find.text(AppI18n().t('agent_list_title')), findsNothing);
    expect(find.text(AppI18n().t('signal_server_title')), findsNothing);
    expect(find.text(AppI18n().t('diag_nat_title')), findsNothing);

    await tester.tap(find.byIcon(Icons.translate_rounded));
    await tester.pump(const Duration(milliseconds: 250));
    expect(AppI18n().currentLocale, 'en');
    expect(find.text('Settings'), findsWidgets);

    appState.toggleLocale();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('ShareDialog displays a pinned access link without the password', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final profile = AgentProfile(
      id: 'p_secret',
      name: 'Private NAS',
      nodeId: 'private-nas',
      signalUrl: 'wss://signal.example.com/ws',
      accessSecret: 'super-secret',
    );
    final appState = await createTestAppState(activeAgent: profile);
    addTearDown(appState.dispose);
    const pinnedLink =
        'https://signal.example.com/#private-nas?pk=1qfrCuKIGT80vTePo19iGg';
    appState.getRuntimeState(profile.id).pinnedPortalUrl = pinnedLink;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: appState),
        ],
        child: MaterialApp(
          home: Scaffold(body: ShareDialog(profile: profile)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text(pinnedLink), findsOneWidget);
    expect(find.textContaining('super-secret'), findsNothing);
    expect(find.textContaining('&sign='), findsNothing);
  });

  testWidgets('AgentEditDialog renders portalUrl and enforces public-mode confirmation', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    AgentProfile? savedProfile;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AgentEditDialog(
            onSave: (p) => savedProfile = p,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.textContaining('-portal-url'), findsOneWidget);
    expect(find.textContaining('随软件启动自动运行该节点'), findsOneWidget);

    await tester.tap(find.text(AppI18n().t('common_save')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(savedProfile, isNull);
  });

  testWidgets('LiveLogDialog displays runtime logs and filters by keyword', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1024, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final appState = await createTestAppState();
    addTearDown(appState.dispose);

    final runtime = appState.getRuntimeState('p_log');
    runtime.addLog('INFO p2p connected to peer-1');
    runtime.addLog('ERROR timeout connecting stun');

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: appState),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: LiveLogDialog(
              title: 'Log Test Agent',
              profileId: 'p_log',
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Log Test Agent'), findsOneWidget);
    expect(find.textContaining('p2p connected'), findsOneWidget);
    expect(find.textContaining('timeout connecting'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'timeout');
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.textContaining('p2p connected'), findsNothing);
    expect(find.textContaining('timeout connecting'), findsOneWidget);
  });

  testWidgets('AgentListView prompts security confirmation before starting unprotected node', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final appState = await createTestAppState();
    addTearDown(appState.dispose);

    final publicProfile = AgentProfile(
      id: 'p_unprotected',
      name: 'Unprotected Test',
      nodeId: 'unprotected-node',
      signalUrl: 'wss://signal.example.com/ws',
      accessSecret: '',
      allowPublic: false,
    );
    appState.addProfile(publicProfile);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: appState),
        ],
        child: const MaterialApp(
          home: Scaffold(body: AgentListView()),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    final cardSwitch = find.byWidgetPredicate(
      (w) => w is Switch,
    );
    expect(cardSwitch, findsAtLeastNWidgets(1));
    await tester.tap(cardSwitch.last);
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('安全确认：未设置访客访问密码'), findsOneWidget);
    expect(find.text('自动生成密码并启动'), findsOneWidget);
    expect(find.text('确认公开免密启动'), findsOneWidget);

    await tester.tap(find.text(AppI18n().t('common_cancel')));
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('Adaptive UI scaling avoids Transform.scale and renders cleanly across scales', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1024, 680);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final appState = await createTestAppState(themeMode: AppThemePreference.light);
    addTearDown(appState.dispose);

    appState.setAutoDpi(false);
    appState.setCustomDpiScale(1.5);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: appState),
        ],
        child: const WebRTCGatewayApp(),
      ),
    );
    await tester.pumpAndSettle();

    // Adaptive scaling must not wrap the root widget tree in Transform.scale.
    final scaledTransforms = find.byWidgetPredicate(
      (w) => w is Transform && w.transform.getMaxScaleOnAxis() != 1.0,
    );
    expect(scaledTransforms, findsNothing);

    appState.setCustomDpiScale(0.75);
    await tester.pumpAndSettle();
    expect(scaledTransforms, findsNothing);
  });

  testWidgets('ShareDialog disables capability minting for ephemeral identity nodes', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final profile = AgentProfile(
      id: 'p_ephemeral',
      name: 'Temp Node',
      nodeId: 'temp-node',
      signalUrl: 'wss://signal.example.com/ws',
      accessSecret: 'secret',
      ephemeralIdentity: true,
    );
    final appState = await createTestAppState(activeAgent: profile);
    addTearDown(appState.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: appState),
        ],
        child: MaterialApp(
          home: Scaffold(body: ShareDialog(profile: profile)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('-ephemeral-identity'), findsOneWidget);
    final issueButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '签发链接'),
    );
    expect(issueButton.onPressed, isNull);
  });

  testWidgets('AgentListView adapts cleanly to narrow viewport at 1.5x UI scale', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(640, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final appState = await createTestAppState();
    addTearDown(appState.dispose);
    appState.setAutoDpi(false);
    appState.setCustomDpiScale(1.5);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: appState),
        ],
        child: const WebRTCGatewayApp(),
      ),
    );
    await tester.pumpAndSettle();

    appState.setTabIndex(1);
    await tester.pumpAndSettle();
    expect(find.text(AppI18n().t('agent_list_title')), findsOneWidget);
  });

  testWidgets('Dashboard collapses inactive local signaling by default and expands when autoStart is on', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1160, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final appState = await createTestAppState();
    addTearDown(appState.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: appState),
        ],
        child: const WebRTCGatewayApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('本地信令服务（未启用）'), findsOneWidget);
    expect(find.text('已注册 Agent'), findsNothing);

    appState.signalConfig.autoStart = true;
    appState.syncSignalConfig();
    await tester.pumpAndSettle();

    expect(find.text('已注册 Agent'), findsOneWidget);
  });

  testWidgets('ShareDialog renders local issued share ledger with active and revoked badges', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final profile = AgentProfile(
      id: 'p_ledger',
      name: 'Ledger NAS',
      nodeId: 'ledger-nas',
      signalUrl: 'wss://signal.example.com/ws',
      accessSecret: 'secret',
    );
    final appState = await createTestAppState(activeAgent: profile);
    addTearDown(appState.dispose);

    appState.recordIssuedShare(
      IssuedShareRecord(
        id: 'cap-active-1',
        profileId: profile.id,
        nodeId: profile.nodeId,
        url: 'https://signal.example.com/#ledger-nas?pk=abc&cap=aaa.bbb',
        note: '给同事看原型',
        readOnly: true,
        createdAt: DateTime.now().toUtc(),
        expiresAt: DateTime.now().toUtc().add(const Duration(hours: 6)),
      ),
    );
    appState.recordIssuedShare(
      IssuedShareRecord(
        id: 'cap-revoked-2',
        profileId: profile.id,
        nodeId: profile.nodeId,
        url: 'https://signal.example.com/#ledger-nas?pk=abc&cap=ccc.ddd',
        note: '旧演示链接',
        readOnly: false,
        createdAt: DateTime.now().toUtc(),
        expiresAt: DateTime.now().toUtc().add(const Duration(hours: 6)),
        revoked: true,
      ),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: appState),
        ],
        child: MaterialApp(
          home: Scaffold(body: ShareDialog(profile: profile)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('给同事看原型'), findsOneWidget);
    expect(find.text('生效中'), findsOneWidget);
    expect(find.text('旧演示链接'), findsOneWidget);
    expect(find.text('已撤销'), findsOneWidget);
  });

  testWidgets(
    'SetupWizardDialog auto-opens on first run, splits Agent/Signal tracks, and persists dismissal',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      AppI18n().setLocale('zh');
      final appState = await createTestAppState(enableAutoWizard: true);
      addTearDown(appState.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppState>.value(value: appState),
          ],
          child: const WebRTCGatewayApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Auto-opened on first launch with both role choices visible
      expect(find.byType(SetupWizardDialog), findsOneWidget);
      expect(find.text('分享本机服务或文件（Agent）'), findsOneWidget);
      expect(find.text('自建公网信令服务（Signal）'), findsOneWidget);

      // Walk into Signal track and verify 3-step flow & proxy template
      await tester.tap(find.text('自建公网信令服务（Signal）'));
      await tester.pumpAndSettle();
      expect(find.text('1. 监听地址与 Portal / Sandbox 双源隔离'), findsOneWidget);

      final beforeRev = appState.signalConfigRevision;
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.text('2. 配置 Agent 接入鉴权密钥'), findsOneWidget);

      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.text('Caddy'), findsOneWidget);
      expect(find.text('Nginx'), findsOneWidget);

      await tester.tap(find.text('仅保存配置'));
      await tester.pumpAndSettle();
      expect(find.byType(SetupWizardDialog), findsNothing);
      expect(appState.onboardingCompleted, isTrue);
      expect(appState.signalConfig.signalSecret.isNotEmpty, isTrue);
      expect(appState.signalConfigRevision, greaterThan(beforeRev));

      // Reopen via permanent sidebar button
      await tester.tap(find.text('配置向导'));
      await tester.pumpAndSettle();
      expect(find.byType(SetupWizardDialog), findsOneWidget);
    },
  );

  testWidgets('AgentListView supports cloning nodes and read-only inspect on running nodes', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    AppI18n().setLocale('zh');
    final runningProfile = AgentProfile(
      id: 'p_run',
      name: 'Running NAS',
      nodeId: 'running-nas',
      signalUrl: 'wss://signal.example.com/ws',
      accessSecret: 'super-secret-1234',
    );
    final appState = await createTestAppState(activeAgent: runningProfile);
    addTearDown(appState.dispose);
    appState.addProfile(runningProfile);
    appState.getRuntimeState(runningProfile.id).status = ProcessStatus.running;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: appState),
        ],
        child: const MaterialApp(home: Scaffold(body: AgentListView())),
      ),
    );
    await tester.pumpAndSettle();

    final runCard = find.ancestor(
      of: find.text('Running NAS'),
      matching: find.byType(Card),
    );
    // Running node shows read-only view icon while delete stays disabled.
    final viewBtnFinder = find.descendant(
      of: runCard,
      matching: find.ancestor(
        of: find.byIcon(Icons.visibility_outlined),
        matching: find.byType(IconButton),
      ),
    );
    expect(viewBtnFinder, findsOneWidget);
    expect(tester.widget<IconButton>(viewBtnFinder).onPressed, isNotNull);

    final deleteBtn = tester.widget<IconButton>(
      find.descendant(
        of: runCard,
        matching: find.ancestor(
          of: find.byIcon(Icons.delete_outline),
          matching: find.byType(IconButton),
        ),
      ),
    );
    expect(deleteBtn.onPressed, isNull);

    // Clone node creates a distinct copy
    final initialCount = appState.profiles.length;
    await tester.tap(
      find.descendant(
        of: runCard,
        matching: find.byIcon(Icons.content_copy_rounded),
      ),
    );
    await tester.pumpAndSettle();
    expect(appState.profiles.length, initialCount + 1);

    // Clicking read-only inspect opens read-only AgentEditDialog
    await tester.tap(viewBtnFinder);
    await tester.pumpAndSettle();
    expect(find.textContaining('只读模式'), findsOneWidget);
    expect(find.text(AppI18n().t('common_save')), findsNothing);
  });

  testWidgets('LogViewerView filters logs by error/warning level', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    AppI18n().setLocale('zh');
    final appState = await createTestAppState();
    addTearDown(appState.dispose);
    final runtime = appState.getRuntimeState(appState.profiles.first.id);
    runtime.addLog('INFO agent registered successfully');
    runtime.addLog('WARN signaling reconnect attempt 1');
    runtime.addLog('ERROR failed to reach stun');

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: appState),
        ],
        child: const MaterialApp(home: Scaffold(body: LogViewerView())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('registered successfully'), findsOneWidget);
    expect(find.textContaining('reconnect attempt 1'), findsOneWidget);
    expect(find.textContaining('failed to reach stun'), findsOneWidget);

    await tester.tap(find.text('仅错误'));
    await tester.pumpAndSettle();
    expect(find.textContaining('failed to reach stun'), findsOneWidget);
    expect(find.textContaining('registered successfully'), findsNothing);
    expect(find.textContaining('reconnect attempt 1'), findsNothing);

    await tester.tap(find.text('仅警告'));
    await tester.pumpAndSettle();
    expect(find.textContaining('reconnect attempt 1'), findsOneWidget);
    expect(find.textContaining('failed to reach stun'), findsNothing);
  });

  testWidgets('DiagnosticsView renders endpoint probe card and SettingsView displays GUI version', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    AppI18n().setLocale('zh');
    final appState = await createTestAppState();
    addTearDown(appState.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: appState),
        ],
        child: const MaterialApp(home: Scaffold(body: DiagnosticsView())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('信令与 TURN 端点连通性测试'), findsOneWidget);
    final endpointField = find.byType(TextField);
    await tester.ensureVisible(endpointField);
    await tester.enterText(endpointField, 'not-a-valid-endpoint');
    final probeBtn = find.text('测试连通性');
    await tester.ensureVisible(probeBtn);
    await tester.tap(probeBtn);
    await tester.pumpAndSettle();
    expect(find.textContaining('连接失败'), findsOneWidget);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: appState),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsView())),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining(UpdateService.currentGuiVersion),
      findsOneWidget,
    );
    expect(
      find.textContaining(BinaryManager.compatibleVersionLabel),
      findsWidgets,
    );
  });
}
