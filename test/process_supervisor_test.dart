import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webrtc_gateway_gui/core/i18n.dart';
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/models/runtime_state.dart';
import 'package:webrtc_gateway_gui/models/signal_profile.dart';
import 'package:webrtc_gateway_gui/services/binary_manager.dart';
import 'package:webrtc_gateway_gui/services/config_repository.dart';
import 'package:webrtc_gateway_gui/services/gateway_share_service.dart';
import 'package:webrtc_gateway_gui/services/metrics_service.dart';
import 'package:webrtc_gateway_gui/services/process_supervisor.dart';

class _GatedBinaryManager extends BinaryManager {
  final agentPath = Completer<String>();
  final signalPath = Completer<String>();
  int inspections = 0;

  _GatedBinaryManager(super.preferences);

  @override
  Future<String> resolveAgentPath([String? profileOverride]) => agentPath.future;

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

Future<SharedPreferences> _preferences() {
  SharedPreferences.setMockInitialValues({});
  return SharedPreferences.getInstance();
}

void main() {
  tearDown(() => AppI18n().setLocale('zh'));

  test('core children inherit OS setup and only the selected profile secrets', () {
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
        'READY_FILE': '/tmp/parent.ready.json',
        'log_level': 'debug',
        'Log_Format': 'json',
      },
      profileSecrets: {'ACCESS_SECRET': 'profile password'},
    );

    expect(environment, {
      'SystemRoot': 'os-root',
      'HTTPS_PROXY': 'proxy',
      'ACCESS_SECRET': 'profile password',
    });
  });

  test('unconfirmed passwordless profiles fail before locating a core', () async {
    final manager = _GatedBinaryManager(await _preferences());
    final supervisor = ProcessSupervisor(manager);
    addTearDown(supervisor.dispose);

    final profile = AgentProfile(id: 'private', name: 'Private');
    expect(await supervisor.startAgent(profile), isFalse);
    expect(manager.inspections, 0);
    expect(supervisor.getOrCreateState(profile.id).status, ProcessStatus.error);
    expect(supervisor.hasActiveProcesses, isFalse);
  });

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

    final profile = AgentProfile(id: 'agent', name: 'Agent', accessSecret: 'visitor');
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

  test('shutdown cancels pending Signal and Agent work and rejects new launches', () async {
    final manager = _GatedBinaryManager(await _preferences());
    final supervisor = ProcessSupervisor(manager);
    addTearDown(supervisor.dispose);

    final profile = AgentProfile(id: 'agent', name: 'Agent', accessSecret: 'visitor');
    final signalConfig = SignalServerConfig(signalSecret: '0123456789abcdef');
    final agentStart = supervisor.startAgent(profile);
    final signalStart = supervisor.startSignalServer(signalConfig);
    final shutdown = supervisor.shutdown();
    expect(supervisor.getSignalState().status, ProcessStatus.stopping);
    manager.agentPath.complete('never-executed');
    manager.signalPath.complete('never-executed');

    await shutdown;
    expect(await agentStart, isFalse);
    expect(await signalStart, isFalse);
    expect(await supervisor.startAgent(profile), isFalse);
    expect(await supervisor.startSignalServer(signalConfig), isFalse);
    expect(manager.inspections, 0);
    expect(supervisor.hasActiveProcesses, isFalse);
  });

  test('buildSignalArgs normalizes loopback metrics addresses and rejects non-loopback/malformed values', () {
    for (final entry in <String, String>{
      ':9090': '127.0.0.1:9090',
      '127.0.0.1:0': '127.0.0.1:0',
      '127.0.0.1:9090': '127.0.0.1:9090',
      'localhost:9091': '127.0.0.1:9091',
      'LOCALHOST:9092': '127.0.0.1:9092',
      '[::1]:9093': '127.0.0.1:9093',
      '0.0.0.0:9094': '127.0.0.1:9094',
      '[::]:9095': '127.0.0.1:9095',
    }.entries) {
      final args = ProcessSupervisor.buildSignalArgs(SignalServerConfig(metricsAddr: entry.key));
      expect(
        args,
        containsAllInOrder(['-metrics-addr', entry.value]),
        reason: 'Expected ${entry.key} -> ${entry.value}',
      );
    }

    final emptyArgs = ProcessSupervisor.buildSignalArgs(SignalServerConfig(metricsAddr: '   '));
    expect(emptyArgs, isNot(contains('-metrics-addr')));

    for (final bad in [
      '192.168.1.5:9090',
      'example.com:9090',
      '[127.0.0.1]:9090',
      '[localhost]:9090',
      '::1:9090',
      '127.0.0.1:65536',
      '127.0.0.1:abc',
      '9090',
    ]) {
      expect(
        () => ProcessSupervisor.buildSignalArgs(SignalServerConfig(metricsAddr: bad)),
        throwsFormatException,
        reason: 'Should reject invalid metricsAddr: $bad',
      );
    }
  });

  test(
    'ProcessSupervisor emits localized English errors without Chinese when locale is en',
    () async {
      addTearDown(() => AppI18n().setLocale('zh'));
      AppI18n().setLocale('en');
      final hasChinese = RegExp(r'[\u4e00-\u9fff]');

      final manager = _GatedBinaryManager(await _preferences());
      final supervisor = ProcessSupervisor(manager);
      addTearDown(supervisor.dispose);

      // 1. Non-loopback metricsAddr
      expect(
        () =>
            ProcessSupervisor.buildSignalArgs(SignalServerConfig(metricsAddr: '192.168.1.10:9090')),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            allOf(contains('loopback'), isNot(matches(hasChinese))),
          ),
        ),
      );

      // 2. Invalid signal listening port (port 0 or malformed)
      for (final badAddr in ['127.0.0.1:0', '127.0.0.1:70000', 'bad-addr']) {
        expect(await supervisor.startSignalServer(SignalServerConfig(addr: badAddr)), isFalse);
        final err = supervisor.getSignalState().lastError ?? '';
        expect(err, isNotEmpty);
        expect(err, isNot(matches(hasChinese)), reason: 'badAddr=$badAddr');
      }

      // 3. Identity key == state file
      final dupPathAgent = AgentProfile(
        id: 'dup-path',
        name: 'Dup',
        accessSecret: 'visitor',
        identityKey: p.join('dir', 'same.pem'),
        stateFile: p.join('dir', 'same.pem'),
      );
      expect(await supervisor.startAgent(dupPathAgent), isFalse);
      final dupErr = supervisor.getOrCreateState(dupPathAgent.id).lastError ?? '';
      expect(dupErr, contains('different files'));
      expect(dupErr, isNot(matches(hasChinese)));

      // 4. Capability command validation & guards
      final signalIdAgent = AgentProfile(id: '__signal__', name: 'Bad', accessSecret: 'visitor');
      await expectLater(
        supervisor.runAgentCommand(signalIdAgent, ['-mint-link', '1h']),
        throwsA(
          isA<ArgumentError>().having((e) => '${e.message}', 'message', isNot(matches(hasChinese))),
        ),
      );

      final ephemeralAgent = AgentProfile(
        id: 'eph',
        name: 'Eph',
        ephemeralIdentity: true,
        accessSecret: 'visitor',
      );
      await expectLater(
        supervisor.runAgentCommand(ephemeralAgent, ['-mint-link', '1h']),
        throwsA(
          isA<GatewayShareException>().having(
            (e) => e.message,
            'message',
            allOf(contains('Ephemeral'), isNot(matches(hasChinese))),
          ),
        ),
      );

      for (final badCmd in <List<String>>[
        ['-unknown', '1h'],
        ['-revoke-cap', 'jti1', 'extra'],
        ['-mint-link', '1h', '-mint-path'],
        ['-mint-link', '1h', '-bogus-flag'],
      ]) {
        await expectLater(
          supervisor.runAgentCommand(ephemeralAgent, badCmd),
          throwsA(
            isA<ArgumentError>().having(
              (e) => '${e.message}',
              'message',
              isNot(matches(hasChinese)),
            ),
          ),
          reason: 'badCmd=$badCmd',
        );
      }

      // 5. Missing/invalid binary fallback message
      manager.agentPath.complete('/nonexistent/agent');
      final validAgent = AgentProfile(id: 'missing-bin', name: 'Missing', accessSecret: 'visitor');
      expect(await supervisor.startAgent(validAgent), isFalse);
      final binErr = supervisor.getOrCreateState(validAgent.id).lastError ?? '';
      expect(binErr, contains('Core binary cannot run'));
      expect(binErr, isNot(matches(hasChinese)));
    },
  );

  test('startSignalServer reports occupied listening port in English when locale is en', () async {
    addTearDown(() => AppI18n().setLocale('zh'));
    AppI18n().setLocale('en');

    final dir = Directory.systemTemp.createTempSync('webrtc_port_busy_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final occupied = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(occupied.close);

    final stubSignal = File(p.join(dir.path, 'fake_signal_ok.sh'));
    await stubSignal.writeAsString('''#!/bin/sh
for arg in "\$@"; do
  if [ "\$arg" = "-version" ]; then
    echo "webrtc-gateway-signal v5.1.0"
    exit 0
  fi
  if [ "\$arg" = "-check" ]; then
    exit 0
  fi
done
exit 0
''');
    await Process.run('chmod', ['755', stubSignal.path]);

    final manager = BinaryManager(await _preferences());
    await manager.setCustomSignalPath(stubSignal.path);
    final supervisor = ProcessSupervisor(manager, dataDirectory: dir.path);
    addTearDown(supervisor.dispose);

    final started = await supervisor.startSignalServer(
      SignalServerConfig(
        addr: '127.0.0.1:${occupied.port}',
        signalSecret: 'occupied-port-test-secret',
        metricsAddr: '',
      ),
    );
    expect(started, isFalse);
    final err = supervisor.getSignalState().lastError ?? '';
    expect(err, contains('already in use'));
    expect(err, contains('127.0.0.1:${occupied.port}'));
    expect(RegExp(r'[\u4e00-\u9fff]').hasMatch(err), isFalse);
  }, skip: Platform.isWindows);

  final bin = p.absolute('bin');
  final extension = Platform.isWindows ? '.exe' : '';
  final agent = p.join(bin, 'agent$extension');
  final signal = p.join(bin, 'signal$extension');
  test('pinned release starts real listeners and retains each Agent pin', () async {
    final directory = await Directory.systemTemp.createTemp('gateway_gui_runtime_');
    addTearDown(() => directory.delete(recursive: true));
    final manager = BinaryManager(await _preferences());
    await manager.setCustomAgentPath(agent);
    await manager.setCustomSignalPath(signal);
    final supervisor = ProcessSupervisor(manager, dataDirectory: directory.path);
    addTearDown(supervisor.dispose);

    final portProbe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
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

    // On v5.1+ cores, verify ready files exist in dataDirectory/run with 0600 permissions.
    final runDir = Directory(p.join(directory.path, 'run'));
    expect(runDir.existsSync(), isTrue);
    final readyFilesWhileRunning = runDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.ready.json'))
        .toList();
    expect(readyFilesWhileRunning.length, greaterThanOrEqualTo(3));
    if (!Platform.isWindows) {
      for (final rf in readyFilesWhileRunning) {
        final st = rf.statSync();
        expect(st.mode & 0x1ff, 0x180, reason: 'Ready file must be 0600: ${rf.path}');
      }
    }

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
    expect(GatewayShareService.pinnedUrlFromPkHash(first, firstState.lastKnownPkHash), pinnedUrl);
    expect(minted.url, contains(pinnedUrl));
    await sharing.revoke(first, minted);

    // Verify read-only state_file sync sees the real core revocation.
    final revokedIds = await ConfigRepository.readRevokedCapabilityIds(
      supervisor.resolveAgentStateFilePath(first),
    );
    expect(revokedIds, contains(minted.id));

    // Verify live v5.1 Prometheus /metrics scraping against real signal & agent binaries.
    final metricsService = MetricsService();
    addTearDown(metricsService.dispose);
    final liveSignalSnap = await metricsService.pollSignalMetrics(
      signalConfig,
      metricsUri: Uri.http('127.0.0.1:${signalState.metricsPort!}', '/metrics'),
    );
    expect(liveSignalSnap, isNotNull);
    expect(liveSignalSnap!.buildVersion, BinaryManager.supportedReleaseTag);
    expect(liveSignalSnap.agentRejectionsByCode.length, 6);

    final liveAgentSnap = await metricsService.pollMetrics(
      first.id,
      firstState.metricsPort!,
      expectedNodeId: first.nodeId,
    );
    expect(liveAgentSnap, isNotNull);
    expect(liveAgentSnap!.hasTrafficCounters, isTrue);
    expect(liveAgentSnap.buildVersion, BinaryManager.supportedReleaseTag);
    expect(liveAgentSnap.signalingReconnectsTotal, isNotNull);
    expect(liveAgentSnap.iceFailedTotal, isNotNull);
    expect(liveAgentSnap.upstreamErrorsTotal, isNotNull);

    // Verify chronological global log queue recorded both SIGNAL and agent lines.
    expect(supervisor.globalLogs.any((e) => e.sourceTag == 'SIGNAL'), isTrue);
    expect(supervisor.globalLogs.any((e) => e.sourceTag == first.nodeId), isTrue);

    await manager.setCustomAgentPath(agent);
    expect(await supervisor.stopAgent(first.id), isTrue);
    expect(await supervisor.startAgent(first), isTrue, reason: firstState.lastError);
    expect(firstState.pinnedPortalUrl, pinnedUrl);
    await supervisor.shutdown();
    expect([
      firstState.status,
      secondState.status,
      signalState.status,
    ], everyElement(ProcessStatus.stopped));

    // Verify synchronous cleanup left zero .ready.json files behind.
    final leftoverReady = runDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.ready.json'))
        .toList();
    expect(leftoverReady, isEmpty);
  }, skip: !File(agent).existsSync() || !File(signal).existsSync());

  test('v5.1 signal starts cleanly with empty metricsAddr and agent starts cleanly under error+json logging', () async {
    final directory = await Directory.systemTemp.createTemp('gateway_gui_v51_edge_');
    addTearDown(() => directory.delete(recursive: true));
    final manager = BinaryManager(await _preferences());
    await manager.setCustomAgentPath(agent);
    await manager.setCustomSignalPath(signal);
    final supervisor = ProcessSupervisor(manager, dataDirectory: directory.path);
    addTearDown(supervisor.dispose);

    final portProbe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = portProbe.port;
    await portProbe.close();

    const signalSecret = 'v51-edge-regression-secret';
    final signalConfig = SignalServerConfig(
      addr: '127.0.0.1:$port',
      signalSecret: signalSecret,
      metricsAddr: '', // No dedicated metrics listener
      logLevel: 'error',
      logFormat: 'json',
    );
    final sigStarted = await supervisor.startSignalServer(signalConfig);
    final sigState = supervisor.getSignalState();
    expect(sigStarted, isTrue, reason: sigState.lastError);
    expect(sigState.metricsPort, isNull);
    expect(await supervisor.probeSignalHealth(signalConfig), isTrue);

    final quietAgent = AgentProfile(
      id: 'quiet-agent',
      name: 'Quiet JSON Agent',
      nodeId: 'quiet-agent',
      mode: TunnelMode.dir,
      dirPath: directory.path,
      signalUrl: 'ws://127.0.0.1:$port/ws',
      signalSecret: signalSecret,
      accessSecret: 'private-visitor',
      stunServers: const ['none'],
      logLevel: 'error',
      logFormat: 'json',
    );
    final agentState = supervisor.getOrCreateState(quietAgent.id);
    final agentStarted = await supervisor.startAgent(quietAgent);
    expect(agentStarted, isTrue, reason: agentState.lastError);
    expect(agentState.metricsPort, greaterThan(0));
    expect(agentState.lastKnownPkHash, isNotNull);
    expect(agentState.pinnedPortalUrl, contains('#quiet-agent?pk='));
    // Under logLevel=error, INFO logs are suppressed, proving readiness did not depend on log parsing.
    expect(agentState.recentLogs.any((l) => l.contains('Metrics/Health listening')), isFalse);

    await supervisor.shutdown();
    expect(sigState.status, ProcessStatus.stopped);
    expect(agentState.status, ProcessStatus.stopped);

    final runDir = Directory(p.join(directory.path, 'run'));
    final leftover = runDir.existsSync()
        ? runDir.listSync().whereType<File>().where((f) => f.path.endsWith('.ready.json')).toList()
        : const <File>[];
    expect(leftover, isEmpty);
  }, skip: !File(agent).existsSync() || !File(signal).existsSync());

  test('v5.1 core binaries exit cleanly (code 0) on stdin EOF and remove ready file', () async {
    final directory = await Directory.systemTemp.createTemp('gateway_gui_stdin_eof_');
    addTearDown(() => directory.delete(recursive: true));

    final portProbe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = portProbe.port;
    await portProbe.close();

    final readyPath = p.join(directory.path, 'signal.ready.json');
    final proc = await Process.start(
      signal,
      ['-addr', '127.0.0.1:$port', '-dev', '-ready-file', readyPath, '-exit-on-stdin-eof'],
      environment: BinaryManager.coreEnvironment(
        profileSecrets: const {'SIGNAL_SECRET': 'stdin-eof-graceful-secret'},
      ),
      includeParentEnvironment: false,
      runInShell: false,
    );
    unawaited(proc.stdout.drain<void>());
    unawaited(proc.stderr.drain<void>());

    final deadline = Stopwatch()..start();
    while (!File(readyPath).existsSync() && deadline.elapsed < const Duration(seconds: 6)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(File(readyPath).existsSync(), isTrue);

    await proc.stdin.close();
    final exitCode = await proc.exitCode.timeout(const Duration(seconds: 6));
    expect(exitCode, 0);
    expect(File(readyPath).existsSync(), isFalse);

    // Verify agent binary also exits 0 on stdin EOF and removes its ready file.
    final agentReadyPath = p.join(directory.path, 'agent.ready.json');
    final agentProc = await Process.start(
      agent,
      [
        '-id',
        'eof-agent',
        '-signal',
        'ws://127.0.0.1:$port/ws',
        '-dir',
        directory.path,
        '-metrics-addr',
        '127.0.0.1:0',
        '-stun-servers',
        'none',
        '-ephemeral-identity',
        '-ready-file',
        agentReadyPath,
        '-exit-on-stdin-eof',
      ],
      environment: BinaryManager.coreEnvironment(
        profileSecrets: const {'ACCESS_SECRET': 'eof-visitor-secret'},
      ),
      includeParentEnvironment: false,
      runInShell: false,
    );
    unawaited(agentProc.stdout.drain<void>());
    unawaited(agentProc.stderr.drain<void>());

    final agentDeadline = Stopwatch()..start();
    while (!File(agentReadyPath).existsSync() &&
        agentDeadline.elapsed < const Duration(seconds: 6)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(File(agentReadyPath).existsSync(), isTrue);

    await agentProc.stdin.close();
    final agentExit = await agentProc.exitCode.timeout(const Duration(seconds: 6));
    expect(agentExit, 0);
    expect(File(agentReadyPath).existsSync(), isFalse);
  }, skip: !File(agent).existsSync() || !File(signal).existsSync());

  test('v5.1 -check preserves Startup hint under logLevel=error and tempReadyDir works when dataDirectory is null', () async {
    final manager = BinaryManager(await _preferences());
    await manager.setCustomAgentPath(agent);
    await manager.setCustomSignalPath(signal);
    final supervisor = ProcessSupervisor(manager); // dataDirectory == null
    addTearDown(supervisor.dispose);

    // Short signal_secret under logLevel=error must still surface clean error + Startup hint.
    final badAgent = AgentProfile(
      id: 'bad-secret-agent',
      name: 'Bad Secret',
      nodeId: 'bad-secret',
      mode: TunnelMode.target,
      target: 'http://127.0.0.1:8080',
      signalUrl: 'ws://127.0.0.1:8888/ws',
      signalSecret: 'short',
      accessSecret: 'visitor-pass',
      logLevel: 'error',
      logFormat: 'json',
    );
    final badStarted = await supervisor.startAgent(badAgent);
    expect(badStarted, isFalse);
    final badError = supervisor.getOrCreateState(badAgent.id).lastError ?? '';
    expect(badError, contains('SIGNAL_SECRET'));
    expect(badError, anyOf(contains('提示:'), contains('Hint:')));

    // Starting signal with dataDirectory == null allocates and cleans up tempReadyDir.
    final portProbe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = portProbe.port;
    await portProbe.close();
    final sigStarted = await supervisor.startSignalServer(
      SignalServerConfig(
        addr: '127.0.0.1:$port',
        signalSecret: 'temp-ready-dir-secret-1234',
        metricsAddr: '127.0.0.1:0',
      ),
    );
    expect(sigStarted, isTrue, reason: supervisor.getSignalState().lastError);
    expect(await supervisor.stopSignalServer(), isTrue);
    expect(supervisor.getSignalState().status, ProcessStatus.stopped);
  }, skip: !File(agent).existsSync() || !File(signal).existsSync());

  test('v5.1 _awaitReadyFile fails fast on malformed/mismatched ready payloads and cleans up synchronously', () async {
    final dir = Directory.systemTemp.createTempSync('webrtc_ready_failfast_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final payloadFile = File(p.join(dir.path, 'payload.txt'));
    final stubScript = File(p.join(dir.path, 'fake_core.sh'));
    await stubScript.writeAsString('''#!/bin/sh
role="\${FAKE_ROLE:-agent}"
for arg in "\$@"; do
  if [ "\$arg" = "-version" ]; then
    echo "webrtc-gateway-\$role v5.1.0"
    exit 0
  fi
  if [ "\$arg" = "-check" ]; then
    exit 0
  fi
done
ready=""
prev=""
for arg in "\$@"; do
  if [ "\$prev" = "-ready-file" ]; then
    ready="\$arg"
  fi
  prev="\$arg"
done
if [ -n "\$ready" ]; then
  sed "s/__PID__/\$\$/g" "${payloadFile.path}" > "\$ready"
fi
trap 'exit 0' TERM INT
while read -r _; do :; done
exit 0
''');
    await Process.run('chmod', ['755', stubScript.path]);

    final manager = BinaryManager(await _preferences());
    await manager.setCustomAgentPath(stubScript.path);
    await manager.setCustomSignalPath(stubScript.path);
    final supervisor = ProcessSupervisor(manager, dataDirectory: dir.path);
    addTearDown(supervisor.dispose);

    final agentCases = <String, String>{
      'oversized': '${'x' * 9000}\n',
      'wrong_pid': '{"component":"agent","version":"v5.1.0","pid":9999999,"node":"ff-node","pk_hash":"AbCdEfGhIjKlMnOpQrStUv","metrics_addr":"127.0.0.1:9100"}\n',
      'wrong_component': '{"component":"signal","version":"v5.1.0","pid":__PID__,"node":"ff-node","pk_hash":"AbCdEfGhIjKlMnOpQrStUv","metrics_addr":"127.0.0.1:9100"}\n',
      'wrong_node': '{"component":"agent","version":"v5.1.0","pid":__PID__,"node":"other-node","pk_hash":"AbCdEfGhIjKlMnOpQrStUv","metrics_addr":"127.0.0.1:9100"}\n',
      'non_string_version': '{"component":"agent","version":123,"pid":__PID__,"node":"ff-node","pk_hash":"AbCdEfGhIjKlMnOpQrStUv","metrics_addr":"127.0.0.1:9100"}\n',
      'corrupt_json': '{not-valid-json\n',
    };

    final runDir = Directory(p.join(dir.path, 'run'));
    for (final entry in agentCases.entries) {
      await payloadFile.writeAsString(entry.value);
      final profile = AgentProfile(
        id: 'ff_${entry.key}',
        name: 'FF ${entry.key}',
        nodeId: 'ff-node',
        mode: TunnelMode.target,
        target: 'http://127.0.0.1:8080',
        signalUrl: 'ws://127.0.0.1:8888/ws',
        accessSecret: 'visitor-pass',
      );
      final sw = Stopwatch()..start();
      final started = await supervisor.startAgent(profile);
      sw.stop();
      expect(started, isFalse, reason: 'case ${entry.key} must fail');
      expect(
        sw.elapsed,
        lessThan(const Duration(seconds: 4)),
        reason: 'case ${entry.key} must fail fast without hitting 8s timeout',
      );
      final err = supervisor.getOrCreateState(profile.id).lastError ?? '';
      expect(
        err,
        anyOf(contains('健康检查'), contains('healthy')),
        reason: 'case ${entry.key} must fail closed cleanly, got: $err',
      );
      if (runDir.existsSync()) {
        expect(
          runDir.listSync().where((e) => e.path.endsWith('.ready.json')),
          isEmpty,
          reason: 'case ${entry.key} must synchronously delete ready file',
        );
      }
    }

    // Signal with usesMetrics == true MUST also fail fast when ready file reports mismatched addr port.
    final signalStub = File(p.join(dir.path, 'fake_signal.sh'));
    await signalStub.writeAsString(
      (await stubScript.readAsString()).replaceFirst(
        'role="\${FAKE_ROLE:-agent}"',
        'role="signal"',
      ),
    );
    await Process.run('chmod', ['755', signalStub.path]);
    await manager.setCustomSignalPath(signalStub.path);

    final portProbe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final sigPort = portProbe.port;
    await portProbe.close();
    final wrongPort = sigPort == 65535 ? sigPort - 1 : sigPort + 1;

    await payloadFile.writeAsString(
      '{"component":"signal","version":"v5.1.0","pid":__PID__,"addr":"127.0.0.1:$wrongPort","tls":false,"metrics_addr":"127.0.0.1:9090"}\n',
    );
    final sigSw = Stopwatch()..start();
    final sigStarted = await supervisor.startSignalServer(
      SignalServerConfig(
        addr: '127.0.0.1:$sigPort',
        signalSecret: 'signal-failfast-secret-1234',
        metricsAddr: '127.0.0.1:9090',
      ),
    );
    sigSw.stop();
    expect(sigStarted, isFalse);
    expect(sigSw.elapsed, lessThan(const Duration(seconds: 4)));
    if (runDir.existsSync()) {
      expect(runDir.listSync().where((e) => e.path.endsWith('.ready.json')), isEmpty);
    }
  }, skip: Platform.isWindows);

  test(
    'v5.0.x core binary fallback omits v5.1 flags, uses legacy log readiness, and stops cleanly',
    () async {
      final dir = Directory.systemTemp.createTempSync('webrtc_v50_fallback_');
      addTearDown(() => dir.deleteSync(recursive: true));

      final healthServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => healthServer.close(force: true));
      healthServer.listen((req) {
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'status': 'ok', 'version': 'v5.0.2', 'node': 'legacy-node'}));
        unawaited(req.response.close());
      });

      final stubV50 = File(p.join(dir.path, 'fake_agent_v50.sh'));
      await stubV50.writeAsString('''#!/bin/sh
for arg in "\$@"; do
  case "\$arg" in
    -version)
      echo "webrtc-gateway-agent v5.0.2"
      exit 0
      ;;
    -ready-file|-exit-on-stdin-eof|-log-level|-log-format)
      echo "flag provided but not defined: \$arg" >&2
      exit 2
      ;;
  esac
done
for arg in "\$@"; do
  if [ "\$arg" = "-check" ]; then
    echo "Identity=pk:AbCdEfGhIjKlMnOpQrStUv" >&2
    exit 0
  fi
done
echo "[Agent] Metrics/Health listening on 127.0.0.1:${healthServer.port}" >&2
echo "[Agent] Pinned Portal URL: http://127.0.0.1:8888/#legacy-node?pk=AbCdEfGhIjKlMnOpQrStUv" >&2
trap 'exit 0' TERM INT
sleep 30 &
wait \$!
''');
      await Process.run('chmod', ['755', stubV50.path]);

      final manager = BinaryManager(await _preferences());
      await manager.setCustomAgentPath(stubV50.path);
      final supervisor = ProcessSupervisor(manager, dataDirectory: dir.path);
      addTearDown(supervisor.dispose);

      final profile = AgentProfile(
        id: 'legacy_v50',
        name: 'Legacy v5.0.2',
        nodeId: 'legacy-node',
        mode: TunnelMode.target,
        target: 'http://127.0.0.1:8080',
        signalUrl: 'ws://127.0.0.1:8888/ws',
        accessSecret: 'visitor-pass',
        logLevel: 'debug',
        logFormat: 'json',
      );
      final started = await supervisor.startAgent(profile);
      final state = supervisor.getOrCreateState(profile.id);
      expect(started, isTrue, reason: state.lastError);
      expect(state.metricsPort, healthServer.port);
      expect(state.lastKnownPkHash, 'AbCdEfGhIjKlMnOpQrStUv');
      expect(state.pinnedPortalUrl, 'http://127.0.0.1:8888/#legacy-node?pk=AbCdEfGhIjKlMnOpQrStUv');
      expect(await supervisor.stopAgent(profile.id), isTrue);
      expect(state.status, ProcessStatus.stopped);
    },
    skip: Platform.isWindows,
  );

  test('_ChildProcess._terminate escalates to SIGKILL after 6s timeout when child ignores stdin EOF and SIGTERM', () async {
    final dir = Directory.systemTemp.createTempSync('webrtc_sigkill_test_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final healthServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => healthServer.close(force: true));
    healthServer.listen((req) {
      req.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'status': 'ok', 'version': 'v5.1.0', 'node': 'stubborn-node'}));
      unawaited(req.response.close());
    });

    final stubStubborn = File(p.join(dir.path, 'fake_agent_stubborn.sh'));
    await stubStubborn.writeAsString('''#!/bin/sh
ready=""
prev=""
for arg in "\$@"; do
  if [ "\$prev" = "-ready-file" ]; then
    ready="\$arg"
  fi
  if [ "\$arg" = "-version" ]; then
    echo "webrtc-gateway-agent v5.1.0"
    exit 0
  fi
  if [ "\$arg" = "-check" ]; then
    exit 0
  fi
  prev="\$arg"
done
trap '' TERM
if [ -n "\$ready" ]; then
  printf '{"component":"agent","pid":%d,"version":"v5.1.0","node":"stubborn-node","pk_hash":"AbCdEfGhIjKlMnOpQrStUv","metrics_addr":"127.0.0.1:${healthServer.port}"}\n' "\$\$" > "\$ready"
fi
while :; do
  sleep 1
done
''');
    await Process.run('chmod', ['755', stubStubborn.path]);

    final manager = BinaryManager(await _preferences());
    await manager.setCustomAgentPath(stubStubborn.path);
    final supervisor = ProcessSupervisor(manager, dataDirectory: dir.path);
    addTearDown(supervisor.dispose);

    final profile = AgentProfile(
      id: 'stubborn_v51',
      name: 'Stubborn v5.1',
      nodeId: 'stubborn-node',
      mode: TunnelMode.target,
      target: 'http://127.0.0.1:8080',
      signalUrl: 'ws://127.0.0.1:8888/ws',
      accessSecret: 'visitor-pass',
    );
    final started = await supervisor.startAgent(profile);
    final state = supervisor.getOrCreateState(profile.id);
    expect(started, isTrue, reason: state.lastError);
    final pid = state.pid;
    expect(pid, isNotNull);

    final sw = Stopwatch()..start();
    expect(await supervisor.stopAgent(profile.id), isTrue);
    sw.stop();

    expect(state.status, ProcessStatus.stopped);
    // Must wait through the 6-second SIGTERM grace period before SIGKILL escalation.
    expect(sw.elapsed, greaterThanOrEqualTo(const Duration(seconds: 6)));
    expect(sw.elapsed, lessThan(const Duration(seconds: 12)));
    // Verify the OS process is actually gone (reaped, not still alive).
    final probe = Process.runSync('kill', ['-0', '$pid']);
    expect(probe.exitCode, isNot(0));
  }, skip: Platform.isWindows);

  test('P1-3: pending auto-restart backoff is tracked by hasActiveProcesses/hasPendingRestart, '
      'cancelled by stopAllAgents, and never revives a deleted profile', () async {
    final dir = Directory.systemTemp.createTempSync('webrtc_backoff_test_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final healthServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => healthServer.close(force: true));
    healthServer.listen((req) {
      req.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'status': 'ok', 'version': 'v5.0.2', 'node': 'crash-node'}));
      unawaited(req.response.close());
    });

    final launches = File(p.join(dir.path, 'launches.txt'));
    final crashingStub = File(p.join(dir.path, 'fake_crash_agent.sh'));
    await crashingStub.writeAsString('''#!/bin/sh
for arg in "\$@"; do
  if [ "\$arg" = "-version" ]; then
    echo "webrtc-gateway-agent v5.0.2"
    exit 0
  fi
  if [ "\$arg" = "-check" ]; then
    exit 0
  fi
done
echo run >> "${launches.path}"
echo "[Agent] Metrics/Health listening on 127.0.0.1:${healthServer.port}" >&2
sleep 0.25
exit 1
''');
    await Process.run('chmod', ['755', crashingStub.path]);

    final manager = BinaryManager(await _preferences());
    await manager.setCustomAgentPath(crashingStub.path);

    // Part A: stopAllAgents cancels pending backoff timer and clears state cleanly.
    final profileA = AgentProfile(
      id: 'backoff_a',
      name: 'Backoff A',
      nodeId: 'crash-node',
      allowPublic: true,
      autoRestart: true,
    );
    final supA = ProcessSupervisor(
      manager,
      dataDirectory: dir.path,
      restartBackoffs: const [Duration(seconds: 5)],
      resolveLatestProfile: (id) => id == profileA.id ? profileA : null,
    );
    addTearDown(supA.dispose);

    expect(await supA.startAgent(profileA), isTrue);
    final deadlineA = DateTime.now().add(const Duration(seconds: 3));
    while (!supA.hasPendingRestart(profileA.id) && DateTime.now().isBefore(deadlineA)) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    expect(supA.hasPendingRestart(profileA.id), isTrue);
    expect(supA.hasActiveProcesses, isTrue);

    await supA.stopAllAgents();
    expect(supA.hasPendingRestart(profileA.id), isFalse);
    expect(supA.hasActiveProcesses, isFalse);
    expect(supA.getOrCreateState(profileA.id).status, ProcessStatus.stopped);
    expect(supA.getOrCreateState(profileA.id).lastError, isNull);

    // Part B: deleting a profile during backoff aborts restart (zero ghost revival).
    await launches.writeAsString('');
    final profileB = AgentProfile(
      id: 'backoff_b',
      name: 'Backoff B',
      nodeId: 'crash-node',
      allowPublic: true,
      autoRestart: true,
    );
    final liveProfiles = <String, AgentProfile>{profileB.id: profileB};
    final supB = ProcessSupervisor(
      manager,
      dataDirectory: dir.path,
      restartBackoffs: const [Duration(milliseconds: 450)],
      resolveLatestProfile: (id) => liveProfiles[id],
    );
    addTearDown(supB.dispose);

    expect(await supB.startAgent(profileB), isTrue);
    final deadlineB = DateTime.now().add(const Duration(seconds: 3));
    while (!supB.hasPendingRestart(profileB.id) && DateTime.now().isBefore(deadlineB)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(supB.hasPendingRestart(profileB.id), isTrue);

    // Simulate deleting the profile while the backoff timer is armed.
    liveProfiles.remove(profileB.id);
    final clearDeadlineB = DateTime.now().add(const Duration(seconds: 3));
    while (supB.hasPendingRestart(profileB.id) && DateTime.now().isBefore(clearDeadlineB)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await Future<void>.delayed(const Duration(milliseconds: 150));

    expect(supB.hasPendingRestart(profileB.id), isFalse);
    expect(supB.isRunning(profileB.id), isFalse);
    expect(supB.hasActiveProcesses, isFalse);
    expect(supB.getOrCreateState(profileB.id).status, ProcessStatus.stopped);
    expect((await launches.readAsLines()).length, 1);
  }, skip: Platform.isWindows);
}
