import 'dart:convert';
import 'dart:io';

import 'i18n.dart';

/// Client-side validators kept in strict parity with upstream WebRTC-Gateway
/// v5.0.2 (`cmd/agent/main.go`, `cmd/signal/main.go`, `pkg/config/loader.go`,
/// `pkg/signaling/dto.go`, `pkg/signaling/origin.go`, `pkg/agent/identity.go`).
class GatewayValidators {
  static const int minSignalSecretBytes = 16;

  static final RegExp _nodeIdRe = RegExp(
    r'^[a-z0-9](?:[a-z0-9.-]{0,61}[a-z0-9])?$',
  );
  static final RegExp _hostPortRe = RegExp(
    r'^[a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?(?::[0-9]{1,5})?$',
  );
  static final RegExp _originHostRe = RegExp(
    r'^[a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?$',
  );
  static final RegExp _rfc7065TurnUriRe = RegExp(
    r'^turns?:(\[[0-9a-fA-F:]+\]|[A-Za-z0-9.-]+)(?::(\d{1,5}))?(?:\?transport=(udp|tcp))?$',
    caseSensitive: false,
  );
  // Includes U+0085 NEL alongside standard Unicode whitespace, matching Go strings.TrimSpace.
  static final RegExp _unicodeWhitespaceOnlyRe = RegExp(
    r'^[\s\u0085\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000]*$',
  );

  /// Normalizes a Node ID to lowercase trimmed form (mirrors Go `NormalizeAndValidateNodeID`).
  static String normalizeNodeId(String raw) => raw.trim().toLowerCase();

  /// Validates Node ID syntax matching `pkg/signaling/dto.go:NormalizeAndValidateNodeID`.
  static String? validateNodeId(String? raw, {AppI18n? i18n}) {
    final l = i18n ?? AppI18n();
    final id = normalizeNodeId(raw ?? '');
    if (id.isEmpty) {
      return l.pick('请输入 Node ID', 'Node ID is required');
    }
    if (id.startsWith('sbx-')) {
      return l.pick(
        'Node ID 不能以保留前缀 sbx- 开头',
        'Node ID must not start with reserved prefix "sbx-"',
      );
    }
    if (id.contains('..')) {
      return l.pick(
        'Node ID 不能包含连续点号 (..)',
        'Node ID must not contain consecutive dots (..)',
      );
    }
    if (id.contains('_')) {
      return l.pick(
        'Node ID 不允许包含下划线 (_)，请改用横杠 (-) 或点 (.)',
        'Node ID cannot contain underscores (_); use hyphens (-) or dots (.)',
      );
    }
    if (!_nodeIdRe.hasMatch(id)) {
      return l.pick(
        '须为 1~63 位小写字母、数字、点(.)或横杠(-)，且首尾须为字母或数字',
        '1-63 lowercase chars (a-z, 0-9, ., -), starting and ending with letter/digit',
      );
    }
    return null;
  }

  /// Validates secret hygiene mirroring Go `pkg/config/loader.go` (`ValidateSecret` / `ValidateBearerSecret`).
  /// Empty strings are accepted unless [required] is true.
  static String? validateSecretHygiene(
    String? raw, {
    required String fieldLabelZh,
    required String fieldLabelEn,
    bool required = false,
    int minUtf8Bytes = 0,
    AppI18n? i18n,
  }) {
    final l = i18n ?? AppI18n();
    final value = raw ?? '';
    if (value.isEmpty) {
      if (required) {
        return l.pick('请填写$fieldLabelZh', '$fieldLabelEn is required');
      }
      return null;
    }
    if (_unicodeWhitespaceOnlyRe.hasMatch(value)) {
      return l.pick(
        '$fieldLabelZh不能仅包含空白字符',
        '$fieldLabelEn cannot be whitespace-only',
      );
    }
    final first = value.codeUnitAt(0);
    final last = value.codeUnitAt(value.length - 1);
    bool isAsciiWs(int c) => c == 0x20 || c == 0x09 || c == 0x0D || c == 0x0A;
    if (isAsciiWs(first) || isAsciiWs(last)) {
      return l.pick(
        '$fieldLabelZh首尾不能包含空格、制表符或换行符',
        '$fieldLabelEn must not have leading or trailing spaces/tabs',
      );
    }
    for (final unit in value.codeUnits) {
      if (unit < 0x20 || (unit >= 0x7f && unit <= 0x9f)) {
        return l.pick(
          '$fieldLabelZh包含非法控制字符',
          '$fieldLabelEn contains forbidden control characters',
        );
      }
    }
    if (minUtf8Bytes > 0 && utf8.encode(value).length < minUtf8Bytes) {
      return l.pick(
        '$fieldLabelZh长度至少为 $minUtf8Bytes 字节',
        '$fieldLabelEn must be at least $minUtf8Bytes UTF-8 bytes',
      );
    }
    return null;
  }

  /// Validates `-portal-url` matching upstream v5.0.1+ `validatePortalURL`:
  /// pure `http://` or `https://` origin only (no path other than `/`, no query, fragment, userinfo, or CTLs).
  static String? validatePortalUrl(String? raw, {AppI18n? i18n}) {
    final l = i18n ?? AppI18n();
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return null;
    for (final unit in trimmed.codeUnits) {
      if (unit < 0x20 || (unit >= 0x7f && unit <= 0x9f)) {
        return l.pick(
          '门户地址包含非法控制字符',
          'Portal URL contains forbidden control characters',
        );
      }
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.host.isEmpty ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return l.pick(
        '须为合法的 http:// 或 https:// 源地址（例如 https://portal.example.com）',
        'Must be a valid http:// or https:// origin (e.g. https://portal.example.com)',
      );
    }
    if (uri.userInfo.isNotEmpty) {
      return l.pick(
        '门户地址不允许包含用户名或密码',
        'Portal URL must not contain embedded credentials',
      );
    }
    if ((uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment ||
        trimmed.contains('?') ||
        trimmed.contains('#')) {
      return l.pick(
        '上游 v5.0.1+ 要求门户地址仅为纯源地址（不含子路径、查询参数或 # 片段）',
        'Upstream v5.0.1+ requires a pure origin without path, query, or fragment',
      );
    }
    if (uri.hasPort && (uri.port < 1 || uri.port > 65535)) {
      return l.pick(
        '门户端口须在 1~65535 之间',
        'Portal port must be between 1 and 65535',
      );
    }
    return null;
  }

  /// Normalizes a valid `-portal-url` to canonical `scheme://host[:port]` (no trailing slash).
  static String normalizePortalOrigin(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.host.isEmpty ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return trimmed.replaceFirst(RegExp(r'/+$'), '');
    }
    return uri.origin;
  }

  /// Validates RFC 9110 `host[:port]` (for `-upstream-host` and `-sni`).
  static String? validateHostPort(
    String? raw, {
    required String fieldLabelZh,
    required String fieldLabelEn,
    AppI18n? i18n,
  }) {
    final l = i18n ?? AppI18n();
    final trimmed = (raw ?? '').trim().toLowerCase();
    if (trimmed.isEmpty) return null;
    if (!_hostPortRe.hasMatch(trimmed) || trimmed.contains('..')) {
      return l.pick(
        '$fieldLabelZh格式无效（须为 host 或 host:port，不含协议和路径）',
        'Invalid $fieldLabelEn (expected host or host:port without scheme/path)',
      );
    }
    final colon = trimmed.lastIndexOf(':');
    if (colon > 0) {
      final portStr = trimmed.substring(colon + 1);
      final port = int.tryParse(portStr);
      if (portStr.startsWith('0') || port == null || port < 1 || port > 65535) {
        return l.pick(
          '$fieldLabelZh端口须为 1~65535（无前导零）',
          '$fieldLabelEn port must be 1-65535 (no leading zeros)',
        );
      }
    }
    return null;
  }

  /// Validates `-proxy` scheme (`http`, `https`, `socks5`, `socks5h`).
  static String? validateProxyUrl(String? raw, {AppI18n? i18n}) {
    final l = i18n ?? AppI18n();
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) {
      return l.pick(
        '代理地址格式无效（例如 socks5://127.0.0.1:1080）',
        'Invalid proxy URL (e.g. socks5://127.0.0.1:1080)',
      );
    }
    if (!const {'http', 'https', 'socks5', 'socks5h'}.contains(uri.scheme.toLowerCase())) {
      return l.pick(
        '仅支持 http、https、socks5 或 socks5h 代理协议',
        'Supported proxy schemes: http, https, socks5, socks5h',
      );
    }
    return null;
  }

  /// Validates RFC 7065 TURN URI and credential completeness (matches upstream v5.0.1+).
  static String? validateTurnUrl(String? raw, {AppI18n? i18n}) {
    final l = i18n ?? AppI18n();
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.contains('//')) {
      return l.pick(
        'TURN 地址须符合 RFC 7065，不能包含 "//"（例如 turn:relay.example.com:3478?transport=udp）',
        'RFC 7065 TURN URI must not contain "//" (e.g. turn:relay.example.com:3478?transport=udp)',
      );
    }
    final match = _rfc7065TurnUriRe.firstMatch(trimmed);
    if (match == null) {
      return l.pick(
        'TURN 地址须符合 turn[s]:host[:port][?transport=udp|tcp]',
        'TURN URI must match turn[s]:host[:port][?transport=udp|tcp]',
      );
    }
    final host = match.group(1)!;
    if (host.replaceAll('.', '').isEmpty || host.contains('..')) {
      return l.pick('TURN 主机名格式无效', 'Invalid TURN hostname');
    }
    if (host.startsWith('[') && host.endsWith(']')) {
      final ipv6 = host.substring(1, host.length - 1);
      if (InternetAddress.tryParse(ipv6)?.type != InternetAddressType.IPv6) {
        return l.pick('TURN IPv6 地址无效', 'Invalid TURN IPv6 host');
      }
    }
    final portStr = match.group(2);
    if (portStr != null) {
      final port = int.tryParse(portStr);
      if (port == null || port < 1 || port > 65535) {
        return l.pick(
          'TURN 端口须在 1~65535 之间',
          'TURN port must be between 1 and 65535',
        );
      }
    }
    return null;
  }

  /// Validates `-portal-origin` / `-sandbox-origin` matching `pkg/signaling/origin.go:parseConfiguredOrigin`.
  static String? validateSignalOrigin(
    String? raw, {
    required bool allowWildcard,
    AppI18n? i18n,
  }) {
    final l = i18n ?? AppI18n();
    final s = (raw ?? '').trim();
    if (s.isEmpty) return null;
    for (final unit in s.codeUnits) {
      if (unit < 0x20 || unit == 0x7f) {
        return l.pick('来源地址包含非法控制字符', 'Origin contains control characters');
      }
    }
    if (s.contains(',')) {
      return l.pick(
        '仅支持填写单个来源地址，不支持逗号分隔多个域名',
        'Only a single origin is supported (comma-separated lists are rejected)',
      );
    }
    final lower = s.toLowerCase();
    String rest;
    if (lower.startsWith('https://')) {
      rest = lower.substring('https://'.length);
    } else if (lower.startsWith('http://')) {
      rest = lower.substring('http://'.length);
    } else {
      return l.pick(
        '须以 https:// 或 http:// 开头',
        'Must start with https:// or http://',
      );
    }
    if (rest.startsWith('*.')) {
      if (!allowWildcard) {
        return l.pick(
          'Portal 来源不允许使用通配符 (*.)',
          'Wildcard (*.) is not permitted in portal origin',
        );
      }
      rest = rest.substring(2);
    }
    if (rest.isEmpty || RegExp(r'''[/\\?*#@ \t\r\n;,'"]''').hasMatch(rest)) {
      return l.pick(
        '来源地址不能包含路径、查询参数或非法字符',
        'Origin must not contain paths, queries, or illegal characters',
      );
    }
    var host = rest;
    if (rest.contains(':')) {
      final idx = rest.lastIndexOf(':');
      host = rest.substring(0, idx);
      final portStr = rest.substring(idx + 1);
      final port = int.tryParse(portStr);
      if (portStr.isEmpty ||
          portStr.startsWith('0') ||
          port == null ||
          port < 1 ||
          port > 65535) {
        return l.pick(
          '来源端口须为 1~65535（无前导零）',
          'Origin port must be 1-65535 (no leading zeros)',
        );
      }
    }
    if (!_originHostRe.hasMatch(host) || host.contains('..')) {
      return l.pick('来源主机名格式无效', 'Malformed origin hostname');
    }
    if (InternetAddress.tryParse(host) != null) {
      return l.pick(
        '不能使用纯 IP 作为 Portal 或 Sandbox 来源，请使用域名',
        'IP literals cannot be used as portal/sandbox origin; use a domain',
      );
    }
    if (host.split('.').any((lbl) => lbl.startsWith('sbx-'))) {
      return l.pick(
        '来源域名不能包含保留标签 sbx-*',
        'Origin cannot contain reserved label "sbx-*"',
      );
    }
    if (host != 'localhost' && !host.endsWith('.localhost') && !host.contains('.')) {
      return l.pick(
        '请填写完整域名（例如 portal.example.com）',
        'Enter a full domain name (e.g. portal.example.com)',
      );
    }
    return null;
  }

  /// Parses host and strict numeric TCP port from a Go-style listen address (`host:port`, `:port`, `[::1]:port`).
  static ({String host, int port})? parseListenAddr(String raw) {
    final trimmed = raw.trim();
    final match = RegExp(r'^(\[[^\]]+\]|[^:/?#@\s]*):(\d{1,5})$').firstMatch(trimmed);
    if (match == null) return null;
    final portStr = match.group(2)!;
    final port = int.tryParse(portStr);
    if (port == null || port < 0 || port > 65535) return null;
    var host = match.group(1)!;
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    return (host: host, port: port);
  }

  /// Checks whether two TCP listen addresses collide on the same port (mirrors `cmd/signal/main.go:listenAddrsConflict`).
  static bool listenAddrsConflict(String addrA, String addrB) {
    final a = parseListenAddr(addrA);
    final b = parseListenAddr(addrB);
    if (a == null || b == null || a.port == 0 || b.port == 0 || a.port != b.port) {
      return false;
    }
    ({String kind, InternetAddress? ip}) classify(String rawHost) {
      final h = rawHost.trim().toLowerCase();
      if (h.isEmpty || h == '::' || h == '*') return (kind: 'any', ip: null);
      if (h == '0.0.0.0') return (kind: 'any4', ip: null);
      if (h == 'localhost') return (kind: 'localhost', ip: null);
      final ip = InternetAddress.tryParse(h);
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
    if (ka.kind == kb.kind) {
      if (ka.kind == 'ip') return ka.ip?.address == kb.ip?.address;
      return true;
    }
    bool matchesAny4(({String kind, InternetAddress? ip}) k) =>
        k.kind == 'localhost' ||
        (k.kind == 'ip' && k.ip?.type == InternetAddressType.IPv4);
    if (ka.kind == 'any4' && matchesAny4(kb)) return true;
    if (kb.kind == 'any4' && matchesAny4(ka)) return true;
    if ((ka.kind == 'localhost' && kb.kind == 'ip' && (kb.ip?.isLoopback ?? false)) ||
        (kb.kind == 'localhost' && ka.kind == 'ip' && (ka.ip?.isLoopback ?? false))) {
      return true;
    }
    return false;
  }

  /// Reports whether a listen address binds exclusively to loopback.
  static bool isLoopbackListenAddr(String raw) {
    final parsed = parseListenAddr(raw);
    if (parsed == null) return false;
    final h = parsed.host.trim().toLowerCase();
    if (h.isEmpty || h == '0.0.0.0' || h == '::') return false;
    if (h == 'localhost') return true;
    final ip = InternetAddress.tryParse(h);
    return ip != null && ip.isLoopback;
  }

  /// Validates capability `-mint-path` prefix (mirrors `pkg/agent/identity.go:NormalizeAndValidateCapPathPrefix`).
  static String? validateCapPathPrefix(String? raw, {AppI18n? i18n}) {
    final l = i18n ?? AppI18n();
    final value = raw ?? '';
    if (value.isEmpty) return null;
    if (utf8.encode(value).length > 512) {
      return l.pick('路径范围超过 512 字节上限', 'Path scope exceeds 512 bytes');
    }
    for (final unit in value.codeUnits) {
      if (unit < 0x20 || unit == 0x7f) {
        return l.pick('路径范围包含非法控制字符', 'Path scope contains control characters');
      }
    }
    var p = value.trim();
    if (p.isEmpty) return null;
    if (p.contains('\\') || p.contains('?') || p.contains('#')) {
      return l.pick(
        '路径范围不允许包含 \\、? 或 #',
        'Path scope cannot contain \\, ?, or #',
      );
    }
    if (p.contains('//')) {
      return l.pick(
        '路径范围不能包含重复斜杠 (//)',
        'Path scope cannot contain duplicate slashes (//)',
      );
    }
    if (!p.startsWith('/')) p = '/$p';
    if (p.length > 1 && p.endsWith('/')) {
      p = p.substring(0, p.length - 1);
    }
    if (p == '/') return null;
    for (final seg in p.substring(1).split('/')) {
      if (seg.isEmpty ||
          seg == '.' ||
          seg == '..' ||
          seg.startsWith('.;') ||
          seg.startsWith('..;')) {
        return l.pick(
          '路径范围不允许包含 . 或 .. 穿越段',
          'Path scope cannot contain dot traversal segments (. or ..)',
        );
      }
      final lower = seg.toLowerCase();
      if (lower.contains('%2e') ||
          lower.contains('%2f') ||
          lower.contains('%5c') ||
          lower.contains('%00')) {
        return l.pick(
          '路径范围不允许包含编码穿越或分隔符',
          'Path scope cannot contain percent-encoded traversal or separators',
        );
      }
    }
    return null;
  }

  /// Best-effort registrable domain helper (mirrors upstream ConfigGenerator heuristic).
  static String approximateRegistrableDomain(String rawHost) {
    var host = rawHost.trim().toLowerCase();
    host = host.replaceFirst(RegExp(r'^https?://'), '');
    host = host.replaceFirst(RegExp(r'^\*\.'), '');
    final slash = host.indexOf('/');
    if (slash >= 0) host = host.substring(0, slash);
    final colon = host.lastIndexOf(':');
    if (colon > 0) host = host.substring(0, colon);
    final labels = host.split('.').where((s) => s.isNotEmpty).toList();
    if (labels.length <= 2) return host;
    const twoLevelTlds = {
      'co.uk', 'org.uk', 'gov.uk', 'ac.uk',
      'com.cn', 'net.cn', 'org.cn', 'gov.cn',
      'com.au', 'net.au', 'co.jp', 'ne.jp', 'com.tw', 'com.hk', 'com.sg',
    };
    final lastTwo = labels.sublist(labels.length - 2).join('.');
    if (twoLevelTlds.contains(lastTwo) && labels.length >= 3) {
      return labels.sublist(labels.length - 3).join('.');
    }
    return lastTwo;
  }
}
