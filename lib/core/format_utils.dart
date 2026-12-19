/// Shared human-readable byte count and throughput rate formatters.
String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
  if (bytes < 1024 * 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
  return '${(bytes / (1024 * 1024 * 1024 * 1024)).toStringAsFixed(2)} TB';
}

/// Compact throughput rate formatter sized for dashboard legends and chart axes.
String formatByteRate(double bytesPerSec) {
  if (!bytesPerSec.isFinite || bytesPerSec <= 0) return '0 B/s';
  if (bytesPerSec < 1023.5) return '${bytesPerSec.round()} B/s';
  final kb = bytesPerSec / 1024.0;
  if (kb < 1023.5) {
    if (kb >= 99.95 || kb == kb.roundToDouble()) {
      return '${kb.round()} KB/s';
    }
    return '${kb.toStringAsFixed(1)} KB/s';
  }
  final mb = bytesPerSec / (1024.0 * 1024.0);
  if (mb < 1023.5) {
    if (mb >= 99.95 || mb == mb.roundToDouble()) {
      return '${mb.round()} MB/s';
    }
    return '${mb.toStringAsFixed(1)} MB/s';
  }
  final gb = bytesPerSec / (1024.0 * 1024.0 * 1024.0);
  return '${gb.toStringAsFixed(1)} GB/s';
}
