import 'dart:async';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../models/agent_profile.dart';
import '../../services/binary_manager.dart';
import '../../services/desktop_service.dart';
import '../../services/diagnostic_service.dart';
import '../../state/app_state.dart';

enum _WizardTrack { choose, agent, signal }

class SetupWizardDialog extends StatefulWidget {
  const SetupWizardDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const SetupWizardDialog(),
    );
  }

  @override
  State<SetupWizardDialog> createState() => _SetupWizardDialogState();
}

class _SetupWizardDialogState extends State<SetupWizardDialog> {
  static const _configGeneratorUrl =
      'https://beingnoability.github.io/WebRTC-Gateway/guide/config-generator';

  _WizardTrack _track = _WizardTrack.choose;
  int _step = 0; // 0..2 inside agent or signal track

  // Core binary check
  bool _checkingCore = true;
  bool _agentCoreReady = true;
  bool _signalCoreReady = true;

  // Agent track fields
  TunnelMode _agentMode = TunnelMode.target;
  final _agentNameCtrl = TextEditingController();
  final _nodeIdCtrl = TextEditingController();
  final _targetCtrl = TextEditingController(text: 'http://127.0.0.1:8080');
  final _signalUrlCtrl = TextEditingController();
  final _portalUrlCtrl = TextEditingController();
  final _agentSignalSecretCtrl = TextEditingController();
  final _accessSecretCtrl = TextEditingController();
  bool _allowPublic = false;
  bool _agentAutoStart = true;
  bool _agentAutoRestart = true;
  bool _obscureAccessSecret = true;
  bool _obscureAgentSignalSecret = true;
  bool _probingSignal = false;
  SignalProbeResult? _probeResult;

  // Signal track fields
  final _signalAddrCtrl = TextEditingController();
  final _signalOriginsCtrl = TextEditingController();
  final _signalSecretCtrl = TextEditingController();
  bool _signalAutoStart = true;
  int _proxyTemplateTab = 0; // 0 = Caddy, 1 = Nginx

  String? _errorText;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    final state = context.read<AppState>();
    final i18n = AppI18n();
    final nextNum = state.profiles.length + 1;
    _agentNameCtrl.text = i18n.pick('我的穿透节点 $nextNum', 'My Agent Node $nextNum');
    _nodeIdCtrl.text = 'node-$nextNum';

    _signalAddrCtrl.text = state.signalConfig.addr.trim().isEmpty
        ? '127.0.0.1:8888'
        : state.signalConfig.addr;
    _signalOriginsCtrl.text = state.signalConfig.portalOrigin;
    _signalSecretCtrl.text = state.signalConfig.signalSecret.trim().isNotEmpty
        ? state.signalConfig.signalSecret.trim()
        : _generateSecret();
    _signalAutoStart = state.signalConfig.autoStart;

    unawaited(_checkCoreBinaries());
  }

  @override
  void dispose() {
    _agentNameCtrl.dispose();
    _nodeIdCtrl.dispose();
    _targetCtrl.dispose();
    _signalUrlCtrl.dispose();
    _portalUrlCtrl.dispose();
    _agentSignalSecretCtrl.dispose();
    _accessSecretCtrl.dispose();
    _signalAddrCtrl.dispose();
    _signalOriginsCtrl.dispose();
    _signalSecretCtrl.dispose();
    super.dispose();
  }

  String _generateSecret([int length = 24]) {
    const chars =
        'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789';
    final rand = Random.secure();
    return List<String>.generate(
      length,
      (_) => chars[rand.nextInt(chars.length)],
    ).join();
  }

  Future<void> _checkCoreBinaries() async {
    final state = context.read<AppState>();
    try {
      final agentPath = await state.binaryManager.resolveAgentPath();
      final signalPath = await state.binaryManager.resolveSignalPath();
      final agentInfo = await state.binaryManager.inspectBinary(
        agentPath,
        expectedRole: CoreRole.agent,
      );
      final signalInfo = await state.binaryManager.inspectBinary(
        signalPath,
        expectedRole: CoreRole.signal,
      );
      if (mounted) {
        setState(() {
          _agentCoreReady = agentInfo.exists;
          _signalCoreReady = signalInfo.exists;
          _checkingCore = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _checkingCore = false);
      }
    }
  }

  void _dismissWizard() {
    context.read<AppState>().setOnboardingCompleted(true);
    Navigator.of(context).pop();
  }

  void _initLocalLoopbackDemo() {
    final state = context.read<AppState>();
    final i18n = AppI18n();
    final secret = state.signalConfig.signalSecret.trim().isNotEmpty
        ? state.signalConfig.signalSecret.trim()
        : _generateSecret();
    if (state.signalConfig.signalSecret.trim().isEmpty) {
      state.signalConfig.signalSecret = secret;
      state.syncSignalConfig();
    }
    var synced = 0;
    for (final profile in state.profiles) {
      if (profile.signalSecret.trim().isEmpty) {
        state.updateProfile(profile.copyWith(signalSecret: secret));
        synced++;
      }
    }
    state.setOnboardingCompleted(true);
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          i18n.pick(
            '已初始化本机回环测试密钥并同步至 $synced 个节点（仅限本机体验，公网访问请配置公网信令）。',
            'Initialized local loopback secret and synced to $synced node(s) (local testing only).',
          ),
        ),
      ),
    );
  }

  Future<void> _probeSignal() async {
    if (_probingSignal) return;
    setState(() {
      _probingSignal = true;
      _probeResult = null;
      _errorText = null;
    });
    final res = await context
        .read<AppState>()
        .diagnosticService
        .probeSignalEndpoint(_signalUrlCtrl.text);
    if (mounted) {
      setState(() {
        _probingSignal = false;
        _probeResult = res;
      });
    }
  }

  Future<void> _pickLocalPath() async {
    if (_agentMode == TunnelMode.dir) {
      final uri = await FilePicker.pickDirectory();
      if (uri != null && mounted) {
        setState(() => _targetCtrl.text = uri.toFilePath());
      }
    } else if (_agentMode == TunnelMode.file) {
      final files = await FilePicker.pickFiles();
      final path = files.isNotEmpty ? files.first.path : null;
      if (path != null && mounted) {
        setState(() => _targetCtrl.text = path);
      }
    }
  }

  bool _validateAgentStep(int step) {
    final i18n = AppI18n();
    if (step == 0) {
      final name = _agentNameCtrl.text.trim();
      final nodeId = _nodeIdCtrl.text.trim();
      final target = _targetCtrl.text.trim();
      if (name.isEmpty || nodeId.isEmpty) {
        setState(() {
          _errorText = i18n.pick(
            '请填写节点名称和唯一 Node ID。',
            'Please enter both node name and unique Node ID.',
          );
        });
        return false;
      }
      final existing = context.read<AppState>().profiles;
      if (existing.any(
        (p) => p.nodeId.trim().toLowerCase() == nodeId.toLowerCase(),
      )) {
        setState(() {
          _errorText = i18n.pick(
            'Node ID "$nodeId" 已存在，请换一个唯一标识。',
            'Node ID "$nodeId" already exists. Choose a unique identifier.',
          );
        });
        return false;
      }
      if (target.isEmpty) {
        setState(() {
          _errorText = i18n.pick(
            '请填写需要分享的本地目标地址或路径。',
            'Please specify a local target URL or file/directory path.',
          );
        });
        return false;
      }
      return true;
    }
    if (step == 1) {
      final sig = _signalUrlCtrl.text.trim();
      final uri = Uri.tryParse(sig);
      if (sig.isEmpty ||
          uri == null ||
          uri.host.isEmpty ||
          !const {'ws', 'wss'}.contains(uri.scheme)) {
        setState(() {
          _errorText = i18n.pick(
            '请输入有效的信令 WebSocket 地址（例如 wss://signal.example.com/ws）。',
            'Enter a valid signaling WebSocket URL (e.g. wss://signal.example.com/ws).',
          );
        });
        return false;
      }
      return true;
    }
    if (step == 2) {
      if (_accessSecretCtrl.text.trim().isEmpty && !_allowPublic) {
        setState(() {
          _errorText = i18n.pick(
            '请设置访客访问密码，或显式勾选「允许无密码公开访问」。',
            'Set a visitor access password or explicitly enable public access.',
          );
        });
        return false;
      }
      return true;
    }
    return true;
  }

  bool _validateSignalStep(int step) {
    final i18n = AppI18n();
    if (step == 0) {
      if (_signalAddrCtrl.text.trim().isEmpty) {
        setState(() {
          _errorText = i18n.pick(
            '请填写信令服务监听地址（如 127.0.0.1:8080 或 :8080）。',
            'Enter a listen address (e.g. 127.0.0.1:8080 or :8080).',
          );
        });
        return false;
      }
      return true;
    }
    if (step == 1) {
      if (_signalSecretCtrl.text.trim().isEmpty) {
        setState(() {
          _errorText = i18n.pick(
            '为防止信令被公网滥用，建议生成并填写 Agent 接入密钥。',
            'Set an Agent registration secret to prevent unauthorized public use.',
          );
        });
        return false;
      }
      return true;
    }
    return true;
  }

  Future<void> _finishAgent({required bool startNow}) async {
    if (!_validateAgentStep(2) || _submitting) return;
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    final state = context.read<AppState>();
    final id = 'agent-${DateTime.now().millisecondsSinceEpoch}';
    final profile = AgentProfile(
      id: id,
      name: _agentNameCtrl.text.trim(),
      nodeId: _nodeIdCtrl.text.trim(),
      mode: _agentMode,
      target: _agentMode == TunnelMode.target
          ? _targetCtrl.text.trim()
          : '',
      dirPath: _agentMode == TunnelMode.dir
          ? _targetCtrl.text.trim()
          : '',
      filePath: _agentMode == TunnelMode.file
          ? _targetCtrl.text.trim()
          : '',
      signalUrl: _signalUrlCtrl.text.trim(),
      portalUrl: _portalUrlCtrl.text.trim(),
      signalSecret: _agentSignalSecretCtrl.text.trim(),
      accessSecret: _accessSecretCtrl.text.trim(),
      allowPublic: _allowPublic,
      autoStart: _agentAutoStart,
      autoRestart: _agentAutoRestart,
    );
    state.addProfile(profile);
    state.setOnboardingCompleted(true);
    state.setTabIndex(1);
    if (startNow) {
      unawaited(state.startAgent(profile));
    }
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _finishSignal({required bool startNow}) async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    final state = context.read<AppState>();
    state.signalConfig.addr = _signalAddrCtrl.text.trim();
    state.signalConfig.portalOrigin = _signalOriginsCtrl.text.trim();
    state.signalConfig.signalSecret = _signalSecretCtrl.text.trim();
    state.signalConfig.allowAnonymousAgents = false;
    state.signalConfig.dev = false;
    state.signalConfig.autoStart = _signalAutoStart;
    state.syncSignalConfig();
    state.setOnboardingCompleted(true);
    state.setTabIndex(2);
    if (startNow) {
      unawaited(state.startSignalServer());
    }
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  String _extractPort(String addr) {
    final trimmed = addr.trim();
    final idx = trimmed.lastIndexOf(':');
    if (idx != -1 && idx + 1 < trimmed.length) {
      return trimmed.substring(idx + 1);
    }
    return '8080';
  }

  String _caddySnippet() {
    final port = _extractPort(_signalAddrCtrl.text);
    return '''signal.example.com {
    reverse_proxy 127.0.0.1:$port
}''';
  }

  String _nginxSnippet() {
    final port = _extractPort(_signalAddrCtrl.text);
    return '''location /ws {
    proxy_pass http://127.0.0.1:$port;
    proxy_http_version 1.1;
    proxy_set_header Upgrade \$http_upgrade;
    proxy_set_header Connection "upgrade";
    proxy_set_header Host \$host;
    proxy_read_timeout 3600s;
}''';
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final cs = Theme.of(context).colorScheme;
    final media = MediaQuery.sizeOf(context);
    final dialogWidth = (media.width * 0.86).clamp(520.0, 740.0);
    final maxBodyHeight = (media.height * 0.62).clamp(300.0, 520.0);

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: SizedBox(
        width: dialogWidth,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(context, i18n, cs),
            Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.45)),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxBodyHeight),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!_checkingCore &&
                        (!_agentCoreReady || !_signalCoreReady))
                      _buildCoreMissingBanner(context, i18n, cs),
                    if (_errorText != null) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 14),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: cs.errorContainer.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.error_outline_rounded,
                              size: 18,
                              color: cs.onErrorContainer,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _errorText!,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: cs.onErrorContainer,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (_track == _WizardTrack.choose)
                      _buildChooseStep(i18n, cs)
                    else if (_track == _WizardTrack.agent)
                      _buildAgentStep(i18n, cs)
                    else
                      _buildSignalStep(i18n, cs),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.45)),
            _buildFooter(i18n, cs),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, AppI18n i18n, ColorScheme cs) {
    final String title;
    final String badge;
    if (_track == _WizardTrack.choose) {
      title = i18n.pick('WebRTC Gateway 配置向导', 'WebRTC Gateway Setup Wizard');
      badge = i18n.pick('选择场景', 'Choose Role');
    } else if (_track == _WizardTrack.agent) {
      title = i18n.pick('配置穿透节点（Agent）', 'Configure Agent Node');
      badge = i18n.pick('第 ${_step + 1} 步 / 共 3 步', 'Step ${_step + 1} of 3');
    } else {
      title = i18n.pick('部署公网信令（Signal）', 'Configure Signal Server');
      badge = i18n.pick('第 ${_step + 1} 步 / 共 3 步', 'Step ${_step + 1} of 3');
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 18, 16, 16),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: cs.primaryContainer.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              _track == _WizardTrack.signal
                  ? Icons.dns_rounded
                  : Icons.auto_fix_high_rounded,
              color: cs.primary,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  badge,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: cs.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: i18n.pick('关闭向导', 'Close wizard'),
            onPressed: _dismissWizard,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }

  Widget _buildCoreMissingBanner(
    BuildContext context,
    AppI18n i18n,
    ColorScheme cs,
  ) {
    final missing = [
      if (!_agentCoreReady) 'agent',
      if (!_signalCoreReady) 'signal',
    ].join(' / ');
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cs.secondaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Icon(Icons.download_for_offline_outlined, size: 18, color: cs.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              i18n.pick(
                '尚未检测到本地核心程序（$missing），您可先完成配置，再前往「全局设置」一键下载。',
                'Core binary ($missing) not found yet. You can finish setup now and download it in Settings.',
              ),
              style: const TextStyle(fontSize: 12.5, height: 1.35),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () {
              final state = context.read<AppState>();
              state.setOnboardingCompleted(true);
              state.setTabIndex(5);
              Navigator.of(context).pop();
            },
            child: Text(i18n.pick('去下载', 'Download')),
          ),
        ],
      ),
    );
  }

  Widget _buildChooseStep(AppI18n i18n, ColorScheme cs) {
    final agentCard = _RoleChoiceCard(
      icon: Icons.hub_rounded,
      accent: cs.primary,
      badge: i18n.pick('推荐 · 90% 用户', 'Recommended'),
      title: i18n.pick('分享本机服务或文件（Agent）', 'Share Local Services (Agent)'),
      description: i18n.pick(
        '把本机 NAS、Web 应用、目录或单文件安全穿透给外部访客。无需公网 IP，只需填入已有公网信令地址即可。',
        'Expose local web apps, NAS, or files via P2P. No public IP needed—just connect to a public signaling server.',
      ),
      bullets: [
        i18n.pick('支持本地服务反代 / 静态目录 / 单文件直传', 'Reverse proxy, static directory, or single file'),
        i18n.pick('内置连通性探测与异常自动退避重启', 'Built-in reachability probe & auto-restart'),
      ],
      onTap: () => setState(() {
        _track = _WizardTrack.agent;
        _step = 0;
        _errorText = null;
      }),
    );

    final signalCard = _RoleChoiceCard(
      icon: Icons.dns_rounded,
      accent: cs.tertiary,
      badge: i18n.pick('VPS / 自建运维', 'Self-Host / Ops'),
      title: i18n.pick('自建公网信令服务（Signal）', 'Host Signaling Server (Signal)'),
      description: i18n.pick(
        '在具备公网 IP、端口映射或域名的服务器上部署信令节点，负责协调多台内网 Agent 与浏览器的 P2P 握手。',
        'Deploy a signaling coordinator on a public VPS or domain so multiple Agent nodes and browsers can connect.',
      ),
      bullets: [
        i18n.pick('自动生成强接入密钥，默认拒绝匿名 Agent', 'Auto-generates strong Agent secret by default'),
        i18n.pick('附带 Caddy / Nginx WSS 反向代理模板', 'Includes Caddy / Nginx WSS proxy snippets'),
      ],
      onTap: () => setState(() {
        _track = _WizardTrack.signal;
        _step = 0;
        _errorText = null;
      }),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          i18n.pick(
            'WebRTC Gateway 的内网端（Agent）与信令端（Signal）通常部署在不同机器上。请先选择当前这台设备的用途：',
            'Agent and Signal usually run on different machines. Choose how you plan to use this device:',
          ),
          style: TextStyle(
            fontSize: 13.5,
            height: 1.5,
            color: cs.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 18),
        LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth >= 560) {
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: agentCard),
                    const SizedBox(width: 14),
                    Expanded(child: signalCard),
                  ],
                ),
              );
            }
            return Column(
              children: [
                agentCard,
                const SizedBox(height: 12),
                signalCard,
              ],
            );
          },
        ),
        const SizedBox(height: 14),
        Center(
          child: TextButton.icon(
            onPressed: _initLocalLoopbackDemo,
            icon: const Icon(Icons.science_outlined, size: 17),
            label: Text(
              i18n.pick(
                '暂无公网信令？点此初始化本机回环体验（仅限本机测试）',
                'No public signal yet? Initialize local loopback test',
              ),
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAgentStep(AppI18n i18n, ColorScheme cs) {
    if (_step == 0) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            i18n.pick('1. 选择要分享的本地目标', '1. Choose what to share locally'),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          SegmentedButton<TunnelMode>(
            segments: [
              ButtonSegment(
                value: TunnelMode.target,
                icon: const Icon(Icons.language_rounded, size: 17),
                label: Text(i18n.pick('本地服务反代', 'Reverse Proxy')),
              ),
              ButtonSegment(
                value: TunnelMode.dir,
                icon: const Icon(Icons.folder_outlined, size: 17),
                label: Text(i18n.pick('静态目录', 'Directory')),
              ),
              ButtonSegment(
                value: TunnelMode.file,
                icon: const Icon(Icons.insert_drive_file_outlined, size: 17),
                label: Text(i18n.pick('单文件直传', 'Single File')),
              ),
            ],
            selected: {_agentMode},
            onSelectionChanged: (sel) {
              setState(() {
                _agentMode = sel.first;
                _errorText = null;
                if (_agentMode == TunnelMode.target &&
                    !_targetCtrl.text.startsWith('http')) {
                  _targetCtrl.text = 'http://127.0.0.1:8080';
                } else if (_agentMode != TunnelMode.target &&
                    _targetCtrl.text.startsWith('http')) {
                  _targetCtrl.clear();
                }
              });
            },
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _targetCtrl,
            decoration: InputDecoration(
              labelText: _agentMode == TunnelMode.target
                  ? i18n.pick('本地服务地址 (-target)', 'Local Target URL (-target)')
                  : _agentMode == TunnelMode.dir
                  ? i18n.pick('本地目录路径 (-dir)', 'Local Directory (-dir)')
                  : i18n.pick('本地文件路径 (-file)', 'Local File Path (-file)'),
              hintText: _agentMode == TunnelMode.target
                  ? 'http://127.0.0.1:8080'
                  : i18n.pick('点击右侧按钮浏览选择', 'Browse to choose path'),
              border: const OutlineInputBorder(),
              suffixIcon: _agentMode == TunnelMode.target
                  ? null
                  : IconButton(
                      tooltip: i18n.pick('浏览', 'Browse'),
                      onPressed: _pickLocalPath,
                      icon: const Icon(Icons.folder_open_rounded),
                    ),
            ),
          ),
          if (_agentMode == TunnelMode.target) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final preset in const [
                  ('Ollama (11434)', 'http://127.0.0.1:11434'),
                  ('Jellyfin (8096)', 'http://127.0.0.1:8096'),
                  ('群晖 NAS (5000)', 'http://127.0.0.1:5000'),
                  ('前端 Dev (3000)', 'http://127.0.0.1:3000'),
                ])
                  ActionChip(
                    label: Text(preset.$1, style: const TextStyle(fontSize: 12)),
                    onPressed: () =>
                        setState(() => _targetCtrl.text = preset.$2),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _agentNameCtrl,
                  decoration: InputDecoration(
                    labelText: i18n.pick('节点名称', 'Node Name'),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _nodeIdCtrl,
                  decoration: InputDecoration(
                    labelText: i18n.pick('唯一 Node ID (-id)', 'Unique Node ID'),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
        ],
      );
    }

    if (_step == 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  i18n.pick('2. 连接公网信令服务器', '2. Connect to Public Signaling'),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () => unawaited(
                  DesktopService.openExternalUrl(_configGeneratorUrl),
                ),
                icon: const Icon(Icons.open_in_new_rounded, size: 15),
                label: Text(
                  i18n.pick('官方配置生成器', 'Config Generator'),
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _signalUrlCtrl,
                  decoration: InputDecoration(
                    labelText: i18n.pick(
                      '公网信令地址 (-signal)',
                      'Signaling URL (-signal)',
                    ),
                    hintText: 'wss://signal.example.com/ws',
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                height: 52,
                child: FilledButton.tonalIcon(
                  onPressed: _probingSignal ? null : _probeSignal,
                  icon: _probingSignal
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.network_check_rounded, size: 18),
                  label: Text(i18n.pick('测试连通性', 'Probe')),
                ),
              ),
            ],
          ),
          if (_probeResult != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: _probeResult!.reachable
                    ? Colors.green.withValues(alpha: 0.12)
                    : cs.errorContainer.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    _probeResult!.reachable
                        ? Icons.check_circle_outline_rounded
                        : Icons.wifi_off_rounded,
                    size: 17,
                    color: _probeResult!.reachable
                        ? Colors.green.shade700
                        : cs.onErrorContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _probeResult!.reachable
                          ? i18n.pick(
                              '信令端点可达：${_probeResult!.detail}',
                              'Endpoint reachable: ${_probeResult!.detail}',
                            )
                          : i18n.pick(
                              '探测失败：${_probeResult!.detail}',
                              'Probe failed: ${_probeResult!.detail}',
                            ),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: _probeResult!.reachable
                            ? Colors.green.shade800
                            : cs.onErrorContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          TextField(
            controller: _portalUrlCtrl,
            decoration: InputDecoration(
              labelText: i18n.pick(
                '访客 Portal 地址（可选，用于生成分享链接）',
                'Portal URL (optional, for share links)',
              ),
              hintText: 'https://portal.example.com/',
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _agentSignalSecretCtrl,
            obscureText: _obscureAgentSignalSecret,
            decoration: InputDecoration(
              labelText: i18n.pick(
                '信令接入密钥 (-signal-secret，视服务端要求填写)',
                'Signal Registration Secret (if required)',
              ),
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                onPressed: () => setState(
                  () => _obscureAgentSignalSecret = !_obscureAgentSignalSecret,
                ),
                icon: Icon(
                  _obscureAgentSignalSecret
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          i18n.pick('3. 访问安全与保活策略', '3. Access Security & Reliability'),
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _accessSecretCtrl,
          obscureText: _obscureAccessSecret,
          enabled: !_allowPublic,
          decoration: InputDecoration(
            labelText: i18n.pick(
              '访客访问密码（强烈建议设置）',
              'Visitor Access Password (Recommended)',
            ),
            hintText: i18n.pick(
              '访客打开链接时需输入此密码',
              'Visitors must enter this password to connect',
            ),
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              onPressed: () => setState(
                () => _obscureAccessSecret = !_obscureAccessSecret,
              ),
              icon: Icon(
                _obscureAccessSecret
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _allowPublic,
          onChanged: (v) => setState(() {
            _allowPublic = v ?? false;
            _errorText = null;
          }),
          title: Text(
            i18n.pick('允许无密码公开访问（仅限公开静态站）', 'Allow passwordless public access'),
            style: const TextStyle(fontSize: 13.5),
          ),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _agentAutoStart,
          onChanged: (v) => setState(() => _agentAutoStart = v ?? false),
          title: Text(
            i18n.pick('随软件启动自动运行该节点', 'Auto-start this node on launch'),
            style: const TextStyle(fontSize: 13.5),
          ),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _agentAutoRestart,
          onChanged: (v) => setState(() => _agentAutoRestart = v ?? false),
          title: Text(
            i18n.pick(
              '异常退出自动退避重启（最多 5 次）',
              'Auto-restart on crash with backoff (up to 5x)',
            ),
            style: const TextStyle(fontSize: 13.5),
          ),
          subtitle: Text(
            i18n.pick(
              '按 3s / 6s / 15s / 30s / 60s 退避重试，适合 NAS 与无人值守场景',
              'Retries at 3s / 6s / 15s / 30s / 60s; ideal for NAS & unattended hosts',
            ),
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ],
    );
  }

  Widget _buildSignalStep(AppI18n i18n, ColorScheme cs) {
    if (_step == 0) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            i18n.pick('1. 监听地址与公网来源限制', '1. Listen Address & Allowed Origins'),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _signalAddrCtrl,
            decoration: InputDecoration(
              labelText: i18n.pick('监听地址 (-addr)', 'Listen Address (-addr)'),
              hintText: '127.0.0.1:8888',
              helperText: i18n.pick(
                '若前面挂 Caddy/Nginx 反代，保持 127.0.0.1:8888 最安全',
                'Keep 127.0.0.1:8888 when running behind Caddy or Nginx TLS',
              ),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _signalOriginsCtrl,
            decoration: InputDecoration(
              labelText: i18n.pick(
                '允许的 Portal 来源 (-portal-origin)',
                'Allowed Portal Origins (-portal-origin)',
              ),
              hintText: 'https://portal.example.com',
              helperText: i18n.pick(
                '多个域名用逗号分隔；公网生产环境已自动禁用 -dev 模式',
                'Comma-separated origins; -dev mode stays disabled for production safety',
              ),
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      );
    }

    if (_step == 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            i18n.pick('2. 配置 Agent 接入鉴权密钥', '2. Agent Registration Secret'),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            i18n.pick(
              '所有连接到此信令的内网 Agent 都需要填写相同的密钥，以防止公网陌生节点蹭用中转资源。',
              'Every Agent connecting to this server must provide this secret to prevent unauthorized use.',
            ),
            style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _signalSecretCtrl,
            decoration: InputDecoration(
              labelText: i18n.pick(
                '信令接入密钥 (-signal-secret)',
                'Signal Secret (-signal-secret)',
              ),
              border: const OutlineInputBorder(),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: i18n.pick('重新生成', 'Regenerate'),
                    onPressed: () =>
                        setState(() => _signalSecretCtrl.text = _generateSecret()),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                  IconButton(
                    tooltip: i18n.pick('复制密钥', 'Copy secret'),
                    onPressed: () {
                      Clipboard.setData(
                        ClipboardData(text: _signalSecretCtrl.text.trim()),
                      );
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            i18n.pick('已复制信令密钥', 'Signal secret copied'),
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.copy_rounded),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _signalAutoStart,
            onChanged: (v) => setState(() => _signalAutoStart = v ?? false),
            title: Text(
              i18n.pick(
                '随软件启动自动运行本地信令服务',
                'Auto-start local signaling server on launch',
              ),
              style: const TextStyle(fontSize: 13.5),
            ),
          ),
        ],
      );
    }

    final snippet = _proxyTemplateTab == 0 ? _caddySnippet() : _nginxSnippet();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          i18n.pick(
            '3. WSS 反向代理参考（推荐配置 HTTPS/WSS）',
            '3. WSS Reverse Proxy Reference',
          ),
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          i18n.pick(
            '浏览器端访问 Portal 时要求 WSS 加密通道，可直接复制以下最小反代配置到您的公网服务器：',
            'Browsers require WSS over TLS. Copy one of these minimal proxy snippets to your public server:',
          ),
          style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            ChoiceChip(
              label: const Text('Caddy'),
              selected: _proxyTemplateTab == 0,
              onSelected: (_) => setState(() => _proxyTemplateTab = 0),
            ),
            const SizedBox(width: 8),
            ChoiceChip(
              label: const Text('Nginx'),
              selected: _proxyTemplateTab == 1,
              onSelected: (_) => setState(() => _proxyTemplateTab = 1),
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: snippet));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(i18n.pick('已复制反代配置片段', 'Proxy snippet copied')),
                  ),
                );
              },
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: Text(i18n.pick('复制配置', 'Copy')),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.45)),
          ),
          child: SelectableText(
            snippet,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 12.5,
              height: 1.45,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFooter(AppI18n i18n, ColorScheme cs) {
    if (_track == _WizardTrack.choose) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
        child: Row(
          children: [
            Text(
              i18n.pick(
                '随时可在左下角「配置向导」重新打开',
                'Reopen anytime from "Setup Wizard" in the sidebar',
              ),
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            const Spacer(),
            TextButton(
              onPressed: _dismissWizard,
              child: Text(i18n.pick('跳过，直接进入主界面', 'Skip for now')),
            ),
          ],
        ),
      );
    }

    final isLast = _step == 2;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
      child: Row(
        children: [
          TextButton.icon(
            onPressed: _submitting
                ? null
                : () => setState(() {
                    _errorText = null;
                    if (_step == 0) {
                      _track = _WizardTrack.choose;
                    } else {
                      _step--;
                    }
                  }),
            icon: const Icon(Icons.arrow_back_rounded, size: 16),
            label: Text(
              _step == 0
                  ? i18n.pick('重选场景', 'Change Role')
                  : i18n.pick('上一步', 'Back'),
            ),
          ),
          const Spacer(),
          if (!isLast)
            FilledButton.icon(
              onPressed: () {
                final ok = _track == _WizardTrack.agent
                    ? _validateAgentStep(_step)
                    : _validateSignalStep(_step);
                if (ok) {
                  setState(() {
                    _errorText = null;
                    _step++;
                  });
                }
              },
              icon: const Icon(Icons.arrow_forward_rounded, size: 16),
              label: Text(i18n.pick('下一步', 'Next')),
            )
          else ...[
            OutlinedButton(
              onPressed: _submitting
                  ? null
                  : () => _track == _WizardTrack.agent
                      ? unawaited(_finishAgent(startNow: false))
                      : unawaited(_finishSignal(startNow: false)),
              child: Text(i18n.pick('仅保存配置', 'Save Only')),
            ),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: _submitting
                  ? null
                  : () => _track == _WizardTrack.agent
                      ? unawaited(_finishAgent(startNow: true))
                      : unawaited(_finishSignal(startNow: true)),
              icon: const Icon(Icons.rocket_launch_rounded, size: 16),
              label: Text(
                _track == _WizardTrack.agent
                    ? i18n.pick('保存并立即启动', 'Save & Start')
                    : i18n.pick('保存并启动信令', 'Save & Start Signal'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RoleChoiceCard extends StatelessWidget {
  final IconData icon;
  final Color accent;
  final String badge;
  final String title;
  final String description;
  final List<String> bullets;
  final VoidCallback onTap;

  const _RoleChoiceCard({
    required this.icon,
    required this.accent,
    required this.badge,
    required this.title,
    required this.description,
    required this.bullets,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.65)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, color: accent, size: 22),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      badge,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: accent,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                description,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              for (final b in bullets)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.check_rounded,
                        size: 15,
                        color: accent,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          b,
                          style: const TextStyle(fontSize: 12, height: 1.35),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
