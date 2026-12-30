import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../models/signal_profile.dart';
import 'i18n.dart';

part 'validators_network.dart';

/// Client-side validators kept in strict parity with upstream WebRTC-Gateway
/// v5.1.1 (`cmd/agent/config.go`, `cmd/signal/config.go`, `pkg/config/loader.go`,
/// `pkg/config/logging.go`, `pkg/proxy/policy.go`, `pkg/signaling/dto.go`,
/// `pkg/signaling/origin.go`, `pkg/agent/identity.go`).
class GatewayValidators {
  static const int minSignalSecretBytes = 16;
  static const List<String> validLogLevels = ['debug', 'info', 'warn', 'error'];
  static const List<String> validLogFormats = ['text', 'json'];

  static final RegExp _nodeIdRe = RegExp(r'^[a-z0-9](?:[a-z0-9.-]{0,61}[a-z0-9])?$');
  // Includes U+0085 NEL alongside standard Unicode whitespace, matching Go strings.TrimSpace.
  static final RegExp _unicodeWhitespaceOnlyRe = RegExp(
    r'^[\s\u0085\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000]*$',
  );
  static final RegExp _wildcardOriginRe = RegExp(r'^https?://\*\.', caseSensitive: false);

  static bool _hasControlChar(String raw) =>
      raw.codeUnits.any((u) => u < 0x20 || (u >= 0x7f && u <= 0x9f));

  static String normalizeLogLevel(String? raw) {
    final v = (raw ?? '').trim().toLowerCase();
    return validLogLevels.contains(v) ? v : 'info';
  }

  static String normalizeLogFormat(String? raw) {
    final v = (raw ?? '').trim().toLowerCase();
    return validLogFormats.contains(v) ? v : 'text';
  }

  static String? validateLogLevel(String? raw, {AppI18n? i18n}) {
    final v = (raw ?? '').trim().toLowerCase();
    if (v.isEmpty || validLogLevels.contains(v)) return null;
    return (i18n ?? AppI18n()).pick(
      '日志级别必须为 debug、info、warn 或 error',
      'Log level must be debug, info, warn, or error',
    );
  }

  static String? validateLogFormat(String? raw, {AppI18n? i18n}) {
    final v = (raw ?? '').trim().toLowerCase();
    if (v.isEmpty || validLogFormats.contains(v)) return null;
    return (i18n ?? AppI18n()).pick('日志格式必须为 text 或 json', 'Log format must be text or json');
  }

  /// Rejects paths ending in `/` or `\` (mirrors upstream `hasTrailingPathSeparator`).
  static String? validateFilePathNotDir(
    String? raw, {
    required String fieldLabelZh,
    required String fieldLabelEn,
    AppI18n? i18n,
  }) {
    final l = i18n ?? AppI18n();
    final value = (raw ?? '').trim();
    if (value.isEmpty) return null;
    if (value.contains('\u0000')) {
      return l.pick('$fieldLabelZh包含非法空字符', '$fieldLabelEn contains NUL byte');
    }
    if (value.endsWith('/') || value.endsWith(r'\')) {
      return l.pick(
        '$fieldLabelZh必须为文件路径，不能以路径分隔符结尾',
        '$fieldLabelEn must be a file path, not a directory',
      );
    }
    return null;
  }

  /// Validates an existing local path against its expected entity type (directory vs file).
  /// Non-existent or virtual paths pass so offline/test paths are never falsely rejected.
  static String? validateLocalPathType(
    String? raw, {
    required bool expectDirectory,
    String? fieldLabelZh,
    String? fieldLabelEn,
    AppI18n? i18n,
  }) {
    final l = i18n ?? AppI18n();
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return null;
    final zh = fieldLabelZh ?? (expectDirectory ? '目录路径' : '文件路径');
    final en = fieldLabelEn ?? (expectDirectory ? 'Directory path' : 'File path');
    if (!expectDirectory) {
      final err = validateFilePathNotDir(trimmed, fieldLabelZh: zh, fieldLabelEn: en, i18n: l);
      if (err != null) return err;
    } else if (trimmed.contains('\u0000')) {
      return l.pick('$zh包含非法空字符', '$en contains NUL byte');
    }
    final FileSystemEntityType entityType;
    try {
      entityType = FileSystemEntity.typeSync(trimmed, followLinks: true);
    } on FileSystemException {
      return null;
    }
    if (entityType == FileSystemEntityType.notFound) return null;
    if (expectDirectory && entityType != FileSystemEntityType.directory) {
      return l.pick('$zh指向的是文件而非目录，请选择文件夹路径', '$en points to a file, not a directory');
    }
    if (!expectDirectory && entityType == FileSystemEntityType.directory) {
      return l.pick('$zh指向的是目录而非文件，请选择具体文件路径', '$en points to a directory, not a file');
    }
    return null;
  }

  static String normalizeNodeId(String raw) => raw.trim().toLowerCase();

  static String? validateNodeId(String? raw, {AppI18n? i18n}) {
    final l = i18n ?? AppI18n();
    final id = normalizeNodeId(raw ?? '');
    if (id.isEmpty) return l.pick('请输入 Node ID', 'Node ID is required');
    if (id.startsWith('sbx-')) {
      return l.pick('Node ID 不能以保留前缀 sbx- 开头', 'Node ID must not start with "sbx-"');
    }
    if (id.contains('..')) {
      return l.pick('Node ID 不能包含连续点号 (..)', 'Node ID must not contain ".."');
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
      return required ? l.pick('请填写$fieldLabelZh', '$fieldLabelEn is required') : null;
    }
    if (_unicodeWhitespaceOnlyRe.hasMatch(value)) {
      return l.pick('$fieldLabelZh不能仅包含空白字符', '$fieldLabelEn cannot be whitespace-only');
    }
    bool isAsciiWs(int c) => c == 0x20 || c == 0x09 || c == 0x0D || c == 0x0A;
    if (isAsciiWs(value.codeUnitAt(0)) || isAsciiWs(value.codeUnitAt(value.length - 1))) {
      return l.pick(
        '$fieldLabelZh首尾不能包含空格、制表符或换行符',
        '$fieldLabelEn must not have leading or trailing spaces/tabs',
      );
    }
    if (_hasControlChar(value)) {
      return l.pick('$fieldLabelZh包含非法控制字符', '$fieldLabelEn contains control characters');
    }
    if (minUtf8Bytes > 0 && utf8.encode(value).length < minUtf8Bytes) {
      return l.pick(
        '$fieldLabelZh长度至少为 $minUtf8Bytes 字节',
        '$fieldLabelEn must be at least $minUtf8Bytes UTF-8 bytes',
      );
    }
    return null;
  }

  static String? validatePortalUrl(String? raw, {AppI18n? i18n}) =>
      _validatePortalUrlImpl(raw, i18n: i18n);

  static String normalizePortalOrigin(String raw) => _normalizePortalOriginImpl(raw);

  static String? validateTargetUrl(String? raw, {AppI18n? i18n}) =>
      _validateTargetUrlImpl(raw, i18n: i18n);

  static String? validateSignalUrl(String? raw, {AppI18n? i18n}) =>
      _validateSignalUrlImpl(raw, i18n: i18n);

  static String? validateHostPort(
    String? raw, {
    required String fieldLabelZh,
    required String fieldLabelEn,
    AppI18n? i18n,
  }) => _validateHostPortImpl(
    raw,
    fieldLabelZh: fieldLabelZh,
    fieldLabelEn: fieldLabelEn,
    i18n: i18n,
  );

  static String? validateSni(String? raw, {AppI18n? i18n}) => _validateSniImpl(raw, i18n: i18n);

  static String? validateProxyUrl(String? raw, {AppI18n? i18n}) =>
      _validateProxyUrlImpl(raw, i18n: i18n);

  static String? validateStunServers(String? raw, {AppI18n? i18n}) =>
      _validateStunServersImpl(raw, i18n: i18n);

  static String? validateTurnUrl(String? raw, {AppI18n? i18n}) =>
      _validateTurnUrlImpl(raw, i18n: i18n);

  static String? validateSignalOrigin(String? raw, {required bool allowWildcard, AppI18n? i18n}) =>
      _validateSignalOriginImpl(raw, allowWildcard: allowWildcard, i18n: i18n);

  static ({String host, int port})? parseListenAddr(String raw) => _parseListenAddrImpl(raw);

  static bool listenAddrsConflict(String addrA, String addrB) =>
      _listenAddrsConflictImpl(addrA, addrB);

  static bool isLoopbackListenAddr(String raw) => _isLoopbackListenAddrImpl(raw);

  /// Shared Fail-Closed validator for Signal Server drafts (start & YAML export).
  static ({String message, bool isAdvanced})? validateSignalConfigDraft(
    SignalServerConfig config, {
    AppI18n? i18n,
  }) {
    final l = i18n ?? AppI18n();
    final basicErr = _validateSignalBasicDraft(config, l);
    if (basicErr != null) return (message: basicErr, isAdvanced: false);
    final advErr = _validateSignalAdvancedDraft(config, l);
    return advErr == null ? null : (message: advErr, isAdvanced: true);
  }

  static String? _validateSignalBasicDraft(SignalServerConfig config, AppI18n l) {
    final addr = config.addr.trim();
    final parsedAddr = _parseListenAddrImpl(addr);
    if (parsedAddr == null || parsedAddr.port < 1) {
      return l.pick(
        '信令监听地址 (-addr) 须为有效固定端口（如 127.0.0.1:8888）',
        'Signal -addr must use a valid fixed port',
      );
    }
    final metrics = config.metricsAddr.trim();
    if (metrics.isNotEmpty) {
      if (_parseListenAddrImpl(metrics) == null) {
        return l.pick(
          'Prometheus 指标地址 (-metrics-addr) 格式无效',
          'Invalid -metrics-addr (e.g. 127.0.0.1:9090)',
        );
      }
      if (_listenAddrsConflictImpl(addr, metrics)) {
        return l.pick(
          '信令监听地址 (-addr) 与指标地址 (-metrics-addr) 端口冲突',
          '-addr conflicts with -metrics-addr',
        );
      }
    }
    if (config.dev && !_isLoopbackListenAddrImpl(addr)) {
      return l.pick('本机开发模式 (-dev) 仅允许监听回环地址（如 127.0.0.1:8888）', '-dev requires a loopback -addr');
    }
    if (!config.allowAnonymousAgents) {
      if (config.signalSecret.trim().isEmpty && config.nodeSecretsFile.trim().isEmpty) {
        return l.pick(
          '请设置集群准入密钥 (-signal-secret) 或节点密钥文件 (-node-secrets-file)，或启用匿名注册',
          'Set -signal-secret or -node-secrets-file, or enable anonymous agents',
        );
      }
      if (config.signalSecret.isNotEmpty) {
        final err = validateSecretHygiene(
          config.signalSecret,
          fieldLabelZh: '集群准入密钥',
          fieldLabelEn: 'Cluster secret',
          minUtf8Bytes: minSignalSecretBytes,
          i18n: l,
        );
        if (err != null) return err;
      }
    }
    return validateLocalPathType(
      config.staticDir,
      expectDirectory: true,
      fieldLabelZh: '外部 Web 静态目录',
      fieldLabelEn: 'Static portal dir',
      i18n: l,
    );
  }

  static String? _validateSignalAdvancedDraft(SignalServerConfig config, AppI18n l) {
    if (!config.tlsAuto && (config.tlsCert.trim().isNotEmpty != config.tlsKey.trim().isNotEmpty)) {
      return l.pick(
        'TLS 证书 (-tls-cert) 与私钥 (-tls-key) 必须成对配置',
        '-tls-cert and -tls-key must be paired',
      );
    }
    final files = [
      if (!config.tlsAuto) ...[
        (config.tlsCert, 'TLS 证书路径', 'TLS cert'),
        (config.tlsKey, 'TLS 私钥路径', 'TLS key'),
      ],
      (config.nodeSecretsFile, '节点密钥文件路径', 'Node secrets file'),
      (config.boundKeysFile, '节点公钥绑定文件路径', 'Bound keys file'),
    ];
    for (final (path, zh, en) in files) {
      final err = validateLocalPathType(
        path,
        expectDirectory: false,
        fieldLabelZh: zh,
        fieldLabelEn: en,
        i18n: l,
      );
      if (err != null) return err;
    }
    if (config.allowAnonymousAgents) {
      if (config.signalSecret.isNotEmpty || config.nodeSecretsFile.trim().isNotEmpty) {
        return l.pick(
          '-allow-anonymous-agents 不能与集群密钥或节点密钥文件同时配置',
          '-allow-anonymous-agents conflicts with secrets',
        );
      }
      if (config.allowForceRekey == true) {
        return l.pick(
          '-allow-anonymous-agents 不能与 -allow-force-rekey=true 同时启用',
          '-allow-anonymous-agents conflicts with -allow-force-rekey',
        );
      }
    }
    final originErr = _validateSignalOriginsDraft(config, l);
    if (originErr != null) return originErr;
    if (config.maxIpConns < 1 || config.maxIpConns > 10000) {
      return l.pick('单 IP 最大并发连接 (-max-ip-conns) 须在 1~10000 之间', '-max-ip-conns must be 1-10000');
    }
    if (config.maxIpMsgs < 1 || config.maxIpMsgs > 100000) {
      return l.pick(
        '单 IP 每 10 秒最大消息 (-max-ip-msgs) 须在 1~100000 之间',
        '-max-ip-msgs must be 1-100000',
      );
    }
    return validateLogLevel(config.logLevel, i18n: l) ??
        validateLogFormat(config.logFormat, i18n: l);
  }

  static String? _validateSignalOriginsDraft(SignalServerConfig config, AppI18n l) {
    if (config.dev) return null;
    final portal = config.portalOrigin.trim();
    final sandbox = config.sandboxOrigin.trim();
    final loopback = _isLoopbackListenAddrImpl(config.addr.trim());
    if (portal.isEmpty && sandbox.isEmpty) {
      if (!loopback && config.tlsAuto) {
        return l.pick(
          '非回环监听且开启 -tls-auto 时，必须配置 https:// 门户与沙箱域名',
          'Non-loopback -tls-auto requires https:// origins',
        );
      }
      if (!loopback && !config.allowAllOrigins) {
        return l.pick(
          '非回环地址监听时必须配置 -portal-origin 与 -sandbox-origin',
          'Non-loopback bind requires portal & sandbox origins',
        );
      }
      return config.allowSameSiteSandbox
          ? l.pick(
              '-allow-same-site-sandbox 需搭配通配符 -sandbox-origin',
              '-allow-same-site-sandbox requires wildcard sandbox origin',
            )
          : null;
    }
    if (portal.isEmpty || sandbox.isEmpty) {
      return l.pick(
        '-portal-origin 与 -sandbox-origin 必须成对配置',
        '-portal-origin and -sandbox-origin must be paired',
      );
    }
    final err =
        _validateSignalOriginImpl(portal, allowWildcard: false, i18n: l) ??
        _validateSignalOriginImpl(sandbox, allowWildcard: true, i18n: l);
    if (err != null) return err;
    final portalHttps = portal.toLowerCase().startsWith('https://');
    if (portalHttps != sandbox.toLowerCase().startsWith('https://')) {
      return l.pick(
        '-portal-origin 与 -sandbox-origin 必须使用相同协议',
        'Portal and sandbox origins must share scheme',
      );
    }
    if (config.tlsAuto && !portalHttps) {
      return l.pick(
        '启用自签 TLS (-tls-auto) 时，门户与沙箱来源须使用 https://',
        'Origins must use https:// with -tls-auto',
      );
    }
    final isWildcard = _wildcardOriginRe.hasMatch(sandbox);
    final sameSite = approximateRegistrableDomain(portal) == approximateRegistrableDomain(sandbox);
    if (!isWildcard) {
      if (config.allowSameSiteSandbox) {
        return l.pick(
          '-allow-same-site-sandbox 仅适用于通配符 -sandbox-origin',
          '-allow-same-site-sandbox requires wildcard sandbox origin',
        );
      }
      return sameSite
          ? l.pick(
              '固定单域名 -sandbox-origin 不能与 -portal-origin 共用主域名',
              'Fixed -sandbox-origin must use a distinct domain',
            )
          : null;
    }
    if (sameSite && !config.allowSameSiteSandbox) {
      return l.pick(
        '沙箱与门户同站，请改用独立域名或勾选 -allow-same-site-sandbox',
        'Same-site wildcard sandbox requires -allow-same-site-sandbox',
      );
    }
    return (!sameSite && config.allowSameSiteSandbox)
        ? l.pick(
            '跨站沙箱无需且不可启用 -allow-same-site-sandbox',
            '-allow-same-site-sandbox is only valid for same-site wildcard',
          )
        : null;
  }

  static String? validateCapPathPrefix(String? raw, {AppI18n? i18n}) {
    final l = i18n ?? AppI18n();
    final value = raw ?? '';
    if (value.isEmpty) return null;
    if (utf8.encode(value).length > 512) {
      return l.pick('路径范围超过 512 字节上限', 'Path scope exceeds 512 bytes');
    }
    if (value.codeUnits.any((u) => u < 0x20 || u == 0x7f)) {
      return l.pick('路径范围包含非法控制字符', 'Path scope contains control characters');
    }
    var p = value.trim();
    if (p.isEmpty) return null;
    if (RegExp(r'[\\?#]').hasMatch(p)) {
      return l.pick(r'路径范围不允许包含 \、? 或 #', r'Path scope cannot contain \, ?, or #');
    }
    if (p.contains('//')) return l.pick('路径范围不能包含重复斜杠 (//)', 'Path scope cannot contain "//"');
    if (!p.startsWith('/')) p = '/$p';
    if (utf8.encode(p).length > 512) {
      return l.pick('路径范围超过 512 字节上限', 'Path scope exceeds 512 bytes');
    }
    if (p.length > 1 && p.endsWith('/')) p = p.substring(0, p.length - 1);
    if (p == '/') return null;
    bool isDotSeg(String s) =>
        s.isEmpty || s == '.' || s == '..' || s.startsWith('.;') || s.startsWith('..;');
    for (final seg in p.substring(1).split('/')) {
      if (isDotSeg(seg)) {
        return l.pick('路径范围不允许包含 . 或 .. 穿越段', 'Path scope cannot contain traversal segments');
      }
      if (seg.contains('%')) {
        final decoded = _decodeKnownPercentHexBytes(seg);
        if (decoded.any((b) => b < 0x20 || b == 0x7f)) {
          return l.pick(
            '路径范围不允许包含编码后的控制字符',
            'Path scope cannot contain encoded control characters',
          );
        }
        final unesc = utf8.decode(decoded, allowMalformed: true);
        if (isDotSeg(unesc) || RegExp(r'[/\\?#]').hasMatch(unesc)) {
          return l.pick(
            '路径范围不允许包含编码穿越或分隔符',
            'Path scope cannot contain encoded traversal or separators',
          );
        }
      }
    }
    return null;
  }

  static List<int> _decodeKnownPercentHexBytes(String s) {
    final bytes = utf8.encode(s);
    final out = <int>[];
    for (var i = 0; i < bytes.length; i++) {
      if (bytes[i] == 0x25 && i + 2 < bytes.length) {
        final hi = _fromHexNibble(bytes[i + 1]);
        final lo = _fromHexNibble(bytes[i + 2]);
        if (hi >= 0 && lo >= 0) {
          out.add((hi << 4) | lo);
          i += 2;
          continue;
        }
      }
      out.add(bytes[i]);
    }
    return out;
  }

  static int _fromHexNibble(int b) {
    if (b >= 0x30 && b <= 0x39) return b - 0x30;
    if (b >= 0x61 && b <= 0x66) return b - 0x61 + 10;
    return (b >= 0x41 && b <= 0x46) ? b - 0x41 + 10 : -1;
  }

  static String approximateRegistrableDomain(String rawHost) =>
      _approximateRegistrableDomainImpl(rawHost);
}
