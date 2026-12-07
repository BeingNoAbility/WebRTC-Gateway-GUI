import 'dart:convert';

import '../core/validators.dart';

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
  final bool ephemeralIdentity;
  final bool forceRekey;
  final bool hideDotfiles;
  final bool fileInlineActive;
  final bool followSymlinks;
  final bool iceMdns;
  final bool crossOriginIsolated;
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
  final bool autoRestart;

  static const defaultStunServers = [
    'stun:stun.cloudflare.com:3478',
    'stun:stun.l.google.com:19302',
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
    this.ephemeralIdentity = false,
    this.forceRekey = false,
    this.hideDotfiles = true,
    this.fileInlineActive = false,
    this.followSymlinks = false,
    this.iceMdns = true,
    this.crossOriginIsolated = false,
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
    this.autoRestart = false,
  }) : stunServers = List.unmodifiable(stunServers ?? defaultStunServers);

  AgentProfile copyWith({
    String? id,
    String? name,
    String? nodeId,
    TunnelMode? mode,
    String? target,
    String? dirPath,
    String? filePath,
    String? signalUrl,
    String? signalSecret,
    String? accessSecret,
    bool? allowPublic,
    String? portalUrl,
    String? identityKey,
    String? stateFile,
    bool? ephemeralIdentity,
    bool? forceRekey,
    bool? hideDotfiles,
    bool? fileInlineActive,
    bool? followSymlinks,
    bool? iceMdns,
    bool? crossOriginIsolated,
    int? maxStreams,
    List<String>? stunServers,
    String? turnUrl,
    String? turnUser,
    String? turnPass,
    bool? allowInsecureSignal,
    bool? insecureTarget,
    String? proxy,
    String? sni,
    String? upstreamHost,
    String? customBinaryPath,
    bool clearCustomBinaryPath = false,
    bool? autoStart,
    bool? autoRestart,
  }) => AgentProfile(
    id: id ?? this.id,
    name: name ?? this.name,
    nodeId: nodeId ?? this.nodeId,
    mode: mode ?? this.mode,
    target: target ?? this.target,
    dirPath: dirPath ?? this.dirPath,
    filePath: filePath ?? this.filePath,
    signalUrl: signalUrl ?? this.signalUrl,
    signalSecret: signalSecret ?? this.signalSecret,
    accessSecret: accessSecret ?? this.accessSecret,
    allowPublic: allowPublic ?? this.allowPublic,
    portalUrl: portalUrl ?? this.portalUrl,
    identityKey: identityKey ?? this.identityKey,
    stateFile: stateFile ?? this.stateFile,
    ephemeralIdentity: ephemeralIdentity ?? this.ephemeralIdentity,
    forceRekey: forceRekey ?? this.forceRekey,
    hideDotfiles: hideDotfiles ?? this.hideDotfiles,
    fileInlineActive: fileInlineActive ?? this.fileInlineActive,
    followSymlinks: followSymlinks ?? this.followSymlinks,
    iceMdns: iceMdns ?? this.iceMdns,
    crossOriginIsolated: crossOriginIsolated ?? this.crossOriginIsolated,
    maxStreams: maxStreams ?? this.maxStreams,
    stunServers: stunServers ?? this.stunServers,
    turnUrl: turnUrl ?? this.turnUrl,
    turnUser: turnUser ?? this.turnUser,
    turnPass: turnPass ?? this.turnPass,
    allowInsecureSignal: allowInsecureSignal ?? this.allowInsecureSignal,
    insecureTarget: insecureTarget ?? this.insecureTarget,
    proxy: proxy ?? this.proxy,
    sni: sni ?? this.sni,
    upstreamHost: upstreamHost ?? this.upstreamHost,
    customBinaryPath: clearCustomBinaryPath
        ? null
        : customBinaryPath ?? this.customBinaryPath,
    autoStart: autoStart ?? this.autoStart,
    autoRestart: autoRestart ?? this.autoRestart,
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
    'ephemeral_identity': ephemeralIdentity,
    'force_rekey': forceRekey,
    'hide_dotfiles': hideDotfiles,
    'file_inline_active': fileInlineActive,
    'follow_symlinks': followSymlinks,
    'ice_mdns': iceMdns,
    'cross_origin_isolated': crossOriginIsolated,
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
    'auto_restart': autoRestart,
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
    final ephemeral = map['ephemeral_identity'] as bool? ?? false;
    final identityKey = (map['identity_key'] as String? ?? '').trim();
    if (ephemeral && identityKey.isNotEmpty) {
      throw const FormatException(
        'ephemeral_identity and identity_key are mutually exclusive.',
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
      'auto_restart': false,
    });
  }

  factory AgentProfile.fromJson(Map<String, dynamic> json) {
    final mode = json['mode'] as String? ?? 'target';
    final accessSecret = json['access_secret'] as String? ?? '';
    final wasSignedOnly =
        accessSecret.isEmpty &&
        ((json['sign_link'] as String?)?.trim().isNotEmpty ?? false);
    final ephemeral = json['ephemeral_identity'] as bool? ?? false;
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
      identityKey: ephemeral ? '' : (json['identity_key'] as String? ?? ''),
      stateFile: json['state_file'] as String? ?? '',
      ephemeralIdentity: ephemeral,
      forceRekey: json['force_rekey'] as bool? ?? false,
      hideDotfiles: json['hide_dotfiles'] as bool? ?? true,
      fileInlineActive: json['file_inline_active'] as bool? ?? false,
      followSymlinks: json['follow_symlinks'] as bool? ?? false,
      iceMdns: json['ice_mdns'] as bool? ?? true,
      crossOriginIsolated: json['cross_origin_isolated'] as bool? ?? false,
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
      autoRestart: json['auto_restart'] as bool? ?? false,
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
      if (forceRekey) 'force_rekey': true,
      if (ephemeralIdentity) 'ephemeral_identity': true,
      if (!ephemeralIdentity && identityKey.isNotEmpty)
        'identity_key': identityKey,
      if (stateFile.isNotEmpty) 'state_file': stateFile,
      if (allowInsecureSignal) 'allow_insecure_signal': true,
      if (mode == TunnelMode.target) ...{
        if (insecureTarget) 'insecure_target': true,
        if (proxy.isNotEmpty && (includeSecrets || !_proxyHasCredentials))
          'proxy_url': proxy,
        if (sni.isNotEmpty) 'sni': sni,
        if (upstreamHost.isNotEmpty) 'upstream_host': upstreamHost,
      } else ...{
        if (!hideDotfiles) 'hide_dotfiles': false,
        if (fileInlineActive) 'file_inline_active': true,
        if (followSymlinks) 'follow_symlinks': true,
      },
      if (!iceMdns) 'ice_mdns': false,
      if (crossOriginIsolated) 'cross_origin_isolated': true,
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
    if (explicit.isNotEmpty) {
      return GatewayValidators.normalizePortalOrigin(explicit);
    }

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
        (portal.scheme != 'http' && portal.scheme != 'https') ||
        (portal.path.isNotEmpty && portal.path != '/') ||
        portal.hasQuery ||
        portal.hasFragment) {
      return '';
    }
    return portal
        .replace(
          path: '/',
          fragment: nodeId.trim().toLowerCase(),
        )
        .toString();
  }

  bool get _proxyHasCredentials =>
      Uri.tryParse(proxy)?.userInfo.isNotEmpty ?? false;
}
