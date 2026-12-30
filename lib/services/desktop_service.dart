import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';

import '../core/i18n.dart';
import '../models/app_settings.dart';
import '../models/runtime_state.dart';
import '../state/app_state.dart';

typedef _TraySnapshot = ({
  ProcessStatus signalStatus,
  bool hasStoppableAgents,
  int runningCount,
  int profilesCount,
  String locale,
});

class DesktopService with TrayListener, WindowListener {
  static const MethodChannel lifecycleChannel = MethodChannel('webrtc_gateway_gui/lifecycle');

  final AppState appState;

  static VoidCallback? onRequestClosePrompt;
  static DesktopService? instance;

  _TraySnapshot? _lastAppliedSnapshot;
  bool _isUpdatingTray = false;
  bool _trayUpdatePending = false;
  bool _trayIconInitialized = false;
  bool _supportsTrayToolTip = true;
  Future<bool>? _shutdownCleanupFuture;
  bool _isDisposed = false;
  String? _cachedTrayIconPath;
  Timer? _boundsSaveTimer;
  Completer<void>? _readyCompleter;
  Future<void> Function()? onBeforeExit;

  DesktopService(this.appState) {
    instance = this;
  }

  Future<void> init({
    bool startMinimized = false,
    @visibleForTesting Duration readyTimeout = const Duration(seconds: 5),
  }) async {
    if (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS) return;
    if (_isDisposed) return;

    try {
      await windowManager.ensureInitialized();
      if (_isDisposed) return;
      final savedW = appState.appSettings.windowWidth;
      final savedH = appState.appSettings.windowHeight;
      final savedX = appState.appSettings.windowX;
      final savedY = appState.appSettings.windowY;
      final hasSavedPos =
          savedX != null &&
          savedY != null &&
          savedX >= -3200 &&
          savedX <= 6400 &&
          savedY >= -1600 &&
          savedY <= 3600;
      final windowOptions = WindowOptions(
        size: Size(savedW ?? 1160, savedH ?? 720),
        minimumSize: const Size(840, 560),
        center: !hasSavedPos,
        skipTaskbar: false,
        title: 'WebRTC Gateway',
      );

      final readyDone = Completer<void>();
      _readyCompleter = readyDone;
      try {
        await windowManager.waitUntilReadyToShow(windowOptions, () {
          unawaited(() async {
            try {
              if (_isDisposed) return;
              try {
                await windowManager.setPreventClose(true);
              } catch (_) {}
              if (_isDisposed) return;
              if (hasSavedPos) {
                try {
                  await windowManager.setPosition(Offset(savedX, savedY));
                } catch (_) {}
              }
              if (_isDisposed) return;
              if (startMinimized) {
                appState.setWindowVisible(false);
                try {
                  await windowManager.hide();
                } catch (_) {}
              } else {
                appState.setWindowVisible(true);
                try {
                  await windowManager.show();
                } catch (_) {}
                if (_isDisposed) return;
                if (Platform.isLinux && hasSavedPos) {
                  try {
                    await windowManager.setBounds(
                      Rect.fromLTWH(savedX, savedY, savedW ?? 1160, savedH ?? 720),
                    );
                  } catch (_) {}
                }
                if (_isDisposed) return;
                try {
                  await windowManager.focus();
                } catch (_) {}
              }
            } finally {
              if (!readyDone.isCompleted) readyDone.complete();
            }
          }());
        });

        await readyDone.future.timeout(readyTimeout, onTimeout: () {});
      } finally {
        if (identical(_readyCompleter, readyDone)) {
          _readyCompleter = null;
        }
      }

      if (!_isDisposed) {
        windowManager.addListener(this);
      }
    } catch (_) {}

    if (_isDisposed) return;

    if (Platform.isMacOS) {
      lifecycleChannel.setMethodCallHandler(handleLifecycleCall);
    }

    try {
      trayManager.addListener(this);
      appState.addListener(_onAppStateChanged);
      await _updateTray();
    } catch (_) {}
  }

  _TraySnapshot _readTraySnapshot() => (
    signalStatus: appState.signalState.status,
    hasStoppableAgents: appState.hasStoppableAgents,
    runningCount: appState.runningCount,
    profilesCount: appState.profiles.length,
    locale: AppI18n().currentLocale,
  );

  void _onAppStateChanged() {
    if (_isDisposed) return;
    if (_isUpdatingTray) {
      _trayUpdatePending = true;
      return;
    }
    if (_readTraySnapshot() == _lastAppliedSnapshot) {
      return;
    }
    unawaited(_updateTray());
  }

  Future<String> _resolveTrayIconPath() async {
    if (_cachedTrayIconPath != null) return _cachedTrayIconPath!;

    if (Platform.isWindows) {
      final exeDir = p.dirname(Platform.resolvedExecutable);
      final candidates = [
        p.join(exeDir, 'app_icon.ico'),
        p.join(exeDir, 'data', 'flutter_assets', 'assets', 'icons', 'app_icon.ico'),
        p.join(Directory.current.path, 'assets', 'icons', 'app_icon.ico'),
        p.join(Directory.current.path, 'windows', 'runner', 'resources', 'app_icon.ico'),
      ];
      for (final candidate in candidates) {
        if (File(candidate).existsSync()) {
          _cachedTrayIconPath = candidate;
          return candidate;
        }
      }

      try {
        final byteData = await rootBundle.load('assets/icons/app_icon.ico');
        final tempDir = await getTemporaryDirectory();
        final file = File(p.join(tempDir.path, 'webrtc_gateway_tray.ico'));
        await file.writeAsBytes(
          byteData.buffer.asUint8List(byteData.offsetInBytes, byteData.lengthInBytes),
        );
        _cachedTrayIconPath = file.path;
        return file.path;
      } catch (_) {}
      _cachedTrayIconPath = p.join(exeDir, 'app_icon.ico');
      return _cachedTrayIconPath!;
    } else {
      _cachedTrayIconPath = 'assets/icons/tray_icon.png';
      return _cachedTrayIconPath!;
    }
  }

  static ({String tooltip, Menu menu}) _buildTrayContent(_TraySnapshot snapshot) {
    final isEnglish = snapshot.locale == 'en';
    String pick(String zh, String en) => isEnglish ? en : zh;

    final signalStatus = snapshot.signalStatus;
    final isSignalRunning = signalStatus == ProcessStatus.running;
    final canStopSignal = isSignalRunning || signalStatus == ProcessStatus.starting;
    final runningNodes = snapshot.runningCount;
    final profilesCount = snapshot.profilesCount;
    final hasStoppableAgents = snapshot.hasStoppableAgents;

    final tooltip = isSignalRunning
        ? pick(
            'WebRTC Gateway ($runningNodes 节点运行中 | 信令服务在线)',
            'WebRTC Gateway ($runningNodes agents running | Signal online)',
          )
        : pick(
            'WebRTC Gateway ($runningNodes 节点运行中)',
            'WebRTC Gateway ($runningNodes agents running)',
          );

    // NOTE: Do NOT attach MenuItem.onClick here because tray_manager invokes BOTH
    // MenuItem.onClick and TrayListener.onTrayMenuItemClick on every click.
    final menuItems = <MenuItem>[
      MenuItem(key: 'show', label: pick('显示主窗口', 'Show Window')),
      MenuItem(key: 'hide', label: pick('隐藏到托盘', 'Hide to Tray')),
      MenuItem.separator(),
      MenuItem(
        key: 'start_all',
        label: pick('启动全部穿透节点 ($profilesCount 个)', 'Start All Agents ($profilesCount)'),
        disabled: profilesCount == 0 || runningNodes == profilesCount,
      ),
      MenuItem(
        key: 'stop_all',
        label: pick('停止全部穿透节点', 'Stop All Agents'),
        disabled: !hasStoppableAgents,
      ),
      MenuItem.separator(),
      MenuItem(
        key: 'toggle_signal',
        label: canStopSignal
            ? pick('停止信令服务', 'Stop Signal Server')
            : pick('启动信令服务', 'Start Signal Server'),
        disabled: signalStatus == ProcessStatus.stopping,
      ),
    ];

    if (isSignalRunning) {
      menuItems.add(MenuItem(key: 'open_web', label: pick('打开 Web 门户控制台', 'Open Web Portal')));
    }

    menuItems.addAll([MenuItem.separator(), MenuItem(key: 'exit', label: pick('退出程序', 'Exit'))]);

    return (tooltip: tooltip, menu: Menu(items: menuItems));
  }

  Future<void> _updateTray() async {
    if (_isDisposed) return;
    if (_isUpdatingTray) {
      _trayUpdatePending = true;
      return;
    }
    _isUpdatingTray = true;

    try {
      do {
        _trayUpdatePending = false;
        if (_isDisposed) break;
        try {
          if (!_trayIconInitialized) {
            final iconPath = await _resolveTrayIconPath();
            if (_isDisposed) break;
            await trayManager.setIcon(iconPath);
            if (_isDisposed) break;
            _trayIconInitialized = true;
          }

          if (_isDisposed) break;
          // Clear pending right before snapshotting so changes arriving during
          // icon initialization are folded into this pass without duplicate IPC.
          _trayUpdatePending = false;
          final snapshot = _readTraySnapshot();
          if (snapshot == _lastAppliedSnapshot) continue;

          // Build both tooltip and menu synchronously from the captured snapshot
          // so concurrent locale/state changes across setToolTip cannot split them.
          final content = _buildTrayContent(snapshot);
          if (_supportsTrayToolTip) {
            try {
              await trayManager.setToolTip(content.tooltip);
            } on MissingPluginException {
              // tray_manager does not implement setToolTip on Linux (AppIndicator);
              // skip tooltips going forward so setContextMenu is not aborted.
              _supportsTrayToolTip = false;
            }
            if (_isDisposed) break;
          }

          await trayManager.setContextMenu(content.menu);
          if (_isDisposed) break;
          _lastAppliedSnapshot = snapshot;
        } catch (_) {
          // Invalidate applied snapshot so partial IPC failures (e.g. tooltip updated
          // before menu threw) are always repaired on the next replay or notification.
          _lastAppliedSnapshot = null;
        }
      } while (_trayUpdatePending && !_isDisposed);
    } finally {
      _isUpdatingTray = false;
    }
  }

  @visibleForTesting
  static Future<bool> Function(String rawUrl)? openExternalUrlOverride;

  static Future<bool> openExternalUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    final override = openExternalUrlOverride;
    if (override != null) {
      return override(rawUrl);
    }
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  /// Unified helper to hide window to tray while pausing background metrics polling.
  Future<void> hideToTray() async {
    await _captureWindowBounds();
    appState.setWindowVisible(false);
    try {
      await windowManager.hide();
    } catch (_) {}
  }

  /// Unified helper to restore window from tray and immediately refresh live metrics.
  Future<void> showFromTray() async {
    appState.setWindowVisible(true);
    try {
      if (await windowManager.isMinimized()) {
        await windowManager.restore();
      }
    } catch (_) {}
    try {
      await windowManager.show();
    } catch (_) {}
    try {
      await windowManager.focus();
    } catch (_) {}
  }

  void _scheduleSaveWindowBounds() {
    if (_isDisposed) return;
    _boundsSaveTimer?.cancel();
    _boundsSaveTimer = Timer(const Duration(milliseconds: 500), () {
      unawaited(_captureWindowBounds());
    });
  }

  Future<void> _captureWindowBounds() async {
    if (_isDisposed) return;
    try {
      if (await windowManager.isMinimized() ||
          await windowManager.isMaximized() ||
          !await windowManager.isVisible()) {
        return;
      }
      if (_isDisposed) return;
      final bounds = await windowManager.getBounds();
      if (_isDisposed) return;
      if (bounds.width >= 840 && bounds.height >= 560) {
        appState.saveWindowBounds(
          width: bounds.width,
          height: bounds.height,
          x: bounds.left,
          y: bounds.top,
        );
      }
    } catch (_) {}
  }

  @visibleForTesting
  Future<Object?> handleLifecycleCall(MethodCall call) async {
    if (call.method == 'requestTerminate') {
      await shutdownAndExit(terminateProcess: false);
      return true;
    }
    return null;
  }

  Future<bool> _runShutdownCleanup() async {
    _boundsSaveTimer?.cancel();
    await _captureWindowBounds();
    try {
      await appState.shutdownForExit();
      await onBeforeExit?.call();
    } catch (_) {
      _shutdownCleanupFuture = null;
      return false;
    }
    await dispose();
    try {
      await trayManager.destroy();
    } catch (_) {}
    return true;
  }

  Future<void> shutdownAndExit({bool terminateProcess = true}) async {
    final ok = await (_shutdownCleanupFuture ??= _runShutdownCleanup());
    if (!ok) {
      if (terminateProcess) {
        await showFromTray();
      }
      return;
    }
    if (terminateProcess) {
      // On macOS, window_manager's destroy() invokes NSApp.terminate(nil); skip it
      // when AppDelegate.applicationShouldTerminate is already coordinating exit.
      try {
        await windowManager.destroy();
      } catch (_) {}
      exit(0);
    }
  }

  @override
  Future<void> onTrayIconMouseDown() async {
    if (_isDisposed) return;
    try {
      final isVisible = await windowManager.isVisible();
      if (_isDisposed) return;
      if (isVisible) {
        await hideToTray();
      } else {
        await showFromTray();
      }
    } catch (_) {}
  }

  @override
  void onWindowMinimize() {
    if (_isDisposed) return;
    appState.setWindowVisible(false);
  }

  @override
  void onWindowRestore() {
    if (_isDisposed) return;
    appState.setWindowVisible(true);
  }

  @override
  void onWindowFocus() {
    if (_isDisposed) return;
    appState.setWindowVisible(true);
  }

  @override
  void onWindowResize() {
    _scheduleSaveWindowBounds();
  }

  @override
  void onWindowResized() {
    _scheduleSaveWindowBounds();
  }

  @override
  void onWindowMove() {
    _scheduleSaveWindowBounds();
  }

  @override
  void onWindowMoved() {
    _scheduleSaveWindowBounds();
  }

  @override
  Future<void> onTrayIconRightMouseDown() async {
    if (_isDisposed) return;
    try {
      await trayManager.popUpContextMenu();
    } catch (_) {}
  }

  @override
  Future<void> onTrayMenuItemClick(MenuItem menuItem) async {
    if (_isDisposed) return;
    switch (menuItem.key) {
      case 'show':
        await showFromTray();
      case 'hide':
        await hideToTray();
      case 'start_all':
        await appState.startAllAgents();
      case 'stop_all':
        await appState.stopAllAgents();
      case 'toggle_signal':
        if (appState.isSignalRunning() || appState.signalState.status == ProcessStatus.starting) {
          await appState.stopSignalServer();
        } else {
          await appState.startSignalServer();
        }
      case 'open_web':
        await openExternalUrl(
          (appState.supervisor.activeSignalConfig ?? appState.signalConfig).portalWebUrl,
        );
      case 'exit':
        await shutdownAndExit();
    }
  }

  @override
  Future<void> onWindowClose() async {
    if (_isDisposed) return;
    final action = appState.closeAction;
    if (action == CloseAction.minimizeToTray) {
      await hideToTray();
    } else if (action == CloseAction.exitApp) {
      await shutdownAndExit();
    } else {
      if (onRequestClosePrompt != null) {
        onRequestClosePrompt!();
      } else {
        await hideToTray();
      }
    }
  }

  Future<void> dispose() async {
    _isDisposed = true;
    _trayUpdatePending = false;
    _lastAppliedSnapshot = null;
    onBeforeExit = null;
    _boundsSaveTimer?.cancel();
    if (_readyCompleter != null && !_readyCompleter!.isCompleted) {
      _readyCompleter!.complete();
    }
    _readyCompleter = null;
    if (Platform.isMacOS) {
      lifecycleChannel.setMethodCallHandler(null);
    }
    appState.removeListener(_onAppStateChanged);
    trayManager.removeListener(this);
    windowManager.removeListener(this);
    if (identical(instance, this)) {
      instance = null;
    }
  }
}
