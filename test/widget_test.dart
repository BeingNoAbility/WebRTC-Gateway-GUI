import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webrtc_gateway_gui/core/i18n.dart';
import 'package:webrtc_gateway_gui/main.dart';
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/models/app_settings.dart';
import 'package:webrtc_gateway_gui/models/issued_share_record.dart';
import 'package:webrtc_gateway_gui/models/runtime_state.dart';
import 'package:webrtc_gateway_gui/models/signal_profile.dart';
import 'package:webrtc_gateway_gui/services/binary_manager.dart';
import 'package:webrtc_gateway_gui/services/config_crypto_service.dart';
import 'package:webrtc_gateway_gui/services/config_repository.dart';
import 'package:webrtc_gateway_gui/services/desktop_service.dart';
import 'package:webrtc_gateway_gui/services/diagnostic_service.dart';
import 'package:webrtc_gateway_gui/services/metrics_service.dart';
import 'package:webrtc_gateway_gui/services/process_supervisor.dart';
import 'package:webrtc_gateway_gui/services/secret_protector.dart';
import 'package:webrtc_gateway_gui/services/update_service.dart';
import 'package:webrtc_gateway_gui/state/app_state.dart';
import 'package:webrtc_gateway_gui/ui/agents/agent_edit_dialog.dart';
import 'package:webrtc_gateway_gui/ui/agents/agent_list_view.dart';
import 'package:webrtc_gateway_gui/ui/common/config_transfer_dialogs.dart';
import 'package:webrtc_gateway_gui/ui/dashboard/activity_sparkline_card.dart';
import 'package:webrtc_gateway_gui/ui/dashboard/dashboard_view.dart';
import 'package:webrtc_gateway_gui/ui/dashboard/stream_inspector_view.dart';
import 'package:webrtc_gateway_gui/ui/diagnostics/diagnostics_view.dart';
import 'package:webrtc_gateway_gui/ui/logs/live_log_dialog.dart';
import 'package:webrtc_gateway_gui/ui/logs/log_viewer_view.dart';
import 'package:webrtc_gateway_gui/ui/settings/settings_view.dart';
import 'package:webrtc_gateway_gui/ui/share/share_dialog.dart';
import 'package:webrtc_gateway_gui/ui/signal/signal_server_view.dart';
import 'package:webrtc_gateway_gui/ui/wizard/setup_wizard_dialog.dart';

final class _WidgetTestDpapiProtector implements SecretProtector {
  bool failProtect;

  _WidgetTestDpapiProtector({this.failProtect = false});

  @override
  String get scheme => WindowsDpapiProtector.dpapiScheme;

  @override
  bool get isActive => true;

  @override
  Uint8List protect(Uint8List plaintext) {
    if (failProtect) {
      throw const SecretProtectionException('Simulated widget protect failure');
    }
    return Uint8List.fromList(plaintext.map((b) => b ^ 0x5A).toList());
  }

  @override
  Uint8List unprotect(Uint8List ciphertext) =>
      Uint8List.fromList(ciphertext.map((b) => b ^ 0x5A).toList());
}

class _ActiveAgentSupervisor extends ProcessSupervisor {
  final AgentProfile? profile;
  final bool forceActiveProcesses;

  _ActiveAgentSupervisor(
    super.binaryManager,
    this.profile, {
    this.forceActiveProcesses = false,
  });

  @override
  bool get hasActiveProcesses =>
      forceActiveProcesses || super.hasActiveProcesses;

  @override
  AgentProfile? activeAgentProfile(String profileId) =>
      profile != null && profile!.id == profileId ? profile : null;
}

void main() {
  tearDown(() => AppI18n().setLocale('zh'));

  Future<AppState> createTestAppState({
    AppThemePreference themeMode = AppThemePreference.light,
    AgentProfile? activeAgent,
    bool enableAutoWizard = false,
    MetricsService? metricsService,
    ConfigRepository? configRepoOverride,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final ConfigRepository configRepo;
    if (configRepoOverride != null) {
      configRepo = configRepoOverride;
    } else {
      configRepo = ConfigRepository(inMemory: true);
      await configRepo.init();
      configRepo.settings.themeMode = themeMode;
    }

    final binaryManager = BinaryManager(prefs, disableProcessProbe: true);
    final supervisor = activeAgent == null
        ? ProcessSupervisor(binaryManager)
        : _ActiveAgentSupervisor(binaryManager, activeAgent);
    final effectiveMetricsService = metricsService ?? MetricsService();
    final diagnosticService = DiagnosticService();

    return AppState(
      configRepo: configRepo,
      binaryManager: binaryManager,
      supervisor: supervisor,
      metricsService: effectiveMetricsService,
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
    addTearDown(() => AppI18n().setLocale('zh'));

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
    addTearDown(() => AppI18n().setLocale('zh'));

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
          providers: [
            ChangeNotifierProvider<AppState>.value(value: appState),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    ActivitySparklineCard(),
                    SizedBox(height: 12),
                    StreamInspectorView(),
                  ],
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
      await metricsService.pollSignalMetrics(
        SignalServerConfig(metricsAddr: '127.0.0.1:9090'),
      );
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: appState),
        ],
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
    runtime.addLog(
      'time=2026-12-19T12:00:00Z level=INFO msg="Periodic stats" upstream_errors=0',
    );
    runtime.addLog(
      'time=2026-12-19T12:00:01Z level=WARN msg="Signaling backoff"',
    );
    runtime.addLog(
      '{"time":"2026-12-19T12:00:02Z","level":"ERROR","msg":"JSON dial boom"}',
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: appState),
        ],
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
          body: AgentEditDialog(
            initialProfile: initial,
            onSave: (p) => saved = p,
          ),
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
        providers: [
          ChangeNotifierProvider<AppState>.value(value: appState),
        ],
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
          providers: [
            ChangeNotifierProvider<AppState>.value(value: appState),
          ],
          child: const MaterialApp(
            home: Scaffold(body: ActivitySparklineCard()),
          ),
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
            body: AgentEditDialog(
              initialProfile: badCollapsedTurn,
              onSave: (p) => saved = p,
            ),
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
          providers: [
            ChangeNotifierProvider<AppState>.value(value: appState),
          ],
          child: const MaterialApp(home: Scaffold(body: SignalServerView())),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('配置冲突：-allow-same-site-sandbox'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'DesktopService replays concurrent tray updates and clears static instance on dispose',
    (WidgetTester tester) async {
      addTearDown(() => AppI18n().setLocale('zh'));
      AppI18n().setLocale('zh');

      const trayChannel = MethodChannel('tray_manager');
      const windowChannel = MethodChannel('window_manager');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      final tooltips = <String>[];
      final menus = <Map<dynamic, dynamic>>[];
      Completer<void>? blockSecondMenu;
      var menuCallCount = 0;

      messenger.setMockMethodCallHandler(windowChannel, (call) async {
        if (call.method == 'waitUntilReadyToShow') return null;
        return true;
      });
      messenger.setMockMethodCallHandler(trayChannel, (call) async {
        if (call.method == 'setToolTip') {
          tooltips.add((call.arguments as Map)['toolTip'] as String);
        } else if (call.method == 'setContextMenu') {
          menuCallCount++;
          final menu = (call.arguments as Map)['menu'] as Map<dynamic, dynamic>;
          menus.add(menu);
          if (menuCallCount == 2 && blockSecondMenu != null) {
            await blockSecondMenu.future;
          }
        }
        return true;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(trayChannel, null);
        messenger.setMockMethodCallHandler(windowChannel, null);
      });

      final appState = await createTestAppState();
      addTearDown(appState.dispose);

      final desktop = DesktopService(appState);
      expect(DesktopService.instance, same(desktop));

      await desktop.init();
      expect(menuCallCount, 1);
      expect(tooltips.last, contains('节点运行中'));

      // Block the 2nd setContextMenu call while a state change arrives in flight.
      blockSecondMenu = Completer<void>();
      appState.addProfile(
        AgentProfile(id: 'extra_node', name: 'Extra', nodeId: 'extra'),
      );
      await tester.pump();
      expect(menuCallCount, 2);

      // Trigger a concurrent locale change while the 2nd tray update is still awaiting.
      appState.toggleLocale();
      expect(AppI18n().currentLocale, 'en');

      // Release the blocked call; pending dirty flag must immediately trigger a 3rd refresh in English.
      blockSecondMenu.complete();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();

      expect(menuCallCount, 3);
      expect(tooltips.last, contains('agents running'));
      final latestItems = (menus.last['items'] as List<dynamic>)
          .whereType<Map<dynamic, dynamic>>()
          .toList();
      final showItem = latestItems.firstWhere((item) => item['key'] == 'show');
      expect(showItem['label'], 'Show Window');
      final startAllItem = latestItems.firstWhere(
        (item) => item['key'] == 'start_all',
      );
      expect(startAllItem['label'], 'Start All Agents (2)');

      // Creating a second instance before disposing the first must not null out the newer instance.
      final replacement = DesktopService(appState);
      expect(DesktopService.instance, same(replacement));
      await desktop.dispose();
      expect(DesktopService.instance, same(replacement));

      // Disposing the active instance clears static DesktopService.instance and ignores later events.
      final callsBeforeDispose = menuCallCount;
      await replacement.dispose();
      expect(DesktopService.instance, isNull);
      appState.toggleLocale();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      expect(menuCallCount, callsBeforeDispose);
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
          providers: [
            ChangeNotifierProvider<AppState>.value(value: appState),
          ],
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
          home: Scaffold(
            body: AgentEditDialog(onSave: (_) {}),
          ),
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

  testWidgets(
    'DesktopService recovers from transient tray exceptions and folds changes during setIcon',
    (WidgetTester tester) async {
      addTearDown(() => AppI18n().setLocale('zh'));
      AppI18n().setLocale('zh');

      const trayChannel = MethodChannel('tray_manager');
      const windowChannel = MethodChannel('window_manager');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      final tooltips = <String>[];
      final menus = <Map<dynamic, dynamic>>[];
      Completer<void>? blockIcon;
      Completer<void>? blockThrowingMenu;
      var failNextMenu = false;
      var menuAttempts = 0;

      messenger.setMockMethodCallHandler(windowChannel, (call) async {
        if (call.method == 'waitUntilReadyToShow') return null;
        return true;
      });
      messenger.setMockMethodCallHandler(trayChannel, (call) async {
        if (call.method == 'setIcon') {
          if (blockIcon != null) {
            await blockIcon.future;
          }
        } else if (call.method == 'setToolTip') {
          tooltips.add((call.arguments as Map)['toolTip'] as String);
        } else if (call.method == 'setContextMenu') {
          menuAttempts++;
          if (blockThrowingMenu != null) {
            final pending = blockThrowingMenu!;
            blockThrowingMenu = null;
            await pending.future;
            throw PlatformException(code: 'tray_busy', message: 'busy');
          }
          if (failNextMenu) {
            failNextMenu = false;
            throw PlatformException(code: 'tray_busy', message: 'busy');
          }
          menus.add((call.arguments as Map)['menu'] as Map<dynamic, dynamic>);
        }
        return true;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(trayChannel, null);
        messenger.setMockMethodCallHandler(windowChannel, null);
      });

      final appState = await createTestAppState();
      addTearDown(appState.dispose);

      // Case 1: State mutates while init() awaits setIcon -> folded into a single apply (no duplicate menu IPC).
      final desktop = DesktopService(appState);
      addTearDown(desktop.dispose);
      blockIcon = Completer<void>();
      final initFuture = desktop.init();
      await tester.pump();
      appState.toggleLocale(); // zh -> en during setIcon await
      blockIcon.complete();
      await initFuture;
      expect(menuAttempts, 1);
      expect(tooltips.length, 1);
      expect(tooltips.last, contains('agents running'));

      // Case 2: setToolTip succeeds for zh, setContextMenu throws while state bounces back to en ->
      // iteration 2 must re-apply BOTH tooltip and menu in en (no stale zh tooltip).
      final throwingMenuGate = Completer<void>();
      blockThrowingMenu = throwingMenuGate;
      appState.toggleLocale(); // en -> zh (starts iteration 1)
      await tester.pump();
      expect(tooltips.last, contains('节点运行中'));
      appState.toggleLocale(); // zh -> en while iteration 1's setContextMenu is awaiting
      throwingMenuGate.complete();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      expect(tooltips.last, contains('agents running'));
      final recoveredItems = (menus.last['items'] as List<dynamic>)
          .whereType<Map<dynamic, dynamic>>()
          .toList();
      expect(
        recoveredItems.firstWhere((item) => item['key'] == 'show')['label'],
        'Show Window',
      );

      // Case 3: Isolated transient exception on en -> zh without concurrent change must NOT
      // poison _lastAppliedSnapshot, so the next AppState notification retries and succeeds.
      failNextMenu = true;
      appState.toggleLocale(); // en -> zh (setContextMenu throws!)
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      final menusBeforeRetry = menus.length;
      // Trigger an unrelated AppState notification (locale is STILL zh); tray must retry applying zh!
      appState.setTabIndex(1);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      expect(menus.length, menusBeforeRetry + 1);
      final retriedItems = (menus.last['items'] as List<dynamic>)
          .whereType<Map<dynamic, dynamic>>()
          .toList();
      expect(
        retriedItems.firstWhere((item) => item['key'] == 'show')['label'],
        '显示主窗口',
      );
    },
  );

  testWidgets(
    'DesktopService keeps tray tooltip and menu locale in sync across setToolTip/setContextMenu bounce',
    (WidgetTester tester) async {
      addTearDown(() => AppI18n().setLocale('zh'));
      AppI18n().setLocale('zh');

      const trayChannel = MethodChannel('tray_manager');
      const windowChannel = MethodChannel('window_manager');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      final tooltips = <String>[];
      final menus = <Map<dynamic, dynamic>>[];
      Completer<void>? tooltipEntered;
      Completer<void>? releaseToolTip;
      Completer<void>? menuEntered;
      Completer<void>? releaseMenu;

      String menuLabel(Map<dynamic, dynamic> menu, String key) {
        final items = (menu['items'] as List<dynamic>)
            .whereType<Map<dynamic, dynamic>>();
        return items.firstWhere((item) => item['key'] == key)['label']
            as String;
      }

      messenger.setMockMethodCallHandler(windowChannel, (call) async {
        if (call.method == 'waitUntilReadyToShow') return null;
        return true;
      });
      messenger.setMockMethodCallHandler(trayChannel, (call) async {
        if (call.method == 'setToolTip') {
          tooltips.add((call.arguments as Map)['toolTip'] as String);
          final entered = tooltipEntered;
          final gate = releaseToolTip;
          if (entered != null && !entered.isCompleted) {
            tooltipEntered = null;
            releaseToolTip = null;
            entered.complete();
            if (gate != null) {
              await gate.future;
            }
          }
        } else if (call.method == 'setContextMenu') {
          menus.add((call.arguments as Map)['menu'] as Map<dynamic, dynamic>);
          final entered = menuEntered;
          final gate = releaseMenu;
          if (entered != null && !entered.isCompleted) {
            menuEntered = null;
            releaseMenu = null;
            entered.complete();
            if (gate != null) {
              await gate.future;
            }
          }
        }
        return true;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(trayChannel, null);
        messenger.setMockMethodCallHandler(windowChannel, null);
      });

      final appState = await createTestAppState();
      addTearDown(appState.dispose);

      final desktop = DesktopService(appState);
      addTearDown(desktop.dispose);
      await desktop.init();
      expect(tooltips.length, 1);
      expect(menus.length, 1);

      // Reproduce the zh -> en (during setToolTip) -> zh (during setContextMenu) bounce:
      // tooltip and menu (including signal-running items) must both come from the
      // captured zh snapshot and end up consistently in zh.
      final bounceTooltipEntered = Completer<void>();
      final bounceToolTipGate = Completer<void>();
      final bounceMenuEntered = Completer<void>();
      final bounceMenuGate = Completer<void>();
      tooltipEntered = bounceTooltipEntered;
      releaseToolTip = bounceToolTipGate;
      menuEntered = bounceMenuEntered;
      releaseMenu = bounceMenuGate;

      appState.signalState.status = ProcessStatus.running;
      appState.addProfile(
        AgentProfile(id: 'bounce_node', name: 'Bounce', nodeId: 'bounce'),
      );
      await bounceTooltipEntered.future;
      final tooltipDuringBounce = tooltips.last;

      appState.toggleLocale(); // zh -> en while setToolTip is awaiting
      expect(AppI18n().currentLocale, 'en');
      bounceToolTipGate.complete();

      await bounceMenuEntered.future;
      final menuShowDuringBounce = menuLabel(menus.last, 'show');
      final menuStartAllDuringBounce = menuLabel(menus.last, 'start_all');
      final menuOpenWebDuringBounce = menuLabel(menus.last, 'open_web');

      appState.toggleLocale(); // en -> zh while setContextMenu is awaiting
      expect(AppI18n().currentLocale, 'zh');
      bounceMenuGate.complete();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();

      expect(tooltipDuringBounce, contains('节点运行中 | 信令服务在线'));
      expect(menuShowDuringBounce, '显示主窗口');
      expect(menuStartAllDuringBounce, '启动全部穿透节点 (2 个)');
      expect(menuOpenWebDuringBounce, '打开 Web 门户控制台');
      expect(tooltips.length, 2);
      expect(menus.length, 2);
      expect(tooltips.last, contains('节点运行中 | 信令服务在线'));
      expect(menuLabel(menus.last, 'show'), '显示主窗口');
      expect(menuLabel(menus.last, 'start_all'), '启动全部穿透节点 (2 个)');
      expect(menuLabel(menus.last, 'open_web'), '打开 Web 门户控制台');
      expect(menuLabel(menus.last, 'exit'), '退出程序');

      // Also verify a non-bouncing zh -> en toggle during setToolTip keeps pass 3
      // internally consistent in zh and replays pass 4 cleanly in en.
      final stayEnTooltipEntered = Completer<void>();
      final stayEnToolTipGate = Completer<void>();
      tooltipEntered = stayEnTooltipEntered;
      releaseToolTip = stayEnToolTipGate;
      appState.addProfile(
        AgentProfile(id: 'stay_en_node', name: 'StayEn', nodeId: 'stay-en'),
      );
      await stayEnTooltipEntered.future;
      appState.toggleLocale(); // zh -> en during setToolTip (stays en)
      stayEnToolTipGate.complete();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();

      expect(tooltips.length, 4);
      expect(menus.length, 4);
      expect(tooltips.last, contains('agents running | Signal online'));
      expect(menuLabel(menus.last, 'show'), 'Show Window');
      expect(menuLabel(menus.last, 'start_all'), 'Start All Agents (3)');
      expect(menuLabel(menus.last, 'open_web'), 'Open Web Portal');
      expect(menuLabel(menus.last, 'exit'), 'Exit');

      // Invariant: no applied (tooltip, menu) pair may ever disagree on locale.
      final chinesePattern = RegExp(r'[\u4e00-\u9fff]');
      for (var i = 0; i < tooltips.length; i++) {
        final tooltipIsEn = tooltips[i].contains('agents running');
        final tooltipIsZh = tooltips[i].contains('节点运行中');
        expect(tooltipIsEn != tooltipIsZh, isTrue);
        final items = (menus[i]['items'] as List<dynamic>)
            .whereType<Map<dynamic, dynamic>>()
            .where((item) => item['type'] != 'separator')
            .toList();
        expect(items.length, greaterThanOrEqualTo(6));
        for (final item in items) {
          final label = item['label'] as String? ?? '';
          expect(
            chinesePattern.hasMatch(label),
            tooltipIsZh,
            reason:
                'Tray tooltip and menu item "${item['key']}" ($label) diverged at pass $i',
          );
        }
      }
    },
  );

  testWidgets(
    'DesktopService applies Linux tray context menu when setToolTip is unimplemented',
    (WidgetTester tester) async {
      addTearDown(() => AppI18n().setLocale('zh'));
      AppI18n().setLocale('zh');

      const trayChannel = MethodChannel('tray_manager');
      const windowChannel = MethodChannel('window_manager');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      var iconAttempts = 0;
      var tooltipAttempts = 0;
      var popUpAttempts = 0;
      final menus = <Map<dynamic, dynamic>>[];

      String menuLabel(Map<dynamic, dynamic> menu, String key) {
        final items = (menu['items'] as List<dynamic>)
            .whereType<Map<dynamic, dynamic>>();
        return items.firstWhere((item) => item['key'] == key)['label']
            as String;
      }

      messenger.setMockMethodCallHandler(windowChannel, (call) async {
        if (call.method == 'waitUntilReadyToShow') return null;
        return true;
      });
      // Mirror tray_manager-0.2.4/linux/tray_manager_plugin.cc:
      // setIcon and setContextMenu are implemented; setToolTip and popUpContextMenu are not.
      messenger.setMockMethodCallHandler(trayChannel, (call) async {
        if (call.method == 'setIcon') {
          iconAttempts++;
          return true;
        } else if (call.method == 'setContextMenu') {
          menus.add((call.arguments as Map)['menu'] as Map<dynamic, dynamic>);
          return true;
        } else if (call.method == 'setToolTip') {
          tooltipAttempts++;
          throw MissingPluginException(
            'No implementation found for method setToolTip on channel tray_manager',
          );
        } else if (call.method == 'popUpContextMenu') {
          popUpAttempts++;
          throw MissingPluginException(
            'No implementation found for method popUpContextMenu on channel tray_manager',
          );
        }
        return true;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(trayChannel, null);
        messenger.setMockMethodCallHandler(windowChannel, null);
      });

      final appState = await createTestAppState();
      addTearDown(appState.dispose);

      final desktop = DesktopService(appState);
      addTearDown(desktop.dispose);
      await desktop.init();

      expect(iconAttempts, 1);
      expect(tooltipAttempts, 1);
      expect(menus.length, 1);
      expect(menuLabel(menus.last, 'show'), '显示主窗口');

      // Snapshot must be recorded after setContextMenu succeeds, so unrelated
      // AppState notifications do not trigger redundant IPC.
      appState.setTabIndex(1);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expect(menus.length, 1);
      expect(tooltipAttempts, 1);

      // Subsequent real state changes update the menu directly without retrying
      // the unsupported setToolTip method.
      appState.toggleLocale();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expect(tooltipAttempts, 1);
      expect(menus.length, 2);
      expect(menuLabel(menus.last, 'show'), 'Show Window');

      // Right-click menu popup must also tolerate MissingPluginException gracefully.
      await expectLater(desktop.onTrayIconRightMouseDown(), completes);
      expect(popUpAttempts, 1);
    },
  );

  testWidgets(
    'DesktopService recovers from setToolTip PlatformException and aborts cleanly on dispose mid-IPC',
    (WidgetTester tester) async {
      addTearDown(() => AppI18n().setLocale('zh'));
      AppI18n().setLocale('zh');

      const trayChannel = MethodChannel('tray_manager');
      const windowChannel = MethodChannel('window_manager');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      final tooltips = <String>[];
      final menus = <Map<dynamic, dynamic>>[];
      Completer<void>? iconEntered;
      Completer<void>? releaseIcon;
      Completer<void>? tooltipEntered;
      Completer<void>? releaseToolTip;
      var failNextToolTip = false;
      var failGatedToolTip = false;

      String menuLabel(Map<dynamic, dynamic> menu, String key) {
        final items = (menu['items'] as List<dynamic>)
            .whereType<Map<dynamic, dynamic>>();
        return items.firstWhere((item) => item['key'] == key)['label']
            as String;
      }

      messenger.setMockMethodCallHandler(windowChannel, (call) async {
        if (call.method == 'waitUntilReadyToShow') return null;
        return true;
      });
      messenger.setMockMethodCallHandler(trayChannel, (call) async {
        if (call.method == 'setIcon') {
          final entered = iconEntered;
          final gate = releaseIcon;
          if (entered != null && !entered.isCompleted) {
            iconEntered = null;
            releaseIcon = null;
            entered.complete();
            if (gate != null) {
              await gate.future;
            }
          }
        } else if (call.method == 'setToolTip') {
          final entered = tooltipEntered;
          final gate = releaseToolTip;
          if (entered != null && !entered.isCompleted) {
            tooltipEntered = null;
            releaseToolTip = null;
            final shouldThrow = failGatedToolTip;
            failGatedToolTip = false;
            entered.complete();
            if (gate != null) {
              await gate.future;
            }
            if (shouldThrow) {
              throw PlatformException(code: 'tray_busy', message: 'busy');
            }
          } else if (failNextToolTip) {
            failNextToolTip = false;
            throw PlatformException(code: 'tray_busy', message: 'busy');
          }
          tooltips.add((call.arguments as Map)['toolTip'] as String);
        } else if (call.method == 'setContextMenu') {
          menus.add((call.arguments as Map)['menu'] as Map<dynamic, dynamic>);
        }
        return true;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(trayChannel, null);
        messenger.setMockMethodCallHandler(windowChannel, null);
      });

      final appState = await createTestAppState();
      addTearDown(appState.dispose);

      // Case 1: dispose() while init() awaits setIcon skips setToolTip and setContextMenu.
      final disposedDuringIcon = DesktopService(appState);
      final iconEnter = Completer<void>();
      final iconGate = Completer<void>();
      iconEntered = iconEnter;
      releaseIcon = iconGate;
      final abortedInit = disposedDuringIcon.init();
      await iconEnter.future;
      await disposedDuringIcon.dispose();
      iconGate.complete();
      await abortedInit;
      expect(tooltips, isEmpty);
      expect(menus, isEmpty);

      // Case 2: setToolTip throws PlatformException mid-bounce (zh -> en -> zh);
      // failed en pass must not apply menu, and replay must repair both tooltip & menu in zh.
      final desktop = DesktopService(appState);
      addTearDown(desktop.dispose);
      await desktop.init();
      expect(tooltips.length, 1);
      expect(menus.length, 1);

      final bounceEnter = Completer<void>();
      final bounceGate = Completer<void>();
      tooltipEntered = bounceEnter;
      releaseToolTip = bounceGate;
      failGatedToolTip = true;
      appState.toggleLocale(); // zh -> en
      await bounceEnter.future;
      appState.toggleLocale(); // en -> zh while setToolTip is suspended
      bounceGate.complete();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();

      // Pass 1 threw before recording tooltip/menu; pass 2 re-applied zh because
      // _lastAppliedSnapshot was invalidated to null.
      expect(tooltips.length, 2);
      expect(menus.length, 2);
      expect(tooltips.last, contains('节点运行中'));
      expect(menuLabel(menus.last, 'show'), '显示主窗口');

      // Case 3: Isolated transient setToolTip PlatformException without concurrent change
      // invalidates _lastAppliedSnapshot so the next notification repairs both tooltip & menu.
      failNextToolTip = true;
      appState.toggleLocale(); // zh -> en (throws in setToolTip)
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expect(tooltips.length, 2);
      expect(menus.length, 2);

      appState.setTabIndex(2); // unrelated notification triggers repair in en
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expect(tooltips.length, 3);
      expect(menus.length, 3);
      expect(tooltips.last, contains('agents running'));
      expect(menuLabel(menus.last, 'show'), 'Show Window');

      // Case 4: dispose() while setToolTip is suspended must never invoke setContextMenu.
      final disposeEnter = Completer<void>();
      final disposeGate = Completer<void>();
      tooltipEntered = disposeEnter;
      releaseToolTip = disposeGate;
      appState.toggleLocale(); // en -> zh
      await disposeEnter.future;
      await desktop.dispose();
      disposeGate.complete();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();

      expect(menus.length, 3);
      appState.toggleLocale();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expect(menus.length, 3);
    },
  );

  testWidgets(
    'ConfigExportDialog enforces sanitized default, plaintext risk gate, passphrase rules, and POSIX 0600 reporting',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      AppI18n().setLocale('zh');

      final appState = await createTestAppState();
      addTearDown(appState.dispose);
      appState.updateProfile(
        appState.profiles.single.copyWith(
          accessSecret: 'widget-visitor-secret',
          signalSecret: 'widget-cluster-secret-0123456789',
          customBinaryPath: '/local/only/agent',
        ),
      );
      appState.addProfile(
        AgentProfile(
          id: 'second_agent',
          name: 'Second NAS',
          nodeId: 'second-nas',
          accessSecret: 'second-secret',
        ),
      );
      appState.recordIssuedShare(
        IssuedShareRecord(
          id: 'widget-share-jti',
          profileId: 'default_home',
          nodeId: 'homeserver',
          url: 'https://portal.example.com/#homeserver?pk=abc&cap=secret',
          createdAt: DateTime.utc(2026, 12, 10),
          expiresAt: DateTime.utc(2026, 12, 20),
        ),
      );

      final savedFiles = <({String fileName, String content})>[];
      var chmodResult = true;

      late BuildContext hostContext;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                hostContext = ctx;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      // 1. Default sanitized export succeeds immediately without leaking secrets/shares/paths
      final sanitizedFuture = showConfigExportDialog(
        hostContext,
        state: appState,
        kind: ConfigExportKind.fullBundle,
        saveFile: ({required dialogTitle, required fileName, required bytes}) async {
          savedFiles.add((fileName: fileName, content: utf8.decode(bytes)));
          return Uri.file('/tmp/$fileName');
        },
      );
      await tester.pumpAndSettle();

      final exportBtnFinder = find.widgetWithText(FilledButton, '下一步并保存');
      expect(tester.widget<FilledButton>(exportBtnFinder).onPressed, isNotNull);
      await tester.tap(exportBtnFinder);
      await tester.pumpAndSettle();
      expect(await sanitizedFuture, isTrue);
      expect(savedFiles.last.fileName, 'webrtc_gateway_full_config.json');
      expect(savedFiles.last.content, isNot(contains('widget-visitor-secret')));
      expect(savedFiles.last.content, isNot(contains('widget-share-jti')));
      expect(savedFiles.last.content, isNot(contains('/local/only/agent')));

      // 2. Plaintext with credentials disables Export until risk checkbox is checked,
      //    and honestly reports chmod 600 failure on POSIX
      ScaffoldMessenger.of(hostContext).clearSnackBars();
      await tester.pumpAndSettle();
      chmodResult = false;
      final plainFuture = showConfigExportDialog(
        hostContext,
        state: appState,
        kind: ConfigExportKind.fullBundle,
        applyPosixPermissions: (_) async => chmodResult,
        saveFile: ({required dialogTitle, required fileName, required bytes}) async {
          savedFiles.add((fileName: fileName, content: utf8.decode(bytes)));
          return Uri.file('/tmp/$fileName');
        },
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('明文含凭据导出（高风险）'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(exportBtnFinder).onPressed, isNull);

      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(exportBtnFinder).onPressed, isNotNull);

      await tester.tap(exportBtnFinder);
      await tester.pumpAndSettle();
      expect(await plainFuture, isTrue);
      expect(savedFiles.last.content, contains('widget-visitor-secret'));
      expect(savedFiles.last.content, isNot(contains('widget-share-jti')));
      expect(savedFiles.last.content, isNot(contains('/local/only/agent')));
      if (!Platform.isWindows) {
        expect(find.textContaining('未能自动设置 0600 权限'), findsOneWidget);
      }

      // 2b. Plaintext with credentials + chmod 600 success reports 0600 applied on POSIX
      if (!Platform.isWindows) {
        ScaffoldMessenger.of(hostContext).clearSnackBars();
        await tester.pumpAndSettle();
        final sigPlainFuture = showConfigExportDialog(
          hostContext,
          state: appState,
          kind: ConfigExportKind.signalYaml,
          applyPosixPermissions: (_) async => true,
          saveFile: ({required dialogTitle, required fileName, required bytes}) async {
            savedFiles.add((fileName: fileName, content: utf8.decode(bytes)));
            return Uri.file('/tmp/$fileName');
          },
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('明文含凭据导出（高风险）'));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(CheckboxListTile));
        await tester.pumpAndSettle();
        await tester.tap(exportBtnFinder);
        await tester.pumpAndSettle();
        expect(await sigPlainFuture, isTrue);
        expect(savedFiles.last.fileName, 'server.yaml');
        expect(find.textContaining('已设 0600 权限'), findsOneWidget);
      }

      // 3. Encrypted migration bundle validates passphrase (short, spaces, mismatch) before encrypting
      ScaffoldMessenger.of(hostContext).clearSnackBars();
      await tester.pumpAndSettle();
      final encFuture = showConfigExportDialog(
        hostContext,
        state: appState,
        kind: ConfigExportKind.fullBundle,
        kdfParams: Argon2idParams.fastTestParams,
        saveFile: ({required dialogTitle, required fileName, required bytes}) async {
          savedFiles.add((fileName: fileName, content: utf8.decode(bytes)));
          return Uri.file('/tmp/$fileName');
        },
      );
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('口令加密迁移包'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(exportBtnFinder).onPressed, isNull);

      final passField = find.byType(TextField).first;
      final confirmField = find.byType(TextField).last;

      // Too short
      await tester.enterText(passField, 'short7!');
      await tester.enterText(confirmField, 'short7!');
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(exportBtnFinder).onPressed, isNull);
      expect(find.textContaining('至少需要 8'), findsOneWidget);

      // Leading space rejected
      await tester.enterText(passField, ' validpass99');
      await tester.enterText(confirmField, ' validpass99');
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(exportBtnFinder).onPressed, isNull);
      expect(find.textContaining('首尾不能包含空白'), findsOneWidget);

      // Mismatch rejected
      await tester.enterText(passField, 'StrongPass-2026!');
      await tester.enterText(confirmField, 'StrongPass-9999!');
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(exportBtnFinder).onPressed, isNull);
      expect(find.textContaining('两次输入的口令不一致'), findsOneWidget);

      // Matching valid passphrase enables export and produces valid decryptable .enc.json
      await tester.enterText(confirmField, 'StrongPass-2026!');
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(exportBtnFinder).onPressed, isNotNull);

      await tester.tap(exportBtnFinder);
      bool? encSaved;
      unawaited(encFuture.then((v) => encSaved = v));
      for (var i = 0; i < 100 && encSaved == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(encSaved, isTrue);
      expect(savedFiles.last.fileName, 'webrtc_gateway_backup.enc.json');
      final decrypted = await tester.runAsync(
        () => ConfigCryptoService.decryptBundleJson(
          savedFiles.last.content,
          'StrongPass-2026!',
        ),
      );
      expect(decrypted!['version'], 3);
      expect(jsonEncode(decrypted), contains('widget-visitor-secret'));

      // 4. agentYaml mode shows inline node dropdown when multiple profiles exist
      ScaffoldMessenger.of(hostContext).clearSnackBars();
      await tester.pumpAndSettle();
      final yamlFuture = showConfigExportDialog(
        hostContext,
        state: appState,
        kind: ConfigExportKind.agentYaml,
        saveFile: ({required dialogTitle, required fileName, required bytes}) async {
          savedFiles.add((fileName: fileName, content: utf8.decode(bytes)));
          return Uri.file('/tmp/$fileName');
        },
      );
      await tester.pumpAndSettle();
      expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Second NAS (second-nas)').last);
      await tester.pumpAndSettle();
      await tester.tap(exportBtnFinder);
      await tester.pumpAndSettle();
      expect(await yamlFuture, isTrue);
      expect(savedFiles.last.fileName, 'agent.second-nas.yaml');
      expect(savedFiles.last.content, contains('second-nas'));
    },
  );

  testWidgets(
    'importConfigWithDialog retries wrong passphrase in place and exits silently on cancel',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      AppI18n().setLocale('zh');

      final tempDir = Directory.systemTemp.createTempSync('wg_widget_imp_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final srcRepo = ConfigRepository(inMemory: true);
      await srcRepo.init();
      srcRepo.updateProfile(
        srcRepo.profiles.single.copyWith(accessSecret: 'restored-by-dialog'),
      );
      final encPath = p.join(tempDir.path, 'mig.enc.json');
      await tester.runAsync(() async {
        final encJson = await srcRepo.exportEncryptedBundleJson(
          'Right-Pass-2026!',
          kdfParams: Argon2idParams.fastTestParams,
        );
        await File(encPath).writeAsString(encJson);
      });

      final appState = await createTestAppState();
      addTearDown(appState.dispose);

      Future<void> pumpUntilFound(Finder finder, {int maxSteps = 60}) async {
        for (var i = 0; i < maxSteps; i++) {
          if (finder.evaluate().isNotEmpty) return;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await tester.pumpAndSettle();
        }
      }

      late BuildContext hostContext;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                hostContext = ctx;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      // 1. Silent cancel: no SnackBar, no onImported callback, no state change
      var importedCallbacks = 0;
      var cancelDone = false;
      Map<String, dynamic>? cancelResult;
      unawaited(
        importConfigWithDialog(
          hostContext,
          appState,
          pickFilePath: () async => encPath,
          onImported: () => importedCallbacks++,
        ).then((res) {
          cancelResult = res;
          cancelDone = true;
        }),
      );
      await pumpUntilFound(find.text('解密加密迁移包'));
      expect(find.text('解密加密迁移包'), findsOneWidget);
      await tester.tap(find.text(AppI18n().t('common_cancel')));
      for (var i = 0; i < 60 && !cancelDone; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(cancelDone, isTrue);
      expect(cancelResult, isNull);
      expect(importedCallbacks, 0);
      expect(find.byType(SnackBar), findsNothing);
      expect(appState.profiles.single.accessSecret, isEmpty);

      // 2. Wrong passphrase -> re-prompts in place without re-picking file -> right passphrase succeeds
      var pickCalls = 0;
      var retryDone = false;
      Map<String, dynamic>? result;
      unawaited(
        importConfigWithDialog(
          hostContext,
          appState,
          pickFilePath: () async {
            pickCalls++;
            return encPath;
          },
          onImported: () => importedCallbacks++,
        ).then((res) {
          result = res;
          retryDone = true;
        }),
      );
      await pumpUntilFound(find.text('解密加密迁移包'));
      expect(pickCalls, 1);

      await tester.enterText(find.byType(TextField), 'Wrong-Pass-1111!');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '解密并导入'));
      await pumpUntilFound(find.textContaining('口令不正确'));

      // Still prompted for passphrase with error message; file picker NOT invoked a second time
      expect(pickCalls, 1);
      expect(find.textContaining('口令不正确'), findsOneWidget);
      expect(appState.profiles.single.accessSecret, isEmpty);

      await tester.enterText(find.byType(TextField), 'Right-Pass-2026!');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '解密并导入'));
      for (var i = 0; i < 100 && !retryDone; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(retryDone, isTrue);
      expect(result, isNotNull);
      expect(result!['encrypted'], isTrue);
      expect(importedCallbacks, 1);
      expect(appState.profiles.single.accessSecret, 'restored-by-dialog');
      expect(find.textContaining('已解密迁移包'), findsOneWidget);

      // 3. Active process guard blocks BEFORE opening file picker
      ScaffoldMessenger.of(hostContext).clearSnackBars();
      await tester.pumpAndSettle();
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final busyRepo = ConfigRepository(inMemory: true);
      await busyRepo.init();
      final busyBm = BinaryManager(prefs, disableProcessProbe: true);
      final busyState = AppState(
        configRepo: busyRepo,
        binaryManager: busyBm,
        supervisor: _ActiveAgentSupervisor(
          busyBm,
          null,
          forceActiveProcesses: true,
        ),
        metricsService: MetricsService(),
        diagnosticService: DiagnosticService(),
        enableAutoWizard: false,
      );
      addTearDown(busyState.dispose);

      var busyPickCalls = 0;
      final busyRes = await importConfigWithDialog(
        hostContext,
        busyState,
        pickFilePath: () async {
          busyPickCalls++;
          return encPath;
        },
      );
      await tester.pumpAndSettle();
      expect(busyRes, isNull);
      expect(busyPickCalls, 0);
      expect(find.textContaining('请先停止所有运行中的穿透节点和信令服务'), findsOneWidget);
    },
  );

  testWidgets(
    'MainWindow suppresses first-run wizard on load error, shows banner, resets via Settings, and renders protection modes',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      AppI18n().setLocale('zh');

      final tempDir = Directory.systemTemp.createTempSync('wg_widget_banner_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      // Write a DPAPI-protected file and open with NoopSecretProtector -> triggers read-only lock
      late ConfigRepository lockedRepo;
      await tester.runAsync(() async {
        final cfgFile = File(p.join(tempDir.path, 'webrtc_gateway_config.json'));
        await cfgFile.writeAsString(
          jsonEncode({
            'version': 3,
            'agents': <Object>[],
            'protected_secrets': {'scheme': 'windows-dpapi-v1', 'blob': 'AAAA'},
          }),
        );
        lockedRepo = ConfigRepository(
          baseDirOverride: tempDir,
          secretProtector: const NoopSecretProtector(),
        );
        await lockedRepo.init();
      });
      expect(lockedRepo.isWriteDisabled, isTrue);
      expect(lockedRepo.lastLoadError, isNotNull);

      final lockedState = await createTestAppState(
        enableAutoWizard: true,
        configRepoOverride: lockedRepo,
      );
      addTearDown(lockedState.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppState>.value(value: lockedState),
          ],
          child: const WebRTCGatewayApp(),
        ),
      );
      await tester.pumpAndSettle();

      // First-run wizard must NOT auto-open when config failed to load
      expect(find.byType(SetupWizardDialog), findsNothing);
      expect(find.textContaining('已进入只读保护'), findsOneWidget);
      expect(find.text('前往设置修复'), findsOneWidget);

      // Click banner action to navigate to SettingsView
      await tester.tap(find.text('前往设置修复'));
      await tester.pumpAndSettle();

      // Portable mode shows '便携模式（明文）' and preserves unique '便携免安装' chip for E2E-1
      expect(find.textContaining('便携免安装'), findsOneWidget);
      final portableBadge = find.text('便携模式（明文）');
      await tester.ensureVisible(portableBadge);
      expect(portableBadge, findsOneWidget);

      // Click Backup & Reset Config and confirm
      final resetBtn = find.text('保留备份并重置配置');
      await tester.ensureVisible(resetBtn);
      await tester.tap(resetBtn);
      await tester.pumpAndSettle();
      expect(find.text('确认备份并重置'), findsOneWidget);

      await tester.tap(find.text('确认备份并重置'));
      for (
        var i = 0;
        i < 100 && find.textContaining('已进入只读保护').evaluate().isNotEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pumpAndSettle();
      }
      await tester.pumpAndSettle();

      expect(lockedState.isConfigWriteDisabled, isFalse);
      expect(lockedState.configRepo.lastLoadError, isNull);
      expect(find.textContaining('已进入只读保护'), findsNothing);
      expect(
        tempDir
            .listSync()
            .whereType<File>()
            .where((f) => p.basename(f.path).contains('.unreadable-')),
        isNotEmpty,
      );

      // Active DPAPI protector renders Windows DPAPI badge & Ed25519 boundary note
      final dpapiRepo = ConfigRepository(
        inMemory: true,
        secretProtector: _WidgetTestDpapiProtector(),
      );
      await dpapiRepo.init();
      final dpapiState = await createTestAppState(configRepoOverride: dpapiRepo);
      addTearDown(dpapiState.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppState>.value(value: dpapiState),
          ],
          child: const MaterialApp(home: Scaffold(body: SettingsView())),
        ),
      );
      await tester.pumpAndSettle();
      final dpapiBadge = find.text('Windows DPAPI（本机用户加密）');
      await tester.ensureVisible(dpapiBadge);
      expect(dpapiBadge, findsOneWidget);
      expect(find.textContaining('Ed25519 身份私钥'), findsOneWidget);

      // Plain inMemory state never falsely claims Windows DPAPI
      final memState = await createTestAppState();
      addTearDown(memState.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppState>.value(value: memState),
          ],
          child: const MaterialApp(home: Scaffold(body: SettingsView())),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Windows DPAPI（本机用户加密）'), findsNothing);
    },
  );

  testWidgets(
    'Adversarial UI: narrow viewport + 1.5x scale has zero overflow, saveFile errors & unmount chmod 600 are handled, failed reset/import save reports error honestly, and non-signal import preserves Signal form edits',
    (WidgetTester tester) async {
      // Legal minimum desktop window size (840x560) + 1.5x custom DPI scale + English locale
      tester.view.physicalSize = const Size(840, 560);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      AppI18n().setLocale('en');

      final tempDir = Directory.systemTemp.createTempSync('wg_widget_adv_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final failingProtector = _WidgetTestDpapiProtector(failProtect: true);
      late ConfigRepository lockedRepo;
      await tester.runAsync(() async {
        final cfgFile = File(p.join(tempDir.path, 'webrtc_gateway_config.json'));
        await cfgFile.writeAsString(
          jsonEncode({
            'version': 3,
            'agents': <Object>[],
            // Missing protected_secrets while DPAPI is active -> read-only lock
          }),
        );
        lockedRepo = ConfigRepository(
          baseDirOverride: tempDir,
          secretProtector: failingProtector,
        );
        await lockedRepo.init();
      });
      lockedRepo.settings.locale = 'en';
      lockedRepo.settings.autoDpi = false;
      lockedRepo.settings.customDpiScale = 1.5;

      final lockedState = await createTestAppState(
        enableAutoWizard: false,
        configRepoOverride: lockedRepo,
      );
      addTearDown(lockedState.dispose);

      // 1. MainWindow error banner at 840x560 (and ultra-narrow 520x480) with 1.5x custom DPI + English must not overflow
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppState>.value(value: lockedState),
          ],
          child: const WebRTCGatewayApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Open Settings to Fix'), findsOneWidget);

      // Navigate to Settings and trigger reset when protect() fails -> must NOT show false success
      await tester.tap(find.text('Open Settings to Fix'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final resetBtn = find.text('Backup & Reset Config');
      await tester.ensureVisible(resetBtn);
      await tester.tap(resetBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Backup & Reset'));
      for (
        var i = 0;
        i < 100 && lockedState.configRepo.lastSaveError == null;
        i++
      ) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      await tester.pumpAndSettle();
      expect(lockedState.configRepo.lastSaveError, isNotNull);
      // AppSettings() defaults locale back to 'zh' on reset; SnackBar must report save failure, not success
      expect(find.textContaining('Saving is re-enabled'), findsNothing);
      expect(find.textContaining('保存功能已恢复'), findsNothing);
      expect(find.textContaining('写入磁盘失败'), findsOneWidget);

      // 2. Ultra-narrow/short viewport (520x480) + 1.5x scale (English): dialogs must not overflow
      AppI18n().setLocale('en');
      tester.view.physicalSize = const Size(520, 480);
      late BuildContext dialogHostCtx;
      await tester.pumpWidget(
        MaterialApp(
          builder: (ctx, child) => MediaQuery(
            data: MediaQuery.of(ctx).copyWith(
              textScaler: const TextScaler.linear(1.5),
            ),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                dialogHostCtx = ctx;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      final passFuture = showDecryptPassphraseDialog(
        dialogHostCtx,
        fileName: 'very_long_migration_backup_filename_2026.enc.json',
        errorText:
            'Incorrect passphrase or corrupted ciphertext. Please verify your passphrase and try again carefully.',
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text(AppI18n().t('common_cancel')));
      await tester.pumpAndSettle();
      expect(await passFuture, isNull);

      // 3. showConfigExportDialog catches saveFile errors gracefully instead of throwing
      final normalState = await createTestAppState();
      addTearDown(normalState.dispose);
      AppI18n().setLocale('en');
      final errExportFuture = showConfigExportDialog(
        dialogHostCtx,
        state: normalState,
        kind: ConfigExportKind.fullBundle,
        saveFile: ({required dialogTitle, required fileName, required bytes}) =>
            Future<Uri?>.error(const FileSystemException('Read-only filesystem')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.widgetWithText(FilledButton, 'Continue & Save'));
      await tester.pumpAndSettle();
      expect(await errExportFuture, isFalse);
      expect(find.textContaining('Read-only filesystem'), findsOneWidget);

      // 4. Plaintext export still applies POSIX chmod 600 even if widget unmounts while saveFile is open
      if (!Platform.isWindows) {
        final saveCompleter = Completer<Uri?>();
        var chmodCalled = false;
        final unmountExportFuture = showConfigExportDialog(
          dialogHostCtx,
          state: normalState,
          kind: ConfigExportKind.fullBundle,
          applyPosixPermissions: (_) async {
            chmodCalled = true;
            return true;
          },
          saveFile: ({required dialogTitle, required fileName, required bytes}) =>
              saveCompleter.future,
        );
        await tester.pumpAndSettle();
        final plainTile = find.text('Plaintext with Credentials (High Risk)');
        await tester.ensureVisible(plainTile);
        await tester.tap(plainTile);
        await tester.pumpAndSettle();
        final checkbox = find.byType(CheckboxListTile);
        await tester.ensureVisible(checkbox);
        await tester.tap(checkbox);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Continue & Save'));
        await tester.pumpAndSettle();

        // Unmount the host page before FilePicker.saveFile completes
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        saveCompleter.complete(Uri.file('/tmp/unmounted_secrets.json'));
        await tester.pumpAndSettle();
        await unmountExportFuture;
        expect(chmodCalled, isTrue);
      }

      // 5. importConfigWithDialog warns honestly when disk save fails after import
      AppI18n().setLocale('en');
      lockedState.appSettings.locale = 'en';
      tester.view.physicalSize = const Size(1024, 720);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                dialogHostCtx = ctx;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      ScaffoldMessenger.of(dialogHostCtx).clearSnackBars();
      await tester.pumpAndSettle();
      final agentYamlFile = File(p.join(tempDir.path, 'agent_only.yaml'));
      await tester.runAsync(
        () => agentYamlFile.writeAsString(
          'node_id: "imported-only"\n'
          'signal_url: "ws://127.0.0.1:8888/ws"\n'
          'target_url: "http://127.0.0.1:8080"\n',
        ),
      );
      Map<String, dynamic>? saveFailImportRes;
      var saveFailDone = false;
      unawaited(
        importConfigWithDialog(
          dialogHostCtx,
          lockedState,
          pickFilePath: () async => agentYamlFile.path,
        ).then((res) {
          saveFailImportRes = res;
          saveFailDone = true;
        }),
      );
      for (var i = 0; i < 100 && !saveFailDone; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(saveFailImportRes, isNotNull);
      expect(lockedState.configRepo.lastSaveError, isNotNull);
      expect(find.textContaining('saving to disk failed'), findsOneWidget);

      // 6. SignalServerView importing a non-signal agent.yaml must not clobber unsaved edits
      final sigState = await createTestAppState();
      addTearDown(sigState.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [ChangeNotifierProvider<AppState>.value(value: sigState)],
          child: const MaterialApp(home: Scaffold(body: SignalServerView())),
        ),
      );
      await tester.pumpAndSettle();
      final addrField = find.byType(TextFormField).first;
      await tester.enterText(addrField, '127.0.0.1:9999');
      await tester.pump();
      await tester.runAsync(() => sigState.importConfigFile(agentYamlFile.path));
      await tester.pump();
      expect(
        tester.widget<TextFormField>(addrField).controller?.text,
        '127.0.0.1:9999',
      );
      // Cancel pending 300ms debounce timer before teardown
      await tester.pump(const Duration(milliseconds: 350));
    },
  );
}
