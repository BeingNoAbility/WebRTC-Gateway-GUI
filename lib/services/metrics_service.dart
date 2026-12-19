import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../models/metrics_data.dart';
import '../models/signal_profile.dart';

class SignalMetricsSnapshot {
  final DateTime timestamp;
  final int registeredNodes;
  final int activeClients;
  final int signalingMessagesTotal;
  final int ratelimitRejectedTotal;
  final Map<String, int> agentRejectionsByCode;
  final String? buildVersion;

  SignalMetricsSnapshot({
    required this.timestamp,
    required this.registeredNodes,
    required this.activeClients,
    required this.signalingMessagesTotal,
    required this.ratelimitRejectedTotal,
    Map<String, int> agentRejectionsByCode = const {},
    this.buildVersion,
  }) : agentRejectionsByCode = Map.unmodifiable(agentRejectionsByCode);

  int get totalAgentRejections =>
      agentRejectionsByCode.values.fold(0, (a, b) => a + b);
}

class _PromSample {
  final String name;
  final Map<String, String> labels;
  final int value;

  const _PromSample(this.name, this.labels, this.value);
}

class MetricsService {
  final Map<String, List<MetricsSnapshot>> _history = {};
  final Map<String, int> _agentPorts = {};
  final Map<String, ({DateTime timestamp, bool registered})> _agentHealth = {};
  final http.Client _httpClient;
  SignalMetricsSnapshot? _latestSignalMetrics;
  int _signalGeneration = 0;

  static const int maxHistoryLength = 40;
  static const _maxSampleAge = Duration(seconds: 3);
  static const _requestTimeout = Duration(milliseconds: 1500);

  MetricsService({http.Client? httpClient})
    : _httpClient =
          httpClient ?? IOClient(HttpClient()..findProxy = (_) => 'DIRECT');

  List<MetricsSnapshot> getHistory(String profileId) =>
      List.unmodifiable(_history[profileId] ?? const []);

  MetricsSnapshot? getLatest(String profileId) {
    final history = _history[profileId];
    if (history == null || history.isEmpty) return null;
    final last = history.last;
    return _isFresh(last.timestamp) ? last : null;
  }

  bool? getSignalingRegistered(String profileId) {
    final health = _agentHealth[profileId];
    return health != null && _isFresh(health.timestamp)
        ? health.registered
        : null;
  }

  SignalMetricsSnapshot? get latestSignalMetrics {
    final snapshot = _latestSignalMetrics;
    return snapshot != null && _isFresh(snapshot.timestamp) ? snapshot : null;
  }

  static bool _isFresh(DateTime timestamp) =>
      DateTime.now().difference(timestamp) <= _maxSampleAge;

  static MetricsSnapshot? parseAgentMetrics(String body) {
    final parsed = _parsePrometheusText(body);
    final values = parsed.unlabeled;
    final activeSessions = values['webrtc_agent_active_sessions'];
    final activeStreams = values['webrtc_agent_active_streams'];
    final authSuccess = values['webrtc_agent_auth_success_total'];
    final authFailure = values['webrtc_agent_auth_failure_total'];
    final streamsServed = values['webrtc_agent_streams_served_total'];
    final muxInbound = values['webrtc_agent_mux_inbound_bytes'];
    if (activeSessions == null ||
        activeStreams == null ||
        authSuccess == null ||
        authFailure == null ||
        streamsServed == null ||
        muxInbound == null) {
      return null;
    }

    String? buildVersion;
    for (final sample in parsed.labeled) {
      if (sample.name == 'webrtc_agent_build_info') {
        final v = sample.labels['version'];
        if (v != null && v.isNotEmpty) {
          buildVersion = v;
        }
      }
    }

    return MetricsSnapshot(
      timestamp: DateTime.now(),
      activeSessions: activeSessions,
      activeStreams: activeStreams,
      authSuccessTotal: authSuccess,
      authFailureTotal: authFailure,
      streamsServedTotal: streamsServed,
      muxInboundBytes: muxInbound,
      txBytesTotal: values['webrtc_agent_tx_bytes_total'],
      rxBytesTotal: values['webrtc_agent_rx_bytes_total'],
      signalingConnected: values['webrtc_agent_signaling_connected'],
      signalingReconnectsTotal: values['webrtc_agent_signaling_reconnects_total'],
      iceFailedTotal: values['webrtc_agent_ice_failed_total'],
      upstreamErrorsTotal: values['webrtc_agent_upstream_errors_total'],
      buildVersion: buildVersion,
    );
  }

  static SignalMetricsSnapshot? parseSignalMetrics(String body) {
    final parsed = _parsePrometheusText(body);
    final values = parsed.unlabeled;
    final nodes = values['webrtc_gateway_registered_nodes'];
    final clients = values['webrtc_gateway_active_clients'];
    final messages = values['webrtc_gateway_signaling_messages_total'];
    final rejections = values['webrtc_gateway_ratelimit_rejected_total'];
    if (nodes == null ||
        clients == null ||
        messages == null ||
        rejections == null) {
      return null;
    }

    final agentRejections = <String, int>{};
    String? buildVersion;
    for (final sample in parsed.labeled) {
      if (sample.name == 'webrtc_gateway_agent_rejections_total') {
        final code = sample.labels['code'];
        if (code != null && code.isNotEmpty) {
          agentRejections[code] = sample.value;
        }
      } else if (sample.name == 'webrtc_gateway_build_info') {
        final v = sample.labels['version'];
        if (v != null && v.isNotEmpty) {
          buildVersion = v;
        }
      }
    }

    return SignalMetricsSnapshot(
      timestamp: DateTime.now(),
      registeredNodes: nodes,
      activeClients: clients,
      signalingMessagesTotal: messages,
      ratelimitRejectedTotal: rejections,
      agentRejectionsByCode: agentRejections,
      buildVersion: buildVersion,
    );
  }

  Future<MetricsSnapshot?> pollMetrics(
    String profileId,
    int port, {
    String? expectedNodeId,
  }) async {
    if (_agentPorts[profileId] != port) {
      clearProfile(profileId);
      _agentPorts[profileId] = port;
    }
    final history = _history.putIfAbsent(profileId, () => []);
    final host = '127.0.0.1:$port';
    final healthFuture = expectedNodeId == null
        ? null
        : _readAgentHealth(Uri.http(host, '/healthz'), expectedNodeId);
    try {
      final response = await _fetch(Uri.http(host, '/metrics'));
      if (response.statusCode != HttpStatus.ok ||
          !identical(_history[profileId], history)) {
        return null;
      }
      final snapshot = parseAgentMetrics(response.body);
      if (snapshot == null) return null;
      if (history.length >= maxHistoryLength) history.removeAt(0);
      history.add(snapshot);
      return snapshot;
    } catch (_) {
      return null;
    } finally {
      final health = await healthFuture;
      if (health != null && identical(_history[profileId], history)) {
        _agentHealth[profileId] = health;
      }
    }
  }

  Future<SignalMetricsSnapshot?> pollSignalMetrics(
    SignalServerConfig config, {
    Uri? metricsUri,
  }) async {
    final generation = _signalGeneration;
    try {
      final metricsAddr = config.metricsAddr.trim();
      if (metricsAddr.isEmpty && metricsUri == null) return null;
      final url =
          metricsUri ??
          Uri.http(
            SignalServerConfig.normalizeLoopbackHostPort(metricsAddr),
            '/metrics',
          );
      final response = await _fetch(url);
      if (response.statusCode != HttpStatus.ok ||
          generation != _signalGeneration) {
        return null;
      }
      final snapshot = parseSignalMetrics(response.body);
      if (snapshot != null) _latestSignalMetrics = snapshot;
      return snapshot;
    } catch (_) {
      return null;
    }
  }

  Future<({DateTime timestamp, bool registered})?> _readAgentHealth(
    Uri url,
    String expectedNodeId,
  ) async {
    try {
      final response = await _fetch(url);
      if (response.statusCode != HttpStatus.ok &&
          response.statusCode != HttpStatus.serviceUnavailable) {
        return null;
      }
      final body = jsonDecode(response.body);
      final registered = response.statusCode == HttpStatus.ok;
      if (body is! Map<String, dynamic> ||
          body['node'] != expectedNodeId.trim().toLowerCase() ||
          body['status'] != (registered ? 'ok' : 'connecting')) {
        return null;
      }
      return (timestamp: DateTime.now(), registered: registered);
    } catch (_) {
      return null;
    }
  }

  Future<http.Response> _fetch(Uri url) {
    final request = http.Request('GET', url)..followRedirects = false;
    return _httpClient
        .send(request)
        .then(http.Response.fromStream)
        .timeout(_requestTimeout);
  }

  static ({Map<String, int> unlabeled, List<_PromSample> labeled})
  _parsePrometheusText(String body) {
    final unlabeled = <String, int>{};
    final labeled = <_PromSample>[];

    for (final rawLine in body.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final sample = _parsePrometheusLine(line);
      if (sample == null) continue;
      if (sample.labels.isEmpty) {
        unlabeled[sample.name] = sample.value;
      } else {
        labeled.add(sample);
      }
    }
    return (unlabeled: unlabeled, labeled: labeled);
  }

  static _PromSample? _parsePrometheusLine(String line) {
    final len = line.length;
    var i = 0;

    bool isNameStart(int c) =>
        (c >= 0x41 && c <= 0x5A) ||
        (c >= 0x61 && c <= 0x7A) ||
        c == 0x5F ||
        c == 0x3A;
    bool isNameChar(int c) => isNameStart(c) || (c >= 0x30 && c <= 0x39);
    bool isWs(int c) => c == 0x20 || c == 0x09;

    if (i >= len || !isNameStart(line.codeUnitAt(i))) return null;
    while (i < len && isNameChar(line.codeUnitAt(i))) {
      i++;
    }
    final name = line.substring(0, i);

    final labels = <String, String>{};
    if (i < len && line.codeUnitAt(i) == 0x7B /* { */) {
      i++; // skip '{'
      while (i < len) {
        while (i < len && (isWs(line.codeUnitAt(i)) || line.codeUnitAt(i) == 0x2C)) {
          i++;
        }
        if (i < len && line.codeUnitAt(i) == 0x7D /* } */) {
          i++; // skip '}'
          break;
        }
        final keyStart = i;
        while (i < len && isNameChar(line.codeUnitAt(i))) {
          i++;
        }
        if (i == keyStart || i >= len) return null;
        final key = line.substring(keyStart, i);
        while (i < len && isWs(line.codeUnitAt(i))) {
          i++;
        }
        if (i >= len || line.codeUnitAt(i) != 0x3D /* = */) return null;
        i++; // skip '='
        while (i < len && isWs(line.codeUnitAt(i))) {
          i++;
        }
        if (i >= len || line.codeUnitAt(i) != 0x22 /* " */) return null;
        i++; // skip opening '"'

        // Single-pass Prometheus label value unescaper (\\, \", \n).
        final valBuf = StringBuffer();
        var closed = false;
        while (i < len) {
          final ch = line.codeUnitAt(i);
          if (ch == 0x5C /* \ */) {
            if (i + 1 >= len) return null;
            final next = line.codeUnitAt(i + 1);
            switch (next) {
              case 0x5C: // \\
                valBuf.write(r'\');
              case 0x22: // \"
                valBuf.write('"');
              case 0x6E: // \n
                valBuf.write('\n');
              default:
                valBuf
                  ..write(r'\')
                  ..writeCharCode(next);
            }
            i += 2;
            continue;
          }
          if (ch == 0x22 /* " */) {
            i++; // skip closing '"'
            closed = true;
            break;
          }
          valBuf.writeCharCode(ch);
          i++;
        }
        if (!closed) return null;
        labels[key] = valBuf.toString();
      }
    }

    if (i >= len || !isWs(line.codeUnitAt(i))) return null;
    while (i < len && isWs(line.codeUnitAt(i))) {
      i++;
    }
    if (i >= len) return null;

    final valStart = i;
    while (i < len && !isWs(line.codeUnitAt(i))) {
      i++;
    }
    final rawVal = line.substring(valStart, i);
    final parsedValue = _parseMetricInt(rawVal);
    if (parsedValue == null) return null;
    return _PromSample(name, labels, parsedValue);
  }

  static int? _parseMetricInt(String raw) {
    final direct = int.tryParse(raw);
    if (direct != null && direct >= 0) return direct;
    final asDouble = double.tryParse(raw);
    if (asDouble != null && asDouble.isFinite && asDouble >= 0) {
      return asDouble.round();
    }
    return null;
  }

  void clearProfile(String profileId) {
    _agentPorts.remove(profileId);
    _history.remove(profileId);
    _agentHealth.remove(profileId);
  }

  void clearSignal() {
    _signalGeneration++;
    _latestSignalMetrics = null;
  }

  void dispose() => _httpClient.close();
}
