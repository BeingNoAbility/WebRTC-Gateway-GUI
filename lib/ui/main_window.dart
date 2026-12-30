import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

import '../core/i18n.dart';
import '../core/ui_scale.dart';
import '../models/app_settings.dart';
import '../services/desktop_service.dart';
import '../state/app_state.dart';
import 'agents/agent_list_view.dart';
import 'dashboard/dashboard_view.dart';
import 'desktop_sidebar.dart';
import 'diagnostics/diagnostics_view.dart';
import 'logs/log_viewer_view.dart';
import 'settings/settings_view.dart';
import 'signal/signal_server_view.dart';
import 'wizard/setup_wizard_dialog.dart';

class MainWindow extends StatefulWidget {
  const MainWindow({super.key});

  @override
  State<MainWindow> createState() => _MainWindowState();
}

class _MainWindowState extends State<MainWindow> {
  bool _wizardScheduled = false;
  bool _isCloseDialogOpen = false;

  @override
  void initState() {
    super.initState();
    DesktopService.onRequestClosePrompt = _showCloseConfirmDialog;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _wizardScheduled) return;
      _wizardScheduled = true;
      final state = context.read<AppState>();
      if (state.shouldShowFirstRunWizard) {
        unawaited(SetupWizardDialog.show(context));
      }
    });
  }

  void _openSetupWizard() {
    if (!mounted) return;
    unawaited(SetupWizardDialog.show(context));
  }

  @override
  void dispose() {
    if (DesktopService.onRequestClosePrompt == _showCloseConfirmDialog) {
      DesktopService.onRequestClosePrompt = null;
    }
    super.dispose();
  }

  void _showCloseConfirmDialog() {
    if (!mounted || _isCloseDialogOpen) return;
    _isCloseDialogOpen = true;
    final state = context.read<AppState>();
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => _buildCloseConfirmDialog(state),
      ).whenComplete(() {
        _isCloseDialogOpen = false;
      }),
    );
  }

  Widget _buildCloseConfirmDialog(AppState state) {
    final i18n = AppI18n();
    var remember = false;
    return StatefulBuilder(
      builder: (ctx, setDialogState) => CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(ctx).pop()},
        child: Focus(
          autofocus: true,
          child: AlertDialog(
            scrollable: true,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                const Icon(Icons.help_outline_rounded, color: Colors.blueAccent),
                const SizedBox(width: 10),
                Flexible(child: Text(i18n.pick('关闭 WebRTC Gateway', 'Close WebRTC Gateway'))),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    i18n.pick('请选择您希望执行的关闭操作：', 'Choose what happens when closing:'),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.blue.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          i18n.pick(
                            '• 最小化到系统托盘：后台保持穿透与信令服务正常运行，通过任务栏托盘小图标可随时唤出。',
                            '• Minimize to Tray: Keep tunnels and signal server running in the background.',
                          ),
                          style: const TextStyle(fontSize: 12, height: 1.4),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          i18n.pick(
                            '• 完全退出程序：立即终止所有运行中的 Agent 和 Signal 进程并彻底退出。',
                            '• Exit Completely: Stop all running Agent & Signal processes and quit.',
                          ),
                          style: const TextStyle(
                            fontSize: 12,
                            height: 1.4,
                            color: Colors.redAccent,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      i18n.pick('记住我的选择，下次直接执行', 'Remember my choice'),
                      style: const TextStyle(fontSize: 13),
                    ),
                    value: remember,
                    onChanged: (val) => setDialogState(() => remember = val ?? false),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(i18n.t('common_cancel')),
              ),
              FilledButton.tonal(
                onPressed: () async {
                  Navigator.of(ctx).pop();
                  if (remember) {
                    state.setCloseAction(CloseAction.minimizeToTray);
                  }
                  final desktop = DesktopService.instance;
                  if (desktop != null) {
                    await desktop.hideToTray();
                  } else {
                    state.setWindowVisible(false);
                    await windowManager.hide();
                  }
                },
                child: Text(i18n.pick('最小化到托盘', 'Minimize to Tray')),
              ),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
                onPressed: () async {
                  Navigator.of(ctx).pop();
                  if (remember) {
                    state.setCloseAction(CloseAction.exitApp);
                  }
                  final desktop = DesktopService.instance;
                  if (desktop != null) {
                    await desktop.shutdownAndExit();
                  } else {
                    await state.shutdownForExit();
                  }
                },
                child: Text(i18n.pick('完全退出', 'Exit')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final nav = context
        .select<
          AppState,
          ({
            int tabIndex,
            int runningCount,
            bool signalRunning,
            String locale,
            String? loadError,
            bool writeDisabled,
          })
        >(
          (s) => (
            tabIndex: s.selectedTabIndex,
            runningCount: s.runningCount,
            signalRunning: s.isSignalRunning(),
            locale: AppI18n().currentLocale,
            loadError: s.configRepo.lastLoadError,
            writeDisabled: s.isConfigWriteDisabled,
          ),
        );
    final state = context.read<AppState>();
    final uiScale = UiScaleTheme.of(context);

    final useMeta = Platform.isMacOS;
    return CallbackShortcuts(
      bindings: {
        SingleActivator(LogicalKeyboardKey.digit1, control: !useMeta, meta: useMeta): () =>
            state.setTabIndex(0),
        SingleActivator(LogicalKeyboardKey.digit2, control: !useMeta, meta: useMeta): () =>
            state.setTabIndex(1),
        SingleActivator(LogicalKeyboardKey.digit3, control: !useMeta, meta: useMeta): () =>
            state.setTabIndex(2),
        SingleActivator(LogicalKeyboardKey.digit4, control: !useMeta, meta: useMeta): () =>
            state.setTabIndex(3),
        SingleActivator(LogicalKeyboardKey.digit5, control: !useMeta, meta: useMeta): () =>
            state.setTabIndex(4),
        SingleActivator(LogicalKeyboardKey.digit6, control: !useMeta, meta: useMeta): () =>
            state.setTabIndex(5),
        SingleActivator(LogicalKeyboardKey.keyF, control: !useMeta, meta: useMeta): () {
          if (state.selectedTabIndex == 4) {
            state.requestLogSearchFocus();
          }
        },
      },
      child: FocusScope(
        autofocus: true,
        child: Scaffold(
          body: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < (760 * uiScale.clamp(1.0, 1.35));
              return Row(
                children: [
                  DesktopSidebar(
                    selectedIndex: nav.tabIndex,
                    runningCount: nav.runningCount,
                    signalRunning: nav.signalRunning,
                    locale: nav.locale,
                    compact: compact,
                    uiScale: uiScale,
                    onSelect: state.setTabIndex,
                    onOpenWizard: _openSetupWizard,
                    onToggleLocale: state.toggleLocale,
                  ),
                  Expanded(
                    child: Column(
                      children: [
                        if (nav.loadError != null)
                          ConfigLoadErrorBanner(
                            message: nav.loadError!,
                            writeDisabled: nav.writeDisabled,
                            showSettingsButton: nav.tabIndex != 5,
                            onGoToSettings: () => state.setTabIndex(5),
                          ),
                        Expanded(child: _SmoothTabStack(selectedIndex: nav.tabIndex)),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _SmoothTabStack extends StatefulWidget {
  final int selectedIndex;

  const _SmoothTabStack({required this.selectedIndex});

  @override
  State<_SmoothTabStack> createState() => _SmoothTabStackState();
}

class _SmoothTabStackState extends State<_SmoothTabStack> with SingleTickerProviderStateMixin {
  static const int _tabCount = 6;
  final List<Widget?> _cachedPages = List<Widget?>.filled(_tabCount, null);

  late final AnimationController _transitionCtrl;
  late final Animation<double> _fadeAnimation;
  late final Animation<Offset> _slideAnimation;

  Widget _createPage(int index) {
    switch (index) {
      case 0:
        return const DashboardView();
      case 1:
        return const AgentListView();
      case 2:
        return const SignalServerView();
      case 3:
        return const DiagnosticsView();
      case 4:
        return const LogViewerView();
      case 5:
        return const SettingsView();
      default:
        return const DashboardView();
    }
  }

  @override
  void initState() {
    super.initState();
    _cachedPages[widget.selectedIndex] = _createPage(widget.selectedIndex);
    _transitionCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 140),
      value: 1.0,
    );
    final curved = CurvedAnimation(parent: _transitionCtrl, curve: Curves.easeOutCubic);
    _fadeAnimation = Tween<double>(begin: 0.65, end: 1.0).animate(curved);
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, 0.014),
      end: Offset.zero,
    ).animate(curved);
  }

  @override
  void didUpdateWidget(covariant _SmoothTabStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    final idx = widget.selectedIndex;
    if (_cachedPages[idx] == null) {
      _cachedPages[idx] = _createPage(idx);
    }
    if (idx != oldWidget.selectedIndex) {
      _transitionCtrl.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _transitionCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Only the active tab is kept onstage; inactive tabs stay Offstage with
    // tickers and semantics excluded so views can never bleed/overlap while a
    // single GPU-composited entrance animation glides on tab switch.
    return FadeTransition(
      opacity: _fadeAnimation,
      child: SlideTransition(
        position: _slideAnimation,
        child: Stack(
          fit: StackFit.expand,
          children: [
            for (var i = 0; i < _tabCount; i++)
              if (_cachedPages[i] != null)
                Offstage(
                  key: ValueKey<int>(i),
                  offstage: widget.selectedIndex != i,
                  child: TickerMode(
                    enabled: widget.selectedIndex == i,
                    child: ExcludeSemantics(
                      excluding: widget.selectedIndex != i,
                      child: RepaintBoundary(child: _cachedPages[i]),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
