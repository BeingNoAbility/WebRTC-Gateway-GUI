import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/i18n.dart';
import '../core/secret_utils.dart';
import '../core/validators.dart';
import '../models/agent_profile.dart';
import '../models/app_settings.dart';
import '../models/issued_share_record.dart';
import '../models/runtime_state.dart';
import '../models/signal_profile.dart';
import '../services/autostart_service.dart';
import '../services/binary_manager.dart';
import '../services/config_repository.dart';
import '../services/diagnostic_service.dart';
import '../services/metrics_service.dart';
import '../services/process_supervisor.dart';

class _EventNotifier extends ChangeNotifier {
  void ping() => notifyListeners();
}

class AppState extends ChangeNotifier {
  final ConfigRepository configRepo;
  final BinaryManager binaryManager;
  final ProcessSupervisor supervisor;
  final MetricsService metricsService;
  final DiagnosticService diagnosticService;
  final AutostartService autostartService = AutostartService();

  /// Dedicated notifier for high-frequency stdout/stderr logs so log bursts do not
  /// rebuild unrelated screens or the root `MaterialApp`.
  final _EventNotifier _logNotifier = _EventNotifier();
  ChangeNotifier get logNotifier => _logNotifier;

  /// Dedicated notifier for 1Hz telemetry snapshots so hidden tabs and sidebar
  /// navigation do not rebuild every second.
  final _EventNotifier _metricsNotifier = _EventNotifier();
  ChangeNotifier get metricsNotifier => _metricsNotifier;

  /// Dedicated notifier for global `Ctrl+F` / `Cmd+F` log search focus requests.
  final _EventNotifier _logSearchFocusNotifier = _EventNotifier();
  ChangeNotifier get logSearchFocusNotifier => _logSearchFocusNotifier;

  void requestLogSearchFocus() {
    if (_isDisposed) return;
    _logSearchFocusNotifier.ping();
  }

  bool _windowVisible = true;

  int _selectedTabIndex = 0;
  int get selectedTabIndex => _selectedTabIndex;

  String? _selectedLogProfileId;
  String? get selectedLogProfileId => _selectedLogProfileId;

  late SignalServerConfig signalConfig;
  int _signalConfigRevision = 0;
  int get signalConfigRevision => _signalConfigRevision;
  late AppSettings appSettings;

  Timer? _metricsTimer;
  Timer? _logThrottleTimer;
  bool _pendingLogNotify = false;
  bool _isPollingMetrics = false;
  bool _isDisposed = false;
  final Set<String> _deletingProfiles = {};
  final bool enableAutoWizard;

  StreamSubscription<String>? _stateSub;
  StreamSubscription<MapEntry<String, String>>? _logSub;

  AppState({
    required this.configRepo,
    required this.binaryManager,
    required this.supervisor,
    required this.metricsService,
    required this.diagnosticService,
    this.enableAutoWizard = true,
  }) {
    signalConfig = configRepo.signalConfig;
    appSettings = configRepo.settings;
    AppI18n().setLocale(appSettings.locale);

    _stateSub = supervisor.onStateChange.listen((id) {
      if (getRuntimeState(id).status != ProcessStatus.running) {
        if (id == '__signal__') {
          metricsService.clearSignal();
        } else {
          metricsService.clearProfile(id);
        }
      }
      if (!_isDisposed) notifyListeners();
    });

    _logSub = supervisor.onLog.listen((_) {
      _scheduleThrottledLogNotify();
    });

    _startMetricsPolling();
  }

  void _scheduleThrottledLogNotify() {
    _pendingLogNotify = true;
    if (_logThrottleTimer != null && _logThrottleTimer!.isActive) {
      return;
    }
    _logThrottleTimer = Timer(const Duration(milliseconds: 100), () {
      if (_isDisposed) return;
      if (_pendingLogNotify) {
        _pendingLogNotify = false;
        _logNotifier.ping();
      }
    });
  }

  bool get isWindowVisible => _windowVisible;

  bool get shouldPollMetricsNow =>
      _windowVisible &&
      (_selectedTabIndex == 0 || _selectedTabIndex == 1 || _selectedTabIndex == 2);

  void setWindowVisible(bool visible) {
    if (_windowVisible == visible) return;
    _windowVisible = visible;
    if (visible && shouldPollMetricsNow) {
      unawaited(_pollMetricsOnce());
    }
  }

  void setTabIndex(int index) {
    if (_selectedTabIndex == index) return;
    _selectedTabIndex = index;
    notifyListeners();
    if (shouldPollMetricsNow) {
      unawaited(_pollMetricsOnce());
    }
  }

  void setSelectedLogProfileId(String? id) {
    _selectedLogProfileId = id;
    notifyListeners();
  }

  List<AgentProfile> get profiles => configRepo.profiles;

  List<IssuedShareRecord> issuedSharesFor(String profileId) =>
      configRepo.issuedSharesFor(profileId);

  void recordIssuedShare(IssuedShareRecord record) {
    configRepo.recordIssuedShare(record);
    notifyListeners();
  }

  void markShareRevoked(String jti) {
    configRepo.markShareRevoked(jti);
    notifyListeners();
  }

  void removeIssuedShare(String jti) {
    configRepo.removeIssuedShare(jti);
    notifyListeners();
  }

  int pruneInactiveShares(String profileId) {
    final removed = configRepo.pruneInactiveShares(profileId);
    if (removed > 0) notifyListeners();
    return removed;
  }

  /// Read-only reconciliation of the local share ledger against upstream `<state_file>`
  /// so revocations performed in the Web Portal or CLI appear accurately in the GUI.
  Future<int> reconcileSharesFromStateFile(AgentProfile profile) async {
    if (profile.ephemeralIdentity) return 0;
    final statePath = supervisor.resolveAgentStateFilePath(profile);
    if (statePath.isEmpty) return 0;
    final revoked = await ConfigRepository.readRevokedCapabilityIds(statePath);
    final updated = configRepo.applyExternalRevocations(profile.id, revoked);
    if (updated > 0 && !_isDisposed) notifyListeners();
    return updated;
  }

  void saveWindowBounds({double? width, double? height, double? x, double? y}) {
    appSettings.windowWidth = width;
    appSettings.windowHeight = height;
    appSettings.windowX = x;
    appSettings.windowY = y;
    configRepo.updateSettings(appSettings);
  }

  AgentRuntimeState getRuntimeState(String profileId) => supervisor.getOrCreateState(profileId);

  bool isRunning(String profileId) => supervisor.isRunning(profileId);

  bool hasPendingRestart(String profileId) => supervisor.hasPendingRestart(profileId);

  int get runningCount => profiles.where((p) => isRunning(p.id)).length;

  bool get hasStoppableAgents => profiles.any((profile) {
    final status = getRuntimeState(profile.id).status;
    return status == ProcessStatus.running ||
        status == ProcessStatus.starting ||
        supervisor.hasPendingRestart(profile.id);
  });

  void _sanitizeSelectedLogProfileId() {
    final id = _selectedLogProfileId;
    if (id == null || id == '__signal__') return;
    if (!profiles.any((p) => p.id == id)) {
      _selectedLogProfileId = null;
    }
  }

  CloseAction get closeAction => appSettings.closeAction;
  void setCloseAction(CloseAction action) {
    appSettings.closeAction = action;
    configRepo.updateSettings(appSettings);
    notifyListeners();
  }

  AppThemePreference get themePreference => appSettings.themeMode;
  void setThemePreference(AppThemePreference preference) {
    appSettings.themeMode = preference;
    configRepo.updateSettings(appSettings);
    notifyListeners();
  }

  bool get startOnBoot => appSettings.startOnBoot;
  Future<bool> setStartOnBoot(bool enable) async {
    final ok = await autostartService.setEnabled(enable);
    if (ok) {
      appSettings.startOnBoot = enable;
      configRepo.updateSettings(appSettings);
      notifyListeners();
    }
    return ok;
  }

  double get fontScale => appSettings.fontScale;
  bool get autoDpi => appSettings.autoDpi;
  double get customDpiScale => appSettings.customDpiScale;
  String get githubMirror => appSettings.githubMirror;
  bool get onboardingCompleted => appSettings.onboardingCompleted;
  bool get quickStartDismissed => appSettings.quickStartDismissed;

  bool get _hasConfiguredGateway {
    final hasConfiguredSignal =
        signalConfig.signalSecret.trim().isNotEmpty || signalConfig.autoStart;
    if (hasConfiguredSignal) return true;
    return profiles.any((p) {
      final sig = p.signalUrl.trim().toLowerCase();
      final isCustomSignal =
          sig.isNotEmpty && !sig.startsWith('ws://127.0.0.1') && !sig.startsWith('ws://localhost');
      return p.accessSecret.trim().isNotEmpty || p.allowPublic || isCustomSignal;
    });
  }

  bool get shouldShowFirstRunWizard {
    if (!enableAutoWizard || appSettings.onboardingCompleted || configRepo.lastLoadError != null) {
      return false;
    }
    return !_hasConfiguredGateway;
  }

  bool get shouldShowQuickStart {
    if (appSettings.quickStartDismissed || configRepo.lastLoadError != null) {
      return false;
    }
    if (runningCount > 0 || isSignalRunning()) return false;
    return !_hasConfiguredGateway;
  }

  void setQuickStartDismissed(bool dismissed) {
    if (appSettings.quickStartDismissed == dismissed) return;
    appSettings.quickStartDismissed = dismissed;
    configRepo.updateSettings(appSettings);
    notifyListeners();
  }

  static bool _isEmptyOrLoopbackSignalUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return true;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) return false;
    final host = uri.host.toLowerCase();
    if (host == 'localhost' || host == '127.0.0.1' || host == '::1') return true;
    final ip = InternetAddress.tryParse(host);
    if (ip != null) {
      return ip.isLoopback || GatewayValidators.isLoopbackListenAddr('[$host]:1');
    }
    return false;
  }

  /// Initializes a clean local loopback testing setup shared by the First-Run
  /// Wizard and Dashboard Quick Start card. Refuses to mutate configuration if
  /// the local Signal Server is currently active.
  ({bool blocked, int syncedNodes, int skippedRunningNodes, String effectiveSignalUrl})
  initializeLocalLoopbackDemo() {
    final sigStatus = signalState.status;
    if (isSignalRunning() ||
        sigStatus == ProcessStatus.running ||
        sigStatus == ProcessStatus.starting ||
        sigStatus == ProcessStatus.stopping) {
      final active = supervisor.activeSignalConfig ?? signalConfig;
      final activeHostPort = SignalServerConfig.normalizeLoopbackHostPort(active.addr);
      final activeScheme = active.usesTls ? 'wss' : 'ws';
      return (
        blocked: true,
        syncedNodes: 0,
        skippedRunningNodes: 0,
        effectiveSignalUrl: '$activeScheme://$activeHostPort/ws',
      );
    }

    final existingSecretValid =
        GatewayValidators.validateSecretHygiene(
          signalConfig.signalSecret,
          fieldLabelZh: '集群密钥',
          fieldLabelEn: 'Cluster secret',
          required: true,
          minUtf8Bytes: GatewayValidators.minSignalSecretBytes,
        ) ==
        null;
    final secret = existingSecretValid ? signalConfig.signalSecret : generateSecureSecret();

    signalConfig
      ..signalSecret = secret
      ..portalOrigin = ''
      ..sandboxOrigin = ''
      ..allowSameSiteSandbox = false
      ..allowAnonymousAgents = false
      ..dev = true;

    final parsedAddr = GatewayValidators.parseListenAddr(signalConfig.addr);
    if (parsedAddr == null ||
        parsedAddr.port < 1 ||
        !GatewayValidators.isLoopbackListenAddr(signalConfig.addr)) {
      signalConfig.addr = '127.0.0.1:8888';
    } else {
      signalConfig.addr = signalConfig.addr.trim();
    }

    final scheme = signalConfig.usesTls ? 'wss' : 'ws';
    final hostPort = SignalServerConfig.normalizeLoopbackHostPort(signalConfig.addr);
    final effectiveSignalUrl = '$scheme://$hostPort/ws';

    syncSignalConfig(bumpRevision: true);

    var syncedNodes = 0;
    var skippedRunningNodes = 0;
    for (final profile in List<AgentProfile>.of(profiles)) {
      if (!_isEmptyOrLoopbackSignalUrl(profile.signalUrl)) continue;
      final status = getRuntimeState(profile.id).status;
      final isBusy =
          isRunning(profile.id) ||
          status == ProcessStatus.running ||
          status == ProcessStatus.starting ||
          status == ProcessStatus.stopping;
      if (isBusy) {
        skippedRunningNodes++;
        continue;
      }
      if (profile.signalSecret != secret || profile.signalUrl != effectiveSignalUrl) {
        configRepo.updateProfile(
          profile.copyWith(signalSecret: secret, signalUrl: effectiveSignalUrl),
        );
        supervisor.clearProfileError(profile.id);
        syncedNodes++;
      }
    }

    appSettings.quickStartDismissed = true;
    configRepo.updateSettings(appSettings);
    notifyListeners();
    return (
      blocked: false,
      syncedNodes: syncedNodes,
      skippedRunningNodes: skippedRunningNodes,
      effectiveSignalUrl: effectiveSignalUrl,
    );
  }

  CredentialStorageMode get credentialStorageMode => configRepo.credentialStorageMode;

  bool get isConfigWriteDisabled => configRepo.isWriteDisabled;

  Future<void> resetUnreadableConfig() async {
    await configRepo.resetUnreadableConfig();
    signalConfig = configRepo.signalConfig;
    _signalConfigRevision++;
    appSettings = configRepo.settings;
    _sanitizeSelectedLogProfileId();
    AppI18n().setLocale(appSettings.locale);
    notifyListeners();
  }

  void setOnboardingCompleted(bool completed) {
    if (appSettings.onboardingCompleted == completed) return;
    appSettings.onboardingCompleted = completed;
    configRepo.updateSettings(appSettings);
    notifyListeners();
  }

  void setFontScale(double scale) {
    appSettings.fontScale = scale.clamp(0.80, 1.40);
    configRepo.updateSettings(appSettings);
    notifyListeners();
  }

  void setAutoDpi(bool auto) {
    appSettings.autoDpi = auto;
    configRepo.updateSettings(appSettings);
    notifyListeners();
  }

  void setCustomDpiScale(double scale) {
    appSettings.customDpiScale = scale.clamp(0.75, 2.0);
    configRepo.updateSettings(appSettings);
    notifyListeners();
  }

  void setGithubMirror(String mirror) {
    appSettings.githubMirror = mirror.trim();
    configRepo.updateSettings(appSettings);
    notifyListeners();
  }

  void resetDisplayScaling() {
    appSettings.fontScale = 1.0;
    appSettings.autoDpi = true;
    appSettings.customDpiScale = 1.0;
    configRepo.updateSettings(appSettings);
    notifyListeners();
  }

  Future<bool> startAgent(AgentProfile profile) async {
    final current = configRepo.getById(profile.id);
    if (current == null || _deletingProfiles.contains(profile.id)) return false;
    final ok = await supervisor.startAgent(current);
    notifyListeners();
    return ok;
  }

  Future<void> stopAgent(String profileId) async {
    await supervisor.stopAgent(profileId);
    metricsService.clearProfile(profileId);
    notifyListeners();
  }

  Future<void> startAllAgents() async {
    final targets = profiles.where((p) => !isRunning(p.id)).toList();
    await Future.wait(targets.map(startAgent));
  }

  Future<void> stopAllAgents() async {
    await supervisor.stopAllAgents();
    notifyListeners();
  }

  /// Automatically launches Signal Server and Agent profiles marked with `autoStart`.
  Future<void> runAutoStarts() async {
    if (signalConfig.autoStart && !isSignalRunning()) {
      await startSignalServer();
    }
    for (final profile in profiles) {
      if (profile.autoStart && !isRunning(profile.id)) {
        await startAgent(profile);
      }
    }
  }

  void addProfile(AgentProfile profile) {
    configRepo.addProfile(profile);
    notifyListeners();
  }

  void updateProfile(AgentProfile profile) {
    configRepo.updateProfile(profile);
    supervisor.clearProfileError(profile.id);
    notifyListeners();
  }

  AgentProfile duplicateProfile(AgentProfile source) {
    final existingNodes = profiles.map((p) => p.nodeId.toLowerCase()).toSet();
    final baseNode = source.nodeId.trim().toLowerCase().replaceFirst(RegExp(r'-copy(-\d+)?$'), '');
    var candidate = '$baseNode-copy';
    var counter = 2;
    while (existingNodes.contains(candidate) || candidate.length > 63) {
      final suffix = '-copy-$counter';
      final prefix = baseNode.length + suffix.length > 63
          ? baseNode.substring(0, 63 - suffix.length)
          : baseNode;
      candidate = '$prefix$suffix';
      counter++;
    }
    final i18n = AppI18n();
    final copy = source.copyWith(
      id: AgentProfile.generateUniqueId(profiles.map((p) => p.id)),
      name: '${source.name} (${i18n.pick("副本", "Copy")})',
      nodeId: candidate,
      identityKey: '',
      stateFile: '',
      autoStart: false,
    );
    configRepo.addProfile(copy);
    notifyListeners();
    return copy;
  }

  Future<void> deleteProfile(String id, {bool deleteIdentityFiles = false}) async {
    if (!_deletingProfiles.add(id)) return;
    try {
      if (await supervisor.stopAgent(id)) {
        metricsService.clearProfile(id);
        configRepo.removeProfile(id);
        _sanitizeSelectedLogProfileId();
        if (deleteIdentityFiles) {
          await configRepo.deleteAgentDataDir(id);
        }
      }
    } finally {
      _deletingProfiles.remove(id);
      notifyListeners();
    }
  }

  void applyBestStunServers(List<String> stunServers) {
    if (stunServers.isEmpty) return;
    for (final profile in profiles) {
      configRepo.updateProfile(profile.copyWith(stunServers: stunServers));
    }
    notifyListeners();
  }

  Future<bool> startSignalServer() async {
    configRepo.updateSignalConfig(signalConfig);
    final ok = await supervisor.startSignalServer(signalConfig);
    notifyListeners();
    return ok;
  }

  Future<void> stopSignalServer() async {
    await supervisor.stopSignalServer();
    metricsService.clearSignal();
    notifyListeners();
  }

  Future<bool> probeSignalHealth() {
    return supervisor.probeSignalHealth(supervisor.activeSignalConfig ?? signalConfig);
  }

  bool isSignalRunning() => supervisor.isSignalRunning();

  AgentRuntimeState get signalState => supervisor.getSignalState();

  void syncSignalConfig({bool bumpRevision = false}) {
    configRepo.updateSignalConfig(signalConfig);
    supervisor.clearSignalError();
    if (bumpRevision) _signalConfigRevision++;
    notifyListeners();
  }

  void clearLogs([String? profileId]) {
    supervisor.clearLogs(profileId);
    _logNotifier.ping();
  }

  void toggleLocale() {
    final current = AppI18n().currentLocale;
    final next = current == 'zh' ? 'en' : 'zh';
    AppI18n().setLocale(next);
    appSettings.locale = next;
    configRepo.updateSettings(appSettings);
    notifyListeners();
  }

  Future<void> exportAllConfig(String targetPath, {bool includeSecrets = false}) async {
    await configRepo.exportAllToFile(targetPath, includeSecrets: includeSecrets);
  }

  Future<void> exportUpstreamAgentYaml(
    String profileId,
    String targetPath, {
    bool includeSecrets = false,
  }) async {
    await configRepo.exportUpstreamAgentYaml(profileId, targetPath, includeSecrets: includeSecrets);
  }

  Future<void> exportUpstreamSignalYaml(String targetPath, {bool includeSecrets = false}) async {
    await configRepo.exportUpstreamSignalYaml(targetPath, includeSecrets: includeSecrets);
  }

  Future<Map<String, dynamic>> importConfigFile(
    String filePath, {
    Future<String?> Function()? onPassphraseRequired,
  }) async {
    final res = await configRepo.importFromFile(
      filePath,
      onPassphraseRequired: onPassphraseRequired,
      beforeApply: () {
        if (supervisor.hasActiveProcesses) {
          throw StateError(
            AppI18n().pick(
              '请先停止所有核心进程再导入配置。',
              'Stop all core processes before importing configuration.',
            ),
          );
        }
      },
    );
    if (res['cancelled'] == true) {
      return res;
    }
    signalConfig = configRepo.signalConfig;
    if (res['signal'] == true) _signalConfigRevision++;
    appSettings = configRepo.settings;
    _sanitizeSelectedLogProfileId();
    AppI18n().setLocale(appSettings.locale);
    notifyListeners();
    return res;
  }

  void _startMetricsPolling() {
    _metricsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!shouldPollMetricsNow) return;
      unawaited(_pollMetricsOnce());
    });
  }

  Future<void> _pollMetricsOnce() async {
    if (_isPollingMetrics || _isDisposed) return;
    _isPollingMetrics = true;

    try {
      final futures = <Future<Object?>>[];
      for (final profile in profiles) {
        final state = getRuntimeState(profile.id);
        if (state.status == ProcessStatus.running && state.metricsPort != null) {
          futures.add(
            metricsService.pollMetrics(
              profile.id,
              state.metricsPort!,
              expectedNodeId: supervisor.activeAgentProfile(profile.id)?.nodeId ?? profile.nodeId,
            ),
          );
        }
      }

      final signalConfig = supervisor.activeSignalConfig;
      final signalPort = signalState.metricsPort;
      if (isSignalRunning() && signalConfig != null && signalPort != null) {
        futures.add(
          metricsService.pollSignalMetrics(
            signalConfig,
            metricsUri: Uri.http('127.0.0.1:$signalPort', '/metrics'),
          ),
        );
      }

      if (futures.isEmpty) return;
      await Future.wait(futures);
      if (!_isDisposed) {
        _metricsNotifier.ping();
      }
    } finally {
      _isPollingMetrics = false;
    }
  }

  Future<void> shutdownForExit() async {
    _metricsTimer?.cancel();
    _logThrottleTimer?.cancel();
    await supervisor.shutdown();
    await configRepo.flush();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _metricsTimer?.cancel();
    _logThrottleTimer?.cancel();
    unawaited(_stateSub?.cancel());
    unawaited(_logSub?.cancel());
    metricsService.dispose();
    unawaited(supervisor.dispose());
    logNotifier.dispose();
    metricsNotifier.dispose();
    logSearchFocusNotifier.dispose();
    super.dispose();
  }
}
