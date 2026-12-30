part of 'validators.dart';

final RegExp _hostPortRe = RegExp(r'^[a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?(?::[0-9]{1,5})?$');
final RegExp _originHostRe = RegExp(r'^[a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?$');
final RegExp _dnsLabelRe = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
final RegExp _rfc7064StunUriRe = RegExp(
  r'^stuns?:(\[[0-9a-fA-F:]+\]|[A-Za-z0-9.-]+)(?::(\d{1,5}))?$',
  caseSensitive: false,
);
final RegExp _rfc7065TurnUriRe = RegExp(
  r'^turns?:(\[[0-9a-fA-F:]+\]|[A-Za-z0-9.-]+)(?::(\d{1,5}))?(?:\?transport=(udp|tcp))?$',
  caseSensitive: false,
);
final RegExp _illegalAuthorityCharsRe = RegExp(r'''[ \t\\;'"<>]''');
final RegExp _digitsOnlyRe = RegExp(r'^\d+$');

int _firstDelimiterIndex(String s) {
  var best = -1;
  for (final sep in const ['/', '?', '#']) {
    final idx = s.indexOf(sep);
    if (idx >= 0 && (best < 0 || idx < best)) best = idx;
  }
  return best;
}

({String host, String? portStr, bool isIpv6})? _splitRawHostPort(String hostPort) {
  if (hostPort.isEmpty || _illegalAuthorityCharsRe.hasMatch(hostPort)) return null;
  if (hostPort.startsWith('[')) {
    final closeIdx = hostPort.indexOf(']');
    if (closeIdx <= 1) return null;
    final ipv6 = hostPort.substring(1, closeIdx);
    if (ipv6.contains('%') || InternetAddress.tryParse(ipv6)?.type != InternetAddressType.IPv6) {
      return null;
    }
    final tail = hostPort.substring(closeIdx + 1);
    if (tail.isEmpty) return (host: ipv6, portStr: null, isIpv6: true);
    if (!tail.startsWith(':')) return null;
    final portStr = tail.substring(1);
    return portStr.isEmpty ? null : (host: ipv6, portStr: portStr, isIpv6: true);
  }
  if (hostPort.contains(']') || hostPort.contains('%')) return null;
  final firstColon = hostPort.indexOf(':');
  if (firstColon != hostPort.lastIndexOf(':')) return null;
  if (firstColon >= 0) {
    final host = hostPort.substring(0, firstColon);
    final portStr = hostPort.substring(firstColon + 1);
    return (host.isEmpty || portStr.isEmpty) ? null : (host: host, portStr: portStr, isIpv6: false);
  }
  return (host: hostPort, portStr: null, isIpv6: false);
}

bool _isValidExplicitPort(String portStr) {
  if (!_digitsOnlyRe.hasMatch(portStr) || portStr.startsWith('0')) return false;
  final port = int.tryParse(portStr);
  return port != null && port >= 1 && port <= 65535;
}

/// Unmaps IPv4-mapped IPv6 (`::ffff:a.b.c.d`) to IPv4, mirroring Go `netip.Addr.Unmap()`.
InternetAddress _unmapIp(InternetAddress ip) {
  if (ip.type != InternetAddressType.IPv6) return ip;
  final raw = ip.rawAddress;
  if (raw.length != 16 || raw[10] != 0xff || raw[11] != 0xff) return ip;
  for (var i = 0; i < 10; i++) {
    if (raw[i] != 0) return ip;
  }
  return InternetAddress.fromRawAddress(
    Uint8List.fromList(raw.sublist(12, 16)),
    type: InternetAddressType.IPv4,
  );
}

InternetAddress? _parseUnmappedIp(String rawHost) {
  final zoneIdx = rawHost.indexOf('%');
  final ip = InternetAddress.tryParse(zoneIdx >= 0 ? rawHost.substring(0, zoneIdx) : rawHost);
  return ip == null ? null : _unmapIp(ip);
}

String? _validateSchemeUrl(
  String? raw, {
  required List<String> allowedSchemes,
  required bool allowEmpty,
  required bool allowPath,
  required String labelZh,
  required String labelEn,
  required String schemeHintZh,
  required String schemeHintEn,
  AppI18n? i18n,
}) {
  final l = i18n ?? AppI18n();
  final value = raw ?? '';
  if (GatewayValidators._hasControlChar(value)) {
    return l.pick('$labelZh包含非法控制字符', '$labelEn contains control characters');
  }
  final trimmed = value.trim();
  if (trimmed.isEmpty) return allowEmpty ? null : l.pick('请输入$labelZh', '$labelEn is required');
  final lower = trimmed.toLowerCase();
  int? schemeLen;
  for (final scheme in allowedSchemes) {
    if (lower.startsWith('$scheme://')) {
      schemeLen = scheme.length + 3;
      break;
    }
  }
  if (schemeLen == null) return l.pick(schemeHintZh, schemeHintEn);
  final afterScheme = trimmed.substring(schemeLen);
  final delimIdx = _firstDelimiterIndex(afterScheme);
  final rawAuthority = delimIdx < 0 ? afterScheme : afterScheme.substring(0, delimIdx);
  final rest = delimIdx < 0 ? '' : afterScheme.substring(delimIdx);

  if (rawAuthority.contains('@')) {
    return l.pick('$labelZh不允许包含用户名或密码', '$labelEn must not contain credentials');
  }
  if (!allowPath && rest.isNotEmpty && rest != '/') {
    return l.pick(
      '上游 v5.0.1+ 要求门户地址仅为纯源地址（不含子路径、查询或 #）',
      'Requires pure origin without path/query/fragment',
    );
  }
  if (allowPath && (rest.contains('?') || rest.contains('#'))) {
    return l.pick('$labelZh不能包含查询参数 (?) 或片段 (#)', '$labelEn must not contain query or fragment');
  }
  final split = _splitRawHostPort(rawAuthority);
  if (split == null || (!split.isIpv6 && split.host.replaceAll('.', '').isEmpty)) {
    return l.pick('$labelZh主机名或端口格式无效', 'Malformed $labelEn host or port');
  }
  if (split.portStr != null && !_isValidExplicitPort(split.portStr!)) {
    return l.pick(
      '$labelZh端口须在 1~65535 之间（无前导零）',
      '$labelEn port must be 1-65535 (no leading zeros)',
    );
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      !allowedSchemes.contains(uri.scheme.toLowerCase()) ||
      uri.hasQuery ||
      uri.hasFragment) {
    return l.pick(schemeHintZh, schemeHintEn);
  }
  return null;
}

String? _validatePortalUrlImpl(String? raw, {AppI18n? i18n}) => _validateSchemeUrl(
  raw,
  allowedSchemes: const ['https', 'http'],
  allowEmpty: true,
  allowPath: false,
  labelZh: '门户地址',
  labelEn: 'Portal URL',
  schemeHintZh: '须为合法的 http:// 或 https:// 源地址（例如 https://portal.example.com）',
  schemeHintEn: 'Must be a valid http:// or https:// origin (e.g. https://portal.example.com)',
  i18n: i18n,
);

String _normalizePortalOriginImpl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.host.isEmpty || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return trimmed.replaceFirst(RegExp(r'/+$'), '');
  }
  return uri.origin;
}

String? _validateTargetUrlImpl(String? raw, {AppI18n? i18n}) => _validateSchemeUrl(
  raw,
  allowedSchemes: const ['https', 'http'],
  allowEmpty: false,
  allowPath: true,
  labelZh: '目标 URL',
  labelEn: 'Target URL',
  schemeHintZh: '请输入合法的 http:// 或 https:// 目标地址（例如 http://127.0.0.1:8080）',
  schemeHintEn: 'Enter a valid http:// or https:// target URL (e.g. http://127.0.0.1:8080)',
  i18n: i18n,
);

String? _validateSignalUrlImpl(String? raw, {AppI18n? i18n}) => _validateSchemeUrl(
  raw,
  allowedSchemes: const ['wss', 'ws'],
  allowEmpty: false,
  allowPath: true,
  labelZh: '信令地址',
  labelEn: 'Signaling URL',
  schemeHintZh: '信令地址必须以 ws:// 或 wss:// 开头（例如 wss://portal.example.com/ws）',
  schemeHintEn: 'Signaling URL must start with ws:// or wss:// (e.g. wss://portal.example.com/ws)',
  i18n: i18n,
);

String? _validateHostPortImpl(
  String? raw, {
  required String fieldLabelZh,
  required String fieldLabelEn,
  AppI18n? i18n,
}) {
  final l = i18n ?? AppI18n();
  final value = raw ?? '';
  if (GatewayValidators._hasControlChar(value)) {
    return l.pick('$fieldLabelZh包含非法控制字符', '$fieldLabelEn contains control characters');
  }
  final trimmed = value.trim().toLowerCase();
  if (trimmed.isEmpty) return null;
  if (!_hostPortRe.hasMatch(trimmed) || trimmed.contains('..')) {
    return l.pick(
      '$fieldLabelZh格式无效（须为 host 或 host:port）',
      'Invalid $fieldLabelEn (host or host:port)',
    );
  }
  final colon = trimmed.lastIndexOf(':');
  if (colon > 0 && !_isValidExplicitPort(trimmed.substring(colon + 1))) {
    return l.pick('$fieldLabelZh端口须为 1~65535（无前导零）', '$fieldLabelEn port must be 1-65535');
  }
  return null;
}

String? _validateSniImpl(String? raw, {AppI18n? i18n}) {
  final l = i18n ?? AppI18n();
  final value = raw ?? '';
  if (GatewayValidators._hasControlChar(value)) {
    return l.pick('TLS SNI 包含非法控制字符', 'TLS SNI contains control characters');
  }
  final trimmed = value.trim().toLowerCase();
  if (trimmed.isEmpty) return null;
  final unbracketed = trimmed.startsWith('[') && trimmed.endsWith(']')
      ? trimmed.substring(1, trimmed.length - 1)
      : trimmed;
  if (InternetAddress.tryParse(unbracketed) != null) {
    return l.pick(
      'TLS SNI 须为纯 DNS 主机名，不能为 IP 地址（RFC 6066）',
      'TLS SNI must be a DNS hostname, not an IP',
    );
  }
  if (RegExp(r'://|[/\\?#@ ]').hasMatch(trimmed)) {
    return l.pick('TLS SNI 不能包含协议、路径或空格', 'TLS SNI must not contain scheme, path, or spaces');
  }
  if (trimmed.contains(':')) {
    return l.pick('TLS SNI 不能包含端口 (:)，请仅填写纯主机名', 'TLS SNI must not include a port (:)');
  }
  if (trimmed.length > 253 ||
      trimmed.startsWith('.') ||
      trimmed.endsWith('.') ||
      trimmed.contains('..') ||
      trimmed.split('.').any((label) => !_dnsLabelRe.hasMatch(label))) {
    return l.pick('TLS SNI 主机名格式无效（RFC 6066）', 'Invalid TLS SNI hostname (RFC 6066)');
  }
  return null;
}

String? _validateProxyUrlImpl(String? raw, {AppI18n? i18n}) {
  final l = i18n ?? AppI18n();
  String bad() => l.pick('代理地址格式无效（例如 socks5://127.0.0.1:1080）', 'Invalid proxy URL');
  final value = raw ?? '';
  if (GatewayValidators._hasControlChar(value)) {
    return l.pick('代理地址包含非法控制字符', 'Proxy URL contains control characters');
  }
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  final sep = trimmed.indexOf('://');
  if (sep <= 0) return bad();
  final scheme = trimmed.substring(0, sep).toLowerCase();
  if (!const {'http', 'https', 'socks5', 'socks5h'}.contains(scheme)) {
    return l.pick(
      '仅支持 http、https、socks5 或 socks5h 代理协议',
      'Supported proxy schemes: http, https, socks5, socks5h',
    );
  }
  final afterScheme = trimmed.substring(sep + 3);
  final delimIdx = _firstDelimiterIndex(afterScheme);
  final rawAuthority = delimIdx < 0 ? afterScheme : afterScheme.substring(0, delimIdx);
  if (rawAuthority.isEmpty) return bad();
  final atIdx = rawAuthority.lastIndexOf('@');
  if (atIdx >= 0 && RegExp(r'[ \t]').hasMatch(rawAuthority.substring(0, atIdx))) {
    return l.pick('代理认证信息不能包含未编码的空白字符', 'Proxy credentials must not contain whitespace');
  }
  final split = _splitRawHostPort(atIdx >= 0 ? rawAuthority.substring(atIdx + 1) : rawAuthority);
  if (split == null) return bad();
  if (split.portStr != null && !_isValidExplicitPort(split.portStr!)) {
    return l.pick('代理端口须在 1~65535 之间', 'Proxy port must be 1-65535');
  }
  final uri = Uri.tryParse(trimmed);
  return (uri == null || uri.host.isEmpty) ? bad() : null;
}

String? _validateIceHostPort(String host, String? portStr, String tag, AppI18n l) {
  if (host.replaceAll('.', '').isEmpty ||
      host.startsWith('.') ||
      host.endsWith('.') ||
      host.contains('..')) {
    return l.pick('$tag 主机名 "$host" 格式无效', 'Invalid $tag hostname "$host"');
  }
  if (host.startsWith('[') && host.endsWith(']')) {
    final ipv6 = host.substring(1, host.length - 1);
    if (InternetAddress.tryParse(ipv6)?.type != InternetAddressType.IPv6) {
      return l.pick('$tag IPv6 地址无效', 'Invalid $tag IPv6 host');
    }
  }
  if (portStr != null && !_isValidExplicitPort(portStr)) {
    return l.pick('$tag 端口须在 1~65535 之间（无前导零）', '$tag port must be 1-65535 (no leading zeros)');
  }
  return null;
}

String? _validateStunServersImpl(String? raw, {AppI18n? i18n}) {
  final l = i18n ?? AppI18n();
  final value = raw ?? '';
  if (GatewayValidators._hasControlChar(value)) {
    return l.pick('STUN 地址包含非法控制字符', 'STUN list contains control characters');
  }
  final trimmed = value.trim();
  if (trimmed.isEmpty || trimmed.toLowerCase() == 'none' || trimmed.toLowerCase() == 'off') {
    return null;
  }
  final parts = trimmed.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  if (parts.isEmpty) return l.pick('未找到有效的 STUN 服务器条目', 'No valid STUN entries found');
  for (final entry in parts) {
    if (entry.contains('//')) {
      return l.pick('STUN 地址须符合 RFC 7064，不能包含 "//"', 'RFC 7064 STUN URI must not contain "//"');
    }
    final match = _rfc7064StunUriRe.firstMatch(entry);
    if (match == null) {
      return l.pick('STUN 条目 "$entry" 格式无效，须符合 stun[s]:host[:port]', 'Invalid STUN entry "$entry"');
    }
    final err = _validateIceHostPort(match.group(1)!, match.group(2), 'STUN', l);
    if (err != null) return err;
  }
  return null;
}

String? _validateTurnUrlImpl(String? raw, {AppI18n? i18n}) {
  final l = i18n ?? AppI18n();
  final value = raw ?? '';
  if (GatewayValidators._hasControlChar(value)) {
    return l.pick('TURN 地址包含非法控制字符', 'TURN URI contains control characters');
  }
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.contains('//')) {
    return l.pick('TURN 地址须符合 RFC 7065，不能包含 "//"', 'RFC 7065 TURN URI must not contain "//"');
  }
  final match = _rfc7065TurnUriRe.firstMatch(trimmed);
  if (match == null) {
    return l.pick('TURN 地址须符合 turn[s]:host[:port][?transport=udp|tcp]', 'Invalid TURN URI');
  }
  return _validateIceHostPort(match.group(1)!, match.group(2), 'TURN', l);
}

String? _validateSignalOriginImpl(String? raw, {required bool allowWildcard, AppI18n? i18n}) {
  final l = i18n ?? AppI18n();
  final value = raw ?? '';
  if (GatewayValidators._hasControlChar(value)) {
    return l.pick('来源地址包含非法控制字符', 'Origin contains control characters');
  }
  final s = value.trim();
  if (s.isEmpty) return null;
  if (s.contains(',')) return l.pick('仅支持填写单个来源地址，不支持逗号分隔', 'Only a single origin is supported');
  final lower = s.toLowerCase();
  String rest;
  if (lower.startsWith('https://')) {
    rest = lower.substring(8);
  } else if (lower.startsWith('http://')) {
    rest = lower.substring(7);
  } else {
    return l.pick('须以 https:// 或 http:// 开头', 'Must start with https:// or http://');
  }
  if (rest.startsWith('*.')) {
    if (!allowWildcard) {
      return l.pick('Portal 来源不允许使用通配符 (*.)', 'Wildcard not allowed in portal origin');
    }
    rest = rest.substring(2);
  }
  if (rest.isEmpty || RegExp(r'''[/\\?*#@ \t\r\n;,'"]''').hasMatch(rest)) {
    return l.pick('来源地址不能包含路径、查询参数或非法字符', 'Origin contains illegal characters or path');
  }
  var host = rest;
  if (rest.contains(':')) {
    final idx = rest.lastIndexOf(':');
    host = rest.substring(0, idx);
    if (!_isValidExplicitPort(rest.substring(idx + 1))) {
      return l.pick('来源端口须为 1~65535（无前导零）', 'Origin port must be 1-65535');
    }
  }
  if (!_originHostRe.hasMatch(host) || host.contains('..')) {
    return l.pick('来源主机名格式无效', 'Malformed origin host');
  }
  if (InternetAddress.tryParse(host) != null) {
    return l.pick('不能使用纯 IP 作为 Portal 或 Sandbox 来源，请使用域名', 'IP literals cannot be used as origin');
  }
  if (host.split('.').any((lbl) => lbl.startsWith('sbx-'))) {
    return l.pick('来源域名不能包含保留标签 sbx-*', 'Origin cannot contain reserved label "sbx-*"');
  }
  if (host != 'localhost' && !host.endsWith('.localhost') && !host.contains('.')) {
    return l.pick('请填写完整域名（例如 portal.example.com）', 'Enter a full domain name');
  }
  return null;
}

({String host, int port})? _parseListenAddrImpl(String raw) {
  final match = RegExp(r'^(\[[^\]]+\]|[^:/?#@\s]*):(\d{1,5})$').firstMatch(raw.trim());
  if (match == null) return null;
  final port = int.tryParse(match.group(2)!);
  if (port == null || port < 0 || port > 65535) return null;
  var host = match.group(1)!;
  if (host.startsWith('[') && host.endsWith(']')) host = host.substring(1, host.length - 1);
  return (host: host, port: port);
}

bool _listenAddrsConflictImpl(String addrA, String addrB) {
  final a = _parseListenAddrImpl(addrA);
  final b = _parseListenAddrImpl(addrB);
  if (a == null || b == null || a.port == 0 || b.port == 0 || a.port != b.port) return false;
  ({String kind, InternetAddress? ip}) classify(String rawHost) {
    final h = rawHost.trim().toLowerCase();
    if (h.isEmpty || h == '::' || h == '*') return (kind: 'any', ip: null);
    if (h == '0.0.0.0') return (kind: 'any4', ip: null);
    if (h == 'localhost') return (kind: 'localhost', ip: null);
    final ip = _parseUnmappedIp(h);
    if (ip != null) {
      if (ip.address == '0.0.0.0') return (kind: 'any4', ip: null);
      if (ip.address == '::') return (kind: 'any', ip: null);
      return (kind: 'ip', ip: ip);
    }
    return (kind: 'host:$h', ip: null);
  }

  final ka = classify(a.host);
  final kb = classify(b.host);
  if (ka.kind == 'any' || kb.kind == 'any') return true;
  if (ka.kind == kb.kind) return ka.kind != 'ip' || ka.ip?.address == kb.ip?.address;
  bool matchesAny4(({String kind, InternetAddress? ip}) k) =>
      k.kind == 'localhost' || (k.kind == 'ip' && k.ip?.type == InternetAddressType.IPv4);
  if ((ka.kind == 'any4' && matchesAny4(kb)) || (kb.kind == 'any4' && matchesAny4(ka))) {
    return true;
  }
  return (ka.kind == 'localhost' && kb.kind == 'ip' && (kb.ip?.isLoopback ?? false)) ||
      (kb.kind == 'localhost' && ka.kind == 'ip' && (ka.ip?.isLoopback ?? false));
}

bool _isLoopbackListenAddrImpl(String raw) {
  final parsed = _parseListenAddrImpl(raw);
  if (parsed == null) return false;
  final h = parsed.host.trim().toLowerCase();
  if (h.isEmpty || h == '0.0.0.0' || h == '::') return false;
  if (h == 'localhost') return true;
  final ip = _parseUnmappedIp(h);
  return ip != null && ip.isLoopback;
}

final Set<String> _twoLevelTlds = 'co.uk|org.uk|gov.uk|ac.uk|com.cn|net.cn|org.cn|gov.cn|com.au|net.au|co.jp|ne.jp|com.tw|com.hk|com.sg'
    .split('|')
    .toSet();

String _approximateRegistrableDomainImpl(String rawHost) {
  var host = rawHost
      .trim()
      .toLowerCase()
      .replaceFirst(RegExp(r'^https?://'), '')
      .replaceFirst(RegExp(r'^\*\.'), '');
  final slash = host.indexOf('/');
  if (slash >= 0) host = host.substring(0, slash);
  final colon = host.lastIndexOf(':');
  if (colon > 0) host = host.substring(0, colon);
  final labels = host.split('.').where((s) => s.isNotEmpty).toList();
  if (labels.length <= 2) return host;
  final lastTwo = labels.sublist(labels.length - 2).join('.');
  return (_twoLevelTlds.contains(lastTwo) && labels.length >= 3)
      ? labels.sublist(labels.length - 3).join('.')
      : lastTwo;
}
