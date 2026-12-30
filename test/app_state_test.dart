import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webrtc_gateway_gui/core/i18n.dart';
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/models/app_settings.dart';
import 'package:webrtc_gateway_gui/models/issued_share_record.dart';
import 'package:webrtc_gateway_gui/models/metrics_data.dart';
import 'package:webrtc_gateway_gui/models/runtime_state.dart';
import 'package:webrtc_gateway_gui/models/signal_profile.dart';
import 'package:webrtc_gateway_gui/services/autostart_service.dart';
import 'package:webrtc_gateway_gui/services/binary_manager.dart';
import 'package:webrtc_gateway_gui/services/config_crypto_service.dart';
import 'package:webrtc_gateway_gui/services/config_repository.dart';
import 'package:webrtc_gateway_gui/services/diagnostic_service.dart';
import 'package:webrtc_gateway_gui/services/metrics_service.dart';
import 'package:webrtc_gateway_gui/services/process_supervisor.dart';
import 'package:webrtc_gateway_gui/state/app_state.dart';

class _FakeSupervisor extends ProcessSupervisor {
  final StreamController<String> stateController = StreamController<String>.broadcast();
  final StreamController<MapEntry<String, String>> logController =
      StreamController<MapEntry<String, String>>.broadcast();

  final Set<String> runningIds = {};
  final Set<String> pendingRestartIds = {};
  final List<String> startedAgents = [];
  final List<String> stoppedAgents = [];
  final List<String?> clearedLogs = [];
  final Map<String, String> stateFilePaths = {};
  final Map<String, AgentProfile> activeProfiles = {};

  bool signalRunning = false;
  bool forceActiveProcesses = false;
  bool healthProbeOk = true;
  bool stopAgentResult = true;
  bool stopAllAgentsCalled = false;
  bool shutdownCalled = false;
  int startSignalCalls = 0;
  int stopSignalCalls = 0;
  Completer<bool>? stopAgentGate;
  SignalServerConfig? activeSignal;

  _FakeSupervisor(super.binaryManager);

  @override
  Stream<String> get onStateChange => stateController.stream;

  @override
  Stream<MapEntry<String, String>> get onLog => logController.stream;

  @override
  bool get hasActiveProcesses =>
      forceActiveProcesses ||
      runningIds.isNotEmpty ||
      pendingRestartIds.isNotEmpty ||
      signalRunning;

  @override
  bool hasPendingRestart(String profileId) => pendingRestartIds.contains(profileId);

  @override
  bool isRunning(String profileId) =>
      profileId == '__signal__' ? signalRunning : runningIds.contains(profileId);

  @override
  bool isSignalRunning() => signalRunning;

  @override
  AgentProfile? activeAgentProfile(String profileId) => activeProfiles[profileId];

  @override
  SignalServerConfig? get activeSignalConfig => activeSignal;

  @override
  String resolveAgentStateFilePath(AgentProfile profile) =>
      stateFilePaths[profile.id] ?? super.resolveAgentStateFilePath(profile);

  @override
  Future<bool> startAgent(AgentProfile profile, {bool isAutoRestart = false}) {
    startedAgents.add(profile.id);
    runningIds.add(profile.id);
    activeProfiles[profile.id] = profile;
    getOrCreateState(profile.id)
      ..status = ProcessStatus.running
      ..metricsPort = 19100;
    return Future<bool>.value(true);
  }

  @override
  Future<bool> stopAgent(String profileId) async {
    stoppedAgents.add(profileId);
    final gate = stopAgentGate;
    final ok = gate != null ? await gate.future : stopAgentResult;
    if (ok) {
      runningIds.remove(profileId);
      pendingRestartIds.remove(profileId);
      activeProfiles.remove(profileId);
      getOrCreateState(profileId).status = ProcessStatus.stopped;
    }
    return ok;
  }

  @override
  Future<void> stopAllAgents() {
    stopAllAgentsCalled = true;
    for (final id in List<String>.from(runningIds)) {
      getOrCreateState(id).status = ProcessStatus.stopped;
    }
    runningIds.clear();
    pendingRestartIds.clear();
    activeProfiles.clear();
    return Future<void>.value();
  }

  @override
  Future<bool> startSignalServer(SignalServerConfig config) {
    startSignalCalls++;
    signalRunning = true;
    activeSignal = config;
    final st = getSignalState();
    st.status = ProcessStatus.running;
    st.metricsPort = 19200;
    return Future<bool>.value(true);
  }

  @override
  Future<bool> stopSignalServer() {
    stopSignalCalls++;
    signalRunning = false;
    activeSignal = null;
    getSignalState().status = ProcessStatus.stopped;
    return Future<bool>.value(true);
  }

  @override
  Future<bool> probeSignalHealth(SignalServerConfig config, [String? activeAddrOverride]) =>
      Future<bool>.value(healthProbeOk);

  @override
  void clearLogs([String? profileId]) {
    clearedLogs.add(profileId);
    super.clearLogs(profileId);
  }

  @override
  Future<void> shutdown() {
    shutdownCalled = true;
    return Future<void>.value();
  }

  @override
  Future<void> dispose() async {
    await stateController.close();
    await logController.close();
    await super.dispose();
  }
}

class _FakeMetricsService extends MetricsService {
  final List<String> clearedProfiles = [];
  final List<String> polledProfiles = [];
  int clearSignalCalls = 0;
  int pollSignalCalls = 0;

  @override
  void clearProfile(String profileId) {
    clearedProfiles.add(profileId);
    super.clearProfile(profileId);
  }

  @override
  void clearSignal() {
    clearSignalCalls++;
    super.clearSignal();
  }

  @override
  Future<MetricsSnapshot?> pollMetrics(String profileId, int port, {String? expectedNodeId}) {
    polledProfiles.add('$profileId:$port:${expectedNodeId ?? ''}');
    return Future<MetricsSnapshot?>.value();
  }

  @override
  Future<SignalMetricsSnapshot?> pollSignalMetrics(SignalServerConfig config, {Uri? metricsUri}) {
    pollSignalCalls++;
    return Future<SignalMetricsSnapshot?>.value();
  }
}

Future<
  ({AppState state, ConfigRepository repo, _FakeSupervisor supervisor, _FakeMetricsService metrics})
>
_buildHarness({Directory? baseDir, bool enableAutoWizard = false}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final repo = baseDir == null
      ? ConfigRepository(inMemory: true)
      : ConfigRepository(baseDirOverride: baseDir);
  if (baseDir != null) {
    addTearDown(repo.flush);
  }
  await repo.init();
  final binaryManager = BinaryManager(prefs, disableProcessProbe: true);
  final supervisor = _FakeSupervisor(binaryManager);
  final metrics = _FakeMetricsService();
  final state = AppState(
    configRepo: repo,
    binaryManager: binaryManager,
    supervisor: supervisor,
    metricsService: metrics,
    diagnosticService: DiagnosticService(),
    enableAutoWizard: enableAutoWizard,
  );
  return (state: state, repo: repo, supervisor: supervisor, metrics: metrics);
}

void main() {
  tearDown(() => AppI18n().setLocale('zh'));

  group('AppState navigation, visibility, logs and metrics polling', () {
    test('setTabIndex, setWindowVisible and polling cooperate cleanly', () async {
      final h = await _buildHarness();
      addTearDown(h.state.dispose);

      var stateNotifies = 0;
      var metricsPings = 0;
      h.state.addListener(() => stateNotifies++);
      h.state.metricsNotifier.addListener(() => metricsPings++);

      final profile = h.state.profiles.first;
      await h.state.startAgent(profile);
      await h.state.startSignalServer();

      expect(h.state.selectedTabIndex, 0);
      expect(h.state.isWindowVisible, isTrue);
      expect(h.state.shouldPollMetricsNow, isTrue);

      final beforeTabNotifies = stateNotifies;
      h.state.setTabIndex(0);
      expect(stateNotifies, beforeTabNotifies);

      h.state.setTabIndex(4);
      expect(h.state.selectedTabIndex, 4);
      expect(h.state.shouldPollMetricsNow, isFalse);
      expect(stateNotifies, beforeTabNotifies + 1);

      h.state.setWindowVisible(false);
      expect(h.state.isWindowVisible, isFalse);
      h.state.setWindowVisible(false);
      expect(h.state.isWindowVisible, isFalse);

      h.state.setTabIndex(1);
      expect(h.state.shouldPollMetricsNow, isFalse);

      h.state.setWindowVisible(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(h.metrics.polledProfiles, isNotEmpty);
      expect(h.metrics.pollSignalCalls, greaterThanOrEqualTo(1));
      expect(metricsPings, greaterThanOrEqualTo(1));
    });

    test('state change and log streams throttle and clear metrics', () async {
      final h = await _buildHarness();
      addTearDown(h.state.dispose);

      var stateNotifies = 0;
      var logPings = 0;
      h.state.addListener(() => stateNotifies++);
      h.state.logNotifier.addListener(() => logPings++);

      final id = h.state.profiles.first.id;
      h.state.setSelectedLogProfileId(id);
      expect(h.state.selectedLogProfileId, id);

      h.supervisor.logController.add(MapEntry(id, 'line-1'));
      h.supervisor.logController.add(MapEntry(id, 'line-2'));
      h.supervisor.logController.add(MapEntry(id, 'line-3'));
      await Future<void>.delayed(const Duration(milliseconds: 160));
      expect(logPings, 1);

      h.state.clearLogs(id);
      expect(h.supervisor.clearedLogs, [id]);
      expect(logPings, 2);

      h.supervisor.getOrCreateState(id).status = ProcessStatus.stopped;
      h.supervisor.stateController.add(id);
      h.supervisor.getSignalState().status = ProcessStatus.stopped;
      h.supervisor.stateController.add('__signal__');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(h.metrics.clearedProfiles, contains(id));
      expect(h.metrics.clearSignalCalls, greaterThanOrEqualTo(1));
      expect(stateNotifies, greaterThanOrEqualTo(2));

      await h.state.shutdownForExit();
      expect(h.supervisor.shutdownCalled, isTrue);
    });
  });

  group('AppState profile lifecycle, duplication, deletion and auto-starts', () {
    test('duplicateProfile handles suffix stripping, collisions and 63-char cap', () async {
      final h = await _buildHarness();
      addTearDown(h.state.dispose);

      final src = AgentProfile(
        id: 'p_orig',
        name: 'Media NAS',
        nodeId: 'media-nas',
        identityKey: '/tmp/key.pem',
        stateFile: '/tmp/state.json',
        autoStart: true,
      );
      h.state.addProfile(src);

      final copy1 = h.state.duplicateProfile(src);
      expect(copy1.nodeId, 'media-nas-copy');
      expect(copy1.identityKey, isEmpty);
      expect(copy1.stateFile, isEmpty);
      expect(copy1.autoStart, isFalse);

      final copy2 = h.state.duplicateProfile(copy1);
      expect(copy2.nodeId, 'media-nas-copy-2');

      final longBase = 'a' * 60;
      final longProfile = AgentProfile(id: 'p_long', name: 'Long Node', nodeId: longBase);
      h.state.addProfile(longProfile);
      final longCopy = h.state.duplicateProfile(longProfile);
      expect(longCopy.nodeId.length, lessThanOrEqualTo(63));
      expect(longCopy.nodeId, endsWith('-copy-2'));
    });

    test(
      'duplicateProfile yields unique IDs in tight loops and skips pre-occupied timestamp IDs',
      () async {
        addTearDown(() => AgentProfile.nowMicrosecondsOverride = null);
        final h = await _buildHarness();
        addTearDown(h.state.dispose);

        final src = AgentProfile(id: 'p_burst', name: 'Burst Node', nodeId: 'burst');
        h.state.addProfile(src);

        // 1. Real-clock tight loop without delay.
        final burstIds = <String>{};
        for (var i = 0; i < 16; i++) {
          burstIds.add(h.state.duplicateProfile(src).id);
        }
        expect(burstIds.length, 16);

        // 2. Simulated coarse/frozen clock (e.g. Windows) + pre-occupied next IDs.
        final frozenNow = DateTime.now().microsecondsSinceEpoch;
        AgentProfile.nowMicrosecondsOverride = () => frozenNow;

        final frozenCopies = <AgentProfile>[
          for (var i = 0; i < 16; i++) h.state.duplicateProfile(src),
        ];
        expect(frozenCopies.map((p) => p.id).toSet().length, 16);

        final lastStamp = int.parse(frozenCopies.last.id.substring('agent_'.length));
        h.state.addProfile(
          AgentProfile(id: 'agent_${lastStamp + 1}', name: 'Occupied 1', nodeId: 'occupied-1'),
        );
        h.state.addProfile(
          AgentProfile(id: 'agent_${lastStamp + 2}', name: 'Occupied 2', nodeId: 'occupied-2'),
        );

        final skipped = h.state.duplicateProfile(src);
        expect(skipped.id, 'agent_${lastStamp + 3}');
        expect(h.state.profiles.map((p) => p.id).toSet().length, h.state.profiles.length);
      },
    );

    test('deleteProfile prevents concurrent delete and cleans optional data dir', () async {
      final tempDir = await Directory.systemTemp.createTemp('app_state_del_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final h = await _buildHarness(baseDir: tempDir);
      addTearDown(h.state.dispose);

      final profile = AgentProfile(id: 'agent_del', name: 'Delete Me', nodeId: 'delete-me');
      h.state.addProfile(profile);

      final dataDir = h.repo.agentDataDir(profile.id)!;
      await dataDir.create(recursive: true);
      await File(p.join(dataDir.path, 'identity.key')).writeAsString('k');

      final gate = Completer<bool>();
      h.supervisor.stopAgentGate = gate;

      final firstDelete = h.state.deleteProfile(profile.id, deleteIdentityFiles: true);
      final secondDelete = h.state.deleteProfile(profile.id);
      expect(await h.state.startAgent(profile), isFalse);

      gate.complete(true);
      await Future.wait([firstDelete, secondDelete]);

      expect(h.supervisor.stoppedAgents, [profile.id]);
      expect(h.metrics.clearedProfiles, contains(profile.id));
      expect(h.state.profiles.any((e) => e.id == profile.id), isFalse);
      expect(await dataDir.exists(), isFalse);
      expect(
        await h.state.startAgent(
          AgentProfile(id: 'missing_id', name: 'Missing', nodeId: 'missing'),
        ),
        isFalse,
      );
    });

    test('start/stop helpers, runAutoStarts and applyBestStunServers', () async {
      final h = await _buildHarness();
      addTearDown(h.state.dispose);

      final p1 = h.state.profiles.first;
      final p2 = AgentProfile(
        id: 'p_auto',
        name: 'Auto Node',
        nodeId: 'auto-node',
        autoStart: true,
      );
      h.state.addProfile(p2);
      h.state.updateProfile(p1.copyWith(autoStart: false));
      h.state.signalConfig.autoStart = true;

      await h.state.runAutoStarts();
      expect(h.supervisor.startSignalCalls, 1);
      expect(h.supervisor.startedAgents, [p2.id]);
      expect(h.state.runningCount, 1);
      expect(h.state.hasStoppableAgents, isTrue);

      h.supervisor.getOrCreateState(p1.id).status = ProcessStatus.starting;
      await h.state.startAllAgents();
      expect(h.supervisor.startedAgents, contains(p1.id));

      await h.state.stopAgent(p1.id);
      expect(h.metrics.clearedProfiles, contains(p1.id));

      await h.state.stopAllAgents();
      expect(h.supervisor.stopAllAgentsCalled, isTrue);

      expect(await h.state.probeSignalHealth(), isTrue);
      h.supervisor.healthProbeOk = false;
      expect(await h.state.probeSignalHealth(), isFalse);

      await h.state.stopSignalServer();
      expect(h.supervisor.stopSignalCalls, 1);
      expect(h.metrics.clearSignalCalls, greaterThanOrEqualTo(1));

      final revBefore = h.state.signalConfigRevision;
      h.state.syncSignalConfig();
      expect(h.state.signalConfigRevision, revBefore);
      h.state.syncSignalConfig(bumpRevision: true);
      expect(h.state.signalConfigRevision, revBefore + 1);

      final beforeStun = h.state.profiles.first.stunServers;
      h.state.applyBestStunServers(const []);
      expect(h.state.profiles.first.stunServers, beforeStun);
      h.state.applyBestStunServers(const ['stun:stun.cloudflare.com:3478']);
      expect(
        h.state.profiles.every(
          (e) =>
              e.stunServers.length == 1 && e.stunServers.first == 'stun:stun.cloudflare.com:3478',
        ),
        isTrue,
      );
    });

    test(
      'P1-3 & P1-6: pending restart is stoppable and stale selectedLogProfileId is sanitized',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('app_state_w1_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
        final h = await _buildHarness(baseDir: tempDir);
        addTearDown(h.state.dispose);

        final p1 = h.state.profiles.first;
        final p2 = AgentProfile(id: 'p_log_del', name: 'Log Del', nodeId: 'log-del');
        h.state.addProfile(p2);

        // Pending restart makes hasPendingRestart and hasStoppableAgents true even when status is error.
        h.supervisor.getOrCreateState(p1.id).status = ProcessStatus.error;
        expect(h.state.hasPendingRestart(p1.id), isFalse);
        expect(h.state.hasStoppableAgents, isFalse);

        h.supervisor.pendingRestartIds.add(p1.id);
        expect(h.state.hasPendingRestart(p1.id), isTrue);
        expect(h.state.hasStoppableAgents, isTrue);

        await h.state.stopAgent(p1.id);
        expect(h.state.hasPendingRestart(p1.id), isFalse);
        expect(h.state.hasStoppableAgents, isFalse);

        // Deleting the selected log profile resets selectedLogProfileId to null, while preserving others.
        h.state.setSelectedLogProfileId(p2.id);
        await h.state.deleteProfile(p2.id);
        expect(h.state.selectedLogProfileId, isNull);

        h.state.setSelectedLogProfileId('__signal__');
        final p3 = AgentProfile(id: 'p_keep_sig', name: 'Keep Sig', nodeId: 'keep-sig');
        h.state.addProfile(p3);
        await h.state.deleteProfile(p3.id);
        expect(h.state.selectedLogProfileId, '__signal__');

        // Importing a config bundle sanitizes any stale selectedLogProfileId.
        h.state.setSelectedLogProfileId('stale_removed_profile');
        final bundlePath = p.join(tempDir.path, 'replace_bundle.json');
        await File(bundlePath).writeAsString(
          jsonEncode({
            'version': 3,
            'agents': [
              AgentProfile(id: 'fresh_1', name: 'Fresh Node', nodeId: 'fresh-node').toJson(),
            ],
          }),
        );
        await h.state.importConfigFile(bundlePath);
        expect(h.state.selectedLogProfileId, isNull);

        // resetUnreadableConfig clears stale selectedLogProfileId.
        h.state.setSelectedLogProfileId('fresh_1');
        await h.state.resetUnreadableConfig();
        expect(h.state.selectedLogProfileId, isNull);
      },
    );
  });

  group('AppState share ledger and external revocation reconciliation', () {
    test('records, revokes, prunes, removes and reconciles shares', () async {
      final tempDir = await Directory.systemTemp.createTemp('app_state_share_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final h = await _buildHarness(baseDir: tempDir);
      addTearDown(h.state.dispose);

      final profile = h.state.profiles.first;
      final now = DateTime.now().toUtc();
      final active = IssuedShareRecord(
        id: 'jti-active',
        profileId: profile.id,
        nodeId: profile.nodeId,
        url: 'https://portal.example.com/#s1',
        createdAt: now,
        expiresAt: now.add(const Duration(hours: 2)),
      );
      final toRevoke = IssuedShareRecord(
        id: 'jti-ext',
        profileId: profile.id,
        nodeId: profile.nodeId,
        url: 'https://portal.example.com/#s2',
        createdAt: now,
        expiresAt: now.add(const Duration(hours: 2)),
      );
      h.state.recordIssuedShare(active);
      h.state.recordIssuedShare(toRevoke);
      expect(h.state.issuedSharesFor(profile.id).length, 2);
      expect(h.state.pruneInactiveShares(profile.id), 0);

      final ephemeral = profile.copyWith(ephemeralIdentity: true);
      expect(await h.state.reconcileSharesFromStateFile(ephemeral), 0);

      h.supervisor.stateFilePaths[profile.id] = '';
      expect(await h.state.reconcileSharesFromStateFile(profile), 0);

      final stateFile = File(p.join(tempDir.path, 'agent_state.json'));
      final futureUnix = now.add(const Duration(hours: 4)).millisecondsSinceEpoch ~/ 1000;
      await stateFile.writeAsString(
        jsonEncode({
          'revoked': {'jti-ext': futureUnix},
        }),
      );
      h.supervisor.stateFilePaths[profile.id] = stateFile.path;

      expect(await h.state.reconcileSharesFromStateFile(profile), 1);
      expect(
        h.state.issuedSharesFor(profile.id).firstWhere((r) => r.id == 'jti-ext').revoked,
        isTrue,
      );

      h.state.markShareRevoked('jti-active');
      expect(h.state.pruneInactiveShares(profile.id), 2);
      expect(h.state.issuedSharesFor(profile.id), isEmpty);

      h.state.recordIssuedShare(active);
      h.state.removeIssuedShare(active.id);
      expect(h.state.issuedSharesFor(profile.id), isEmpty);
    });
  });

  group('AppState settings, display scaling, wizard flag and autostart', () {
    test('updates settings, clamps scale values and toggles locale', () async {
      final h = await _buildHarness();
      addTearDown(h.state.dispose);

      h.state.saveWindowBounds(width: 1200, height: 760, x: 40, y: 60);
      expect(h.state.appSettings.windowWidth, 1200);
      expect(h.state.appSettings.windowHeight, 760);
      expect(h.state.appSettings.windowX, 40);
      expect(h.state.appSettings.windowY, 60);
      h.state.setCloseAction(CloseAction.exitApp);
      expect(h.state.closeAction, CloseAction.exitApp);
      h.state.setThemePreference(AppThemePreference.dark);
      expect(h.state.themePreference, AppThemePreference.dark);
      h.state.setFontScale(2.5);
      expect(h.state.fontScale, 1.40);
      h.state.setFontScale(0.2);
      expect(h.state.fontScale, 0.80);
      h.state.setAutoDpi(false);
      expect(h.state.autoDpi, isFalse);
      h.state.setCustomDpiScale(3.0);
      expect(h.state.customDpiScale, 2.0);
      h.state.setCustomDpiScale(0.1);
      expect(h.state.customDpiScale, 0.75);
      h.state.setGithubMirror('  https://mirror.example.com/  ');
      expect(h.state.githubMirror, 'https://mirror.example.com/');
      h.state.resetDisplayScaling();
      expect(h.state.fontScale, 1.0);
      expect(h.state.autoDpi, isTrue);
      expect(h.state.customDpiScale, 1.0);
      expect(h.state.onboardingCompleted, isFalse);
      h.state.setOnboardingCompleted(false);
      h.state.setOnboardingCompleted(true);
      expect(h.state.onboardingCompleted, isTrue);
      h.state.toggleLocale();
      expect(AppI18n().currentLocale, 'en');
      expect(h.state.appSettings.locale, 'en');
      h.state.toggleLocale();
      expect(AppI18n().currentLocale, 'zh');
      expect(h.state.isConfigWriteDisabled, isFalse);
      expect(h.state.credentialStorageMode, isA<CredentialStorageMode>());
    });

    test('shouldShowFirstRunWizard respects wizard flags and existing config', () async {
      final h = await _buildHarness(enableAutoWizard: true);
      addTearDown(h.state.dispose);

      expect(h.state.shouldShowFirstRunWizard, isTrue);

      h.state.signalConfig.autoStart = true;
      expect(h.state.shouldShowFirstRunWizard, isFalse);
      h.state.signalConfig.autoStart = false;

      h.state.signalConfig.signalSecret = '0123456789abcdef';
      expect(h.state.shouldShowFirstRunWizard, isFalse);
      h.state.signalConfig.signalSecret = '';

      final base = h.state.profiles.first;
      h.state.updateProfile(base.copyWith(signalUrl: 'wss://signal.example.com/ws'));
      expect(h.state.shouldShowFirstRunWizard, isFalse);

      h.state.updateProfile(base.copyWith(signalUrl: 'ws://127.0.0.1:8888/ws'));
      expect(h.state.shouldShowFirstRunWizard, isTrue);

      h.state.setOnboardingCompleted(true);
      expect(h.state.shouldShowFirstRunWizard, isFalse);
    });

    test('setStartOnBoot toggles Linux autostart entry cleanly without residue', () async {
      final autostartDir = AutostartService.resolveLinuxAutostartDir()!;
      final desktopFile = File(p.join(autostartDir.path, 'webrtc-gateway-gui.desktop'));
      final dirExisted = await autostartDir.exists();
      final prevContent = await desktopFile.exists() ? await desktopFile.readAsString() : null;
      addTearDown(() async {
        if (prevContent != null) {
          await desktopFile.writeAsString(prevContent);
        } else if (await desktopFile.exists()) {
          await desktopFile.delete();
        }
        if (!dirExisted && await autostartDir.exists()) {
          final entries = await autostartDir.list().toList();
          if (entries.isEmpty) {
            await autostartDir.delete();
          }
        }
      });

      final h = await _buildHarness();
      addTearDown(h.state.dispose);

      expect(h.state.startOnBoot, isFalse);
      expect(await h.state.setStartOnBoot(true), isTrue);
      expect(h.state.startOnBoot, isTrue);
      expect(await desktopFile.exists(), isTrue);

      expect(await h.state.setStartOnBoot(false), isTrue);
      expect(h.state.startOnBoot, isFalse);
      expect(await desktopFile.exists(), isFalse);
    }, skip: !Platform.isLinux);
  });

  group('AppState export, import and unreadable config reset', () {
    test('exports config/YAML and handles import cancel, active guard and apply', () async {
      final tempDir = await Directory.systemTemp.createTemp('app_state_io_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final h = await _buildHarness(baseDir: tempDir);
      addTearDown(h.state.dispose);

      final profile = h.state.profiles.first;
      h.state.updateProfile(
        profile.copyWith(name: 'Export Node', accessSecret: 'visitor-pass-1234'),
      );
      h.state.signalConfig.signalSecret = 'signal-secret-0123456789';
      h.state.syncSignalConfig();

      final allJsonPath = p.join(tempDir.path, 'all.json');
      final agentYamlPath = p.join(tempDir.path, 'agent.yaml');
      final signalYamlPath = p.join(tempDir.path, 'signal.yaml');
      await h.state.exportAllConfig(allJsonPath);
      await h.state.exportUpstreamAgentYaml(profile.id, agentYamlPath);
      await h.state.exportUpstreamSignalYaml(signalYamlPath);

      expect(await File(allJsonPath).readAsString(), isNot(contains('visitor-pass-1234')));
      expect(await File(agentYamlPath).readAsString(), contains('id:'));
      expect(await File(signalYamlPath).readAsString(), contains('addr:'));

      // Encrypted bundle cancelled when passphrase prompt returns null.
      final encPath = p.join(tempDir.path, 'bundle.enc.json');
      final encrypted = await ConfigCryptoService.encryptBundleMap(
        {'version': 3, 'agents': <Object>[]},
        'strong-passphrase-1234',
        kdfParams: Argon2idParams.fastTestParams,
      );
      await File(encPath).writeAsString(encrypted);
      final cancelRes = await h.state.importConfigFile(
        encPath,
        onPassphraseRequired: Future<String?>.value,
      );
      expect(cancelRes['cancelled'], isTrue);

      // Active processes block import via beforeApply.
      h.supervisor.forceActiveProcesses = true;
      await expectLater(() => h.state.importConfigFile(allJsonPath), throwsA(isA<StateError>()));
      h.supervisor.forceActiveProcesses = false;

      // Full import applies signal revision bump and locale reload.
      final importBundlePath = p.join(tempDir.path, 'import.json');
      await File(importBundlePath).writeAsString(
        jsonEncode({
          'version': 3,
          'agents': [
            AgentProfile(id: 'imported_1', name: 'Imported Node', nodeId: 'imported-node').toJson(),
          ],
          'signal': SignalServerConfig(addr: '127.0.0.1:9999').toJson(),
          'settings': AppSettings(locale: 'en').toJson(),
        }),
      );
      final revBefore = h.state.signalConfigRevision;
      final res = await h.state.importConfigFile(importBundlePath);
      expect(res['cancelled'], isNot(true));
      expect(h.state.signalConfig.addr, '127.0.0.1:9999');
      expect(h.state.signalConfigRevision, revBefore + 1);
      expect(AppI18n().currentLocale, 'en');
    });

    test('resetUnreadableConfig backs up locked DPAPI file and restores defaults', () async {
      final tempDir = await Directory.systemTemp.createTemp('app_state_reset_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final configFile = File(p.join(tempDir.path, 'webrtc_gateway_config.json'));
      await configFile.writeAsString(
        jsonEncode({
          'version': 3,
          'agents': <Object>[],
          'protected_secrets': {'scheme': 'dpapi', 'ciphertext': 'AAAA'},
        }),
      );

      final h = await _buildHarness(baseDir: tempDir);
      addTearDown(h.state.dispose);

      expect(h.state.isConfigWriteDisabled, isTrue);
      expect(h.repo.lastLoadError, isNotNull);

      final revBefore = h.state.signalConfigRevision;
      await h.state.resetUnreadableConfig();

      expect(h.state.isConfigWriteDisabled, isFalse);
      expect(h.repo.lastLoadError, isNull);
      expect(h.state.signalConfigRevision, revBefore + 1);
      expect(h.state.profiles, isNotEmpty);
      final files = await tempDir.list().map((e) => p.basename(e.path)).toList();
      expect(files.any((name) => name.contains('.unreadable-')), isTrue);
    });
  });
}
