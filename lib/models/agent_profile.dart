import 'dart:convert';

import 'package:flutter/foundation.dart';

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
  final String logLevel;
  final String logFormat;
  final String? customBinaryPath;
  final bool autoStart;
  final bool autoRestart;

  static const defaultStunServers = [
    'stun:stun.cloudflare.com:3478',
    'stun:stun.l.google.com:19302',
  ];

  static int _lastGeneratedIdStamp = 0;

  /// Optional clock override for deterministic coarse-clock unit tests.
  @visibleForTesting
  static int Function()? nowMicrosecondsOverride;

  /// Generates a process-monotonic profile ID (`agent_<stamp>`) that stays
  /// unique across coarse-grained system clocks (e.g. Windows) and skips any
  /// IDs already present in [existingIds].
  static String generateUniqueId([Iterable<String> existingIds = const []]) {
    final occupied = existingIds is Set<String> ? existingIds : existingIds.toSet();
    final now = nowMicrosecondsOverride?.call() ?? DateTime.now().microsecondsSinceEpoch;
    _lastGeneratedIdStamp = now > _lastGeneratedIdStamp ? now : _lastGeneratedIdStamp + 1;
    var candidate = 'agent_$_lastGeneratedIdStamp';
    while (occupied.contains(candidate)) {
      _lastGeneratedIdStamp++;
      candidate = 'agent_$_lastGeneratedIdStamp';
    }
    return candidate;
  }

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
    this.logLevel = 'info',
    this.logFormat = 'text',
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
    String? logLevel,
    String? logFormat,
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
    logLevel: logLevel ?? this.logLevel,
    logFormat: logFormat ?? this.logFormat,
    customBinaryPath: clearCustomBinaryPath ? null : customBinaryPath ?? this.customBinaryPath,
    autoStart: autoStart ?? this.autoStart,
    autoRestart: autoRestart ?? this.autoRestart,
  );

  Map<String, dynamic> toJson({bool includeSecrets = true, bool? includeLocalPaths}) {
    final emitLocalPaths = includeLocalPaths ?? includeSecrets;
    return {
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
      },
      if (emitLocalPaths) 'custom_binary_path': customBinaryPath,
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
      if (includeSecrets || !hasProxyCredentials) 'proxy': proxy,
      'sni': sni,
      'upstream_host': upstreamHost,
      'log_level': logLevel,
      'log_format': logFormat,
      'auto_start': autoStart,
      'auto_restart': autoRestart,
    };
  }

  factory AgentProfile.fromUpstreamMap(Map<String, dynamic> map) {
    String optionalStr(String key, [String? altKey]) {
      final raw = map.containsKey(key) ? map[key] : (altKey != null ? map[altKey] : null);
      if (raw == null) return '';
      if (raw is! String) {
        throw FormatException('$key must be a string.');
      }
      return raw;
    }

    bool optionalBool(String key, {bool defaultValue = false}) {
      final raw = map[key];
      if (raw == null) return defaultValue;
      if (raw is! bool) {
        throw FormatException('$key must be a boolean.');
      }
      return raw;
    }

    final node = optionalStr('node_id');
    final signal = optionalStr('signal_url', 'signal');
    final target = optionalStr('target_url', 'target');
    final dir = optionalStr('dir_path', 'dir');
    final file = optionalStr('file_path', 'file');
    final backends = [target, dir, file].where((v) => v.isNotEmpty).length;
    if (node.isEmpty || signal.isEmpty || backends != 1) {
      throw const FormatException(
        'agent.yaml requires node_id, signal_url and exactly one backend.',
      );
    }
    final ephemeral = optionalBool('ephemeral_identity');
    final identityKey = optionalStr('identity_key').trim();
    if (ephemeral && identityKey.isNotEmpty) {
      throw const FormatException('ephemeral_identity and identity_key are mutually exclusive.');
    }
    if (map.containsKey('max_streams') && map['max_streams'] != null) {
      final ms = map['max_streams'];
      if (ms is! int || ms < 1 || ms > 16384) {
        throw const FormatException('max_streams must be an integer between 1 and 16384.');
      }
    }
    String? validatedLogLevel;
    if (map.containsKey('log_level') && map['log_level'] != null) {
      final rawLevel = map['log_level'];
      if (rawLevel is! String || GatewayValidators.validateLogLevel(rawLevel) != null) {
        throw const FormatException('Invalid log_level (expected debug, info, warn, or error).');
      }
      validatedLogLevel = GatewayValidators.normalizeLogLevel(rawLevel);
    }
    String? validatedLogFormat;
    if (map.containsKey('log_format') && map['log_format'] != null) {
      final rawFormat = map['log_format'];
      if (rawFormat is! String || GatewayValidators.validateLogFormat(rawFormat) != null) {
        throw const FormatException('Invalid log_format (expected text or json).');
      }
      validatedLogFormat = GatewayValidators.normalizeLogFormat(rawFormat);
    }
    if (map.containsKey('signal_secret') && map['signal_secret'] != null) {
      final rawSecret = map['signal_secret'];
      if (rawSecret is! String) {
        throw const FormatException('signal_secret must be a string.');
      }
      if (rawSecret.isNotEmpty) {
        final secErr = GatewayValidators.validateSecretHygiene(
          rawSecret,
          fieldLabelZh: 'signal_secret',
          fieldLabelEn: 'signal_secret',
          minUtf8Bytes: GatewayValidators.minSignalSecretBytes,
        );
        if (secErr != null) throw FormatException(secErr);
      }
    }
    final sniVal = optionalStr('sni').trim();
    final insecureVal = optionalBool('insecure_target');
    final proxyVal = optionalStr('proxy_url', 'proxy').trim();
    final upstreamHostVal = optionalStr('upstream_host').trim();
    if (target.trim().isNotEmpty) {
      final targetUri = Uri.tryParse(target.trim());
      if (targetUri != null && targetUri.scheme.toLowerCase() != 'https') {
        if (sniVal.isNotEmpty || insecureVal) {
          throw const FormatException(
            'sni and insecure_target are only valid for https:// target_url.',
          );
        }
      }
    } else if (sniVal.isNotEmpty ||
        insecureVal ||
        proxyVal.isNotEmpty ||
        upstreamHostVal.isNotEmpty) {
      throw const FormatException(
        'upstream_host, proxy_url, sni, and insecure_target are only valid with target_url.',
      );
    }
    final stun = map['stun_servers'];
    List<String>? normalizedStun;
    if (stun != null) {
      final String stunCsv;
      if (stun is String) {
        stunCsv = stun;
      } else if (stun is List && stun.every((e) => e is String)) {
        stunCsv = stun.cast<String>().join(',');
      } else {
        throw const FormatException(
          'stun_servers must be a comma-separated string or list of strings.',
        );
      }
      final stunErr = GatewayValidators.validateStunServers(stunCsv);
      if (stunErr != null) throw FormatException(stunErr);
      normalizedStun = stunCsv.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    }
    return AgentProfile.fromJson({
      ...map,
      'id': generateUniqueId(),
      'name': 'Agent ($node)',
      'signal': signal,
      'mode': dir.isNotEmpty
          ? 'dir'
          : file.isNotEmpty
          ? 'file'
          : 'target',
      'target': target,
      'dir_path': dir,
      'file_path': file,
      'proxy': proxyVal,
      'stun_servers': normalizedStun,
      'log_level': ?validatedLogLevel,
      'log_format': ?validatedLogFormat,
      'custom_binary_path': null,
      'auto_start': false,
      'auto_restart': false,
    });
  }

  factory AgentProfile.fromJson(Map<String, dynamic> json) {
    String? optStr(String key) {
      final raw = json[key];
      if (raw == null) return null;
      if (raw is! String) throw FormatException('$key must be a string.');
      return raw;
    }

    bool optBool(String key, {required bool fallback}) {
      final raw = json[key];
      if (raw == null) return fallback;
      if (raw is! bool) throw FormatException('$key must be a boolean.');
      return raw;
    }

    int optInt(String key, {required int fallback}) {
      final raw = json[key];
      if (raw == null) return fallback;
      if (raw is! int) throw FormatException('$key must be an integer.');
      return raw;
    }

    List<String>? parseStunServers(Object? raw) {
      if (raw == null) return null;
      if (raw is! List) throw const FormatException('stun_servers must be a list of strings.');
      final result = <String>[];
      for (final item in raw) {
        if (item is! String) {
          throw const FormatException('stun_servers entries must be strings.');
        }
        final trimmed = item.trim();
        if (trimmed.isNotEmpty) result.add(trimmed);
      }
      return result;
    }

    final modeStr = optStr('mode') ?? 'target';
    final parsedMode = TunnelMode.values.where((m) => m.name == modeStr).firstOrNull;
    if (parsedMode == null) {
      throw FormatException('Invalid tunnel mode "$modeStr".');
    }
    final accessSecret = optStr('access_secret') ?? '';
    final signLink = optStr('sign_link');
    final wasSignedOnly = accessSecret.isEmpty && (signLink?.trim().isNotEmpty ?? false);
    final ephemeral = optBool('ephemeral_identity', fallback: false);
    return AgentProfile(
      id: optStr('id') ?? generateUniqueId(),
      name: optStr('name') ?? 'Agent',
      nodeId: optStr('node_id') ?? 'homeserver',
      mode: parsedMode,
      target: optStr('target') ?? 'http://127.0.0.1:8080',
      dirPath: optStr('dir_path') ?? '',
      filePath: optStr('file_path') ?? '',
      signalUrl: optStr('signal') ?? 'ws://127.0.0.1:8888/ws',
      signalSecret: optStr('signal_secret') ?? '',
      accessSecret: accessSecret,
      allowPublic: !wasSignedOnly && optBool('allow_public', fallback: false),
      portalUrl: optStr('portal_url') ?? '',
      identityKey: ephemeral ? '' : (optStr('identity_key') ?? ''),
      stateFile: optStr('state_file') ?? '',
      ephemeralIdentity: ephemeral,
      forceRekey: optBool('force_rekey', fallback: false),
      hideDotfiles: optBool('hide_dotfiles', fallback: true),
      fileInlineActive: optBool('file_inline_active', fallback: false),
      followSymlinks: optBool('follow_symlinks', fallback: false),
      iceMdns: optBool('ice_mdns', fallback: true),
      crossOriginIsolated: optBool('cross_origin_isolated', fallback: false),
      maxStreams: optInt('max_streams', fallback: 512).clamp(1, 16384),
      stunServers: parseStunServers(json['stun_servers']),
      turnUrl: optStr('turn_url') ?? '',
      turnUser: optStr('turn_user') ?? '',
      turnPass: optStr('turn_pass') ?? '',
      allowInsecureSignal: optBool('allow_insecure_signal', fallback: false),
      insecureTarget: optBool('insecure_target', fallback: false),
      proxy: optStr('proxy') ?? '',
      sni: optStr('sni') ?? '',
      upstreamHost: optStr('upstream_host') ?? '',
      logLevel: GatewayValidators.normalizeLogLevel(optStr('log_level')),
      logFormat: GatewayValidators.normalizeLogFormat(optStr('log_format')),
      customBinaryPath: optStr('custom_binary_path'),
      autoStart: optBool('auto_start', fallback: false),
      autoRestart: optBool('auto_restart', fallback: false),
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
      if (includeSecrets && signalSecret.isNotEmpty) 'signal_secret': signalSecret,
      if (includeSecrets && accessSecret.isNotEmpty) 'access_secret': accessSecret,
      if (allowPublic && accessSecret.isEmpty) 'allow_public': true,
      if (forceRekey) 'force_rekey': true,
      if (ephemeralIdentity) 'ephemeral_identity': true,
      if (!ephemeralIdentity && identityKey.isNotEmpty) 'identity_key': identityKey,
      if (stateFile.isNotEmpty) 'state_file': stateFile,
      if (allowInsecureSignal) 'allow_insecure_signal': true,
      if (mode == TunnelMode.target) ...{
        if (insecureTarget) 'insecure_target': true,
        if (proxy.isNotEmpty && (includeSecrets || !hasProxyCredentials)) 'proxy_url': proxy,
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
      if (turnUrl.isNotEmpty) ...{
        'turn_url': turnUrl,
        if (turnUser.isNotEmpty) 'turn_user': turnUser,
        if (includeSecrets && turnPass.isNotEmpty) 'turn_pass': turnPass,
      },
      if (metricsPort != null) 'metrics_addr': '127.0.0.1:$metricsPort',
      if (portalUrl.isNotEmpty) 'portal_url': portalUrl,
      if (logLevel != 'info') 'log_level': logLevel,
      if (logFormat != 'text') 'log_format': logFormat,
    };
    return fields.entries.map((entry) => '${entry.key}: ${jsonEncode(entry.value)}\n').join();
  }

  String get resolvedPortalBaseUrl {
    final explicit = portalUrl.trim();
    if (explicit.isNotEmpty) {
      return GatewayValidators.normalizePortalOrigin(explicit);
    }

    final signal = Uri.tryParse(signalUrl.trim());
    final scheme = signal?.scheme == 'wss' || signal?.scheme == 'https' ? 'https' : 'http';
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
    return portal.replace(path: '/', fragment: nodeId.trim().toLowerCase()).toString();
  }

  /// Fail-closed check for credentials embedded in [proxy].
  bool get hasProxyCredentials {
    final trimmed = proxy.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return trimmed.contains('@');
    if (uri.userInfo.isNotEmpty) return true;
    final schemeIdx = trimmed.indexOf('://');
    final rest = schemeIdx >= 0
        ? trimmed.substring(schemeIdx + 3)
        : (trimmed.startsWith('//') ? trimmed.substring(2) : trimmed);
    final boundaryIdx = rest.indexOf(RegExp(r'[/?#]'));
    final authority = boundaryIdx == -1 ? rest : rest.substring(0, boundaryIdx);
    return authority.contains('@');
  }
}
