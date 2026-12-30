import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../core/secret_utils.dart';
import '../../core/validators.dart';
import '../../models/runtime_state.dart';
import '../../models/signal_profile.dart';
import '../../state/app_state.dart';
import '../common/config_transfer_dialogs.dart';
import '../common/safe_file_picker.dart';
import 'signal_advanced_section.dart';
import 'signal_basic_options_section.dart';
import 'signal_log_panel.dart';
import 'signal_status_banner.dart';

class SignalServerView extends StatefulWidget {
  const SignalServerView({super.key});

  @override
  State<SignalServerView> createState() => _SignalServerViewState();
}

class _SignalServerViewState extends State<SignalServerView> {
  final _formKey = GlobalKey<FormState>();
  final _advancedController = ExpansibleController();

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
    _advancedController.dispose();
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
    state.signalConfig.maxIpConns = (int.tryParse(_maxIpConnsCtrl.text.trim()) ?? 64).clamp(
      1,
      10000,
    );
    state.signalConfig.maxIpMsgs = (int.tryParse(_maxIpMsgsCtrl.text.trim()) ?? 120).clamp(
      1,
      100000,
    );
    state.signalConfig.logLevel = _logLevel;
    state.signalConfig.logFormat = _logFormat;
    state.syncSignalConfig();
  }

  Future<void> _pickStaticDir(AppState state) async {
    final uri = await SafeFilePicker.pickDirectory(context: context);
    if (uri != null && mounted) {
      setState(() => _staticCtrl.text = uri.toFilePath());
      _syncConfigNow(state);
    }
  }

  Future<void> _pickCert(AppState state) async {
    final res = await SafeFilePicker.pickFiles(context: context);
    if (res.isNotEmpty && res.first.path != null && mounted) {
      setState(() => _tlsCertCtrl.text = res.first.path!);
      _syncConfigNow(state);
    }
  }

  Future<void> _pickKey(AppState state) async {
    final res = await SafeFilePicker.pickFiles(context: context);
    if (res.isNotEmpty && res.first.path != null && mounted) {
      setState(() => _tlsKeyCtrl.text = res.first.path!);
      _syncConfigNow(state);
    }
  }

  Future<void> _pickNodeSecretsFile(AppState state) async {
    final res = await SafeFilePicker.pickFiles(context: context);
    if (res.isNotEmpty && res.first.path != null && mounted) {
      setState(() => _nodeSecretsFileCtrl.text = res.first.path!);
      _syncConfigNow(state);
    }
  }

  Future<void> _pickBoundKeysFile(AppState state) async {
    final res = await SafeFilePicker.pickFiles(context: context);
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
            ? i18n.pick('健康检查通过 (HTTP 200 OK /healthz)', 'Health check OK (200 /healthz)')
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

  bool _validateBeforeAction({
    required bool anonymousSecretConflict,
    required bool sameSiteSandboxConflict,
  }) {
    final i18n = AppI18n();
    void revealAdvancedValidation() {
      if (!_advancedController.isExpanded) {
        _advancedController.expand();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _formKey.currentState?.validate();
        });
      }
    }

    if (!(_formKey.currentState?.validate() ?? true)) {
      revealAdvancedValidation();
      return false;
    }

    final portalText = _portalOriginCtrl.text.trim();
    final sandboxText = _sandboxOriginCtrl.text.trim();
    final conns = int.tryParse(_maxIpConnsCtrl.text.trim());
    final msgs = int.tryParse(_maxIpMsgsCtrl.text.trim());

    final String? advancedError = [
      if (anonymousSecretConflict)
        i18n.pick(
          '-allow-anonymous-agents 不能与集群密钥或节点密钥文件同时配置',
          '-allow-anonymous-agents cannot be combined with signal secret or node secrets file.',
        ),
      if (sameSiteSandboxConflict)
        i18n.pick(
          '-allow-same-site-sandbox 需搭配通配符 -sandbox-origin',
          '-allow-same-site-sandbox requires a wildcard -sandbox-origin.',
        ),
      if (!_dev && portalText.isNotEmpty != sandboxText.isNotEmpty)
        i18n.pick(
          '-portal-origin 与 -sandbox-origin 必须成对配置',
          '-portal-origin and -sandbox-origin must be configured as a pair.',
        ),
      if (!_dev)
        GatewayValidators.validateSignalOrigin(portalText, allowWildcard: false, i18n: i18n),
      if (!_dev)
        GatewayValidators.validateSignalOrigin(sandboxText, allowWildcard: true, i18n: i18n),
      if (conns == null || conns < 1 || conns > 10000)
        i18n.pick(
          '单 IP 最大并发连接 (-max-ip-conns) 需在 1～10000 之间',
          '-max-ip-conns must be between 1 and 10000.',
        ),
      if (msgs == null || msgs < 1 || msgs > 100000)
        i18n.pick(
          '单 IP 每 10 秒最大消息 (-max-ip-msgs) 需在 1～100000 之间',
          '-max-ip-msgs must be between 1 and 100000.',
        ),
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
    ].whereType<String>().firstOrNull;

    if (advancedError != null) {
      revealAdvancedValidation();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(advancedError)));
      return false;
    }
    return true;
  }

  Future<void> _exportConfig(
    AppState state, {
    required bool anonymousSecretConflict,
    required bool sameSiteSandboxConflict,
  }) async {
    if (!_validateBeforeAction(
      anonymousSecretConflict: anonymousSecretConflict,
      sameSiteSandboxConflict: sameSiteSandboxConflict,
    )) {
      return;
    }
    _syncConfigNow(state);
    await showConfigExportDialog(context, state: state, kind: ConfigExportKind.signalYaml);
  }

  Future<void> _importConfig(AppState state) async {
    await importConfigWithDialog(
      context,
      state,
      onImported: () {
        if (!mounted || _syncedConfigRevision == state.signalConfigRevision) {
          return;
        }
        _syncedConfigRevision = state.signalConfigRevision;
        setState(() => _applyConfigToControllers(state.signalConfig));
      },
    );
  }

  void _handleStartOrStop(
    AppState state, {
    required bool canStop,
    required bool anonymousSecretConflict,
    required bool sameSiteSandboxConflict,
  }) {
    if (canStop) {
      unawaited(state.stopSignalServer());
      return;
    }
    if (!_validateBeforeAction(
      anonymousSecretConflict: anonymousSecretConflict,
      sameSiteSandboxConflict: sameSiteSandboxConflict,
    )) {
      return;
    }
    _syncConfigNow(state);
    unawaited(state.startSignalServer());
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
    final effectiveConfig = activeConfig ?? state.signalConfig;
    final canStop = isRunning || runtime.status == ProcessStatus.starting;
    final busy = canStop || runtime.status == ProcessStatus.stopping;
    final missingCredentials =
        !_allowAnonymousAgents &&
        _signalSecretCtrl.text.trim().isEmpty &&
        _nodeSecretsFileCtrl.text.trim().isEmpty;
    final anonymousSecretConflict =
        _allowAnonymousAgents &&
        (_signalSecretCtrl.text.isNotEmpty || _nodeSecretsFileCtrl.text.trim().isNotEmpty);
    final sameSiteSandboxConflict =
        !_dev &&
        _allowSameSiteSandbox &&
        !RegExp(r'^https?://\*\.', caseSensitive: false).hasMatch(_sandboxOriginCtrl.text.trim());

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SignalHeaderBar(
            isRunning: isRunning,
            canStop: canStop,
            busy: busy,
            isStopping: runtime.status == ProcessStatus.stopping,
            isProbingHealth: _isProbingHealth,
            onExport: () => unawaited(
              _exportConfig(
                state,
                anonymousSecretConflict: anonymousSecretConflict,
                sameSiteSandboxConflict: sameSiteSandboxConflict,
              ),
            ),
            onImport: () => unawaited(_importConfig(state)),
            onHealthCheck: () => unawaited(_runHealthCheck(state)),
            onToggleStartStop: () => _handleStartOrStop(
              state,
              canStop: canStop,
              anonymousSecretConflict: anonymousSecretConflict,
              sameSiteSandboxConflict: sameSiteSandboxConflict,
            ),
          ),
          const SizedBox(height: 20),
          SignalStatusBannerCard(
            isRunning: isRunning,
            runtime: runtime,
            statusColor: statusColor,
            statusText: statusText,
            activeAddr: effectiveConfig.addr,
            webUrl: effectiveConfig.portalWebUrl,
          ),
          if (anonymousSecretConflict ||
              sameSiteSandboxConflict ||
              missingCredentials ||
              _allowAnonymousAgents)
            SignalConflictBanner(
              anonymousSecretConflict: anonymousSecretConflict,
              sameSiteSandboxConflict: sameSiteSandboxConflict,
              missingCredentials: missingCredentials,
            ),
          const SizedBox(height: 20),

          // 2. CLI Options Configuration
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SignalBasicOptionsSection(
                      busy: busy,
                      hasUnsavedChanges: _hasUnsavedChanges,
                      autoStart: _autoStart,
                      allowAnonymousAgents: _allowAnonymousAgents,
                      showSignalSecret: _showSignalSecret,
                      addrCtrl: _addrCtrl,
                      metricsCtrl: _metricsCtrl,
                      signalSecretCtrl: _signalSecretCtrl,
                      staticCtrl: _staticCtrl,
                      onAutoStartChanged: (v) {
                        setState(() => _autoStart = v);
                        _syncConfigNow(state);
                      },
                      onScheduleSync: () => _scheduleSyncConfig(state),
                      onSignalSecretChanged: () {
                        setState(() {});
                        _scheduleSyncConfig(state);
                      },
                      onGenerateSecret: () {
                        setState(() {
                          _signalSecretCtrl.text = generateSecureSecret();
                          _showSignalSecret = true;
                        });
                        _syncConfigNow(state);
                      },
                      onToggleShowSecret: () =>
                          setState(() => _showSignalSecret = !_showSignalSecret),
                      onPickStaticDir: () => unawaited(_pickStaticDir(state)),
                    ),
                    const SizedBox(height: 16),
                    SignalAdvancedSection(
                      controller: _advancedController,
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
                      onPickNodeSecretsFile: () => unawaited(_pickNodeSecretsFile(state)),
                      onPickBoundKeysFile: () => unawaited(_pickBoundKeysFile(state)),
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
