import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webrtc_gateway_gui/core/i18n.dart';
import 'package:webrtc_gateway_gui/main.dart';
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/models/runtime_state.dart';
import 'package:webrtc_gateway_gui/models/signal_profile.dart';
import 'package:webrtc_gateway_gui/services/binary_manager.dart';
import 'package:webrtc_gateway_gui/services/config_repository.dart';
import 'package:webrtc_gateway_gui/services/desktop_service.dart';
import 'package:webrtc_gateway_gui/services/diagnostic_service.dart';
import 'package:webrtc_gateway_gui/services/metrics_service.dart';
import 'package:webrtc_gateway_gui/services/process_supervisor.dart';
import 'package:webrtc_gateway_gui/state/app_state.dart';
import 'package:webrtc_gateway_gui/ui/agents/agent_edit_dialog.dart';
import 'package:webrtc_gateway_gui/ui/agents/agent_list_view.dart';
import 'package:webrtc_gateway_gui/ui/common/config_transfer_dialogs.dart';
import 'package:webrtc_gateway_gui/ui/common/safe_file_picker.dart';
import 'package:webrtc_gateway_gui/ui/logs/live_log_dialog.dart';
import 'package:webrtc_gateway_gui/ui/logs/log_viewer_view.dart';
import 'package:webrtc_gateway_gui/ui/share/share_dialog.dart';
import 'package:webrtc_gateway_gui/ui/signal/signal_server_view.dart';
import 'package:webrtc_gateway_gui/ui/wizard/setup_wizard_dialog.dart';

import 'helpers/widget_test_helpers.dart';

final class _FakePlatformFile extends PlatformFile {
  @override
  final String name;
  @override
  final Uri uri;

  _FakePlatformFile({required this.name, required String path}) : uri = Uri.file(path);

  @override
  Never get xFile => throw UnimplementedError();

  @override
  int? lengthSync() => 0;

  @override
  Future<int?> length() async => 0;

  @override
  Future<Uint8List> readAsBytes() async => Uint8List(0);

  @override
  Stream<Uint8List> readAsByteStream() => const Stream<Uint8List>.empty();
}

class _Wave1Supervisor extends ProcessSupervisor {
  final Set<String> runningIds = {};
  final Set<String> pendingRestartIds = {};
  final List<String> stoppedAgentIds = [];
  int startSignalCalls = 0;
  bool shutdownCalled = false;
  int shutdownCallCount = 0;
  Completer<void>? shutdownGate;
  bool throwOnNextShutdown = false;

  _Wave1Supervisor(super.binaryManager);

  @override
  bool get hasActiveProcesses => runningIds.isNotEmpty || pendingRestartIds.isNotEmpty;

  @override
  bool isRunning(String profileId) => runningIds.contains(profileId);

  @override
  bool hasPendingRestart(String profileId) => pendingRestartIds.contains(profileId);

  @override
  Future<bool> stopAgent(String profileId) async {
    stoppedAgentIds.add(profileId);
    runningIds.remove(profileId);
    pendingRestartIds.remove(profileId);
    getOrCreateState(profileId)
      ..status = ProcessStatus.stopped
      ..lastError = null;
    return true;
  }

  @override
  Future<bool> startSignalServer(SignalServerConfig config) async {
    startSignalCalls++;
    getSignalState().status = ProcessStatus.running;
    return true;
  }

  @override
  Future<void> shutdown() async {
    shutdownCallCount++;
    shutdownCalled = true;
    if (throwOnNextShutdown) {
      throwOnNextShutdown = false;
      throw StateError('simulated shutdown failure');
    }
    final gate = shutdownGate;
    if (gate != null) {
      await gate.future;
    }
  }
}

Future<({AppState state, _Wave1Supervisor supervisor})> _createWave1State() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final repo = ConfigRepository(inMemory: true);
  await repo.init();
  final bm = BinaryManager(prefs, disableProcessProbe: true);
  final supervisor = _Wave1Supervisor(bm);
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

void main() {
  tearDown(() {
    SafeFilePicker.resetOverrides();
    AppI18n().setLocale('zh');
  });

  group('P0-1: SafeFilePicker wrapper isolates native picker failures', () {
    testWidgets('returns results on success, shows SnackBar on error, and honors rethrowOnError', (
      WidgetTester tester,
    ) async {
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

      // 1. Success paths via overrides
      SafeFilePicker.pickFilesOverride = ({
        dialogTitle,
        type = FileType.any,
        allowedExtensions,
      }) async => [_FakePlatformFile(name: 'demo.json', path: '/tmp/demo.json')];
      SafeFilePicker.pickDirectoryOverride = ({dialogTitle}) async => Uri.directory('/tmp/demo');
      SafeFilePicker.saveFileOverride = ({dialogTitle, required fileName, required bytes}) async =>
          Uri.file('/tmp/$fileName');

      final picked = await SafeFilePicker.pickFiles(context: hostCtx);
      expect(picked.single.name, 'demo.json');
      final dir = await SafeFilePicker.pickDirectory(context: hostCtx);
      expect(dir, Uri.directory('/tmp/demo'));
      final saved = await SafeFilePicker.saveFile(
        context: hostCtx,
        fileName: 'out.log',
        bytes: Uint8List.fromList([1, 2, 3]),
      );
      expect(saved, Uri.file('/tmp/out.log'));

      // 2. Failure paths catch exceptions and surface actionable SnackBar
      SafeFilePicker.pickFilesOverride = ({dialogTitle, type = FileType.any, allowedExtensions}) =>
          Future<List<PlatformFile>>.error(
            PlatformException(code: 'DBUS_ERR', message: 'xdg-desktop-portal unavailable'),
          );
      SafeFilePicker.pickDirectoryOverride = ({dialogTitle}) =>
          Future<Uri?>.error(StateError('portal timeout'));
      SafeFilePicker.saveFileOverride = ({dialogTitle, required fileName, required bytes}) =>
          Future<Uri?>.error(StateError('save dialog failed'));

      expect(await SafeFilePicker.pickFiles(context: hostCtx), isEmpty);
      await tester.pumpAndSettle();
      expect(find.textContaining('xdg-desktop-portal'), findsOneWidget);

      ScaffoldMessenger.of(hostCtx).clearSnackBars();
      await tester.pumpAndSettle();
      expect(await SafeFilePicker.pickDirectory(context: hostCtx), isNull);
      await tester.pumpAndSettle();
      expect(find.textContaining('portal timeout'), findsOneWidget);

      ScaffoldMessenger.of(hostCtx).clearSnackBars();
      await tester.pumpAndSettle();
      expect(
        await SafeFilePicker.saveFile(context: hostCtx, fileName: 'fail.log', bytes: Uint8List(0)),
        isNull,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('save dialog failed'), findsOneWidget);

      // Null context error path never crashes
      expect(await SafeFilePicker.pickFiles(), isEmpty);

      // rethrowOnError rethrows for custom error handling callers
      await expectLater(
        () => SafeFilePicker.saveFile(
          context: hostCtx,
          fileName: 'fail.log',
          bytes: Uint8List(0),
          rethrowOnError: true,
        ),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('P1-3: AgentListView pending-restart backoff UI & cancel', () {
    testWidgets('shows Restart Pending badge, locks delete, and Switch OFF cancels backoff', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final env = await _createWave1State();
      addTearDown(env.state.dispose);

      final profile = env.state.profiles.first;
      env.supervisor.getOrCreateState(profile.id).status = ProcessStatus.error;
      env.supervisor.pendingRestartIds.add(profile.id);

      await tester.pumpWidget(
        MultiProvider(
          providers: [ChangeNotifierProvider<AppState>.value(value: env.state)],
          child: const MaterialApp(home: Scaffold(body: AgentListView())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('等待退避重启'), findsOneWidget);
      final switchFinder = find.byType(Switch).first;
      expect(tester.widget<Switch>(switchFinder).value, isTrue);

      final deleteBtn = tester.widget<IconButton>(
        find.ancestor(of: find.byIcon(Icons.delete_outline), matching: find.byType(IconButton)),
      );
      expect(deleteBtn.onPressed, isNull);

      await tester.tap(switchFinder);
      await tester.pumpAndSettle();

      expect(env.supervisor.stoppedAgentIds, contains(profile.id));
      expect(env.state.hasPendingRestart(profile.id), isFalse);
      expect(tester.widget<Switch>(switchFinder).value, isFalse);
    });
  });

  group('P1-6: LogViewerView stale selectedLogProfileId crash guard', () {
    testWidgets('deleting active log profile or injecting stale ID never crashes DropdownButton', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final env = await _createWave1State();
      addTearDown(env.state.dispose);

      final extra = AgentProfile(id: 'del_log_node', name: 'Ephemeral Node', nodeId: 'ephem');
      env.state.addProfile(extra);
      env.state.setSelectedLogProfileId(extra.id);

      await tester.pumpWidget(
        MultiProvider(
          providers: [ChangeNotifierProvider<AppState>.value(value: env.state)],
          child: const MaterialApp(home: Scaffold(body: LogViewerView())),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Ephemeral Node (ephem)'), findsOneWidget);

      await env.state.deleteProfile(extra.id);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(env.state.selectedLogProfileId, isNull);
      expect(find.text(AppI18n().t('logs_all_nodes')), findsOneWidget);

      // Even if a stale ID is forcibly set, LogViewerView falls back to null without assertion.
      env.state.setSelectedLogProfileId('nonexistent_stale_id');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text(AppI18n().t('logs_all_nodes')), findsOneWidget);
    });
  });

  group('P1-11: Collapsed SignalAdvancedSection validates and auto-expands on Start & Export', () {
    testWidgets(
      'blocks Start & Export and expands advanced section on invalid or conflicting draft',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // Case 1: Invalid advanced portalOrigin (with dev=false) while section is collapsed -> blocks Start & expands.
        final env1 = await _createWave1State();
        addTearDown(env1.state.dispose);
        env1.state.signalConfig
          ..dev = false
          ..portalOrigin = 'not-a-valid-origin';

        await tester.pumpWidget(
          MultiProvider(
            providers: [ChangeNotifierProvider<AppState>.value(value: env1.state)],
            child: const MaterialApp(
              home: Scaffold(body: SignalServerView(key: ValueKey('sig_1'))),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Advanced content is collapsed (offstage) before clicking Start.
        expect(find.text('TLS / HTTPS 证书'), findsNothing);

        await tester.tap(find.text(AppI18n().t('signal_start_btn')).first);
        await tester.pumpAndSettle();

        expect(env1.supervisor.startSignalCalls, 0);
        expect(find.text('TLS / HTTPS 证书'), findsOneWidget);

        // Case 2: Conflicting allowAnonymousAgents + signalSecret while collapsed -> blocks Export & expands.
        final env2 = await _createWave1State();
        addTearDown(env2.state.dispose);
        env2.state.signalConfig
          ..allowAnonymousAgents = true
          ..signalSecret = 'conflict-secret-0123456789';

        await tester.pumpWidget(
          MultiProvider(
            providers: [ChangeNotifierProvider<AppState>.value(value: env2.state)],
            child: const MaterialApp(
              home: Scaffold(body: SignalServerView(key: ValueKey('sig_2'))),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('TLS / HTTPS 证书'), findsNothing);

        final exportBtn = find.text('导出配置');
        await tester.ensureVisible(exportBtn);
        await tester.tap(exportBtn);
        await tester.pumpAndSettle();

        expect(find.byType(ConfigExportDialog), findsNothing);
        expect(find.textContaining('-allow-anonymous-agents'), findsWidgets);
        expect(find.text('TLS / HTTPS 证书'), findsOneWidget);

        // Case 3: Trailing-slash directory path in collapsed nodeSecretsFile -> blocks Export & expands.
        final env3 = await _createWave1State();
        addTearDown(env3.state.dispose);
        env3.state.signalConfig.nodeSecretsFile = '/etc/webrtc-gateway/secrets/';

        await tester.pumpWidget(
          MultiProvider(
            providers: [ChangeNotifierProvider<AppState>.value(value: env3.state)],
            child: const MaterialApp(
              home: Scaffold(body: SignalServerView(key: ValueKey('sig_3'))),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('TLS / HTTPS 证书'), findsNothing);

        final exportBtn3 = find.text('导出配置');
        await tester.ensureVisible(exportBtn3);
        await tester.tap(exportBtn3);
        await tester.pumpAndSettle();

        expect(find.byType(ConfigExportDialog), findsNothing);
        expect(find.text('TLS / HTTPS 证书'), findsOneWidget);
      },
    );
  });

  group('P1-7 & P1-8: DesktopService lifecycle channel & window_manager resilience', () {
    testWidgets(
      'requestTerminate runs graceful shutdown without exit(0) and survives init errors',
      (WidgetTester tester) async {
        const trayChannel = MethodChannel('tray_manager');
        const windowChannel = MethodChannel('window_manager');
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

        var trayDestroyed = false;
        var windowDestroyed = false;
        var setPreventCloseCalled = false;

        messenger.setMockMethodCallHandler(windowChannel, (call) async {
          switch (call.method) {
            case 'waitUntilReadyToShow':
            case 'ensureInitialized':
            case 'setBounds':
            case 'setSize':
            case 'setMinimumSize':
            case 'setSkipTaskbar':
            case 'setTitle':
            case 'setAlignment':
            case 'show':
            case 'hide':
            case 'focus':
            case 'setPosition':
              return null;
            case 'isFullScreen':
            case 'isMaximized':
            case 'isMinimized':
              return false;
            case 'getBounds':
              return {'x': 0.0, 'y': 0.0, 'width': 1160.0, 'height': 720.0};
            case 'setPreventClose':
              setPreventCloseCalled = true;
              throw PlatformException(code: 'WM_ERR', message: 'simulated window error');
            case 'destroy':
              windowDestroyed = true;
              return null;
            default:
              return true;
          }
        });
        messenger.setMockMethodCallHandler(trayChannel, (call) async {
          if (call.method == 'destroy') {
            trayDestroyed = true;
          }
          return true;
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(trayChannel, null);
          messenger.setMockMethodCallHandler(windowChannel, null);
        });

        final env = await _createWave1State();
        addTearDown(env.state.dispose);
        env.state.appSettings
          ..windowX = 100
          ..windowY = 100;

        var beforeExitCalled = false;
        final desktop = DesktopService(env.state)
          ..onBeforeExit = () async {
            beforeExitCalled = true;
          };
        addTearDown(desktop.dispose);

        // waitUntilReadyToShow callback throwing inside setPreventClose must not crash init().
        await desktop.init(startMinimized: true);
        await tester.pump();
        expect(setPreventCloseCalled, isTrue);

        // Unknown lifecycle method returns null.
        expect(await desktop.handleLifecycleCall(const MethodCall('noop')), isNull);

        // macOS Cmd+Q / logout requestTerminate flushes shutdown and skips windowManager.destroy()
        // (which calls NSApp.terminate(nil) on macOS) as well as exit(0).
        final res = await desktop.handleLifecycleCall(const MethodCall('requestTerminate'));
        expect(res, isTrue);
        expect(env.supervisor.shutdownCalled, isTrue);
        expect(beforeExitCalled, isTrue);
        expect(trayDestroyed, isTrue);
        expect(windowDestroyed, isFalse);
      },
    );

    testWidgets(
      'init(startMinimized: false) still shows and focuses window when setPreventClose throws',
      (WidgetTester tester) async {
        const trayChannel = MethodChannel('tray_manager');
        const windowChannel = MethodChannel('window_manager');
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

        var setPreventCloseCalled = false;
        var showCalls = 0;
        var focusCalls = 0;
        var hideCalls = 0;

        messenger.setMockMethodCallHandler(windowChannel, (call) async {
          switch (call.method) {
            case 'setPreventClose':
              setPreventCloseCalled = true;
              throw PlatformException(code: 'WM_ERR', message: 'setPreventClose failed');
            case 'show':
              showCalls++;
              return null;
            case 'focus':
              focusCalls++;
              return null;
            case 'hide':
              hideCalls++;
              return null;
            case 'isFullScreen':
            case 'isMaximized':
            case 'isMinimized':
              return false;
            case 'getBounds':
              return {'x': 0.0, 'y': 0.0, 'width': 1160.0, 'height': 720.0};
            default:
              return null;
          }
        });
        messenger.setMockMethodCallHandler(trayChannel, (_) async => true);
        addTearDown(() {
          messenger.setMockMethodCallHandler(trayChannel, null);
          messenger.setMockMethodCallHandler(windowChannel, null);
        });

        final env = await _createWave1State();
        addTearDown(env.state.dispose);
        env.state.appSettings
          ..windowX = 100
          ..windowY = 100;
        final desktop = DesktopService(env.state);
        addTearDown(desktop.dispose);

        await desktop.init(startMinimized: false);
        await tester.pump();

        expect(setPreventCloseCalled, isTrue);
        expect(showCalls, 1);
        expect(focusCalls, 1);
        expect(hideCalls, 0);
        expect(env.state.isWindowVisible, isTrue);
      },
    );

    testWidgets(
      'concurrent requestTerminate awaits in-flight shutdownAndExit cleanup and retries after failure',
      (WidgetTester tester) async {
        const trayChannel = MethodChannel('tray_manager');
        const windowChannel = MethodChannel('window_manager');
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

        var showCalls = 0;
        var trayDestroyCalls = 0;
        var windowDestroyCalls = 0;

        messenger.setMockMethodCallHandler(windowChannel, (call) async {
          switch (call.method) {
            case 'isMinimized':
              return false;
            case 'show':
              showCalls++;
              return null;
            case 'destroy':
              windowDestroyCalls++;
              return null;
            default:
              return null;
          }
        });
        messenger.setMockMethodCallHandler(trayChannel, (call) async {
          if (call.method == 'destroy') {
            trayDestroyCalls++;
          }
          return true;
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(trayChannel, null);
          messenger.setMockMethodCallHandler(windowChannel, null);
        });

        final env = await _createWave1State();
        addTearDown(env.state.dispose);

        var beforeExitCalls = 0;
        final desktop = DesktopService(env.state)
          ..onBeforeExit = () async {
            beforeExitCalls++;
          };
        addTearDown(desktop.dispose);

        // 1. Failure resets _shutdownCleanupFuture, restores window for terminateProcess: true,
        //    and allows subsequent retry.
        env.supervisor.throwOnNextShutdown = true;
        await desktop.shutdownAndExit(terminateProcess: true);
        expect(env.supervisor.shutdownCallCount, 1);
        expect(showCalls, 1);
        expect(beforeExitCalls, 0);
        expect(trayDestroyCalls, 0);
        expect(windowDestroyCalls, 0);

        // 2. In-flight shutdownAndExit blocks concurrent requestTerminate until cleanup finishes.
        final gate = Completer<void>();
        env.supervisor.shutdownGate = gate;

        var firstDone = false;
        final firstExit = desktop.shutdownAndExit(terminateProcess: false).then((_) {
          firstDone = true;
        });
        await tester.pump();
        expect(env.supervisor.shutdownCallCount, 2);
        expect(firstDone, isFalse);

        var terminateDone = false;
        Object? terminateResult;
        final terminateFuture = desktop
            .handleLifecycleCall(const MethodCall('requestTerminate'))
            .then((res) {
              terminateResult = res;
              terminateDone = true;
            });

        // Must NOT return early at 0ms while shutdownForExit is still running.
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
        expect(terminateDone, isFalse);
        expect(firstDone, isFalse);
        expect(env.supervisor.shutdownCallCount, 2);
        expect(beforeExitCalls, 0);
        expect(trayDestroyCalls, 0);

        gate.complete();
        await firstExit;
        await terminateFuture;
        expect(firstDone, isTrue);
        expect(terminateDone, isTrue);
        expect(terminateResult, isTrue);
        expect(env.supervisor.shutdownCallCount, 2);
        expect(beforeExitCalls, 1);
        expect(trayDestroyCalls, 1);
        expect(windowDestroyCalls, 0);
      },
    );
  });

  group('P1-9: 840x560 multi-scale zero-overflow regression matrix', () {
    final matrix =
        <({String label, double fontScale, bool autoDpi, double dpiScale, String locale})>[
          (label: '1.0x auto zh', fontScale: 1.0, autoDpi: true, dpiScale: 1.0, locale: 'zh'),
          (label: '1.4x auto zh', fontScale: 1.4, autoDpi: true, dpiScale: 1.0, locale: 'zh'),
          (
            label: '1.4x + 2.0x DPI en',
            fontScale: 1.4,
            autoDpi: false,
            dpiScale: 2.0,
            locale: 'en',
          ),
        ];

    for (final entry in matrix) {
      testWidgets(
        'Zero RenderFlex overflow across all 6 tabs and 6 dialogs at 840x560 (${entry.label})',
        (WidgetTester tester) async {
          tester.view.physicalSize = const Size(840, 560);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          Future<List<String>> runCapturingErrors(Future<void> Function() action) async {
            final errors = <String>[];
            final prev = FlutterError.onError;
            FlutterError.onError = (details) {
              errors.add('${details.toStringShort()}\n$details');
            };
            try {
              await action();
            } finally {
              FlutterError.onError = prev;
            }
            return errors;
          }

          final appState = await createTestAppState();
          addTearDown(appState.dispose);
          appState.appSettings
            ..locale = entry.locale
            ..fontScale = entry.fontScale
            ..autoDpi = entry.autoDpi
            ..customDpiScale = entry.dpiScale;
          AppI18n().setLocale(entry.locale);

          final tabErrors = await runCapturingErrors(() async {
            await tester.pumpWidget(
              MultiProvider(
                providers: [ChangeNotifierProvider<AppState>.value(value: appState)],
                child: const WebRTCGatewayApp(),
              ),
            );
            await tester.pumpAndSettle();

            // Visit all 6 tabs at 840x560.
            for (var i = 0; i < 6; i++) {
              appState.setTabIndex(i);
              await tester.pumpAndSettle();
            }
          });
          expect(
            tabErrors,
            isEmpty,
            reason: 'Tabs overflowed (${entry.label}):\n${tabErrors.join('\n---\n')}',
          );

          // Open and verify all 6 dialogs via real showDialog at 840x560.
          final rootCtx = tester.element(find.byType(Scaffold).first);
          final profile = appState.profiles.first;

          Future<void> checkDialog(String name, Future<void> Function() open) async {
            final dialogErrors = await runCapturingErrors(() async {
              unawaited(open());
              await tester.pumpAndSettle();
            });
            if (Navigator.of(rootCtx).canPop()) {
              Navigator.of(rootCtx).pop();
              await tester.pumpAndSettle();
            }
            expect(
              dialogErrors,
              isEmpty,
              reason: '$name overflowed (${entry.label}):\n${dialogErrors.join('\n---\n')}',
            );
          }

          await checkDialog(
            'ShareDialog',
            () => showDialog<void>(
              context: rootCtx,
              builder: (_) => ShareDialog(profile: profile),
            ),
          );
          await checkDialog(
            'SetupWizardDialog',
            () => showDialog<void>(context: rootCtx, builder: (_) => const SetupWizardDialog()),
          );
          await checkDialog(
            'AgentEditDialog',
            () => showDialog<void>(
              context: rootCtx,
              builder: (_) => AgentEditDialog(
                initialProfile: profile,
                existingProfiles: appState.profiles,
                onSave: (_) {},
              ),
            ),
          );
          await checkDialog(
            'LiveLogDialog',
            () => showDialog<void>(
              context: rootCtx,
              builder: (_) => LiveLogDialog(title: profile.name, profileId: profile.id),
            ),
          );
          await checkDialog(
            'ConfigExportDialog',
            () => showDialog<void>(
              context: rootCtx,
              builder: (_) =>
                  ConfigExportDialog(state: appState, kind: ConfigExportKind.fullBundle),
            ),
          );
          await checkDialog('CloseConfirmDialog', () async {
            DesktopService.onRequestClosePrompt?.call();
          });
        },
      );
    }
  });
}
