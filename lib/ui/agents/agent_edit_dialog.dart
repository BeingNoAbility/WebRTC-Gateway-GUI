import 'dart:async';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../../core/ui_scale.dart';
import '../../models/agent_profile.dart';

class AgentEditDialog extends StatefulWidget {
  final AgentProfile? initialProfile;
  final List<AgentProfile> existingProfiles;
  final void Function(AgentProfile) onSave;

  const AgentEditDialog({
    super.key,
    this.initialProfile,
    this.existingProfiles = const [],
    required this.onSave,
  });

  static void show(
    BuildContext context, {
    AgentProfile? profile,
    List<AgentProfile> existingProfiles = const [],
    required void Function(AgentProfile) onSave,
  }) {
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AgentEditDialog(
          initialProfile: profile,
          existingProfiles: existingProfiles,
          onSave: onSave,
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
  late TextEditingController _customBinaryCtrl;

  bool _showSignalSecret = false;
  bool _showAccessSecret = false;
  bool _showTurnPass = false;

  @override
  void initState() {
    super.initState();
    final p = widget.initialProfile;
    _id = p?.id ?? DateTime.now().millisecondsSinceEpoch.toString();
    _nameCtrl = TextEditingController(text: p?.name ?? '新穿透节点');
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

  String _generateRandomSecret([int length = 16]) {
    const chars =
        'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#%*';
    final rand = Random.secure();
    return List<String>.generate(
      length,
      (_) => chars[rand.nextInt(chars.length)],
    ).join();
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
    final viewportSize = MediaQuery.sizeOf(context);
    final uiScale = UiScaleTheme.of(context);
    final maxDialogWidth = min(
      viewportSize.width * 0.90,
      760.0 * uiScale.clamp(0.90, 1.35),
    );
    final dialogContentWidth = max(280.0, maxDialogWidth - 12);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final isPublicNoPassword = _accessSecretCtrl.text.trim().isEmpty;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
      contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      actionsPadding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
      title: Row(
        children: [
          Icon(
            widget.initialProfile == null
                ? Icons.add_circle_outline
                : Icons.edit_note_rounded,
            color: Colors.blueAccent,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              widget.initialProfile == null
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
                        decoration: InputDecoration(
                          labelText: i18n.pick(
                            'Node ID (唯一标识 -id)',
                            'Node ID (-id)',
                          ),
                          border: const OutlineInputBorder(),
                          prefixIcon: const Icon(Icons.fingerprint),
                        ),
                        validator: (v) {
                          final trimmed = v?.trim() ?? '';
                          if (trimmed.isEmpty) {
                            return i18n.pick(
                              '请输入 Node ID',
                              'Node ID is required',
                            );
                          }
                          if (!RegExp(
                            r'^[a-zA-Z0-9._-]{1,64}$',
                          ).hasMatch(trimmed)) {
                            return i18n.pick(
                              '仅限 1~64 位字母、数字、点(.)、下划线(_)或横杠(-)',
                              '1-64 chars: letters, digits, ., _, -',
                            );
                          }
                          final duplicate = widget.existingProfiles.any(
                            (other) =>
                                other.id != _id &&
                                other.nodeId.toLowerCase() ==
                                    trimmed.toLowerCase(),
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
                    onChanged: (v) => setState(() => _autoStart = v ?? false),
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
                    onChanged: (v) => setState(() => _autoRestart = v ?? false),
                  ),
                  const SizedBox(height: 12),

                  // 2. Operational Mode
                  Text(
                    i18n.pick(
                      '2. 穿透工作模式',
                      '2. Tunnel Mode',
                    ),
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
                    onSelectionChanged: (set) =>
                        setState(() => _mode = set.first),
                  ),
                  const SizedBox(height: 12),

                  if (_mode == TunnelMode.target) ...[
                    TextFormField(
                      controller: _targetCtrl,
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
                            (uri.scheme != 'http' && uri.scheme != 'https') ||
                            uri.host.isEmpty) {
                          return i18n.pick(
                            '请输入合法的 http:// 或 https:// 地址',
                            'Enter a valid http:// or https:// URL',
                          );
                        }
                        return null;
                      },
                    ),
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
                        ActionChip(
                          label: const Text(
                            'Ollama (11434)',
                            style: TextStyle(fontSize: 11),
                          ),
                          onPressed: () => setState(
                            () => _targetCtrl.text = 'http://127.0.0.1:11434',
                          ),
                        ),
                        ActionChip(
                          label: const Text(
                            'ComfyUI (8188)',
                            style: TextStyle(fontSize: 11),
                          ),
                          onPressed: () => setState(
                            () => _targetCtrl.text = 'http://127.0.0.1:8188',
                          ),
                        ),
                        ActionChip(
                          label: const Text(
                            'Jellyfin (8096)',
                            style: TextStyle(fontSize: 11),
                          ),
                          onPressed: () => setState(
                            () => _targetCtrl.text = 'http://127.0.0.1:8096',
                          ),
                        ),
                        ActionChip(
                          label: const Text(
                            '群晖 NAS (5000)',
                            style: TextStyle(fontSize: 11),
                          ),
                          onPressed: () => setState(
                            () => _targetCtrl.text = 'http://127.0.0.1:5000',
                          ),
                        ),
                        ActionChip(
                          label: const Text(
                            '前端 Dev (3000)',
                            style: TextStyle(fontSize: 11),
                          ),
                          onPressed: () => setState(
                            () => _targetCtrl.text = 'http://127.0.0.1:3000',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _upstreamHostCtrl,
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
                    ),
                    const SizedBox(height: 12),
                    AdaptiveFieldRow(
                    availableWidth: dialogContentWidth,
                      children: [
                        TextFormField(
                          controller: _proxyCtrl,
                          decoration: InputDecoration(
                            labelText: i18n.pick(
                              '目标出站代理 (-proxy)',
                              'Target Outbound Proxy (-proxy)',
                            ),
                            hintText: 'socks5://127.0.0.1:1080',
                            border: const OutlineInputBorder(),
                          ),
                        ),
                        TextFormField(
                          controller: _sniCtrl,
                          decoration: InputDecoration(
                            labelText: i18n.pick(
                              'HTTPS 目标 TLS SNI (-sni)',
                              'Target TLS SNI (-sni)',
                            ),
                            hintText: 'app.internal.example',
                            border: const OutlineInputBorder(),
                          ),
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
                        i18n.pick(
                          '反代局域网自签 HTTPS 服务（如 TrueNAS/PVE/路由器）时开启',
                          'For self-signed LAN HTTPS backends',
                        ),
                      ),
                      value: _insecureTarget,
                      onChanged: (v) =>
                          setState(() => _insecureTarget = v ?? false),
                    ),
                  ] else ...[
                    if (_mode == TunnelMode.dir)
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _dirPathCtrl,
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
                            onPressed: () => unawaited(_pickDirectory()),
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
                              validator: (v) => (v == null || v.trim().isEmpty)
                                  ? i18n.pick('请选择文件', 'Please select a file')
                                  : null,
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton.icon(
                            onPressed: () => unawaited(_pickFile()),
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
                      onChanged: (v) =>
                          setState(() => _hideDotfiles = v ?? true),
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
                      onChanged: (v) =>
                          setState(() => _followSymlinks = v ?? false),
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
                      onChanged: (v) =>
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
                      TextFormField(
                        controller: _signalUrlCtrl,
                        decoration: InputDecoration(
                          labelText: i18n.pick(
                            '信令服务地址 (-signal)',
                            'Signaling URL (-signal)',
                          ),
                          hintText: 'wss://signal.example.com/ws',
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
                              (uri.scheme != 'ws' && uri.scheme != 'wss') ||
                              uri.host.isEmpty) {
                            return i18n.pick(
                              '信令地址必须以 ws:// 或 wss:// 开头',
                              'Must start with ws:// or wss://',
                            );
                          }
                          return null;
                        },
                      ),
                      TextFormField(
                        controller: _portalUrlCtrl,
                        decoration: InputDecoration(
                          labelText: i18n.pick(
                            'Web 门户基础地址 (-portal-url)',
                            'Portal Base URL (-portal-url)',
                          ),
                          hintText: 'https://portal.example.com',
                          helperText: i18n.pick(
                            '可选，留空自动从信令地址推导',
                            'Optional, inferred from signal URL',
                          ),
                          border: const OutlineInputBorder(),
                        ),
                        validator: (v) {
                          final text = v?.trim() ?? '';
                          if (text.isEmpty) return null;
                          final uri = Uri.tryParse(text);
                          if (uri == null ||
                              (uri.scheme != 'http' && uri.scheme != 'https') ||
                              uri.host.isEmpty) {
                            return i18n.pick(
                              '需为 http(s):// 地址',
                              'Must be http(s):// URL',
                            );
                          }
                          return null;
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  AdaptiveFieldRow(
                    availableWidth: dialogContentWidth,
                    children: [
                      TextFormField(
                        controller: _signalSecretCtrl,
                        obscureText: !_showSignalSecret,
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
                          suffixIcon: IconButton(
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
                        ),
                      ),
                      TextFormField(
                        controller: _accessSecretCtrl,
                        obscureText: !_showAccessSecret,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: i18n.pick(
                            '访客访问密码 (-access-secret)',
                            'Visitor Password (-access-secret)',
                          ),
                          helperText: i18n.pick(
                            '强烈建议设置，可配合分享弹窗生成免密签名链接',
                            'Strongly recommended for safety',
                          ),
                          border: const OutlineInputBorder(),
                          prefixIcon: const Icon(Icons.lock_person_outlined),
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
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
                                      _generateRandomSecret();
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
                                TextButton.icon(
                                  onPressed: () => setState(() {
                                    _accessSecretCtrl.text =
                                        _generateRandomSecret();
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
                              onChanged: (v) =>
                                  setState(() => _allowPublic = v ?? false),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 14),
                  Container(
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: Theme.of(context)
                            .colorScheme
                            .outlineVariant
                            .withValues(alpha: 0.6),
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Theme(
                      data: Theme.of(context).copyWith(
                        dividerColor: Colors.transparent,
                      ),
                      child: ExpansionTile(
                        initiallyExpanded: false,
                        tilePadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 2,
                        ),
                        childrenPadding: const EdgeInsets.fromLTRB(
                          14,
                          4,
                          14,
                          14,
                        ),
                        leading: Icon(
                          Icons.tune_rounded,
                          size: 18,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        title: Text(
                          i18n.pick(
                            '高级配置（节点身份、并发隔离、STUN/TURN 与核心覆盖）',
                            'Advanced Options (Identity, Isolation, STUN/TURN & Binary)',
                          ),
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13.5,
                          ),
                        ),
                        children: [
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(
                      i18n.pick(
                        '允许信令密钥经非本机 ws:// 传输 (-allow-insecure-signal)',
                        'Allow Signal secret over remote ws:// (-allow-insecure-signal)',
                      ),
                    ),
                    subtitle: Text(
                      i18n.pick(
                        '仅用于隔离测试网络，密钥将明文传输',
                        'Isolated test networks only; secret is sent in cleartext',
                      ),
                    ),
                    value: _allowInsecureSignal,
                    onChanged: (v) =>
                        setState(() => _allowInsecureSignal = v ?? false),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(
                      i18n.pick(
                        '强制轮换信令端绑定的 Ed25519 公钥 (-force-rekey)',
                        'Force rotate bound Ed25519 key on signal server (-force-rekey)',
                      ),
                    ),
                    subtitle: Text(
                      i18n.pick(
                        '需要配置集群密钥且信令端允许轮换，用于重装/更换节点密钥后覆盖旧绑定',
                        'Requires signal secret and server support; overwrites existing node key binding',
                      ),
                    ),
                    value: _forceRekey,
                    onChanged: (v) => setState(() => _forceRekey = v ?? false),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(
                      i18n.pick(
                        '使用临时内存 Ed25519 身份 (-ephemeral-identity)',
                        'Use ephemeral in-memory Ed25519 identity (-ephemeral-identity)',
                      ),
                    ),
                    subtitle: Text(
                      i18n.pick(
                        '与 -identity-key 互斥；每次重启都会更换公钥指纹，不支持持久化分享链接',
                        'Mutually exclusive with -identity-key; breaks pinned links across restarts',
                      ),
                    ),
                    value: _ephemeralIdentity,
                    onChanged: (v) =>
                        setState(() => _ephemeralIdentity = v ?? false),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _identityKeyCtrl,
                          enabled: !_ephemeralIdentity,
                          decoration: InputDecoration(
                            labelText: i18n.pick(
                              '持久化 Ed25519 身份私钥路径 (-identity-key)',
                              'Persistent Ed25519 Key Path (-identity-key)',
                            ),
                            hintText: i18n.pick(
                              '留空自动在 GUI 数据目录生成并持久化',
                              'Empty auto-manages key in GUI data directory',
                            ),
                            border: const OutlineInputBorder(),
                            prefixIcon: const Icon(Icons.key_outlined),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: _ephemeralIdentity
                            ? null
                            : () => unawaited(_pickIdentityKey()),
                        child: Text(i18n.t('common_browse')),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _stateFileCtrl,
                          decoration: InputDecoration(
                            labelText: i18n.pick(
                              '能力链接撤销状态文件路径 (-state-file)',
                              'Capability Revocation State File (-state-file)',
                            ),
                            hintText: i18n.pick(
                              '留空自动使用 <identity-key>.state.json',
                              'Empty defaults to <identity-key>.state.json',
                            ),
                            border: const OutlineInputBorder(),
                            prefixIcon: const Icon(Icons.fact_check_outlined),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () => unawaited(_pickStateFile()),
                        child: Text(i18n.t('common_browse')),
                      ),
                    ],
                  ),

                  if (_allowInsecureSignal ||
                      (_mode == TunnelMode.target && _insecureTarget)) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.orange.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.gpp_maybe_outlined,
                            color: Colors.orange,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              i18n.pick(
                                '明文信令可泄露集群密钥。跳过目标证书校验时，无法验证对方就是指定的服务。',
                                'Plaintext signaling can expose the cluster secret. Skipping target TLS verification prevents verifying the backend identity.',
                              ),
                              style: const TextStyle(fontSize: 11.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 16),
                  const Divider(),
                  const SizedBox(height: 8),

                  // 4. Limits & Browser Isolation
                  Text(
                    i18n.pick(
                      '并发限制与浏览器隔离',
                      '4. Limits & Browser Isolation',
                    ),
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _maxStreamsCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: i18n.pick(
                        '最大并发流 (-max-streams)',
                        'Max Concurrent Streams (-max-streams)',
                      ),
                      border: const OutlineInputBorder(),
                    ),
                    validator: (value) {
                      final count = int.tryParse(value?.trim() ?? '');
                      return count == null || count < 1 || count > 16384
                          ? i18n.pick('请输入 1～16384', 'Enter 1–16384')
                          : null;
                    },
                  ),
                  const SizedBox(height: 6),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(
                      i18n.pick(
                        '请求跨源隔离 COOP/COEP (-cross-origin-isolated)',
                        'Request Cross-Origin Isolation (-cross-origin-isolated)',
                      ),
                    ),
                    subtitle: Text(
                      i18n.pick(
                        '为需要 SharedArrayBuffer / 多线程 WASM 的前端应用启用 Portal COOP+COEP',
                        'Enables Portal COOP/COEP for SharedArrayBuffer & threaded WASM apps',
                      ),
                    ),
                    value: _crossOriginIsolated,
                    onChanged: (v) =>
                        setState(() => _crossOriginIsolated = v ?? false),
                  ),

                  const SizedBox(height: 16),
                  const Divider(),
                  const SizedBox(height: 8),

                  // 5. Network & ICE Traversal
                  Text(
                    i18n.pick(
                      '网络穿越与 STUN/TURN',
                      '5. Network & ICE Traversal',
                    ),
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 6),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(
                      i18n.pick(
                        '通过 mDNS 混淆局域网/Docker/VPN 本机 ICE 候选 (-ice-mdns)',
                        'Obfuscate local host ICE candidates via mDNS (-ice-mdns)',
                      ),
                    ),
                    subtitle: Text(
                      i18n.pick(
                        '默认开启以隐藏内网 IP；仅在内网直连异常时关闭',
                        'Enabled by default to hide LAN/Docker/VPN IPs',
                      ),
                    ),
                    value: _iceMdns,
                    onChanged: (v) => setState(() => _iceMdns = v ?? true),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _stunServersCtrl,
                    decoration: InputDecoration(
                      labelText: i18n.pick(
                        '自定义 STUN 服务器列表 (-stun-servers)',
                        'STUN Servers (-stun-servers)',
                      ),
                      hintText: AgentProfile.defaultStunServers.join(','),
                      helperText: i18n.pick(
                        '逗号分隔的 STUN 地址，填 none 可禁用（也可在“网络诊断”测速后一键应用）',
                        'Comma-separated STUN URLs, or "none" to disable',
                      ),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  AdaptiveFieldRow(
                    availableWidth: dialogContentWidth,
                    flexes: const [2, 1, 1],
                    minItemWidth: 160,
                    children: [
                      TextFormField(
                        controller: _turnUrlCtrl,
                        decoration: InputDecoration(
                          labelText: i18n.pick(
                            'TURN 中继 URL (-turn-url)',
                            'TURN URL (-turn-url)',
                          ),
                          hintText: 'turn:relay.example.com:3478',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      TextFormField(
                        controller: _turnUserCtrl,
                        decoration: InputDecoration(
                          labelText: i18n.pick(
                            'TURN 用户名 (-turn-user)',
                            'TURN User',
                          ),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      TextFormField(
                        controller: _turnPassCtrl,
                        obscureText: !_showTurnPass,
                        decoration: InputDecoration(
                          labelText: i18n.pick(
                            'TURN 凭证 (-turn-pass)',
                            'TURN Pass',
                          ),
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            icon: Icon(
                              _showTurnPass
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                              size: 18,
                            ),
                            onPressed: () => setState(
                              () => _showTurnPass = !_showTurnPass,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 16),
                  const Divider(),
                  const SizedBox(height: 8),

                  // 6. Advanced Custom Binary
                  Text(
                    i18n.pick(
                      '专属核心覆盖',
                      '6. Custom Binary Override',
                    ),
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _customBinaryCtrl,
                          decoration: InputDecoration(
                            labelText: i18n.pick(
                              '为该节点指定专属 agent 可执行文件 (留空使用全局)',
                              'Custom agent binary path for this node (optional)',
                            ),
                            border: const OutlineInputBorder(),
                            prefixIcon: const Icon(Icons.terminal_rounded),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () => unawaited(_pickCustomBinary()),
                        child: Text(i18n.t('common_browse')),
                      ),
                    ],
                  ),
                        ],
                      ),
                    ),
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
          child: Text(i18n.t('common_cancel')),
        ),
        FilledButton.icon(
          onPressed: () {
            if (!(_formKey.currentState?.validate() ?? false)) return;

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

            final newProfile = AgentProfile(
              id: _id,
              name: _nameCtrl.text.trim(),
              nodeId: _nodeIdCtrl.text.trim().toLowerCase(),
              mode: _mode,
              target: _targetCtrl.text.trim(),
              dirPath: _dirPathCtrl.text.trim(),
              filePath: _filePathCtrl.text.trim(),
              signalUrl: _signalUrlCtrl.text.trim(),
              signalSecret: _signalSecretCtrl.text.trim(),
              accessSecret: _accessSecretCtrl.text.trim(),
              allowPublic: _accessSecretCtrl.text.trim().isEmpty
                  ? _allowPublic
                  : false,
              portalUrl: _portalUrlCtrl.text.trim(),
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
              turnPass: _turnPassCtrl.text.trim(),
              allowInsecureSignal: _allowInsecureSignal,
              insecureTarget: _insecureTarget,
              customBinaryPath: _customBinaryCtrl.text.trim().isEmpty
                  ? null
                  : _customBinaryCtrl.text.trim(),
              proxy: _proxyCtrl.text.trim(),
              sni: _sniCtrl.text.trim(),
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
