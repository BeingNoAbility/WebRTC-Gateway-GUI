part of 'process_supervisor.dart';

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
  String? readyFilePath;
  Directory? tempReadyDir;
  bool ready = false;

  _CoreSession(this.state, {this.agent, this.signal});

  CoreRole get role => agent != null ? CoreRole.agent : CoreRole.signal;
}

class _ChildProcess {
  final Process process;
  final bool exitOnStdinEof;
  final List<({Future<void> done, StreamSubscription<String> subscription})> _output;
  late final Future<int> exit = process.exitCode.then((code) {
    _exited = true;
    return code;
  });
  bool _exited = false;
  bool _stdinClosed = false;
  Future<void>? _termination;
  Future<void>? _drain;

  bool get hasExited => _exited;

  _ChildProcess(
    this.process, {
    this.exitOnStdinEof = false,
    void Function(String)? onStdout,
    void Function(String)? onStderr,
  }) : _output = [_read(process.stdout, onStdout), _read(process.stderr, onStderr)] {
    if (exitOnStdinEof) {
      unawaited(process.stdin.done.catchError((Object _) {}));
    }
  }

  static ({Future<void> done, StreamSubscription<String> subscription}) _read(
    Stream<List<int>> stream,
    void Function(String)? onLine,
  ) {
    final done = Completer<void>();
    // Ownership transfers to _ChildProcess._output, which cancels it on timeout in _drainOutput.
    // ignore: cancel_subscriptions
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

  Future<void> _closeStdinSafely() async {
    if (_stdinClosed) return;
    _stdinClosed = true;
    try {
      await process.stdin.close().timeout(const Duration(seconds: 1));
    } catch (_) {}
  }

  Future<void> drainOutput() => _drain ??= _drainOutput();

  Future<void> _drainOutput() async {
    if (exitOnStdinEof) {
      await _closeStdinSafely();
    }
    const grace = Duration(seconds: 1);
    try {
      await Future.wait([for (final part in _output) part.done]).timeout(grace);
    } on TimeoutException {
      // A custom core can spawn a child that retains its stdout/stderr handles.
      await Future.wait([for (final part in _output) part.subscription.cancel()])
          .timeout(grace, onTimeout: () => const []);
    }
  }

  Future<void> terminate() => _termination ??= _terminate();

  Future<void> _terminate() async {
    if (exitOnStdinEof) {
      await _closeStdinSafely();
    }
    if (_exited) return;

    if (!Platform.isWindows) {
      process.kill(ProcessSignal.sigterm);
    } else if (!exitOnStdinEof) {
      // Dart terminates Windows processes directly. It does not send SIGTERM.
      process.kill();
      await exit;
      return;
    }

    try {
      await exit.timeout(const Duration(seconds: 6));
    } on TimeoutException {
      if (Platform.isWindows) {
        process.kill();
      } else {
        process.kill(ProcessSignal.sigkill);
      }
      // Keep ownership until the operating system confirms the child exited.
      await exit;
    }
  }
}

List<String> _buildAgentArgsImpl(
  AgentProfile profile, {
  required int metricsPort,
  bool includeV51LogFlags = false,
  bool includeLogLevel = true,
  String? readyFile,
  bool exitOnStdinEof = false,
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
  if (includeV51LogFlags) ...[
    if (includeLogLevel && profile.logLevel != 'info') ...['-log-level', profile.logLevel],
    if (profile.logFormat != 'text') ...['-log-format', profile.logFormat],
  ],
  if (readyFile != null && readyFile.isNotEmpty) ...['-ready-file', readyFile],
  if (exitOnStdinEof) '-exit-on-stdin-eof',
];

List<String> _buildSignalArgsImpl(
  SignalServerConfig config, {
  bool includeV51LogFlags = false,
  bool includeLogLevel = true,
  String? readyFile,
  bool exitOnStdinEof = false,
}) => [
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
  if (config.allowForceRekey != null) '-allow-force-rekey=${config.allowForceRekey}',
  if (includeV51LogFlags) ...[
    if (includeLogLevel && config.logLevel != 'info') ...['-log-level', config.logLevel],
    if (config.logFormat != 'text') ...['-log-format', config.logFormat],
  ],
  if (readyFile != null && readyFile.isNotEmpty) ...['-ready-file', readyFile],
  if (exitOnStdinEof) '-exit-on-stdin-eof',
];

List<String> _option(String name, String value) => value.isEmpty ? [] : [name, value];

String _loopbackMetricsAddr(String rawAddress) {
  final address = rawAddress.trim();
  if (address.isEmpty) return '';
  final parsed = GatewayValidators.parseListenAddr(address);
  final host = parsed?.host.toLowerCase();
  const allowedHosts = {'', '127.0.0.1', 'localhost', '::1', '0.0.0.0', '::'};
  final isBracketed = address.startsWith('[');
  final isIpv6Host = host == '::1' || host == '::';
  if (parsed == null || !allowedHosts.contains(host) || isIpv6Host != isBracketed) {
    throw FormatException(
      AppI18n().pick(
        '指标监听地址必须为本机地址，例如 127.0.0.1:9090',
        'Metrics listen address must be a loopback address, e.g. 127.0.0.1:9090',
      ),
    );
  }
  return '127.0.0.1:${parsed.port}';
}

Future<void> _verifyIdentityStorage(AgentProfile profile) async {
  final key = profile.identityKey;
  final state = profile.stateFile;
  if (key.isEmpty || state.isEmpty) return;
  final error = FormatException(
    AppI18n().pick(
      '节点身份密钥和能力链接状态必须使用不同的文件',
      'Agent identity key and capability state must use different files',
    ),
  );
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

String _randomHexNonce(int bytes) {
  final rng = Random.secure();
  final buf = StringBuffer();
  for (var i = 0; i < bytes; i++) {
    buf.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return buf.toString();
}

Uri _signalHealthUri(SignalServerConfig config) {
  final address = config.addr.trim();
  final parsed = GatewayValidators.parseListenAddr(address);
  final invalidPortError = FormatException(
    AppI18n().pick('信令服务必须使用有效且固定的监听端口', 'Signal server must use a valid fixed listening port'),
  );
  if (parsed == null || parsed.port < 1) {
    throw invalidPortError;
  }
  final normalized = parsed.host.isEmpty ? '127.0.0.1:${parsed.port}' : address;
  final scheme = config.usesTls ? 'https' : 'http';
  final uri = Uri.tryParse('$scheme://$normalized/healthz');
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.path != '/healthz' ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw invalidPortError;
  }
  return switch (uri.host) {
    '0.0.0.0' => uri.replace(host: '127.0.0.1'),
    '::' => uri.replace(host: '::1'),
    _ => uri,
  };
}

Map<String, String> _profileSecrets(AgentProfile? agent, SignalServerConfig? signal) => {
  if (agent != null) ...{
    if (agent.signalSecret.isNotEmpty) 'SIGNAL_SECRET': agent.signalSecret,
    if (agent.accessSecret.isNotEmpty) 'ACCESS_SECRET': agent.accessSecret,
    if (agent.mode == TunnelMode.target && agent.proxy.isNotEmpty) 'PROXY_URL': agent.proxy,
    if (agent.turnUrl.isNotEmpty && agent.turnPass.isNotEmpty) 'TURN_PASS': agent.turnPass,
  },
  if (signal != null && signal.signalSecret.isNotEmpty) 'SIGNAL_SECRET': signal.signalSecret,
};

int _hexNibbleValue(int codeUnit) {
  if (codeUnit >= 0x30 && codeUnit <= 0x39) return codeUnit - 0x30;
  if (codeUnit >= 0x61 && codeUnit <= 0x66) return codeUnit - 0x61 + 10;
  if (codeUnit >= 0x41 && codeUnit <= 0x46) return codeUnit - 0x41 + 10;
  return -1;
}

String? _tryDecodePercentComponent(String raw) {
  final bytes = <int>[];
  for (var i = 0; i < raw.length; i++) {
    final unit = raw.codeUnitAt(i);
    if (unit == 0x25 /* % */ ) {
      if (i + 2 >= raw.length) return null;
      final hi = _hexNibbleValue(raw.codeUnitAt(i + 1));
      final lo = _hexNibbleValue(raw.codeUnitAt(i + 2));
      if (hi < 0 || lo < 0) return null;
      bytes.add((hi << 4) | lo);
      i += 2;
    } else {
      bytes.addAll(utf8.encode(raw[i]));
    }
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return null;
  }
}

String Function(String) _redactor(Map<String, String> secrets) {
  final literalSet = <String>{};

  void registerSecret(String value) {
    if (value.length < 4) return;
    literalSet.add(value);
    literalSet.add(Uri.encodeComponent(value));
    final jsonQuoted = jsonEncode(value);
    final escaped = jsonQuoted.length >= 2
        ? jsonQuoted.substring(1, jsonQuoted.length - 1)
        : jsonQuoted;
    if (escaped.length >= 4) {
      literalSet.add(escaped);
      if (escaped.contains('<') || escaped.contains('>') || escaped.contains('&')) {
        literalSet.add(
          escaped.replaceAll('<', r'\u003c').replaceAll('>', r'\u003e').replaceAll('&', r'\u0026'),
        );
      }
    }
  }

  for (final entry in secrets.entries) {
    registerSecret(entry.value);
    if (entry.key == 'PROXY_URL') {
      final uri = Uri.tryParse(entry.value);
      final userInfo = uri?.userInfo ?? '';
      if (userInfo.isNotEmpty) {
        registerSecret(userInfo);
        final decodedUserInfo = _tryDecodePercentComponent(userInfo);
        if (decodedUserInfo != null) registerSecret(decodedUserInfo);
        final colon = userInfo.indexOf(':');
        if (colon >= 0) {
          final rawPass = userInfo.substring(colon + 1);
          registerSecret(rawPass);
          final decodedPass = _tryDecodePercentComponent(rawPass);
          if (decodedPass != null) registerSecret(decodedPass);
        }
      }
    }
  }

  final literals = literalSet.toList()..sort((a, b) => b.length.compareTo(a.length));
  return (line) {
    var redacted = line;
    for (final literal in literals) {
      redacted = redacted.replaceAll(literal, '***');
    }
    return redacted.length <= 4096 ? redacted : redacted.substring(0, 4096);
  };
}

void _validateCapabilityCommand(List<String> args) {
  final i18n = AppI18n();
  if (args.length < 2 ||
      !const ['-mint-link', '-revoke-cap'].contains(args.first) ||
      args[1].trim().isEmpty) {
    throw ArgumentError(i18n.pick('缺少有效的能力链接命令', 'Missing valid capability link command'));
  }
  if (args.first == '-revoke-cap' && args.length != 2) {
    throw ArgumentError(i18n.pick('撤销命令只接收一个 JTI', 'Revoke command accepts exactly one JTI'));
  }
  for (var i = 2; i < args.length; i++) {
    switch (args[i]) {
      case '-mint-readonly':
      case '-mint-readonly=true':
        break;
      case '-mint-path':
      case '-mint-max-conns':
        if (++i < args.length) break;
        throw ArgumentError(i18n.pick('分享选项缺少参数', 'Share option is missing a value'));
      default:
        throw ArgumentError(i18n.pick('无效的分享选项', 'Invalid share option'));
    }
  }
}
