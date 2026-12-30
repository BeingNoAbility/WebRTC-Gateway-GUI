import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webrtc_gateway_gui/core/i18n.dart';
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/models/runtime_state.dart';
import 'package:webrtc_gateway_gui/services/desktop_service.dart';

import 'helpers/widget_test_helpers.dart';

void main() {
  tearDown(() => AppI18n().setLocale('zh'));

  testWidgets(
    'DesktopService replays concurrent tray updates and clears static instance on dispose',
    (WidgetTester tester) async {
      addTearDown(() => AppI18n().setLocale('zh'));
      AppI18n().setLocale('zh');

      const trayChannel = MethodChannel('tray_manager');
      const windowChannel = MethodChannel('window_manager');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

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
      appState.addProfile(AgentProfile(id: 'extra_node', name: 'Extra', nodeId: 'extra'));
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
      final startAllItem = latestItems.firstWhere((item) => item['key'] == 'start_all');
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
    'DesktopService recovers from transient tray exceptions and folds changes during setIcon',
    (WidgetTester tester) async {
      addTearDown(() => AppI18n().setLocale('zh'));
      AppI18n().setLocale('zh');

      const trayChannel = MethodChannel('tray_manager');
      const windowChannel = MethodChannel('window_manager');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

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
      expect(recoveredItems.firstWhere((item) => item['key'] == 'show')['label'], 'Show Window');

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
      expect(retriedItems.firstWhere((item) => item['key'] == 'show')['label'], '显示主窗口');
    },
  );

  testWidgets(
    'DesktopService keeps tray tooltip and menu locale in sync across setToolTip/setContextMenu bounce',
    (WidgetTester tester) async {
      addTearDown(() => AppI18n().setLocale('zh'));
      AppI18n().setLocale('zh');

      const trayChannel = MethodChannel('tray_manager');
      const windowChannel = MethodChannel('window_manager');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      final tooltips = <String>[];
      final menus = <Map<dynamic, dynamic>>[];
      Completer<void>? tooltipEntered;
      Completer<void>? releaseToolTip;
      Completer<void>? menuEntered;
      Completer<void>? releaseMenu;

      String menuLabel(Map<dynamic, dynamic> menu, String key) {
        final items = (menu['items'] as List<dynamic>).whereType<Map<dynamic, dynamic>>();
        return items.firstWhere((item) => item['key'] == key)['label'] as String;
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
      appState.addProfile(AgentProfile(id: 'bounce_node', name: 'Bounce', nodeId: 'bounce'));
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
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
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
      appState.addProfile(AgentProfile(id: 'stay_en_node', name: 'StayEn', nodeId: 'stay-en'));
      await stayEnTooltipEntered.future;
      appState.toggleLocale(); // zh -> en during setToolTip (stays en)
      stayEnToolTipGate.complete();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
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
            reason: 'Tray tooltip and menu item "${item['key']}" ($label) diverged at pass $i',
          );
        }
      }
    },
  );

  testWidgets('DesktopService applies Linux tray context menu when setToolTip is unimplemented', (
    WidgetTester tester,
  ) async {
    addTearDown(() => AppI18n().setLocale('zh'));
    AppI18n().setLocale('zh');

    const trayChannel = MethodChannel('tray_manager');
    const windowChannel = MethodChannel('window_manager');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    var iconAttempts = 0;
    var tooltipAttempts = 0;
    var popUpAttempts = 0;
    final menus = <Map<dynamic, dynamic>>[];

    String menuLabel(Map<dynamic, dynamic> menu, String key) {
      final items = (menu['items'] as List<dynamic>).whereType<Map<dynamic, dynamic>>();
      return items.firstWhere((item) => item['key'] == key)['label'] as String;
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
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    expect(menus.length, 1);
    expect(tooltipAttempts, 1);

    // Subsequent real state changes update the menu directly without retrying
    // the unsupported setToolTip method.
    appState.toggleLocale();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    expect(tooltipAttempts, 1);
    expect(menus.length, 2);
    expect(menuLabel(menus.last, 'show'), 'Show Window');

    // Right-click menu popup must also tolerate MissingPluginException gracefully.
    await expectLater(desktop.onTrayIconRightMouseDown(), completes);
    expect(popUpAttempts, 1);
  });

  testWidgets(
    'DesktopService recovers from setToolTip PlatformException and aborts cleanly on dispose mid-IPC',
    (WidgetTester tester) async {
      addTearDown(() => AppI18n().setLocale('zh'));
      AppI18n().setLocale('zh');

      const trayChannel = MethodChannel('tray_manager');
      const windowChannel = MethodChannel('window_manager');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      final tooltips = <String>[];
      final menus = <Map<dynamic, dynamic>>[];
      Completer<void>? iconEntered;
      Completer<void>? releaseIcon;
      Completer<void>? tooltipEntered;
      Completer<void>? releaseToolTip;
      var failNextToolTip = false;
      var failGatedToolTip = false;

      String menuLabel(Map<dynamic, dynamic> menu, String key) {
        final items = (menu['items'] as List<dynamic>).whereType<Map<dynamic, dynamic>>();
        return items.firstWhere((item) => item['key'] == key)['label'] as String;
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
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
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
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      expect(tooltips.length, 2);
      expect(menus.length, 2);

      appState.setTabIndex(2); // unrelated notification triggers repair in en
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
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
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();

      expect(menus.length, 3);
      appState.toggleLocale();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      expect(menus.length, 3);
    },
  );
}
