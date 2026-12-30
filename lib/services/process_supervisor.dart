import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/i18n.dart';
import '../core/log_line_parser.dart';
import '../core/validators.dart';
import '../models/agent_profile.dart';
import '../models/runtime_state.dart';
import '../models/signal_profile.dart';
import 'binary_manager.dart';
import 'gateway_share_service.dart';

part 'process_supervisor_helpers.dart';
part 'process_supervisor_lifecycle.dart';

class ProcessSupervisor {
  static const _signalId = '__signal__';
  static const _checkTimeout = Duration(seconds: 8);
  static const _startupTimeout = Duration(seconds: 8);
  static const _busyTimeout = Duration(milliseconds: 300);
  static const defaultRestartBackoffs = <Duration>[
    Duration(seconds: 3),
    Duration(seconds: 6),
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(seconds: 60),
  ];

  static final _pkHashPattern = RegExp(r'^[A-Za-z0-9_-]{22}$');
  static const int maxGlobalLogs = 2000;

  final BinaryManager _binaryManager;
  final String? dataDirectory;
  final List<Duration> restartBackoffs;
  final Duration stableRunThreshold;
  final AgentProfile? Function(String profileId)? resolveLatestProfile;
  final _states = <String, AgentRuntimeState>{};
  final _sessions = <String, _CoreSession>{};
  final _commands = <String, _CoreOperation>{};
  final _restartTimers = <String, Timer>{};
  final _restartAttempts = <String, int>{};
  final _globalLogs = ListQueue<GlobalLogEntry>();
  List<GlobalLogEntry>? _cachedGlobalLogs;
  int _globalLogVersion = 0;
  int _cachedGlobalLogVersion = -1;
  final _stateChanges = StreamController<String>.broadcast();
  final _logs = StreamController<MapEntry<String, String>>.broadcast();
  final HttpClient _healthClient = HttpClient()
    ..findProxy = ((_) => 'DIRECT')
    ..connectionTimeout = const Duration(milliseconds: 350)
    ..badCertificateCallback = ((_, host, _) =>
        host == '127.0.0.1' || host == 'localhost' || host == '::1');

  Future<void>? _shutdown;
  Future<void>? _disposal;

  ProcessSupervisor(
    this._binaryManager, {
    this.dataDirectory,
    this.restartBackoffs = defaultRestartBackoffs,
    this.stableRunThreshold = const Duration(seconds: 60),
    this.resolveLatestProfile,
  });

  int get globalLogVersion => _globalLogVersion;

  List<GlobalLogEntry> get globalLogs {
    if (_cachedGlobalLogs != null && _cachedGlobalLogVersion == _globalLogVersion) {
      return _cachedGlobalLogs!;
    }
    _cachedGlobalLogVersion = _globalLogVersion;
    return _cachedGlobalLogs = List<GlobalLogEntry>.unmodifiable(_globalLogs);
  }

  Stream<String> get onStateChange => _stateChanges.stream;
  Stream<MapEntry<String, String>> get onLog => _logs.stream;

  AgentRuntimeState getOrCreateState(String profileId) =>
      _states.putIfAbsent(profileId, () => AgentRuntimeState(profileId: profileId));

  AgentRuntimeState getSignalState() => getOrCreateState(_signalId);

  bool isRunning(String profileId) => _states[profileId]?.status == ProcessStatus.running;

  bool isSignalRunning() => isRunning(_signalId);

  bool get hasActiveProcesses =>
      _sessions.isNotEmpty || _commands.isNotEmpty || _restartTimers.isNotEmpty;

  bool hasPendingRestart(String id) => _restartTimers.containsKey(id);

  AgentProfile? activeAgentProfile(String profileId) => _sessions[profileId]?.agent;

  SignalServerConfig? get activeSignalConfig {
    final config = _sessions[_signalId]?.signal;
    return config == null ? null : SignalServerConfig.fromJson(config.toJson());
  }

  /// Resets a stale [ProcessStatus.error] state on an idle agent profile.
  void clearProfileError(String id) {
    if (id == _signalId) return;
    _clearErrorFor(id);
  }

  /// Resets a stale [ProcessStatus.error] state on an idle signal server.
  void clearSignalError() => _clearErrorFor(_signalId);

  void _clearErrorFor(String id) {
    if (_sessions.containsKey(id) ||
        _commands.containsKey(id) ||
        hasPendingRestart(id) ||
        isRunning(id)) {
      return;
    }
    final state = _states[id];
    if (state == null || state.status != ProcessStatus.error) return;
    state
      ..status = ProcessStatus.stopped
      ..lastError = null;
    if (!_stateChanges.isClosed) _stateChanges.add(id);
  }

  @visibleForTesting
  static String Function(String) createRedactor(Map<String, String> secrets) => _redactor(secrets);

  void clearLogs([String? profileId]) {
    if (profileId == null) {
      for (final state in _states.values) {
        state.clearLogs();
      }
      _globalLogs.clear();
      _globalLogVersion++;
    } else {
      _states[profileId]?.clearLogs();
      _globalLogs.removeWhere((e) => e.sourceId == profileId);
      _globalLogVersion++;
    }
  }

  /// Resolves the effective capability revocation `<state_file>` path for [profile],
  /// matching the exact snapshot path passed to the `agent` binary.
  String resolveAgentStateFilePath(AgentProfile profile) => _agentSnapshot(profile).stateFile;

  static List<String> buildAgentArgs(
    AgentProfile profile, {
    required int metricsPort,
    bool includeV51LogFlags = false,
    bool includeLogLevel = true,
    String? readyFile,
    bool exitOnStdinEof = false,
  }) => _buildAgentArgsImpl(
    profile,
    metricsPort: metricsPort,
    includeV51LogFlags: includeV51LogFlags,
    includeLogLevel: includeLogLevel,
    readyFile: readyFile,
    exitOnStdinEof: exitOnStdinEof,
  );

  static List<String> buildSignalArgs(
    SignalServerConfig config, {
    bool includeV51LogFlags = false,
    bool includeLogLevel = true,
    String? readyFile,
    bool exitOnStdinEof = false,
  }) => _buildSignalArgsImpl(
    config,
    includeV51LogFlags: includeV51LogFlags,
    includeLogLevel: includeLogLevel,
    readyFile: readyFile,
    exitOnStdinEof: exitOnStdinEof,
  );

  AgentProfile _agentSnapshot(AgentProfile profile) {
    final state = profile.stateFile.trim();
    if (profile.ephemeralIdentity) {
      return profile.copyWith(
        identityKey: '',
        stateFile: state.isNotEmpty ? p.normalize(p.absolute(state)) : '',
      );
    }
    final directory = dataDirectory;
    final profileDir = directory == null
        ? null
        : p.join(directory, 'agents', sha256.convert(utf8.encode(profile.id)).toString());
    final identity = profile.identityKey.trim();
    final identityPath = identity.isNotEmpty
        ? p.normalize(p.absolute(identity))
        : profileDir == null
        ? ''
        : p.absolute(p.join(profileDir, 'identity.pem'));
    return profile.copyWith(
      identityKey: identityPath,
      stateFile: state.isNotEmpty
          ? p.normalize(p.absolute(state))
          : identityPath.isEmpty
          ? ''
          : '$identityPath.state.json',
    );
  }

  void _cancelPendingRestart(String profileId) {
    _restartTimers.remove(profileId)?.cancel();
  }

  Future<bool> startAgent(AgentProfile profile, {bool isAutoRestart = false}) async {
    final state = getOrCreateState(profile.id);
    if (profile.id == _signalId) return false;
    _cancelPendingRestart(profile.id);
    if (!isAutoRestart) {
      _restartAttempts.remove(profile.id);
    }
    return _start(_CoreSession(state, agent: _agentSnapshot(profile)));
  }

  Future<bool> startSignalServer(SignalServerConfig config) {
    final snapshot = SignalServerConfig.fromJson(config.toJson());
    final directory = dataDirectory;
    if (snapshot.boundKeysFile.isEmpty && directory != null) {
      snapshot.boundKeysFile = p.absolute(p.join(directory, 'bound-keys.json'));
    }
    return _start(_CoreSession(getSignalState(), signal: snapshot));
  }

  Future<bool> _start(_CoreSession session) async {
    final state = session.state;
    final id = state.profileId;
    if (_shutdown != null || _sessions.containsKey(id) || _commands.containsKey(id)) {
      return false;
    }
    _sessions[id] = session;
    state.generation++;
    state
      ..status = ProcessStatus.starting
      ..lastError = null
      ..pinnedPortalUrl = null;
    _stateChanges.add(id);

    final i18n = AppI18n();
    var error = '';
    try {
      final agent = session.agent;
      final signal = session.signal;
      if (signal != null) {
        final draftErr = GatewayValidators.validateSignalConfigDraft(signal, i18n: i18n);
        if (draftErr != null) throw FormatException(draftErr.message);
        _loopbackMetricsAddr(signal.metricsAddr);
      }
      final signalUri = signal == null ? null : _signalHealthUri(signal);
      final logLevelErr = GatewayValidators.validateLogLevel(
        agent?.logLevel ?? signal!.logLevel,
        i18n: i18n,
      );
      if (logLevelErr != null) throw FormatException(logLevelErr);
      final logFormatErr = GatewayValidators.validateLogFormat(
        agent?.logFormat ?? signal!.logFormat,
        i18n: i18n,
      );
      if (logFormatErr != null) throw FormatException(logFormatErr);
      if (agent != null && agent.accessSecret.isEmpty && !agent.allowPublic) {
        throw FormatException(
          i18n.pick(
            '请设置访客访问密码或明确允许公开访问',
            'Set a visitor password or explicitly allow public access',
          ),
        );
      }
      if (agent != null) await _verifyIdentityStorage(agent);

      final secrets = _profileSecrets(agent, signal);
      final environment = BinaryManager.coreEnvironment(profileSecrets: secrets);
      final redact = _redactor(secrets);

      final binaryInfo = await _resolveCheckedBinary(
        session,
        session.role,
        profileOverride: agent?.customBinaryPath,
      );
      final path = binaryInfo.path;
      session.binaryPath = path;

      // Omit -log-level during -check so upstream INFO-level `Startup hint`
      // and `Config check OK` (with identity=pk:...) are never silenced.
      final checkArgs = agent != null
          ? buildAgentArgs(
              agent,
              metricsPort: 0,
              includeV51LogFlags: binaryInfo.supportsV51,
              includeLogLevel: false,
            )
          : buildSignalArgs(
              signal!,
              includeV51LogFlags: binaryInfo.supportsV51,
              includeLogLevel: false,
            );
      final checkOutput = ListQueue<String>(15);
      final check = await _spawn(
        session,
        path,
        ['-check', ...checkArgs],
        environment,
        onStderr: (line) {
          if (agent != null) {
            final pk = LogLineParser.extractPkHashFromCheckLine(line);
            if (pk != null) state.lastKnownPkHash = pk;
          }
          if (checkOutput.length == 15) checkOutput.removeFirst();
          checkOutput.addLast(redact(line));
        },
      );
      final checked = await _waitForExit(check, _checkTimeout);
      session.child = null;
      session.ensureActive();
      if (checked != 0) {
        for (final line in checkOutput) {
          _log(state, line, sourceTag: agent?.nodeId ?? 'SIGNAL');
        }
        final summary = LogLineParser.extractFailureSummary(checkOutput, i18n: i18n);
        throw FormatException(
          summary ??
              i18n.pick(
                '核心配置检查失败（退出码 $checked）',
                'Core config pre-flight check failed (exit code $checked)',
              ),
        );
      }

      if (signalUri != null) {
        await _verifyListenerAvailable(signalUri);
        session.ensureActive();
      }

      final usesMetrics = agent != null || signal!.metricsAddr.trim().isNotEmpty;
      final sourceTag = agent?.nodeId ?? 'SIGNAL';

      late final _ChildProcess child;
      late final bool ready;

      if (binaryInfo.supportsV51) {
        final readyPath = await _allocateReadyFile(session);
        session.readyFilePath = readyPath;
        session.ensureActive();
        final daemonArgs = agent != null
            ? buildAgentArgs(
                agent,
                metricsPort: 0,
                includeV51LogFlags: true,
                includeLogLevel: true,
                readyFile: readyPath,
                exitOnStdinEof: true,
              )
            : buildSignalArgs(
                signal!,
                includeV51LogFlags: true,
                includeLogLevel: true,
                readyFile: readyPath,
                exitOnStdinEof: true,
              );
        void onLine(String line) {
          _log(state, redact(line), sourceTag: sourceTag);
        }

        child = await _spawn(
          session,
          path,
          daemonArgs,
          environment,
          exitOnStdinEof: true,
          onStdout: onLine,
          onStderr: onLine,
        );
        state.pid = child.process.pid;
        _stateChanges.add(id);

        var readinessCancelled = false;
        ready = await Future.any([
          _awaitV51Readiness(
            session,
            child,
            readyFilePath: readyPath,
            usesMetrics: usesMetrics,
            signalUri: signalUri,
            isCancelled: () => readinessCancelled,
          ).timeout(_startupTimeout, onTimeout: () => false),
          child.exit.then((_) => false),
          session.stopped.future.then((_) => false),
        ]);
        readinessCancelled = true;
      } else {
        final legacyArgs = agent != null
            ? buildAgentArgs(agent, metricsPort: 0)
            : buildSignalArgs(signal!);
        final metricsAddress = Completer<int>();
        void onLine(String line) {
          final port = agent != null
              ? LogLineParser.extractLegacyAgentMetricsPort(line)
              : LogLineParser.extractLegacySignalMetricsPort(line);
          if (usesMetrics && !metricsAddress.isCompleted && port != null) {
            metricsAddress.complete(port);
          }
          if (agent != null && state.pinnedPortalUrl == null) {
            final pin = LogLineParser.extractLegacyPinnedPortalUrl(line);
            if (pin != null) {
              state.pinnedPortalUrl = pin;
              final pk = GatewayShareService.extractPkHash(pin);
              if (pk != null) state.lastKnownPkHash = pk;
              _stateChanges.add(id);
            }
          }
          _log(state, redact(line), sourceTag: sourceTag);
        }

        child = await _spawn(
          session,
          path,
          legacyArgs,
          environment,
          onStdout: onLine,
          onStderr: onLine,
        );
        state.pid = child.process.pid;
        _stateChanges.add(id);

        var readinessCancelled = false;
        ready = await Future.any([
          _awaitReadiness(
            session,
            child,
            metricsAddress: usesMetrics ? metricsAddress.future : null,
            signalUri: signalUri,
            isCancelled: () => readinessCancelled,
          ).timeout(_startupTimeout, onTimeout: () => false),
          child.exit.then((_) => false),
          session.stopped.future.then((_) => false),
        ]);
        readinessCancelled = true;
      }

      session.ensureActive();
      if (!ready) {
        throw FormatException(
          i18n.pick(
            '核心未能启动并提供健康检查端点，请查看进程日志',
            'Core failed to start or become healthy; check process logs',
          ),
        );
      }
      state
        ..status = ProcessStatus.running
        ..startTime = DateTime.now();
      session.ready = true;
      _stateChanges.add(id);
      unawaited(_observeExit(session, child));
      return true;
    } on _StartCancelled {
      // Stop owns the exit result.
    } on FormatException catch (failure) {
      error = failure.message;
    } on TimeoutException {
      error = i18n.pick('核心配置检查超时', 'Core config check timed out');
    } catch (_) {
      error = i18n.pick(
        '启动核心失败，请检查可执行文件和运行目录',
        'Failed to start core binary; check executable path and working directory',
      );
    } finally {
      if (!session.ready) {
        await session.child?.terminate();
        await session.child?.drainOutput();
        _finishSession(session, error);
      }
    }
    return false;
  }

  void _log(AgentRuntimeState state, String line, {String? sourceTag}) {
    state.addLog(line);
    if (_globalLogs.length >= maxGlobalLogs) {
      _globalLogs.removeFirst();
    }
    _globalLogs.addLast(
      GlobalLogEntry(
        timestamp: DateTime.now(),
        sourceId: state.profileId,
        sourceTag: sourceTag ?? (state.profileId == _signalId ? 'SIGNAL' : state.profileId),
        line: line,
      ),
    );
    _globalLogVersion++;
    _logs.add(MapEntry(state.profileId, line));
  }

  Future<bool> stopAgent(String profileId) async {
    if (profileId == _signalId) return false;
    final hadPendingRestart = _restartTimers.containsKey(profileId);
    _cancelPendingRestart(profileId);
    _restartAttempts.remove(profileId);
    await Future.wait([
      _stopSession(profileId),
      if (_commands[profileId] case final operation?) operation.stop(),
    ]);
    if (hadPendingRestart && !_sessions.containsKey(profileId)) {
      final state = _states[profileId];
      if (state != null) {
        state
          ..status = ProcessStatus.stopped
          ..lastError = null;
        _stateChanges.add(profileId);
      }
    }
    return true;
  }

  Future<bool> stopSignalServer() => _stopSession(_signalId);

  Future<bool> _stopSession(String id) async {
    final session = _sessions[id];
    if (session == null) return true;
    session.state.status = ProcessStatus.stopping;
    _stateChanges.add(id);
    await session.stop();
    return true;
  }

  Future<void> stopAllAgents() async {
    final ids = {..._sessions.keys, ..._commands.keys, ..._restartTimers.keys}..remove(_signalId);
    await Future.wait([for (final id in ids) stopAgent(id)]);
    _restartAttempts.removeWhere((id, _) => id != _signalId);
  }

  Future<void> stopAll() async {
    await Future.wait([stopAllAgents(), stopSignalServer()]);
  }

  Future<bool> probeSignalHealth(SignalServerConfig config, [String? customUrl]) async {
    try {
      if (customUrl != null && customUrl.isNotEmpty) {
        return (await _isHealthy(Uri.parse(customUrl))).healthy;
      }
      final liveMetricsPort = getSignalState().metricsPort;
      if (liveMetricsPort != null && liveMetricsPort > 0) {
        if ((await _isHealthy(Uri.http('127.0.0.1:$liveMetricsPort', '/healthz'))).healthy) {
          return true;
        }
      }
      final uri = _signalHealthUri(activeSignalConfig ?? config);
      return (await _isHealthy(uri)).healthy;
    } on FormatException {
      return false;
    }
  }

  Future<ProcessResult> runAgentCommand(AgentProfile profile, List<String> command) =>
      _runAgentCommandImpl(profile, command);

  Future<void> shutdown() => _shutdown ??= () async {
    for (final timer in _restartTimers.values) {
      timer.cancel();
    }
    _restartTimers.clear();
    _restartAttempts.clear();
    await stopAll();
  }();

  Future<void> dispose() => _disposal ??= _dispose();

  Future<void> _dispose() async {
    await shutdown();
    _healthClient.close(force: true);
    await _stateChanges.close();
    await _logs.close();
  }
}
