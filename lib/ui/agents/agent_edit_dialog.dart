import 'dart:async';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../../core/secret_utils.dart';
import '../../core/ui_scale.dart';
import '../../core/validators.dart';
import '../../models/agent_profile.dart';
import '../../services/diagnostic_service.dart';
import 'agent_advanced_section.dart';

class AgentEditDialog extends StatefulWidget {
  final AgentProfile? initialProfile;
  final List<AgentProfile> existingProfiles;
  final void Function(AgentProfile) onSave;
  final bool readOnly;

  const AgentEditDialog({
    super.key,
    this.initialProfile,
    this.existingProfiles = const [],
    required this.onSave,
    this.readOnly = false,
  });

  static void show(
    BuildContext context, {
    AgentProfile? profile,
    List<AgentProfile> existingProfiles = const [],
    required void Function(AgentProfile) onSave,
    bool readOnly = false,
  }) {
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: readOnly,
        builder: (ctx) => AgentEditDialog(
          initialProfile: profile,
          existingProfiles: existingProfiles,
          onSave: onSave,
          readOnly: readOnly,
        ),
      ),
    );
  }

  @override
  State<AgentEditDialog> createState() => _AgentEditDialogState();
}

class _AgentEditDialogState extends State<AgentEditDialog> {
  final _formKey = GlobalKey<FormState>();
  final ScrollController _scrollCtrl = ScrollController();
  final DiagnosticService _diag = DiagnosticService();

  late String _id;
  late TextEditingController _nameCtrl;
  late TextEditingController _nodeIdCtrl;
  late TunnelMode _mode;
  late TextEditingController _targetCtrl;
  late TextEditingController _dirPathCtrl;
  late TextEditingController _filePathCtrl;
  late TextEditingController _signalUrlCtrl;
  late TextEditingController _signalSecretCtrl;
  late TextEditingController _accessSecretCtrl;
  late bool _allowPublic;
  late bool _autoStart;
  late bool _autoRestart;
  late TextEditingController _portalUrlCtrl;
  late TextEditingController _identityKeyCtrl;
  late TextEditingController _stateFileCtrl;
  late bool _ephemeralIdentity;
  late bool _forceRekey;
  late bool _hideDotfiles;
  late bool _fileInlineActive;
  late bool _followSymlinks;
  late bool _iceMdns;
  late bool _crossOriginIsolated;
  late TextEditingController _maxStreamsCtrl;
  late TextEditingController _stunServersCtrl;
  late TextEditingController _turnUrlCtrl;
  late TextEditingController _turnUserCtrl;
  late TextEditingController _turnPassCtrl;
  late bool _allowInsecureSignal;
  late bool _insecureTarget;
  late TextEditingController _proxyCtrl;
  late TextEditingController _sniCtrl;
  late TextEditingController _upstreamHostCtrl;
  late String _logLevel;
  late String _logFormat;
  late TextEditingController _customBinaryCtrl;

  bool _showSignalSecret = false;
  bool _showAccessSecret = false;
  bool _showTurnPass = false;

  bool _probingTarget = false;
  TargetProbeResult? _targetProbe;
  bool _probingSignal = false;
  SignalProbeResult? _signalProbe;

  @override
  void initState() {
    super.initState();
    final p = widget.initialProfile;
    _id = p?.id ?? DateTime.now().millisecondsSinceEpoch.toString();
    _nameCtrl = TextEditingController(
      text: p?.name ?? AppI18n().pick('新穿透节点', 'New Tunnel Agent'),
    );
    _nodeIdCtrl = TextEditingController(
      text: p?.nodeId ?? 'node-${DateTime.now().microsecondsSinceEpoch}',
    );
    _mode = p?.mode ?? TunnelMode.target;
    _targetCtrl = TextEditingController(
      text: p?.target ?? 'http://127.0.0.1:8080',
    );
    _dirPathCtrl = TextEditingController(text: p?.dirPath ?? '');
    _filePathCtrl = TextEditingController(text: p?.filePath ?? '');
    _signalUrlCtrl = TextEditingController(
      text: p?.signalUrl ?? 'ws://127.0.0.1:8888/ws',
    );
    _signalSecretCtrl = TextEditingController(text: p?.signalSecret ?? '');
    _accessSecretCtrl = TextEditingController(text: p?.accessSecret ?? '');
    _allowPublic = p?.allowPublic ?? false;
    _autoStart = p?.autoStart ?? false;
    _autoRestart = p?.autoRestart ?? false;
    _portalUrlCtrl = TextEditingController(text: p?.portalUrl ?? '');
    _identityKeyCtrl = TextEditingController(text: p?.identityKey ?? '');
    _stateFileCtrl = TextEditingController(text: p?.stateFile ?? '');
    _ephemeralIdentity = p?.ephemeralIdentity ?? false;
    _forceRekey = p?.forceRekey ?? false;
    _hideDotfiles = p?.hideDotfiles ?? true;
    _fileInlineActive = p?.fileInlineActive ?? false;
    _followSymlinks = p?.followSymlinks ?? false;
    _iceMdns = p?.iceMdns ?? true;
    _crossOriginIsolated = p?.crossOriginIsolated ?? false;
    _maxStreamsCtrl = TextEditingController(
      text: (p?.maxStreams ?? 512).toString(),
    );
    _stunServersCtrl = TextEditingController(
      text:
          p?.stunServers.join(',') ??
          AgentProfile.defaultStunServers.join(','),
    );
    _turnUrlCtrl = TextEditingController(text: p?.turnUrl ?? '');
    _turnUserCtrl = TextEditingController(text: p?.turnUser ?? '');
    _turnPassCtrl = TextEditingController(text: p?.turnPass ?? '');
    _allowInsecureSignal = p?.allowInsecureSignal ?? false;
    _insecureTarget = p?.insecureTarget ?? false;
    _proxyCtrl = TextEditingController(text: p?.proxy ?? '');
    _sniCtrl = TextEditingController(text: p?.sni ?? '');
    _upstreamHostCtrl = TextEditingController(text: p?.upstreamHost ?? '');
    _logLevel = GatewayValidators.normalizeLogLevel(p?.logLevel);
    _logFormat = GatewayValidators.normalizeLogFormat(p?.logFormat);
    _customBinaryCtrl = TextEditingController(text: p?.customBinaryPath ?? '');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _nodeIdCtrl.dispose();
    _targetCtrl.dispose();
    _dirPathCtrl.dispose();
    _filePathCtrl.dispose();
    _signalUrlCtrl.dispose();
    _signalSecretCtrl.dispose();
    _accessSecretCtrl.dispose();
    _portalUrlCtrl.dispose();
    _identityKeyCtrl.dispose();
    _stateFileCtrl.dispose();
    _maxStreamsCtrl.dispose();
    _stunServersCtrl.dispose();
    _turnUrlCtrl.dispose();
    _turnUserCtrl.dispose();
    _turnPassCtrl.dispose();
    _proxyCtrl.dispose();
    _sniCtrl.dispose();
    _upstreamHostCtrl.dispose();
    _customBinaryCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _probeTarget() async {
    if (_probingTarget) return;
    setState(() {
      _probingTarget = true;
      _targetProbe = null;
    });
    final res = await _diag.probeLocalTarget(
      _targetCtrl.text,
      allowSelfSigned: _insecureTarget,
    );
    if (mounted) {
      setState(() {
        _probingTarget = false;
        _targetProbe = res;
      });
    }
  }

  Future<void> _probeSignal() async {
    if (_probingSignal) return;
    setState(() {
      _probingSignal = true;
      _signalProbe = null;
    });
    final res = await _diag.probeSignalEndpoint(_signalUrlCtrl.text);
    if (mounted) {
      setState(() {
        _probingSignal = false;
        _signalProbe = res;
      });
    }
  }

  Future<void> _copyField(String value, String label) async {
    if (value.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppI18n().pick('已复制 $label', 'Copied $label')),
        duration: const Duration(seconds: 1),
      ),
    );
  }

  Future<void> _pickDirectory() async {
    final uri = await FilePicker.pickDirectory();
    if (uri != null && mounted) {
      setState(() => _dirPathCtrl.text = uri.toFilePath());
    }
  }

  Future<void> _pickFile() async {
    final result = await FilePicker.pickFiles();
    if (result.isNotEmpty && result.first.path != null && mounted) {
      setState(() => _filePathCtrl.text = result.first.path!);
    }
  }

  Future<void> _pickIdentityKey() async {
    final result = await FilePicker.pickFiles();
    if (result.isNotEmpty && result.first.path != null && mounted) {
      setState(() => _identityKeyCtrl.text = result.first.path!);
    }
  }

  Future<void> _pickStateFile() async {
    final result = await FilePicker.pickFiles();
    if (result.isNotEmpty && result.first.path != null && mounted) {
      setState(() => _stateFileCtrl.text = result.first.path!);
    }
  }

  Future<void> _pickCustomBinary() async {
    final result = await FilePicker.pickFiles();
    if (result.isNotEmpty && result.first.path != null && mounted) {
      setState(() => _customBinaryCtrl.text = result.first.path!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final ro = widget.readOnly;
    final viewportSize = MediaQuery.sizeOf(context);
    final uiScale = UiScaleTheme.of(context);
    final maxDialogWidth = min(
      viewportSize.width * 0.90,
      760.0 * uiScale.clamp(0.90, 1.35),
    );
    final dialogContentWidth = max(280.0, maxDialogWidth - 12);
    final cs = Theme.of(context).colorScheme;
    final muted = cs.onSurfaceVariant;
    final isPublicNoPassword = _accessSecretCtrl.text.trim().isEmpty;
    final targetScheme =
        Uri.tryParse(_targetCtrl.text.trim())?.scheme.toLowerCase() ?? '';
    final isHttpsTarget = targetScheme == 'https';

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
      contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      actionsPadding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
      title: Row(
        children: [
          Icon(
            ro
                ? Icons.visibility_outlined
                : widget.initialProfile == null
                ? Icons.add_circle_outline
                : Icons.edit_note_rounded,
            color: Colors.blueAccent,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              ro
                  ? i18n.pick('查看运行中节点配置（只读）', 'Node Configuration (Read-Only)')
                  : widget.initialProfile == null
                  ? i18n.pick('添加新穿透节点', 'Add Tunnel Agent')
                  : i18n.pick('编辑穿透节点配置', 'Edit Tunnel Agent'),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: maxDialogWidth,
          maxHeight: viewportSize.height * 0.82,
        ),
        child: Form(
          key: _formKey,
          child: Scrollbar(
            controller: _scrollCtrl,
            thumbVisibility: true,
            child: SingleChildScrollView(
              controller: _scrollCtrl,
              padding: const EdgeInsets.only(right: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (ro) ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: cs.primaryContainer.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.info_outline, size: 17, color: cs.primary),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              i18n.pick(
                                '该节点正在运行，当前为只读模式（可查看和复制密码）；如需修改配置请先停止节点。',
                                'This node is running (read-only view; passwords can be revealed/copied). Stop the node to edit.',
                              ),
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  // 1. Basic Information
                  Text(
                    i18n.pick('1. 基础标识', '1. Basic Identity'),
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 8),
                  AdaptiveFieldRow(
                    availableWidth: dialogContentWidth,
                    children: [
                      TextFormField(
                        controller: _nameCtrl,
                        enabled: !ro,
                        decoration: InputDecoration(
                          labelText: i18n.pick('节点友好名称', 'Display Name'),
                          border: const OutlineInputBorder(),
                          prefixIcon: const Icon(Icons.label_outline),
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? i18n.pick('请输入名称', 'Please enter a name')
                            : null,
                      ),
                      TextFormField(
                        controller: _nodeIdCtrl,
                        enabled: !ro,
                        decoration: InputDecoration(
                          labelText: i18n.pick(
                            'Node ID (唯一标识 -id)',
                            'Node ID (-id)',
                          ),
                          border: const OutlineInputBorder(),
                          prefixIcon: const Icon(Icons.fingerprint),
                        ),
                        validator: (v) {
                          final err = GatewayValidators.validateNodeId(
                            v,
                            i18n: i18n,
                          );
                          if (err != null) return err;
                          final norm = GatewayValidators.normalizeNodeId(v!);
                          final duplicate = widget.existingProfiles.any(
                            (other) =>
                                other.id != _id &&
                                other.nodeId.toLowerCase() == norm,
                          );
                          if (duplicate) {
                            return i18n.pick(
                              '该 Node ID 已被其他节点占用，请更换',
                              'Duplicate Node ID already exists',
                            );
                          }
                          return null;
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(
                      i18n.pick(
                        '随软件启动自动运行该节点',
                        'Auto-start this node on app launch',
                      ),
                    ),
                    value: _autoStart,
                    onChanged: ro
                        ? null
                        : (v) => setState(() => _autoStart = v ?? false),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(
                      i18n.pick(
                        '异常退出自动退避重启（最多 5 次）',
                        'Auto-restart with exponential backoff on crash (up to 5x)',
                      ),
                    ),
                    subtitle: Text(
                      i18n.pick(
                        '适合 NAS / 长期无人值守挂载，按 3s / 6s / 15s / 30s / 60s 退避重试',
                        'Retries after 3s, 6s, 15s, 30s, 60s on unexpected non-zero exit',
                      ),
                    ),
                    value: _autoRestart,
                    onChanged: ro
                        ? null
                        : (v) => setState(() => _autoRestart = v ?? false),
                  ),
                  const SizedBox(height: 12),

                  // 2. Operational Mode
                  Text(
                    i18n.pick('2. 穿透工作模式', '2. Tunnel Mode'),
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<TunnelMode>(
                    segments: [
                      ButtonSegment(
                        value: TunnelMode.target,
                        label: Text(
                          i18n.pick(
                            '本地服务反代 (-target)',
                            'Reverse Proxy (-target)',
                          ),
                        ),
                        icon: const Icon(Icons.http_rounded),
                      ),
                      ButtonSegment(
                        value: TunnelMode.dir,
                        label: Text(
                          i18n.pick('静态目录托管 (-dir)', 'Static Dir (-dir)'),
                        ),
                        icon: const Icon(Icons.folder_outlined),
                      ),
                      ButtonSegment(
                        value: TunnelMode.file,
                        label: Text(
                          i18n.pick('单文件直传 (-file)', 'Single File (-file)'),
                        ),
                        icon: const Icon(Icons.insert_drive_file_outlined),
                      ),
                    ],
                    selected: {_mode},
                    onSelectionChanged: ro
                        ? null
                        : (set) => setState(() => _mode = set.first),
                  ),
                  const SizedBox(height: 12),

                  if (_mode == TunnelMode.target) ...[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _targetCtrl,
                            enabled: !ro,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              labelText: i18n.pick(
                                '本地目标 URL (-target)',
                                'Target URL (-target)',
                              ),
                              hintText: 'http://127.0.0.1:8080',
                              border: const OutlineInputBorder(),
                              prefixIcon: const Icon(Icons.link_rounded),
                            ),
                            validator: (v) {
                              final text = v?.trim() ?? '';
                              if (text.isEmpty) {
                                return i18n.pick(
                                  '请输入目标 URL',
                                  'Target URL is required',
                                );
                              }
                              final uri = Uri.tryParse(text);
                              if (uri == null ||
                                  (uri.scheme != 'http' &&
                                      uri.scheme != 'https') ||
                                  uri.host.isEmpty) {
                                return i18n.pick(
                                  '请输入合法的 http:// 或 https:// 地址',
                                  'Enter a valid http:// or https:// URL',
                                );
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          height: 52,
                          child: OutlinedButton.icon(
                            onPressed: _probingTarget
                                ? null
                                : () => unawaited(_probeTarget()),
                            icon: _probingTarget
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.bolt_rounded, size: 17),
                            label: Text(i18n.pick('测试', 'Test')),
                          ),
                        ),
                      ],
                    ),
                    if (_targetProbe != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        _targetProbe!.reachable
                            ? i18n.pick(
                                '✓ 本地服务可达：${_targetProbe!.detail}',
                                '✓ Local target reachable: ${_targetProbe!.detail}',
                              )
                            : i18n.pick(
                                '✗ 探测失败：${_targetProbe!.detail}',
                                '✗ Probe failed: ${_targetProbe!.detail}',
                              ),
                        style: TextStyle(
                          fontSize: 12,
                          color: _targetProbe!.reachable
                              ? Colors.green
                              : cs.error,
                        ),
                      ),
                    ],
                    if (!ro) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            i18n.pick('常用预设: ', 'Presets: '),
                            style: TextStyle(fontSize: 12, color: muted),
                          ),
                          for (final preset in [
                            ('Ollama (11434)', 'http://127.0.0.1:11434'),
                            ('ComfyUI (8188)', 'http://127.0.0.1:8188'),
                            ('Jellyfin (8096)', 'http://127.0.0.1:8096'),
                            (
                              i18n.pick('群晖 NAS (5000)', 'Synology NAS (5000)'),
                              'http://127.0.0.1:5000',
                            ),
                            (
                              i18n.pick('前端 Dev (3000)', 'Frontend Dev (3000)'),
                              'http://127.0.0.1:3000',
                            ),
                          ])
                            ActionChip(
                              label: Text(
                                preset.$1,
                                style: const TextStyle(fontSize: 11),
                              ),
                              onPressed: () => setState(
                                () => _targetCtrl.text = preset.$2,
                              ),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _upstreamHostCtrl,
                      enabled: !ro,
                      decoration: InputDecoration(
                        labelText: i18n.pick(
                          '上游 Host 请求头覆盖 (-upstream-host)',
                          'Upstream Host Override (-upstream-host)',
                        ),
                        hintText: 'app.internal.example',
                        helperText: i18n.pick(
                          '可选，用于本地 Nginx/Caddy 虚拟主机（RFC 9110 host[:port]，不含协议和路径）',
                          'Optional RFC 9110 host[:port] override for local virtual hosts',
                        ),
                        border: const OutlineInputBorder(),
                        prefixIcon: const Icon(Icons.dns_outlined),
                      ),
                      validator: (v) => GatewayValidators.validateHostPort(
                        v,
                        fieldLabelZh: '上游 Host',
                        fieldLabelEn: 'Upstream Host',
                        i18n: i18n,
                      ),
                    ),
                    const SizedBox(height: 12),
                    AdaptiveFieldRow(
                      availableWidth: dialogContentWidth,
                      children: [
                        TextFormField(
                          controller: _proxyCtrl,
                          enabled: !ro,
                          decoration: InputDecoration(
                            labelText: i18n.pick(
                              '目标出站代理 (-proxy)',
                              'Target Outbound Proxy (-proxy)',
                            ),
                            hintText: 'socks5://127.0.0.1:1080',
                            border: const OutlineInputBorder(),
                          ),
                          validator: (v) =>
                              GatewayValidators.validateProxyUrl(v, i18n: i18n),
                        ),
                        TextFormField(
                          controller: _sniCtrl,
                          enabled: !ro,
                          decoration: InputDecoration(
                            labelText: i18n.pick(
                              'HTTPS 目标 TLS SNI (-sni)',
                              'Target TLS SNI (-sni)',
                            ),
                            hintText: 'app.internal.example',
                            border: const OutlineInputBorder(),
                          ),
                          validator: (v) {
                            final err = GatewayValidators.validateHostPort(
                              v,
                              fieldLabelZh: 'TLS SNI',
                              fieldLabelEn: 'TLS SNI',
                              i18n: i18n,
                            );
                            if (err != null) return err;
                            if ((v ?? '').trim().isNotEmpty && !isHttpsTarget) {
                              return i18n.pick(
                                '-sni 仅适用于 https:// 目标地址',
                                '-sni is only valid for https:// targets',
                              );
                            }
                            return null;
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        i18n.pick(
                          '信任目标服务自签证书 (-insecure-target)',
                          'Skip Target TLS Verify (-insecure-target)',
                        ),
                      ),
                      subtitle: Text(
                        !isHttpsTarget && _insecureTarget
                            ? i18n.pick(
                                '错误：-insecure-target 仅适用于 https:// 目标，请取消勾选或改用 https://',
                                'Invalid: -insecure-target is only valid for https:// targets',
                              )
                            : i18n.pick(
                                '反代局域网自签 HTTPS 服务（如 TrueNAS/PVE/路由器）时开启',
                                'For self-signed LAN HTTPS backends',
                              ),
                        style: !isHttpsTarget && _insecureTarget
                            ? TextStyle(color: cs.error)
                            : null,
                      ),
                      value: _insecureTarget,
                      onChanged: ro
                          ? null
                          : (v) => setState(() => _insecureTarget = v ?? false),
                    ),
                  ] else ...[
                    if (_mode == TunnelMode.dir)
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _dirPathCtrl,
                              enabled: !ro,
                              decoration: InputDecoration(
                                labelText: i18n.pick(
                                  '静态目录路径 (-dir)',
                                  'Directory Path (-dir)',
                                ),
                                border: const OutlineInputBorder(),
                                prefixIcon: const Icon(
                                  Icons.folder_shared_outlined,
                                ),
                              ),
                              validator: (v) => (v == null || v.trim().isEmpty)
                                  ? i18n.pick(
                                      '请选择目录',
                                      'Please select a directory',
                                    )
                                  : null,
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton.icon(
                            onPressed:
                                ro ? null : () => unawaited(_pickDirectory()),
                            icon: const Icon(Icons.folder_open),
                            label: Text(i18n.t('common_browse')),
                          ),
                        ],
                      )
                    else
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _filePathCtrl,
                              enabled: !ro,
                              decoration: InputDecoration(
                                labelText: i18n.pick(
                                  '单文件路径 (-file)',
                                  'File Path (-file)',
                                ),
                                border: const OutlineInputBorder(),
                                prefixIcon: const Icon(
                                  Icons.file_present_outlined,
                                ),
                              ),
                              validator: (v) {
                                if (v == null || v.trim().isEmpty) {
                                  return i18n.pick('请选择文件', 'Please select a file');
                                }
                                return GatewayValidators.validateFilePathNotDir(
                                  v,
                                  fieldLabelZh: '单文件路径',
                                  fieldLabelEn: 'File path',
                                  i18n: i18n,
                                );
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton.icon(
                            onPressed:
                                ro ? null : () => unawaited(_pickFile()),
                            icon: const Icon(Icons.file_open),
                            label: Text(i18n.t('common_select')),
                          ),
                        ],
                      ),
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        i18n.pick(
                          '隐藏点文件及指向点文件的符号链接 (-hide-dotfiles)',
                          'Hide dotfiles & dotfile symlinks (-hide-dotfiles)',
                        ),
                      ),
                      subtitle: Text(
                        i18n.pick(
                          '默认开启，防止意外暴露 .git / .env 等隐藏文件',
                          'Enabled by default to protect hidden files like .git or .env',
                        ),
                      ),
                      value: _hideDotfiles,
                      onChanged: ro
                          ? null
                          : (v) => setState(() => _hideDotfiles = v ?? true),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        i18n.pick(
                          '允许跟随根目录内的符号链接 (-follow-symlinks)',
                          'Follow in-root symlinks (-follow-symlinks)',
                        ),
                      ),
                      subtitle: Text(
                        i18n.pick(
                          '默认关闭（Fail-Closed O_NOFOLLOW）',
                          'Disabled by default (Fail-Closed O_NOFOLLOW)',
                        ),
                      ),
                      value: _followSymlinks,
                      onChanged: ro
                          ? null
                          : (v) => setState(() => _followSymlinks = v ?? false),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        i18n.pick(
                          '允许静态文件执行内联脚本 (-file-inline-active)',
                          'Allow inline scripts on static files (-file-inline-active)',
                        ),
                      ),
                      subtitle: Text(
                        i18n.pick(
                          '关闭默认的 CSP: sandbox，仅对完全受信任的静态前端应用开启',
                          'Disables default CSP: sandbox; enable only for trusted static apps',
                        ),
                      ),
                      value: _fileInlineActive,
                      onChanged: ro
                          ? null
                          : (v) =>
                              setState(() => _fileInlineActive = v ?? false),
                    ),
                  ],

                  const SizedBox(height: 16),
                  const Divider(),
                  const SizedBox(height: 8),

                  // 3. Signaling, Auth & Identity
                  Text(
                    i18n.pick(
                      '3. 信令连接与访问安全',
                      '3. Signaling, Security & Identity',
                    ),
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 8),
                  AdaptiveFieldRow(
                    availableWidth: dialogContentWidth,
                    flexes: const [3, 2],
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: TextFormField(
                                  controller: _signalUrlCtrl,
                                  enabled: !ro,
                                  decoration: InputDecoration(
                                    labelText: i18n.pick(
                                      '信令服务地址 (-signal)',
                                      'Signaling URL (-signal)',
                                    ),
                                    hintText: 'wss://portal.example.com/ws',
                                    border: const OutlineInputBorder(),
                                    prefixIcon: const Icon(Icons.hub_outlined),
                                  ),
                                  validator: (v) {
                                    final text = v?.trim() ?? '';
                                    if (text.isEmpty) {
                                      return i18n.pick(
                                        '请输入信令 URL',
                                        'Signaling URL is required',
                                      );
                                    }
                                    final uri = Uri.tryParse(text);
                                    if (uri == null ||
                                        (uri.scheme != 'ws' &&
                                            uri.scheme != 'wss') ||
                                        uri.host.isEmpty) {
                                      return i18n.pick(
                                        '信令地址必须以 ws:// 或 wss:// 开头',
                                        'Must start with ws:// or wss://',
                                      );
                                    }
                                    return null;
                                  },
                                ),
                              ),
                              const SizedBox(width: 6),
                              SizedBox(
                                height: 52,
                                child: IconButton.outlined(
                                  tooltip: i18n.pick(
                                    '测试信令连通性',
                                    'Probe Signal',
                                  ),
                                  onPressed: _probingSignal
                                      ? null
                                      : () => unawaited(_probeSignal()),
                                  icon: _probingSignal
                                      ? const SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.network_check_rounded,
                                          size: 18,
                                        ),
                                ),
                              ),
                            ],
                          ),
                          if (_signalProbe != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              _signalProbe!.reachable
                                  ? '✓ ${_signalProbe!.detail}'
                                  : '✗ ${_signalProbe!.detail}',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: _signalProbe!.reachable
                                    ? Colors.green
                                    : cs.error,
                              ),
                            ),
                          ],
                        ],
                      ),
                      TextFormField(
                        controller: _portalUrlCtrl,
                        enabled: !ro,
                        decoration: InputDecoration(
                          labelText: i18n.pick(
                            'Web 门户源地址 (-portal-url)',
                            'Portal Origin (-portal-url)',
                          ),
                          hintText: 'https://portal.example.com',
                          helperText: i18n.pick(
                            '可选纯源地址（不含路径），留空自动推导',
                            'Optional pure origin (no path); inferred if blank',
                          ),
                          border: const OutlineInputBorder(),
                        ),
                        validator: (v) =>
                            GatewayValidators.validatePortalUrl(v, i18n: i18n),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  AdaptiveFieldRow(
                    availableWidth: dialogContentWidth,
                    children: [
                      TextFormField(
                        controller: _signalSecretCtrl,
                        readOnly: ro,
                        obscureText: !_showSignalSecret,
                        validator: (v) =>
                            GatewayValidators.validateSecretHygiene(
                              v,
                              fieldLabelZh: '集群准入密钥',
                              fieldLabelEn: 'Cluster secret',
                              minUtf8Bytes: (v ?? '').isNotEmpty
                                  ? GatewayValidators.minSignalSecretBytes
                                  : 0,
                              i18n: i18n,
                            ),
                        decoration: InputDecoration(
                          labelText: i18n.pick(
                            '集群准入密钥 (-signal-secret)',
                            'Cluster Secret (-signal-secret)',
                          ),
                          helperText: i18n.pick(
                            '控制面鉴权，防未授权节点入群',
                            'Control-plane cluster auth',
                          ),
                          border: const OutlineInputBorder(),
                          prefixIcon: const Icon(Icons.vpn_key_outlined),
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (ro && _signalSecretCtrl.text.isNotEmpty)
                                IconButton(
                                  tooltip: i18n.t('common_copy'),
                                  icon: const Icon(Icons.copy_rounded, size: 18),
                                  onPressed: () => unawaited(
                                    _copyField(
                                      _signalSecretCtrl.text,
                                      i18n.pick('集群密钥', 'cluster secret'),
                                    ),
                                  ),
                                ),
                              IconButton(
                                tooltip: i18n.pick('显示/隐藏', 'Show/Hide'),
                                icon: Icon(
                                  _showSignalSecret
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                ),
                                onPressed: () => setState(
                                  () => _showSignalSecret = !_showSignalSecret,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      TextFormField(
                        controller: _accessSecretCtrl,
                        readOnly: ro,
                        obscureText: !_showAccessSecret,
                        onChanged: (_) => setState(() {}),
                        validator: (v) =>
                            GatewayValidators.validateSecretHygiene(
                              v,
                              fieldLabelZh: '访客访问密码',
                              fieldLabelEn: 'Visitor password',
                              i18n: i18n,
                            ),
                        decoration: InputDecoration(
                          labelText: i18n.pick(
                            '访客访问密码 (-access-secret)',
                            'Visitor Password (-access-secret)',
                          ),
                          helperText: i18n.pick(
                            '强烈建议设置（≥6 位），可配合分享弹窗生成免密限时链接',
                            'Strongly recommended (>=6 chars) for safety',
                          ),
                          border: const OutlineInputBorder(),
                          prefixIcon: const Icon(Icons.lock_person_outlined),
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (ro && _accessSecretCtrl.text.isNotEmpty)
                                IconButton(
                                  tooltip: i18n.t('common_copy'),
                                  icon: const Icon(Icons.copy_rounded, size: 18),
                                  onPressed: () => unawaited(
                                    _copyField(
                                      _accessSecretCtrl.text,
                                      i18n.pick('访客密码', 'visitor password'),
                                    ),
                                  ),
                                ),
                              if (!ro)
                                IconButton(
                                  tooltip: i18n.pick(
                                    '生成随机强密码',
                                    'Generate Random Password',
                                  ),
                                  icon: const Icon(
                                    Icons.casino_outlined,
                                    size: 19,
                                  ),
                                  onPressed: () => setState(() {
                                    _accessSecretCtrl.text =
                                        generateVisitorPassword();
                                    _allowPublic = false;
                                    _showAccessSecret = true;
                                  }),
                                ),
                              IconButton(
                                tooltip: i18n.pick('显示/隐藏', 'Show/Hide'),
                                icon: Icon(
                                  _showAccessSecret
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                ),
                                onPressed: () => setState(
                                  () => _showAccessSecret = !_showAccessSecret,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),

                  if (isPublicNoPassword) ...[
                    const SizedBox(height: 10),
                    Material(
                      color: Colors.amber.withValues(alpha: 0.14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(
                          color: Colors.amber.shade700.withValues(alpha: 0.5),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.warning_amber_rounded,
                                  color: Colors.amber.shade800,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    i18n.pick(
                                      '安全警告：当前未设置访客访问密码 (-access-secret)',
                                      'Security Warning: No Visitor Password Set',
                                    ),
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: Colors.amber.shade900,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                                if (!ro)
                                  TextButton.icon(
                                    onPressed: () => setState(() {
                                      _accessSecretCtrl.text =
                                          generateVisitorPassword();
                                      _allowPublic = false;
                                      _showAccessSecret = true;
                                    }),
                                    icon: const Icon(
                                      Icons.lock_rounded,
                                      size: 15,
                                    ),
                                    label: Text(
                                      i18n.pick('一键设密码', 'Set Password'),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              i18n.pick(
                                '公开免密模式下，任何获取链接或猜出 Node ID 的访客均可直接访问该节点暴露的服务/文件。普通用户建议点击上方“一键设密码”，然后通过“分享”生成免输密码的限时链接。',
                                'In public mode, anyone knowing the link or Node ID can access your exposed service/files directly.',
                              ),
                              style: const TextStyle(fontSize: 11.5),
                            ),
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: Text(
                                i18n.pick(
                                  '我已了解安全风险，确认允许公开免密访问 (-allow-public)',
                                  'I understand the risks and allow public unauthenticated access (-allow-public)',
                                ),
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              value: _allowPublic,
                              onChanged: ro
                                  ? null
                                  : (v) =>
                                      setState(() => _allowPublic = v ?? false),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 14),
                  AgentAdvancedSection(
                    readOnly: ro,
                    dialogContentWidth: dialogContentWidth,
                    mode: _mode,
                    allowInsecureSignal: _allowInsecureSignal,
                    insecureTarget: _insecureTarget,
                    forceRekey: _forceRekey,
                    ephemeralIdentity: _ephemeralIdentity,
                    identityKeyCtrl: _identityKeyCtrl,
                    stateFileCtrl: _stateFileCtrl,
                    maxStreamsCtrl: _maxStreamsCtrl,
                    crossOriginIsolated: _crossOriginIsolated,
                    iceMdns: _iceMdns,
                    stunServersCtrl: _stunServersCtrl,
                    turnUrlCtrl: _turnUrlCtrl,
                    turnUserCtrl: _turnUserCtrl,
                    turnPassCtrl: _turnPassCtrl,
                    showTurnPass: _showTurnPass,
                    logLevel: _logLevel,
                    logFormat: _logFormat,
                    customBinaryCtrl: _customBinaryCtrl,
                    onAllowInsecureSignalChanged: (v) =>
                        setState(() => _allowInsecureSignal = v),
                    onForceRekeyChanged: (v) => setState(() => _forceRekey = v),
                    onEphemeralIdentityChanged: (v) =>
                        setState(() => _ephemeralIdentity = v),
                    onPickIdentityKey: () => unawaited(_pickIdentityKey()),
                    onPickStateFile: () => unawaited(_pickStateFile()),
                    onCrossOriginIsolatedChanged: (v) =>
                        setState(() => _crossOriginIsolated = v),
                    onIceMdnsChanged: (v) => setState(() => _iceMdns = v),
                    onToggleShowTurnPass: () =>
                        setState(() => _showTurnPass = !_showTurnPass),
                    onLogLevelChanged: (v) => setState(() => _logLevel = v),
                    onLogFormatChanged: (v) => setState(() => _logFormat = v),
                    onPickCustomBinary: () => unawaited(_pickCustomBinary()),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(ro ? i18n.t('common_close') : i18n.t('common_cancel')),
        ),
        if (!ro)
          FilledButton.icon(
            onPressed: () {
              if (!(_formKey.currentState?.validate() ?? false)) return;

              if (_mode == TunnelMode.target &&
                  !isHttpsTarget &&
                  (_insecureTarget || _sniCtrl.text.trim().isNotEmpty)) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      i18n.pick(
                        '-sni 和 -insecure-target 仅适用于 https:// 目标地址',
                        '-sni and -insecure-target are only valid for https:// targets.',
                      ),
                    ),
                  ),
                );
                return;
              }

              final maxStreamsCount = int.tryParse(_maxStreamsCtrl.text.trim());
              if (maxStreamsCount == null ||
                  maxStreamsCount < 1 ||
                  maxStreamsCount > 16384) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      i18n.pick(
                        '最大并发流 (-max-streams) 须为 1～16384',
                        'Max streams (-max-streams) must be between 1 and 16384.',
                      ),
                    ),
                  ),
                );
                return;
              }

              final stunErr = GatewayValidators.validateStunServers(
                _stunServersCtrl.text,
                i18n: i18n,
              );
              if (stunErr != null) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(stunErr)),
                );
                return;
              }

              final turnErr = GatewayValidators.validateTurnUrl(
                _turnUrlCtrl.text,
                i18n: i18n,
              );
              if (turnErr != null) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(turnErr)),
                );
                return;
              }
              if (_turnUrlCtrl.text.trim().isNotEmpty) {
                if (_turnUserCtrl.text.trim().isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        i18n.pick(
                          '配置 TURN 时须填写 TURN 用户名',
                          'TURN username is required when TURN URL is set.',
                        ),
                      ),
                    ),
                  );
                  return;
                }
                final turnPassErr = GatewayValidators.validateSecretHygiene(
                  _turnPassCtrl.text,
                  fieldLabelZh: 'TURN 凭证',
                  fieldLabelEn: 'TURN password',
                  required: true,
                  i18n: i18n,
                );
                if (turnPassErr != null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(turnPassErr)),
                  );
                  return;
                }
              }

              for (final check in [
                if (!_ephemeralIdentity)
                  GatewayValidators.validateFilePathNotDir(
                    _identityKeyCtrl.text,
                    fieldLabelZh: '身份私钥路径',
                    fieldLabelEn: 'Identity key path',
                    i18n: i18n,
                  ),
                GatewayValidators.validateFilePathNotDir(
                  _stateFileCtrl.text,
                  fieldLabelZh: '能力状态文件路径',
                  fieldLabelEn: 'State file path',
                  i18n: i18n,
                ),
              ]) {
                if (check != null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(check)),
                  );
                  return;
                }
              }

              if (_accessSecretCtrl.text.trim().isEmpty && !_allowPublic) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      i18n.pick(
                        '请设置访客密码，或勾选“确认允许公开免密访问”后再保存',
                        'Please set a visitor password or confirm public mode before saving.',
                      ),
                    ),
                  ),
                );
                return;
              }

              final stunList = _stunServersCtrl.text
                  .split(',')
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .toList();

              final normalizedPortal = _portalUrlCtrl.text.trim().isEmpty
                  ? ''
                  : GatewayValidators.normalizePortalOrigin(_portalUrlCtrl.text);

              final newProfile = AgentProfile(
                id: _id,
                name: _nameCtrl.text.trim(),
                nodeId: GatewayValidators.normalizeNodeId(_nodeIdCtrl.text),
                mode: _mode,
                target: _targetCtrl.text.trim(),
                dirPath: _dirPathCtrl.text.trim(),
                filePath: _filePathCtrl.text.trim(),
                signalUrl: _signalUrlCtrl.text.trim(),
                signalSecret: _signalSecretCtrl.text,
                accessSecret: _accessSecretCtrl.text,
                allowPublic: _accessSecretCtrl.text.isEmpty
                    ? _allowPublic
                    : false,
                portalUrl: normalizedPortal,
                identityKey: _ephemeralIdentity
                    ? ''
                    : _identityKeyCtrl.text.trim(),
                stateFile: _stateFileCtrl.text.trim(),
                ephemeralIdentity: _ephemeralIdentity,
                forceRekey: _forceRekey,
                hideDotfiles: _hideDotfiles,
                fileInlineActive: _fileInlineActive,
                followSymlinks: _followSymlinks,
                iceMdns: _iceMdns,
                crossOriginIsolated: _crossOriginIsolated,
                upstreamHost: _upstreamHostCtrl.text.trim(),
                maxStreams: int.tryParse(_maxStreamsCtrl.text.trim()) ?? 512,
                stunServers: stunList.isEmpty ? null : stunList,
                turnUrl: _turnUrlCtrl.text.trim(),
                turnUser: _turnUserCtrl.text.trim(),
                turnPass: _turnPassCtrl.text,
                allowInsecureSignal: _allowInsecureSignal,
                insecureTarget: _insecureTarget,
                customBinaryPath: _customBinaryCtrl.text.trim().isEmpty
                    ? null
                    : _customBinaryCtrl.text.trim(),
                proxy: _proxyCtrl.text.trim(),
                sni: _sniCtrl.text.trim(),
                logLevel: _logLevel,
                logFormat: _logFormat,
                autoStart: _autoStart,
                autoRestart: _autoRestart,
              );
              widget.onSave(newProfile);
              Navigator.of(context).pop();
            },
            icon: const Icon(Icons.check),
            label: Text(i18n.t('common_save')),
          ),
      ],
    );
  }
}
