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
import 'agent_edit_validator.dart';
import 'agent_mode_section.dart';
import 'agent_security_section.dart';

class AgentEditDialog extends StatefulWidget {
  final AgentProfile? initialProfile;
  final List<AgentProfile> existingProfiles;
  final void Function(AgentProfile) onSave;
  final bool readOnly;
  final DiagnosticService? diagnosticService;

  const AgentEditDialog({
    super.key,
    this.initialProfile,
    this.existingProfiles = const [],
    required this.onSave,
    this.readOnly = false,
    this.diagnosticService,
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
        barrierDismissible: false,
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
  final _advancedSectionKey = GlobalKey();
  final _advancedController = ExpansibleController();
  final ScrollController _scrollCtrl = ScrollController();
  late final DiagnosticService _diag = widget.diagnosticService ?? DiagnosticService();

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
  String? _saveError;
  bool _discardDialogOpen = false;
  late final String _initialSnapshot;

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
    _initialSnapshot = _formSnapshot();
  }

  List<TextEditingController> get _allControllers => [
    _nameCtrl,
    _nodeIdCtrl,
    _targetCtrl,
    _dirPathCtrl,
    _filePathCtrl,
    _signalUrlCtrl,
    _signalSecretCtrl,
    _accessSecretCtrl,
    _portalUrlCtrl,
    _identityKeyCtrl,
    _stateFileCtrl,
    _maxStreamsCtrl,
    _stunServersCtrl,
    _turnUrlCtrl,
    _turnUserCtrl,
    _turnPassCtrl,
    _proxyCtrl,
    _sniCtrl,
    _upstreamHostCtrl,
    _customBinaryCtrl,
  ];

  String _formSnapshot() => [
    for (final ctrl in _allControllers) ctrl.text,
    _mode.name,
    '$_allowPublic,$_autoStart,$_autoRestart,$_ephemeralIdentity,$_forceRekey',
    '$_hideDotfiles,$_fileInlineActive,$_followSymlinks,$_iceMdns,$_crossOriginIsolated',
    '$_allowInsecureSignal,$_insecureTarget,$_logLevel,$_logFormat',
  ].join('\u0000');

  bool get _hasUnsavedChanges => !widget.readOnly && _formSnapshot() != _initialSnapshot;

  bool get _isBusy => _probingTarget || _probingSignal;

  @override
  void dispose() {
    _advancedController.dispose();
    for (final ctrl in _allControllers) {
      ctrl.dispose();
    }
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

  Future<void> _handleEscapeRequest() async {
    if (_isBusy || _discardDialogOpen) return;
    if (widget.readOnly || !_hasUnsavedChanges) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    _discardDialogOpen = true;
    try {
      final discard = await confirmDiscardAgentEdits(context);
      if (discard && mounted) Navigator.of(context).pop();
    } finally {
      _discardDialogOpen = false;
    }
  }

  Future<void> _pickFileTo(
    TextEditingController ctrl,
    String titleZh,
    String titleEn, {
    bool clearTargetProbe = false,
  }) async {
    final result = await SafeFilePicker.pickFiles(
      context: context,
      dialogTitle: AppI18n().pick(titleZh, titleEn),
    );
    if (result.isNotEmpty && result.first.path != null && mounted) {
      setState(() {
        ctrl.text = result.first.path!;
        if (clearTargetProbe) _targetProbe = null;
        _saveError = null;
      });
    }
  }

  Future<void> _pickDirectory() async {
    final uri = await SafeFilePicker.pickDirectory(
      context: context,
      dialogTitle: AppI18n().pick('选择静态托管目录', 'Select Static Directory'),
    );
    if (uri != null && mounted) {
      setState(() {
        _dirPathCtrl.text = uri.toFilePath();
        _targetProbe = null;
        _saveError = null;
      });
    }
  }

  void _handleSave(AppI18n i18n, bool isHttpsTarget) {
    final formValid = _formKey.currentState?.validate() ?? false;
    final advancedFormError = sectionHasFormError(_advancedSectionKey);
    final extraErr = validateAgentEditExtraFields(
      i18n: i18n,
      mode: _mode,
      isHttpsTarget: isHttpsTarget,
      insecureTarget: _insecureTarget,
      sni: _sniCtrl.text,
      accessSecret: _accessSecretCtrl.text,
      allowPublic: _allowPublic,
      ephemeralIdentity: _ephemeralIdentity,
      identityKey: _identityKeyCtrl.text,
      stateFile: _stateFileCtrl.text,
      maxStreamsText: _maxStreamsCtrl.text,
      stunServersText: _stunServersCtrl.text,
      turnUrl: _turnUrlCtrl.text,
      turnUser: _turnUserCtrl.text,
      turnPass: _turnPassCtrl.text,
    );

    if (!formValid || extraErr != null) {
      final hitAdvanced = advancedFormError || (extraErr?.isAdvanced ?? false);
      if (hitAdvanced && !_advancedController.isExpanded) {
        _advancedController.expand();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _formKey.currentState?.validate();
        });
      }
      setState(
        () => _saveError = resolveAgentSaveBannerMessage(
          i18n: i18n,
          formValid: formValid,
          hitAdvanced: hitAdvanced,
          extraErr: extraErr,
        ),
      );
      return;
    }

    if (_saveError != null) {
      setState(() => _saveError = null);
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

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () => unawaited(_handleEscapeRequest()),
      },
      child: Focus(
        autofocus: true,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
          contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
          actionsPadding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
          title: AgentEditDialogTitle(readOnly: ro, isNew: widget.initialProfile == null),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: maxDialogWidth,
              maxHeight: viewportSize.height * 0.82,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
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
                              onModeChanged: (v) => setState(() {
                                if (v == TunnelMode.file && _mode != TunnelMode.file) {
                                  _hideDotfiles = true;
                                  _followSymlinks = false;
                                }
                                _mode = v;
                                _targetProbe = null;
                                _saveError = null;
                              }),
                              onTargetTextChanged: () => setState(() {
                                _targetProbe = null;
                                _saveError = null;
                              }),
                              onProbeTarget: () => unawaited(_probeTarget()),
                              onSelectPresetTarget: (url) => setState(() {
                                _targetCtrl.text = url;
                                _targetProbe = null;
                                _saveError = null;
                              }),
                              onInsecureTargetChanged: (v) => setState(() {
                                _insecureTarget = v;
                                _saveError = null;
                              }),
                              onPickDirectory: () => unawaited(_pickDirectory()),
                              onPickFile: () => unawaited(
                                _pickFileTo(
                                  _filePathCtrl,
                                  '选择要分享的单文件',
                                  'Select Single File to Share',
                                  clearTargetProbe: true,
                                ),
                              ),
                              onHideDotfilesChanged: (v) => setState(() => _hideDotfiles = v),
                              onFollowSymlinksChanged: (v) => setState(() => _followSymlinks = v),
                              onFileInlineActiveChanged: (v) =>
                                  setState(() => _fileInlineActive = v),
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
                              onSignalUrlChanged: () => setState(() {
                                _signalProbe = null;
                                _saveError = null;
                              }),
                              onProbeSignal: () => unawaited(_probeSignal()),
                              onCopyField: (v, label) => unawaited(_copyField(v, label)),
                              onToggleShowSignalSecret: () =>
                                  setState(() => _showSignalSecret = !_showSignalSecret),
                              onToggleShowAccessSecret: () =>
                                  setState(() => _showAccessSecret = !_showAccessSecret),
                              onAccessSecretChanged: () => setState(() => _saveError = null),
                              onGenerateVisitorPassword: () => setState(() {
                                _accessSecretCtrl.text = generateVisitorPassword();
                                _allowPublic = false;
                                _showAccessSecret = true;
                                _saveError = null;
                              }),
                              onAllowPublicChanged: (v) => setState(() {
                                _allowPublic = v;
                                _saveError = null;
                              }),
                            ),
                            const SizedBox(height: 14),
                            AgentAdvancedSection(
                              key: _advancedSectionKey,
                              controller: _advancedController,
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
                              onPickIdentityKey: () => unawaited(
                                _pickFileTo(
                                  _identityKeyCtrl,
                                  '选择 Ed25519 身份私钥文件',
                                  'Select Ed25519 Identity Key File',
                                ),
                              ),
                              onPickStateFile: () => unawaited(
                                _pickFileTo(
                                  _stateFileCtrl,
                                  '选择能力撤销状态文件',
                                  'Select Capability State File',
                                ),
                              ),
                              onCrossOriginIsolatedChanged: (v) =>
                                  setState(() => _crossOriginIsolated = v),
                              onIceMdnsChanged: (v) => setState(() => _iceMdns = v),
                              onToggleShowTurnPass: () =>
                                  setState(() => _showTurnPass = !_showTurnPass),
                              onLogLevelChanged: (v) => setState(() => _logLevel = v),
                              onLogFormatChanged: (v) => setState(() => _logFormat = v),
                              onPickCustomBinary: () => unawaited(
                                _pickFileTo(
                                  _customBinaryCtrl,
                                  '选择专属 agent 可执行文件',
                                  'Select Custom Agent Binary',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (_saveError != null) ...[
                  const SizedBox(height: 10),
                  AgentSaveErrorBanner(
                    message: _saveError!,
                    onDismiss: () => setState(() => _saveError = null),
                  ),
                ],
              ],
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
        ),
      ),
    );
  }
}
