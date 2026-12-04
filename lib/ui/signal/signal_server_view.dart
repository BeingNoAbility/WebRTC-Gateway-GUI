import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../core/ui_scale.dart';
import '../../models/runtime_state.dart';
import '../../models/signal_profile.dart';
import '../../services/desktop_service.dart';
import '../../state/app_state.dart';
import '../logs/live_log_dialog.dart';

class SignalServerView extends StatefulWidget {
  const SignalServerView({super.key});

  @override
  State<SignalServerView> createState() => _SignalServerViewState();
}

class _SignalServerViewState extends State<SignalServerView> {
  final _formKey = GlobalKey<FormState>();

  late TextEditingController _addrCtrl;
  late TextEditingController _staticCtrl;
  late TextEditingController _metricsCtrl;
  late bool _tlsAuto;
  late bool _autoStart;
  late TextEditingController _tlsCertCtrl;
  late TextEditingController _tlsKeyCtrl;
  late TextEditingController _sandboxOriginCtrl;
  late TextEditingController _portalOriginCtrl;
  late TextEditingController _nodeSecretsFileCtrl;
  late TextEditingController _boundKeysFileCtrl;
  late bool _dev;
  late bool _allowSameSiteSandbox;
  late bool _allowAllOrigins;
  late bool _allowAnonymousAgents;
  bool? _allowForceRekey;
  late TextEditingController _signalSecretCtrl;
  late TextEditingController _trustedProxiesCtrl;
  late TextEditingController _clientIpHeaderCtrl;
  late TextEditingController _maxIpConnsCtrl;
  late TextEditingController _maxIpMsgsCtrl;

  bool _showSignalSecret = false;
  bool _isProbingHealth = false;
  String? _healthResult;

  final ScrollController _signalLogScrollCtrl = ScrollController();
  bool _signalLogsAutoScroll = true;
  int _lastSignalLogVersion = -1;
  int _syncedConfigRevision = -1;

  void _applyConfigToControllers(SignalServerConfig cfg) {
    _addrCtrl.text = cfg.addr;
    _staticCtrl.text = cfg.staticDir;
    _metricsCtrl.text = cfg.metricsAddr;
    _tlsAuto = cfg.tlsAuto;
    _autoStart = cfg.autoStart;
    _tlsCertCtrl.text = cfg.tlsCert;
    _tlsKeyCtrl.text = cfg.tlsKey;
    _sandboxOriginCtrl.text = cfg.sandboxOrigin;
    _portalOriginCtrl.text = cfg.portalOrigin;
    _nodeSecretsFileCtrl.text = cfg.nodeSecretsFile;
    _boundKeysFileCtrl.text = cfg.boundKeysFile;
    _dev = cfg.dev;
    _allowSameSiteSandbox = cfg.allowSameSiteSandbox;
    _allowAllOrigins = cfg.allowAllOrigins;
    _allowAnonymousAgents = cfg.allowAnonymousAgents;
    _allowForceRekey = cfg.allowForceRekey;
    _signalSecretCtrl.text = cfg.signalSecret;
    _trustedProxiesCtrl.text = cfg.trustedProxies;
    _clientIpHeaderCtrl.text = cfg.clientIpHeader;
    _maxIpConnsCtrl.text = cfg.maxIpConns.toString();
    _maxIpMsgsCtrl.text = cfg.maxIpMsgs.toString();
  }

  @override
  void initState() {
    super.initState();
    final appState = context.read<AppState>();
    _syncedConfigRevision = appState.signalConfigRevision;
    final cfg = appState.signalConfig;
    _addrCtrl = TextEditingController(text: cfg.addr);
    _staticCtrl = TextEditingController(text: cfg.staticDir);
    _metricsCtrl = TextEditingController(text: cfg.metricsAddr);
    _tlsAuto = cfg.tlsAuto;
    _autoStart = cfg.autoStart;
    _tlsCertCtrl = TextEditingController(text: cfg.tlsCert);
    _tlsKeyCtrl = TextEditingController(text: cfg.tlsKey);
    _sandboxOriginCtrl = TextEditingController(text: cfg.sandboxOrigin);
    _portalOriginCtrl = TextEditingController(text: cfg.portalOrigin);
    _nodeSecretsFileCtrl = TextEditingController(text: cfg.nodeSecretsFile);
    _boundKeysFileCtrl = TextEditingController(text: cfg.boundKeysFile);
    _dev = cfg.dev;
    _allowSameSiteSandbox = cfg.allowSameSiteSandbox;
    _allowAllOrigins = cfg.allowAllOrigins;
    _allowAnonymousAgents = cfg.allowAnonymousAgents;
    _allowForceRekey = cfg.allowForceRekey;
    _signalSecretCtrl = TextEditingController(text: cfg.signalSecret);
    _trustedProxiesCtrl = TextEditingController(text: cfg.trustedProxies);
    _clientIpHeaderCtrl = TextEditingController(text: cfg.clientIpHeader);
    _maxIpConnsCtrl = TextEditingController(text: cfg.maxIpConns.toString());
    _maxIpMsgsCtrl = TextEditingController(text: cfg.maxIpMsgs.toString());
  }

  @override
  void dispose() {
    _addrCtrl.dispose();
    _staticCtrl.dispose();
    _metricsCtrl.dispose();
    _tlsCertCtrl.dispose();
    _tlsKeyCtrl.dispose();
    _sandboxOriginCtrl.dispose();
    _portalOriginCtrl.dispose();
    _nodeSecretsFileCtrl.dispose();
    _boundKeysFileCtrl.dispose();
    _signalSecretCtrl.dispose();
    _trustedProxiesCtrl.dispose();
    _clientIpHeaderCtrl.dispose();
    _maxIpConnsCtrl.dispose();
    _maxIpMsgsCtrl.dispose();
    _signalLogScrollCtrl.dispose();
    super.dispose();
  }

  String _generateSecret([int length = 20]) {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789';
    final rand = Random.secure();
    return List<String>.generate(
      length,
      (_) => chars[rand.nextInt(chars.length)],
    ).join();
  }

  void _syncConfig(AppState state) {
    state.signalConfig.addr = _addrCtrl.text.trim();
    state.signalConfig.staticDir = _staticCtrl.text.trim();
    state.signalConfig.metricsAddr = _metricsCtrl.text.trim();
    state.signalConfig.tlsAuto = _tlsAuto;
    state.signalConfig.autoStart = _autoStart;
    state.signalConfig.tlsCert = _tlsCertCtrl.text.trim();
    state.signalConfig.tlsKey = _tlsKeyCtrl.text.trim();
    state.signalConfig.sandboxOrigin = _sandboxOriginCtrl.text.trim();
    state.signalConfig.portalOrigin = _portalOriginCtrl.text.trim();
    state.signalConfig.nodeSecretsFile = _nodeSecretsFileCtrl.text.trim();
    state.signalConfig.boundKeysFile = _boundKeysFileCtrl.text.trim();
    state.signalConfig.dev = _dev;
    state.signalConfig.allowSameSiteSandbox = _allowSameSiteSandbox;
    state.signalConfig.allowAllOrigins = _allowAllOrigins;
    state.signalConfig.allowAnonymousAgents = _allowAnonymousAgents;
    state.signalConfig.allowForceRekey = _allowForceRekey;
    state.signalConfig.signalSecret = _signalSecretCtrl.text.trim();
    state.signalConfig.trustedProxies = _trustedProxiesCtrl.text.trim();
    state.signalConfig.clientIpHeader = _clientIpHeaderCtrl.text.trim();
    state.signalConfig.maxIpConns =
        (int.tryParse(_maxIpConnsCtrl.text.trim()) ?? 64).clamp(1, 10000);
    state.signalConfig.maxIpMsgs =
        (int.tryParse(_maxIpMsgsCtrl.text.trim()) ?? 120).clamp(1, 100000);
    state.syncSignalConfig();
  }

  Future<void> _pickStaticDir() async {
    final uri = await FilePicker.pickDirectory();
    if (uri != null && mounted) {
      setState(() => _staticCtrl.text = uri.toFilePath());
    }
  }

  Future<void> _pickCert() async {
    final res = await FilePicker.pickFiles();
    if (res.isNotEmpty && res.first.path != null && mounted) {
      setState(() => _tlsCertCtrl.text = res.first.path!);
    }
  }

  Future<void> _pickKey() async {
    final res = await FilePicker.pickFiles();
    if (res.isNotEmpty && res.first.path != null && mounted) {
      setState(() => _tlsKeyCtrl.text = res.first.path!);
    }
  }

  Future<void> _pickNodeSecretsFile(AppState state) async {
    final res = await FilePicker.pickFiles();
    if (res.isNotEmpty && res.first.path != null && mounted) {
      setState(() => _nodeSecretsFileCtrl.text = res.first.path!);
      _syncConfig(state);
    }
  }

  Future<void> _pickBoundKeysFile(AppState state) async {
    final res = await FilePicker.pickFiles();
    if (res.isNotEmpty && res.first.path != null && mounted) {
      setState(() => _boundKeysFileCtrl.text = res.first.path!);
      _syncConfig(state);
    }
  }

  Future<void> _runHealthCheck(AppState state) async {
    final i18n = AppI18n();
    setState(() {
      _isProbingHealth = true;
      _healthResult = null;
    });

    final healthy = await state.probeSignalHealth();

    if (mounted) {
      setState(() {
        _isProbingHealth = false;
        _healthResult = healthy
            ? i18n.pick(
                '健康检查通过 (HTTP 200 OK /healthz)',
                'Health check OK (200 /healthz)',
              )
            : i18n.pick('探针未响应或服务未就绪', 'Probe failed or service not ready');
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_healthResult!),
          backgroundColor: healthy ? Colors.green : Colors.orange,
        ),
      );
    }
  }

  Future<void> _exportConfig(AppState state) async {
    final i18n = AppI18n();
    _syncConfig(state);
    final yamlStr = state.signalConfig.toYamlString();
    final bytes = Uint8List.fromList(utf8.encode(yamlStr));
    final uri = await FilePicker.saveFile(
      dialogTitle: i18n.pick(
        '导出 server.yaml（不含密码）',
        'Export server.yaml without passwords',
      ),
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

  Future<void> _importConfig(AppState state) async {
    final i18n = AppI18n();
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['yaml', 'yml', 'json'],
    );
    if (result.isEmpty || result.first.path == null) return;

    try {
      final summary = await state.importConfigFile(result.first.path!);
      if (!mounted) return;
      final cfg = state.signalConfig;
      setState(() {
        _addrCtrl.text = cfg.addr;
        _staticCtrl.text = cfg.staticDir;
        _metricsCtrl.text = cfg.metricsAddr;
        _tlsAuto = cfg.tlsAuto;
        _autoStart = cfg.autoStart;
        _tlsCertCtrl.text = cfg.tlsCert;
        _tlsKeyCtrl.text = cfg.tlsKey;
        _sandboxOriginCtrl.text = cfg.sandboxOrigin;
        _portalOriginCtrl.text = cfg.portalOrigin;
        _nodeSecretsFileCtrl.text = cfg.nodeSecretsFile;
        _boundKeysFileCtrl.text = cfg.boundKeysFile;
        _dev = cfg.dev;
        _allowSameSiteSandbox = cfg.allowSameSiteSandbox;
        _allowAllOrigins = cfg.allowAllOrigins;
        _allowAnonymousAgents = cfg.allowAnonymousAgents;
        _allowForceRekey = cfg.allowForceRekey;
        _signalSecretCtrl.text = cfg.signalSecret;
        _trustedProxiesCtrl.text = cfg.trustedProxies;
        _clientIpHeaderCtrl.text = cfg.clientIpHeader;
        _maxIpConnsCtrl.text = cfg.maxIpConns.toString();
        _maxIpMsgsCtrl.text = cfg.maxIpMsgs.toString();
      });
      if (mounted) {
        final signalUpdated = summary['signal'] as bool? ?? false;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              signalUpdated
                  ? i18n.pick(
                      '已成功导入并加载 server.yaml 信令配置',
                      'Signal config imported',
                    )
                  : i18n.pick('未在文件中检测到信令配置', 'No signal config found in file'),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.redAccent,
            content: Text(i18n.pick('导入失败: $e', 'Import failed: $e')),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    if (_syncedConfigRevision != state.signalConfigRevision) {
      _syncedConfigRevision = state.signalConfigRevision;
      _applyConfigToControllers(state.signalConfig);
    }
    final i18n = AppI18n();
    final isRunning = state.isSignalRunning();
    final runtime = state.signalState;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    var statusColor = isRunning ? Colors.green : muted;
    var statusText = isRunning
        ? '${i18n.t("agent_status_running")} (Running)'
        : '${i18n.t("agent_status_stopped")} (Stopped)';
    if (runtime.status == ProcessStatus.starting) {
      statusColor = Colors.orange;
      statusText = i18n.t('agent_status_starting');
    } else if (runtime.status == ProcessStatus.stopping) {
      statusColor = Colors.orangeAccent;
      statusText = i18n.t('agent_status_stopping');
    } else if (runtime.status == ProcessStatus.error) {
      statusColor = Colors.redAccent;
      statusText = i18n.t('agent_status_error');
    }

    final activeConfig = state.supervisor.activeSignalConfig;
    final webUrl = (activeConfig ?? state.signalConfig).portalWebUrl;
    final canStop = isRunning || runtime.status == ProcessStatus.starting;
    final busy = canStop || runtime.status == ProcessStatus.stopping;
    final missingCredentials =
        !_allowAnonymousAgents &&
        _signalSecretCtrl.text.trim().isEmpty &&
        _nodeSecretsFileCtrl.text.trim().isEmpty;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final titleBlock = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    i18n.t('signal_server_title'),
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    i18n.t('signal_server_desc'),
                    style: TextStyle(color: muted, fontSize: 12.5),
                  ),
                ],
              );
              final actionsBlock = Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => unawaited(_exportConfig(state)),
                    icon: const Icon(Icons.save_alt_rounded, size: 16),
                    label: Text(i18n.pick('导出配置', 'Export')),
                  ),
                  OutlinedButton.icon(
                    onPressed: busy
                        ? null
                        : () => unawaited(_importConfig(state)),
                    icon: const Icon(Icons.file_open_rounded, size: 16),
                    label: Text(i18n.pick('导入配置', 'Import')),
                  ),
                  if (isRunning)
                    OutlinedButton.icon(
                      onPressed: () => unawaited(_runHealthCheck(state)),
                      icon: _isProbingHealth
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(
                              Icons.health_and_safety_outlined,
                              size: 18,
                            ),
                      label: Text(i18n.t('signal_health_btn')),
                    ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: canStop
                          ? Colors.redAccent
                          : const Color(0xFF6366F1),
                    ),
                    onPressed: runtime.status == ProcessStatus.stopping
                        ? null
                        : () {
                            if (canStop) {
                              unawaited(state.stopSignalServer());
                            } else {
                              if (_formKey.currentState?.validate() ?? true) {
                                _syncConfig(state);
                                unawaited(state.startSignalServer());
                              }
                            }
                          },
                    icon: Icon(
                      canStop ? Icons.stop_rounded : Icons.play_arrow_rounded,
                    ),
                    label: Text(
                      canStop
                          ? i18n.t('signal_stop_btn')
                          : i18n.t('signal_start_btn'),
                    ),
                  ),
                ],
              );
              if (constraints.maxWidth >= 760) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(child: titleBlock),
                    const SizedBox(width: 16),
                    actionsBlock,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  titleBlock,
                  const SizedBox(height: 12),
                  actionsBlock,
                ],
              );
            },
          ),
          const SizedBox(height: 20),

          // 1. Status Banner Card
          Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: statusColor.withValues(alpha: 0.4),
                width: 1.5,
              ),
            ),
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(20.0),
              child: Row(
                children: [
                  Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: statusColor,
                      boxShadow: isRunning
                          ? [
                              BoxShadow(
                                color: Colors.green.withValues(alpha: 0.5),
                                blurRadius: 10,
                                spreadRadius: 3,
                              ),
                            ]
                          : null,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              statusText,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 18,
                                color: statusColor,
                              ),
                            ),
                            const SizedBox(width: 12),
                            if (isRunning && runtime.pid != null)
                              Chip(
                                visualDensity: VisualDensity.compact,
                                label: Text(
                                  'PID: ${runtime.pid} | ${(activeConfig ?? state.signalConfig).addr}',
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        if (isRunning) ...[
                          Row(
                            children: [
                              Text(
                                '${i18n.pick("Web 控制台入口:", "Portal URL:")} ',
                                style: TextStyle(color: muted, fontSize: 13),
                              ),
                              SelectableText(
                                webUrl,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Colors.blueAccent,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ] else ...[
                          Text(
                            runtime.lastError ??
                                i18n.pick(
                                  '信令服务负责管理集群内节点发现与 WebRTC ICE/SDP 撮合，并内置免客户端 Web Portal。',
                                  'Coordinates WebRTC SDP/ICE signaling and hosts the built-in zero-client Web Portal.',
                                ),
                            style: TextStyle(
                              color: runtime.lastError != null
                                  ? Colors.redAccent
                                  : muted,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (isRunning) ...[
                    OutlinedButton.icon(
                      onPressed: () {
                        LiveLogDialog.show(
                          context,
                          title: i18n.t('logs_signal_node'),
                          profileId: '__signal__',
                          isSignal: true,
                        );
                      },
                      icon: const Icon(Icons.receipt_long_rounded),
                      label: Text(i18n.pick('查看日志', 'Logs')),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () =>
                          unawaited(DesktopService.openExternalUrl(webUrl)),
                      icon: const Icon(Icons.open_in_browser_rounded),
                      label: Text(i18n.t('signal_open_portal')),
                    ),
                  ],
                ],
              ),
            ),
          ),

          if (missingCredentials || _allowAnonymousAgents) ...[
            const SizedBox(height: 12),
            Text(
              missingCredentials
                  ? i18n.pick(
                      '启动前请设置至少 16 字节的集群密钥，或指定节点密钥文件。',
                      'Set a cluster secret of at least 16 bytes or a node secrets file before starting.',
                    )
                  : i18n.pick(
                      '匿名准入允许无需集群密钥的节点注册。仅适用于隔离测试。',
                      'Anonymous admission lets agents register without a cluster secret. Use only in isolated testing.',
                    ),
              style: TextStyle(color: Colors.amber.shade800),
            ),
          ],
          const SizedBox(height: 20),
          // 2. CLI Options Configuration
          Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.tune_rounded,
                          color: Color(0xFF6366F1),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          i18n.pick(
                            '信令服务参数配置',
                            'Signal Server Options',
                          ),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        i18n.pick(
                          '随软件启动自动拉起本地信令服务',
                          'Auto-start local signal server on launch',
                        ),
                      ),
                      value: _autoStart,
                      onChanged: isRunning
                          ? null
                          : (v) {
                              setState(() => _autoStart = v ?? false);
                              _syncConfig(state);
                            },
                    ),
                    const SizedBox(height: 12),

                    // Section A
                    Text(
                      i18n.pick(
                        '基础服务与安全配置',
                        'A. Server & Network',
                      ),
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 8),
                    AdaptiveFieldRow(
                      children: [
                        TextFormField(
                          controller: _addrCtrl,
                          enabled: !busy,
                          decoration: InputDecoration(
                            labelText: i18n.pick(
                              'HTTP/WS 监听地址 (-addr)',
                              'Listen Address (-addr)',
                            ),
                            hintText: ':8888 或 0.0.0.0:8888',
                            border: const OutlineInputBorder(),
                            prefixIcon: const Icon(
                              Icons.settings_input_component_rounded,
                            ),
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? i18n.pick('监听地址不能为空', 'Required')
                              : null,
                          onChanged: (_) => _syncConfig(state),
                        ),
                        TextFormField(
                          controller: _metricsCtrl,
                          enabled: !busy,
                          decoration: InputDecoration(
                            labelText: i18n.pick(
                              'Prometheus 指标地址 (-metrics-addr)',
                              'Metrics Addr (-metrics-addr)',
                            ),
                            hintText: '127.0.0.1:9090',
                            border: const OutlineInputBorder(),
                            prefixIcon: const Icon(Icons.analytics_outlined),
                          ),
                          onChanged: (_) => _syncConfig(state),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _signalSecretCtrl,
                      enabled: !busy,
                      obscureText: !_showSignalSecret,
                      onChanged: (_) {
                        setState(() {});
                        _syncConfig(state);
                      },
                      decoration: InputDecoration(
                        labelText: i18n.pick(
                          '集群准入预共享密钥 (-signal-secret)',
                          'Cluster Pre-Shared Secret (-signal-secret)',
                        ),
                        helperText: i18n.pick(
                          '连接的 Agent 必须匹配此密钥才允许注册节点',
                          'Agents must match this secret to register',
                        ),
                        border: const OutlineInputBorder(),
                        prefixIcon: const Icon(Icons.key_rounded),
                        suffixIcon: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (!isRunning)
                              IconButton(
                                tooltip: i18n.pick(
                                  '生成随机集群密钥',
                                  'Generate Random Secret',
                                ),
                                icon: const Icon(
                                  Icons.casino_outlined,
                                  size: 19,
                                ),
                                onPressed: () {
                                  setState(() {
                                    _signalSecretCtrl.text = _generateSecret();
                                    _showSignalSecret = true;
                                  });
                                  _syncConfig(state);
                                },
                              ),
                            IconButton(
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

                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _staticCtrl,
                            enabled: !busy,
                            decoration: InputDecoration(
                              labelText: i18n.pick(
                                '外部 Web 静态目录 (-static)',
                                'Static Portal Dir (-static)',
                              ),
                              hintText: i18n.pick(
                                '留空使用内置嵌入式 Web 门户控制台',
                                'Empty uses built-in Web Portal',
                              ),
                              border: const OutlineInputBorder(),
                              prefixIcon: const Icon(
                                Icons.folder_copy_outlined,
                              ),
                            ),
                            onChanged: (_) => _syncConfig(state),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: busy
                              ? null
                              : () => unawaited(_pickStaticDir()),
                          child: Text(i18n.t('common_browse')),
                        ),
                      ],
                    ),

                    const SizedBox(height: 16),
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
                          leading: const Icon(
                            Icons.tune_rounded,
                            size: 18,
                            color: Color(0xFF6366F1),
                          ),
                          title: Text(
                            i18n.pick(
                              '高级配置（TLS 证书、鉴权、反代与限流）',
                              'Advanced Options (TLS, Auth, Proxy & Rate Limits)',
                            ),
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13.5,
                            ),
                          ),
                          children: [
                    // Section B
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                      i18n.pick(
                        'TLS / HTTPS 证书',
                        'TLS & HTTPS',
                      ),
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    ),
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        i18n.pick(
                          '内存自签 ECDSA 证书开启 (-tls-auto)',
                          'Auto In-Memory Self-Signed TLS (-tls-auto)',
                        ),
                      ),
                      subtitle: Text(
                        i18n.pick(
                          '自动生成覆盖 localhost 与局域网 IP 的证书以激活浏览器 Service Worker 安全上下文',
                          'Generates self-signed HTTPS certificate for localhost and LAN IPs',
                        ),
                      ),
                      value: _tlsAuto,
                      onChanged: isRunning
                          ? null
                          : (v) {
                              setState(() => _tlsAuto = v ?? true);
                              _syncConfig(state);
                            },
                    ),
                    if (!_tlsAuto) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _tlsCertCtrl,
                              enabled: !busy,
                              decoration: InputDecoration(
                                labelText: i18n.pick(
                                  'TLS 证书 PEM 路径 (-tls-cert)',
                                  'TLS Cert PEM (-tls-cert)',
                                ),
                                hintText: r'C:\certs\fullchain.pem',
                                border: const OutlineInputBorder(),
                              ),
                              onChanged: (_) {
                                setState(() {});
                                _syncConfig(state);
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: busy
                                ? null
                                : () => unawaited(_pickCert()),
                            child: Text(i18n.t('common_browse')),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _tlsKeyCtrl,
                              enabled: !busy,
                              decoration: InputDecoration(
                                labelText: i18n.pick(
                                  'TLS 私钥 PEM 路径 (-tls-key)',
                                  'TLS Key PEM (-tls-key)',
                                ),
                                hintText: r'C:\certs\privkey.pem',
                                border: const OutlineInputBorder(),
                              ),
                              onChanged: (_) {
                                setState(() {});
                                _syncConfig(state);
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: busy
                                ? null
                                : () => unawaited(_pickKey()),
                            child: Text(i18n.t('common_browse')),
                          ),
                        ],
                      ),
                    ],

                    const SizedBox(height: 16),
                    const Divider(),
                    const SizedBox(height: 8),

                    // Section C
                    Text(
                      i18n.pick(
                        '安全鉴权、反代与限流',
                        'C. Security & Origins',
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
                            controller: _nodeSecretsFileCtrl,
                            enabled: !busy,
                            decoration: InputDecoration(
                              labelText: i18n.pick(
                                '节点独立密钥文件 (-node-secrets-file)',
                                'Node secrets file (-node-secrets-file)',
                              ),
                              hintText: i18n.pick(
                                'YAML/JSON 格式的 node_id -> secret 映射文件',
                                'YAML/JSON map of node_id -> per-node secret',
                              ),
                              border: const OutlineInputBorder(),
                            ),
                            onChanged: (_) {
                              setState(() {});
                              _syncConfig(state);
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: busy
                              ? null
                              : () => unawaited(_pickNodeSecretsFile(state)),
                          child: Text(i18n.t('common_browse')),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _boundKeysFileCtrl,
                            enabled: !busy,
                            decoration: InputDecoration(
                              labelText: i18n.pick(
                                '节点公钥绑定持久化文件 (-bound-keys-file)',
                                'Bound Ed25519 keys file (-bound-keys-file)',
                              ),
                              hintText: i18n.pick(
                                '留空默认保存在 GUI 数据目录 bound-keys.json',
                                'Empty defaults to bound-keys.json in GUI data dir',
                              ),
                              border: const OutlineInputBorder(),
                            ),
                            onChanged: (_) => _syncConfig(state),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: busy
                              ? null
                              : () => unawaited(_pickBoundKeysFile(state)),
                          child: Text(i18n.t('common_browse')),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        i18n.pick(
                          '允许节点强制轮换公钥策略 (-allow-force-rekey)',
                          'Node Key Rotation Policy (-allow-force-rekey)',
                        ),
                      ),
                      subtitle: Text(
                        i18n.pick(
                          '自动模式下仅在启用 -node-secrets-file 且未设共享密钥时允许轮换',
                          'Auto enables rotation only with node_secrets_file and no shared secret',
                        ),
                      ),
                      trailing: DropdownButton<bool?>(
                        value: _allowForceRekey,
                        underline: const SizedBox(),
                        items: [
                          DropdownMenuItem<bool?>(
                            value: null,
                            child: Text(i18n.pick('自动 (Auto)', 'Auto')),
                          ),
                          DropdownMenuItem<bool?>(
                            value: true,
                            child: Text(i18n.pick('允许 (true)', 'Allow (true)')),
                          ),
                          DropdownMenuItem<bool?>(
                            value: false,
                            child: Text(i18n.pick('禁止 (false)', 'Deny (false)')),
                          ),
                        ],
                        onChanged: busy
                            ? null
                            : (value) {
                                setState(() => _allowForceRekey = value);
                                _syncConfig(state);
                              },
                      ),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        i18n.pick(
                          '允许匿名节点注册 (-allow-anonymous-agents)',
                          'Allow anonymous agent registration (-allow-anonymous-agents)',
                        ),
                      ),
                      value: _allowAnonymousAgents,
                      onChanged: busy
                          ? null
                          : (value) {
                              setState(
                                () => _allowAnonymousAgents = value ?? false,
                              );
                              _syncConfig(state);
                            },
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        i18n.pick(
                          '本机开发模式 (-dev)',
                          'Loopback development mode (-dev)',
                        ),
                      ),
                      subtitle: Text(
                        i18n.pick(
                          '使用 localhost 和 *.localhost，仅监听回环地址。',
                          'Uses localhost and *.localhost on a loopback listener.',
                        ),
                      ),
                      value: _dev,
                      onChanged:
                          busy ||
                              _portalOriginCtrl.text.isNotEmpty ||
                              _sandboxOriginCtrl.text.isNotEmpty
                          ? null
                          : (value) {
                              setState(() => _dev = value ?? false);
                              _syncConfig(state);
                            },
                    ),
                    AdaptiveFieldRow(
                      children: [
                        TextFormField(
                          controller: _portalOriginCtrl,
                          enabled: !busy && !_dev,
                          decoration: InputDecoration(
                            labelText: i18n.pick(
                              '访客门户来源 (-portal-origin)',
                              'Portal origin (-portal-origin)',
                            ),
                            hintText: 'https://portal.example.com',
                            border: const OutlineInputBorder(),
                          ),
                          onChanged: (_) {
                            setState(() {});
                            _syncConfig(state);
                          },
                        ),
                        TextFormField(
                          controller: _sandboxOriginCtrl,
                          enabled: !busy && !_dev,
                          decoration: InputDecoration(
                            labelText: i18n.pick(
                              '隔离页面来源 (-sandbox-origin)',
                              'Sandbox origin (-sandbox-origin)',
                            ),
                            hintText: 'https://*.sandbox.example.net',
                            border: const OutlineInputBorder(),
                          ),
                          onChanged: (_) {
                            setState(() {});
                            _syncConfig(state);
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        i18n.pick(
                          '允许同站通配符沙箱 (-allow-same-site-sandbox)',
                          'Allow same-site wildcard sandbox (-allow-same-site-sandbox)',
                        ),
                      ),
                      subtitle: Text(
                        i18n.pick(
                          '单域名 Tier 2 模式（如 portal.example.com + *.sbx.example.com），启用 Origin-Agent-Cluster 隔离',
                          'Single-domain Tier 2 mode with Origin-Agent-Cluster isolation',
                        ),
                      ),
                      value: _allowSameSiteSandbox,
                      onChanged: busy || _dev
                          ? null
                          : (value) {
                              setState(
                                () => _allowSameSiteSandbox = value ?? false,
                              );
                              _syncConfig(state);
                            },
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        i18n.pick(
                          '允许所有 WebSocket Origin (-allow-all-origins)',
                          'Allow all WebSocket Origins (-allow-all-origins)',
                        ),
                      ),
                      subtitle: Text(
                        i18n.pick(
                          '仅限开发/测试环境使用，生产环境切勿开启',
                          'Dev/testing only; do not enable in production',
                        ),
                      ),
                      value: _allowAllOrigins,
                      onChanged: busy
                          ? null
                          : (value) {
                              setState(
                                () => _allowAllOrigins = value ?? false,
                              );
                              _syncConfig(state);
                            },
                    ),
                    const SizedBox(height: 12),
                    AdaptiveFieldRow(
                      children: [
                        TextFormField(
                          controller: _maxIpConnsCtrl,
                          enabled: !busy,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: i18n.pick(
                              '单 IP 最大并发连接 (-max-ip-conns)',
                              'Max connections per IP (-max-ip-conns)',
                            ),
                            border: const OutlineInputBorder(),
                          ),
                          validator: (value) {
                            final count = int.tryParse(value?.trim() ?? '');
                            return count == null || count < 1 || count > 10000
                                ? i18n.pick('请输入 1～10000', 'Enter 1–10000')
                                : null;
                          },
                          onChanged: (_) => _syncConfig(state),
                        ),
                        TextFormField(
                          controller: _maxIpMsgsCtrl,
                          enabled: !busy,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: i18n.pick(
                              '单 IP 每 10 秒最大信令消息 (-max-ip-msgs)',
                              'Max msgs / 10s per IP (-max-ip-msgs)',
                            ),
                            border: const OutlineInputBorder(),
                          ),
                          validator: (value) {
                            final count = int.tryParse(value?.trim() ?? '');
                            return count == null || count < 1 || count > 100000
                                ? i18n.pick('请输入 1～100000', 'Enter 1–100000')
                                : null;
                          },
                          onChanged: (_) => _syncConfig(state),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    AdaptiveFieldRow(
                      children: [
                        TextFormField(
                          controller: _trustedProxiesCtrl,
                          enabled: !busy,
                          decoration: InputDecoration(
                            labelText: i18n.pick(
                              '受信任的反代 CIDR 网段 (-trusted-proxies)',
                              'Trusted Proxies (-trusted-proxies)',
                            ),
                            hintText: '127.0.0.0/8,::1/128',
                            helperText: i18n.pick(
                              '用于提取真实客户端 IP，直接暴露公网时填 none',
                              'CIDRs trusted for forwarded IPs, or "none"',
                            ),
                            border: const OutlineInputBorder(),
                          ),
                          onChanged: (_) => _syncConfig(state),
                        ),
                        TextFormField(
                          controller: _clientIpHeaderCtrl,
                          enabled: !busy,
                          decoration: InputDecoration(
                            labelText: i18n.pick(
                              '客户端真实 IP 请求头 (-client-ip-header)',
                              'Client IP Header (-client-ip-header)',
                            ),
                            hintText: 'CF-Connecting-IP / X-Real-IP',
                            helperText: i18n.pick(
                              '反代/CDN 透传的单值 IP 请求头，留空默认使用 X-Forwarded-For',
                              'Single-value proxy/CDN header (e.g. CF-Connecting-IP, Fastly-Client-IP)',
                            ),
                            border: const OutlineInputBorder(),
                          ),
                          onChanged: (_) => _syncConfig(state),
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
          const SizedBox(height: 24),

          // 3. Embedded Live Signal Logs
          Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(20.0),
              child: AnimatedBuilder(
                animation: state.logNotifier,
                builder: (context, _) {
                  final logs = runtime.recentLogs;
                  if (_signalLogsAutoScroll &&
                      runtime.logVersion != _lastSignalLogVersion) {
                    _lastSignalLogVersion = runtime.logVersion;
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted &&
                          _signalLogsAutoScroll &&
                          _signalLogScrollCtrl.hasClients) {
                        _signalLogScrollCtrl.jumpTo(
                          _signalLogScrollCtrl.position.maxScrollExtent,
                        );
                      }
                    });
                  }

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.receipt_long_rounded,
                            color: Color(0xFF6366F1),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            i18n.pick(
                              '信令服务实时日志',
                              'Signal Live Logs',
                            ),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            tooltip: _signalLogsAutoScroll
                                ? i18n.t('logs_pause_scroll')
                                : i18n.t('logs_resume_scroll'),
                            icon: Icon(
                              _signalLogsAutoScroll
                                  ? Icons.pause_circle_outline_rounded
                                  : Icons.play_circle_outline_rounded,
                              color: _signalLogsAutoScroll
                                  ? null
                                  : Colors.orangeAccent,
                            ),
                            onPressed: () => setState(
                              () => _signalLogsAutoScroll =
                                  !_signalLogsAutoScroll,
                            ),
                          ),
                          IconButton(
                            tooltip: i18n.pick('复制信令日志', 'Copy Signal Logs'),
                            icon: const Icon(Icons.copy_all_rounded),
                            onPressed: () {
                              unawaited(
                                Clipboard.setData(
                                  ClipboardData(text: logs.join('\n')),
                                ),
                              );
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    i18n.pick(
                                      '已复制信令日志到剪贴板',
                                      'Copied to clipboard',
                                    ),
                                  ),
                                  duration: const Duration(seconds: 1),
                                ),
                              );
                            },
                          ),
                          IconButton(
                            tooltip: i18n.pick('弹窗查看日志', 'Pop out Log Dialog'),
                            icon: const Icon(Icons.open_in_new_rounded),
                            onPressed: () {
                              LiveLogDialog.show(
                                context,
                                title: i18n.t('logs_signal_node'),
                                profileId: '__signal__',
                                isSignal: true,
                              );
                            },
                          ),
                          IconButton(
                            tooltip: i18n.pick('清空信令日志', 'Clear Signal Logs'),
                            icon: const Icon(Icons.delete_sweep_outlined),
                            onPressed: () => state.clearLogs('__signal__'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Container(
                        height: 220,
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: logs.isEmpty
                            ? Center(
                                child: Text(
                                  i18n.pick(
                                    '信令服务启动后，此处将实时流式输出调度日志...',
                                    'Logs will stream here once Signal Server starts...',
                                  ),
                                  style: const TextStyle(
                                    color: Colors.grey,
                                    fontFamily: 'Consolas',
                                    fontFamilyFallback: [
                                      'Courier New',
                                      'monospace',
                                    ],
                                    fontSize: 12,
                                  ),
                                ),
                              )
                            : RepaintBoundary(
                                child: ListView.builder(
                                  controller: _signalLogScrollCtrl,
                                  itemCount: logs.length,
                                  itemBuilder: (ctx, idx) {
                                    final line = logs[idx];
                                    return InkWell(
                                      borderRadius: BorderRadius.circular(6),
                                      onTap: () {
                                        unawaited(
                                          Clipboard.setData(
                                            ClipboardData(text: line),
                                          ),
                                        );
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  i18n.pick(
                                                    '已复制该行日志',
                                                    'Copied log line',
                                                  ),
                                                ),
                                                duration: const Duration(
                                                  seconds: 1,
                                                ),
                                              ),
                                            );
                                      },
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 1.5,
                                        ),
                                        child: Text(
                                          line,
                                          style: const TextStyle(
                                            fontFamily: 'Consolas',
                                            fontFamilyFallback: [
                                              'Cascadia Mono',
                                              'Courier New',
                                              'monospace',
                                            ],
                                            fontSize: 12,
                                            color: Color(0xFFE2E8F0),
                                            height: 1.35,
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
