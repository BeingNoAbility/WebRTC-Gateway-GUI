import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../core/i18n.dart';
import '../models/agent_profile.dart';
import '../models/runtime_state.dart';
import '../models/signal_profile.dart';
import 'binary_manager.dart';
import 'gateway_share_service.dart';

class _CoreOperation {
  final stopped = Completer<void>();
  final finished = Completer<void>();
  _ChildProcess? child;

  bool get isStopping => stopped.isCompleted;

  void ensureActive() {
    if (isStopping) throw const _StartCancelled();
  }

  Future<void> stop() async {
    if (!isStopping) stopped.complete();
    await child?.terminate();
    await finished.future;
  }
}

class _StartCancelled implements Exception {
  const _StartCancelled();
}

class _CoreSession extends _CoreOperation {
  final AgentRuntimeState state;
  final AgentProfile? agent;
  final SignalServerConfig? signal;
  String? binaryPath;
  bool ready = false;

  _CoreSession(this.state, {this.agent, this.signal});

  CoreRole get role => agent != null ? CoreRole.agent : CoreRole.signal;
}

class _ChildProcess {
  final Process process;
  final List<({Future<void> done, StreamSubscription<String> subscription})>
  _output;
  late final Future<int> exit = process.exitCode.then((code) {
    _exited = true;
    return code;
  });
  bool _exited = false;
  Future<void>? _termination;
  Future<void>? _drain;

  _ChildProcess(
    this.process, {
    void Function(String)? onStdout,
    void Function(String)? onStderr,
  }) : _output = [
         _read(process.stdout, onStdout),
         _read(process.stderr, onStderr),
       ];

  static ({Future<void> done, StreamSubscription<String> subscription}) _read(
    Stream<List<int>> stream,
    void Function(String)? onLine,
  ) {
    final done = Completer<void>();
    final subscription = stream
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(
          onLine,
          onDone: done.complete,
          onError: (Object _) => done.complete(),
          cancelOnError: true,
        );
    return (done: done.future, subscription: subscription);
  }

  Future<void> drainOutput() => _drain ??= _drainOutput();

  Future<void> _drainOutput() async {
    const grace = Duration(seconds: 1);
    try {
      await Future.wait([for (final part in _output) part.done]).timeout(grace);
    } on TimeoutException {
      // A custom core can spawn a child that retains its stdout/stderr handles.
      await Future.wait([
        for (final part in _output) part.subscription.cancel(),
      ]).timeout(grace, onTimeout: () => const []);
    }
  }

  Future<void> terminate() => _termination ??= _terminate();

  Future<void> _terminate() async {
    if (_exited) return;
    if (Platform.isWindows) {
      // Dart terminates Windows processes directly. It does not send SIGTERM.
      process.kill();
      await exit;
      return;
    }
    process.kill(ProcessSignal.sigterm);
    try {
      await exit.timeout(const Duration(seconds: 6));
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      // Keep ownership until the operating system confirms the child exited.
      await exit;
    }
  }
}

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

  static final _agentMetricsLine = RegExp(
    r'\[Agent\] Metrics/Health listening on 127\.0\.0\.1:(\d+)',
  );
  static final _signalMetricsLine = RegExp(
    r'\[Signal\] Metrics listening on 127\.0\.0\.1:(\d+)',
  );
  static final _pinnedPortalLine = RegExp(
    r'\[Agent\] Pinned Portal URL: (https?://[^\s"]+)',
  );
  static final _checkPkHashLine = RegExp(
    r'Identity=pk:([A-Za-z0-9_-]{22})\b',
  );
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
    if (_cachedGlobalLogs != null &&
        _cachedGlobalLogVersion == _globalLogVersion) {
      return _cachedGlobalLogs!;
    }
    _cachedGlobalLogVersion = _globalLogVersion;
    return _cachedGlobalLogs = List<GlobalLogEntry>.unmodifiable(_globalLogs);
  }

  Stream<String> get onStateChange => _stateChanges.stream;
  Stream<MapEntry<String, String>> get onLog => _logs.stream;

  AgentRuntimeState getOrCreateState(String profileId) => _states.putIfAbsent(
    profileId,
    () => AgentRuntimeState(profileId: profileId),
  );

  AgentRuntimeState getSignalState() => getOrCreateState(_signalId);

  bool isRunning(String profileId) =>
      _states[profileId]?.status == ProcessStatus.running;

  bool isSignalRunning() => isRunning(_signalId);

  bool get hasActiveProcesses => _sessions.isNotEmpty || _commands.isNotEmpty;

  AgentProfile? activeAgentProfile(String profileId) =>
      _sessions[profileId]?.agent;

  SignalServerConfig? get activeSignalConfig {
    final config = _sessions[_signalId]?.signal;
    return config == null ? null : SignalServerConfig.fromJson(config.toJson());
  }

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
  String resolveAgentStateFilePath(AgentProfile profile) =>
      _agentSnapshot(profile).stateFile;

  static List<String> buildAgentArgs(
    AgentProfile profile, {
    required int metricsPort,
  }) => [
    '-id',
    profile.nodeId,
    '-signal',
    profile.signalUrl,
    '-metrics-addr',
    '127.0.0.1:$metricsPort',
    '-max-streams',
    profile.maxStreams.toString(),
    ...switch (profile.mode) {
      TunnelMode.target => ['-target', profile.target],
      TunnelMode.dir => ['-dir', profile.dirPath],
      TunnelMode.file => ['-file', profile.filePath],
    },
    if (profile.allowPublic && profile.accessSecret.isEmpty) '-allow-public',
    if (profile.allowInsecureSignal) '-allow-insecure-signal',
    if (profile.forceRekey) '-force-rekey',
    if (profile.ephemeralIdentity)
      '-ephemeral-identity'
    else
      ..._option('-identity-key', profile.identityKey),
    ..._option('-state-file', profile.stateFile),
    ..._option('-portal-url', profile.resolvedPortalBaseUrl),
    if (profile.mode == TunnelMode.target) ...[
      if (profile.insecureTarget) '-insecure-target',
      ..._option('-sni', profile.sni),
      ..._option('-upstream-host', profile.upstreamHost),
    ] else ...[
      if (!profile.hideDotfiles) '-hide-dotfiles=false',
      if (profile.fileInlineActive) '-file-inline-active',
      if (profile.followSymlinks) '-follow-symlinks',
    ],
    if (!profile.iceMdns) '-ice-mdns=false',
    if (profile.crossOriginIsolated) '-cross-origin-isolated',
    ..._option('-stun-servers', profile.stunServers.join(',')),
    ..._option('-turn-url', profile.turnUrl),
    if (profile.turnUrl.isNotEmpty) ..._option('-turn-user', profile.turnUser),
  ];

  static List<String> buildSignalArgs(SignalServerConfig config) => [
    '-addr',
    config.addr,
    '-max-ip-conns',
    config.maxIpConns.toString(),
    '-max-ip-msgs',
    config.maxIpMsgs.toString(),
    ..._option('-static', config.staticDir),
    ..._option('-metrics-addr', _loopbackMetricsAddr(config.metricsAddr)),
    if (config.tlsAuto)
      '-tls-auto'
    else ...[
      ..._option('-tls-cert', config.tlsCert),
      ..._option('-tls-key', config.tlsKey),
    ],
    ..._option('-node-secrets-file', config.nodeSecretsFile),
    ..._option('-bound-keys-file', config.boundKeysFile),
    if (!config.dev) ...[
      ..._option('-portal-origin', config.portalOrigin),
      ..._option('-sandbox-origin', config.sandboxOrigin),
      if (config.allowSameSiteSandbox) '-allow-same-site-sandbox',
    ],
    ..._option('-trusted-proxies', config.trustedProxies),
    ..._option('-client-ip-header', config.clientIpHeader),
    if (config.dev) '-dev',
    if (config.allowAllOrigins) '-allow-all-origins',
    if (config.allowAnonymousAgents) '-allow-anonymous-agents',
    if (config.allowForceRekey != null)
      '-allow-force-rekey=${config.allowForceRekey}',
  ];

  static List<String> _option(String name, String value) =>
      value.isEmpty ? [] : [name, value];

  static String _loopbackMetricsAddr(String rawAddress) {
    final address = rawAddress.trim();
    if (address.isEmpty) return '';
    final match = RegExp(
      r'^(?:127\.0\.0\.1|localhost|\[::1\]|0\.0\.0\.0|\[::\])?:(\d+)$',
    ).firstMatch(address);
    final port = int.tryParse(match?.group(1) ?? '');
    if (port == null || port > 65535) {
      throw const FormatException('指标监听地址必须为本机地址，例如 127.0.0.1:9090');
    }
    return '127.0.0.1:$port';
  }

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
        : p.join(
            directory,
            'agents',
            sha256.convert(utf8.encode(profile.id)).toString(),
          );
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

  Future<bool> startAgent(
    AgentProfile profile, {
    bool isAutoRestart = false,
  }) async {
    final state = getOrCreateState(profile.id);
    if (profile.id == _signalId) return false;
    _cancelPendingRestart(profile.id);
    if (!isAutoRestart) {
      _restartAttempts.remove(profile.id);
    }
    return _start(_CoreSession(state, agent: _agentSnapshot(profile)));
  }

  Future<bool> startSignalServer(SignalServerConfig config) async {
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
    if (_shutdown != null ||
        _sessions.containsKey(id) ||
        _commands.containsKey(id)) {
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
      final signalUri = signal == null ? null : _signalHealthUri(signal);
      if (agent != null && agent.accessSecret.isEmpty && !agent.allowPublic) {
        throw FormatException(
          i18n.pick(
            '请设置访客访问密码或明确允许公开访问',
            'Set a visitor password or explicitly allow public access',
          ),
        );
      }
      if (agent != null) await _verifyIdentityStorage(agent);

      final args = agent != null
          ? buildAgentArgs(agent, metricsPort: 0)
          : buildSignalArgs(signal!);
      final secrets = _profileSecrets(agent, signal);
      final environment = BinaryManager.coreEnvironment(
        profileSecrets: secrets,
      );
      final redact = _redactor(secrets.values);

      final path = await _resolveCheckedBinary(
        session,
        session.role,
        profileOverride: agent?.customBinaryPath,
      );
      session.binaryPath = path;
      final checkOutput = ListQueue<String>(15);
      final check = await _spawn(
        session,
        path,
        ['-check', ...args],
        environment,
        onStderr: (line) {
          if (agent != null) {
            final pk = _checkPkHashLine.firstMatch(line)?.group(1);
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
        throw FormatException(
          checkOutput.isEmpty
              ? i18n.pick(
                  '核心配置检查失败（退出码 $checked）',
                  'Core config pre-flight check failed (exit code $checked)',
                )
              : checkOutput.last,
        );
      }

      if (signalUri != null) {
        await _verifyListenerAvailable(signalUri);
        session.ensureActive();
      }

      final metricsAddress = Completer<int>();
      final metricsPattern = agent != null
          ? _agentMetricsLine
          : _signalMetricsLine;
      final usesMetrics =
          agent != null || signal!.metricsAddr.trim().isNotEmpty;
      final sourceTag = agent?.nodeId ?? 'SIGNAL';
      void onLine(String line) {
        final port = int.tryParse(
          metricsPattern.firstMatch(line)?.group(1) ?? '',
        );
        if (usesMetrics &&
            !metricsAddress.isCompleted &&
            port != null &&
            port > 0) {
          metricsAddress.complete(port);
        }
        if (agent != null && state.pinnedPortalUrl == null) {
          final pin = _pinnedPortalLine.firstMatch(line)?.group(1);
          if (pin != null) {
            state.pinnedPortalUrl = pin;
            final pk = GatewayShareService.extractPkHash(pin);
            if (pk != null) state.lastKnownPkHash = pk;
            _stateChanges.add(id);
          }
        }
        _log(state, redact(line), sourceTag: sourceTag);
      }

      final child = await _spawn(
        session,
        path,
        args,
        environment,
        onStdout: onLine,
        onStderr: onLine,
      );
      state.pid = child.process.pid;
      _stateChanges.add(id);

      final ready = await Future.any([
        _awaitReadiness(
          session,
          metricsAddress: usesMetrics ? metricsAddress.future : null,
          signalUri: signalUri,
        ).timeout(_startupTimeout, onTimeout: () => false),
        child.exit.then((_) => false),
        session.stopped.future.then((_) => false),
      ]);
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

  static Future<void> _verifyIdentityStorage(AgentProfile profile) async {
    final key = profile.identityKey;
    final state = profile.stateFile;
    if (key.isEmpty || state.isEmpty) return;
    const error = FormatException('节点身份密钥和能力链接状态必须使用不同的文件');
    if (p.equals(key, state)) throw error;
    try {
      final resolved = await Future.wait([
        File(key).resolveSymbolicLinks(),
        File(state).resolveSymbolicLinks(),
      ]);
      if (await FileSystemEntity.identical(resolved[0], resolved[1])) {
        throw error;
      }
    } on FileSystemException catch (failure) {
      if (failure.osError?.errorCode != 2 &&
          !(Platform.isWindows && failure.osError?.errorCode == 3)) {
        rethrow;
      }
    }
  }

  Future<bool> _awaitReadiness(
    _CoreSession session, {
    required Future<int>? metricsAddress,
    required Uri? signalUri,
  }) async {
    final deadline = Stopwatch()..start();
    final metricsPort = metricsAddress == null
        ? null
        : await Future.any([
            metricsAddress,
            session.finished.future.then<int?>((_) => null),
          ]).timeout(_startupTimeout, onTimeout: () => null);
    if (metricsAddress != null && metricsPort == null) return false;
    // Upstream v5.0+ exposes /healthz on the loopback signal metrics listener too,
    // which avoids self-signed LAN TLS failures when `-tls-auto` binds a non-loopback IP.
    final uri = metricsPort != null
        ? Uri.http('127.0.0.1:$metricsPort', '/healthz')
        : signalUri!;
    while (!session.isStopping &&
        !session.finished.isCompleted &&
        deadline.elapsed < _startupTimeout) {
      if (await _isHealthy(uri, agent: session.agent)) {
        if (session.isStopping || session.finished.isCompleted) return false;
        session.state.metricsPort = metricsPort;
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    return false;
  }

  static Uri _signalHealthUri(SignalServerConfig config) {
    final address = config.addr.trim();
    final authority = RegExp(r'^(?:\[[^\]]+\]|[^:/?#@\s]*):(\d+)$')
        .firstMatch(address);
    final port = int.tryParse(authority?.group(1) ?? '');
    if (port == null || port < 1 || port > 65535) {
      throw const FormatException('信令服务必须使用有效且固定的监听端口');
    }
    final normalized = address.startsWith(':') ? '127.0.0.1$address' : address;
    final scheme = config.usesTls ? 'https' : 'http';
    final uri = Uri.tryParse('$scheme://$normalized/healthz');
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.path != '/healthz' ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException('信令服务必须使用有效且固定的监听端口');
    }
    return switch (uri.host) {
      '0.0.0.0' => uri.replace(host: '127.0.0.1'),
      '::' => uri.replace(host: '::1'),
      _ => uri,
    };
  }

  Future<void> _verifyListenerAvailable(Uri uri) async {
    final Socket socket;
    try {
      socket = await Socket.connect(uri.host, uri.port, timeout: _busyTimeout);
    } on SocketException {
      return;
    } on TimeoutException {
      return;
    }
    socket.destroy();
    throw FormatException('信令监听端口已被占用: ${uri.authority}');
  }

  Future<bool> _isHealthy(Uri uri, {AgentProfile? agent}) async {
    try {
      final request = await _healthClient.getUrl(uri).timeout(_busyTimeout);
      request.followRedirects = false;
      final response = await request.close().timeout(_busyTimeout);
      final body = StringBuffer();
      await response
          .transform(utf8.decoder)
          .forEach((chunk) {
            if (body.length + chunk.length > 4096) {
              throw const FormatException('Health response too large');
            }
            body.write(chunk);
          })
          .timeout(_busyTimeout);
      final data = jsonDecode(body.toString());
      if (data is! Map<String, dynamic> ||
          !BinaryManager.isCompatibleCoreVersion(data['version'] as String?)) {
        return false;
      }
      if (agent != null && data['node'] != agent.nodeId.trim().toLowerCase()) {
        return false;
      }
      return response.statusCode == HttpStatus.ok && data['status'] == 'ok' ||
          agent != null &&
              response.statusCode == HttpStatus.serviceUnavailable &&
              data['status'] == 'connecting';
    } catch (_) {
      return false;
    }
  }

  static Map<String, String> _profileSecrets(
    AgentProfile? agent,
    SignalServerConfig? signal,
  ) => {
    if (agent != null) ...{
      if (agent.signalSecret.isNotEmpty) 'SIGNAL_SECRET': agent.signalSecret,
      if (agent.accessSecret.isNotEmpty) 'ACCESS_SECRET': agent.accessSecret,
      if (agent.mode == TunnelMode.target && agent.proxy.isNotEmpty)
        'PROXY_URL': agent.proxy,
      if (agent.turnUrl.isNotEmpty && agent.turnPass.isNotEmpty)
        'TURN_PASS': agent.turnPass,
    },
    if (signal != null && signal.signalSecret.isNotEmpty)
      'SIGNAL_SECRET': signal.signalSecret,
  };

  static String Function(String) _redactor(Iterable<String> values) {
    final literals = {
      for (final value in values)
        if (value.length >= 4) ...[value, Uri.encodeComponent(value)],
    }.toList()..sort((a, b) => b.length.compareTo(a.length));
    return (line) {
      var redacted = line;
      for (final literal in literals) {
        redacted = redacted.replaceAll(literal, '***');
      }
      return redacted.length <= 4096 ? redacted : redacted.substring(0, 4096);
    };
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

  Future<String> _resolveCheckedBinary(
    _CoreOperation operation,
    CoreRole role, {
    String? profileOverride,
    String? liveBinaryPath,
  }) async {
    final path =
        liveBinaryPath ??
        (role == CoreRole.agent
            ? await _binaryManager.resolveAgentPath(profileOverride)
            : await _binaryManager.resolveSignalPath());
    operation.ensureActive();
    final info = await _binaryManager.inspectBinary(path, expectedRole: role);
    operation.ensureActive();
    if (!info.isValid) {
      throw FormatException(info.error ?? '核心文件无法运行: $path');
    }
    return path;
  }

  Future<_ChildProcess> _spawn(
    _CoreOperation operation,
    String path,
    List<String> args,
    Map<String, String> environment, {
    void Function(String)? onStdout,
    void Function(String)? onStderr,
  }) async {
    operation.ensureActive();
    final process = await Process.start(
      path,
      args,
      environment: environment,
      includeParentEnvironment: false,
      runInShell: false,
    );
    final child = _ChildProcess(
      process,
      onStdout: onStdout,
      onStderr: onStderr,
    );
    operation.child = child;
    operation.ensureActive();
    return child;
  }

  Future<int> _waitForExit(_ChildProcess child, Duration timeout) async {
    try {
      final code = await child.exit.timeout(timeout);
      await child.drainOutput();
      return code;
    } on TimeoutException {
      await child.terminate();
      await child.drainOutput();
      rethrow;
    }
  }

  Future<void> _observeExit(_CoreSession session, _ChildProcess child) async {
    final startedAt = session.state.startTime;
    final code = await child.exit;
    await child.drainOutput();
    final i18n = AppI18n();
    final shouldAutoRestart =
        !session.isStopping &&
        code != 0 &&
        _shutdown == null &&
        session.agent != null &&
        session.agent!.autoRestart;
    _finishSession(
      session,
      code == 0
          ? ''
          : i18n.pick('进程异常退出，退出码: $code', 'Process exited unexpectedly (code $code)'),
    );
    if (shouldAutoRestart) {
      _scheduleAutoRestart(session.agent!, code, startedAt: startedAt);
    }
  }

  void _scheduleAutoRestart(
    AgentProfile profile,
    int exitCode, {
    DateTime? startedAt,
  }) {
    final i18n = AppI18n();
    final id = profile.id;
    final state = getOrCreateState(id);
    if (startedAt != null &&
        DateTime.now().difference(startedAt) >= stableRunThreshold) {
      _restartAttempts[id] = 0;
    }
    final attempt = (_restartAttempts[id] ?? 0) + 1;
    if (attempt > restartBackoffs.length) {
      _log(
        state,
        i18n.pick(
          '[GUI] 已达到最大自动重启次数（${restartBackoffs.length} 次），停止自动重试。',
          '[GUI] Reached max auto-restart attempts (${restartBackoffs.length}); stopping retries.',
        ),
        sourceTag: profile.nodeId,
      );
      _stateChanges.add(id);
      return;
    }
    _restartAttempts[id] = attempt;
    final delay = restartBackoffs[attempt - 1];
    final delayLabel = delay.inSeconds >= 1
        ? '${delay.inSeconds}s'
        : '${delay.inMilliseconds}ms';
    final notice = i18n.pick(
      '进程异常退出（退出码 $exitCode），将在 $delayLabel 后自动重启（第 $attempt/${restartBackoffs.length} 次）',
      'Exited unexpectedly (code $exitCode); restarting in $delayLabel (attempt $attempt/${restartBackoffs.length})',
    );
    state.lastError = notice;
    _log(state, '[GUI] $notice', sourceTag: profile.nodeId);
    _stateChanges.add(id);
    _cancelPendingRestart(id);
    _restartTimers[id] = Timer(delay, () {
      _restartTimers.remove(id);
      if (_shutdown != null) return;
      final latest = resolveLatestProfile?.call(id) ?? profile;
      if (!latest.autoRestart) return;
      unawaited(startAgent(latest, isAutoRestart: true));
    });
  }

  void _finishSession(_CoreSession session, String error) {
    final state = session.state;
    final id = state.profileId;
    _sessions.remove(id);
    final stopped = session.isStopping || error.isEmpty;
    state
      ..status = stopped ? ProcessStatus.stopped : ProcessStatus.error
      ..pid = null
      ..metricsPort = null
      ..startTime = null
      ..pinnedPortalUrl = null
      ..lastError = stopped ? null : error;
    _stateChanges.add(id);
    session.finished.complete();
  }

  Future<bool> stopAgent(String profileId) async {
    if (profileId == _signalId) return false;
    _cancelPendingRestart(profileId);
    _restartAttempts.remove(profileId);
    await Future.wait([
      _stopSession(profileId),
      if (_commands[profileId] case final operation?) operation.stop(),
    ]);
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
    final ids = {..._sessions.keys, ..._commands.keys}..remove(_signalId);
    await Future.wait([for (final id in ids) stopAgent(id)]);
  }

  Future<void> stopAll() async {
    await Future.wait([stopAllAgents(), stopSignalServer()]);
  }

  Future<bool> probeSignalHealth(
    SignalServerConfig config, [
    String? customUrl,
  ]) async {
    try {
      if (customUrl != null && customUrl.isNotEmpty) {
        return await _isHealthy(Uri.parse(customUrl));
      }
      final liveMetricsPort = getSignalState().metricsPort;
      if (liveMetricsPort != null && liveMetricsPort > 0) {
        if (await _isHealthy(
          Uri.http('127.0.0.1:$liveMetricsPort', '/healthz'),
        )) {
          return true;
        }
      }
      final uri = _signalHealthUri(activeSignalConfig ?? config);
      return await _isHealthy(uri);
    } on FormatException {
      return false;
    }
  }

  Future<ProcessResult> runAgentCommand(
    AgentProfile profile,
    List<String> command,
  ) async {
    _validateCapabilityCommand(command);
    final id = profile.id;
    if (id == _signalId) throw ArgumentError('无效的节点标识');
    final live = _sessions[id];
    if (_shutdown != null ||
        _commands.containsKey(id) ||
        live != null && (!live.ready || live.isStopping)) {
      throw StateError('节点正在变更状态，请稍后重试');
    }

    final snapshot = live?.agent ?? _agentSnapshot(profile);
    if (snapshot.ephemeralIdentity) {
      throw StateError('临时身份模式 (-ephemeral-identity) 不支持签发或撤销持久化能力链接');
    }
    if (snapshot.nodeId != profile.nodeId ||
        snapshot.resolvedPortalBaseUrl != profile.resolvedPortalBaseUrl) {
      throw StateError('节点配置已变更，请重新打开分享窗口');
    }
    final operation = _CoreOperation();
    _commands[id] = operation;
    try {
      await _verifyIdentityStorage(snapshot);
      final path = await _resolveCheckedBinary(
        operation,
        CoreRole.agent,
        profileOverride: snapshot.customBinaryPath,
        liveBinaryPath: live?.binaryPath,
      );
      final stdout = StringBuffer();
      final stderr = StringBuffer();
      void append(StringBuffer target, String line) {
        if (target.length < 65536 && line.length < 65536) target.writeln(line);
      }

      final child = await _spawn(
        operation,
        path,
        [
          '-id',
          snapshot.nodeId,
          ..._option('-identity-key', snapshot.identityKey),
          ..._option('-state-file', snapshot.stateFile),
          ..._option('-portal-url', snapshot.resolvedPortalBaseUrl),
          ...command,
        ],
        BinaryManager.coreEnvironment(),
        onStdout: (line) => append(stdout, line),
        onStderr: (line) => append(stderr, line),
      );
      final code = await _waitForExit(child, _checkTimeout);
      operation.ensureActive();
      return ProcessResult(child.process.pid, code, '$stdout', '$stderr');
    } on _StartCancelled {
      throw StateError('链接命令已停止');
    } finally {
      await operation.child?.terminate();
      await operation.child?.drainOutput();
      _commands.remove(id);
      operation.finished.complete();
    }
  }

  static void _validateCapabilityCommand(List<String> args) {
    if (args.length < 2 ||
        !const ['-mint-link', '-revoke-cap'].contains(args.first) ||
        args[1].trim().isEmpty) {
      throw ArgumentError('缺少有效的能力链接命令');
    }
    if (args.first == '-revoke-cap' && args.length != 2) {
      throw ArgumentError('撤销命令只接收一个 JTI');
    }
    for (var i = 2; i < args.length; i++) {
      switch (args[i]) {
        case '-mint-readonly':
        case '-mint-readonly=true':
          break;
        case '-mint-path':
        case '-mint-max-conns':
          if (++i < args.length) break;
          throw ArgumentError('分享选项缺少参数');
        default:
          throw ArgumentError('无效的分享选项');
      }
    }
  }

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
