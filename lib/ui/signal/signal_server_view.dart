import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../core/secret_utils.dart';
import '../../core/ui_scale.dart';
import '../../core/validators.dart';
import '../../models/runtime_state.dart';
import '../../models/signal_profile.dart';
import '../../services/desktop_service.dart';
import '../../state/app_state.dart';
import '../logs/live_log_dialog.dart';
import 'signal_advanced_section.dart';
import 'signal_log_panel.dart';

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
  late String _logLevel;
  late String _logFormat;

  bool _showSignalSecret = false;
  bool _isProbingHealth = false;
  String? _healthResult;

  Timer? _syncDebounce;
  bool _hasUnsavedChanges = false;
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
    _logLevel = GatewayValidators.normalizeLogLevel(cfg.logLevel);
    _logFormat = GatewayValidators.normalizeLogFormat(cfg.logFormat);
    _hasUnsavedChanges = false;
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
    _logLevel = GatewayValidators.normalizeLogLevel(cfg.logLevel);
    _logFormat = GatewayValidators.normalizeLogFormat(cfg.logFormat);
  }

  @override
  void dispose() {
    _syncDebounce?.cancel();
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
    super.dispose();
  }

  void _scheduleSyncConfig(AppState state) {
    _hasUnsavedChanges = true;
    _syncDebounce?.cancel();
    _syncDebounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) _syncConfigNow(state);
    });
  }

  void _syncConfigNow(AppState state) {
    _syncDebounce?.cancel();
    _hasUnsavedChanges = false;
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
    state.signalConfig.signalSecret = _signalSecretCtrl.text;
    state.signalConfig.trustedProxies = _trustedProxiesCtrl.text.trim();
    state.signalConfig.clientIpHeader = _clientIpHeaderCtrl.text.trim();
    state.signalConfig.maxIpConns =
        (int.tryParse(_maxIpConnsCtrl.text.trim()) ?? 64).clamp(1, 10000);
    state.signalConfig.maxIpMsgs =
        (int.tryParse(_maxIpMsgsCtrl.text.trim()) ?? 120).clamp(1, 100000);
    state.signalConfig.logLevel = _logLevel;
    state.signalConfig.logFormat = _logFormat;
    state.syncSignalConfig();
  }

  Future<void> _pickStaticDir(AppState state) async {
    final uri = await FilePicker.pickDirectory();
    if (uri != null && mounted) {
      setState(() => _staticCtrl.text = uri.toFilePath());
      _syncConfigNow(state);
    }
  }

  Future<void> _pickCert(AppState state) async {
    final res = await FilePicker.pickFiles();
    if (res.isNotEmpty && res.first.path != null && mounted) {
      setState(() => _tlsCertCtrl.text = res.first.path!);
      _syncConfigNow(state);
    }
  }

  Future<void> _pickKey(AppState state) async {
    final res = await FilePicker.pickFiles();
    if (res.isNotEmpty && res.first.path != null && mounted) {
      setState(() => _tlsKeyCtrl.text = res.first.path!);
      _syncConfigNow(state);
    }
  }

  Future<void> _pickNodeSecretsFile(AppState state) async {
    final res = await FilePicker.pickFiles();
    if (res.isNotEmpty && res.first.path != null && mounted) {
      setState(() => _nodeSecretsFileCtrl.text = res.first.path!);
      _syncConfigNow(state);
    }
  }

  Future<void> _pickBoundKeysFile(AppState state) async {
    final res = await FilePicker.pickFiles();
    if (res.isNotEmpty && res.first.path != null && mounted) {
      setState(() => _boundKeysFileCtrl.text = res.first.path!);
      _syncConfigNow(state);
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
    _syncConfigNow(state);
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
      _syncedConfigRevision = state.signalConfigRevision;
      setState(() => _applyConfigToControllers(state.signalConfig));
      final signalUpdated = summary['signal'] as bool? ?? false;
      final ignoredReadyFile = summary['ignored_ready_file'] == true;
      final readySuffix = ignoredReadyFile
          ? i18n.pick('（已忽略外部 ready_file）', ' (external ready_file ignored)')
          : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            signalUpdated
                ? '${i18n.pick('已成功导入并加载 server.yaml 信令配置', 'Signal config imported')}$readySuffix'
                : i18n.pick('未在文件中检测到信令配置', 'No signal config found in file'),
          ),
        ),
      );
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
      _syncDebounce?.cancel();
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
    final anonymousSecretConflict =
        _allowAnonymousAgents &&
        (_signalSecretCtrl.text.isNotEmpty ||
            _nodeSecretsFileCtrl.text.trim().isNotEmpty);
    final sameSiteSandboxConflict =
        !_dev &&
        _allowSameSiteSandbox &&
        !RegExp(
          r'^https?://\*\.',
          caseSensitive: false,
        ).hasMatch(_sandboxOriginCtrl.text.trim());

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
                            } else if (_formKey.currentState?.validate() ?? true) {
                              if (anonymousSecretConflict) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      i18n.pick(
                                        '-allow-anonymous-agents 不能与集群密钥或节点密钥文件同时配置',
                                        '-allow-anonymous-agents cannot be combined with signal secret or node secrets file.',
                                      ),
                                    ),
                                  ),
                                );
                                return;
                              }
                              if (sameSiteSandboxConflict) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      i18n.pick(
                                        '-allow-same-site-sandbox 需搭配通配符 -sandbox-origin',
                                        '-allow-same-site-sandbox requires a wildcard -sandbox-origin.',
                                      ),
                                    ),
                                  ),
                                );
                                return;
                              }
                              for (final err in [
                                if (!_tlsAuto)
                                  GatewayValidators.validateFilePathNotDir(
                                    _tlsCertCtrl.text,
                                    fieldLabelZh: 'TLS 证书路径',
                                    fieldLabelEn: 'TLS cert path',
                                    i18n: i18n,
                                  ),
                                if (!_tlsAuto)
                                  GatewayValidators.validateFilePathNotDir(
                                    _tlsKeyCtrl.text,
                                    fieldLabelZh: 'TLS 私钥路径',
                                    fieldLabelEn: 'TLS key path',
                                    i18n: i18n,
                                  ),
                                GatewayValidators.validateFilePathNotDir(
                                  _nodeSecretsFileCtrl.text,
                                  fieldLabelZh: '节点密钥文件路径',
                                  fieldLabelEn: 'Node secrets file',
                                  i18n: i18n,
                                ),
                                GatewayValidators.validateFilePathNotDir(
                                  _boundKeysFileCtrl.text,
                                  fieldLabelZh: '节点公钥绑定文件路径',
                                  fieldLabelEn: 'Bound keys file',
                                  i18n: i18n,
                                ),
                              ]) {
                                if (err != null) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(err)),
                                  );
                                  return;
                                }
                              }
                              _syncConfigNow(state);
                              unawaited(state.startSignalServer());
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
                children: [titleBlock, const SizedBox(height: 12), actionsBlock],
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
                        Wrap(
                          spacing: 12,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              statusText,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 18,
                                color: statusColor,
                              ),
                            ),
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
                        if (isRunning)
                          Wrap(
                            spacing: 6,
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
                          )
                        else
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

          if (anonymousSecretConflict ||
              sameSiteSandboxConflict ||
              missingCredentials ||
              _allowAnonymousAgents) ...[
            const SizedBox(height: 12),
            Text(
              anonymousSecretConflict
                  ? i18n.pick(
                      '配置冲突：启用匿名节点注册 (-allow-anonymous-agents) 时不能同时设置集群密钥或节点密钥文件。',
                      'Conflict: -allow-anonymous-agents cannot be combined with a cluster secret or node secrets file.',
                    )
                  : sameSiteSandboxConflict
                  ? i18n.pick(
                      '配置冲突：-allow-same-site-sandbox 需搭配通配符 -sandbox-origin（如 https://*.sbx.example.com）。',
                      'Conflict: -allow-same-site-sandbox requires a wildcard -sandbox-origin.',
                    )
                  : missingCredentials
                  ? i18n.pick(
                      '启动前请设置至少 16 字节的集群密钥，或指定节点密钥文件。',
                      'Set a cluster secret of at least 16 bytes or a node secrets file before starting.',
                    )
                  : i18n.pick(
                      '匿名准入允许无需集群密钥的节点注册。仅适用于隔离测试。',
                      'Anonymous admission lets agents register without a cluster secret. Use only in isolated testing.',
                    ),
              style: TextStyle(
                color: (anonymousSecretConflict || sameSiteSandboxConflict)
                    ? Theme.of(context).colorScheme.error
                    : Colors.amber.shade800,
              ),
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
                          i18n.pick('信令服务参数配置', 'Signal Server Options'),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const Spacer(),
                        if (_hasUnsavedChanges)
                          Text(
                            i18n.pick('自动保存中...', 'Saving...'),
                            style: TextStyle(fontSize: 11.5, color: muted),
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
                      onChanged: busy
                          ? null
                          : (v) {
                              setState(() => _autoStart = v ?? false);
                              _syncConfigNow(state);
                            },
                    ),
                    const SizedBox(height: 12),
                    Text(
                      i18n.pick('基础服务与安全配置', 'Server & Network'),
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
                            hintText: i18n.pick(
                              '127.0.0.1:8888 或 0.0.0.0:8888',
                              '127.0.0.1:8888 or 0.0.0.0:8888',
                            ),
                            border: const OutlineInputBorder(),
                            prefixIcon: const Icon(
                              Icons.settings_input_component_rounded,
                            ),
                          ),
                          validator: (v) {
                            final parsed = GatewayValidators.parseListenAddr(
                              v ?? '',
                            );
                            if (parsed == null || parsed.port == 0) {
                              return i18n.pick(
                                '须为有效固定端口（如 127.0.0.1:8888）',
                                'Enter a valid host:port (e.g. 127.0.0.1:8888)',
                              );
                            }
                            if (_metricsCtrl.text.trim().isNotEmpty &&
                                GatewayValidators.listenAddrsConflict(
                                  v ?? '',
                                  _metricsCtrl.text,
                                )) {
                              return i18n.pick(
                                '监听地址与指标端口冲突',
                                'Listen address conflicts with metrics address',
                              );
                            }
                            return null;
                          },
                          onChanged: (_) => _scheduleSyncConfig(state),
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
                          validator: (v) {
                            final raw = (v ?? '').trim();
                            if (raw.isEmpty) return null;
                            if (GatewayValidators.parseListenAddr(raw) == null) {
                              return i18n.pick(
                                '须为本机地址，如 127.0.0.1:9090',
                                'Expected loopback address, e.g. 127.0.0.1:9090',
                              );
                            }
                            if (GatewayValidators.listenAddrsConflict(
                              _addrCtrl.text,
                              raw,
                            )) {
                              return i18n.pick(
                                '与信令监听地址端口冲突',
                                'Conflicts with signal listen port',
                              );
                            }
                            return null;
                          },
                          onChanged: (_) => _scheduleSyncConfig(state),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _signalSecretCtrl,
                      enabled: !busy,
                      obscureText: !_showSignalSecret,
                      validator: (v) {
                        if (_allowAnonymousAgents && (v ?? '').isNotEmpty) {
                          return i18n.pick(
                            '启用匿名节点注册时不能同时配置集群密钥',
                            'Cannot be combined with -allow-anonymous-agents',
                          );
                        }
                        return GatewayValidators.validateSecretHygiene(
                          v,
                          fieldLabelZh: '集群密钥',
                          fieldLabelEn: 'Cluster secret',
                          minUtf8Bytes: (v ?? '').isNotEmpty
                              ? GatewayValidators.minSignalSecretBytes
                              : 0,
                          i18n: i18n,
                        );
                      },
                      onChanged: (_) {
                        setState(() {});
                        _scheduleSyncConfig(state);
                      },
                      decoration: InputDecoration(
                        labelText: i18n.pick(
                          '集群准入预共享密钥 (-signal-secret)',
                          'Cluster Pre-Shared Secret (-signal-secret)',
                        ),
                        helperText: i18n.pick(
                          '至少 16 字节（无首尾空白）；连接的 Agent 必须匹配此密钥才允许注册',
                          'At least 16 bytes (no outer whitespace); Agents must match to register',
                        ),
                        border: const OutlineInputBorder(),
                        prefixIcon: const Icon(Icons.key_rounded),
                        suffixIcon: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (!busy)
                              IconButton(
                                tooltip: i18n.pick(
                                  '生成随机集群密钥',
                                  'Generate Random Secret',
                                ),
                                icon: const Icon(Icons.casino_outlined, size: 19),
                                onPressed: () {
                                  setState(() {
                                    _signalSecretCtrl.text =
                                        generateSecureSecret();
                                    _showSignalSecret = true;
                                  });
                                  _syncConfigNow(state);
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
                            onChanged: (_) => _scheduleSyncConfig(state),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: busy
                              ? null
                              : () => unawaited(_pickStaticDir(state)),
                          child: Text(i18n.t('common_browse')),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    SignalAdvancedSection(
                      busy: busy,
                      tlsAuto: _tlsAuto,
                      tlsCertCtrl: _tlsCertCtrl,
                      tlsKeyCtrl: _tlsKeyCtrl,
                      nodeSecretsFileCtrl: _nodeSecretsFileCtrl,
                      boundKeysFileCtrl: _boundKeysFileCtrl,
                      allowForceRekey: _allowForceRekey,
                      allowAnonymousAgents: _allowAnonymousAgents,
                      dev: _dev,
                      portalOriginCtrl: _portalOriginCtrl,
                      sandboxOriginCtrl: _sandboxOriginCtrl,
                      allowSameSiteSandbox: _allowSameSiteSandbox,
                      allowAllOrigins: _allowAllOrigins,
                      maxIpConnsCtrl: _maxIpConnsCtrl,
                      maxIpMsgsCtrl: _maxIpMsgsCtrl,
                      trustedProxiesCtrl: _trustedProxiesCtrl,
                      clientIpHeaderCtrl: _clientIpHeaderCtrl,
                      logLevel: _logLevel,
                      logFormat: _logFormat,
                      onTlsAutoChanged: (v) {
                        setState(() => _tlsAuto = v);
                        _syncConfigNow(state);
                      },
                      onPickCert: () => unawaited(_pickCert(state)),
                      onPickKey: () => unawaited(_pickKey(state)),
                      onPickNodeSecretsFile: () =>
                          unawaited(_pickNodeSecretsFile(state)),
                      onPickBoundKeysFile: () =>
                          unawaited(_pickBoundKeysFile(state)),
                      onAllowForceRekeyChanged: (v) {
                        setState(() => _allowForceRekey = v);
                        _syncConfigNow(state);
                      },
                      onAllowAnonymousAgentsChanged: (v) {
                        setState(() => _allowAnonymousAgents = v);
                        _syncConfigNow(state);
                      },
                      onDevChanged: (v) {
                        setState(() => _dev = v);
                        _syncConfigNow(state);
                      },
                      onAllowSameSiteSandboxChanged: (v) {
                        setState(() => _allowSameSiteSandbox = v);
                        _syncConfigNow(state);
                      },
                      onAllowAllOriginsChanged: (v) {
                        setState(() => _allowAllOrigins = v);
                        _syncConfigNow(state);
                      },
                      onLogLevelChanged: (v) {
                        setState(() => _logLevel = v);
                        _syncConfigNow(state);
                      },
                      onLogFormatChanged: (v) {
                        setState(() => _logFormat = v);
                        _syncConfigNow(state);
                      },
                      onTextFieldChanged: () {
                        setState(() {});
                        _scheduleSyncConfig(state);
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 24),

          // 3. Embedded Live Signal Logs
          SignalLogPanel(state: state, runtime: runtime),
        ],
      ),
    );
  }
}
