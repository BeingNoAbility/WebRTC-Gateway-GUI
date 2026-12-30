import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../core/secret_utils.dart';
import '../../core/validators.dart';
import '../../models/agent_profile.dart';
import '../../models/runtime_state.dart';
import '../../services/binary_manager.dart';
import '../../services/diagnostic_service.dart';
import '../../state/app_state.dart';
import '../common/safe_file_picker.dart';
import 'wizard_agent_step.dart';
import 'wizard_signal_step.dart';
import 'wizard_validators.dart';
import 'wizard_widgets.dart';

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
  _WizardTrack _track = _WizardTrack.choose;
  int _step = 0;

  bool _checkingCore = true;
  bool _agentCoreReady = true;
  bool _signalCoreReady = true;

  // Agent track fields
  TunnelMode _agentMode = TunnelMode.target;
  final _agentNameCtrl = TextEditingController();
  final _nodeIdCtrl = TextEditingController();
  final _targetUrlCtrl = TextEditingController(text: 'http://127.0.0.1:8080');
  final _dirPathCtrl = TextEditingController();
  final _filePathCtrl = TextEditingController();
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
  WizardSandboxTier _sandboxTier = WizardSandboxTier.tier1Wildcard;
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
      _sandboxTier = WizardSandboxTier.tier2SameSite;
    } else if (cfg.sandboxOrigin.isNotEmpty && !cfg.sandboxOrigin.contains('*.')) {
      _sandboxTier = WizardSandboxTier.tier2Fixed;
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
    _targetUrlCtrl.dispose();
    _dirPathCtrl.dispose();
    _filePathCtrl.dispose();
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

  TextEditingController get _activeTargetCtrl => switch (_agentMode) {
    TunnelMode.target => _targetUrlCtrl,
    TunnelMode.dir => _dirPathCtrl,
    TunnelMode.file => _filePathCtrl,
  };

  bool get _isBusy => _submitting || _probingTarget || _probingSignal;

  bool _isSignalBusy(AppState state) {
    final status = state.signalState.status;
    return state.isSignalRunning() ||
        status == ProcessStatus.running ||
        status == ProcessStatus.starting ||
        status == ProcessStatus.stopping;
  }

  void _dismissWizard() {
    if (_isBusy) return;
    context.read<AppState>().setOnboardingCompleted(true);
    Navigator.of(context).pop();
  }

  void _initLocalLoopbackDemo() {
    final state = context.read<AppState>();
    final i18n = AppI18n();
    final res = state.initializeLocalLoopbackDemo();
    if (res.blocked) {
      setState(() {
        _errorText = i18n.pick(
          '本地信令服务正在运行（或启停中），请先停止信令服务后再初始化本机回环体验。',
          'Local Signal Server is currently running (or starting/stopping). Stop it before initializing local loopback demo.',
        );
      });
      return;
    }
    state.setOnboardingCompleted(true);
    Navigator.of(context).pop();
    final skippedNote = res.skippedRunningNodes > 0
        ? i18n.pick(
            '（已跳过 ${res.skippedRunningNodes} 个运行中节点）',
            ' (skipped ${res.skippedRunningNodes} running node(s))',
          )
        : '';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          i18n.pick(
            '已初始化本机回环配置（${res.effectiveSignalUrl}）并同步至 ${res.syncedNodes} 个节点$skippedNote（仅限本机体验，公网访问请配置公网信令）。',
            'Initialized local loopback (${res.effectiveSignalUrl}) and synced ${res.syncedNodes} node(s)$skippedNote (local testing only).',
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
    final res = await context.read<AppState>().diagnosticService.probeSignalEndpoint(
      _signalUrlCtrl.text,
    );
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
    final res = await context.read<AppState>().diagnosticService.probeLocalTarget(
      _targetUrlCtrl.text,
      allowSelfSigned: true,
    );
    if (mounted) {
      setState(() {
        _probingTarget = false;
        _targetProbeResult = res;
      });
    }
  }

  Future<void> _pickLocalPath() async {
    final i18n = AppI18n();
    if (_agentMode == TunnelMode.dir) {
      final uri = await SafeFilePicker.pickDirectory(
        context: context,
        dialogTitle: i18n.pick('选择静态托管目录', 'Select Static Directory'),
      );
      if (uri != null && mounted) {
        setState(() {
          _dirPathCtrl.text = uri.toFilePath();
          _targetProbeResult = null;
          _errorText = null;
        });
      }
    } else if (_agentMode == TunnelMode.file) {
      final files = await SafeFilePicker.pickFiles(
        context: context,
        dialogTitle: i18n.pick('选择要分享的单文件', 'Select Single File to Share'),
      );
      final path = files.isNotEmpty ? files.first.path : null;
      if (path != null && mounted) {
        setState(() {
          _filePathCtrl.text = path;
          _targetProbeResult = null;
          _errorText = null;
        });
      }
    }
  }

  void _suggestSandboxOrigin() {
    final suggested = suggestWizardSandboxOrigin(_signalPortalOriginCtrl.text, _sandboxTier);
    if (suggested != null) {
      _signalSandboxOriginCtrl.text = suggested;
    }
  }

  bool _validateAgentStep(int step) {
    final i18n = AppI18n();
    final String? error;
    if (step == 0) {
      error = validateWizardAgentStep0(
        name: _agentNameCtrl.text,
        rawNodeId: _nodeIdCtrl.text,
        target: _activeTargetCtrl.text,
        mode: _agentMode,
        existingProfiles: context.read<AppState>().profiles,
        i18n: i18n,
      );
    } else if (step == 1) {
      error = validateWizardAgentStep1(
        signalUrl: _signalUrlCtrl.text,
        portalUrl: _portalUrlCtrl.text,
        signalSecret: _agentSignalSecretCtrl.text,
        i18n: i18n,
      );
    } else if (step == 2) {
      error = validateWizardAgentStep2(
        allowPublic: _allowPublic,
        accessSecret: _accessSecretCtrl.text,
        i18n: i18n,
      );
    } else {
      error = null;
    }
    if (error != null) {
      setState(() => _errorText = error);
      return false;
    }
    return true;
  }

  bool _validateSignalStep(int step) {
    final i18n = AppI18n();
    final String? error;
    if (step == 0) {
      error = validateWizardSignalStep0(
        rawAddr: _signalAddrCtrl.text,
        rawPortalOrigin: _signalPortalOriginCtrl.text,
        rawSandboxOrigin: _signalSandboxOriginCtrl.text,
        sandboxTier: _sandboxTier,
        i18n: i18n,
      );
    } else if (step == 1) {
      error = validateWizardSignalStep1(signalSecret: _signalSecretCtrl.text, i18n: i18n);
    } else {
      error = null;
    }
    if (error != null) {
      setState(() => _errorText = error);
      return false;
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
      target: _agentMode == TunnelMode.target ? _targetUrlCtrl.text.trim() : '',
      dirPath: _agentMode == TunnelMode.dir ? _dirPathCtrl.text.trim() : '',
      filePath: _agentMode == TunnelMode.file ? _filePathCtrl.text.trim() : '',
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
    final state = context.read<AppState>();
    if (_isSignalBusy(state)) {
      setState(() {
        _errorText = AppI18n().pick(
          '本地信令服务正在运行（或启停中），请先停止信令服务后再保存覆盖配置。',
          'Local Signal Server is running (or starting/stopping). Stop it before saving.',
        );
      });
      return;
    }
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    final portalOrigin = _signalPortalOriginCtrl.text.trim();
    final sandboxOrigin = _signalSandboxOriginCtrl.text.trim();
    final hasOrigins = portalOrigin.isNotEmpty && sandboxOrigin.isNotEmpty;
    state.signalConfig.addr = _signalAddrCtrl.text.trim();
    state.signalConfig.portalOrigin = portalOrigin;
    state.signalConfig.sandboxOrigin = sandboxOrigin;
    state.signalConfig.allowSameSiteSandbox =
        hasOrigins && _sandboxTier == WizardSandboxTier.tier2SameSite;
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
    final state = context.watch<AppState>();
    final signalBusy = _isSignalBusy(state);
    final media = MediaQuery.sizeOf(context);
    final dialogWidth = (media.width * 0.86).clamp(520.0, 760.0);
    final maxBodyHeight = (media.height * 0.64).clamp(320.0, 540.0);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): _dismissWizard,
      },
      child: Focus(
        autofocus: true,
        child: Dialog(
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
                Flexible(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxBodyHeight),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!_checkingCore && (!_agentCoreReady || !_signalCoreReady))
                            WizardCoreMissingBanner(
                              agentReady: _agentCoreReady,
                              signalReady: _signalCoreReady,
                              onOpenSettings: () {
                                final appState = context.read<AppState>();
                                appState.setOnboardingCompleted(true);
                                appState.setTabIndex(5);
                                Navigator.of(context).pop();
                              },
                            ),
                          if (_errorText != null) WizardErrorBanner(message: _errorText!),
                          if (_track == _WizardTrack.choose)
                            WizardChooseStepView(
                              onChooseAgent: () => setState(() {
                                _track = _WizardTrack.agent;
                                _step = 0;
                                _errorText = null;
                              }),
                              onChooseSignal: () => setState(() {
                                _track = _WizardTrack.signal;
                                _step = 0;
                                _errorText = null;
                              }),
                              onInitLoopbackDemo: _initLocalLoopbackDemo,
                            )
                          else if (_track == _WizardTrack.agent)
                            WizardAgentStepView(
                              step: _step,
                              mode: _agentMode,
                              targetCtrl: _activeTargetCtrl,
                              agentNameCtrl: _agentNameCtrl,
                              nodeIdCtrl: _nodeIdCtrl,
                              signalUrlCtrl: _signalUrlCtrl,
                              portalUrlCtrl: _portalUrlCtrl,
                              agentSignalSecretCtrl: _agentSignalSecretCtrl,
                              accessSecretCtrl: _accessSecretCtrl,
                              allowPublic: _allowPublic,
                              autoStart: _agentAutoStart,
                              autoRestart: _agentAutoRestart,
                              obscureAccessSecret: _obscureAccessSecret,
                              obscureAgentSignalSecret: _obscureAgentSignalSecret,
                              probingTarget: _probingTarget,
                              targetProbeResult: _targetProbeResult,
                              probingSignal: _probingSignal,
                              signalProbeResult: _probeResult,
                              onModeChanged: (nextMode) {
                                setState(() {
                                  _agentMode = nextMode;
                                  _errorText = null;
                                  _targetProbeResult = null;
                                });
                              },
                              onTargetChanged: () {
                                if (_targetProbeResult != null || _errorText != null) {
                                  setState(() {
                                    _targetProbeResult = null;
                                    _errorText = null;
                                  });
                                }
                              },
                              onPickLocalPath: () => unawaited(_pickLocalPath()),
                              onProbeLocalTarget: () => unawaited(_probeLocalTarget()),
                              onSelectPresetTarget: (url) => setState(() {
                                _targetUrlCtrl.text = url;
                                _targetProbeResult = null;
                                _errorText = null;
                              }),
                              onSignalUrlChanged: () {
                                if (_probeResult != null || _errorText != null) {
                                  setState(() {
                                    _probeResult = null;
                                    _errorText = null;
                                  });
                                }
                              },
                              onProbeSignal: () => unawaited(_probeSignal()),
                              onToggleObscureSignalSecret: () => setState(
                                () => _obscureAgentSignalSecret = !_obscureAgentSignalSecret,
                              ),
                              onGenerateVisitorPassword: () => setState(() {
                                _accessSecretCtrl.text = generateVisitorPassword();
                                _obscureAccessSecret = false;
                                _errorText = null;
                              }),
                              onToggleObscureAccessSecret: () =>
                                  setState(() => _obscureAccessSecret = !_obscureAccessSecret),
                              onAllowPublicChanged: (v) => setState(() {
                                _allowPublic = v;
                                _errorText = null;
                              }),
                              onAutoStartChanged: (v) => setState(() => _agentAutoStart = v),
                              onAutoRestartChanged: (v) => setState(() => _agentAutoRestart = v),
                            )
                          else
                            WizardSignalStepView(
                              step: _step,
                              signalBusy: signalBusy,
                              sandboxTier: _sandboxTier,
                              addrCtrl: _signalAddrCtrl,
                              portalOriginCtrl: _signalPortalOriginCtrl,
                              sandboxOriginCtrl: _signalSandboxOriginCtrl,
                              secretCtrl: _signalSecretCtrl,
                              autoStart: _signalAutoStart,
                              proxyTemplateTab: _proxyTemplateTab,
                              onSandboxTierChanged: (nextTier) => setState(() {
                                _sandboxTier = nextTier;
                                _errorText = null;
                                if (_signalPortalOriginCtrl.text.trim().isNotEmpty) {
                                  _suggestSandboxOrigin();
                                }
                              }),
                              onSuggestSandboxOrigin: () => setState(_suggestSandboxOrigin),
                              onRegenerateSecret: () =>
                                  setState(() => _signalSecretCtrl.text = generateSecureSecret()),
                              onAutoStartChanged: (v) => setState(() => _signalAutoStart = v),
                              onProxyTemplateTabChanged: (tab) =>
                                  setState(() => _proxyTemplateTab = tab),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.45)),
                _buildFooter(i18n, cs, signalBusy: signalBusy),
              ],
            ),
          ),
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
    return WizardDialogHeader(
      title: title,
      badge: badge,
      isSignalTrack: _track == _WizardTrack.signal,
      onClose: _isBusy ? null : _dismissWizard,
    );
  }

  Widget _buildFooter(AppI18n i18n, ColorScheme cs, {required bool signalBusy}) {
    return WizardDialogFooter(
      isChooseTrack: _track == _WizardTrack.choose,
      isAgentTrack: _track == _WizardTrack.agent,
      step: _step,
      submitting: _isBusy,
      disableSave: _track == _WizardTrack.signal && signalBusy,
      onDismiss: _dismissWizard,
      onBack: () => setState(() {
        _errorText = null;
        if (_step == 0) {
          _track = _WizardTrack.choose;
        } else {
          _step--;
        }
      }),
      onNext: () {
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
      onSaveOnly: () => _track == _WizardTrack.agent
          ? unawaited(_finishAgent(startNow: false))
          : unawaited(_finishSignal(startNow: false)),
      onSaveAndStart: () => _track == _WizardTrack.agent
          ? unawaited(_finishAgent(startNow: true))
          : unawaited(_finishSignal(startNow: true)),
    );
  }
}
