/// Upstream-aligned Caddy & Nginx reverse-proxy template builders matching
/// `WebRTC-Gateway` `v5.1.0` (`docs/.vitepress/theme/config-generator/generator.mjs`
/// and `deploy/nginx/webrtc-gateway.conf`).
class ReverseProxyTemplates {
  static ({String host, String port}) _extractHostPort(
    String origin, {
    required String fallbackHost,
  }) {
    final trimmed = origin.trim().toLowerCase();
    if (trimmed.isEmpty) return (host: fallbackHost, port: '');
    final withoutScheme = trimmed.replaceFirst(RegExp(r'^https?://'), '');
    final isWildcard = withoutScheme.startsWith('*.');
    final body = isWildcard ? withoutScheme.substring(2) : withoutScheme;
    final slash = body.indexOf('/');
    final authority = slash >= 0 ? body.substring(0, slash) : body;
    final colon = authority.lastIndexOf(':');
    var host = authority;
    var port = '';
    if (colon > 0 && RegExp(r'^\d+$').hasMatch(authority.substring(colon + 1))) {
      host = authority.substring(0, colon);
      port = authority.substring(colon + 1);
    }
    if (host.isEmpty) host = fallbackHost;
    return (host: isWildcard ? '*.$host' : host, port: port);
  }

  static String _normalizeUpstream(String listenAddr) {
    final trimmed = listenAddr.trim();
    if (trimmed.isEmpty) return '127.0.0.1:8888';
    if (trimmed.startsWith(':')) return '127.0.0.1$trimmed';
    final wildcard = RegExp(r'^(?:0\.0\.0\.0|\[::\]):(\d+)$').firstMatch(trimmed);
    if (wildcard != null) return '127.0.0.1:${wildcard.group(1)}';
    return trimmed;
  }

  /// Builds a Caddy v2 snippet aligned with upstream `buildServerCaddySnippet`.
  static String buildCaddy({
    required String portalOrigin,
    required String sandboxOrigin,
    required String listenAddr,
  }) {
    final portal = _extractHostPort(
      portalOrigin,
      fallbackHost: 'portal.example.com',
    );
    final sandbox = _extractHostPort(
      sandboxOrigin,
      fallbackHost: '*.sandbox.example.net',
    );
    final isWildcard = sandbox.host.startsWith('*.');
    final upstream = _normalizeUpstream(listenAddr);
    final customPortalPort = portal.port.isNotEmpty && portal.port != '443';
    final customSandboxPort = sandbox.port.isNotEmpty && sandbox.port != '443';
    final hasNon443 = customPortalPort || customSandboxPort;
    final portalAddr = customPortalPort
        ? 'https://${portal.host}:${portal.port}'
        : portal.host;
    final sandboxAddr = customSandboxPort
        ? 'https://${sandbox.host}:${sandbox.port}'
        : sandbox.host;

    final lines = <String>[
      if (portal.port == '80' || sandbox.port == '80')
        '# WARNING: Avoid custom HTTPS port :80 with Caddy; use :443 or a non-80 port (e.g. :8443).',
      '$portalAddr, $sandboxAddr {',
    ];
    if (isWildcard) {
      lines.addAll([
        '    tls {',
        '        # Wildcard DNS-01 requires a Caddy build with your DNS plugin',
        '        dns cloudflare {env.CF_API_TOKEN}',
        '    }',
      ]);
    }
    lines.add('    reverse_proxy $upstream {');
    if (hasNon443) {
      lines.addAll([
        '        # Preserve non-443 host:port so signal Host allowlist does not return 421:',
        '        header_up Host {http.request.hostport}',
      ]);
    } else {
      lines.addAll([
        '        # On non-443 ports (e.g. :8443), explicitly preserve host:port:',
        '        # header_up Host {http.request.hostport}',
      ]);
    }
    lines.addAll([
      '    }',
      '}',
    ]);
    return lines.join('\n');
  }

  /// Builds an Nginx snippet aligned with upstream `buildServerNginxSnippet`.
  static String buildNginx({
    required String portalOrigin,
    required String sandboxOrigin,
    required String listenAddr,
    bool separateCerts = true,
  }) {
    final portal = _extractHostPort(
      portalOrigin,
      fallbackHost: 'portal.example.com',
    );
    final sandbox = _extractHostPort(
      sandboxOrigin,
      fallbackHost: '*.sandbox.example.net',
    );
    final upstream = _normalizeUpstream(listenAddr);
    final listenPort = portal.port.isNotEmpty ? portal.port : '443';
    final sandboxListenPort = sandbox.port.isNotEmpty ? sandbox.port : '443';

    final wsLocation = [
      '    location /ws/ {',
      '        proxy_pass http://$upstream;',
      '        proxy_http_version 1.1;',
      '        proxy_set_header Upgrade \$http_upgrade;',
      '        proxy_set_header Connection \$connection_upgrade;',
      '        proxy_set_header Host \$http_host;',
      '        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;',
      '        proxy_set_header X-Forwarded-Proto \$scheme;',
      '        proxy_read_timeout 3600s;',
      '        proxy_send_timeout 3600s;',
      '        proxy_buffering off;',
      '    }',
    ];
    final rootLocation = [
      '    location / {',
      '        proxy_pass http://$upstream;',
      '        proxy_http_version 1.1;',
      '        proxy_set_header Host \$http_host;',
      '        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;',
      '        proxy_set_header X-Forwarded-Proto \$scheme;',
      '    }',
    ];

    if (separateCerts || listenPort != sandboxListenPort) {
      final sandboxCertHost = sandbox.host.replaceFirst(RegExp(r'^\*\.'), '');
      final portalCert = '/etc/letsencrypt/live/${portal.host}/fullchain.pem';
      final portalKey = '/etc/letsencrypt/live/${portal.host}/privkey.pem';
      final sandboxCert = separateCerts
          ? '/etc/letsencrypt/live/$sandboxCertHost/fullchain.pem'
          : portalCert;
      final sandboxKey = separateCerts
          ? '/etc/letsencrypt/live/$sandboxCertHost/privkey.pem'
          : portalKey;
      return [
        'map \$http_upgrade \$connection_upgrade {',
        '    default upgrade;',
        "    ''      close;",
        '}',
        '',
        '# Portal domain',
        'server {',
        '    listen $listenPort ssl http2;',
        '    server_name ${portal.host};',
        '',
        '    ssl_certificate     $portalCert;',
        '    ssl_certificate_key $portalKey;',
        '',
        ...wsLocation,
        '',
        ...rootLocation,
        '}',
        '',
        '# Sandbox domain',
        'server {',
        '    listen $sandboxListenPort ssl http2;',
        '    server_name ${sandbox.host};',
        '',
        '    ssl_certificate     $sandboxCert;',
        '    ssl_certificate_key $sandboxKey;',
        '',
        ...rootLocation,
        '}',
      ].join('\n');
    }

    return [
      'map \$http_upgrade \$connection_upgrade {',
      '    default upgrade;',
      "    ''      close;",
      '}',
      '',
      'server {',
      '    listen $listenPort ssl http2;',
      '    server_name ${portal.host} ${sandbox.host};',
      '',
      '    ssl_certificate     /etc/letsencrypt/live/${portal.host}/fullchain.pem;',
      '    ssl_certificate_key /etc/letsencrypt/live/${portal.host}/privkey.pem;',
      '',
      ...wsLocation,
      '',
      ...rootLocation,
      '}',
    ].join('\n');
  }
}
