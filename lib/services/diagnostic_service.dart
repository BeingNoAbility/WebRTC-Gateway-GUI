import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../core/i18n.dart';

part 'diagnostic_stun_codec.dart';

enum NatType {
  unknown,
  openInternet,
  fullCone,
  restrictedCone,
  portRestricted,
  coneUnknown,
  symmetric,
  blocked,
  detecting,
}

extension NatTypeExt on NatType {
  String get displayNameZh => switch (this) {
    NatType.unknown => '尚未检测 (点击右侧开始诊断)',
    NatType.openInternet => '公网独立 IP (Open Internet)',
    NatType.fullCone => '全锥形 (Full Cone NAT / NAT 1) - 最佳穿透',
    NatType.restrictedCone => 'IP 受限锥形 (Restricted Cone / NAT 2) - 极佳',
    NatType.portRestricted => '端口受限锥形 (Port Restricted / NAT 3) - 良好',
    NatType.coneUnknown => '锥形 NAT (NAT 1~3) - 支持 P2P 直连',
    NatType.symmetric => '对称型 (Symmetric NAT / NAT 4) - 建议使用 TURN 中继',
    NatType.blocked => 'UDP 防火墙阻断 (Blocked)',
    NatType.detecting => '正在诊断检测中...',
  };

  String get displayNameEn => switch (this) {
    NatType.unknown => 'Not Detected Yet (Click to Start)',
    NatType.openInternet => 'Open Internet (Public IP)',
    NatType.fullCone => 'Full Cone NAT (NAT 1, Best P2P)',
    NatType.restrictedCone => 'Restricted Cone NAT (NAT 2, Great)',
    NatType.portRestricted => 'Port Restricted NAT (NAT 3, Good)',
    NatType.coneUnknown => 'Cone NAT (NAT 1-3, Direct P2P Ready)',
    NatType.symmetric => 'Symmetric NAT (NAT 4, Recommend TURN Relay)',
    NatType.blocked => 'UDP Blocked by Firewall',
    NatType.detecting => 'Detecting...',
  };

  bool get isDirectP2PRecommended =>
      this == NatType.fullCone ||
      this == NatType.restrictedCone ||
      this == NatType.portRestricted ||
      this == NatType.coneUnknown ||
      this == NatType.openInternet;
}

class SignalProbeResult {
  final bool reachable;
  final int? latencyMs;
  final String detail;

  const SignalProbeResult({required this.reachable, this.latencyMs, required this.detail});
}

class NatDetectionDetail {
  final NatType type;
  final StunMappedAddress? mappedAddress;
  final String? serverUsed;
  final bool hasGlobalIPv6;

  const NatDetectionDetail({
    required this.type,
    this.mappedAddress,
    this.serverUsed,
    this.hasGlobalIPv6 = false,
  });
}

class TargetProbeResult {
  final bool reachable;
  final int? statusCode;
  final int? latencyMs;
  final String detail;

  const TargetProbeResult({
    required this.reachable,
    this.statusCode,
    this.latencyMs,
    required this.detail,
  });
}

class DiagnosticService {
  static final Random _random = Random.secure();

  // Built-in list of public STUN servers
  static const List<String> defaultStunServers = [
    'stun.cloudflare.com:3478',
    'stun.syncthing.net:3478',
    'stun.qq.com:3478',
    'stun.miwifi.com:3478',
    'stun.l.google.com:19302',
    'stun1.l.google.com:19302',
    'stun2.l.google.com:19302',
  ];

  // RFC 3489 / RFC 5780 capable STUN servers for CHANGE-REQUEST tests
  static const List<String> _rfc3489StunServers = [
    'stun.sipgate.net:3478',
    'stun.voip.blackberry.com:3478',
    'stun.freeswitch.org:3478',
  ];

  /// Parses a STUN/TURN `host[:port]` or `[ipv6][:port]` endpoint string.
  static ({String host, int port, bool isIpv6Literal}) parseStunHostPort(
    String serverHostAndPort, {
    int defaultPort = 3478,
  }) => _parseStunHostPort(serverHostAndPort, defaultPort: defaultPort);

  /// Pings a STUN server via lightweight UDP probe and returns roundtrip latency in ms.
  Future<StunLatencyResult> pingStunServer(String serverHostAndPort) async {
    final parsed = parseStunHostPort(serverHostAndPort);
    final host = parsed.host;
    final port = parsed.port;

    RawDatagramSocket? socket;
    StreamSubscription<RawSocketEvent>? sub;
    try {
      final addresses = parsed.isIpv6Literal
          ? [InternetAddress(host)]
          : await InternetAddress.lookup(
              host,
              type: InternetAddressType.any,
            ).timeout(const Duration(seconds: 2));
      if (addresses.isEmpty) {
        return StunLatencyResult(server: serverHostAndPort, latencyMs: -1, available: false);
      }
      final target = addresses.firstWhere(
        (a) => a.type == InternetAddressType.IPv4,
        orElse: () => addresses.first,
      );
      final bindAddr = target.type == InternetAddressType.IPv6
          ? InternetAddress.anyIPv6
          : InternetAddress.anyIPv4;
      socket = await RawDatagramSocket.bind(bindAddr, 0);
      final req = buildBindingRequest();
      final completer = Completer<int>();
      final sw = Stopwatch();

      sub = socket.listen((event) {
        if (event == RawSocketEvent.read) {
          final datagram = socket?.receive();
          if (datagram != null && parseBindingResponse(datagram.data, req.transactionId) != null) {
            sw.stop();
            if (!completer.isCompleted) {
              completer.complete(sw.elapsedMilliseconds);
            }
          }
        }
      });

      sw.start();
      socket.send(req.packet, target, port);

      final latency = await completer.future.timeout(
        const Duration(seconds: 2),
        onTimeout: () => -1,
      );

      return StunLatencyResult(
        server: serverHostAndPort,
        latencyMs: latency,
        available: latency >= 0,
      );
    } catch (_) {
      return StunLatencyResult(server: serverHostAndPort, latencyMs: -1, available: false);
    } finally {
      await sub?.cancel();
      socket?.close();
    }
  }

  /// Pings all default STUN servers concurrently and sorts them by lowest latency.
  Future<List<StunLatencyResult>> rankStunServers([List<String>? candidates]) async {
    final list = candidates ?? defaultStunServers;
    final results = await Future.wait(list.map(pingStunServer));

    results.sort((a, b) {
      if (a.available && !b.available) return -1;
      if (!a.available && b.available) return 1;
      return a.latencyMs.compareTo(b.latencyMs);
    });

    return results;
  }

  /// Diagnoses NAT Type using RFC 3489 / RFC 5780 multi-stage UDP probes.
  Future<NatType> detectNatType() async => (await detectNatTypeDetailed()).type;

  /// Detailed NAT diagnosis returning discovered public IP:port, server used,
  /// global IPv6 presence, and optional per-stage progress callback.
  Future<NatDetectionDetail> detectNatTypeDetailed({
    void Function(String stage)? onProgress,
  }) async {
    var hasGlobalIPv6 = false;
    try {
      final v6Ifaces = await NetworkInterface.list(type: InternetAddressType.IPv6);
      hasGlobalIPv6 = v6Ifaces
          .expand((i) => i.addresses)
          .any(
            (a) =>
                !a.isLoopback &&
                !a.isLinkLocal &&
                !a.address.startsWith('fc') &&
                !a.address.startsWith('fd'),
          );
    } catch (_) {}

    RawDatagramSocket? socket;
    StreamSubscription<RawSocketEvent>? sub;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);

      Uint8List? pendingTxId;
      Completer<Datagram?>? activeCompleter;

      sub = socket.listen((event) {
        if (event == RawSocketEvent.read) {
          final dg = socket?.receive();
          if (dg != null &&
              activeCompleter != null &&
              !activeCompleter!.isCompleted &&
              pendingTxId != null &&
              matchesTransactionId(dg.data, pendingTxId!)) {
            activeCompleter!.complete(dg);
          }
        }
      });

      Future<({StunResponseParsed? parsed, InternetAddress? serverIp, int serverPort})>
      probeBinding(
        String host,
        int port, {
        bool changeIP = false,
        bool changePort = false,
        Duration timeout = const Duration(milliseconds: 1800),
      }) async {
        try {
          final addresses = await InternetAddress.lookup(
            host,
            type: InternetAddressType.IPv4,
          ).timeout(const Duration(seconds: 2));
          if (addresses.isEmpty) {
            return (parsed: null, serverIp: null, serverPort: port);
          }
          final targetAddress = addresses.first;
          final req = buildBindingRequest(changeIP: changeIP, changePort: changePort);
          pendingTxId = req.transactionId;
          activeCompleter = Completer<Datagram?>();
          socket?.send(req.packet, targetAddress, port);

          final dg = await activeCompleter!.future.timeout(timeout, onTimeout: () => null);
          pendingTxId = null;
          if (dg == null) {
            return (parsed: null, serverIp: targetAddress, serverPort: port);
          }

          if (changeIP && dg.address == targetAddress) {
            return (parsed: null, serverIp: targetAddress, serverPort: port);
          }
          if (changePort && dg.port == port) {
            return (parsed: null, serverIp: targetAddress, serverPort: port);
          }

          final parsed = parseBindingResponse(dg.data, req.transactionId);
          return (parsed: parsed, serverIp: targetAddress, serverPort: port);
        } catch (_) {
          pendingTxId = null;
          return (parsed: null, serverIp: null, serverPort: port);
        }
      }

      final mappings = <StunMappedAddress>[];
      String? firstServer;
      String? rfc3489Host;
      var rfc3489Port = 3478;

      for (final endpoint in [
        ..._rfc3489StunServers,
        'stun.cloudflare.com:3478',
        'stun.syncthing.net:3478',
        'stun.qq.com:3478',
      ]) {
        onProgress?.call('STUN $endpoint');
        final parts = endpoint.split(':');
        final host = parts[0];
        final port = int.parse(parts[1]);
        final res = await probeBinding(host, port);
        final mapped = res.parsed?.mappedAddress;
        if (mapped != null) {
          mappings.add(mapped);
          firstServer ??= endpoint;
          if (rfc3489Host == null && res.parsed?.otherAddress != null) {
            rfc3489Host = host;
            rfc3489Port = port;
          }
        }
        if (mappings.length >= 2 && rfc3489Host != null) {
          break;
        }
      }

      if (mappings.isEmpty) {
        return NatDetectionDetail(type: NatType.blocked, hasGlobalIPv6: hasGlobalIPv6);
      }

      final first = mappings.first;

      try {
        final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
        final localIps = interfaces
            .expand((i) => i.addresses)
            .where((a) => !a.isLoopback)
            .map((a) => a.address)
            .toSet();
        if (localIps.contains(first.ip)) {
          return NatDetectionDetail(
            type: NatType.openInternet,
            mappedAddress: first,
            serverUsed: firstServer,
            hasGlobalIPv6: hasGlobalIPv6,
          );
        }
      } catch (_) {}

      if (mappings.length >= 2) {
        final second = mappings[1];
        if (first.port != second.port || first.ip != second.ip) {
          return NatDetectionDetail(
            type: NatType.symmetric,
            mappedAddress: first,
            serverUsed: firstServer,
            hasGlobalIPv6: hasGlobalIPv6,
          );
        }
      }

      if (rfc3489Host != null) {
        onProgress?.call('CHANGE-IP+PORT ($rfc3489Host)');
        final changedBoth = await probeBinding(
          rfc3489Host,
          rfc3489Port,
          changeIP: true,
          changePort: true,
          timeout: const Duration(milliseconds: 1600),
        );
        if (changedBoth.parsed != null) {
          return NatDetectionDetail(
            type: NatType.fullCone,
            mappedAddress: first,
            serverUsed: '$rfc3489Host:$rfc3489Port',
            hasGlobalIPv6: hasGlobalIPv6,
          );
        }

        onProgress?.call('CHANGE-PORT ($rfc3489Host)');
        final changedPort = await probeBinding(
          rfc3489Host,
          rfc3489Port,
          changeIP: false,
          changePort: true,
          timeout: const Duration(milliseconds: 1600),
        );
        if (changedPort.parsed != null) {
          return NatDetectionDetail(
            type: NatType.restrictedCone,
            mappedAddress: first,
            serverUsed: '$rfc3489Host:$rfc3489Port',
            hasGlobalIPv6: hasGlobalIPv6,
          );
        }

        return NatDetectionDetail(
          type: NatType.portRestricted,
          mappedAddress: first,
          serverUsed: '$rfc3489Host:$rfc3489Port',
          hasGlobalIPv6: hasGlobalIPv6,
        );
      }

      return NatDetectionDetail(
        type: mappings.length >= 2 ? NatType.coneUnknown : NatType.unknown,
        mappedAddress: first,
        serverUsed: firstServer,
        hasGlobalIPv6: hasGlobalIPv6,
      );
    } catch (_) {
      return NatDetectionDetail(type: NatType.unknown, hasGlobalIPv6: hasGlobalIPv6);
    } finally {
      await sub?.cancel();
      socket?.close();
    }
  }

  /// Builds a STUN Binding Request with a fresh random 96-bit Transaction ID.
  static StunPacketResult buildBindingRequest({
    bool changeIP = false,
    bool changePort = false,
    Uint8List? fixedTransactionId,
  }) => _buildStunBindingRequest(
    _random,
    changeIP: changeIP,
    changePort: changePort,
    fixedTransactionId: fixedTransactionId,
  );

  static bool matchesTransactionId(List<int> bytes, List<int> expectedTxId) =>
      _matchesStunTransactionId(bytes, expectedTxId);

  /// Parses STUN Binding Response (0x0101), verifying Magic Cookie and Transaction ID.
  static StunResponseParsed? parseBindingResponse(List<int> bytes, List<int> expectedTxId) =>
      _parseStunBindingResponse(bytes, expectedTxId);

  Future<SignalProbeResult> _probeTcpOrTls(
    String host,
    int port, {
    required bool useTls,
    required String label,
    required Duration timeout,
    required AppI18n i18n,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final socket = useTls
          ? await SecureSocket.connect(host, port, timeout: timeout)
          : await Socket.connect(host, port, timeout: timeout);
      sw.stop();
      socket.destroy();
      return SignalProbeResult(
        reachable: true,
        latencyMs: sw.elapsedMilliseconds,
        detail: '$host:$port$label (${sw.elapsedMilliseconds} ms)',
      );
    } on TimeoutException {
      return SignalProbeResult(
        reachable: false,
        detail: i18n.pick('连接 $host:$port 超时', 'Timed out connecting to $host:$port'),
      );
    } on HandshakeException catch (e) {
      return SignalProbeResult(
        reachable: false,
        detail: i18n.pick('TLS 握手失败：${e.message}', 'TLS handshake failed: ${e.message}'),
      );
    } on SocketException catch (e) {
      return SignalProbeResult(
        reachable: false,
        detail: e.message.isNotEmpty ? e.message : i18n.pick('连接被拒绝', 'Connection refused'),
      );
    } catch (e) {
      return SignalProbeResult(reachable: false, detail: e.toString());
    }
  }

  /// Verifies DNS + TCP/TLS reachability for a ws:// or wss:// signaling URL.
  Future<SignalProbeResult> probeSignalEndpoint(
    String rawUrl, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final i18n = AppI18n();
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        uri.host.isEmpty ||
        !const {'ws', 'wss', 'http', 'https'}.contains(uri.scheme.toLowerCase()) ||
        (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
      return SignalProbeResult(
        reachable: false,
        detail: i18n.pick(
          '地址无效：支持 ws://、wss://（中继 TURN 请用 turn: 或 turns:）',
          'Invalid endpoint URL (supported: ws://, wss://, turn:, turns:)',
        ),
      );
    }
    final useTls = uri.scheme.toLowerCase() == 'wss' || uri.scheme.toLowerCase() == 'https';
    final port = uri.hasPort ? uri.port : (useTls ? 443 : 80);
    return _probeTcpOrTls(uri.host, port, useTls: useTls, label: '', timeout: timeout, i18n: i18n);
  }

  /// Verifies local HTTP/HTTPS target service reachability (for `-target` mode).
  Future<TargetProbeResult> probeLocalTarget(
    String rawUrl, {
    bool allowSelfSigned = false,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final i18n = AppI18n();
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        uri.host.isEmpty ||
        (uri.scheme.toLowerCase() != 'http' && uri.scheme.toLowerCase() != 'https') ||
        (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
      return TargetProbeResult(
        reachable: false,
        detail: i18n.pick(
          '目标地址无效：请填写 http:// 或 https:// 地址',
          'Invalid URL (expected http:// or https://)',
        ),
      );
    }
    final client = HttpClient()
      ..findProxy = ((_) => 'DIRECT')
      ..connectionTimeout = timeout;
    if (allowSelfSigned) client.badCertificateCallback = (_, _, _) => true;
    final sw = Stopwatch()..start();
    try {
      final req = await client.openUrl('HEAD', uri).timeout(timeout);
      req.followRedirects = false;
      final resp = await req.close().timeout(timeout);
      sw.stop();
      await resp.drain<void>().timeout(const Duration(milliseconds: 300), onTimeout: () {});
      return TargetProbeResult(
        reachable: true,
        statusCode: resp.statusCode,
        latencyMs: sw.elapsedMilliseconds,
        detail: 'HTTP ${resp.statusCode} (${sw.elapsedMilliseconds} ms)',
      );
    } on TimeoutException {
      return TargetProbeResult(
        reachable: false,
        detail: i18n.pick('连接 ${uri.authority} 超时', 'Timed out connecting to ${uri.authority}'),
      );
    } on HandshakeException catch (e) {
      return TargetProbeResult(
        reachable: false,
        detail: i18n.pick(
          'TLS 错误（如为自签证书可勾选 -insecure-target）：${e.message}',
          'TLS error (consider -insecure-target): ${e.message}',
        ),
      );
    } on SocketException catch (e) {
      return TargetProbeResult(
        reachable: false,
        detail: e.message.isNotEmpty ? e.message : i18n.pick('连接被拒绝', 'Connection refused'),
      );
    } catch (e) {
      return TargetProbeResult(reachable: false, detail: e.toString());
    } finally {
      client.close(force: true);
    }
  }

  /// Probes an RFC 7065 TURN endpoint (`turn:` / `turns:` over UDP, TCP, or TLS).
  Future<SignalProbeResult> probeTurnEndpoint(
    String rawTurnUrl, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final i18n = AppI18n();
    final parsed = _parseTurnEndpointUri(rawTurnUrl);
    if (parsed == null) {
      return SignalProbeResult(
        reachable: false,
        detail: i18n.pick(
          '地址无效：TURN 须使用 turn: 或 turns:（如 turn:host:3478?transport=udp），信令请用 ws:// 或 wss://',
          'Invalid RFC 7065 TURN URI (supported: turn:, turns:; use ws:// or wss:// for signaling)',
        ),
      );
    }
    final (:scheme, :host, :port, :transport) = parsed;
    if (scheme == 'turn' && transport == 'udp') {
      final target = host.contains(':') ? '[$host]:$port' : '$host:$port';
      final stunRes = await pingStunServer(target);
      return SignalProbeResult(
        reachable: stunRes.available,
        latencyMs: stunRes.available ? stunRes.latencyMs : null,
        detail: stunRes.available
            ? '$target UDP (${stunRes.latencyMs} ms)'
            : i18n.pick('UDP STUN/TURN 探测超时：$target', 'UDP STUN/TURN timeout on $target'),
      );
    }
    final useTls = scheme == 'turns';
    return _probeTcpOrTls(
      host,
      port,
      useTls: useTls,
      label: useTls ? ' TLS' : ' TCP',
      timeout: timeout,
      i18n: i18n,
    );
  }
}
