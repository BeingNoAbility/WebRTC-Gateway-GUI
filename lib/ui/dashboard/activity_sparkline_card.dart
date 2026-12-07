import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../models/agent_profile.dart';
import '../../models/metrics_data.dart';
import '../../services/metrics_service.dart';
import '../../state/app_state.dart';

/// Zero-dependency realtime activity sparkline plotting recent [MetricsSnapshot]
/// history (active streams + computed streams/sec throughput rate).
class ActivitySparklineCard extends StatefulWidget {
  const ActivitySparklineCard({super.key});

  @override
  State<ActivitySparklineCard> createState() => _ActivitySparklineCardState();
}

class _ActivitySparklineCardState extends State<ActivitySparklineCard> {
  String? _selectedProfileId; // null = aggregate across all running agents

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final i18n = AppI18n();
    final colorScheme = Theme.of(context).colorScheme;
    final muted = colorScheme.onSurfaceVariant;
    final running = state.profiles.where((p) => state.isRunning(p.id)).toList();

    final effectiveSelectedId =
        running.any((p) => p.id == _selectedProfileId) ? _selectedProfileId : null;
    final targetProfiles = effectiveSelectedId == null
        ? running
        : running.where((p) => p.id == effectiveSelectedId).toList();

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: AnimatedBuilder(
          animation: state.metricsNotifier,
          builder: (context, _) {
            final series = _buildActivitySeries(targetProfiles, state.metricsService);
            final latestStreams =
                series.activeStreams.isNotEmpty ? series.activeStreams.last : 0.0;
            final peakStreams = series.activeStreams.isEmpty
                ? 0.0
                : series.activeStreams.reduce(math.max);
            final latestRate =
                series.streamsPerSec.isNotEmpty ? series.streamsPerSec.last : 0.0;
            final peakRate = series.streamsPerSec.isEmpty
                ? 0.0
                : series.streamsPerSec.reduce(math.max);

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.show_chart_rounded,
                            size: 19,
                            color: colorScheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            i18n.pick('实时流趋势曲线', 'Realtime Stream Activity'),
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      if (running.length > 1)
                        DropdownButton<String?>(
                          value: effectiveSelectedId,
                          isDense: true,
                          underline: const SizedBox.shrink(),
                          items: [
                            DropdownMenuItem<String?>(
                              value: null,
                              child: Text(
                                i18n.pick(
                                  '全部运行中节点 (${running.length})',
                                  'All Running (${running.length})',
                                ),
                                style: const TextStyle(fontSize: 12.5),
                              ),
                            ),
                            for (final p in running)
                              DropdownMenuItem<String?>(
                                value: p.id,
                                child: Text(
                                  '${p.name} (${p.nodeId})',
                                  style: const TextStyle(fontSize: 12.5),
                                ),
                              ),
                          ],
                          onChanged: (val) =>
                              setState(() => _selectedProfileId = val),
                        ),
                    ],
                  ),
                ),
                if (running.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 16,
                    runSpacing: 6,
                    children: [
                      _LegendItem(
                        color: colorScheme.primary,
                        label: i18n.pick(
                          '活跃并发流: ${latestStreams.round()}（峰值 ${peakStreams.round()}）',
                          'Active streams: ${latestStreams.round()} (peak ${peakStreams.round()})',
                        ),
                      ),
                      _LegendItem(
                        color: Colors.teal,
                        label: i18n.pick(
                          '新建流速率: ${latestRate.toStringAsFixed(1)}/s（峰值 ${peakRate.toStringAsFixed(1)}/s）',
                          'Stream rate: ${latestRate.toStringAsFixed(1)}/s (peak ${peakRate.toStringAsFixed(1)}/s)',
                        ),
                      ),
                      if (series.totalStreamsServed > 0)
                        Text(
                          i18n.pick(
                            '累计处理流: ${series.totalStreamsServed}',
                            'Total served: ${series.totalStreamsServed}',
                          ),
                          style: TextStyle(fontSize: 12, color: muted),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                Container(
                  height: running.isEmpty ? 56 : 124,
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: colorScheme.outlineVariant.withValues(alpha: 0.45),
                    ),
                  ),
                  child: series.sampleCount < 2
                      ? Center(
                          child: Text(
                            running.isEmpty
                                ? i18n.pick(
                                    '启动任意穿透节点后，将在此实时绘制近 ${MetricsService.maxHistoryLength} 次采样的并发流与请求速率趋势。',
                                    'Start any agent to chart the last ${MetricsService.maxHistoryLength} samples of active streams and request rate.',
                                  )
                                : i18n.pick(
                                    '正在采集指标样本，请稍候…',
                                    'Collecting live metrics samples…',
                                  ),
                            textAlign: TextAlign.center,
                            style: TextStyle(color: muted, fontSize: 12.5),
                          ),
                        )
                      : CustomPaint(
                          painter: _SparklinePainter(
                            activeStreams: series.activeStreams,
                            streamsPerSec: series.streamsPerSec,
                            primaryColor: colorScheme.primary,
                            secondaryColor: Colors.teal,
                            gridColor: colorScheme.outlineVariant.withValues(
                              alpha: 0.4,
                            ),
                            labelColor: muted,
                          ),
                          size: Size.infinite,
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  static _ActivitySeries _buildActivitySeries(
    List<AgentProfile> profiles,
    MetricsService metricsService,
  ) {
    if (profiles.isEmpty) {
      return const _ActivitySeries(
        activeStreams: [],
        streamsPerSec: [],
        totalStreamsServed: 0,
      );
    }

    var maxLen = 0;
    var totalServed = 0;
    final perAgentHistories = <List<MetricsSnapshot>>[];
    for (final profile in profiles) {
      final history = metricsService.getHistory(profile.id);
      if (history.isEmpty) continue;
      perAgentHistories.add(history);
      if (history.length > maxLen) maxLen = history.length;
      totalServed += history.last.streamsServedTotal;
    }

    if (maxLen == 0) {
      return _ActivitySeries(
        activeStreams: const [],
        streamsPerSec: const [],
        totalStreamsServed: totalServed,
      );
    }

    final activeStreams = List<double>.filled(maxLen, 0.0);
    final streamsPerSec = List<double>.filled(maxLen, 0.0);

    // Right-align each agent's history to the latest sample slot.
    for (final history in perAgentHistories) {
      final offset = maxLen - history.length;
      for (var i = 0; i < history.length; i++) {
        final slot = offset + i;
        activeStreams[slot] += history[i].activeStreams.toDouble();
        if (i > 0) {
          final deltaStreams =
              history[i].streamsServedTotal - history[i - 1].streamsServedTotal;
          final deltaMs = history[i]
              .timestamp
              .difference(history[i - 1].timestamp)
              .inMilliseconds;
          if (deltaStreams > 0 && deltaMs > 0) {
            streamsPerSec[slot] += deltaStreams * 1000.0 / deltaMs;
          }
        }
      }
    }

    return _ActivitySeries(
      activeStreams: activeStreams,
      streamsPerSec: streamsPerSec,
      totalStreamsServed: totalServed,
    );
  }
}

class _ActivitySeries {
  final List<double> activeStreams;
  final List<double> streamsPerSec;
  final int totalStreamsServed;

  const _ActivitySeries({
    required this.activeStreams,
    required this.streamsPerSec,
    required this.totalStreamsServed,
  });

  int get sampleCount => activeStreams.length;
}

class _LegendItem extends StatelessWidget {
  final Color color;
  final String label;

  const _LegendItem({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 3,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _SparklinePainter extends CustomPainter {
  final List<double> activeStreams;
  final List<double> streamsPerSec;
  final Color primaryColor;
  final Color secondaryColor;
  final Color gridColor;
  final Color labelColor;

  const _SparklinePainter({
    required this.activeStreams,
    required this.streamsPerSec,
    required this.primaryColor,
    required this.secondaryColor,
    required this.gridColor,
    required this.labelColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (activeStreams.length < 2 || size.width <= 0 || size.height <= 0) return;

    const rightAxisWidth = 34.0;
    final chartWidth = math.max(10.0, size.width - rightAxisWidth);
    final chartHeight = size.height;

    final maxVal = math.max(
      1.0,
      math.max(
        activeStreams.reduce(math.max),
        streamsPerSec.reduce(math.max),
      ),
    );
    // Round ceiling nicely so grid lines remain legible.
    final ceilMax = maxVal <= 4 ? 4.0 : (maxVal * 1.15).ceilToDouble();

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;

    for (var step = 0; step <= 2; step++) {
      final y = chartHeight * (step / 2.0);
      canvas.drawLine(Offset(0, y), Offset(chartWidth, y), gridPaint);
      final axisVal = ceilMax * (1.0 - step / 2.0);
      final tp = TextPainter(
        text: TextSpan(
          text: axisVal >= 10
              ? axisVal.round().toString()
              : axisVal.toStringAsFixed(axisVal == axisVal.roundToDouble() ? 0 : 1),
          style: TextStyle(fontSize: 10, color: labelColor),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: rightAxisWidth - 4);
      tp.paint(
        canvas,
        Offset(
          chartWidth + 6,
          (y - tp.height / 2).clamp(0.0, math.max(0.0, chartHeight - tp.height)),
        ),
      );
    }

    void drawSeries(
      List<double> values,
      Color color, {
      required bool fillArea,
      double strokeWidth = 2.0,
    }) {
      final n = values.length;
      final dx = chartWidth / (n - 1);
      final linePath = Path();
      for (var i = 0; i < n; i++) {
        final x = i * dx;
        final normalized = (values[i] / ceilMax).clamp(0.0, 1.0);
        final y = chartHeight - normalized * (chartHeight - 4) - 2;
        if (i == 0) {
          linePath.moveTo(x, y);
        } else {
          linePath.lineTo(x, y);
        }
      }

      if (fillArea) {
        final fillPath = Path.from(linePath)
          ..lineTo(chartWidth, chartHeight)
          ..lineTo(0, chartHeight)
          ..close();
        final fillPaint = Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              color.withValues(alpha: 0.22),
              color.withValues(alpha: 0.02),
            ],
          ).createShader(Rect.fromLTWH(0, 0, chartWidth, chartHeight));
        canvas.drawPath(fillPath, fillPaint);
      }

      final linePaint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(linePath, linePaint);
    }

    drawSeries(streamsPerSec, secondaryColor, fillArea: false, strokeWidth: 1.7);
    drawSeries(activeStreams, primaryColor, fillArea: true, strokeWidth: 2.2);
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) =>
      oldDelegate.activeStreams != activeStreams ||
      oldDelegate.streamsPerSec != streamsPerSec ||
      oldDelegate.primaryColor != primaryColor ||
      oldDelegate.secondaryColor != secondaryColor;
}
