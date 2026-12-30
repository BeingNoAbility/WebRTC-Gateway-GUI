import 'dart:convert';

import '../core/validators.dart';

class SignalServerConfig {
  String addr;
  String staticDir;
  bool tlsAuto;
  String tlsCert;
  String tlsKey;
  bool dev;
  String portalOrigin;
  String sandboxOrigin;
  bool allowSameSiteSandbox;
  bool allowAllOrigins;
  bool allowAnonymousAgents;
  bool? allowForceRekey;
  String nodeSecretsFile;
  String boundKeysFile;
  String signalSecret;
  String trustedProxies;
  String clientIpHeader;
  int maxIpConns;
  int maxIpMsgs;
  String metricsAddr;
  String logLevel;
  String logFormat;
  bool autoStart;

  SignalServerConfig({
    this.addr = '127.0.0.1:8888',
    this.staticDir = '',
    this.tlsAuto = false,
    this.tlsCert = '',
    this.tlsKey = '',
    this.dev = true,
    this.portalOrigin = '',
    this.sandboxOrigin = '',
    this.allowSameSiteSandbox = false,
    this.allowAllOrigins = false,
    this.allowAnonymousAgents = false,
    this.allowForceRekey,
    this.nodeSecretsFile = '',
    this.boundKeysFile = '',
    this.signalSecret = '',
    this.trustedProxies = '',
    this.clientIpHeader = '',
    this.maxIpConns = 64,
    this.maxIpMsgs = 120,
    this.metricsAddr = '127.0.0.1:9090',
    this.logLevel = 'info',
    this.logFormat = 'text',
    this.autoStart = false,
  });

  Map<String, dynamic> toJson({bool includeSecrets = true}) => {
    'addr': addr,
    'static_dir': staticDir,
    'tls_auto': tlsAuto,
    'tls_cert': tlsCert,
    'tls_key': tlsKey,
    'dev': dev,
    'portal_origin': portalOrigin,
    'sandbox_origin': sandboxOrigin,
    'allow_same_site_sandbox': allowSameSiteSandbox,
    'allow_all_origins': allowAllOrigins,
    'allow_anonymous_agents': allowAnonymousAgents,
    'allow_force_rekey': ?allowForceRekey,
    'node_secrets_file': nodeSecretsFile,
    'bound_keys_file': boundKeysFile,
    if (includeSecrets) 'signal_secret': signalSecret,
    'trusted_proxies': trustedProxies,
    'client_ip_header': clientIpHeader,
    'max_ip_conns': maxIpConns,
    'max_ip_msgs': maxIpMsgs,
    'metrics_addr': metricsAddr,
    'log_level': logLevel,
    'log_format': logFormat,
    'auto_start': autoStart,
  };

  factory SignalServerConfig.fromUpstreamMap(Map<String, dynamic> map) {
    if (map.containsKey('max_ip_conns') && map['max_ip_conns'] != null) {
      final v = map['max_ip_conns'];
      if (v is! int || v < 1 || v > 10000) {
        throw const FormatException('max_ip_conns must be an integer between 1 and 10000.');
      }
    }
    if (map.containsKey('max_ip_msgs') && map['max_ip_msgs'] != null) {
      final v = map['max_ip_msgs'];
      if (v is! int || v < 1 || v > 100000) {
        throw const FormatException('max_ip_msgs must be an integer between 1 and 100000.');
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
    final rawAnon = map['allow_anonymous_agents'];
    if (rawAnon != null && rawAnon is! bool) {
      throw const FormatException('allow_anonymous_agents must be a boolean.');
    }
    final allowAnon = rawAnon == true;
    final rawNodeSecrets = map['node_secrets_file'];
    if (rawNodeSecrets != null && rawNodeSecrets is! String) {
      throw const FormatException('node_secrets_file must be a string.');
    }
    final hasSecret = (map['signal_secret'] as String?)?.isNotEmpty ?? false;
    final hasSecretsFile = (rawNodeSecrets as String?)?.trim().isNotEmpty ?? false;
    if (allowAnon && (hasSecret || hasSecretsFile)) {
      throw const FormatException(
        'allow_anonymous_agents cannot be combined with signal_secret or node_secrets_file.',
      );
    }
    return SignalServerConfig.fromJson({
      ...map,
      'static_dir': map['static_dir'] ?? map['static'],
      'metrics_addr': map['metrics_addr'] ?? '',
      'log_level': ?validatedLogLevel,
      'log_format': ?validatedLogFormat,
      'auto_start': false,
    });
  }

  factory SignalServerConfig.fromJson(Map<String, dynamic> json) {
    String? optStr(String key) {
      final raw = json[key];
      if (raw == null) return null;
      if (raw is! String) throw FormatException('$key must be a string.');
      return raw;
    }

    bool? optNullableBool(String key) {
      final raw = json[key];
      if (raw == null) return null;
      if (raw is! bool) throw FormatException('$key must be a boolean.');
      return raw;
    }

    int optInt(String key, {required int fallback}) {
      final raw = json[key];
      if (raw == null) return fallback;
      if (raw is! int) throw FormatException('$key must be an integer.');
      return raw;
    }

    return SignalServerConfig(
      addr: optStr('addr') ?? '127.0.0.1:8888',
      staticDir: optStr('static_dir') ?? '',
      tlsAuto: optNullableBool('tls_auto') ?? false,
      tlsCert: optStr('tls_cert') ?? '',
      tlsKey: optStr('tls_key') ?? '',
      dev: optNullableBool('dev') ?? false,
      portalOrigin: optStr('portal_origin') ?? '',
      sandboxOrigin: optStr('sandbox_origin') ?? '',
      allowSameSiteSandbox: optNullableBool('allow_same_site_sandbox') ?? false,
      allowAllOrigins: optNullableBool('allow_all_origins') ?? false,
      allowAnonymousAgents: optNullableBool('allow_anonymous_agents') ?? false,
      allowForceRekey: optNullableBool('allow_force_rekey'),
      nodeSecretsFile: optStr('node_secrets_file') ?? '',
      boundKeysFile: optStr('bound_keys_file') ?? '',
      signalSecret: optStr('signal_secret') ?? '',
      trustedProxies: optStr('trusted_proxies') ?? '',
      clientIpHeader: optStr('client_ip_header') ?? '',
      maxIpConns: optInt('max_ip_conns', fallback: 64).clamp(1, 10000),
      maxIpMsgs: optInt('max_ip_msgs', fallback: 120).clamp(1, 100000),
      metricsAddr: optStr('metrics_addr') ?? '127.0.0.1:9090',
      logLevel: GatewayValidators.normalizeLogLevel(optStr('log_level')),
      logFormat: GatewayValidators.normalizeLogFormat(optStr('log_format')),
      autoStart: optNullableBool('auto_start') ?? false,
    );
  }

  String toYamlString({bool includeSecrets = false}) {
    final fields = <String, Object>{
      'addr': addr,
      if (staticDir.isNotEmpty) 'static_dir': staticDir,
      if (tlsAuto) 'tls_auto': true,
      if (!tlsAuto && tlsCert.isNotEmpty) 'tls_cert': tlsCert,
      if (!tlsAuto && tlsKey.isNotEmpty) 'tls_key': tlsKey,
      if (dev) 'dev': true,
      if (!dev && portalOrigin.isNotEmpty) 'portal_origin': portalOrigin,
      if (!dev && sandboxOrigin.isNotEmpty) 'sandbox_origin': sandboxOrigin,
      if (!dev && allowSameSiteSandbox) 'allow_same_site_sandbox': true,
      if (allowAllOrigins) 'allow_all_origins': true,
      if (allowAnonymousAgents) 'allow_anonymous_agents': true,
      'allow_force_rekey': ?allowForceRekey,
      if (nodeSecretsFile.isNotEmpty) 'node_secrets_file': nodeSecretsFile,
      if (boundKeysFile.isNotEmpty) 'bound_keys_file': boundKeysFile,
      if (includeSecrets && !allowAnonymousAgents && signalSecret.isNotEmpty)
        'signal_secret': signalSecret,
      if (trustedProxies.isNotEmpty) 'trusted_proxies': trustedProxies,
      if (clientIpHeader.isNotEmpty) 'client_ip_header': clientIpHeader,
      'max_ip_conns': maxIpConns,
      'max_ip_msgs': maxIpMsgs,
      if (metricsAddr.isNotEmpty) 'metrics_addr': metricsAddr,
      if (logLevel != 'info') 'log_level': logLevel,
      if (logFormat != 'text') 'log_format': logFormat,
    };
    return fields.entries.map((entry) => '${entry.key}: ${jsonEncode(entry.value)}\n').join();
  }

  bool get usesTls => tlsAuto || (tlsCert.trim().isNotEmpty && tlsKey.trim().isNotEmpty);

  static String normalizeLoopbackHostPort(String rawAddr) {
    final trimmed = rawAddr.trim();
    if (trimmed.isEmpty) return '127.0.0.1:8888';
    if (trimmed.startsWith(':')) return '127.0.0.1$trimmed';
    final wildcard = RegExp(r'^(?:0\.0\.0\.0|\[::\]|\[0:0:0:0:0:0:0:0\])(:\d+)$')
        .firstMatch(trimmed);
    if (wildcard != null) return '127.0.0.1${wildcard.group(1)}';
    if (RegExp(r'^\d+$').hasMatch(trimmed)) return '127.0.0.1:$trimmed';
    return trimmed;
  }

  String get portalWebUrl {
    if (!dev && portalOrigin.isNotEmpty) return portalOrigin;
    final hostPort = normalizeLoopbackHostPort(addr);
    final scheme = usesTls ? 'https' : 'http';
    return '$scheme://$hostPort';
  }
}
