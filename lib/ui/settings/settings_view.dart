import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../models/app_settings.dart';
import '../../services/binary_manager.dart';
import '../../services/config_repository.dart';
import '../../services/desktop_service.dart';
import '../../services/update_service.dart';
import '../../state/app_state.dart';
import '../common/config_transfer_dialogs.dart';
import 'settings_binary_card.dart';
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
        _detectedAgentVersion = agentInfo.error ??
            agentInfo.version ??
            i18n.pick('未检测到可用程序', 'No valid binary detected');
        _detectedSignalVersion = signalInfo.error ??
            signalInfo.version ??
            i18n.pick('未检测到可用程序', 'No valid binary detected');
      });
    }
  }

  Future<void> _chooseCustomAgentBinary() async {
    final state = context.read<AppState>();
    final result = await FilePicker.pickFiles();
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
    final result = await FilePicker.pickFiles();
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
              val
                  ? '无法启用开机自启动，请检查操作系统权限或启动项设置'
                  : '无法关闭开机自启动，请检查系统启动项权限',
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
    final tag = await UpdateService.fetchLatestGuiTag(
      mirrorPrefix: _mirrorCtrl.text,
    );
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
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(i18n.pick('无法打开发布页', 'Could not open release page')),
      ),
    );
  }

  Future<void> _exportAllConfig() async {
    final state = context.read<AppState>();
    await showConfigExportDialog(
      context,
      state: state,
      kind: ConfigExportKind.fullBundle,
    );
  }

  Future<void> _exportUpstreamAgentYaml() async {
    final state = context.read<AppState>();
    await showConfigExportDialog(
      context,
      state: state,
      kind: ConfigExportKind.agentYaml,
    );
  }

  Future<void> _exportUpstreamSignalYaml() async {
    final state = context.read<AppState>();
    await showConfigExportDialog(
      context,
      state: state,
      kind: ConfigExportKind.signalYaml,
    );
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
            Expanded(
              child: Text(
                i18n.pick('保留备份并重置配置', 'Backup & Reset Configuration'),
              ),
            ),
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
          content: Text(
            i18n.pick('重置配置失败：$error', 'Failed to reset configuration: $error'),
          ),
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
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(20.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.desktop_windows_rounded,
                        color: Colors.blueAccent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          i18n.pick('桌面与系统行为', 'System & Desktop Behavior'),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.power_settings_new_rounded,
                      color: Colors.blueAccent,
                    ),
                    title: Text(
                      i18n.pick('开机静默自启动', 'Launch Minimized at Startup'),
                    ),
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
                            onChanged: (val) =>
                                unawaited(_toggleAutostart(state, val)),
                          ),
                  ),
                  const Divider(height: 20),

                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.close_fullscreen_rounded,
                      color: Colors.blueAccent,
                    ),
                    title: Text(
                      i18n.pick('点击主窗口关闭按钮时', 'On Window Close'),
                    ),
                    subtitle: Text(
                      i18n.pick(
                        '配置点击右上角 "X" 按钮时的默认行为',
                        'Action when clicking the close button',
                      ),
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
                    leading: const Icon(
                      Icons.palette_outlined,
                      color: Colors.blueAccent,
                    ),
                    title: Text(i18n.t('settings_theme_label')),
                    subtitle: Text(
                      i18n.pick(
                        '支持浅色、深色模式或跟随系统外观',
                        'Choose Light, Dark, or System appearance',
                      ),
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
                    leading: const Icon(
                      Icons.folder_special_rounded,
                      color: Colors.green,
                    ),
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
                      backgroundColor: (isPortable ? Colors.green : muted)
                          .withValues(alpha: 0.12),
                      label: Text(
                        isPortable
                            ? i18n.pick('便携免安装', 'Portable')
                            : i18n.pick('标准目录', 'Standard'),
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
                        color: colorScheme.errorContainer.withValues(
                          alpha: 0.45,
                        ),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: colorScheme.error.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.error_outline_rounded,
                                color: colorScheme.error,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  state.isConfigWriteDisabled
                                      ? i18n.pick(
                                          '读取配置失败（已暂停写入以保护原文件）',
                                          'Configuration load failed (saving disabled to protect file)',
                                        )
                                      : i18n.pick(
                                          '读取配置失败',
                                          'Configuration load failed',
                                        ),
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: colorScheme.error,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            loadError,
                            style: const TextStyle(fontSize: 12.5, height: 1.4),
                          ),
                          if (state.isConfigWriteDisabled) ...[
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 10,
                              runSpacing: 8,
                              children: [
                                FilledButton.tonalIcon(
                                  onPressed: () =>
                                      unawaited(_importAnyConfig()),
                                  icon: const Icon(
                                    Icons.file_open_rounded,
                                    size: 16,
                                  ),
                                  label: Text(
                                    i18n.pick('导入备份恢复', 'Import Backup'),
                                  ),
                                ),
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: colorScheme.error,
                                    side: BorderSide(
                                      color: colorScheme.error.withValues(
                                        alpha: 0.6,
                                      ),
                                    ),
                                  ),
                                  onPressed: () => unawaited(
                                    _confirmResetUnreadableConfig(state),
                                  ),
                                  icon: const Icon(
                                    Icons.restore_rounded,
                                    size: 16,
                                  ),
                                  label: Text(
                                    i18n.pick(
                                      '保留备份并重置配置',
                                      'Backup & Reset Config',
                                    ),
                                  ),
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
                      leading: Icon(
                        Icons.error_outline,
                        color: colorScheme.error,
                      ),
                      title: Text(
                        i18n.pick('保存配置失败', 'Configuration save failed'),
                      ),
                      subtitle: Text(saveError),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),

          // 2. Display & Font Scaling Card
          Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(20.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.format_size_rounded,
                        color: Colors.indigoAccent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          i18n.pick('界面缩放与字体显示', 'Display & Font Scaling'),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        onPressed: state.resetDisplayScaling,
                        icon: const Icon(Icons.restore_rounded, size: 16),
                        label: Text(i18n.pick('恢复默认比例', 'Reset')),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  _AdaptiveSliderRow(
                    label: i18n.pick('全局字体大小缩放:', 'Font Scale:'),
                    valueText: '${(state.fontScale * 100).round()}%',
                    accentColor: Colors.blueAccent,
                    slider: Slider(
                      value: state.fontScale,
                      min: 0.80,
                      max: 1.40,
                      divisions: 12,
                      label: '${(state.fontScale * 100).round()}%',
                      onChanged: state.setFontScale,
                    ),
                  ),
                  const Divider(height: 16),

                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      i18n.pick('自动跟随系统 DPI 缩放', 'Follow OS DPI Scaling'),
                    ),
                    subtitle: Text(
                      i18n.pick(
                        '开启后遵循系统原生 Per-Monitor DPI；关闭后按自定义倍率自适应调整字体、控件密度与响应式布局',
                        'Uses native OS Per-Monitor DPI; disable to adapt typography, control density, and layout',
                      ),
                    ),
                    trailing: Switch(
                      value: state.autoDpi,
                      activeThumbColor: Colors.indigoAccent,
                      onChanged: state.setAutoDpi,
                    ),
                  ),

                  if (!state.autoDpi) ...[
                    const SizedBox(height: 8),
                    _AdaptiveSliderRow(
                      label: i18n.pick(
                        '自定义界面自适应倍率:',
                        'Custom Adaptive UI Scale:',
                      ),
                      valueText: '${(state.customDpiScale * 100).round()}%',
                      accentColor: Colors.indigoAccent,
                      slider: Slider(
                        value: state.customDpiScale,
                        min: 0.75,
                        max: 2.00,
                        divisions: 25,
                        label: '${(state.customDpiScale * 100).round()}%',
                        onChanged: state.setCustomDpiScale,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          i18n.pick('快捷档位: ', 'Quick presets: '),
                          style: TextStyle(color: muted, fontSize: 12),
                        ),
                        ActionChip(
                          label: const Text('75%'),
                          onPressed: () => state.setCustomDpiScale(0.75),
                        ),
                        ActionChip(
                          label: const Text('100%'),
                          onPressed: () => state.setCustomDpiScale(1.0),
                        ),
                        ActionChip(
                          label: const Text('125%'),
                          onPressed: () => state.setCustomDpiScale(1.25),
                        ),
                        ActionChip(
                          label: const Text('150%'),
                          onPressed: () => state.setCustomDpiScale(1.50),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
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
          Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(20.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.backup_rounded,
                        color: Colors.blueAccent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          i18n.pick('配置导入与导出', 'Import & Export Configuration'),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _CredentialProtectionStatusBox(
                    mode: state.credentialStorageMode,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    i18n.pick(
                      '导出默认采用脱敏模式；跨设备无损迁移请选用口令加密迁移包（.enc.json），亦可按需导出含凭据明文配置（需风险确认）或上游 agent.yaml / server.yaml。所有导出均不含分享链接记录与本机核心路径。',
                      'Exports are sanitized by default. Use password-encrypted migration bundles (.enc.json) to move credentials safely across devices, or export plaintext configs with explicit confirmation and upstream agent.yaml / server.yaml. Issued shares and local core paths are never exported.',
                    ),
                    style: TextStyle(color: muted, fontSize: 13),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    children: [
                      FilledButton.icon(
                        onPressed: () => unawaited(_exportAllConfig()),
                        icon: const Icon(Icons.save_alt_rounded, size: 16),
                        label: Text(
                          i18n.pick(
                            '导出配置 (.json / .enc.json)',
                            'Export Config (.json / .enc.json)',
                          ),
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: () => unawaited(_exportUpstreamAgentYaml()),
                        icon: const Icon(Icons.save_alt_rounded, size: 16),
                        label: Text(
                          i18n.pick('导出源项目 agent.yaml', 'Export agent.yaml'),
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: () => unawaited(_exportUpstreamSignalYaml()),
                        icon: const Icon(Icons.save_alt_rounded, size: 16),
                        label: Text(
                          i18n.pick(
                            '导出源项目 server.yaml',
                            'Export server.yaml',
                          ),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => unawaited(_importAnyConfig()),
                        icon: const Icon(Icons.file_open_rounded, size: 16),
                        label: Text(
                          i18n.pick(
                            '导入配置 (.yaml / .yml / .json)',
                            'Import (.yaml / .json)',
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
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

class _AdaptiveSliderRow extends StatelessWidget {
  final String label;
  final String valueText;
  final Color accentColor;
  final Widget slider;

  const _AdaptiveSliderRow({
    required this.label,
    required this.valueText,
    required this.accentColor,
    required this.slider,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 520) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      style: const TextStyle(fontWeight: FontWeight.w500),
                    ),
                  ),
                  Text(
                    valueText,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: accentColor,
                    ),
                  ),
                ],
              ),
              slider,
            ],
          );
        }
        return Row(
          children: [
            Flexible(
              flex: 2,
              child: Text(
                label,
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(flex: 5, child: slider),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 52),
              child: Text(
                valueText,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: accentColor,
                ),
                textAlign: TextAlign.end,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _CredentialProtectionStatusBox extends StatelessWidget {
  final CredentialStorageMode mode;

  const _CredentialProtectionStatusBox({required this.mode});

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final colorScheme = Theme.of(context).colorScheme;
    final muted = colorScheme.onSurfaceVariant;

    final (IconData icon, Color accent, String badge, String detail) =
        switch (mode) {
          CredentialStorageMode.windowsDpapi => (
            Icons.verified_user_rounded,
            Colors.green,
            i18n.pick('Windows DPAPI（本机用户加密）', 'Windows DPAPI (Encrypted)'),
            i18n.pick(
              '本地凭据（集群密钥、访问密码、TURN/代理认证及分享记录）已使用当前 Windows 用户 DPAPI 信封保护；直接复制配置文件到其他设备或用户将无法解密。',
              'Local secrets (cluster secret, visitor passwords, TURN/proxy credentials, and issued shares) are encrypted with your Windows DPAPI user envelope and cannot be decrypted on another machine or account.',
            ),
          ),
          CredentialStorageMode.portablePlaintext => (
            Icons.folder_open_rounded,
            Colors.orange.shade800,
            i18n.pick('便携模式（明文）', 'Portable Mode (Plaintext)'),
            i18n.pick(
              '便携模式以明文 JSON 存储配置以保持跨目录可移动性（macOS / Linux 同步应用 0600 权限）；跨设备迁移或异地备份建议使用口令加密迁移包（.enc.json）。',
              'Portable mode stores config as plaintext JSON to stay movable across directories (0600 permissions applied on macOS/Linux). Use an encrypted migration bundle (.enc.json) for backups.',
            ),
          ),
          CredentialStorageMode.posixFilePermissions => (
            Icons.lock_outline_rounded,
            Colors.blueAccent,
            i18n.pick('POSIX 0600 文件权限', 'POSIX 0600 File Permissions'),
            i18n.pick(
              '本地配置文件保存在当前用户应用数据目录并收紧为 0600 权限（仅当前系统用户可读写）；跨设备迁移请优先使用口令加密迁移包（.enc.json）。',
              'Local configuration is stored in the user application support directory with 0600 permissions (owner read/write only). Prefer encrypted migration bundles (.enc.json) when transferring across devices.',
            ),
          ),
        };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(icon, size: 18, color: accent),
              Text(
                i18n.pick('本机凭据落盘保护：', 'Local Credential Protection:'),
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  badge,
                  style: TextStyle(
                    color: accent,
                    fontSize: 11.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(detail, style: TextStyle(color: muted, fontSize: 12, height: 1.4)),
          const SizedBox(height: 4),
          Text(
            i18n.pick(
              '边界说明：各节点托管的 Ed25519 身份私钥由上游核心独立落盘并受操作系统用户权限保护，不包含在 GUI 配置导出包内。',
              'Boundary: Managed Ed25519 identity private keys are stored separately by the core binary under OS user permissions and are not included in GUI config exports.',
            ),
            style: TextStyle(
              color: muted.withValues(alpha: 0.9),
              fontSize: 11.5,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}
