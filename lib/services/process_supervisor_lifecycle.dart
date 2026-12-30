part of 'process_supervisor.dart';

extension _ProcessSupervisorLifecycle on ProcessSupervisor {
  Future<String> _allocateReadyFile(_CoreSession session) async {
    final nonce = _randomHexNonce(16);
    final safeId = session.state.profileId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final baseDir = dataDirectory;
    if (baseDir != null && baseDir.trim().isNotEmpty) {
      final runDir = Directory(p.join(baseDir, 'run'));
      await runDir.create(recursive: true);
      if (!Platform.isWindows) {
        try {
          await Process.run('chmod', ['700', runDir.path]);
        } catch (_) {}
      }
      return p.join(runDir.path, '${safeId}_g${session.state.generation}_$nonce.ready.json');
    }
    final tempDir = await Directory.systemTemp.createTemp('webrtc_gw_run_');
    session.tempReadyDir = tempDir;
    if (!Platform.isWindows) {
      try {
        await Process.run('chmod', ['700', tempDir.path]);
      } catch (_) {}
    }
    return p.join(tempDir.path, 'ready_$nonce.json');
  }

  Future<({int? metricsPort, String? pkHash})?> _awaitReadyFile(
    _CoreSession session,
    _ChildProcess child,
    String path,
    Stopwatch deadline, {
    required bool usesMetrics,
    required Uri? signalUri,
    required bool Function() isCancelled,
  }) async {
    final expectedComponent = session.agent != null ? 'agent' : 'signal';
    while (!session.isStopping &&
        !session.finished.isCompleted &&
        !child.hasExited &&
        !isCancelled() &&
        deadline.elapsed < ProcessSupervisor._startupTimeout) {
      final file = File(path);
      if (!file.existsSync()) {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        continue;
      }
      final int length;
      try {
        length = file.lengthSync();
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        continue;
      }
      if (length == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        continue;
      }
      if (length > 8192) return null;

      final String raw;
      try {
        raw = file.readAsStringSync();
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        continue;
      }

      final Object? decoded;
      try {
        decoded = jsonDecode(raw);
      } on FormatException {
        if (raw.endsWith('\n')) return null;
        await Future<void>.delayed(const Duration(milliseconds: 60));
        continue;
      }
      if (decoded is! Map<String, dynamic>) return null;

      // Strict Fail-Closed identity verification of the readiness payload.
      if (decoded['component'] != expectedComponent) return null;
      if (decoded['pid'] != child.process.pid) return null;
      final version = decoded['version'];
      if (version is! String || !BinaryManager.isCompatibleCoreVersion(version)) {
        return null;
      }

      if (session.agent != null) {
        final expectedNode = session.agent!.nodeId.trim().toLowerCase();
        if (decoded['node'] != expectedNode) return null;
        final pkHash = decoded['pk_hash'];
        if (pkHash is! String || !ProcessSupervisor._pkHashPattern.hasMatch(pkHash)) return null;
        final metricsAddr = decoded['metrics_addr'];
        if (metricsAddr is! String) return null;
        final parsedMetrics = GatewayValidators.parseListenAddr(metricsAddr);
        if (parsedMetrics == null || parsedMetrics.port <= 0) return null;
        return (metricsPort: parsedMetrics.port, pkHash: pkHash);
      } else {
        final boundAddr = decoded['addr'];
        if (boundAddr is! String) return null;
        final parsedBound = GatewayValidators.parseListenAddr(boundAddr);
        if (parsedBound == null || parsedBound.port != signalUri!.port) {
          return null;
        }
        final metricsAddr = decoded['metrics_addr'];
        if (metricsAddr is! String) return null;
        if (usesMetrics) {
          if (metricsAddr.isEmpty) return null;
          final parsedMetrics = GatewayValidators.parseListenAddr(metricsAddr);
          if (parsedMetrics == null || parsedMetrics.port <= 0) return null;
          return (metricsPort: parsedMetrics.port, pkHash: null);
        } else {
          if (metricsAddr.isNotEmpty) return null;
          return (metricsPort: null, pkHash: null);
        }
      }
    }
    return null;
  }

  Future<bool> _pollHealthUntilReady(
    _CoreSession session,
    _ChildProcess child,
    Stopwatch deadline, {
    required int? metricsPort,
    required Uri? signalUri,
    required bool Function() isCancelled,
    String? readyPkHash,
    Duration pollInterval = const Duration(milliseconds: 90),
  }) async {
    // Upstream v5.0+ exposes /healthz on the loopback signal metrics listener too,
    // which avoids self-signed LAN TLS failures when `-tls-auto` binds a non-loopback IP.
    final uri = metricsPort != null ? Uri.http('127.0.0.1:$metricsPort', '/healthz') : signalUri!;
    while (!session.isStopping &&
        !session.finished.isCompleted &&
        !child.hasExited &&
        !isCancelled() &&
        deadline.elapsed < ProcessSupervisor._startupTimeout) {
      final health = await _isHealthy(uri, agent: session.agent);
      if (health.healthy) {
        if (session.isStopping || session.finished.isCompleted || isCancelled()) {
          return false;
        }
        session.state.metricsPort = metricsPort;
        final effectivePk = readyPkHash ?? health.pkHash;
        if (session.agent != null &&
            effectivePk != null &&
            (readyPkHash != null || session.state.pinnedPortalUrl == null)) {
          session.state.lastKnownPkHash = effectivePk;
          session.state.pinnedPortalUrl = GatewayShareService.pinnedUrlFromPkHash(
            session.agent!,
            effectivePk,
          );
        }
        return true;
      }
      await Future<void>.delayed(pollInterval);
    }
    return false;
  }

  Future<bool> _awaitV51Readiness(
    _CoreSession session,
    _ChildProcess child, {
    required String readyFilePath,
    required bool usesMetrics,
    required Uri? signalUri,
    required bool Function() isCancelled,
  }) async {
    final deadline = Stopwatch()..start();
    final readyData = await _awaitReadyFile(
      session,
      child,
      readyFilePath,
      deadline,
      usesMetrics: usesMetrics,
      signalUri: signalUri,
      isCancelled: isCancelled,
    );
    if (readyData == null) return false;

    // Two-phase readiness: WriteReadyFile precedes `go httpSrv.Serve(ln)`,
    // so poll /healthz within the remaining deadline window.
    return _pollHealthUntilReady(
      session,
      child,
      deadline,
      metricsPort: readyData.metricsPort,
      signalUri: signalUri,
      isCancelled: isCancelled,
      readyPkHash: readyData.pkHash,
      pollInterval: const Duration(milliseconds: 90),
    );
  }

  Future<bool> _awaitReadiness(
    _CoreSession session,
    _ChildProcess child, {
    required Future<int>? metricsAddress,
    required Uri? signalUri,
    required bool Function() isCancelled,
  }) async {
    final deadline = Stopwatch()..start();
    final metricsPort = metricsAddress == null
        ? null
        : await Future.any([
            metricsAddress,
            child.exit.then<int?>((_) => null),
            session.stopped.future.then<int?>((_) => null),
            session.finished.future.then<int?>((_) => null),
          ]).timeout(ProcessSupervisor._startupTimeout, onTimeout: () => null);
    if (metricsAddress != null && metricsPort == null) return false;
    return _pollHealthUntilReady(
      session,
      child,
      deadline,
      metricsPort: metricsPort,
      signalUri: signalUri,
      isCancelled: isCancelled,
      pollInterval: const Duration(milliseconds: 120),
    );
  }

  Future<void> _verifyListenerAvailable(Uri uri) async {
    final Socket socket;
    try {
      socket = await Socket.connect(uri.host, uri.port, timeout: ProcessSupervisor._busyTimeout);
    } on SocketException {
      return;
    } on TimeoutException {
      return;
    }
    socket.destroy();
    throw FormatException(
      AppI18n().pick(
        '信令监听端口已被占用: ${uri.authority}',
        'Signal listening port is already in use: ${uri.authority}',
      ),
    );
  }

  Future<({bool healthy, String? pkHash})> _isHealthy(Uri uri, {AgentProfile? agent}) async {
    try {
      final request = await _healthClient.getUrl(uri).timeout(ProcessSupervisor._busyTimeout);
      request.followRedirects = false;
      final response = await request.close().timeout(ProcessSupervisor._busyTimeout);
      final body = StringBuffer();
      await response
          .transform(utf8.decoder)
          .forEach((chunk) {
            if (body.length + chunk.length > 4096) {
              throw const FormatException('Health response too large');
            }
            body.write(chunk);
          })
          .timeout(ProcessSupervisor._busyTimeout);
      final data = jsonDecode(body.toString());
      if (data is! Map<String, dynamic>) {
        return (healthy: false, pkHash: null);
      }
      final version = data['version'];
      if (version is! String || !BinaryManager.isCompatibleCoreVersion(version)) {
        return (healthy: false, pkHash: null);
      }
      if (agent != null && data['node'] != agent.nodeId.trim().toLowerCase()) {
        return (healthy: false, pkHash: null);
      }
      final healthy =
          response.statusCode == HttpStatus.ok && data['status'] == 'ok' ||
          agent != null &&
              response.statusCode == HttpStatus.serviceUnavailable &&
              data['status'] == 'connecting';
      if (!healthy) return (healthy: false, pkHash: null);
      final rawPk = data['pk_hash'];
      final pkHash = rawPk is String && ProcessSupervisor._pkHashPattern.hasMatch(rawPk)
          ? rawPk
          : null;
      return (healthy: true, pkHash: pkHash);
    } catch (_) {
      return (healthy: false, pkHash: null);
    }
  }

  Future<BinaryInfo> _resolveCheckedBinary(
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
      throw FormatException(
        info.error ?? AppI18n().pick('核心文件无法运行: $path', 'Core binary cannot run: $path'),
      );
    }
    return info;
  }

  Future<_ChildProcess> _spawn(
    _CoreOperation operation,
    String path,
    List<String> args,
    Map<String, String> environment, {
    bool exitOnStdinEof = false,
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
      exitOnStdinEof: exitOnStdinEof,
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
      code == 0 ? '' : i18n.pick('进程异常退出，退出码: $code', 'Process exited unexpectedly (code $code)'),
    );
    if (shouldAutoRestart) {
      _scheduleAutoRestart(session.agent!, code, startedAt: startedAt);
    }
  }

  void _scheduleAutoRestart(AgentProfile profile, int exitCode, {DateTime? startedAt}) {
    final i18n = AppI18n();
    final id = profile.id;
    final state = getOrCreateState(id);
    if (startedAt != null && DateTime.now().difference(startedAt) >= stableRunThreshold) {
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
    final delayLabel = delay.inSeconds >= 1 ? '${delay.inSeconds}s' : '${delay.inMilliseconds}ms';
    final notice = i18n.pick(
      '进程异常退出（退出码 $exitCode），将在 $delayLabel 后自动重启（第 $attempt/${restartBackoffs.length} 次）',
      'Exited unexpectedly (code $exitCode); restarting in $delayLabel (attempt $attempt/${restartBackoffs.length})',
    );
    state.lastError = notice;
    _log(state, '[GUI] $notice', sourceTag: profile.nodeId);
    _cancelPendingRestart(id);
    _restartTimers[id] = Timer(delay, () {
      _restartTimers.remove(id);
      if (_shutdown != null) return;
      final resolver = resolveLatestProfile;
      final latest = resolver != null ? resolver(id) : profile;
      if (latest == null || !latest.autoRestart) {
        state
          ..status = ProcessStatus.stopped
          ..lastError = null;
        _stateChanges.add(id);
        return;
      }
      unawaited(startAgent(latest, isAutoRestart: true));
    });
    _stateChanges.add(id);
  }

  void _finishSession(_CoreSession session, String error) {
    final readyPath = session.readyFilePath;
    session.readyFilePath = null;
    if (readyPath != null && readyPath.isNotEmpty) {
      try {
        final file = File(readyPath);
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
    }
    final tempDir = session.tempReadyDir;
    session.tempReadyDir = null;
    if (tempDir != null) {
      try {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }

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

  Future<ProcessResult> _runAgentCommandImpl(AgentProfile profile, List<String> command) async {
    _validateCapabilityCommand(command);
    final i18n = AppI18n();
    final id = profile.id;
    if (id == ProcessSupervisor._signalId) {
      throw ArgumentError(i18n.pick('无效的节点标识', 'Invalid agent profile ID'));
    }
    final live = _sessions[id];
    if (_shutdown != null ||
        _commands.containsKey(id) ||
        live != null && (!live.ready || live.isStopping)) {
      throw GatewayShareException(
        i18n.pick('节点正在变更状态，请稍后重试', 'Agent is changing state; please try again shortly'),
      );
    }

    final snapshot = live?.agent ?? _agentSnapshot(profile);
    if (snapshot.ephemeralIdentity) {
      throw GatewayShareException(
        i18n.pick(
          '临时身份模式 (-ephemeral-identity) 不支持签发或撤销持久化能力链接',
          'Ephemeral identity mode (-ephemeral-identity) does not support minting or revoking persistent capability links',
        ),
      );
    }
    if (snapshot.nodeId != profile.nodeId ||
        snapshot.resolvedPortalBaseUrl != profile.resolvedPortalBaseUrl) {
      throw GatewayShareException(
        i18n.pick(
          '节点配置已变更，请重新打开分享窗口',
          'Agent configuration changed; please reopen the share dialog',
        ),
      );
    }
    final operation = _CoreOperation();
    _commands[id] = operation;
    try {
      await _verifyIdentityStorage(snapshot);
      final binaryInfo = await _resolveCheckedBinary(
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
        binaryInfo.path,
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
      final code = await _waitForExit(child, ProcessSupervisor._checkTimeout);
      operation.ensureActive();
      return ProcessResult(child.process.pid, code, '$stdout', '$stderr');
    } on _StartCancelled {
      throw GatewayShareException(i18n.pick('链接命令已停止', 'Capability link command was cancelled'));
    } finally {
      await operation.child?.terminate();
      await operation.child?.drainOutput();
      _commands.remove(id);
      operation.finished.complete();
    }
  }
}
