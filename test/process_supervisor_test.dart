import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/models/runtime_state.dart';
import 'package:webrtc_gateway_gui/models/signal_profile.dart';
import 'package:webrtc_gateway_gui/services/binary_manager.dart';
import 'package:webrtc_gateway_gui/services/config_repository.dart';
import 'package:webrtc_gateway_gui/services/gateway_share_service.dart';
import 'package:webrtc_gateway_gui/services/process_supervisor.dart';

class _GatedBinaryManager extends BinaryManager {
  final agentPath = Completer<String>();
  final signalPath = Completer<String>();
  int inspections = 0;

  _GatedBinaryManager(super.preferences);

  @override
  Future<String> resolveAgentPath([String? profileOverride]) =>
      agentPath.future;

  @override
  Future<String> resolveSignalPath() => signalPath.future;

  @override
  Future<BinaryInfo> inspectBinary(
    String path, {
    bool useCache = true,
    CoreRole? expectedRole,
  }) async {
    inspections++;
    return BinaryInfo(path: path, exists: false);
  }
}

Future<SharedPreferences> _preferences() async {
  SharedPreferences.setMockInitialValues({});
  return SharedPreferences.getInstance();
}

void main() {
  test(
    'core children inherit OS setup and only the selected profile secrets',
    () {
      final environment = BinaryManager.coreEnvironment(
        parent: {
          'SystemRoot': 'os-root',
          'HTTPS_PROXY': 'proxy',
          'Access_Secret': 'parent password',
          'access_secret_FILE': 'parent password file',
          'SIGNAL_SECRET': 'parent signal secret',
          'SIGNAL_SECRET_FILE': 'parent signal secret file',
          'TURN_PASS': 'parent turn password',
          'turn_pass_file': 'parent turn password file',
          'CONFIG_FILE': 'parent config',
          'ALLOW_PUBLIC': 'true',
          'ALLOW_ANONYMOUS_AGENTS': 'true',
        },
        profileSecrets: {'ACCESS_SECRET': 'profile password'},
      );

      expect(environment, {
        'SystemRoot': 'os-root',
        'HTTPS_PROXY': 'proxy',
        'ACCESS_SECRET': 'profile password',
      });
    },
  );

  test(
    'unconfirmed passwordless profiles fail before locating a core',
    () async {
      final manager = _GatedBinaryManager(await _preferences());
      final supervisor = ProcessSupervisor(manager);
      addTearDown(supervisor.dispose);

      final profile = AgentProfile(id: 'private', name: 'Private');
      expect(await supervisor.startAgent(profile), isFalse);
      expect(manager.inspections, 0);
      expect(
        supervisor.getOrCreateState(profile.id).status,
        ProcessStatus.error,
      );
      expect(supervisor.hasActiveProcesses, isFalse);
    },
  );

  test('identity keys and capability state cannot share a path', () async {
    final manager = _GatedBinaryManager(await _preferences());
    final supervisor = ProcessSupervisor(manager);
    addTearDown(supervisor.dispose);

    final profile = AgentProfile(
      id: 'agent',
      name: 'Agent',
      accessSecret: 'visitor',
      identityKey: p.join('subfolder', '.', 'identity.pem'),
      stateFile: p.join('subfolder', 'identity.pem'),
    );
    expect(await supervisor.startAgent(profile), isFalse);
    expect(manager.inspections, 0);
    expect(supervisor.getOrCreateState(profile.id).status, ProcessStatus.error);
    await expectLater(
      supervisor.runAgentCommand(profile, ['-mint-link', '1h']),
      throwsFormatException,
    );
  });

  test('stop cancels an Agent launch and blocks a competing start', () async {
    final manager = _GatedBinaryManager(await _preferences());
    final supervisor = ProcessSupervisor(manager);
    addTearDown(supervisor.dispose);

    final profile = AgentProfile(
      id: 'agent',
      name: 'Agent',
      accessSecret: 'visitor',
    );
    final starting = supervisor.startAgent(profile);
    final state = supervisor.getOrCreateState(profile.id);
    expect(state.status, ProcessStatus.starting);
    final stopping = supervisor.stopAgent(profile.id);
    expect(state.status, ProcessStatus.stopping);
    expect(await supervisor.startAgent(profile), isFalse);
    manager.agentPath.complete('never-executed');
    expect(await stopping, isTrue);
    expect(await starting, isFalse);
    expect(manager.inspections, 0);
    expect(state.status, ProcessStatus.stopped);
    expect(state.pid, isNull);
    expect(state.metricsPort, isNull);
    expect(supervisor.hasActiveProcesses, isFalse);
  });

  test(
    'shutdown cancels pending Signal and Agent work and rejects new launches',
    () async {
      final manager = _GatedBinaryManager(await _preferences());
      final supervisor = ProcessSupervisor(manager);
      addTearDown(supervisor.dispose);

      final profile = AgentProfile(
        id: 'agent',
        name: 'Agent',
        accessSecret: 'visitor',
      );
      final agentStart = supervisor.startAgent(profile);
      final signalStart = supervisor.startSignalServer(SignalServerConfig());
      final shutdown = supervisor.shutdown();
      expect(supervisor.getSignalState().status, ProcessStatus.stopping);
      manager.agentPath.complete('never-executed');
      manager.signalPath.complete('never-executed');

      await shutdown;
      expect(await agentStart, isFalse);
      expect(await signalStart, isFalse);
      expect(await supervisor.startAgent(profile), isFalse);
      expect(await supervisor.startSignalServer(SignalServerConfig()), isFalse);
      expect(manager.inspections, 0);
      expect(supervisor.hasActiveProcesses, isFalse);
    },
  );

  final bin = p.absolute('bin');
  final extension = Platform.isWindows ? '.exe' : '';
  final agent = p.join(bin, 'agent$extension');
  final signal = p.join(bin, 'signal$extension');
  test(
    'pinned release starts real listeners and retains each Agent pin',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'gateway_gui_runtime_',
      );
      addTearDown(() => directory.delete(recursive: true));
      final manager = BinaryManager(await _preferences());
      await manager.setCustomAgentPath(agent);
      await manager.setCustomSignalPath(signal);
      final supervisor = ProcessSupervisor(
        manager,
        dataDirectory: directory.path,
      );
      addTearDown(supervisor.dispose);

      final portProbe = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      final port = portProbe.port;
      await portProbe.close();
      const signalSecret = 'runtime-regression-probe';
      final signalConfig = SignalServerConfig(
        addr: '127.0.0.1:$port',
        signalSecret: signalSecret,
        metricsAddr: '127.0.0.1:0',
      );
      final signalStarted = await supervisor.startSignalServer(signalConfig);
      final signalState = supervisor.getSignalState();
      expect(signalStarted, isTrue, reason: signalState.lastError);
      expect(signalState.metricsPort, greaterThan(0));
      expect(await supervisor.probeSignalHealth(signalConfig), isTrue);

      AgentProfile profile(String id) => AgentProfile(
        id: id,
        name: id,
        nodeId: id,
        mode: TunnelMode.dir,
        dirPath: directory.path,
        signalUrl: 'ws://127.0.0.1:$port/ws',
        signalSecret: signalSecret,
        accessSecret: 'private-visitor',
        stunServers: const ['none'],
      );
      final first = profile('first');
      final second = profile('second');
      final firstState = supervisor.getOrCreateState(first.id);
      final secondState = supervisor.getOrCreateState(second.id);
      final results = await Future.wait([
        supervisor.startAgent(first),
        supervisor.startAgent(second),
      ]);
      expect(results[0], isTrue, reason: firstState.lastError);
      expect(results[1], isTrue, reason: secondState.lastError);
      expect(firstState.metricsPort, isNot(secondState.metricsPort));
      expect(firstState.metricsPort, isNot(signalState.metricsPort));

      // Existing processes keep using the selected core even if settings are edited.
      await manager.setCustomAgentPath(p.join(directory.path, 'missing-core'));
      final sharing = GatewayShareService(supervisor.runAgentCommand);
      final minted = await sharing.mint(
        first,
        lifetime: const Duration(hours: 1),
        path: '/docs',
        readOnly: true,
      );
      final pinnedUrl = firstState.pinnedPortalUrl;
      expect(pinnedUrl, contains('pk='));
      expect(firstState.lastKnownPkHash, isNotNull);
      expect(
        GatewayShareService.pinnedUrlFromPkHash(
          first,
          firstState.lastKnownPkHash,
        ),
        pinnedUrl,
      );
      expect(minted.url, contains(pinnedUrl!));
      await sharing.revoke(first, minted);

      // Verify read-only state_file sync sees the real core revocation.
      final revokedIds = await ConfigRepository.readRevokedCapabilityIds(
        supervisor.resolveAgentStateFilePath(first),
      );
      expect(revokedIds, contains(minted.id));

      // Verify chronological global log queue recorded both SIGNAL and agent lines.
      expect(
        supervisor.globalLogs.any((e) => e.sourceTag == 'SIGNAL'),
        isTrue,
      );
      expect(
        supervisor.globalLogs.any((e) => e.sourceTag == first.nodeId),
        isTrue,
      );

      await manager.setCustomAgentPath(agent);
      expect(await supervisor.stopAgent(first.id), isTrue);
      expect(
        await supervisor.startAgent(first),
        isTrue,
        reason: firstState.lastError,
      );
      expect(firstState.pinnedPortalUrl, pinnedUrl);
      await supervisor.shutdown();
      expect([
        firstState.status,
        secondState.status,
        signalState.status,
      ], everyElement(ProcessStatus.stopped));
    },
    skip: !File(agent).existsSync() || !File(signal).existsSync(),
  );
}
