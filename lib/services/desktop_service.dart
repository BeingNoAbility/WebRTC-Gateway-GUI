import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';

import '../core/i18n.dart';
import '../models/app_settings.dart';
import '../models/runtime_state.dart';
import '../state/app_state.dart';

class DesktopService with TrayListener, WindowListener {
  final AppState appState;

  static VoidCallback? onRequestClosePrompt;
  static DesktopService? instance;

  int _lastRunningCount = -1;
  ProcessStatus? _lastSignalStatus;
  bool _lastHasStoppableAgents = false;
  int _lastProfilesCount = -1;
  String _lastLocale = '';
  bool _isUpdatingTray = false;
  bool _trayIconInitialized = false;
  bool _isExiting = false;
  String? _cachedTrayIconPath;
  Timer? _boundsSaveTimer;
  Future<void> Function()? onBeforeExit;

  DesktopService(this.appState) {
    instance = this;
  }

  Future<void> init({bool startMinimized = false}) async {
    if (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS) return;

    try {
      await windowManager.ensureInitialized();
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
        backgroundColor: Colors.transparent,
        skipTaskbar: false,
        title: 'WebRTC Gateway',
      );

      await windowManager.waitUntilReadyToShow(windowOptions, () async {
        await windowManager.setPreventClose(true);
        if (hasSavedPos) {
          try {
            await windowManager.setPosition(Offset(savedX, savedY));
          } catch (_) {}
        }
        if (startMinimized) {
          appState.setWindowVisible(false);
          await windowManager.hide();
        } else {
          appState.setWindowVisible(true);
          await windowManager.show();
          await windowManager.focus();
        }
      });

      windowManager.addListener(this);
    } catch (_) {}

    try {
      trayManager.addListener(this);
      await _updateTray();
      appState.addListener(_onAppStateChanged);
    } catch (_) {}
  }

  void _onAppStateChanged() {
    final signalStatus = appState.signalState.status;
    final hasStoppableAgents = appState.hasStoppableAgents;
    final runningNodes = appState.runningCount;
    final profilesCount = appState.profiles.length;
    final locale = AppI18n().currentLocale;

    if (signalStatus == _lastSignalStatus &&
        hasStoppableAgents == _lastHasStoppableAgents &&
        runningNodes == _lastRunningCount &&
        profilesCount == _lastProfilesCount &&
        locale == _lastLocale) {
      return;
    }

    _lastSignalStatus = signalStatus;
    _lastHasStoppableAgents = hasStoppableAgents;
    _lastRunningCount = runningNodes;
    _lastProfilesCount = profilesCount;
    _lastLocale = locale;

    unawaited(_updateTray());
  }

  Future<String> _resolveTrayIconPath() async {
    if (_cachedTrayIconPath != null) return _cachedTrayIconPath!;

    if (Platform.isWindows) {
      final exeDir = p.dirname(Platform.resolvedExecutable);
      final candidates = [
        p.join(exeDir, 'app_icon.ico'),
        p.join(
          exeDir,
          'data',
          'flutter_assets',
          'assets',
          'icons',
          'app_icon.ico',
        ),
        p.join(Directory.current.path, 'assets', 'icons', 'app_icon.ico'),
        p.join(
          Directory.current.path,
          'windows',
          'runner',
          'resources',
          'app_icon.ico',
        ),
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
          byteData.buffer.asUint8List(
            byteData.offsetInBytes,
            byteData.lengthInBytes,
          ),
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

  Future<void> _updateTray() async {
    if (_isUpdatingTray) return;
    _isUpdatingTray = true;

    try {
      if (!_trayIconInitialized) {
        final iconPath = await _resolveTrayIconPath();
        await trayManager.setIcon(iconPath);
        _trayIconInitialized = true;
      }

      final isEn = AppI18n().currentLocale == 'en';
      final isSignalRunning = appState.isSignalRunning();
      final signalStatus = appState.signalState.status;
      final canStopSignal =
          isSignalRunning || signalStatus == ProcessStatus.starting;
      final runningNodes = appState.runningCount;
      final tooltip = isEn
          ? (isSignalRunning
                ? 'WebRTC Gateway ($runningNodes agents running | Signal online)'
                : 'WebRTC Gateway ($runningNodes agents running)')
          : (isSignalRunning
                ? 'WebRTC Gateway ($runningNodes 节点运行中 | 信令服务在线)'
                : 'WebRTC Gateway ($runningNodes 节点运行中)');
      await trayManager.setToolTip(tooltip);

      // NOTE: Do NOT attach MenuItem.onClick here because tray_manager invokes BOTH
      // MenuItem.onClick and TrayListener.onTrayMenuItemClick on every click.
      final menuItems = <MenuItem>[
        MenuItem(key: 'show', label: isEn ? 'Show Window' : '显示主窗口'),
        MenuItem(key: 'hide', label: isEn ? 'Hide to Tray' : '隐藏到托盘'),
        MenuItem.separator(),
        MenuItem(
          key: 'start_all',
          label: isEn
              ? 'Start All Agents (${appState.profiles.length})'
              : '启动全部穿透节点 (${appState.profiles.length} 个)',
          disabled:
              appState.profiles.isEmpty ||
              runningNodes == appState.profiles.length,
        ),
        MenuItem(
          key: 'stop_all',
          label: isEn ? 'Stop All Agents' : '停止全部穿透节点',
          disabled: !appState.hasStoppableAgents,
        ),
        MenuItem.separator(),
        MenuItem(
          key: 'toggle_signal',
          label: canStopSignal
              ? (isEn ? 'Stop Signal Server' : '停止信令服务')
              : (isEn ? 'Start Signal Server' : '启动信令服务'),
          disabled: signalStatus == ProcessStatus.stopping,
        ),
      ];

      if (isSignalRunning) {
        menuItems.add(
          MenuItem(
            key: 'open_web',
            label: isEn ? 'Open Web Portal' : '打开 Web 门户控制台',
          ),
        );
      }

      menuItems.addAll([
        MenuItem.separator(),
        MenuItem(key: 'exit', label: isEn ? 'Exit' : '退出程序'),
      ]);

      final menu = Menu(items: menuItems);
      await trayManager.setContextMenu(menu);
    } catch (_) {
    } finally {
      _isUpdatingTray = false;
    }
  }

  static Future<bool> openExternalUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  /// Unified helper to hide window to tray while pausing background metrics polling.
  Future<void> hideToTray() async {
    appState.setWindowVisible(false);
    try {
      await windowManager.hide();
    } catch (_) {}
  }

  /// Unified helper to restore window from tray and immediately refresh live metrics.
  Future<void> showFromTray() async {
    appState.setWindowVisible(true);
    try {
      await windowManager.show();
      await windowManager.focus();
    } catch (_) {}
  }

  void _scheduleSaveWindowBounds() {
    _boundsSaveTimer?.cancel();
    _boundsSaveTimer = Timer(const Duration(milliseconds: 500), () {
      unawaited(_captureWindowBounds());
    });
  }

  Future<void> _captureWindowBounds() async {
    try {
      if (await windowManager.isMinimized() ||
          await windowManager.isMaximized() ||
          !await windowManager.isVisible()) {
        return;
      }
      final bounds = await windowManager.getBounds();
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

  Future<void> shutdownAndExit() async {
    if (_isExiting) return;
    _isExiting = true;
    _boundsSaveTimer?.cancel();
    try {
      await appState.shutdownForExit();
      await onBeforeExit?.call();
    } catch (_) {
      _isExiting = false;
      await showFromTray();
      return;
    }
    await dispose();
    try {
      await trayManager.destroy();
    } catch (_) {}
    try {
      await windowManager.destroy();
    } catch (_) {}
    exit(0);
  }

  @override
  Future<void> onTrayIconMouseDown() async {
    final isVisible = await windowManager.isVisible();
    if (isVisible) {
      await hideToTray();
    } else {
      await showFromTray();
    }
  }

  @override
  void onWindowMinimize() {
    appState.setWindowVisible(false);
  }

  @override
  void onWindowRestore() {
    appState.setWindowVisible(true);
  }

  @override
  void onWindowFocus() {
    appState.setWindowVisible(true);
  }

  @override
  void onWindowResized() {
    _scheduleSaveWindowBounds();
  }

  @override
  void onWindowMoved() {
    _scheduleSaveWindowBounds();
  }

  @override
  Future<void> onTrayIconRightMouseDown() async {
    await trayManager.popUpContextMenu();
  }

  @override
  Future<void> onTrayMenuItemClick(MenuItem menuItem) async {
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
        if (appState.isSignalRunning() ||
            appState.signalState.status == ProcessStatus.starting) {
          await appState.stopSignalServer();
        } else {
          await appState.startSignalServer();
        }
      case 'open_web':
        await openExternalUrl(appState.signalConfig.portalWebUrl);
      case 'exit':
        await shutdownAndExit();
    }
  }

  @override
  Future<void> onWindowClose() async {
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
    _boundsSaveTimer?.cancel();
    appState.removeListener(_onAppStateChanged);
    trayManager.removeListener(this);
    windowManager.removeListener(this);
  }
}
