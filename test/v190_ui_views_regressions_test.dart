import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:webrtc_gateway_gui/core/i18n.dart';
import 'package:webrtc_gateway_gui/main.dart';
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/models/issued_share_record.dart';
import 'package:webrtc_gateway_gui/models/runtime_state.dart';
import 'package:webrtc_gateway_gui/models/signal_profile.dart';
import 'package:webrtc_gateway_gui/services/binary_manager.dart';
import 'package:webrtc_gateway_gui/services/config_crypto_service.dart';
import 'package:webrtc_gateway_gui/services/config_repository.dart';
import 'package:webrtc_gateway_gui/services/desktop_service.dart';
import 'package:webrtc_gateway_gui/services/diagnostic_service.dart';
import 'package:webrtc_gateway_gui/services/gateway_share_service.dart';
import 'package:webrtc_gateway_gui/services/metrics_service.dart';
import 'package:webrtc_gateway_gui/services/process_supervisor.dart';
import 'package:webrtc_gateway_gui/state/app_state.dart';
import 'package:webrtc_gateway_gui/ui/common/config_transfer_dialogs.dart';
import 'package:webrtc_gateway_gui/ui/common/safe_file_picker.dart';
import 'package:webrtc_gateway_gui/ui/dashboard/dashboard_view.dart';
import 'package:webrtc_gateway_gui/ui/desktop_sidebar.dart';
import 'package:webrtc_gateway_gui/ui/diagnostics/diagnostics_view.dart';
import 'package:webrtc_gateway_gui/ui/logs/log_viewer_view.dart';
import 'package:webrtc_gateway_gui/ui/settings/settings_view.dart';
import 'package:webrtc_gateway_gui/ui/share/share_dialog.dart';

class _V190Supervisor extends ProcessSupervisor {
  final Set<String> runningIds = {};
  final List<String> startedAgentIds = [];
  SignalServerConfig? activeSignalOverride;
  bool shutdownCalled = false;

  _V190Supervisor(super.binaryManager);

  @override
  bool isRunning(String profileId) => runningIds.contains(profileId);

  @override
  SignalServerConfig? get activeSignalConfig => activeSignalOverride ?? super.activeSignalConfig;

  @override
  Future<bool> startAgent(AgentProfile profile, {bool isAutoRestart = false}) async {
    startedAgentIds.add(profile.id);
    runningIds.add(profile.id);
    getOrCreateState(profile.id).status = ProcessStatus.running;
    return true;
  }

  @override
  Future<ProcessResult> runAgentCommand(AgentProfile profile, List<String> extraArgs) =>
      Future<ProcessResult>.error(const GatewayShareException('Mock core rejected share command'));

  @override
  Future<void> shutdown() async {
    shutdownCalled = true;
  }
}

class _BlockingExportConfigRepo extends ConfigRepository {
  Completer<String>? exportGate;

  _BlockingExportConfigRepo() : super(inMemory: true);

  @override
  Future<String> exportEncryptedBundleJson(
    String passphrase, {
    Argon2idParams kdfParams = Argon2idParams.defaultParams,
  }) {
    final gate = exportGate;
    if (gate != null) return gate.future;
    return super.exportEncryptedBundleJson(passphrase, kdfParams: kdfParams);
  }
}

Future<({AppState state, _V190Supervisor supervisor})> _createHarness({
  ConfigRepository? repoOverride,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final repo = repoOverride ?? ConfigRepository(inMemory: true);
  await repo.init();
  final bm = BinaryManager(prefs, disableProcessProbe: true);
  final supervisor = _V190Supervisor(bm);
  final state = AppState(
    configRepo: repo,
    binaryManager: bm,
    supervisor: supervisor,
    metricsService: MetricsService(),
    diagnosticService: DiagnosticService(),
    enableAutoWizard: false,
  );
  return (state: state, supervisor: supervisor);
}

Future<void> _pumpView(
  WidgetTester tester,
  AppState state,
  Widget body, {
  Size size = const Size(1160, 720),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MultiProvider(
      providers: [ChangeNotifierProvider<AppState>.value(value: state)],
      child: MaterialApp(home: Scaffold(body: body)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() {
    AppI18n().setLocale('zh');
    SafeFilePicker.resetOverrides();
    DesktopService.openExternalUrlOverride = null;
  });

  group('[BB-02] English labels and default 1160x720 non-truncation', () {
    testWidgets('All Nodes label, 260px log search hint, and 2-line Signal registered metric', (
      WidgetTester tester,
    ) async {
      final h = await _createHarness();
      addTearDown(h.state.dispose);
      AppI18n().setLocale('en');
      expect(AppI18n().t('logs_all_nodes'), 'All Nodes');

      await _pumpView(tester, h.state, const LogViewerView());
      expect(find.text('All Nodes'), findsOneWidget);
      final searchField = tester.widget<TextField>(find.byType(TextField));
      final keyLabel = Platform.isMacOS ? '⌘F' : 'Ctrl+F';
      expect(searchField.decoration?.hintText, 'Filter logs ($keyLabel)');
      expect(tester.getSize(find.byType(TextField)).width, 260.0);

      await _pumpView(tester, h.state, const DashboardView());
      expect(tester.widget<Text>(find.text('Signal registered')).maxLines, 2);
      expect(find.text('Confirmed registrations'), findsNothing);
    });
  });

  group('[BB-03] & [BB-05] Dashboard quick-start independent dismiss & loopback init', () {
    testWidgets('survives onboardingCompleted, dismisses independently, and initializes loopback', (
      WidgetTester tester,
    ) async {
      final h = await _createHarness();
      addTearDown(h.state.dispose);
      h.state.setOnboardingCompleted(true);
      h.state.signalConfig.addr = '127.0.0.1:9444';
      h.state.syncSignalConfig();

      await _pumpView(tester, h.state, const DashboardView());
      expect(find.text('不再提示'), findsOneWidget);
      await tester.tap(find.text('不再提示'));
      await tester.pumpAndSettle();
      expect(h.state.quickStartDismissed, isTrue);
      expect(find.text('不再提示'), findsNothing);

      h.state.setQuickStartDismissed(false);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('仅本机回环体验'));
      await tester.pumpAndSettle();

      expect(h.state.signalConfig.dev, isTrue);
      expect(h.state.signalConfig.signalSecret.length, greaterThanOrEqualTo(16));
      expect(h.state.profiles.first.signalUrl, 'ws://127.0.0.1:9444/ws');
      expect(find.textContaining('ws://127.0.0.1:9444/ws'), findsOneWidget);
    });
  });

  group('[BB-04] Escape closes export and decrypt dialogs (blocked while encrypting)', () {
    testWidgets('ConfigExportDialog and _DecryptPassphraseDialog obey Esc and busy lock', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1160, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final blockingRepo = _BlockingExportConfigRepo();
      final h = await _createHarness(repoOverride: blockingRepo);
      addTearDown(h.state.dispose);

      late BuildContext hostCtx;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                hostCtx = ctx;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      final idleFuture = showDialog<ConfigExportPayload>(
        context: hostCtx,
        barrierDismissible: false,
        builder: (_) => ConfigExportDialog(state: h.state, kind: ConfigExportKind.fullBundle),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(await idleFuture, isNull);
      expect(find.byType(ConfigExportDialog), findsNothing);

      final gate = Completer<String>();
      blockingRepo.exportGate = gate;
      final busyFuture = showDialog<ConfigExportPayload>(
        context: hostCtx,
        barrierDismissible: false,
        builder: (_) => ConfigExportDialog(state: h.state, kind: ConfigExportKind.fullBundle),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('口令加密迁移包'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'StrongPass-2026!');
      await tester.enterText(find.byType(TextField).last, 'StrongPass-2026!');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '下一步并保存'));
      await tester.pump();
      expect(find.text('正在加密...'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byType(ConfigExportDialog), findsOneWidget);

      gate.complete('{"version":3}');
      await tester.pumpAndSettle();
      expect(await busyFuture, isNotNull);

      final decryptFuture = showDecryptPassphraseDialog(hostCtx, fileName: 'backup.enc.json');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(await decryptFuture, isNull);
      expect(find.text('解密加密迁移包'), findsNothing);
    });
  });

  group('[BB-06]/[BB-14]/[BB-15] & GatewayShareException ShareDialog upgrades', () {
    testWidgets('ledger pathScope, 148px QR, Scrollbars, isolated error banner, offline guard', (
      WidgetTester tester,
    ) async {
      final unprotected = AgentProfile(
        id: 'p_unprot',
        name: 'No Pass Node',
        nodeId: 'nopass',
        signalUrl: 'wss://signal.example.com/ws',
      );
      final protected = AgentProfile(
        id: 'p_prot',
        name: 'Secret Node',
        nodeId: 'secnode',
        signalUrl: 'wss://signal.example.com/ws',
        accessSecret: 'visitor-pass-123',
      );
      final h = await _createHarness();
      addTearDown(h.state.dispose);
      h.state.addProfile(unprotected);
      h.state.addProfile(protected);
      h.state.recordIssuedShare(
        IssuedShareRecord(
          id: 'cap-path-1',
          profileId: protected.id,
          nodeId: protected.nodeId,
          url: 'https://signal.example.com/#secnode?pk=1qfrCuKIGT80vTePo19iGg&cap=a.b',
          note: '文档分享',
          pathScope: '/docs',
          readOnly: true,
          createdAt: DateTime.now().toUtc(),
          expiresAt: DateTime.now().toUtc().add(const Duration(hours: 2)),
        ),
      );

      // Unprotected stopped node: offline banner shown WITHOUT Start Now button (Fail-Closed).
      await _pumpView(tester, h.state, ShareDialog(profile: unprotected));
      expect(find.textContaining('当前节点尚未运行'), findsOneWidget);
      expect(find.text('立即启动'), findsNothing);

      // Protected stopped node at 1160x720: pathScope, 148px QR, 2 Scrollbars, error banner, start.
      await _pumpView(tester, h.state, ShareDialog(profile: protected));
      expect(find.text('文档分享'), findsOneWidget);
      expect(find.textContaining('· 路径 /docs'), findsOneWidget);
      expect(find.byType(Scrollbar), findsNWidgets(2));
      expect(
        tester
            .widgetList<SizedBox>(find.byType(SizedBox))
            .where((b) => b.width == 148.0 && b.height == 148.0),
        isNotEmpty,
      );

      await tester.tap(find.text('签发链接'));
      await tester.pumpAndSettle();
      expect(find.text('Mock core rejected share command'), findsOneWidget);
      expect(
        tester.getRect(find.text(AppI18n().t('share_link_btn'))).bottom,
        lessThanOrEqualTo(tester.getRect(find.byIcon(Icons.error_outline_rounded)).top),
      );

      await tester.tap(find.byTooltip('关闭提示'));
      await tester.pumpAndSettle();
      expect(find.text('Mock core rejected share command'), findsNothing);

      await tester.tap(find.text('立即启动'));
      await tester.pumpAndSettle();
      expect(h.supervisor.startedAgentIds, contains(protected.id));
      expect(find.textContaining('当前节点尚未运行'), findsNothing);

      AppI18n().setLocale('en');
      await _pumpView(tester, h.state, ShareDialog(profile: protected));
      expect(find.textContaining('· path /docs'), findsOneWidget);
    });
  });

  group('[BB-07] & Wave 3 LogViewer pause icon and MainWindow global Ctrl+F', () {
    testWidgets('toggles pause/play icon with orange highlight and focuses search via Ctrl+F', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1160, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final h = await _createHarness();
      addTearDown(h.state.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [ChangeNotifierProvider<AppState>.value(value: h.state)],
          child: const WebRTCGatewayApp(),
        ),
      );
      await tester.pumpAndSettle();

      h.state.setTabIndex(4);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.pause_circle_outline_rounded), findsOneWidget);
      expect(find.byIcon(Icons.download_rounded), findsOneWidget);

      await tester.tap(find.byIcon(Icons.pause_circle_outline_rounded));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Icon>(find.byIcon(Icons.play_circle_outline_rounded)).color,
        Colors.orangeAccent,
      );

      final fieldFinder = find.byType(TextField);
      await tester.enterText(fieldFinder, 'hello');
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();

      final mod = Platform.isMacOS ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(mod);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(mod);
      await tester.pump();

      final tf = tester.widget<TextField>(fieldFinder);
      expect(tf.focusNode?.hasFocus, isTrue);
      expect(tf.controller?.selection, const TextSelection(baseOffset: 0, extentOffset: 5));
    });
  });

  group('[BB-08] & [BB-12] Diagnostics hint, picker titles, write error, server.yaml gate', () {
    test('formatFileWriteError translates errno 13/28/30/2 in zh and en without raw stack', () {
      AppI18n().setLocale('zh');
      final e13 = formatFileWriteError(
        const PathAccessException('/root/out.yaml', OSError('Permission denied', 13)),
      );
      expect(e13, contains('没有写入权限'));
      expect(e13, isNot(contains('PathAccessException')));
      expect(
        formatFileWriteError(const FileSystemException('full', '/tmp/a', OSError('No space', 28))),
        contains('磁盘空间不足'),
      );
      expect(
        formatFileWriteError(const FileSystemException('ro', '/ro/a', OSError('ROFS', 30))),
        contains('只读文件系统'),
      );
      expect(
        formatFileWriteError(const PathNotFoundException('/nope/a', OSError('No entry', 2))),
        contains('不存在'),
      );

      AppI18n().setLocale('en');
      final en13 = formatFileWriteError(
        const PathAccessException('/root/out.yaml', OSError('Permission denied', 13)),
      );
      expect(en13, contains('Permission denied'));
      expect(en13, isNot(contains('PathAccessException')));
    });

    testWidgets('Diagnostics hint, SafeFilePicker titles, and half-TLS server.yaml export gate', (
      WidgetTester tester,
    ) async {
      final h = await _createHarness();
      addTearDown(h.state.dispose);

      await _pumpView(tester, h.state, const DiagnosticsView(), size: const Size(1160, 820));
      final hint = tester.widget<TextField>(find.byType(TextField)).decoration?.hintText ?? '';
      expect(
        hint,
        allOf(contains('ws://'), contains('wss://'), contains('turn:'), contains('turns:')),
      );

      final capturedTitles = <String?>[];
      SafeFilePicker.pickFilesOverride =
          ({dialogTitle, type = FileType.any, allowedExtensions}) async {
            capturedTitles.add(dialogTitle);
            return const [];
          };
      SafeFilePicker.pickDirectoryOverride = ({dialogTitle}) async {
        capturedTitles.add(dialogTitle);
        return null;
      };
      SafeFilePicker.saveFileOverride = ({dialogTitle, required fileName, required bytes}) async {
        capturedTitles.add(dialogTitle);
        return null;
      };

      await SafeFilePicker.pickFiles();
      await SafeFilePicker.pickDirectory();
      await SafeFilePicker.saveFile(fileName: 'a.log', bytes: Uint8List(0));
      expect(capturedTitles, ['选择文件', '选择文件夹', '保存文件']);

      capturedTitles.clear();
      await _pumpView(tester, h.state, const SettingsView(), size: const Size(1160, 820));
      final pickButtons = find.text(AppI18n().t('common_browse'));
      await tester.ensureVisible(pickButtons.first);
      await tester.tap(pickButtons.first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(pickButtons.last);
      await tester.tap(pickButtons.last);
      await tester.pumpAndSettle();
      final importBtn = find.text('导入配置 (.yaml / .yml / .json)');
      await tester.ensureVisible(importBtn);
      await tester.tap(importBtn);
      await tester.pumpAndSettle();
      expect(capturedTitles, ['选择自定义 Agent 核心程序', '选择自定义 Signal 核心程序', '选择要导入的配置文件']);

      h.state.signalConfig
        ..signalSecret = 'valid-signal-secret-0123456789'
        ..tlsAuto = false
        ..tlsCert = '/etc/ssl/cert.pem'
        ..tlsKey = '';
      await _pumpView(
        tester,
        h.state,
        ConfigExportDialog(state: h.state, kind: ConfigExportKind.signalYaml),
      );
      expect(find.textContaining('必须成对配置'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, '下一步并保存')).onPressed,
        isNull,
      );
    });
  });

  group('[BB-09], [BB-10] & Wave 3 DesktopService bounds, timeout, restore, and open_web', () {
    testWidgets('saves bounds on resize/move/hide/shutdown, enforces timeout, restores, open_web', (
      WidgetTester tester,
    ) async {
      const trayChannel = MethodChannel('tray_manager');
      const windowChannel = MethodChannel('window_manager');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      final wmLog = <String>[];
      var visible = true;
      var minimized = false;
      var mockBounds = {'x': 120.0, 'y': 90.0, 'width': 1280.0, 'height': 800.0};
      Completer<void>? hangShow;

      messenger.setMockMethodCallHandler(windowChannel, (call) async {
        wmLog.add(call.method);
        switch (call.method) {
          case 'isFullScreen':
          case 'isMaximized':
            return false;
          case 'isMinimized':
            return minimized;
          case 'isVisible':
            return visible;
          case 'getBounds':
            return mockBounds;
          case 'hide':
            visible = false;
            return null;
          case 'restore':
            minimized = false;
            return null;
          case 'show':
            final blocker = hangShow;
            if (blocker != null) await blocker.future;
            visible = true;
            return null;
          default:
            return null;
        }
      });
      messenger.setMockMethodCallHandler(trayChannel, (_) async => true);
      addTearDown(() {
        messenger.setMockMethodCallHandler(trayChannel, null);
        messenger.setMockMethodCallHandler(windowChannel, null);
      });

      final h = await _createHarness();
      addTearDown(h.state.dispose);
      h.state.appSettings
        ..windowX = 120
        ..windowY = 90
        ..windowWidth = 1280
        ..windowHeight = 800;

      // 1. init() Completer timeout prevents deadlock when show() hangs.
      hangShow = Completer<void>();
      final stuckDesktop = DesktopService(h.state);
      final stuckInit = stuckDesktop.init(readyTimeout: const Duration(milliseconds: 80));
      await tester.pump(const Duration(milliseconds: 100));
      await stuckInit;
      await stuckDesktop.dispose();
      hangShow = null;

      // 2. Normal init() on Linux calls setBounds after show().
      wmLog.clear();
      final desktop = DesktopService(h.state);
      addTearDown(desktop.dispose);
      await desktop.init();
      if (Platform.isLinux) {
        final showIdx = wmLog.indexOf('show');
        expect(showIdx, greaterThanOrEqualTo(0));
        expect(wmLog.lastIndexOf('setBounds'), greaterThan(showIdx));
      }

      // 3. onWindowResize & onWindowMove debounce 500ms and persist bounds.
      mockBounds = {'x': 200.0, 'y': 150.0, 'width': 1300.0, 'height': 820.0};
      desktop.onWindowResize();
      desktop.onWindowMove();
      await tester.pump(const Duration(milliseconds: 550));
      expect(h.state.appSettings.windowWidth, 1300.0);
      expect(h.state.appSettings.windowHeight, 820.0);
      expect(h.state.appSettings.windowX, 200.0);
      expect(h.state.appSettings.windowY, 150.0);

      // 4. hideToTray() captures bounds BEFORE calling hide().
      wmLog.clear();
      mockBounds = {'x': 240.0, 'y': 180.0, 'width': 1360.0, 'height': 860.0};
      await desktop.hideToTray();
      expect(wmLog.indexOf('getBounds'), lessThan(wmLog.indexOf('hide')));
      expect(h.state.appSettings.windowWidth, 1360.0);
      expect(h.state.appSettings.windowX, 240.0);
      expect(h.state.isWindowVisible, isFalse);

      // 5. showFromTray() when minimized runs restore -> show -> focus.
      wmLog.clear();
      minimized = true;
      await desktop.showFromTray();
      final restoreIdx = wmLog.indexOf('restore');
      final showIdx = wmLog.indexOf('show');
      expect(restoreIdx, greaterThanOrEqualTo(0));
      expect(showIdx, greaterThan(restoreIdx));
      expect(wmLog.indexOf('focus'), greaterThan(showIdx));

      // 6. Tray open_web reads activeSignalConfig instead of unsaved draft.
      final openedUrls = <String>[];
      DesktopService.openExternalUrlOverride = (u) async {
        openedUrls.add(u);
        return true;
      };
      h.state.signalConfig.addr = '127.0.0.1:7777';
      h.supervisor.activeSignalOverride = SignalServerConfig(
        dev: false,
        portalOrigin: 'https://active.example.com',
      );
      await desktop.onTrayMenuItemClick(MenuItem(key: 'open_web', label: 'Open'));
      expect(openedUrls, ['https://active.example.com']);

      // 7. shutdownAndExit() captures final bounds before shutdownForExit().
      mockBounds = {'x': 300.0, 'y': 210.0, 'width': 1400.0, 'height': 900.0};
      await desktop.shutdownAndExit(terminateProcess: false);
      expect(h.supervisor.shutdownCalled, isTrue);
      expect(h.state.appSettings.windowWidth, 1400.0);
      expect(h.state.appSettings.windowY, 210.0);
    });
  });

  group('[BB-11] Close-confirm single-instance guard and high-scale sidebar layout', () {
    testWidgets('double close prompt never stacks; Esc resets guard; sidebar uses pill', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final h = await _createHarness();
      addTearDown(h.state.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [ChangeNotifierProvider<AppState>.value(value: h.state)],
          child: const WebRTCGatewayApp(),
        ),
      );
      await tester.pumpAndSettle();

      DesktopService.onRequestClosePrompt?.call();
      DesktopService.onRequestClosePrompt?.call();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);

      DesktopService.onRequestClosePrompt?.call();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2.4)),
            child: Scaffold(
              body: Row(
                children: [
                  DesktopSidebar(
                    selectedIndex: 1,
                    runningCount: 3,
                    signalRunning: true,
                    locale: 'zh',
                    compact: false,
                    uiScale: 2.0,
                    onSelect: (_) {},
                    onOpenWizard: () {},
                    onToggleLocale: () {},
                  ),
                  const Expanded(child: SizedBox()),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(Badge), findsNothing);
      expect(find.text('3'), findsOneWidget);
      expect(find.text('中文 / EN'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DesktopSidebar(
              selectedIndex: 1,
              runningCount: 2,
              signalRunning: true,
              locale: 'en',
              compact: true,
              uiScale: 1.0,
              onSelect: (_) {},
              onOpenWizard: () {},
              onToggleLocale: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Badge), findsNWidgets(2));
    });
  });
}
