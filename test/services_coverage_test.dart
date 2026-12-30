import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webrtc_gateway_gui/core/format_utils.dart';
import 'package:webrtc_gateway_gui/core/i18n.dart';
import 'package:webrtc_gateway_gui/core/log_line_parser.dart';
import 'package:webrtc_gateway_gui/core/proxy_templates.dart';
import 'package:webrtc_gateway_gui/core/secret_utils.dart';
import 'package:webrtc_gateway_gui/core/validators.dart';
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/models/issued_share_record.dart';
import 'package:webrtc_gateway_gui/models/signal_profile.dart';
import 'package:webrtc_gateway_gui/services/autostart_service.dart';
import 'package:webrtc_gateway_gui/services/binary_manager.dart';
import 'package:webrtc_gateway_gui/services/config_crypto_service.dart';
import 'package:webrtc_gateway_gui/services/config_repository.dart';
import 'package:webrtc_gateway_gui/services/diagnostic_service.dart';
import 'package:webrtc_gateway_gui/services/gateway_share_service.dart';
import 'package:webrtc_gateway_gui/services/process_supervisor.dart';
import 'package:webrtc_gateway_gui/services/secret_protector.dart';
import 'package:webrtc_gateway_gui/services/update_service.dart';

typedef _V = GatewayValidators;
typedef _D = DiagnosticService;
typedef _L = LogLineParser;

final class _FakeDpapi implements SecretProtector {
  @override
  String get scheme => WindowsDpapiProtector.dpapiScheme;
  @override
  bool get isActive => true;
  @override
  Uint8List protect(Uint8List d) => Uint8List.fromList([for (final b in d) b ^ 0x5A]);
  @override
  Uint8List unprotect(Uint8List d) => Uint8List.fromList([for (final b in d) b ^ 0x5A]);
}

Future<File> _writeStub(Directory dir, String name, String body) async {
  final file = File(p.join(dir.path, name))..writeAsStringSync('#!/bin/sh\n$body\n');
  expect((await Process.run('chmod', ['755', file.path])).exitCode, 0);
  return file;
}

void _addAttr(BytesBuilder b, int t, int port, List<int> ip) =>
    b.add([(t >> 8) & 0xFF, t & 0xFF, 0, 8, 0, 1, (port >> 8) & 0xFF, port & 0xFF, ...ip]);

void _addAttrV6(BytesBuilder b, int t, int port, List<int> ip16) =>
    b.add([(t >> 8) & 0xFF, t & 0xFF, 0, 20, 0, 2, (port >> 8) & 0xFF, port & 0xFF, ...ip16]);

Uint8List _stunResp(List<int> tx, List<int> ip, int port, {bool xor = true, int? other}) {
  final b = BytesBuilder();
  if (xor) {
    _addAttr(b, 0x0020, port ^ 0x2112, [ip[0] ^ 0x21, ip[1] ^ 0x12, ip[2] ^ 0xA4, ip[3] ^ 0x42]);
  } else {
    _addAttr(b, 0x0001, port, ip);
  }
  if (other != null) _addAttr(b, other, 3479, const [198, 51, 100, 2]);
  final body = b.takeBytes();
  final hdr = [1, 1, (body.length >> 8) & 0xFF, body.length & 0xFF, 0x21, 0x12, 0xA4, 0x42];
  return Uint8List(20 + body.length)
    ..setRange(0, 8, hdr)
    ..setRange(8, 20, tx)
    ..setRange(20, 20 + body.length, body);
}

Uint8List _stunRespV6(
  List<int> tx,
  List<int> ip16,
  int port, {
  bool xor = true,
  int? other,
  List<int>? otherIp16,
}) {
  final b = BytesBuilder();
  const cookie = [0x21, 0x12, 0xA4, 0x42];
  if (xor) {
    final mask = [...cookie, ...tx];
    _addAttrV6(b, 0x0020, port ^ 0x2112, [for (var i = 0; i < 16; i++) ip16[i] ^ mask[i]]);
  } else {
    _addAttrV6(b, 0x0001, port, ip16);
  }
  if (other != null) {
    _addAttrV6(
      b,
      other,
      3479,
      otherIp16 ?? const [0x20, 0x01, 0x0D, 0xB8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2],
    );
  }
  final body = b.takeBytes();
  final hdr = [1, 1, (body.length >> 8) & 0xFF, body.length & 0xFF, ...cookie];
  return Uint8List(20 + body.length)
    ..setRange(0, 8, hdr)
    ..setRange(8, 20, tx)
    ..setRange(20, 20 + body.length, body);
}

Future<RawDatagramSocket> _mockStun({Duration delay = Duration.zero}) async {
  final srv = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
  srv.listen((event) {
    if (event != RawSocketEvent.read) return;
    final dg = srv.receive();
    if (dg == null || dg.data.length < 20) return;
    final reply = _stunResp(dg.data.sublist(8, 20), const [203, 0, 113, 10], dg.port);
    if (delay == Duration.zero) {
      srv.send(reply, dg.address, dg.port);
    } else {
      unawaited(
        Future<void>.delayed(delay, () {
          try {
            srv.send(reply, dg.address, dg.port);
          } on Exception catch (_) {}
        }),
      );
    }
  });
  return srv;
}

Future<int> _closedPort() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = s.port;
  await s.close();
  return port;
}

void _expectBad(String? Function(String?) fn, String pipeCases) {
  for (final c in pipeCases.split('|')) {
    expect(fn(c), isNotNull, reason: c);
  }
}

void main() {
  tearDown(() => AppI18n().setLocale('zh'));

  group('Core utilities coverage', () {
    test('secret_utils and format_utils cover generators and unit boundaries', () {
      final sec = generateSecureSecret();
      final pass = generateVisitorPassword();
      expect(sec.length, 24);
      expect(generateSecureSecret(32).length, 32);
      expect(RegExp(r'^[A-HJ-NP-Za-km-z2-9]+$').hasMatch(sec), isTrue);
      expect(sec, isNot(generateSecureSecret()));
      expect(pass.length, 16);
      expect(generateVisitorPassword(24).length, 24);
      expect(RegExp(r'^[A-HJ-NP-Za-km-z2-9!@#%*]+$').hasMatch(pass), isTrue);
      expect(pass, isNot(generateVisitorPassword()));
      for (final s in [sec, pass]) {
        final e = _V.validateSecretHygiene(s, fieldLabelZh: '密', fieldLabelEn: 'S', required: true);
        expect(e, isNull);
      }
      expect(formatBytes(2 * 1024 * 1024 * 1024 * 1024), '2.00 TB');
      expect(formatByteRate(100 * 1024 * 1024), '100 MB/s');
      expect(formatByteRate(2.0 * 1024 * 1024), '2 MB/s');
    });

    test('LogLineParser covers JSON, truncated JSON, slog escapes, legacy tags, and summaries', () {
      const levels = <String, ParsedLogLevel>{
        '  ': ParsedLogLevel.unknown,
        '[n] {"level":"WARNING"}': ParsedLogLevel.warn,
        '[n] {"level":"ERROR","m":"cut': ParsedLogLevel.error,
        'level=DEBUG msg=ok': ParsedLogLevel.debug,
        '[n] [ERR] a': ParsedLogLevel.error,
        '[n] [WRN] a': ParsedLogLevel.warn,
        '[n] [DBG] a': ParsedLogLevel.debug,
        '[n] [INF] a': ParsedLogLevel.info,
        'x [ERR] y': ParsedLogLevel.error,
        'x [WRN] y': ParsedLogLevel.warn,
        'x [DBG] y': ParsedLogLevel.debug,
        'x [INF] y': ParsedLogLevel.info,
        'FATAL boom': ParsedLogLevel.error,
        'x PANIC y': ParsedLogLevel.error,
        'x WARNING y': ParsedLogLevel.warn,
        'x DEBUG y': ParsedLogLevel.debug,
        'x INFO y': ParsedLogLevel.info,
        'dial failed now': ParsedLogLevel.error,
        'plain line': ParsedLogLevel.unknown,
      };
      levels.forEach((line, want) => expect(_L.detectLevel(line), want, reason: line));
      expect(_L.parseSlogFields(' '), isEmpty);
      expect(_L.parseSlogFields('[s] {"level":"INFO","n":null}'), {'level': 'INFO'});
      final esc = _L.parseSlogFields(r'[t] msg="a\x41\"\\\n\r\t\v" k= o="unclosed');
      expect(esc['msg'], 'a\\x41"\\\n\r\t\\v');
      expect([esc['k'], esc['o']], ['', 'unclosed']);

      const pk = 'AbCdEfGhIjKlMnOpQrStUv';
      expect(_L.extractPkHashFromCheckLine('[Agent] Identity=pk:$pk'), pk);
      expect(
        _L.extractLegacyAgentMetricsPort('[Agent] Metrics/Health listening on 127.0.0.1:19090'),
        19090,
      );
      expect(
        _L.extractLegacySignalMetricsPort('[Signal] Metrics listening on 127.0.0.1:19091'),
        19091,
      );
      const pin = 'https://p.example.com/#n?pk=$pk';
      expect(_L.extractLegacyPinnedPortalUrl('[Agent] Pinned Portal URL: $pin'), pin);

      final en = AppI18n()..setLocale('en');
      const errs = [
        '',
        'level=ERROR msg="Bind" err="busy"',
        'level=INFO msg="Startup hint" hint="Use -addr"',
      ];
      expect(_L.extractFailureSummary(errs, i18n: en), 'Bind: busy\nHint: Use -addr');
      expect(_L.extractFailureSummary(['level=ERROR err="e"']), 'e');
      expect(_L.extractFailureSummary(['raw err']), 'raw err');
      expect(_L.extractFailureSummary(const ['  ']), isNull);
    });

    test('ReverseProxyTemplates and GatewayValidators cover edge and error branches', () {
      final caddy = ReverseProxyTemplates.buildCaddy(
        portalOrigin: 'https://portal.example.com:80',
        sandboxOrigin: 'https://*.sandbox.example.net:8443',
        listenAddr: '[::]:8888',
      );
      expect(caddy, contains('# WARNING: Avoid custom HTTPS port :80'));
      expect(caddy, contains('dns cloudflare'));
      expect(caddy, contains('reverse_proxy 127.0.0.1:8888'));
      expect(caddy, contains('header_up Host {http.request.hostport}'));
      expect(
        ReverseProxyTemplates.buildCaddy(portalOrigin: '', sandboxOrigin: '', listenAddr: ''),
        contains('portal.example.com'),
      );
      final ngSingle = ReverseProxyTemplates.buildNginx(
        portalOrigin: 'https://portal.example.com',
        sandboxOrigin: 'https://*.sandbox.example.net',
        listenAddr: '0.0.0.0:9000',
        separateCerts: false,
      );
      expect(ngSingle, contains('portal.example.com *.sandbox.example.net;'));
      expect(ngSingle, contains('listen 443 ssl;\n    http2 on;'));
      expect(ngSingle, isNot(contains('ssl http2;')));
      final ngSplit = ReverseProxyTemplates.buildNginx(
        portalOrigin: 'https://portal.example.com:8443',
        sandboxOrigin: 'https://*.sandbox.example.net:9443',
        listenAddr: ':8888',
        separateCerts: false,
      );
      expect(ngSplit, contains('listen 9443 ssl;\n    http2 on;'));

      expect(_V.normalizeLogLevel('bad'), 'info');
      expect(_V.normalizeLogFormat('bad'), 'text');
      expect(_V.validateLogLevel('trace'), isNotNull);
      expect(_V.validateLogFormat('xml'), isNotNull);
      _expectBad(
        (v) => _V.validateFilePathNotDir(v, fieldLabelZh: '径', fieldLabelEn: 'P'),
        'a\u0000b|/d/',
      );
      _expectBad(_V.validateNodeId, '|sbx-a|a..b|a_b|-a');
      _expectBad(
        (v) => _V.validateSecretHygiene(v, fieldLabelZh: '密', fieldLabelEn: 'S', required: true),
        '|\u00A0 | a|a\t|a\x01b',
      );
      _expectBad(
        _V.validatePortalUrl,
        'https://p.ex\n|ftp://p.ex|https://u:p@p.ex|https://p.ex/s|https://[::1%25lo]:8443|https://p.ex:|https://p.ex:0',
      );
      expect(_V.normalizePortalOrigin(''), '');
      expect(_V.normalizePortalOrigin('https://p.ex/'), 'https://p.ex');
      expect(_V.normalizePortalOrigin('bad///'), 'bad');
      _expectBad(
        (v) => _V.validateHostPort(v, fieldLabelZh: '主', fieldLabelEn: 'H'),
        'h\n|a..b|a.com:080',
      );
      _expectBad(
        _V.validateProxyUrl,
        'http://1.1.1.1:8\n|1.1.1.1:8|ftp://1.1.1.1:21|http://|http://a b:p@1.1.1.1:8|http://1.1.1.1:99999|http://[::1]:',
      );
      expect(_V.validateProxyUrl('socks5h://u:p@[::1]:1080'), isNull);
      expect(_V.validateStunServers('off'), isNull);
      _expectBad(
        _V.validateStunServers,
        'stun:a:3478\n|, ,|stun://a:3478|http:a|stun:..a:3478|stun:[::zzzz]:3478|stun:a:03478',
      );
      _expectBad(
        _V.validateTurnUrl,
        'turn:a\n|turn://a:3478|http:a:3478|turn:..a:3478|turn:[::zzzz]:3478|turn:a:03478',
      );
      expect(_V.validateTurnUrl('turns:[::1]:5349?transport=tcp'), isNull);
      _expectBad(
        (v) => _V.validateSignalOrigin(v, allowWildcard: false),
        'https://p.ex\n|https://a.c,https://b.c|ws://p.ex|https://*.s.ex|https://p.ex/a|https://p.ex:080|https://a..b|https://127.0.0.1|https://sbx-1.ex|https://solo',
      );
      expect(_V.validateSignalOrigin('https://*.s.ex:8443', allowWildcard: true), isNull);
      expect(_V.listenAddrsConflict(':8888', '127.0.0.1:8888'), isTrue);
      expect(_V.listenAddrsConflict('0.0.0.0:8888', '127.0.0.1:8888'), isTrue);
      expect(_V.listenAddrsConflict('127.0.0.1:8888', '0.0.0.0:8888'), isTrue);
      expect(_V.listenAddrsConflict('localhost:8888', '[::1]:8888'), isTrue);
      expect(_V.listenAddrsConflict('127.0.0.1:8888', '192.168.1.2:8888'), isFalse);
      expect(_V.isLoopbackListenAddr('localhost:8888'), isTrue);
      expect(_V.isLoopbackListenAddr('[::1]:8888'), isTrue);
      expect(_V.isLoopbackListenAddr('0.0.0.0:8888'), isFalse);
      expect(_V.isLoopbackListenAddr('bad'), isFalse);
      _expectBad(
        _V.validateCapPathPrefix,
        '/${'a' * 513}|/a\x01b|/a\\b|/a?b|/a#b|/a//b|/a/../b|/a/..;x/b|/a/%00/b|/a/%2e%2e/b|/a/%2F/b',
      );
      expect(_V.validateCapPathPrefix('docs/100%'), isNull);
      expect(_V.approximateRegistrableDomain('https://sub.app.co.uk:8443/x'), 'app.co.uk');
      expect(_V.approximateRegistrableDomain('*.a.b.com.cn'), 'b.com.cn');
      expect(_V.approximateRegistrableDomain('portal.example.com'), 'example.com');
    });
  });

  group('AutostartService, UpdateService & BinaryManager', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('AutostartService pure helpers, read-only check, and UpdateService helpers', () async {
      const macExe = '/Applications/W.app/Contents/MacOS/gui';
      expect(AutostartService.resolveMacOSLoginItemPath(macExe), '/Applications/W.app');
      expect(AutostartService.resolveMacOSLoginItemPath('/usr/bin/gui'), '/usr/bin/gui');
      expect(
        AutostartService.escapeDesktopExecArg(r'C:\a "b" $c `d` %f'),
        r'C:\\\\a \\"b\\" \\$c \\`d\\` %%f',
      );
      final plist = AutostartService.buildMacOSLaunchAgentPlist(
        "/A&B <1> \"2\" '3'.app/Contents/MacOS/gui",
      );
      for (final n in '&amp;|&lt;1&gt;|&quot;2&quot;|&apos;3&apos;|--minimized'.split('|')) {
        expect(plist, contains(n));
      }
      expect(await AutostartService().isEnabled(), isA<bool>());

      expect(UpdateService.guiReleasePage('v1.8.0+1'), endsWith('/releases/tag/v1.8.0%2B1'));
      expect(UpdateService.coreReleasePage('v5.1.0'), endsWith('/releases/tag/v5.1.0'));
      const u = 'https://api.github.com/repos/a/b/releases/latest';
      expect(UpdateService.formatUrlWithMirror(u, ''), u);
      expect(UpdateService.formatUrlWithMirror(u, 'http://mirror.local/'), u);
      expect(UpdateService.formatUrlWithMirror(u, 'https://ghproxy.net'), 'https://ghproxy.net/$u');
      expect(
        UpdateService.formatUrlWithMirror(u, 'https://ghproxy.net/'),
        'https://ghproxy.net/$u',
      );
      expect(UpdateService.compareSemVer('v2.0.0', 'v1.9.9'), greaterThan(0));
      expect(UpdateService.compareSemVer('1.8.1', 'v1.8.0'), greaterThan(0));
      expect(UpdateService.compareSemVer('beta', 'alpha'), greaterThan(0));
      expect(UpdateService.isNewerVersion('v2.0.0'), isTrue);
      expect(UpdateService.isNewerVersion(UpdateService.currentGuiVersion), isFalse);
    });

    test('BinaryManager overrides, persistence, disableProcessProbe, and inspectBinary', () async {
      final mgr = await BinaryManager.init();
      expect(BinaryManager.isCompatibleCoreVersion('v5.0.3'), isTrue);
      expect(BinaryManager.isCompatibleCoreVersion('v4.9.9'), isFalse);
      expect(BinaryManager.supportsV51Contracts('v5.1.0'), isTrue);
      expect(BinaryManager.supportsV51Contracts('v5.0.3'), isFalse);

      await mgr.setCustomAgentPath('/tmp/c_agent');
      await mgr.setCustomSignalPath('/tmp/c_signal');
      expect(await mgr.resolveAgentPath('/tmp/p_ag'), p.normalize(p.absolute('/tmp/p_ag')));
      expect(await mgr.resolveAgentPath(), mgr.customAgentPath);
      expect(await mgr.resolveSignalPath(), mgr.customSignalPath);
      await mgr.setCustomAgentPath(' ');
      await mgr.setCustomSignalPath(null);
      expect(mgr.customAgentPath, isNull);
      expect(await mgr.resolveAgentPath(), contains('agent'));
      expect(await mgr.resolveSignalPath(), contains('signal'));

      final prefs = await SharedPreferences.getInstance();
      final noProbe = BinaryManager(prefs, disableProcessProbe: true);
      final fake = await noProbe.inspectBinary('/none', expectedRole: CoreRole.agent);
      expect(fake.isValid && fake.supportsV51 && fake.role == CoreRole.agent, isTrue);

      if (Platform.isWindows) return;
      final dir = await Directory.systemTemp.createTemp('gw_bin_mgr_');
      addTearDown(() => dir.delete(recursive: true));

      expect((await mgr.inspectBinary(p.join(dir.path, 'missing'))).exists, isFalse);
      final cnt = File(p.join(dir.path, 'runs.txt'));
      final stubCmd = 'echo x >> "${cnt.path}"\necho "webrtc-gateway-agent v5.1.0"';
      final okStub = await _writeStub(dir, 'ok', stubCmd);
      final first = await mgr.inspectBinary(okStub.path, expectedRole: CoreRole.agent);
      expect(first.isValid && first.supportsV51, isTrue);
      final hit = await mgr.inspectBinary(okStub.path, expectedRole: CoreRole.agent);
      expect(hit.version, 'v5.1.0');
      expect((await cnt.readAsLines()).length, 1);
      final mis = await mgr.inspectBinary(okStub.path, expectedRole: CoreRole.signal);
      expect(mis.isValid, isFalse);
      await mgr.inspectBinary(okStub.path, useCache: false);
      expect((await cnt.readAsLines()).length, 2);
      mgr.clearInspectCache();

      final oldStub = await _writeStub(dir, 'old', 'echo "webrtc-gateway-agent v4.9.0"');
      expect((await mgr.inspectBinary(oldStub.path)).error, contains('v4.9.0'));
      final badExit = await _writeStub(dir, 'bad_exit', 'exit 2');
      expect((await mgr.inspectBinary(badExit.path)).isValid, isFalse);
      final overflow = await _writeStub(dir, 'overflow', 'printf "%01200d" 0');
      expect((await mgr.inspectBinary(overflow.path)).isValid, isFalse);
      final nonExec = File(p.join(dir.path, 'non_exec'))..writeAsStringSync('x');
      final neInfo = await mgr.inspectBinary(nonExec.path);
      expect(neInfo.exists && !neInfo.isValid, isTrue);
    });
  });

  group('DiagnosticService deterministic coverage', () {
    test('NatTypeExt, STUN packet builder/parser, rankStunServers, and loopback probes', () async {
      const direct = {
        NatType.openInternet,
        NatType.fullCone,
        NatType.restrictedCone,
        NatType.portRestricted,
        NatType.coneUnknown,
      };
      for (final nat in NatType.values) {
        expect(nat.displayNameZh, isNotEmpty);
        expect(nat.displayNameEn, isNotEmpty);
        expect(nat.isDirectP2PRecommended, direct.contains(nat));
      }
      expect(const StunMappedAddress('1.2.3.4', 5678).toString(), '1.2.3.4:5678');

      final tx = Uint8List.fromList(List<int>.generate(12, (i) => i + 1));
      final plainReq = _D.buildBindingRequest(fixedTransactionId: tx);
      expect(plainReq.packet.length, 20);
      expect(_D.matchesTransactionId(plainReq.packet, tx), isTrue);
      expect(_D.matchesTransactionId([1, 2], tx), isFalse);
      final chReq = _D.buildBindingRequest(
        changeIP: true,
        changePort: true,
        fixedTransactionId: tx,
      );
      expect(chReq.packet.length, 28);
      expect(chReq.packet[27], 0x06);

      final xorR = _stunResp(tx, const [203, 0, 113, 42], 41234, other: 0x802C);
      final pXor = _D.parseBindingResponse(xorR, tx);
      expect(pXor?.mappedAddress?.toString(), '203.0.113.42:41234');
      expect(pXor?.otherAddress?.toString(), '198.51.100.2:3479');

      final mapR = _stunResp(tx, const [192, 0, 2, 7], 5000, xor: false, other: 0x0005);
      final pMap = _D.parseBindingResponse(mapR, tx);
      expect(pMap?.mappedAddress?.toString(), '192.0.2.7:5000');
      expect(pMap?.otherAddress?.toString(), '198.51.100.2:3479');

      expect(_D.parseBindingResponse([0, 1], tx), isNull);
      expect(_D.parseBindingResponse(Uint8List.fromList(xorR)..[0] = 0, tx), isNull);
      expect(_D.parseBindingResponse(Uint8List.fromList(xorR)..[4] = 0, tx), isNull);
      expect(_D.parseBindingResponse(Uint8List.fromList(xorR)..[8] ^= 0xFF, tx), isNull);
      final emptyHdr = Uint8List.fromList(xorR.sublist(0, 20))
        ..[2] = 0
        ..[3] = 0;
      expect(_D.parseBindingResponse(emptyHdr, tx), isNull);

      // Truncated STUN attribute length claiming more bytes than msgLen/packet bounds must not throw.
      final truncAttr = Uint8List.fromList([
        0x01,
        0x01,
        0x00,
        0x08,
        0x21,
        0x12,
        0xA4,
        0x42,
        ...tx,
        0x00,
        0x20,
        0x00,
        0x20,
        0x00,
        0x01,
        0x00,
        0x00,
      ]);
      expect(_D.parseBindingResponse(truncAttr, tx), isNull);

      // RFC 8489 §14.1–14.2 IPv6 (family 0x02, 20B) XOR-MAPPED-ADDRESS, MAPPED-ADDRESS,
      // OTHER-ADDRESS, and CHANGED-ADDRESS decoding.
      final v6Xor = _stunRespV6(
        tx,
        InternetAddress('2001:db8::1').rawAddress,
        41234,
        other: 0x802C,
      );
      final pXorV6 = _D.parseBindingResponse(v6Xor, tx);
      expect(pXorV6?.mappedAddress?.ip, '2001:db8::1');
      expect(pXorV6?.mappedAddress?.port, 41234);
      expect(pXorV6?.mappedAddress?.toString(), '[2001:db8::1]:41234');
      expect(pXorV6?.otherAddress?.toString(), '[2001:db8::2]:3479');

      final v6Map = _stunRespV6(
        tx,
        InternetAddress('2001:db8:abcd::42').rawAddress,
        5000,
        xor: false,
        other: 0x0005,
      );
      final pMapV6 = _D.parseBindingResponse(v6Map, tx);
      expect(pMapV6?.mappedAddress?.ip, '2001:db8:abcd::42');
      expect(pMapV6?.mappedAddress?.port, 5000);
      expect(pMapV6?.otherAddress?.toString(), '[2001:db8::2]:3479');

      // Truncated IPv6 attributes (declared attrLen < 20, or declared 20B cut off by packet end).
      final truncV6ShortLen = Uint8List.fromList([
        0x01, 0x01, 0x00, 0x10, 0x21, 0x12, 0xA4, 0x42, ...tx, //
        0x00, 0x20, 0x00, 0x0C, 0x00, 0x02, 0x12, 0x34, 1, 2, 3, 4, 5, 6, 7, 8,
      ]);
      expect(_D.parseBindingResponse(truncV6ShortLen, tx), isNull);
      final truncV6Oob = Uint8List.fromList([
        0x01, 0x01, 0x00, 0x18, 0x21, 0x12, 0xA4, 0x42, ...tx, //
        0x00, 0x01, 0x00, 0x14, 0x00, 0x02, 0x12, 0x34, 1, 2, 3, 4, 5, 6, 7, 8,
      ]);
      expect(_D.parseBindingResponse(truncV6Oob, tx), isNull);

      // IPv6 bracketed & bare STUN/TURN endpoint parsing.
      final parsedV6 = _D.parseStunHostPort('[2001:db8::1]:3479');
      expect(parsedV6.host, '2001:db8::1');
      expect(parsedV6.port, 3479);
      expect(parsedV6.isIpv6Literal, isTrue);
      expect(_D.parseStunHostPort('[::1]').port, 3478);
      expect(_D.parseStunHostPort('2001:db8::1').isIpv6Literal, isTrue);

      // Live loopback IPv6 UDP TURN probe returning real RFC 8489 family=0x02 IPv6 packet.
      try {
        final v6Srv = await RawDatagramSocket.bind(InternetAddress.loopbackIPv6, 0);
        addTearDown(v6Srv.close);
        v6Srv.listen((event) {
          if (event != RawSocketEvent.read) return;
          final dg = v6Srv.receive();
          if (dg == null || dg.data.length < 20) return;
          final reply = _stunRespV6(
            dg.data.sublist(8, 20),
            InternetAddress.loopbackIPv6.rawAddress,
            dg.port,
          );
          v6Srv.send(reply, dg.address, dg.port);
        });
        final v6Turn = await _D().probeTurnEndpoint('turn:[::1]:${v6Srv.port}?transport=udp');
        expect(v6Turn.reachable, isTrue);
      } on SocketException {
        // Host kernel has IPv6 loopback disabled.
      }

      final diag = _D();
      final fast = await _mockStun();
      final slow = await _mockStun(delay: const Duration(milliseconds: 60));
      addTearDown(fast.close);
      addTearDown(slow.close);
      final stuns = ['invalid..host:3478', '127.0.0.1:${slow.port}', 'stun:127.0.0.1:${fast.port}'];
      final ranked = await diag.rankStunServers(stuns);
      expect(ranked.map((r) => r.available).toList(), [true, true, false]);
      expect(ranked[0].latencyMs, lessThanOrEqualTo(ranked[1].latencyMs));

      final tcp = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(tcp.close);
      tcp.listen((c) {
        c.add(utf8.encode('HTTP/1.1 400 Bad Request\r\n\r\n'));
        unawaited(c.close());
      });
      final closed = await _closedPort();
      expect((await diag.probeSignalEndpoint('ftp://bad')).reachable, isFalse);
      expect((await diag.probeSignalEndpoint('ws://127.0.0.1:${tcp.port}/ws')).reachable, isTrue);
      expect((await diag.probeSignalEndpoint('wss://127.0.0.1:${tcp.port}/ws')).reachable, isFalse);
      expect((await diag.probeSignalEndpoint('ws://127.0.0.1:$closed/ws')).reachable, isFalse);

      final httpSrv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => httpSrv.close(force: true));
      httpSrv.listen((req) {
        req.response.statusCode = HttpStatus.ok;
        unawaited(req.response.close());
      });
      expect((await diag.probeLocalTarget('ws://127.0.0.1:80')).reachable, isFalse);
      final uOk = 'http://127.0.0.1:${httpSrv.port}/';
      final tOk = await diag.probeLocalTarget(uOk, allowSelfSigned: true);
      expect(tOk.reachable && tOk.statusCode == HttpStatus.ok, isTrue);
      expect((await diag.probeLocalTarget('https://127.0.0.1:${tcp.port}/')).reachable, isFalse);
      expect((await diag.probeLocalTarget('http://127.0.0.1:$closed/')).reachable, isFalse);

      expect((await diag.probeTurnEndpoint('http://bad')).reachable, isFalse);
      final tUdp = await diag.probeTurnEndpoint('turn:127.0.0.1:${fast.port}?transport=udp');
      final tTcp = await diag.probeTurnEndpoint('turn:127.0.0.1:${tcp.port}?transport=tcp');
      final tRef = await diag.probeTurnEndpoint('turn:127.0.0.1:$closed?transport=tcp');
      expect([tUdp.reachable, tTcp.reachable, tRef.reachable], [true, true, false]);
      expect((await diag.probeTurnEndpoint('turns:127.0.0.1:${tcp.port}')).reachable, isFalse);
    });
  });

  group('GatewayShareService & ProcessSupervisor security coverage', () {
    test('GatewayShareService pk helpers, mint/revoke errors, and CLI arg builders', () async {
      const pk = 'AbCdEfGhIjKlMnOpQrStUv';
      final prof = AgentProfile(id: 'p1', name: 'N', nodeId: 'mynode', portalUrl: 'https://p.ex');
      final pinned = GatewayShareService.pinnedUrlFromPkHash(prof, pk);
      expect(pinned, 'https://p.ex/#mynode?pk=$pk');
      expect(GatewayShareService.extractPkHash(pinned), pk);
      expect(GatewayShareService.pinnedUrlFromPkHash(prof, 'bad'), isNull);

      final fail = GatewayShareService(
        (_, _) async => ProcessResult(1, 1, '', 'level=ERROR msg="denied" err="expired"\n'),
      );
      const fiveM = Duration(minutes: 5);
      await expectLater(
        () => fail.mint(prof, lifetime: fiveM),
        throwsA(isA<GatewayShareException>()),
      );
      await expectLater(() => fail.mint(prof, lifetime: Duration.zero), throwsFormatException);
      await expectLater(
        () => fail.mint(prof, lifetime: fiveM, path: '/a/../b'),
        throwsFormatException,
      );

      final rawJson = jsonEncode({'node': 'mynode', 'jti': 'jti123', 'exp': 1900000000});
      final payload = base64Url.encode(utf8.encode(rawJson)).replaceAll('=', '');
      final sUrl = 'https://p.ex/#mynode?pk=$pk&cap=$payload.${'A' * 86}';
      final parsed = GatewayShareService.parseShare(prof, sUrl);
      final emptyErr = GatewayShareService((_, _) async => ProcessResult(1, 1, '', ''));
      await expectLater(() => emptyErr.revoke(prof, parsed), throwsA(isA<GatewayShareException>()));

      final dirArgs = ProcessSupervisor.buildAgentArgs(
        prof.copyWith(
          mode: TunnelMode.dir,
          dirPath: '/tmp/www',
          allowPublic: true,
          ephemeralIdentity: true,
          hideDotfiles: false,
          fileInlineActive: true,
          followSymlinks: true,
          iceMdns: false,
          crossOriginIsolated: true,
          logLevel: 'debug',
          logFormat: 'json',
        ),
        metricsPort: 0,
        includeV51LogFlags: true,
        readyFile: '/tmp/r.json',
        exitOnStdinEof: true,
      ).join(' ');
      expect(dirArgs, contains('-hide-dotfiles=false'));
      expect(dirArgs, contains('-log-level debug'));
      final sigArgs = ProcessSupervisor.buildSignalArgs(
        SignalServerConfig(
          tlsAuto: true,
          allowAllOrigins: true,
          allowAnonymousAgents: true,
          allowForceRekey: true,
          logLevel: 'warn',
          logFormat: 'json',
        ),
        includeV51LogFlags: true,
        readyFile: '/tmp/s.json',
        exitOnStdinEof: true,
      ).join(' ');
      expect(sigArgs, contains('-allow-force-rekey=true'));
      expect(sigArgs, contains('-log-format json'));
    });

    test('ProcessSupervisor redacts secrets, truncates >4096B, blocks symlink collision, and checks health', () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('gw_sup_sec_');
      addTearDown(() => dir.delete(recursive: true));
      final mgr = BinaryManager(await SharedPreferences.getInstance());
      final sup = ProcessSupervisor(mgr, dataDirectory: dir.path);
      addTearDown(sup.dispose);

      final realKey = File(p.join(dir.path, 'id.pem'))..writeAsStringSync('k');
      final stateLink = Link(p.join(dir.path, 'id.state.link'));
      await stateLink.create(realKey.path);
      final symProf = AgentProfile(
        id: 'sym1',
        name: 'S',
        nodeId: 'symnode',
        allowPublic: true,
        identityKey: realKey.path,
        stateFile: stateLink.path,
      );
      expect(await sup.startAgent(symProf), isFalse);
      expect(sup.getOrCreateState('sym1').lastError, isNotNull);

      const sigSec = 'CanarySig+Sec/9f3a!';
      const accSec = 'CanaryAcc+Sec/7b2c!';
      const turnPass = 'CanaryTurn+Pass/4d1e!';
      const proxyUrl = 'http://user:CanaryProxy+Pass=8a6f@127.0.0.1:8080';
      final encSig = Uri.encodeComponent(sigSec);
      final encTurn = Uri.encodeComponent(turnPass);
      final stub = await _writeStub(
        dir,
        'leaky_agent',
        'if [ "\$1" = "-version" ]; then echo "webrtc-gateway-agent v5.1.0"; exit 0; fi\n'
            'echo \'level=INFO msg="Config check" identity=pk:AbCdEfGhIjKlMnOpQrStUv\' >&2\n'
            'echo "level=ERROR msg=leak err=\\"\$SIGNAL_SECRET \$ACCESS_SECRET \$TURN_PASS \$PROXY_URL $encSig $encTurn\\"" >&2\n'
            'printf "LONG_%04500d\\n" 0 >&2\n'
            'exit 1',
      );
      final prof = AgentProfile(
        id: 'redact1',
        name: 'R',
        nodeId: 'redactnode',
        signalSecret: sigSec,
        accessSecret: accSec,
        turnUrl: 'turn:127.0.0.1:3478?transport=udp',
        turnUser: 'u',
        turnPass: turnPass,
        proxy: proxyUrl,
        customBinaryPath: stub.path,
      );
      expect(await sup.startAgent(prof), isFalse);
      final st = sup.getOrCreateState('redact1');
      expect(st.lastKnownPkHash, 'AbCdEfGhIjKlMnOpQrStUv');
      final combined = '${st.recentLogs.join('\n')}\n${st.lastError ?? ''}';
      for (final c
          in '$sigSec|$accSec|$turnPass|$proxyUrl|CanaryProxy+Pass=8a6f|$encSig|$encTurn'.split(
            '|',
          )) {
        expect(combined, isNot(contains(c)), reason: 'Leaked $c');
      }
      expect(combined, contains('***'));
      expect(st.recentLogs.every((line) => line.length <= 4096), isTrue);
      expect(sup.globalLogs, isNotEmpty);
      expect(sup.globalLogVersion, greaterThan(0));

      sup.clearLogs('redact1');
      expect(st.recentLogs, isEmpty);
      expect(sup.globalLogs, isEmpty);
      sup.clearLogs();

      expect(await sup.startAgent(prof.copyWith(id: '__signal__')), isFalse);
      expect(await sup.startAgent(prof.copyWith(logLevel: 'invalid')), isFalse);
      expect(await sup.startAgent(prof.copyWith(logFormat: 'invalid')), isFalse);
      expect(await sup.startSignalServer(SignalServerConfig(addr: 'bad-addr')), isFalse);
      final badM = SignalServerConfig(metricsAddr: '192.168.1.9:9090');
      expect(await sup.startSignalServer(badM), isFalse);

      const mint = ['-mint-link', '60s'];
      await expectLater(
        () => sup.runAgentCommand(prof.copyWith(id: '__signal__'), mint),
        throwsArgumentError,
      );
      await expectLater(
        () => sup.runAgentCommand(prof.copyWith(ephemeralIdentity: true), mint),
        throwsA(isA<GatewayShareException>()),
      );
      await expectLater(() => sup.runAgentCommand(prof, const ['-bad', '1']), throwsArgumentError);

      final healthSrv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => healthSrv.close(force: true));
      healthSrv.listen((req) {
        req.response
          ..statusCode = HttpStatus.ok
          ..write(jsonEncode({'status': 'ok', 'version': 'v5.1.0'}));
        unawaited(req.response.close());
      });
      final hUrl = 'http://127.0.0.1:${healthSrv.port}/healthz';
      expect(await sup.probeSignalHealth(SignalServerConfig(), hUrl), isTrue);
      expect(await sup.probeSignalHealth(SignalServerConfig(), '::invalid::'), isFalse);
    }, skip: Platform.isWindows);
  });

  group('Canary zero-plaintext leak matrix & repository helpers', () {
    test('zero canary leakage across exports, YAML, .enc.json, and DPAPI v3 storage', () async {
      final canaries = 'CanaryAgentSig_9f3a7c|CanaryAgentAcc_7b2c4e|CanaryTurnPass_4d1e8a|CanaryProxyPwd_8a6f2d|CanarySignalSec_5e0b1f|CanaryShareToken_3c9d7a'
          .split('|');
      final dir = await Directory.systemTemp.createTemp('gw_canary_');
      addTearDown(() => dir.delete(recursive: true));

      final protector = _FakeDpapi();
      final repo = ConfigRepository(baseDirOverride: dir, secretProtector: protector);
      await repo.init();
      expect(repo.credentialStorageMode, CredentialStorageMode.windowsDpapi);

      final prof = AgentProfile(
        id: 'canary-agent',
        name: 'Canary',
        nodeId: 'canarynode',
        signalUrl: 'wss://signal.example.com/ws',
        signalSecret: canaries[0],
        accessSecret: canaries[1],
        turnUrl: 'turn:relay.example.com:3478?transport=udp',
        turnUser: 'relayuser',
        turnPass: canaries[2],
        proxy: 'http://puser:${canaries[3]}@127.0.0.1:8080',
      );
      final sigCfg = SignalServerConfig(
        signalSecret: canaries[4],
        portalOrigin: 'https://portal.example.com',
        sandboxOrigin: 'https://*.sandbox.example.net',
      );
      final now = DateTime.now().toUtc();
      repo
        ..addProfile(prof)
        ..updateSignalConfig(sigCfg)
        ..recordIssuedShare(
          IssuedShareRecord(
            id: 'jti-canary',
            profileId: prof.id,
            nodeId: prof.nodeId,
            url: 'https://portal.example.com/#canarynode?cap=${canaries[5]}',
            createdAt: now,
            expiresAt: now.add(const Duration(hours: 1)),
          ),
        );
      await repo.save();

      final paths = [
        for (final n in 'ag.json|sg.json|all.json|ag.yaml|sg.yaml'.split('|')) p.join(dir.path, n),
      ];
      await repo.exportAgentsToFile(paths[0]);
      await repo.exportSignalToFile(paths[1]);
      await repo.exportAllToFile(paths[2]);
      await repo.exportUpstreamAgentYaml(prof.id, paths[3]);
      await repo.exportUpstreamSignalYaml(paths[4]);

      final encJson = await repo.exportEncryptedBundleJson(
        'StrongPassphrase#2026',
        kdfParams: Argon2idParams.fastTestParams,
      );
      final dpapiPath = p.join(dir.path, 'webrtc_gateway_config.json');
      final blobs = [
        repo.exportBundleJson(),
        for (final path in paths) await File(path).readAsString(),
        encJson,
        await File(dpapiPath).readAsString(),
      ];
      for (final blob in blobs) {
        for (final c in canaries) {
          expect(blob, isNot(contains(c)), reason: 'Leaked $c');
        }
      }

      final clear = jsonEncode(
        await ConfigCryptoService.decryptBundleJson(encJson, 'StrongPassphrase#2026'),
      );
      for (final c in canaries.take(5)) {
        expect(clear, contains(c));
      }
      expect(const EncryptedConfigAuthException('x').toString(), contains('x'));
      expect(const EncryptedConfigFormatException('y').toString(), contains('y'));

      final reloaded = ConfigRepository(baseDirOverride: dir, secretProtector: protector);
      await reloaded.init();
      final loaded = reloaded.getById(prof.id)!;
      expect(
        [
          loaded.signalSecret,
          loaded.accessSecret,
          loaded.turnPass,
          reloaded.signalConfig.signalSecret,
        ],
        [canaries[0], canaries[1], canaries[2], canaries[4]],
      );
      expect(loaded.proxy, contains(canaries[3]));
      expect(reloaded.issuedSharesFor(prof.id).single.url, contains(canaries[5]));

      await expectLater(() => reloaded.importFromFile(dpapiPath), throwsFormatException);
      final encFile = File(p.join(dir.path, 'b.enc.json'))..writeAsStringSync(encJson);
      await expectLater(
        () => reloaded.importFromFile(encFile.path),
        throwsA(isA<EncryptedConfigAuthException>()),
      );
      final badJson = File(p.join(dir.path, 'bad.json'))..writeAsStringSync('{not json');
      await expectLater(() => reloaded.importFromFile(badJson.path), throwsFormatException);
      final badYaml = File(p.join(dir.path, 'bad.yaml'))..writeAsStringSync('unknown_key: 1\n');
      await expectLater(() => reloaded.importFromFile(badYaml.path), throwsFormatException);

      final stateFile = File(p.join(dir.path, 'state.json'));
      final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
      stateFile.writeAsStringSync(
        jsonEncode({
          'revoked': {'jti-canary': exp, 'old': 1},
        }),
      );
      final revokedIds = await ConfigRepository.readRevokedCapabilityIds(stateFile.path);
      expect(revokedIds, {'jti-canary'});
      expect(reloaded.applyExternalRevocations(prof.id, revokedIds), 1);
      expect(reloaded.pruneInactiveShares(prof.id), 1);
      final agentDir = reloaded.agentDataDir(prof.id)!..createSync(recursive: true);
      await reloaded.deleteAgentDataDir(prof.id);
      expect(agentDir.existsSync(), isFalse);
      await reloaded.resetUnreadableConfig();
      expect(reloaded.isWriteDisabled, isFalse);
      expect(reloaded.lastLoadError, isNull);
    });
  });
}
