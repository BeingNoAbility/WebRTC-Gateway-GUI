part of 'diagnostic_service.dart';

const List<int> _stunMagicCookie = [0x21, 0x12, 0xA4, 0x42];

final RegExp _turnUriPattern = RegExp(
  r'^(turns?):(\[[0-9a-fA-F:]+\]|[A-Za-z0-9.-]+)(?::(\d{1,5}))?(?:\?transport=(udp|tcp))?$',
  caseSensitive: false,
);

class StunLatencyResult {
  final String server;
  final int latencyMs;
  final bool available;

  const StunLatencyResult({required this.server, required this.latencyMs, required this.available});
}

class StunMappedAddress {
  final String ip;
  final int port;
  const StunMappedAddress(this.ip, this.port);

  @override
  String toString() => ip.contains(':') ? '[$ip]:$port' : '$ip:$port';
}

class StunResponseParsed {
  final StunMappedAddress? mappedAddress;
  final StunMappedAddress? otherAddress;

  const StunResponseParsed({this.mappedAddress, this.otherAddress});
}

class StunPacketResult {
  final Uint8List packet;
  final Uint8List transactionId;

  const StunPacketResult(this.packet, this.transactionId);
}

({String host, int port, bool isIpv6Literal}) _parseStunHostPort(
  String serverHostAndPort, {
  int defaultPort = 3478,
}) {
  final cleaned = serverHostAndPort.trim().replaceFirst(RegExp(r'^stuns?:'), '');
  if (cleaned.startsWith('[')) {
    final close = cleaned.indexOf(']');
    if (close > 1) {
      final host = cleaned.substring(1, close).trim();
      final tail = cleaned.substring(close + 1).trim();
      final port = tail.startsWith(':')
          ? int.tryParse(tail.substring(1)) ?? defaultPort
          : defaultPort;
      return (host: host, port: port, isIpv6Literal: true);
    }
  }
  final literal = InternetAddress.tryParse(cleaned);
  if (literal != null && literal.type == InternetAddressType.IPv6) {
    return (host: cleaned, port: defaultPort, isIpv6Literal: true);
  }
  final parts = cleaned.split(':');
  final host = parts[0].trim();
  final port = parts.length > 1 ? int.tryParse(parts[1]) ?? defaultPort : defaultPort;
  return (host: host, port: port, isIpv6Literal: false);
}

({String scheme, String host, int port, String transport})? _parseTurnEndpointUri(
  String rawTurnUrl,
) {
  final match = _turnUriPattern.firstMatch(rawTurnUrl.trim());
  if (match == null) return null;
  final scheme = match.group(1)!.toLowerCase();
  var host = match.group(2)!;
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
  }
  final rawPort = match.group(3);
  final int port;
  if (rawPort != null) {
    final parsedPort = int.tryParse(rawPort);
    if (rawPort.startsWith('0') || parsedPort == null || parsedPort < 1 || parsedPort > 65535) {
      return null;
    }
    port = parsedPort;
  } else {
    port = scheme == 'turns' ? 5349 : 3478;
  }
  final transport = (match.group(4) ?? (scheme == 'turns' ? 'tcp' : 'udp')).toLowerCase();
  return (scheme: scheme, host: host, port: port, transport: transport);
}

StunPacketResult _buildStunBindingRequest(
  Random random, {
  bool changeIP = false,
  bool changePort = false,
  Uint8List? fixedTransactionId,
}) {
  final txId =
      fixedTransactionId ?? Uint8List.fromList(List<int>.generate(12, (_) => random.nextInt(256)));
  final hasChangeAttr = changeIP || changePort;
  final packet = Uint8List(hasChangeAttr ? 28 : 20);

  // Message Type: 0x0001 Binding Request
  packet[0] = 0x00;
  packet[1] = 0x01;
  // Message Length (excluding 20-byte header)
  packet[2] = 0x00;
  packet[3] = hasChangeAttr ? 0x08 : 0x00;
  // Magic Cookie: 0x2112A442
  for (var i = 0; i < 4; i++) {
    packet[4 + i] = _stunMagicCookie[i];
  }
  // 12-byte Transaction ID
  for (var i = 0; i < 12; i++) {
    packet[8 + i] = txId[i];
  }

  if (hasChangeAttr) {
    // Attribute 0x0003 (CHANGE-REQUEST), length 4
    packet[20] = 0x00;
    packet[21] = 0x03;
    packet[22] = 0x00;
    packet[23] = 0x04;
    var flags = 0;
    if (changeIP) flags |= 0x04;
    if (changePort) flags |= 0x02;
    packet[27] = flags;
  }

  return StunPacketResult(packet, txId);
}

bool _matchesStunTransactionId(List<int> bytes, List<int> expectedTxId) {
  if (bytes.length < 20 || expectedTxId.length != 12) return false;
  for (var i = 0; i < 12; i++) {
    if (bytes[8 + i] != expectedTxId[i]) return false;
  }
  return true;
}

/// Decodes RFC 8489 §14.1–14.2 IPv4 (`0x01`, 8B) and IPv6 (`0x02`, 20B) STUN
/// address attributes (`XOR-MAPPED-ADDRESS`, `MAPPED-ADDRESS`, `OTHER-ADDRESS`,
/// `CHANGED-ADDRESS`).
StunMappedAddress? _decodeStunAddress(
  List<int> bytes,
  int offset,
  int attrLen, {
  required bool xor,
  required List<int> txId,
}) {
  if (attrLen < 8) return null;
  final family = bytes[offset + 1];
  final rawPort = (bytes[offset + 2] << 8) | bytes[offset + 3];
  final port = xor ? (rawPort ^ 0x2112) : rawPort;

  if (family == 0x01) {
    final raw = Uint8List(4);
    for (var i = 0; i < 4; i++) {
      raw[i] = xor ? (bytes[offset + 4 + i] ^ _stunMagicCookie[i]) : bytes[offset + 4 + i];
    }
    return StunMappedAddress(
      InternetAddress.fromRawAddress(raw, type: InternetAddressType.IPv4).address,
      port,
    );
  }
  if (family == 0x02 && attrLen >= 20) {
    final raw = Uint8List(16);
    for (var i = 0; i < 4; i++) {
      raw[i] = xor ? (bytes[offset + 4 + i] ^ _stunMagicCookie[i]) : bytes[offset + 4 + i];
    }
    for (var i = 0; i < 12; i++) {
      raw[4 + i] = xor ? (bytes[offset + 8 + i] ^ txId[i]) : bytes[offset + 8 + i];
    }
    return StunMappedAddress(
      InternetAddress.fromRawAddress(raw, type: InternetAddressType.IPv6).address,
      port,
    );
  }
  return null;
}

/// Parses STUN Binding Response (`0x0101`), verifying Magic Cookie and Transaction ID.
StunResponseParsed? _parseStunBindingResponse(List<int> bytes, List<int> expectedTxId) {
  if (bytes.length < 20) return null;
  final msgType = (bytes[0] << 8) | bytes[1];
  if (msgType != 0x0101) return null;
  for (var i = 0; i < 4; i++) {
    if (bytes[4 + i] != _stunMagicCookie[i]) return null;
  }
  if (!_matchesStunTransactionId(bytes, expectedTxId)) return null;

  final msgLen = (bytes[2] << 8) | bytes[3];
  var offset = 20;
  final end = min(bytes.length, 20 + msgLen);

  StunMappedAddress? mapped;
  StunMappedAddress? xorMapped;
  StunMappedAddress? otherAddr;

  while (offset + 4 <= end) {
    final attrType = (bytes[offset] << 8) | bytes[offset + 1];
    final attrLen = (bytes[offset + 2] << 8) | bytes[offset + 3];
    if (offset + 4 + attrLen > end || offset + 4 + attrLen > bytes.length) break;
    offset += 4;

    if (attrType == 0x0020) {
      xorMapped =
          _decodeStunAddress(bytes, offset, attrLen, xor: true, txId: expectedTxId) ?? xorMapped;
    } else if (attrType == 0x0001) {
      mapped = _decodeStunAddress(bytes, offset, attrLen, xor: false, txId: expectedTxId) ?? mapped;
    } else if (attrType == 0x802C || attrType == 0x0005) {
      otherAddr =
          _decodeStunAddress(bytes, offset, attrLen, xor: false, txId: expectedTxId) ?? otherAddr;
    }

    offset += (attrLen + 3) & ~3;
  }

  final effectiveMapped = xorMapped ?? mapped;
  if (effectiveMapped == null) return null;
  return StunResponseParsed(mappedAddress: effectiveMapped, otherAddress: otherAddr);
}
