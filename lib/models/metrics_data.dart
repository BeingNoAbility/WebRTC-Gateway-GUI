class MetricsSnapshot {
  final DateTime timestamp;
  final int activeSessions;
  final int activeStreams;
  final int authSuccessTotal;
  final int authFailureTotal;
  final int streamsServedTotal;
  final int muxInboundBytes;

  const MetricsSnapshot({
    required this.timestamp,
    required this.activeSessions,
    required this.activeStreams,
    required this.authSuccessTotal,
    required this.authFailureTotal,
    required this.streamsServedTotal,
    required this.muxInboundBytes,
  });
}
