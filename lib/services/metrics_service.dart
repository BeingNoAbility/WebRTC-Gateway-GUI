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

  const SignalMetricsSnapshot({
    required this.timestamp,
    required this.registeredNodes,
    required this.activeClients,
    required this.signalingMessagesTotal,
    required this.ratelimitRejectedTotal,
  });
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
    final values = _readCountersAndGauges(body);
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
    return MetricsSnapshot(
      timestamp: DateTime.now(),
      activeSessions: activeSessions,
      activeStreams: activeStreams,
      authSuccessTotal: authSuccess,
      authFailureTotal: authFailure,
      streamsServedTotal: streamsServed,
      muxInboundBytes: muxInbound,
    );
  }

  static SignalMetricsSnapshot? parseSignalMetrics(String body) {
    final values = _readCountersAndGauges(body);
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
    return SignalMetricsSnapshot(
      timestamp: DateTime.now(),
      registeredNodes: nodes,
      activeClients: clients,
      signalingMessagesTotal: messages,
      ratelimitRejectedTotal: rejections,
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

  static Map<String, int> _readCountersAndGauges(String body) {
    final values = <String, int>{};
    final linePattern = RegExp(r'^([a-zA-Z_][a-zA-Z_0-9]*)[ \t]+([0-9]+)$');
    for (final line in body.split('\n')) {
      final match = linePattern.firstMatch(line.trim());
      if (match == null) continue;
      final value = int.tryParse(match[2]!);
      if (value != null) values[match[1]!] = value;
    }
    return values;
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
