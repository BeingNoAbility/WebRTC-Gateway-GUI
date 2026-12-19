import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../models/agent_profile.dart';
import '../../models/app_settings.dart';
import '../../services/binary_manager.dart';
import '../../services/desktop_service.dart';
import '../../services/update_service.dart';
import '../../state/app_state.dart';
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
    final i18n = AppI18n();
    final bytes = Uint8List.fromList(
      utf8.encode(state.configRepo.exportBundleJson()),
    );
    final uri = await FilePicker.saveFile(
      dialogTitle: i18n.pick('导出配置文件', 'Export Configuration'),
      fileName: 'webrtc_gateway_full_config.json',
      bytes: bytes,
    );
    if (uri != null && mounted) {
      final pathText = uri.scheme == 'file' ? uri.toFilePath() : uri.toString();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            i18n.pick('已成功导出到: $pathText', 'Exported to: $pathText'),
          ),
        ),
      );
    }
  }

  Future<void> _exportUpstreamAgentYaml() async {
    final state = context.read<AppState>();
    final i18n = AppI18n();
    if (state.profiles.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            i18n.pick('当前暂无穿透节点，请先添加节点', 'No agents to export'),
          ),
        ),
      );
      return;
    }

    AgentProfile? chosen = state.profiles.first;
    if (state.profiles.length > 1) {
      chosen = await showDialog<AgentProfile>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text(i18n.pick('选择要导出的穿透节点', 'Select Agent to Export')),
          children: state.profiles
              .map(
                (p) => SimpleDialogOption(
                  onPressed: () => Navigator.of(ctx).pop(p),
                  child: Text('${p.name} (${p.nodeId})'),
                ),
              )
              .toList(),
        ),
      );
      if (chosen == null || !mounted) return;
    }

    final yamlStr = chosen.toYamlString();
    final bytes = Uint8List.fromList(utf8.encode(yamlStr));
    final uri = await FilePicker.saveFile(
      dialogTitle: i18n.pick('导出源项目标准 agent.yaml', 'Export agent.yaml'),
      fileName: 'agent.${chosen.nodeId}.yaml',
      bytes: bytes,
    );
    if (uri != null && mounted) {
      final pathText = uri.scheme == 'file' ? uri.toFilePath() : uri.toString();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            i18n.pick(
              '已成功导出 agent.yaml 到: $pathText',
              'Exported agent.yaml to: $pathText',
            ),
          ),
        ),
      );
    }
  }

  Future<void> _exportUpstreamSignalYaml() async {
    final state = context.read<AppState>();
    final i18n = AppI18n();
    final yamlStr = state.signalConfig.toYamlString();
    final bytes = Uint8List.fromList(utf8.encode(yamlStr));
    final uri = await FilePicker.saveFile(
      dialogTitle: i18n.pick('导出源项目标准 server.yaml', 'Export server.yaml'),
      fileName: 'server.yaml',
      bytes: bytes,
    );
    if (uri != null && mounted) {
      final pathText = uri.scheme == 'file' ? uri.toFilePath() : uri.toString();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            i18n.pick(
              '已成功导出 server.yaml 到: $pathText',
              'Exported server.yaml to: $pathText',
            ),
          ),
        ),
      );
    }
  }

  Future<void> _importAnyConfig() async {
    final state = context.read<AppState>();
    final i18n = AppI18n();
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['yaml', 'yml', 'json'],
    );
    if (result.isEmpty || result.first.path == null) return;

    try {
      final summary = await state.importConfigFile(result.first.path!);
      if (!mounted) return;
      final agentsCount = summary['agents'] as int? ?? 0;
      final signalUpdated = summary['signal'] as bool? ?? false;
      final settingsUpdated = summary['settings'] as bool? ?? false;

      if (settingsUpdated) {
        _mirrorCtrl.text = state.githubMirror;
      }

      final parts = <String>[];
      if (agentsCount > 0) {
        parts.add('$agentsCount ${i18n.pick("个节点", "agent(s)")}');
      }
      if (signalUpdated) parts.add(i18n.pick('信令服务配置', 'signal config'));
      if (settingsUpdated) parts.add(i18n.pick('全局偏好设置', 'app settings'));

      final readySuffix = summary['ignored_ready_file'] == true
          ? i18n.pick('（已忽略外部 ready_file）', ' (external ready_file ignored)')
          : '';
      final msg = parts.isNotEmpty
          ? '${i18n.pick("已成功导入:", "Imported:")} ${parts.join(", ")}$readySuffix'
          : i18n.pick('未在配置文件中识别到可导入项', 'No importable items found');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.redAccent,
            content: Text(i18n.pick('导入配置文件失败: $e', 'Import failed: $e')),
          ),
        );
      }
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
                      Text(
                        i18n.pick('桌面与系统行为', 'System & Desktop Behavior'),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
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
                  if (loadError != null)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        Icons.error_outline,
                        color: colorScheme.error,
                      ),
                      title: Text(
                        i18n.pick('读取配置失败', 'Configuration load failed'),
                      ),
                      subtitle: Text(loadError.toString()),
                    ),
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
                      subtitle: Text(saveError.toString()),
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
                      Text(
                        i18n.pick('界面缩放与字体显示', 'Display & Font Scaling'),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Spacer(),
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
                      Text(
                        i18n.pick('配置导入与导出', 'Import & Export Configuration'),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    i18n.pick(
                      '可导出 JSON 或上游兼容的 agent.yaml / server.yaml。导出文件省略密码和自定义核心路径。在新设备导入后，请重新填写这些设置。',
                      'Export JSON or upstream-compatible agent.yaml / server.yaml. Exports omit passwords and custom core paths. Re-enter those settings on the new device.',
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
                          i18n.pick('导出配置 (.json)', 'Export Config (.json)'),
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
