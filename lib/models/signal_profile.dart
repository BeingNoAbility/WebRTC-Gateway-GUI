import 'dart:convert';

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
    'auto_start': autoStart,
  };

  factory SignalServerConfig.fromUpstreamMap(Map<String, dynamic> map) =>
      SignalServerConfig.fromJson({
        ...map,
        'static_dir': map['static_dir'] ?? map['static'],
        'metrics_addr': map['metrics_addr'] ?? '',
        'auto_start': false,
      });

  factory SignalServerConfig.fromJson(Map<String, dynamic> json) =>
      SignalServerConfig(
        addr: json['addr'] as String? ?? '127.0.0.1:8888',
        staticDir: json['static_dir'] as String? ?? '',
        tlsAuto: json['tls_auto'] as bool? ?? false,
        tlsCert: json['tls_cert'] as String? ?? '',
        tlsKey: json['tls_key'] as String? ?? '',
        dev: json['dev'] as bool? ?? false,
        portalOrigin: json['portal_origin'] as String? ?? '',
        sandboxOrigin: json['sandbox_origin'] as String? ?? '',
        allowSameSiteSandbox: json['allow_same_site_sandbox'] as bool? ?? false,
        allowAllOrigins: json['allow_all_origins'] as bool? ?? false,
        allowAnonymousAgents: json['allow_anonymous_agents'] as bool? ?? false,
        allowForceRekey: json['allow_force_rekey'] as bool?,
        nodeSecretsFile: json['node_secrets_file'] as String? ?? '',
        boundKeysFile: json['bound_keys_file'] as String? ?? '',
        signalSecret: json['signal_secret'] as String? ?? '',
        trustedProxies: json['trusted_proxies'] as String? ?? '',
        clientIpHeader: json['client_ip_header'] as String? ?? '',
        maxIpConns: (json['max_ip_conns'] as int? ?? 64).clamp(1, 10000),
        maxIpMsgs: (json['max_ip_msgs'] as int? ?? 120).clamp(1, 100000),
        metricsAddr: json['metrics_addr'] as String? ?? '127.0.0.1:9090',
        autoStart: json['auto_start'] as bool? ?? false,
      );

  String toYamlString({bool includeSecrets = false}) {
    final fields = <String, Object>{
      'addr': addr,
      if (staticDir.isNotEmpty) 'static_dir': staticDir,
      if (tlsAuto) 'tls_auto': true,
      if (!tlsAuto && tlsCert.isNotEmpty) 'tls_cert': tlsCert,
      if (!tlsAuto && tlsKey.isNotEmpty) 'tls_key': tlsKey,
      if (dev) 'dev': true,
      if (portalOrigin.isNotEmpty) 'portal_origin': portalOrigin,
      if (sandboxOrigin.isNotEmpty) 'sandbox_origin': sandboxOrigin,
      if (allowSameSiteSandbox) 'allow_same_site_sandbox': true,
      if (allowAllOrigins) 'allow_all_origins': true,
      if (allowAnonymousAgents) 'allow_anonymous_agents': true,
      'allow_force_rekey': ?allowForceRekey,
      if (nodeSecretsFile.isNotEmpty) 'node_secrets_file': nodeSecretsFile,
      if (boundKeysFile.isNotEmpty) 'bound_keys_file': boundKeysFile,
      if (includeSecrets && signalSecret.isNotEmpty)
        'signal_secret': signalSecret,
      if (trustedProxies.isNotEmpty) 'trusted_proxies': trustedProxies,
      if (clientIpHeader.isNotEmpty) 'client_ip_header': clientIpHeader,
      'max_ip_conns': maxIpConns,
      'max_ip_msgs': maxIpMsgs,
      if (metricsAddr.isNotEmpty) 'metrics_addr': metricsAddr,
    };
    return fields.entries
        .map((entry) => '${entry.key}: ${jsonEncode(entry.value)}\n')
        .join();
  }

  bool get usesTls =>
      tlsAuto || (tlsCert.trim().isNotEmpty && tlsKey.trim().isNotEmpty);

  static String normalizeLoopbackHostPort(String rawAddr) {
    final trimmed = rawAddr.trim();
    if (trimmed.isEmpty) return '127.0.0.1:8888';
    if (trimmed.startsWith(':')) return '127.0.0.1$trimmed';
    final wildcard = RegExp(
      r'^(?:0\.0\.0\.0|\[::\]|\[0:0:0:0:0:0:0:0\])(:\d+)$',
    ).firstMatch(trimmed);
    if (wildcard != null) return '127.0.0.1${wildcard.group(1)}';
    if (RegExp(r'^\d+$').hasMatch(trimmed)) return '127.0.0.1:$trimmed';
    return trimmed;
  }

  String get portalWebUrl {
    if (portalOrigin.isNotEmpty) return portalOrigin;
    final hostPort = normalizeLoopbackHostPort(addr);
    final scheme = usesTls ? 'https' : 'http';
    return '$scheme://$hostPort';
  }
}
