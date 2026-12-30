import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../../core/secret_utils.dart';
import '../../core/ui_scale.dart';
import '../../core/validators.dart';
import '../../models/agent_profile.dart';
import '../../services/diagnostic_service.dart';
import '../common/safe_file_picker.dart';
import 'agent_advanced_section.dart';
import 'agent_mode_section.dart';
import 'agent_security_section.dart';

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
    _nameCtrl = TextEditingController(text: p?.name ?? AppI18n().pick('新穿透节点', 'New Tunnel Agent'));
    _nodeIdCtrl = TextEditingController(
      text: p?.nodeId ?? 'node-${DateTime.now().microsecondsSinceEpoch}',
    );
    _mode = p?.mode ?? TunnelMode.target;
    _targetCtrl = TextEditingController(text: p?.target ?? 'http://127.0.0.1:8080');
    _dirPathCtrl = TextEditingController(text: p?.dirPath ?? '');
    _filePathCtrl = TextEditingController(text: p?.filePath ?? '');
    _signalUrlCtrl = TextEditingController(text: p?.signalUrl ?? 'ws://127.0.0.1:8888/ws');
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
    _maxStreamsCtrl = TextEditingController(text: (p?.maxStreams ?? 512).toString());
    _stunServersCtrl = TextEditingController(
      text: p?.stunServers.join(',') ?? AgentProfile.defaultStunServers.join(','),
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
    final res = await _diag.probeLocalTarget(_targetCtrl.text, allowSelfSigned: _insecureTarget);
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
    final uri = await SafeFilePicker.pickDirectory(context: context);
    if (uri != null && mounted) {
      setState(() => _dirPathCtrl.text = uri.toFilePath());
    }
  }

  Future<void> _pickFile() async {
    final result = await SafeFilePicker.pickFiles(context: context);
    if (result.isNotEmpty && result.first.path != null && mounted) {
      setState(() => _filePathCtrl.text = result.first.path!);
    }
  }

  Future<void> _pickIdentityKey() async {
    final result = await SafeFilePicker.pickFiles(context: context);
    if (result.isNotEmpty && result.first.path != null && mounted) {
      setState(() => _identityKeyCtrl.text = result.first.path!);
    }
  }

  Future<void> _pickStateFile() async {
    final result = await SafeFilePicker.pickFiles(context: context);
    if (result.isNotEmpty && result.first.path != null && mounted) {
      setState(() => _stateFileCtrl.text = result.first.path!);
    }
  }

  Future<void> _pickCustomBinary() async {
    final result = await SafeFilePicker.pickFiles(context: context);
    if (result.isNotEmpty && result.first.path != null && mounted) {
      setState(() => _customBinaryCtrl.text = result.first.path!);
    }
  }

  String? _validateExtraFields(AppI18n i18n, bool isHttpsTarget) {
    if (_mode == TunnelMode.target &&
        !isHttpsTarget &&
        (_insecureTarget || _sniCtrl.text.trim().isNotEmpty)) {
      return i18n.pick(
        '-sni 和 -insecure-target 仅适用于 https:// 目标地址',
        '-sni and -insecure-target are only valid for https:// targets.',
      );
    }
    final maxStreamsCount = int.tryParse(_maxStreamsCtrl.text.trim());
    if (maxStreamsCount == null || maxStreamsCount < 1 || maxStreamsCount > 16384) {
      return i18n.pick(
        '最大并发流 (-max-streams) 须为 1～16384',
        'Max streams (-max-streams) must be between 1 and 16384.',
      );
    }
    final stunErr = GatewayValidators.validateStunServers(_stunServersCtrl.text, i18n: i18n);
    if (stunErr != null) return stunErr;

    final turnErr = GatewayValidators.validateTurnUrl(_turnUrlCtrl.text, i18n: i18n);
    if (turnErr != null) return turnErr;
    if (_turnUrlCtrl.text.trim().isNotEmpty) {
      if (_turnUserCtrl.text.trim().isEmpty) {
        return i18n.pick(
          '配置 TURN 时须填写 TURN 用户名',
          'TURN username is required when TURN URL is set.',
        );
      }
      final turnPassErr = GatewayValidators.validateSecretHygiene(
        _turnPassCtrl.text,
        fieldLabelZh: 'TURN 凭证',
        fieldLabelEn: 'TURN password',
        required: true,
        i18n: i18n,
      );
      if (turnPassErr != null) return turnPassErr;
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
      if (check != null) return check;
    }
    if (_accessSecretCtrl.text.trim().isEmpty && !_allowPublic) {
      return i18n.pick(
        '请设置访客密码，或勾选“确认允许公开免密访问”后再保存',
        'Please set a visitor password or confirm public mode before saving.',
      );
    }
    return null;
  }

  void _handleSave(AppI18n i18n, bool isHttpsTarget) {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final extraErr = _validateExtraFields(i18n, isHttpsTarget);
    if (extraErr != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(extraErr)));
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
      allowPublic: _accessSecretCtrl.text.isEmpty && _allowPublic,
      portalUrl: normalizedPortal,
      identityKey: _ephemeralIdentity ? '' : _identityKeyCtrl.text.trim(),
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
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final ro = widget.readOnly;
    final viewportSize = MediaQuery.sizeOf(context);
    final uiScale = UiScaleTheme.of(context);
    final maxDialogWidth = min(viewportSize.width * 0.90, 760.0 * uiScale.clamp(0.90, 1.35));
    final dialogContentWidth = max(280.0, maxDialogWidth - 12);
    final targetScheme = Uri.tryParse(_targetCtrl.text.trim())?.scheme.toLowerCase() ?? '';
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
                  AgentIdentitySection(
                    readOnly: ro,
                    dialogContentWidth: dialogContentWidth,
                    profileId: _id,
                    existingProfiles: widget.existingProfiles,
                    nameCtrl: _nameCtrl,
                    nodeIdCtrl: _nodeIdCtrl,
                    autoStart: _autoStart,
                    autoRestart: _autoRestart,
                    onAutoStartChanged: (v) => setState(() => _autoStart = v),
                    onAutoRestartChanged: (v) => setState(() => _autoRestart = v),
                  ),
                  const SizedBox(height: 12),
                  AgentModeSection(
                    readOnly: ro,
                    dialogContentWidth: dialogContentWidth,
                    mode: _mode,
                    isHttpsTarget: isHttpsTarget,
                    targetCtrl: _targetCtrl,
                    upstreamHostCtrl: _upstreamHostCtrl,
                    proxyCtrl: _proxyCtrl,
                    sniCtrl: _sniCtrl,
                    dirPathCtrl: _dirPathCtrl,
                    filePathCtrl: _filePathCtrl,
                    insecureTarget: _insecureTarget,
                    hideDotfiles: _hideDotfiles,
                    followSymlinks: _followSymlinks,
                    fileInlineActive: _fileInlineActive,
                    probingTarget: _probingTarget,
                    targetProbe: _targetProbe,
                    onModeChanged: (v) => setState(() => _mode = v),
                    onTargetTextChanged: () => setState(() {}),
                    onProbeTarget: () => unawaited(_probeTarget()),
                    onSelectPresetTarget: (url) => setState(() => _targetCtrl.text = url),
                    onInsecureTargetChanged: (v) => setState(() => _insecureTarget = v),
                    onPickDirectory: () => unawaited(_pickDirectory()),
                    onPickFile: () => unawaited(_pickFile()),
                    onHideDotfilesChanged: (v) => setState(() => _hideDotfiles = v),
                    onFollowSymlinksChanged: (v) => setState(() => _followSymlinks = v),
                    onFileInlineActiveChanged: (v) => setState(() => _fileInlineActive = v),
                  ),
                  const SizedBox(height: 16),
                  const Divider(),
                  const SizedBox(height: 8),
                  AgentSecuritySection(
                    readOnly: ro,
                    dialogContentWidth: dialogContentWidth,
                    signalUrlCtrl: _signalUrlCtrl,
                    portalUrlCtrl: _portalUrlCtrl,
                    signalSecretCtrl: _signalSecretCtrl,
                    accessSecretCtrl: _accessSecretCtrl,
                    showSignalSecret: _showSignalSecret,
                    showAccessSecret: _showAccessSecret,
                    allowPublic: _allowPublic,
                    probingSignal: _probingSignal,
                    signalProbe: _signalProbe,
                    onProbeSignal: () => unawaited(_probeSignal()),
                    onCopyField: (v, label) => unawaited(_copyField(v, label)),
                    onToggleShowSignalSecret: () =>
                        setState(() => _showSignalSecret = !_showSignalSecret),
                    onToggleShowAccessSecret: () =>
                        setState(() => _showAccessSecret = !_showAccessSecret),
                    onAccessSecretChanged: () => setState(() {}),
                    onGenerateVisitorPassword: () => setState(() {
                      _accessSecretCtrl.text = generateVisitorPassword();
                      _allowPublic = false;
                      _showAccessSecret = true;
                    }),
                    onAllowPublicChanged: (v) => setState(() => _allowPublic = v),
                  ),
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
                    onAllowInsecureSignalChanged: (v) => setState(() => _allowInsecureSignal = v),
                    onForceRekeyChanged: (v) => setState(() => _forceRekey = v),
                    onEphemeralIdentityChanged: (v) => setState(() => _ephemeralIdentity = v),
                    onPickIdentityKey: () => unawaited(_pickIdentityKey()),
                    onPickStateFile: () => unawaited(_pickStateFile()),
                    onCrossOriginIsolatedChanged: (v) => setState(() => _crossOriginIsolated = v),
                    onIceMdnsChanged: (v) => setState(() => _iceMdns = v),
                    onToggleShowTurnPass: () => setState(() => _showTurnPass = !_showTurnPass),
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
            onPressed: () => _handleSave(i18n, isHttpsTarget),
            icon: const Icon(Icons.check),
            label: Text(i18n.t('common_save')),
          ),
      ],
    );
  }
}
