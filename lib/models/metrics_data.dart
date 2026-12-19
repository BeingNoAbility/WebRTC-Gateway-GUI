class MetricsSnapshot {
  final DateTime timestamp;
  final int activeSessions;
  final int activeStreams;
  final int authSuccessTotal;
  final int authFailureTotal;
  final int streamsServedTotal;
  final int muxInboundBytes;

  // WebRTC-Gateway v5.1+ extended counters/gauges (null on v5.0.x cores).
  final int? txBytesTotal;
  final int? rxBytesTotal;
  final int? signalingConnected;
  final int? signalingReconnectsTotal;
  final int? iceFailedTotal;
  final int? upstreamErrorsTotal;
  final String? buildVersion;

  const MetricsSnapshot({
    required this.timestamp,
    required this.activeSessions,
    required this.activeStreams,
    required this.authSuccessTotal,
    required this.authFailureTotal,
    required this.streamsServedTotal,
    required this.muxInboundBytes,
    this.txBytesTotal,
    this.rxBytesTotal,
    this.signalingConnected,
    this.signalingReconnectsTotal,
    this.iceFailedTotal,
    this.upstreamErrorsTotal,
    this.buildVersion,
  });

  bool get hasTrafficCounters => txBytesTotal != null && rxBytesTotal != null;
}
