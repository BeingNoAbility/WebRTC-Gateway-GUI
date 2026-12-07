import 'dart:collection';

enum ProcessStatus { stopped, starting, running, stopping, error }

class GlobalLogEntry {
  final DateTime timestamp;
  final String sourceId;
  final String sourceTag;
  final String line;

  const GlobalLogEntry({
    required this.timestamp,
    required this.sourceId,
    required this.sourceTag,
    required this.line,
  });

  String get formatted => '[$sourceTag] $line';
}

class AgentRuntimeState {
  final String profileId;
  ProcessStatus status;
  int? pid;
  int? metricsPort;
  DateTime? startTime;
  String? lastError;
  String? pinnedPortalUrl;
  String? lastKnownPkHash;
  int generation;
  int logVersion;
  final ListQueue<String> _recentLogs;
  List<String>? _cachedLogs;
  int _cachedLogVersion = -1;
  static const int maxLogs = 500;

  AgentRuntimeState({
    required this.profileId,
    this.status = ProcessStatus.stopped,
    this.pid,
    this.metricsPort,
    this.startTime,
    this.lastError,
    this.pinnedPortalUrl,
    this.lastKnownPkHash,
    this.generation = 0,
    this.logVersion = 0,
    List<String>? logs,
  }) : _recentLogs = ListQueue<String>.from(logs ?? const []);

  List<String> get recentLogs {
    if (_cachedLogs != null && _cachedLogVersion == logVersion) {
      return _cachedLogs!;
    }
    _cachedLogVersion = logVersion;
    return _cachedLogs = List<String>.unmodifiable(_recentLogs);
  }

  void addLog(String line) {
    if (_recentLogs.length >= maxLogs) {
      _recentLogs.removeFirst();
    }
    _recentLogs.addLast(line);
    logVersion++;
  }

  void clearLogs() {
    _recentLogs.clear();
    logVersion++;
  }

  Duration? get uptime =>
      startTime != null ? DateTime.now().difference(startTime!) : null;
}
