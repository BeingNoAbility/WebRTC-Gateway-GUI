import 'dart:convert';

enum TunnelMode { target, dir, file }

class AgentProfile {
  final String id;
  final String name;
  final String nodeId;
  final TunnelMode mode;
  final String target;
  final String dirPath;
  final String filePath;
  final String signalUrl;
  final String signalSecret;
  final String accessSecret;
  final bool allowPublic;
  final String portalUrl;
  final String identityKey;
  final String stateFile;
  final int maxStreams;
  final List<String> stunServers;
  final String turnUrl;
  final String turnUser;
  final String turnPass;
  final bool allowInsecureSignal;
  final bool insecureTarget;
  final String proxy;
  final String sni;
  final String upstreamHost;
  final String? customBinaryPath;
  final bool autoStart;

  static const defaultStunServers = [
    'stun:stun.l.google.com:19302',
    'stun:stun1.l.google.com:19302',
  ];

  AgentProfile({
    required this.id,
    required this.name,
    this.nodeId = 'homeserver',
    this.mode = TunnelMode.target,
    this.target = 'http://127.0.0.1:8080',
    this.dirPath = '',
    this.filePath = '',
    this.signalUrl = 'ws://127.0.0.1:8888/ws',
    this.signalSecret = '',
    this.accessSecret = '',
    this.allowPublic = false,
    this.portalUrl = '',
    this.identityKey = '',
    this.stateFile = '',
    this.maxStreams = 512,
    List<String>? stunServers,
    this.turnUrl = '',
    this.turnUser = '',
    this.turnPass = '',
    this.allowInsecureSignal = false,
    this.insecureTarget = false,
    this.proxy = '',
    this.sni = '',
    this.upstreamHost = '',
    this.customBinaryPath,
    this.autoStart = false,
  }) : stunServers = List.unmodifiable(stunServers ?? defaultStunServers);

  AgentProfile copyWith({
    String? id,
    String? name,
    String? nodeId,
    String? signalSecret,
    String? accessSecret,
    bool? allowPublic,
    String? identityKey,
    String? stateFile,
    List<String>? stunServers,
    String? turnPass,
    String? proxy,
    String? customBinaryPath,
    bool clearCustomBinaryPath = false,
    bool? autoStart,
  }) => AgentProfile(
    id: id ?? this.id,
    name: name ?? this.name,
    nodeId: nodeId ?? this.nodeId,
    mode: mode,
    target: target,
    dirPath: dirPath,
    filePath: filePath,
    signalUrl: signalUrl,
    signalSecret: signalSecret ?? this.signalSecret,
    accessSecret: accessSecret ?? this.accessSecret,
    allowPublic: allowPublic ?? this.allowPublic,
    portalUrl: portalUrl,
    identityKey: identityKey ?? this.identityKey,
    stateFile: stateFile ?? this.stateFile,
    maxStreams: maxStreams,
    stunServers: stunServers ?? this.stunServers,
    turnUrl: turnUrl,
    turnUser: turnUser,
    turnPass: turnPass ?? this.turnPass,
    allowInsecureSignal: allowInsecureSignal,
    insecureTarget: insecureTarget,
    proxy: proxy ?? this.proxy,
    sni: sni,
    upstreamHost: upstreamHost,
    customBinaryPath: clearCustomBinaryPath
        ? null
        : customBinaryPath ?? this.customBinaryPath,
    autoStart: autoStart ?? this.autoStart,
  );

  Map<String, dynamic> toJson({bool includeSecrets = true}) => {
    'id': id,
    'name': name,
    'node_id': nodeId,
    'mode': mode.name,
    'target': target,
    'dir_path': dirPath,
    'file_path': filePath,
    'signal': signalUrl,
    if (includeSecrets) ...{
      'signal_secret': signalSecret,
      'access_secret': accessSecret,
      'turn_pass': turnPass,
      'custom_binary_path': customBinaryPath,
    },
    'allow_public': allowPublic,
    'portal_url': portalUrl,
    'identity_key': identityKey,
    'state_file': stateFile,
    'max_streams': maxStreams,
    'stun_servers': stunServers,
    'turn_url': turnUrl,
    'turn_user': turnUser,
    'allow_insecure_signal': allowInsecureSignal,
    'insecure_target': insecureTarget,
    if (includeSecrets || !_proxyHasCredentials) 'proxy': proxy,
    'sni': sni,
    'upstream_host': upstreamHost,
    'auto_start': autoStart,
  };

  factory AgentProfile.fromUpstreamMap(Map<String, dynamic> map) {
    final node = map['node_id'] as String? ?? '';
    final signal = map['signal_url'] ?? map['signal'];
    final target = map['target_url'] ?? map['target'];
    final dir = map['dir_path'] ?? map['dir'];
    final file = map['file_path'] ?? map['file'];
    final backends = [
      target,
      dir,
      file,
    ].where((value) => (value as String?)?.isNotEmpty ?? false).length;
    if (node.isEmpty || signal is! String || signal.isEmpty || backends != 1) {
      throw const FormatException(
        'agent.yaml requires node_id, signal_url and exactly one backend.',
      );
    }
    final stun = map['stun_servers'];
    return AgentProfile.fromJson({
      ...map,
      'id': 'agent_${DateTime.now().microsecondsSinceEpoch}',
      'name': 'Agent ($node)',
      'signal': signal,
      'mode': (dir as String?)?.isNotEmpty == true
          ? 'dir'
          : (file as String?)?.isNotEmpty == true
          ? 'file'
          : 'target',
      'target': target,
      'dir_path': dir,
      'file_path': file,
      'proxy': map['proxy_url'] ?? map['proxy'],
      'stun_servers': stun is String ? stun.split(',') : stun,
      'custom_binary_path': null,
      'auto_start': false,
    });
  }

  factory AgentProfile.fromJson(Map<String, dynamic> json) {
    final mode = json['mode'] as String? ?? 'target';
    final accessSecret = json['access_secret'] as String? ?? '';
    final wasSignedOnly =
        accessSecret.isEmpty &&
        ((json['sign_link'] as String?)?.trim().isNotEmpty ?? false);
    return AgentProfile(
      id:
          json['id'] as String? ??
          'agent_${DateTime.now().microsecondsSinceEpoch}',
      name: json['name'] as String? ?? 'Agent',
      nodeId: json['node_id'] as String? ?? 'homeserver',
      mode: TunnelMode.values.byName(mode),
      target: json['target'] as String? ?? 'http://127.0.0.1:8080',
      dirPath: json['dir_path'] as String? ?? '',
      filePath: json['file_path'] as String? ?? '',
      signalUrl: json['signal'] as String? ?? 'ws://127.0.0.1:8888/ws',
      signalSecret: json['signal_secret'] as String? ?? '',
      accessSecret: accessSecret,
      allowPublic: !wasSignedOnly && (json['allow_public'] as bool? ?? false),
      portalUrl: json['portal_url'] as String? ?? '',
      identityKey: json['identity_key'] as String? ?? '',
      stateFile: json['state_file'] as String? ?? '',
      maxStreams: (json['max_streams'] as int? ?? 512).clamp(1, 16384),
      stunServers: (json['stun_servers'] as List<dynamic>?)
          ?.cast<String>()
          .map((server) => server.trim())
          .where((server) => server.isNotEmpty)
          .toList(),
      turnUrl: json['turn_url'] as String? ?? '',
      turnUser: json['turn_user'] as String? ?? '',
      turnPass: json['turn_pass'] as String? ?? '',
      allowInsecureSignal: json['allow_insecure_signal'] as bool? ?? false,
      insecureTarget: json['insecure_target'] as bool? ?? false,
      proxy: json['proxy'] as String? ?? '',
      sni: json['sni'] as String? ?? '',
      upstreamHost: json['upstream_host'] as String? ?? '',
      customBinaryPath: json['custom_binary_path'] as String?,
      autoStart: json['auto_start'] as bool? ?? false,
    );
  }

  String toYamlString({bool includeSecrets = false, int? metricsPort}) {
    final fields = <String, Object>{
      'node_id': nodeId,
      'signal_url': signalUrl,
      switch (mode) {
        TunnelMode.target => 'target_url',
        TunnelMode.dir => 'dir_path',
        TunnelMode.file => 'file_path',
      }: switch (mode) {
        TunnelMode.target => target,
        TunnelMode.dir => dirPath,
        TunnelMode.file => filePath,
      },
      if (includeSecrets && signalSecret.isNotEmpty)
        'signal_secret': signalSecret,
      if (includeSecrets && accessSecret.isNotEmpty)
        'access_secret': accessSecret,
      if (allowPublic) 'allow_public': true,
      if (identityKey.isNotEmpty) 'identity_key': identityKey,
      if (stateFile.isNotEmpty) 'state_file': stateFile,
      if (allowInsecureSignal) 'allow_insecure_signal': true,
      if (insecureTarget) 'insecure_target': true,
      if (proxy.isNotEmpty && (includeSecrets || !_proxyHasCredentials))
        'proxy_url': proxy,
      if (sni.isNotEmpty) 'sni': sni,
      if (upstreamHost.isNotEmpty) 'upstream_host': upstreamHost,
      'max_streams': maxStreams,
      'stun_servers': stunServers.join(','),
      if (turnUrl.isNotEmpty) 'turn_url': turnUrl,
      if (turnUser.isNotEmpty) 'turn_user': turnUser,
      if (includeSecrets && turnPass.isNotEmpty) 'turn_pass': turnPass,
      if (metricsPort != null) 'metrics_addr': '127.0.0.1:$metricsPort',
      if (portalUrl.isNotEmpty) 'portal_url': portalUrl,
    };
    return fields.entries
        .map((entry) => '${entry.key}: ${jsonEncode(entry.value)}\n')
        .join();
  }

  String get resolvedPortalBaseUrl {
    final explicit = portalUrl.trim();
    if (explicit.isNotEmpty) return explicit.replaceFirst(RegExp(r'/$'), '');

    final signal = Uri.tryParse(signalUrl.trim());
    final scheme = signal?.scheme == 'wss' || signal?.scheme == 'https'
        ? 'https'
        : 'http';
    final host = switch (signal?.host) {
      null || '' || '0.0.0.0' || '::' => '127.0.0.1',
      final host => host,
    };
    return Uri(
      scheme: scheme,
      host: host,
      port: signal?.hasPort == true ? signal!.port : null,
    ).toString();
  }

  String get directPortalUrl {
    final portal = Uri.tryParse(resolvedPortalBaseUrl);
    if (portal == null ||
        portal.host.isEmpty ||
        portal.userInfo.isNotEmpty ||
        (portal.scheme != 'http' && portal.scheme != 'https')) {
      return '';
    }
    return portal
        .replace(
          path: portal.path.isEmpty ? '/' : portal.path,
          fragment: nodeId.toLowerCase(),
        )
        .toString();
  }

  bool get _proxyHasCredentials =>
      Uri.tryParse(proxy)?.userInfo.isNotEmpty ?? false;
}
