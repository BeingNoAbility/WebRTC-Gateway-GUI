import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../models/app_settings.dart';
import '../../services/binary_manager.dart';
import '../../services/desktop_service.dart';
import '../../services/update_service.dart';
import '../../state/app_state.dart';
import '../common/config_transfer_dialogs.dart';
import '../common/safe_file_picker.dart';
import 'settings_binary_card.dart';
import 'settings_display_and_backup_cards.dart';
import 'settings_release_card.dart';

class SettingsView extends StatefulWidget {
  const SettingsView({super.key});

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  String? _detectedAgentVersion;
  String? _detectedSignalVersion;
  bool _agentValid = false;
  bool _signalValid = false;

  bool _isTogglingAutostart = false;

  late TextEditingController _mirrorCtrl;
  bool _isCheckingGui = false;
  String? _latestGuiTag;

  @override
  void initState() {
    super.initState();
    final state = context.read<AppState>();
    _mirrorCtrl = TextEditingController(text: state.githubMirror);
    unawaited(_inspectBinaries());
  }

  @override
  void dispose() {
    _mirrorCtrl.dispose();
    super.dispose();
  }

  Future<void> _inspectBinaries() async {
    final state = context.read<AppState>();
    final i18n = AppI18n();

    final agentPath = await state.binaryManager.resolveAgentPath();
    final agentInfo = await state.binaryManager.inspectBinary(
      agentPath,
      expectedRole: CoreRole.agent,
    );

    final signalPath = await state.binaryManager.resolveSignalPath();
    final signalInfo = await state.binaryManager.inspectBinary(
      signalPath,
      expectedRole: CoreRole.signal,
    );

    if (mounted) {
      setState(() {
        _agentValid = agentInfo.isValid;
        _signalValid = signalInfo.isValid;
        _detectedAgentVersion =
            agentInfo.error ??
            agentInfo.version ??
            i18n.pick('未检测到可用程序', 'No valid binary detected');
        _detectedSignalVersion =
            signalInfo.error ??
            signalInfo.version ??
            i18n.pick('未检测到可用程序', 'No valid binary detected');
      });
    }
  }

  Future<void> _chooseCustomAgentBinary() async {
    final state = context.read<AppState>();
    final result = await SafeFilePicker.pickFiles(
      context: context,
      dialogTitle: AppI18n().pick('选择自定义 Agent 核心程序', 'Select Custom Agent Binary'),
    );
    if (result.isNotEmpty && result.first.path != null) {
      await state.binaryManager.setCustomAgentPath(result.first.path);
      await _inspectBinaries();
      if (mounted) setState(() {});
    }
  }

  Future<void> _resetCustomAgentBinary() async {
    final state = context.read<AppState>();
    await state.binaryManager.setCustomAgentPath(null);
    await _inspectBinaries();
    if (mounted) setState(() {});
  }

  Future<void> _chooseCustomSignalBinary() async {
    final state = context.read<AppState>();
    final result = await SafeFilePicker.pickFiles(
      context: context,
      dialogTitle: AppI18n().pick('选择自定义 Signal 核心程序', 'Select Custom Signal Binary'),
    );
    if (result.isNotEmpty && result.first.path != null) {
      await state.binaryManager.setCustomSignalPath(result.first.path);
      await _inspectBinaries();
      if (mounted) setState(() {});
    }
  }

  Future<void> _resetCustomSignalBinary() async {
    final state = context.read<AppState>();
    await state.binaryManager.setCustomSignalPath(null);
    await _inspectBinaries();
    if (mounted) setState(() {});
  }

  Future<void> _toggleAutostart(AppState state, bool val) async {
    final i18n = AppI18n();
    setState(() => _isTogglingAutostart = true);
    final ok = await state.setStartOnBoot(val);
    if (!mounted) return;
    setState(() => _isTogglingAutostart = false);
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.redAccent,
          content: Text(
            i18n.pick(
              val ? '无法启用开机自启动，请检查操作系统权限或启动项设置' : '无法关闭开机自启动，请检查系统启动项权限',
              val
                  ? 'Failed to enable launch at startup. Check OS permissions or login items.'
                  : 'Failed to disable launch at startup. Check OS login item permissions.',
            ),
          ),
        ),
      );
    }
  }

  Future<void> _checkGuiUpdate() async {
    final i18n = AppI18n();
    setState(() => _isCheckingGui = true);
    final tag = await UpdateService.fetchLatestGuiTag(mirrorPrefix: _mirrorCtrl.text);
    if (mounted) {
      setState(() {
        _isCheckingGui = false;
        _latestGuiTag = tag;
      });
      final String msg;
      if (tag == null) {
        msg = i18n.pick(
          '检查 GUI 更新失败，请检查网络或配置回退代理',
          'Failed to check GUI updates. Check network or fallback mirror.',
        );
      } else if (UpdateService.isNewerVersion(tag)) {
        msg = i18n.pick(
          '发现新版本 $tag（当前 ${UpdateService.currentGuiVersion}）',
          'New GUI release $tag available (current ${UpdateService.currentGuiVersion})',
        );
      } else {
        msg = i18n.pick(
          '当前已是最新版本 (${UpdateService.currentGuiVersion})',
          'GUI is up to date (${UpdateService.currentGuiVersion})',
        );
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<void> _openReleasePage(String url) async {
    final opened = await DesktopService.openExternalUrl(url);
    if (opened || !mounted) return;
    final i18n = AppI18n();
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(i18n.pick('无法打开发布页', 'Could not open release page'))));
  }

  Future<void> _exportAllConfig() async {
    final state = context.read<AppState>();
    await showConfigExportDialog(context, state: state, kind: ConfigExportKind.fullBundle);
  }

  Future<void> _exportUpstreamAgentYaml() async {
    final state = context.read<AppState>();
    await showConfigExportDialog(context, state: state, kind: ConfigExportKind.agentYaml);
  }

  Future<void> _exportUpstreamSignalYaml() async {
    final state = context.read<AppState>();
    await showConfigExportDialog(context, state: state, kind: ConfigExportKind.signalYaml);
  }

  Future<void> _importAnyConfig() async {
    final state = context.read<AppState>();
    await importConfigWithDialog(
      context,
      state,
      onImported: () {
        if (!mounted) return;
        _mirrorCtrl.text = state.githubMirror;
      },
    );
  }

  Future<void> _confirmResetUnreadableConfig(AppState state) async {
    final i18n = AppI18n();
    if (state.supervisor.hasActiveProcesses) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.orange.shade800,
          content: Text(
            i18n.pick(
              '请先停止所有运行中的穿透节点和信令服务后再重置配置。',
              'Stop all running agents and the signal server before resetting configuration.',
            ),
          ),
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Icon(Icons.restore_rounded, color: Theme.of(ctx).colorScheme.error),
            const SizedBox(width: 10),
            Expanded(child: Text(i18n.pick('保留备份并重置配置', 'Backup & Reset Configuration'))),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Text(
            i18n.pick(
              '原配置文件将被自动备份为 ".unreadable-*" 文件，随后恢复为默认配置并重新启用保存。确定继续吗？',
              'The existing config file will be backed up to ".unreadable-*" before restoring defaults and re-enabling saving. Continue?',
            ),
            style: const TextStyle(height: 1.45),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(i18n.t('common_cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(i18n.pick('确认备份并重置', 'Backup & Reset')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await state.resetUnreadableConfig();
      if (!mounted) return;
      _mirrorCtrl.text = state.githubMirror;
      final saveErr = state.configRepo.lastSaveError;
      if (saveErr != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.redAccent,
            content: Text(
              i18n.pick(
                '已恢复默认配置，但写入磁盘失败：$saveErr',
                'Defaults restored in memory, but saving to disk failed: $saveErr',
              ),
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              i18n.pick(
                '已保留原文件备份并重置配置，保存功能已恢复。',
                'Original file backed up and configuration reset. Saving is re-enabled.',
              ),
            ),
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.redAccent,
          content: Text(i18n.pick('重置配置失败：$error', 'Failed to reset configuration: $error')),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final i18n = AppI18n();
    final isPortable = state.configRepo.isPortable;
    final loadError = state.configRepo.lastLoadError;
    final saveError = state.configRepo.lastSaveError;
    final colorScheme = Theme.of(context).colorScheme;
    final muted = colorScheme.onSurfaceVariant;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            i18n.t('nav_settings'),
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 20),

          // 1. System & Window Behavior Card
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(20.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.desktop_windows_rounded, color: Colors.blueAccent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          i18n.pick('桌面与系统行为', 'System & Desktop Behavior'),
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.power_settings_new_rounded, color: Colors.blueAccent),
                    title: Text(i18n.pick('开机静默自启动', 'Launch Minimized at Startup')),
                    subtitle: Text(
                      i18n.pick(
                        '系统登录时自动启动并缩入托盘，配合节点的“随软件启动”即可实现后台无感穿透',
                        'Starts minimized in tray on login (enable node auto-start in Agent settings)',
                      ),
                    ),
                    trailing: _isTogglingAutostart
                        ? const SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Switch(
                            value: state.startOnBoot,
                            activeThumbColor: Colors.blueAccent,
                            onChanged: (val) => unawaited(_toggleAutostart(state, val)),
                          ),
                  ),
                  const Divider(height: 20),

                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.close_fullscreen_rounded, color: Colors.blueAccent),
                    title: Text(i18n.pick('点击主窗口关闭按钮时', 'On Window Close')),
                    subtitle: Text(
                      i18n.pick('配置点击右上角 "X" 按钮时的默认行为', 'Action when clicking the close button'),
                    ),
                    trailing: DropdownButton<CloseAction>(
                      value: state.closeAction,
                      underline: const SizedBox(),
                      items: [
                        DropdownMenuItem(
                          value: CloseAction.prompt,
                          child: Text(i18n.pick('每次询问确认', 'Ask every time')),
                        ),
                        DropdownMenuItem(
                          value: CloseAction.minimizeToTray,
                          child: Text(i18n.pick('最小化到托盘', 'Minimize to Tray')),
                        ),
                        DropdownMenuItem(
                          value: CloseAction.exitApp,
                          child: Text(i18n.pick('直接退出程序', 'Exit Application')),
                        ),
                      ],
                      onChanged: (action) {
                        if (action != null) state.setCloseAction(action);
                      },
                    ),
                  ),
                  const Divider(height: 20),

                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.palette_outlined, color: Colors.blueAccent),
                    title: Text(i18n.t('settings_theme_label')),
                    subtitle: Text(
                      i18n.pick('支持浅色、深色模式或跟随系统外观', 'Choose Light, Dark, or System appearance'),
                    ),
                    trailing: DropdownButton<AppThemePreference>(
                      value: state.themePreference,
                      underline: const SizedBox(),
                      items: [
                        DropdownMenuItem(
                          value: AppThemePreference.system,
                          child: Text(i18n.t('settings_theme_system')),
                        ),
                        DropdownMenuItem(
                          value: AppThemePreference.light,
                          child: Text(i18n.t('settings_theme_light')),
                        ),
                        DropdownMenuItem(
                          value: AppThemePreference.dark,
                          child: Text(i18n.t('settings_theme_dark')),
                        ),
                      ],
                      onChanged: (pref) {
                        if (pref != null) state.setThemePreference(pref);
                      },
                    ),
                  ),
                  const Divider(height: 20),

                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.folder_special_rounded, color: Colors.green),
                    title: Text(i18n.pick('存储模式', 'Storage Mode')),
                    subtitle: Text(
                      isPortable
                          ? i18n.pick(
                              '当前启用绿色便携模式：配置文件保存在程序目录下的 "data/webrtc_gateway_config.json"。',
                              'Portable Mode: config stored in local "data/webrtc_gateway_config.json".',
                            )
                          : i18n.pick(
                              '当前运行在受保护目录，配置文件存储在系统应用数据目录中。',
                              'Standard Mode: config stored in OS application support directory.',
                            ),
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: Chip(
                      backgroundColor: (isPortable ? Colors.green : muted).withValues(alpha: 0.12),
                      label: Text(
                        isPortable ? i18n.pick('便携免安装', 'Portable') : i18n.pick('标准目录', 'Standard'),
                        style: TextStyle(
                          color: isPortable ? Colors.green : muted,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  if (loadError != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: colorScheme.errorContainer.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: colorScheme.error.withValues(alpha: 0.4)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.error_outline_rounded, color: colorScheme.error),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  state.isConfigWriteDisabled
                                      ? i18n.pick(
                                          '读取配置失败（已暂停写入以保护原文件）',
                                          'Configuration load failed (saving disabled to protect file)',
                                        )
                                      : i18n.pick('读取配置失败', 'Configuration load failed'),
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: colorScheme.error,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(loadError, style: const TextStyle(fontSize: 12.5, height: 1.4)),
                          if (state.isConfigWriteDisabled) ...[
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 10,
                              runSpacing: 8,
                              children: [
                                FilledButton.tonalIcon(
                                  onPressed: () => unawaited(_importAnyConfig()),
                                  icon: const Icon(Icons.file_open_rounded, size: 16),
                                  label: Text(i18n.pick('导入备份恢复', 'Import Backup')),
                                ),
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: colorScheme.error,
                                    side: BorderSide(
                                      color: colorScheme.error.withValues(alpha: 0.6),
                                    ),
                                  ),
                                  onPressed: () => unawaited(_confirmResetUnreadableConfig(state)),
                                  icon: const Icon(Icons.restore_rounded, size: 16),
                                  label: Text(i18n.pick('保留备份并重置配置', 'Backup & Reset Config')),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                  if (saveError != null)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.error_outline, color: colorScheme.error),
                      title: Text(i18n.pick('保存配置失败', 'Configuration save failed')),
                      subtitle: Text(saveError),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),

          // 2. Display & Font Scaling Card
          SettingsDisplayScalingCard(
            fontScale: state.fontScale,
            autoDpi: state.autoDpi,
            customDpiScale: state.customDpiScale,
            onReset: state.resetDisplayScaling,
            onFontScaleChanged: state.setFontScale,
            onAutoDpiChanged: state.setAutoDpi,
            onCustomDpiScaleChanged: state.setCustomDpiScale,
          ),
          const SizedBox(height: 20),

          // 3. Binary Management Card
          SettingsBinaryCard(
            customAgentPath: state.binaryManager.customAgentPath,
            customSignalPath: state.binaryManager.customSignalPath,
            detectedAgentVersion: _detectedAgentVersion,
            detectedSignalVersion: _detectedSignalVersion,
            agentValid: _agentValid,
            signalValid: _signalValid,
            onChooseAgent: () => unawaited(_chooseCustomAgentBinary()),
            onResetAgent: () => unawaited(_resetCustomAgentBinary()),
            onChooseSignal: () => unawaited(_chooseCustomSignalBinary()),
            onResetSignal: () => unawaited(_resetCustomSignalBinary()),
          ),
          const SizedBox(height: 20),

          // 4. Backup / Restore Card
          SettingsBackupCard(
            credentialStorageMode: state.credentialStorageMode,
            onExportAll: () => unawaited(_exportAllConfig()),
            onExportAgentYaml: () => unawaited(_exportUpstreamAgentYaml()),
            onExportSignalYaml: () => unawaited(_exportUpstreamSignalYaml()),
            onImportAny: () => unawaited(_importAnyConfig()),
          ),
          const SizedBox(height: 20),

          // 5. Release Card
          SettingsReleaseCard(
            mirrorController: _mirrorCtrl,
            isCheckingGui: _isCheckingGui,
            latestGuiTag: _latestGuiTag,
            onMirrorSelected: (mirror) {
              setState(() => _mirrorCtrl.text = mirror);
              state.setGithubMirror(mirror);
            },
            onMirrorChanged: state.setGithubMirror,
            onCheckGuiUpdate: () => unawaited(_checkGuiUpdate()),
            onOpenReleasePage: (url) => unawaited(_openReleasePage(url)),
          ),
        ],
      ),
    );
  }
}
