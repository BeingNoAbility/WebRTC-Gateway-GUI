import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../core/proxy_templates.dart';
import '../../core/secret_utils.dart';
import '../../core/validators.dart';
import '../../models/agent_profile.dart';
import '../../services/binary_manager.dart';
import '../../services/desktop_service.dart';
import '../../services/diagnostic_service.dart';
import '../../state/app_state.dart';
import 'wizard_widgets.dart';

enum _WizardTrack { choose, agent, signal }

enum _SandboxTier { tier1Wildcard, tier2SameSite, tier2Fixed }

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
  int _step = 0;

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
  bool _probingTarget = false;
  TargetProbeResult? _targetProbeResult;

  // Signal track fields
  _SandboxTier _sandboxTier = _SandboxTier.tier1Wildcard;
  final _signalAddrCtrl = TextEditingController();
  final _signalPortalOriginCtrl = TextEditingController();
  final _signalSandboxOriginCtrl = TextEditingController();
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

    final cfg = state.signalConfig;
    _signalAddrCtrl.text = cfg.addr.trim().isEmpty ? '127.0.0.1:8888' : cfg.addr;
    _signalPortalOriginCtrl.text = cfg.portalOrigin;
    _signalSandboxOriginCtrl.text = cfg.sandboxOrigin;
    if (cfg.allowSameSiteSandbox) {
      _sandboxTier = _SandboxTier.tier2SameSite;
    } else if (cfg.sandboxOrigin.isNotEmpty && !cfg.sandboxOrigin.contains('*.')) {
      _sandboxTier = _SandboxTier.tier2Fixed;
    }
    _signalSecretCtrl.text = cfg.signalSecret.trim().isNotEmpty
        ? cfg.signalSecret.trim()
        : generateSecureSecret();
    _signalAutoStart = cfg.autoStart;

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
    _signalPortalOriginCtrl.dispose();
    _signalSandboxOriginCtrl.dispose();
    _signalSecretCtrl.dispose();
    super.dispose();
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
          _agentCoreReady = agentInfo.isValid;
          _signalCoreReady = signalInfo.isValid;
          _checkingCore = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _checkingCore = false);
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
        : generateSecureSecret();
    if (state.signalConfig.signalSecret.trim().isEmpty) {
      state.signalConfig.signalSecret = secret;
      state.syncSignalConfig(bumpRevision: true);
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

  Future<void> _probeLocalTarget() async {
    if (_probingTarget) return;
    setState(() {
      _probingTarget = true;
      _targetProbeResult = null;
      _errorText = null;
    });
    final res = await context
        .read<AppState>()
        .diagnosticService
        .probeLocalTarget(_targetCtrl.text, allowSelfSigned: true);
    if (mounted) {
      setState(() {
        _probingTarget = false;
        _targetProbeResult = res;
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

  void _suggestSandboxOrigin() {
    final portal = _signalPortalOriginCtrl.text.trim();
    if (portal.isEmpty) return;
    final uri = Uri.tryParse(portal);
    if (uri == null || uri.host.isEmpty) return;
    final scheme = uri.scheme == 'http' ? 'http' : 'https';
    final portSuffix = uri.hasPort ? ':${uri.port}' : '';
    final root = GatewayValidators.approximateRegistrableDomain(uri.host);
    if (_sandboxTier == _SandboxTier.tier2SameSite && root.contains('.')) {
      _signalSandboxOriginCtrl.text = '$scheme://*.sbx.$root$portSuffix';
    } else if (_sandboxTier == _SandboxTier.tier1Wildcard) {
      _signalSandboxOriginCtrl.text = '$scheme://*.sandbox.example.net$portSuffix';
    } else {
      _signalSandboxOriginCtrl.text = '$scheme://app.example.net$portSuffix';
    }
  }

  bool _validateAgentStep(int step) {
    final i18n = AppI18n();
    if (step == 0) {
      final name = _agentNameCtrl.text.trim();
      final target = _targetCtrl.text.trim();
      if (name.isEmpty) {
        setState(() {
          _errorText = i18n.pick('请填写节点友好名称。', 'Please enter a display name.');
        });
        return false;
      }
      final nodeErr = GatewayValidators.validateNodeId(_nodeIdCtrl.text, i18n: i18n);
      if (nodeErr != null) {
        setState(() => _errorText = nodeErr);
        return false;
      }
      final normalizedNodeId = GatewayValidators.normalizeNodeId(_nodeIdCtrl.text);
      final existing = context.read<AppState>().profiles;
      if (existing.any((p) => p.nodeId.trim().toLowerCase() == normalizedNodeId)) {
        setState(() {
          _errorText = i18n.pick(
            'Node ID "$normalizedNodeId" 已存在，请换一个唯一标识。',
            'Node ID "$normalizedNodeId" already exists. Choose a unique identifier.',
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
      if (_agentMode == TunnelMode.target) {
        final uri = Uri.tryParse(target);
        if (uri == null ||
            (uri.scheme != 'http' && uri.scheme != 'https') ||
            uri.host.isEmpty) {
          setState(() {
            _errorText = i18n.pick(
              '目标地址须为合法的 http:// 或 https:// 地址。',
              'Target URL must be a valid http:// or https:// URL.',
            );
          });
          return false;
        }
      }
      if (_agentMode == TunnelMode.file) {
        final fileErr = GatewayValidators.validateFilePathNotDir(
          target,
          fieldLabelZh: '单文件路径',
          fieldLabelEn: 'File path',
          i18n: i18n,
        );
        if (fileErr != null) {
          setState(() => _errorText = fileErr);
          return false;
        }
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
            '请输入有效的信令 WebSocket 地址（例如 wss://portal.example.com/ws）。',
            'Enter a valid signaling WebSocket URL (e.g. wss://portal.example.com/ws).',
          );
        });
        return false;
      }
      final portalErr = GatewayValidators.validatePortalUrl(
        _portalUrlCtrl.text,
        i18n: i18n,
      );
      if (portalErr != null) {
        setState(() => _errorText = portalErr);
        return false;
      }
      final secErr = GatewayValidators.validateSecretHygiene(
        _agentSignalSecretCtrl.text,
        fieldLabelZh: '集群接入密钥',
        fieldLabelEn: 'Signal secret',
        minUtf8Bytes: _agentSignalSecretCtrl.text.isNotEmpty
            ? GatewayValidators.minSignalSecretBytes
            : 0,
        i18n: i18n,
      );
      if (secErr != null) {
        setState(() => _errorText = secErr);
        return false;
      }
      return true;
    }
    if (step == 2) {
      if (!_allowPublic) {
        final passErr = GatewayValidators.validateSecretHygiene(
          _accessSecretCtrl.text,
          fieldLabelZh: '访客访问密码',
          fieldLabelEn: 'Visitor password',
          required: true,
          i18n: i18n,
        );
        if (passErr != null) {
          setState(() => _errorText = passErr);
          return false;
        }
      }
      return true;
    }
    return true;
  }

  bool _validateSignalStep(int step) {
    final i18n = AppI18n();
    if (step == 0) {
      final addr = _signalAddrCtrl.text.trim();
      final parsedAddr = GatewayValidators.parseListenAddr(addr);
      if (parsedAddr == null || parsedAddr.port == 0) {
        setState(() {
          _errorText = i18n.pick(
            '请填写有效的固定监听地址与端口（如 127.0.0.1:8888 或 0.0.0.0:8888）。',
            'Enter a valid host:port listen address (e.g. 127.0.0.1:8888).',
          );
        });
        return false;
      }
      final portalRaw = _signalPortalOriginCtrl.text.trim();
      final sandboxRaw = _signalSandboxOriginCtrl.text.trim();
      final hasPortal = portalRaw.isNotEmpty;
      final hasSandbox = sandboxRaw.isNotEmpty;
      if (hasPortal != hasSandbox) {
        setState(() {
          _errorText = i18n.pick(
            '上游强制要求 Portal 来源与 Sandbox 来源必须成对配置（或同时留空仅作本机回环）。',
            'Both Portal origin and Sandbox origin must be configured together (or both empty for loopback only).',
          );
        });
        return false;
      }
      if (!hasPortal && !GatewayValidators.isLoopbackListenAddr(addr)) {
        setState(() {
          _errorText = i18n.pick(
            '监听非回环地址时必须同时填写 Portal 来源与 Sandbox 来源。',
            'Non-loopback listen addresses require both Portal origin and Sandbox origin.',
          );
        });
        return false;
      }
      if (hasPortal) {
        final pErr = GatewayValidators.validateSignalOrigin(
          portalRaw,
          allowWildcard: false,
          i18n: i18n,
        );
        if (pErr != null) {
          setState(() => _errorText = '${i18n.pick("Portal 来源", "Portal origin")}: $pErr');
          return false;
        }
        final sErr = GatewayValidators.validateSignalOrigin(
          sandboxRaw,
          allowWildcard: _sandboxTier != _SandboxTier.tier2Fixed,
          i18n: i18n,
        );
        if (sErr != null) {
          setState(() => _errorText = '${i18n.pick("Sandbox 来源", "Sandbox origin")}: $sErr');
          return false;
        }
        final pScheme = portalRaw.toLowerCase().startsWith('https://') ? 'https' : 'http';
        final sScheme = sandboxRaw.toLowerCase().startsWith('https://') ? 'https' : 'http';
        if (pScheme != sScheme) {
          setState(() {
            _errorText = i18n.pick(
              'Portal 来源与 Sandbox 来源必须使用相同协议（同为 https:// 或同为 http://）。',
              'Portal and Sandbox origins must use the same scheme (both https:// or both http://).',
            );
          });
          return false;
        }
        if (_sandboxTier != _SandboxTier.tier2Fixed && !sandboxRaw.contains('*.')) {
          setState(() {
            _errorText = i18n.pick(
              '通配符沙箱档位要求 Sandbox 来源以 https://*. 开头（如 https://*.sandbox.example.net）。',
              'Wildcard sandbox tier requires Sandbox origin starting with https://*.',
            );
          });
          return false;
        }
      }
      return true;
    }
    if (step == 1) {
      final err = GatewayValidators.validateSecretHygiene(
        _signalSecretCtrl.text,
        fieldLabelZh: '信令接入密钥',
        fieldLabelEn: 'Signal secret',
        required: true,
        minUtf8Bytes: GatewayValidators.minSignalSecretBytes,
        i18n: i18n,
      );
      if (err != null) {
        setState(() => _errorText = err);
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
    final normalizedPortal = _portalUrlCtrl.text.trim().isEmpty
        ? ''
        : GatewayValidators.normalizePortalOrigin(_portalUrlCtrl.text);
    final profile = AgentProfile(
      id: id,
      name: _agentNameCtrl.text.trim(),
      nodeId: GatewayValidators.normalizeNodeId(_nodeIdCtrl.text),
      mode: _agentMode,
      target: _agentMode == TunnelMode.target ? _targetCtrl.text.trim() : '',
      dirPath: _agentMode == TunnelMode.dir ? _targetCtrl.text.trim() : '',
      filePath: _agentMode == TunnelMode.file ? _targetCtrl.text.trim() : '',
      signalUrl: _signalUrlCtrl.text.trim(),
      portalUrl: normalizedPortal,
      signalSecret: _agentSignalSecretCtrl.text,
      accessSecret: _allowPublic ? '' : _accessSecretCtrl.text,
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
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _finishSignal({required bool startNow}) async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    final state = context.read<AppState>();
    final portalOrigin = _signalPortalOriginCtrl.text.trim();
    final sandboxOrigin = _signalSandboxOriginCtrl.text.trim();
    final hasOrigins = portalOrigin.isNotEmpty && sandboxOrigin.isNotEmpty;
    state.signalConfig.addr = _signalAddrCtrl.text.trim();
    state.signalConfig.portalOrigin = portalOrigin;
    state.signalConfig.sandboxOrigin = sandboxOrigin;
    state.signalConfig.allowSameSiteSandbox =
        hasOrigins && _sandboxTier == _SandboxTier.tier2SameSite;
    state.signalConfig.signalSecret = _signalSecretCtrl.text;
    state.signalConfig.allowAnonymousAgents = false;
    state.signalConfig.dev = !hasOrigins;
    state.signalConfig.autoStart = _signalAutoStart;
    state.syncSignalConfig(bumpRevision: true);
    state.setOnboardingCompleted(true);
    state.setTabIndex(2);
    if (startNow) {
      unawaited(state.startSignalServer());
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final cs = Theme.of(context).colorScheme;
    final media = MediaQuery.sizeOf(context);
    final dialogWidth = (media.width * 0.86).clamp(520.0, 760.0);
    final maxBodyHeight = (media.height * 0.64).clamp(320.0, 540.0);

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: SizedBox(
        width: dialogWidth,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(i18n, cs),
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
                      WizardCoreMissingBanner(
                        agentReady: _agentCoreReady,
                        signalReady: _signalCoreReady,
                        onOpenSettings: () {
                          final state = context.read<AppState>();
                          state.setOnboardingCompleted(true);
                          state.setTabIndex(5);
                          Navigator.of(context).pop();
                        },
                      ),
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

  Widget _buildHeader(AppI18n i18n, ColorScheme cs) {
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

  Widget _buildChooseStep(AppI18n i18n, ColorScheme cs) {
    final agentCard = WizardRoleChoiceCard(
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
        i18n.pick('内置目标/信令连通探测与自动退避重启', 'Built-in target/signal probe & auto-restart'),
      ],
      onTap: () => setState(() {
        _track = _WizardTrack.agent;
        _step = 0;
        _errorText = null;
      }),
    );

    final signalCard = WizardRoleChoiceCard(
      icon: Icons.dns_rounded,
      accent: cs.tertiary,
      badge: i18n.pick('VPS / 自建运维', 'Self-Host / Ops'),
      title: i18n.pick('自建公网信令服务（Signal）', 'Host Signaling Server (Signal)'),
      description: i18n.pick(
        '在具备公网 IP 与域名的服务器上部署信令节点，按上游双域/同站沙箱规范协调 Agent 与浏览器握手。',
        'Deploy a signaling coordinator on a public server with Portal + Sandbox origin isolation.',
      ),
      bullets: [
        i18n.pick('完整配置 Portal + Sandbox 隔离与强接入密钥', 'Configures Portal + Sandbox isolation & strong secret'),
        i18n.pick('附带与上游 v5.1.0 对齐的 Caddy / Nginx 反代模板', 'Includes upstream v5.1.0 aligned Caddy / Nginx templates'),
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
          style: TextStyle(fontSize: 13.5, height: 1.5, color: cs.onSurfaceVariant),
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
            return Column(children: [agentCard, const SizedBox(height: 12), signalCard]);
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
                _targetProbeResult = null;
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
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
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
              ),
              if (_agentMode == TunnelMode.target) ...[
                const SizedBox(width: 10),
                SizedBox(
                  height: 52,
                  child: FilledButton.tonalIcon(
                    onPressed: _probingTarget ? null : _probeLocalTarget,
                    icon: _probingTarget
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.bolt_rounded, size: 18),
                    label: Text(i18n.pick('测试服务', 'Test')),
                  ),
                ),
              ],
            ],
          ),
          if (_targetProbeResult != null) ...[
            const SizedBox(height: 10),
            WizardProbeStatusBox(
              reachable: _targetProbeResult!.reachable,
              message: _targetProbeResult!.reachable
                  ? i18n.pick(
                      '本地服务响应正常：${_targetProbeResult!.detail}',
                      'Local service reachable: ${_targetProbeResult!.detail}',
                    )
                  : i18n.pick(
                      '本地服务探测失败：${_targetProbeResult!.detail}',
                      'Local service probe failed: ${_targetProbeResult!.detail}',
                    ),
            ),
          ],
          if (_agentMode == TunnelMode.target) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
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
                    helperText: i18n.pick('小写字母/数字/点/横杠，禁 _ 与 sbx-', 'Lowercase a-z, 0-9, ., -'),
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
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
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
                    labelText: i18n.pick('公网信令地址 (-signal)', 'Signaling URL (-signal)'),
                    hintText: 'wss://portal.example.com/ws',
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
            WizardProbeStatusBox(
              reachable: _probeResult!.reachable,
              message: _probeResult!.reachable
                  ? i18n.pick(
                      '信令端点可达：${_probeResult!.detail}',
                      'Endpoint reachable: ${_probeResult!.detail}',
                    )
                  : i18n.pick(
                      '探测失败：${_probeResult!.detail}',
                      'Probe failed: ${_probeResult!.detail}',
                    ),
            ),
          ],
          const SizedBox(height: 14),
          TextField(
            controller: _portalUrlCtrl,
            decoration: InputDecoration(
              labelText: i18n.pick(
                '访客 Portal 源地址（可选，不含路径）',
                'Portal Origin (optional, origin only)',
              ),
              hintText: 'https://portal.example.com',
              helperText: i18n.pick(
                '留空自动从信令地址推导；仅填写 scheme://host[:port]',
                'Leave blank to derive from signaling URL; origin only (no path)',
              ),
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
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!_allowPublic)
                  IconButton(
                    tooltip: i18n.pick('生成随机强密码', 'Generate Random Password'),
                    onPressed: () => setState(() {
                      _accessSecretCtrl.text = generateVisitorPassword();
                      _obscureAccessSecret = false;
                      _errorText = null;
                    }),
                    icon: const Icon(Icons.casino_outlined, size: 19),
                  ),
                IconButton(
                  onPressed: () => setState(
                    () => _obscureAccessSecret = !_obscureAccessSecret,
                  ),
                  icon: Icon(
                    _obscureAccessSecret
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                ),
              ],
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
            i18n.pick(
              '1. 监听地址与 Portal / Sandbox 双源隔离',
              '1. Listen Address & Portal / Sandbox Origins',
            ),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          SegmentedButton<_SandboxTier>(
            segments: [
              ButtonSegment(
                value: _SandboxTier.tier1Wildcard,
                label: Text(i18n.pick('双域泛域 (推荐)', 'Tier 1 Dual-Domain')),
              ),
              ButtonSegment(
                value: _SandboxTier.tier2SameSite,
                label: Text(i18n.pick('单域泛域 (Tier 2)', 'Tier 2 Same-Site')),
              ),
              ButtonSegment(
                value: _SandboxTier.tier2Fixed,
                label: Text(i18n.pick('双域无泛域 (Tier 2)', 'Tier 2 Fixed Host')),
              ),
            ],
            selected: {_sandboxTier},
            onSelectionChanged: (sel) => setState(() {
              _sandboxTier = sel.first;
              _errorText = null;
              if (_signalPortalOriginCtrl.text.trim().isNotEmpty) {
                _suggestSandboxOrigin();
              }
            }),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _signalAddrCtrl,
            decoration: InputDecoration(
              labelText: i18n.pick('监听地址 (-addr)', 'Listen Address (-addr)'),
              hintText: '127.0.0.1:8888',
              helperText: i18n.pick(
                '前置 Caddy / Nginx 反代时保持 127.0.0.1:8888 最安全',
                'Keep 127.0.0.1:8888 when running behind Caddy or Nginx TLS',
              ),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _signalPortalOriginCtrl,
            decoration: InputDecoration(
              labelText: i18n.pick(
                '门户来源 (-portal-origin，单域名)',
                'Portal Origin (-portal-origin, single origin)',
              ),
              hintText: 'https://portal.example.com',
              helperText: i18n.pick(
                '仅支持单个源地址（不可逗号分隔、不可含路径）；与下方沙箱来源必须成对填写',
                'Single origin only (no commas or paths); must be paired with Sandbox origin',
              ),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _signalSandboxOriginCtrl,
            decoration: InputDecoration(
              labelText: i18n.pick(
                '隔离沙箱来源 (-sandbox-origin)',
                'Sandbox Origin (-sandbox-origin)',
              ),
              hintText: switch (_sandboxTier) {
                _SandboxTier.tier1Wildcard => 'https://*.sandbox.example.net',
                _SandboxTier.tier2SameSite => 'https://*.sbx.example.com',
                _SandboxTier.tier2Fixed => 'https://app.example.net',
              },
              helperText: switch (_sandboxTier) {
                _SandboxTier.tier1Wildcard => i18n.pick(
                  '使用另一独立根域的泛域名，实现跨站完全隔离',
                  'Wildcard on a second registrable domain for full cross-site isolation',
                ),
                _SandboxTier.tier2SameSite => i18n.pick(
                  '与门户同主域的泛子域，向导将自动启用 -allow-same-site-sandbox',
                  'Same-site wildcard subdomain; auto-enables -allow-same-site-sandbox',
                ),
                _SandboxTier.tier2Fixed => i18n.pick(
                  '另一独立根域的普通单域名（无需泛域证书）',
                  'Fixed single host on a distinct registrable domain (no wildcard cert needed)',
                ),
              },
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: i18n.pick('根据门户域名填入示例', 'Fill example from Portal'),
                onPressed: () => setState(_suggestSandboxOrigin),
                icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
              ),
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
              '所有连接到此信令的内网 Agent 都需要填写相同的密钥（至少 16 字节），防止公网陌生节点蹭用中转资源。',
              'Every Agent connecting to this server must provide this secret (>= 16 bytes) to prevent unauthorized use.',
            ),
            style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _signalSecretCtrl,
            decoration: InputDecoration(
              labelText: i18n.pick(
                '信令接入密钥 (-signal-secret，至少 16 字节)',
                'Signal Secret (-signal-secret, >= 16 bytes)',
              ),
              border: const OutlineInputBorder(),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: i18n.pick('重新生成', 'Regenerate'),
                    onPressed: () => setState(
                      () => _signalSecretCtrl.text = generateSecureSecret(),
                    ),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                  IconButton(
                    tooltip: i18n.pick('复制密钥', 'Copy secret'),
                    onPressed: () {
                      unawaited(
                        Clipboard.setData(
                          ClipboardData(text: _signalSecretCtrl.text),
                        ),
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

    final snippet = _proxyTemplateTab == 0
        ? ReverseProxyTemplates.buildCaddy(
            portalOrigin: _signalPortalOriginCtrl.text,
            sandboxOrigin: _signalSandboxOriginCtrl.text,
            listenAddr: _signalAddrCtrl.text,
          )
        : ReverseProxyTemplates.buildNginx(
            portalOrigin: _signalPortalOriginCtrl.text,
            sandboxOrigin: _signalSandboxOriginCtrl.text,
            listenAddr: _signalAddrCtrl.text,
            separateCerts: _sandboxTier != _SandboxTier.tier2SameSite,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          i18n.pick(
            '3. HTTPS / WSS 反向代理参考（与上游 v5.1.0 对齐）',
            '3. HTTPS / WSS Reverse Proxy Reference (Upstream v5.1.0 Parity)',
          ),
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          i18n.pick(
            '反代必须同时代理 Portal 与 Sandbox 域名并保留原始 Host（\$http_host / {http.request.hostport}）及 /ws/ WebSocket 升级头：',
            'Your reverse proxy must route both Portal and Sandbox domains, preserve raw Host (\$http_host / {http.request.hostport}), and forward /ws/ upgrades:',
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
                unawaited(Clipboard.setData(ClipboardData(text: snippet)));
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
              fontSize: 12,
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
