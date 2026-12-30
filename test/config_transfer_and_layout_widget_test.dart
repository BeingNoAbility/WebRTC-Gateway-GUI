import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webrtc_gateway_gui/core/i18n.dart';
import 'package:webrtc_gateway_gui/main.dart';
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/models/issued_share_record.dart';
import 'package:webrtc_gateway_gui/services/binary_manager.dart';
import 'package:webrtc_gateway_gui/services/config_crypto_service.dart';
import 'package:webrtc_gateway_gui/services/config_repository.dart';
import 'package:webrtc_gateway_gui/services/diagnostic_service.dart';
import 'package:webrtc_gateway_gui/services/metrics_service.dart';
import 'package:webrtc_gateway_gui/services/secret_protector.dart';
import 'package:webrtc_gateway_gui/state/app_state.dart';
import 'package:webrtc_gateway_gui/ui/common/config_transfer_dialogs.dart';
import 'package:webrtc_gateway_gui/ui/settings/settings_view.dart';
import 'package:webrtc_gateway_gui/ui/signal/signal_server_view.dart';
import 'package:webrtc_gateway_gui/ui/wizard/setup_wizard_dialog.dart';

import 'helpers/widget_test_helpers.dart';

void main() {
  tearDown(() => AppI18n().setLocale('zh'));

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

      final tempDir = Directory.systemTemp.createTempSync('wg_widget_export_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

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
          return Uri.file(p.join(tempDir.path, fileName));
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
      //    passes 0 bytes to saveFile -> applies 0600 -> writes secrets on POSIX (zero TOCTOU),
      //    and honestly reports chmod 600 failure on POSIX.
      ScaffoldMessenger.of(hostContext).clearSnackBars();
      await tester.pumpAndSettle();
      chmodResult = false;
      final toctouOrder = <String>[];
      String? chmodSeenPath;
      int? chmodSeenLength;
      final plainPath = p.join(tempDir.path, 'plain_full_config.json');
      final plainFuture = showConfigExportDialog(
        hostContext,
        state: appState,
        kind: ConfigExportKind.fullBundle,
        applyPosixPermissions: (path) async {
          toctouOrder.add('chmod');
          chmodSeenPath = path;
          chmodSeenLength = File(path).lengthSync();
          return chmodResult;
        },
        writeSecretFile: (path, bytes) async {
          toctouOrder.add('write_secrets');
          File(path).writeAsBytesSync(bytes, flush: true);
        },
        saveFile: ({required dialogTitle, required fileName, required bytes}) async {
          toctouOrder.add(bytes.isEmpty ? 'save_empty' : 'save_bytes');
          File(plainPath).writeAsBytesSync(bytes, flush: true);
          savedFiles.add((fileName: fileName, content: utf8.decode(bytes)));
          return Uri.file(plainPath);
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
      expect(
        await plainFuture,
        isTrue,
        reason: 'order=$toctouOrder path=$chmodSeenPath len=$chmodSeenLength',
      );
      final plainDiskContent = File(plainPath).readAsStringSync();
      expect(plainDiskContent, contains('widget-visitor-secret'));
      expect(plainDiskContent, isNot(contains('widget-share-jti')));
      expect(plainDiskContent, isNot(contains('/local/only/agent')));
      if (!Platform.isWindows) {
        expect(chmodSeenPath, plainPath);
        expect(chmodSeenLength, 0);
        expect(toctouOrder, ['save_empty', 'chmod', 'write_secrets']);
        expect(find.textContaining('未能自动设置 0600 权限'), findsOneWidget);
      }

      // 2b. Plaintext with credentials + real POSIX chmod 600 + default writer preserves 0600 on disk
      if (!Platform.isWindows) {
        ScaffoldMessenger.of(hostContext).clearSnackBars();
        await tester.pumpAndSettle();
        appState.signalConfig.signalSecret = 'widget-signal-secret-0123456789';
        appState.syncSignalConfig();
        final sigPath = p.join(tempDir.path, 'server.yaml');
        bool? sigSaved;
        int? sigSavedInputLen;
        unawaited(
          showConfigExportDialog(
            hostContext,
            state: appState,
            kind: ConfigExportKind.signalYaml,
            applyPosixPermissions: (path) async =>
                Process.runSync('chmod', ['600', path]).exitCode == 0,
            saveFile: ({required dialogTitle, required fileName, required bytes}) async {
              sigSavedInputLen = bytes.length;
              File(sigPath).writeAsBytesSync(bytes, flush: true);
              savedFiles.add((fileName: fileName, content: utf8.decode(bytes)));
              return Uri.file(sigPath);
            },
          ).then((v) => sigSaved = v),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('明文含凭据导出（高风险）'));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(CheckboxListTile));
        await tester.pumpAndSettle();
        await tester.tap(exportBtnFinder);
        await tester.pump();
        for (var i = 0; i < 100 && sigSaved == null; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(sigSaved, isTrue);
        expect(sigSavedInputLen, 0);
        expect(savedFiles.last.fileName, 'server.yaml');
        expect(File(sigPath).readAsStringSync(), contains('addr:'));
        expect(FileStat.statSync(sigPath).mode & 0x1ff, 0x180);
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
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(encSaved, isTrue);
      expect(savedFiles.last.fileName, 'webrtc_gateway_backup.enc.json');
      final decrypted = await tester.runAsync(
        () => ConfigCryptoService.decryptBundleJson(savedFiles.last.content, 'StrongPass-2026!'),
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
      srcRepo.updateProfile(srcRepo.profiles.single.copyWith(accessSecret: 'restored-by-dialog'));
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
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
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
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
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
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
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
        supervisor: ActiveAgentSupervisor(busyBm, null, forceActiveProcesses: true),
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
          providers: [ChangeNotifierProvider<AppState>.value(value: lockedState)],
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
      for (var i = 0; i < 100 && find.textContaining('已进入只读保护').evaluate().isNotEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pumpAndSettle();
      }
      await tester.pumpAndSettle();

      expect(lockedState.isConfigWriteDisabled, isFalse);
      expect(lockedState.configRepo.lastLoadError, isNull);
      expect(find.textContaining('已进入只读保护'), findsNothing);
      expect(
        tempDir.listSync().whereType<File>().where(
          (f) => p.basename(f.path).contains('.unreadable-'),
        ),
        isNotEmpty,
      );

      // Active DPAPI protector renders Windows DPAPI badge & Ed25519 boundary note
      final dpapiRepo = ConfigRepository(
        inMemory: true,
        secretProtector: WidgetTestDpapiProtector(),
      );
      await dpapiRepo.init();
      final dpapiState = await createTestAppState(configRepoOverride: dpapiRepo);
      addTearDown(dpapiState.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [ChangeNotifierProvider<AppState>.value(value: dpapiState)],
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
          providers: [ChangeNotifierProvider<AppState>.value(value: memState)],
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

      final failingProtector = WidgetTestDpapiProtector(failProtect: true);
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
        lockedRepo = ConfigRepository(baseDirOverride: tempDir, secretProtector: failingProtector);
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
          providers: [ChangeNotifierProvider<AppState>.value(value: lockedState)],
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
      for (var i = 0; i < 100 && lockedState.configRepo.lastSaveError == null; i++) {
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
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
            data: MediaQuery.of(ctx).copyWith(textScaler: const TextScaler.linear(1.5)),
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
        errorText: 'Incorrect passphrase or corrupted ciphertext. Please verify your passphrase and try again carefully.',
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
          writeSecretFile: (path, bytes) async {
            File(path).writeAsBytesSync(bytes, flush: true);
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
        final unmountPath = p.join(tempDir.path, 'unmounted_secrets.json');
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        saveCompleter.complete(Uri.file(unmountPath));
        await tester.pumpAndSettle();
        await unmountExportFuture;
        expect(chmodCalled, isTrue);
        expect(File(unmountPath).existsSync(), isTrue);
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
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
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
      expect(tester.widget<TextFormField>(addrField).controller?.text, '127.0.0.1:9999');
      // Cancel pending 300ms debounce timer before teardown
      await tester.pump(const Duration(milliseconds: 350));
    },
  );

  testWidgets(
    'showConfigExportDialog rejects non-file POSIX plaintext URI and zeroizes secrets on early unmount',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      final appState = await createTestAppState();
      addTearDown(appState.dispose);
      AppI18n().setLocale('en');
      appState.updateProfile(
        appState.profiles.single.copyWith(accessSecret: 'super-secret-for-zeroize'),
      );

      final observer = _PopCaptureObserver();
      late BuildContext hostCtx;
      late StateSetter setHostState;
      var mountHost = true;

      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [observer],
          home: Scaffold(
            body: StatefulBuilder(
              builder: (ctx, setState) {
                setHostState = setState;
                if (!mountHost) return const SizedBox.shrink();
                return Builder(
                  builder: (innerCtx) {
                    hostCtx = innerCtx;
                    return const SizedBox.shrink();
                  },
                );
              },
            ),
          ),
        ),
      );

      // 1. On POSIX, non-file URI for plaintext export fails loudly instead of 0-byte false success.
      if (!Platform.isWindows) {
        var chmodCalled = false;
        var writeCalled = false;
        final nonFileFuture = showConfigExportDialog(
          hostCtx,
          state: appState,
          kind: ConfigExportKind.fullBundle,
          applyPosixPermissions: (_) async {
            chmodCalled = true;
            return true;
          },
          writeSecretFile: (_, _) async {
            writeCalled = true;
          },
          saveFile: ({required dialogTitle, required fileName, required bytes}) async =>
              Uri.parse('content://portal/exported/$fileName'),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Plaintext with Credentials (High Risk)'));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(CheckboxListTile));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Continue & Save'));
        await tester.pumpAndSettle();

        expect(await nonFileFuture, isFalse);
        expect(chmodCalled, isFalse);
        expect(writeCalled, isFalse);
        expect(find.textContaining('Failed to save exported file'), findsOneWidget);
        expect(find.textContaining('non-file URI'), findsOneWidget);
        expect(observer.lastPayload, isNotNull);
        expect(observer.lastPayload!.bytes, isNotEmpty);
        expect(observer.lastPayload!.bytes.every((b) => b == 0), isTrue);
      }

      // 2. If host context unmounts before the export dialog pops, plaintext bytes are still zeroized.
      observer.lastPayload = null;
      var saveCalled = false;
      final unmountFuture = showConfigExportDialog(
        hostCtx,
        state: appState,
        kind: ConfigExportKind.fullBundle,
        saveFile: ({required dialogTitle, required fileName, required bytes}) async {
          saveCalled = true;
          return Uri.file('/tmp/$fileName');
        },
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Plaintext with Credentials (High Risk)'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();

      // Unmount hostCtx while the modal dialog is still open on the root Navigator.
      setHostState(() => mountHost = false);
      await tester.pump();
      expect(hostCtx.mounted, isFalse);

      await tester.tap(find.widgetWithText(FilledButton, 'Continue & Save'));
      await tester.pumpAndSettle();

      expect(await unmountFuture, isFalse);
      expect(saveCalled, isFalse);
      expect(observer.lastPayload, isNotNull);
      expect(observer.lastPayload!.bytes, isNotEmpty);
      expect(observer.lastPayload!.bytes.every((b) => b == 0), isTrue);
    },
  );
}

class _PopCaptureObserver extends NavigatorObserver {
  ConfigExportPayload? lastPayload;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    unawaited(
      route.popped.then((Object? value) {
        if (value is ConfigExportPayload) {
          lastPayload = value;
        }
      }),
    );
  }
}
