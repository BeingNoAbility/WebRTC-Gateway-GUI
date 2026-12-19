import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../../core/log_line_parser.dart';
import '../../models/runtime_state.dart';
import '../../state/app_state.dart';
import '../logs/live_log_dialog.dart';

class SignalLogPanel extends StatefulWidget {
  final AppState state;
  final AgentRuntimeState runtime;

  const SignalLogPanel({
    super.key,
    required this.state,
    required this.runtime,
  });

  @override
  State<SignalLogPanel> createState() => _SignalLogPanelState();
}

class _SignalLogPanelState extends State<SignalLogPanel> {
  final ScrollController _scrollCtrl = ScrollController();
  bool _autoScroll = true;
  int _lastLogVersion = -1;

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(20.0),
        child: AnimatedBuilder(
          animation: widget.state.logNotifier,
          builder: (context, _) {
            final logs = widget.runtime.recentLogs;
            if (_autoScroll && widget.runtime.logVersion != _lastLogVersion) {
              _lastLogVersion = widget.runtime.logVersion;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _autoScroll && _scrollCtrl.hasClients) {
                  _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
                }
              });
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.receipt_long_rounded,
                      color: Color(0xFF6366F1),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      i18n.pick('信令服务实时日志', 'Signal Live Logs'),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: _autoScroll
                          ? i18n.t('logs_pause_scroll')
                          : i18n.t('logs_resume_scroll'),
                      icon: Icon(
                        _autoScroll
                            ? Icons.pause_circle_outline_rounded
                            : Icons.play_circle_outline_rounded,
                        color: _autoScroll ? null : Colors.orangeAccent,
                      ),
                      onPressed: () =>
                          setState(() => _autoScroll = !_autoScroll),
                    ),
                    IconButton(
                      tooltip: i18n.pick('复制信令日志', 'Copy Signal Logs'),
                      icon: const Icon(Icons.copy_all_rounded),
                      onPressed: () {
                        unawaited(
                          Clipboard.setData(
                            ClipboardData(text: logs.join('\n')),
                          ),
                        );
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              i18n.pick('已复制信令日志到剪贴板', 'Copied to clipboard'),
                            ),
                            duration: const Duration(seconds: 1),
                          ),
                        );
                      },
                    ),
                    IconButton(
                      tooltip: i18n.pick('弹窗查看日志', 'Pop out Log Dialog'),
                      icon: const Icon(Icons.open_in_new_rounded),
                      onPressed: () {
                        LiveLogDialog.show(
                          context,
                          title: i18n.t('logs_signal_node'),
                          profileId: '__signal__',
                          isSignal: true,
                        );
                      },
                    ),
                    IconButton(
                      tooltip: i18n.pick('清空信令日志', 'Clear Signal Logs'),
                      icon: const Icon(Icons.delete_sweep_outlined),
                      onPressed: () => widget.state.clearLogs('__signal__'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  height: 220,
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: logs.isEmpty
                      ? Center(
                          child: Text(
                            i18n.pick(
                              '信令服务启动后，此处将实时流式输出调度日志...',
                              'Logs will stream here once Signal Server starts...',
                            ),
                            style: const TextStyle(
                              color: Colors.grey,
                              fontFamily: 'Consolas',
                              fontFamilyFallback: ['Courier New', 'monospace'],
                              fontSize: 12,
                            ),
                          ),
                        )
                      : RepaintBoundary(
                          child: ListView.builder(
                            controller: _scrollCtrl,
                            itemCount: logs.length,
                            itemBuilder: (ctx, idx) {
                              final line = logs[idx];
                              final level = LogLineParser.detectLevel(line);
                              final textColor = switch (level) {
                                ParsedLogLevel.error => const Color(0xFFF87171),
                                ParsedLogLevel.warn => const Color(0xFFFBBF24),
                                ParsedLogLevel.debug => const Color(0xFF60A5FA),
                                ParsedLogLevel.info || ParsedLogLevel.unknown =>
                                  (line.contains('listening') ||
                                          line.contains('registered'))
                                      ? const Color(0xFF38BDF8)
                                      : const Color(0xFFE2E8F0),
                              };
                              return InkWell(
                                borderRadius: BorderRadius.circular(6),
                                onTap: () {
                                  unawaited(
                                    Clipboard.setData(ClipboardData(text: line)),
                                  );
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        i18n.pick('已复制该行日志', 'Copied log line'),
                                      ),
                                      duration: const Duration(seconds: 1),
                                    ),
                                  );
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 1.5,
                                  ),
                                  child: Text(
                                    line,
                                    style: TextStyle(
                                      fontFamily: 'Consolas',
                                      fontFamilyFallback: const [
                                        'Cascadia Mono',
                                        'Courier New',
                                        'monospace',
                                      ],
                                      fontSize: 12,
                                      color: textColor,
                                      height: 1.35,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
