import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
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
import 'package:webrtc_gateway_gui/ui/agents/agent_edit_dialog.dart';
import 'package:webrtc_gateway_gui/ui/agents/agent_edit_validator.dart';
import 'package:webrtc_gateway_gui/ui/common/config_transfer_dialogs.dart';
import 'package:webrtc_gateway_gui/ui/common/safe_file_picker.dart';
import 'package:webrtc_gateway_gui/ui/signal/signal_server_view.dart';
import 'package:webrtc_gateway_gui/ui/wizard/setup_wizard_dialog.dart';

final class _StubFile extends PlatformFile {
  @override
  final String name;
  @override
  final Uri uri;
  _StubFile(this.name, String path) : uri = Uri.file(path);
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

class _FakeSup extends ProcessSupervisor {
  final Set<String> runningIds = {};
  bool signalRunning = false;
  int startSignalCalls = 0;
  SignalServerConfig? activeSignal;
  _FakeSup(super.binaryManager);

  @override
  bool isRunning(String profileId) =>
      profileId == '__signal__' ? signalRunning : runningIds.contains(profileId);
  @override
  bool isSignalRunning() => signalRunning;
  @override
  SignalServerConfig? get activeSignalConfig => activeSignal;
  @override
  Future<bool> startSignalServer(SignalServerConfig config) async {
    startSignalCalls++;
    signalRunning = true;
    activeSignal = config;
    getSignalState().status = ProcessStatus.running;
    return true;
  }
}

class _CtrlDiag extends DiagnosticService {
  Completer<TargetProbeResult>? pendingTarget;
  TargetProbeResult nextTarget = const TargetProbeResult(
    reachable: true,
    statusCode: 200,
    latencyMs: 8,
    detail: 'HTTP 200 (8ms)',
  );
  SignalProbeResult nextSignal = const SignalProbeResult(
    reachable: true,
    latencyMs: 14,
    detail: 'TLS OK (14ms)',
  );

  @override
  Future<TargetProbeResult> probeLocalTarget(
    String rawUrl, {
    bool allowSelfSigned = false,
    Duration timeout = const Duration(seconds: 3),
  }) => pendingTarget?.future ?? Future<TargetProbeResult>.value(nextTarget);

  @override
  Future<SignalProbeResult> probeSignalEndpoint(
    String rawUrl, {
    Duration timeout = const Duration(seconds: 4),
  }) => Future<SignalProbeResult>.value(nextSignal);
}

Future<({AppState state, _FakeSup sup, _CtrlDiag diag})> _harness({
  List<AgentProfile> extra = const [],
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final repo = ConfigRepository(inMemory: true);
  await repo.init();
  for (final p in extra) {
    repo.addProfile(p);
  }
  final bm = BinaryManager(prefs, disableProcessProbe: true);
  final sup = _FakeSup(bm);
  final diag = _CtrlDiag();
  final state = AppState(
    configRepo: repo,
    binaryManager: bm,
    supervisor: sup,
    metricsService: MetricsService(),
    diagnosticService: diag,
    enableAutoWizard: false,
  );
  return (state: state, sup: sup, diag: diag);
}

Future<void> _pump(
  WidgetTester tester,
  AppState state,
  Widget child, {
  Size size = const Size(1160, 720),
}) async {
  tester.view.physicalSize = size;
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

Future<void> _openDlg(
  WidgetTester tester,
  AppState state,
  VoidCallback Function(BuildContext ctx) launcher, {
  Size size = const Size(1160, 720),
}) async {
  await _pump(
    tester,
    state,
    Builder(
      builder: (ctx) => Center(
        child: FilledButton(onPressed: launcher(ctx), child: const Text('OPEN_DLG')),
      ),
    ),
    size: size,
  );
  await tester.tap(find.text('OPEN_DLG'));
  await tester.pumpAndSettle();
}

Future<void> _openAgentDlg(
  WidgetTester tester,
  AppState state, {
  AgentProfile? profile,
  bool readOnly = false,
  DiagnosticService? diag,
  void Function(AgentProfile)? onSave,
  Size size = const Size(1160, 720),
}) => _openDlg(
  tester,
  state,
  (ctx) =>
      () => unawaited(
        showDialog<void>(
          context: ctx,
          barrierDismissible: false,
          builder: (_) => AgentEditDialog(
            initialProfile: profile,
            readOnly: readOnly,
            diagnosticService: diag,
            onSave: onSave ?? (_) {},
          ),
        ),
      ),
  size: size,
);

Finder _field(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(TextFormField));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, Finder finder, String text) async {
  await tester.ensureVisible(finder);
  await tester.enterText(finder, text);
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() {
    SafeFilePicker.resetOverrides();
    AppI18n().setLocale('zh');
  });

  group('[BB-01], [BB-03], [BB-08], [BB-13] Wizard probe clear, mode keep, pickers & port', () {
    testWidgets(
      'preserves inputs across modes, passes picker titles, clears probes & blocks :99999',
      (WidgetTester tester) async {
        final h = await _harness();
        addTearDown(h.state.dispose);
        final expectedDir = Uri.directory('/tmp/wiz-dir').toFilePath();
        final expectedFile = Uri.file('/tmp/wiz.pdf').toFilePath();
        final wizardTitles = <String?>[];
        SafeFilePicker.pickDirectoryOverride = ({dialogTitle}) async {
          wizardTitles.add(dialogTitle);
          return Uri.directory('/tmp/wiz-dir');
        };
        SafeFilePicker.pickFilesOverride =
            ({dialogTitle, type = FileType.any, allowedExtensions}) async {
              wizardTitles.add(dialogTitle);
              return [_StubFile('wiz.pdf', '/tmp/wiz.pdf')];
            };
        await _openDlg(
          tester,
          h.state,
          (ctx) =>
              () => unawaited(SetupWizardDialog.show(ctx)),
        );
        await _tap(tester, find.text('分享本机服务或文件（Agent）'));

        // [BB-03] & [BB-08] Independent controllers + bilingual picker titles in dir & file modes.
        await _type(tester, find.byType(TextField).first, 'http://127.0.0.1:4321');
        await _tap(tester, find.text('静态目录'));
        await _tap(tester, find.byIcon(Icons.folder_open_rounded));
        expect(find.text(expectedDir), findsOneWidget);
        await _tap(tester, find.text('单文件直传'));
        await _tap(tester, find.byIcon(Icons.folder_open_rounded));
        expect(find.text(expectedFile), findsOneWidget);
        expect(wizardTitles, hasLength(2));
        expect(wizardTitles.every((t) => t != null && t.trim().isNotEmpty), isTrue);

        await _tap(tester, find.text('本地服务反代'));
        expect(find.text('http://127.0.0.1:4321'), findsOneWidget);
        await _tap(tester, find.text('静态目录'));
        expect(find.text(expectedDir), findsOneWidget);
        await _tap(tester, find.text('单文件直传'));
        expect(find.text(expectedFile), findsOneWidget);

        // [BB-01] Target probe clears on manual edit and on preset chip selection.
        await _tap(tester, find.text('本地服务反代'));
        await _tap(tester, find.text('测试服务'));
        expect(find.textContaining('HTTP 200 (8ms)'), findsOneWidget);
        await _type(tester, find.byType(TextField).first, 'http://127.0.0.1:99999');
        expect(find.textContaining('HTTP 200 (8ms)'), findsNothing);

        // [BB-13] Wizard rejects out-of-range port :99999 on target & signal URLs.
        await _type(tester, find.byType(TextField).at(2), 'wizard-bb01-node');
        await _tap(tester, find.text('下一步'));
        expect(find.textContaining('1~65535'), findsOneWidget);

        await _tap(tester, find.text('测试服务'));
        await _tap(tester, find.text('Ollama (11434)'));
        expect(find.textContaining('HTTP 200 (8ms)'), findsNothing);

        await _tap(tester, find.text('下一步'));
        await _type(tester, find.byType(TextField).first, 'wss://signal.example.com:99999/ws');
        await _tap(tester, find.text('下一步'));
        expect(find.textContaining('1~65535'), findsOneWidget);

        await _type(tester, find.byType(TextField).first, 'wss://signal.example.com/ws');
        await _tap(tester, find.text('测试连通性'));
        expect(find.textContaining('TLS OK (14ms)'), findsOneWidget);
        await _type(tester, find.byType(TextField).first, 'wss://signal2.example.com/ws');
        expect(find.textContaining('TLS OK (14ms)'), findsNothing);
      },
    );
  });

  group('[BB-01], [BB-02], [BB-08] AgentEditDialog probes, short labels, picker titles', () {
    testWidgets('clears stale probes, uses short labels, and passes bilingual picker titles', (
      WidgetTester tester,
    ) async {
      final h = await _harness();
      addTearDown(h.state.dispose);
      final titles = <String?>[];
      SafeFilePicker.pickDirectoryOverride = ({dialogTitle}) async {
        titles.add(dialogTitle);
        return Uri.directory('/tmp/picked-dir');
      };
      SafeFilePicker.pickFilesOverride =
          ({dialogTitle, type = FileType.any, allowedExtensions}) async {
            titles.add(dialogTitle);
            return [_StubFile('item.bin', '/tmp/item.bin')];
          };

      await _openAgentDlg(tester, h.state, diag: h.diag);

      // [BB-02] Short labels in AgentSecuritySection + CLI flags in helperText.
      expect(find.text('门户源地址'), findsOneWidget);
      expect(find.text('集群准入密钥'), findsOneWidget);
      expect(find.text('访客访问密码'), findsOneWidget);
      expect(find.textContaining('-signal-secret ·'), findsOneWidget);
      expect(find.textContaining('-access-secret ·'), findsOneWidget);

      // [BB-01] Probe target -> edit clears -> probe again -> preset clears.
      await _tap(tester, find.text('测试'));
      expect(find.textContaining('HTTP 200 (8ms)'), findsOneWidget);
      await _type(tester, _field('本地目标 URL (-target)'), 'http://127.0.0.1:9000');
      expect(find.textContaining('HTTP 200 (8ms)'), findsNothing);

      await _tap(tester, find.text('测试'));
      await _tap(tester, find.text('Ollama (11434)'));
      expect(find.textContaining('HTTP 200 (8ms)'), findsNothing);

      // [BB-01] Probe signal -> edit clears.
      await _tap(tester, find.byIcon(Icons.network_check_rounded));
      expect(find.textContaining('TLS OK (14ms)'), findsOneWidget);
      await _type(tester, _field('信令服务地址 (-signal)'), 'wss://other.example.com/ws');
      expect(find.textContaining('TLS OK (14ms)'), findsNothing);

      // [BB-08] Picker titles for dir, file, identity key, state file, custom binary.
      await _tap(tester, find.text('静态目录托管 (-dir)'));
      await _tap(tester, find.text(AppI18n().t('common_browse')).first);
      await _tap(tester, find.text('单文件直传 (-file)'));
      await _tap(tester, find.text(AppI18n().t('common_select')));
      await _tap(tester, find.textContaining('高级配置'));

      // [BB-02] Split TURN layout renders short labels cleanly.
      expect(find.text('TURN 中继地址'), findsOneWidget);
      expect(find.text('TURN 用户名'), findsOneWidget);
      expect(find.text('TURN 凭证'), findsOneWidget);

      final browseBtns = find.widgetWithText(OutlinedButton, AppI18n().t('common_browse'));
      expect(browseBtns, findsNWidgets(3));
      for (var i = 0; i < 3; i++) {
        await _tap(tester, browseBtns.at(i));
      }
      expect(titles, hasLength(5));
      expect(titles.every((t) => t != null && t.trim().isNotEmpty), isTrue);
    });
  });

  group('[BB-02] SignalServerView English status text without repetition', () {
    testWidgets('renders clean Stopped and Running in en locale', (WidgetTester tester) async {
      final h = await _harness();
      addTearDown(h.state.dispose);
      AppI18n().setLocale('en');
      await _pump(tester, h.state, const SignalServerView());

      expect(find.text('Stopped'), findsOneWidget);
      expect(find.text('Stopped (Stopped)'), findsNothing);

      h.sup.signalRunning = true;
      h.state.signalState.status = ProcessStatus.running;
      h.state.syncSignalConfig();
      await tester.pumpAndSettle();

      expect(find.text('Running'), findsOneWidget);
      expect(find.text('Running (Running)'), findsNothing);
    });
  });

  group('[BB-04] Esc shortcut across clean, dirty, readOnly, and busy states', () {
    testWidgets('SetupWizardDialog Esc respects busy probe and closes when idle', (
      WidgetTester tester,
    ) async {
      final h = await _harness();
      addTearDown(h.state.dispose);
      await _openDlg(
        tester,
        h.state,
        (ctx) =>
            () => unawaited(SetupWizardDialog.show(ctx)),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(SetupWizardDialog), findsNothing);
      expect(h.state.onboardingCompleted, isTrue);

      h.diag.pendingTarget = Completer<TargetProbeResult>();
      await _tap(tester, find.text('OPEN_DLG'));
      await _tap(tester, find.text('分享本机服务或文件（Agent）'));
      await tester.tap(find.text('测试服务'));
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byType(SetupWizardDialog), findsOneWidget);

      h.diag.pendingTarget!.complete(h.diag.nextTarget);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(SetupWizardDialog), findsNothing);
    });

    testWidgets('AgentEditDialog Esc: clean/readOnly direct close, dirty confirm, busy disabled', (
      WidgetTester tester,
    ) async {
      final h = await _harness();
      addTearDown(h.state.dispose);
      final existing = AgentProfile(
        id: 'p_esc',
        name: 'Esc Node',
        nodeId: 'esc-node',
        accessSecret: 'visitor-pass-1',
      );

      // Read-only -> immediate close.
      await _openAgentDlg(tester, h.state, profile: existing, readOnly: true, diag: h.diag);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AgentEditDialog), findsNothing);

      // Clean edit -> immediate close without discard prompt.
      await _openAgentDlg(tester, h.state, profile: existing, diag: h.diag);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AgentEditDialog), findsNothing);
      expect(find.text('放弃未保存更改？'), findsNothing);

      // Dirty edit -> discard prompt; Keep Editing keeps dialog; busy disables Esc; Discard closes.
      await _tap(tester, find.text('OPEN_DLG'));
      await _type(tester, _field('节点友好名称'), 'Edited Name');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('放弃未保存更改？'), findsOneWidget);
      await _tap(tester, find.text('继续编辑'));
      expect(find.byType(AgentEditDialog), findsOneWidget);

      h.diag.pendingTarget = Completer<TargetProbeResult>();
      await tester.tap(find.text('测试'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byType(AgentEditDialog), findsOneWidget);
      expect(find.text('放弃未保存更改？'), findsNothing);

      h.diag.pendingTarget!.complete(h.diag.nextTarget);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await _tap(tester, find.text('放弃更改'));
      expect(find.byType(AgentEditDialog), findsNothing);
    });
  });

  group('[BB-05] & Wave 3 Wizard guards running signal and syncs loopback demo', () {
    testWidgets('blocks loopback init & signal wizard save while signal is running', (
      WidgetTester tester,
    ) async {
      final h = await _harness();
      addTearDown(h.state.dispose);
      h.sup.signalRunning = true;
      h.state.signalState.status = ProcessStatus.running;
      h.state.signalConfig
        ..addr = '127.0.0.1:9988'
        ..portalOrigin = 'https://portal.example.com'
        ..sandboxOrigin = 'https://*.sandbox.example.net'
        ..signalSecret = 'running-secret-0123456789';

      await _openDlg(
        tester,
        h.state,
        (ctx) =>
            () => unawaited(SetupWizardDialog.show(ctx)),
      );
      expect(find.textContaining(BinaryManager.supportedReleaseTag), findsWidgets);

      await _tap(tester, find.textContaining('初始化本机回环体验'));
      expect(find.byType(SetupWizardDialog), findsOneWidget);
      expect(find.textContaining('正在运行'), findsOneWidget);
      expect(h.state.signalConfig.portalOrigin, 'https://portal.example.com');

      await _tap(tester, find.text('自建公网信令服务（Signal）'));
      expect(find.textContaining('向导已禁用保存覆盖'), findsOneWidget);
      await _tap(tester, find.text('下一步'));
      await _tap(tester, find.text('下一步'));

      final saveOnly = tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '仅保存配置'));
      final saveStart = tester.widget<FilledButton>(
        find.ancestor(of: find.text('保存并启动信令'), matching: find.byType(FilledButton)),
      );
      expect(saveOnly.onPressed, isNull);
      expect(saveStart.onPressed, isNull);
    });

    testWidgets('loopback init clears public origins, aligns port, and skips running nodes', (
      WidgetTester tester,
    ) async {
      final runLoop = AgentProfile(
        id: 'p_run_loop',
        name: 'Running Loop',
        nodeId: 'run-loop',
        signalUrl: 'ws://127.0.0.1:8888/ws',
      );
      final pubNode = AgentProfile(
        id: 'p_pub',
        name: 'Public Node',
        nodeId: 'pub-node',
        signalUrl: 'wss://public.example.com/ws',
        signalSecret: 'public-secret-0123456789',
      );
      final h = await _harness(extra: [runLoop, pubNode]);
      addTearDown(h.state.dispose);
      h.sup.runningIds.add(runLoop.id);
      h.state.getRuntimeState(runLoop.id).status = ProcessStatus.running;
      h.state.signalConfig
        ..addr = '127.0.0.1:9988'
        ..dev = false
        ..portalOrigin = 'https://portal.example.com'
        ..sandboxOrigin = 'https://*.sandbox.example.net';

      await _openDlg(
        tester,
        h.state,
        (ctx) =>
            () => unawaited(SetupWizardDialog.show(ctx)),
      );
      await tester.tap(find.textContaining('初始化本机回环体验'));
      await tester.pumpAndSettle();

      expect(find.byType(SetupWizardDialog), findsNothing);
      expect(h.state.signalConfig.dev, isTrue);
      expect(h.state.signalConfig.portalOrigin, isEmpty);
      expect(h.state.signalConfig.sandboxOrigin, isEmpty);
      expect(h.state.profiles.first.signalUrl, 'ws://127.0.0.1:9988/ws');
      expect(h.state.profiles.first.signalSecret, h.state.signalConfig.signalSecret);
      expect(
        h.state.profiles.firstWhere((p) => p.id == pubNode.id).signalUrl,
        'wss://public.example.com/ws',
      );
      expect(find.textContaining('已跳过 1 个运行中节点'), findsOneWidget);
    });
  });

  group('[BB-06] TunnelMode.file directory switches visibility & reset', () {
    testWidgets('dir->file resets to Fail-Closed and hides switches; imported non-default shows', (
      WidgetTester tester,
    ) async {
      final h = await _harness();
      addTearDown(h.state.dispose);
      AgentProfile? saved;

      final dirProfile = AgentProfile(
        id: 'p_dir_bb06',
        name: 'Dir Node',
        nodeId: 'dir-node',
        mode: TunnelMode.dir,
        dirPath: '/tmp/nonexistent-dir',
        filePath: '/tmp/nonexistent-file.txt',
        accessSecret: 'visitor-pass-1',
        hideDotfiles: false,
        followSymlinks: true,
      );
      await _openAgentDlg(
        tester,
        h.state,
        profile: dirProfile,
        onSave: (p) => saved = p,
        size: const Size(1280, 900),
      );
      expect(find.textContaining('-hide-dotfiles'), findsOneWidget);
      expect(find.textContaining('-follow-symlinks'), findsOneWidget);

      await tester.tap(find.text('单文件直传 (-file)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('-hide-dotfiles'), findsNothing);
      expect(find.textContaining('-follow-symlinks'), findsNothing);
      expect(find.textContaining('-file-inline-active'), findsOneWidget);

      await tester.tap(find.text(AppI18n().t('common_save')));
      await tester.pumpAndSettle();
      expect(saved?.hideDotfiles, isTrue);
      expect(saved?.followSymlinks, isFalse);

      // Imported TunnelMode.file with explicit non-default flags reveals them & preserves on save.
      saved = null;
      final imported = AgentProfile(
        id: 'p_file_imp',
        name: 'Imported File',
        nodeId: 'imported-file',
        mode: TunnelMode.file,
        filePath: '/tmp/nonexistent-symlink.bin',
        accessSecret: 'visitor-pass-1',
        hideDotfiles: false,
        followSymlinks: true,
      );
      await _openAgentDlg(
        tester,
        h.state,
        profile: imported,
        onSave: (p) => saved = p,
        size: const Size(1280, 900),
      );
      expect(find.textContaining('-hide-dotfiles'), findsOneWidget);
      expect(find.textContaining('所选单文件为软链接时生效'), findsOneWidget);

      await tester.tap(find.text(AppI18n().t('common_save')));
      await tester.pumpAndSettle();
      expect(saved?.hideDotfiles, isFalse);
      expect(saved?.followSymlinks, isTrue);
    });
  });

  group('[BB-12] & [BB-13] Auto-expand, in-dialog banner, half-TLS, port/path/SNI guards', () {
    testWidgets('AgentEditDialog auto-expands collapsed invalid TURN with in-dialog banner only', (
      WidgetTester tester,
    ) async {
      final h = await _harness();
      addTearDown(h.state.dispose);
      AgentProfile? saved;
      final badTurn = AgentProfile(
        id: 'p_bb12',
        name: 'BB12 Node',
        nodeId: 'bb12-node',
        accessSecret: 'visitor-pass-1',
        turnUrl: 'turn:relay.example.com:3478?transport=udp',
      );
      await _openAgentDlg(
        tester,
        h.state,
        profile: badTurn,
        onSave: (p) => saved = p,
        size: const Size(1280, 900),
      );
      expect(find.text('TURN 用户名'), findsNothing);

      await tester.tap(find.text(AppI18n().t('common_save')));
      await tester.pumpAndSettle();
      expect(saved, isNull);
      expect(find.text('TURN 用户名'), findsOneWidget);
      expect(find.byType(AgentSaveErrorBanner), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('AgentEditDialog blocks :99999 port, swapped file/dir paths, and SNI with port', (
      WidgetTester tester,
    ) async {
      final tempDir = Directory.systemTemp.createTempSync('wgg_bb13_');
      final tempFile = File(p.join(tempDir.path, 'sample.txt'))..writeAsStringSync('hi');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final h = await _harness();
      addTearDown(h.state.dispose);
      AgentProfile? saved;
      final profile = AgentProfile(
        id: 'p_bb13',
        name: 'BB13 Node',
        nodeId: 'bb13-node',
        target: 'https://127.0.0.1:99999',
        signalUrl: 'ws://127.0.0.1:99999/ws',
        upstreamHost: 'app.internal:8080',
        sni: 'app.example.com:443',
        accessSecret: 'visitor-pass-1',
      );
      await _openAgentDlg(
        tester,
        h.state,
        profile: profile,
        onSave: (p) => saved = p,
        size: const Size(1280, 960),
      );

      await _tap(tester, find.text(AppI18n().t('common_save')));
      expect(saved, isNull);
      expect(find.textContaining('1~65535'), findsNWidgets(2));
      expect(find.textContaining('TLS SNI 不能包含端口'), findsOneWidget);
      expect(find.byType(AgentSaveErrorBanner), findsOneWidget);

      await _type(tester, _field('本地目标 URL (-target)'), 'https://127.0.0.1:8443');
      await _type(tester, _field('目标 TLS SNI'), 'app.example.com');
      await _type(tester, _field('信令服务地址 (-signal)'), 'ws://127.0.0.1:8888/ws');

      await _tap(tester, find.text('静态目录托管 (-dir)'));
      await _type(tester, _field('静态目录路径 (-dir)'), tempFile.path);
      await _tap(tester, find.text(AppI18n().t('common_save')));
      expect(saved, isNull);
      expect(find.textContaining('指向的是文件而非目录'), findsOneWidget);

      await _tap(tester, find.text('单文件直传 (-file)'));
      await _type(tester, _field('单文件路径 (-file)'), tempDir.path);
      await _tap(tester, find.text(AppI18n().t('common_save')));
      expect(saved, isNull);
      expect(find.textContaining('指向的是目录而非文件'), findsOneWidget);

      await _type(tester, _field('单文件路径 (-file)'), tempFile.path);
      await _tap(tester, find.text(AppI18n().t('common_save')));
      expect(saved?.upstreamHost, 'app.internal:8080');
      expect(saved?.sni, 'app.example.com');
    });

    testWidgets('SignalServerView blocks Start & Export on half-TLS and passes picker titles', (
      WidgetTester tester,
    ) async {
      final h = await _harness();
      addTearDown(h.state.dispose);
      h.state.signalConfig
        ..signalSecret = 'valid-cluster-secret-0123456789'
        ..tlsAuto = false
        ..tlsCert = '/tmp/cert.pem'
        ..tlsKey = '';
      await _pump(tester, h.state, const SignalServerView(), size: const Size(1280, 900));

      expect(find.textContaining('TLS 证书 (-tls-cert) 与私钥 (-tls-key) 必须成对配置'), findsOneWidget);
      expect(find.text('TLS / HTTPS 证书'), findsNothing);

      await _tap(tester, find.text(AppI18n().t('signal_start_btn')));
      expect(h.sup.startSignalCalls, 0);
      expect(find.text('TLS / HTTPS 证书'), findsOneWidget);

      await _tap(tester, find.text('导出配置'));
      expect(find.byType(ConfigExportDialog), findsNothing);

      final titles = <String?>[];
      SafeFilePicker.pickDirectoryOverride = ({dialogTitle}) async {
        titles.add(dialogTitle);
        return null;
      };
      SafeFilePicker.pickFilesOverride =
          ({dialogTitle, type = FileType.any, allowedExtensions}) async {
            titles.add(dialogTitle);
            return const [];
          };
      final browseBtns = find.widgetWithText(OutlinedButton, AppI18n().t('common_browse'));
      expect(browseBtns, findsNWidgets(5));
      for (var i = 0; i < 5; i++) {
        await _tap(tester, browseBtns.at(i));
      }
      expect(titles, hasLength(5));
      expect(titles.every((t) => t != null && t.trim().isNotEmpty), isTrue);
    });
  });
}
