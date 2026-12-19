import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../core/log_line_parser.dart';
import '../../state/app_state.dart';

enum _LogLevelFilter { all, error, warn }

class LogViewerView extends StatefulWidget {
  const LogViewerView({super.key});

  @override
  State<LogViewerView> createState() => _LogViewerViewState();
}

class _LogViewerViewState extends State<LogViewerView> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ScrollController _scrollCtrl = ScrollController();
  bool _autoScroll = true;
  _LogLevelFilter _levelFilter = _LogLevelFilter.all;

  int _lastCompositeSignature = -1;
  String? _lastSelectedId;
  String _lastQuery = '';
  _LogLevelFilter _lastLevelFilter = _LogLevelFilter.all;

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocusNode.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    if (!mounted || !_autoScroll || !_scrollCtrl.hasClients) return;
    try {
      _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
    } catch (_) {}
  }

  void _focusSearch() {
    _searchFocusNode.requestFocus();
    _searchCtrl.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _searchCtrl.text.length,
    );
  }

  static bool _isErrorLine(String line) =>
      LogLineParser.detectLevel(line) == ParsedLogLevel.error;

  static bool _isWarnLine(String line) =>
      LogLineParser.detectLevel(line) == ParsedLogLevel.warn;

  Future<void> _exportLogs(AppState state, String? selectedId) async {
    final i18n = AppI18n();
    final logs = _collectFilteredLogs(state, selectedId);
    if (logs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(i18n.pick('当前没有可导出的日志内容', 'No log lines to export')),
        ),
      );
      return;
    }
    final bytes = Uint8List.fromList(utf8.encode('${logs.join('\n')}\n'));
    final uri = await FilePicker.saveFile(
      dialogTitle: i18n.pick('导出日志文件', 'Export Log File'),
      fileName: 'webrtc_gateway_logs.log',
      bytes: bytes,
    );
    if (uri != null && mounted) {
      final pathText = uri.scheme == 'file' ? uri.toFilePath() : uri.toString();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            i18n.pick(
              '已导出 ${logs.length} 条日志至: $pathText',
              'Exported ${logs.length} log line(s) to: $pathText',
            ),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final i18n = AppI18n();
    final selectedId = state.selectedLogProfileId;
    final useMeta = Platform.isMacOS;

    return CallbackShortcuts(
      bindings: {
        SingleActivator(
          LogicalKeyboardKey.keyF,
          control: !useMeta,
          meta: useMeta,
        ): _focusSearch,
      },
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              child: Wrap(
                spacing: 16,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            i18n.t('nav_logs'),
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Flexible(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 260),
                            child: DropdownButton<String?>(
                              isExpanded: true,
                              value: selectedId,
                              underline: const SizedBox(),
                              items: [
                                DropdownMenuItem(
                                  value: null,
                                  child: Text(
                                    i18n.t('logs_all_nodes'),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: '__signal__',
                                  child: Text(
                                    i18n.t('logs_signal_node'),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                ...state.profiles.map(
                                  (p) => DropdownMenuItem(
                                    value: p.id,
                                    child: Text(
                                      '${p.name} (${p.nodeId})',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                              ],
                              onChanged: state.setSelectedLogProfileId,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 220,
                        child: TextField(
                          controller: _searchCtrl,
                          focusNode: _searchFocusNode,
                          decoration: InputDecoration(
                            hintText:
                                '${i18n.t('logs_filter_hint')} (${useMeta ? '⌘F' : 'Ctrl+F'})',
                            isDense: true,
                            prefixIcon: const Icon(Icons.search, size: 18),
                            suffixIcon: _searchCtrl.text.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: i18n.pick('清除搜索', 'Clear search'),
                                    icon: const Icon(Icons.close, size: 16),
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      setState(() {});
                                    },
                                  ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      IconButton(
                        tooltip: _autoScroll
                            ? i18n.t('logs_pause_scroll')
                            : i18n.t('logs_resume_scroll'),
                        icon: Icon(
                          _autoScroll
                              ? Icons.vertical_align_bottom
                              : Icons.pause,
                        ),
                        onPressed: () =>
                            setState(() => _autoScroll = !_autoScroll),
                      ),
                      IconButton(
                        tooltip: i18n.pick('导出日志 (.log)', 'Export Logs (.log)'),
                        icon: const Icon(Icons.download_rounded),
                        onPressed: () => unawaited(_exportLogs(state, selectedId)),
                      ),
                      IconButton(
                        tooltip: i18n.pick('复制当前显示日志', 'Copy Displayed Logs'),
                        icon: const Icon(Icons.copy_all_rounded),
                        onPressed: () {
                          final logs = _collectFilteredLogs(state, selectedId);
                          unawaited(
                            Clipboard.setData(
                              ClipboardData(text: logs.join('\n')),
                            ),
                          );
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                i18n.pick(
                                  '已复制 ${logs.length} 条日志到剪贴板',
                                  'Copied ${logs.length} log line(s)',
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      IconButton(
                        tooltip: i18n.pick('清空显示', 'Clear Logs'),
                        icon: const Icon(Icons.delete_sweep_outlined),
                        onPressed: () {
                          state.clearLogs(selectedId);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                i18n.pick('已清空日志输出', 'Logs cleared'),
                              ),
                              duration: const Duration(seconds: 1),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: AnimatedBuilder(
                animation: state.logNotifier,
                builder: (context, _) {
                  final rawLogs = _collectRawLogs(state, selectedId);
                  final totalCount = rawLogs.length;
                  final query = _searchCtrl.text.trim().toLowerCase();
                  final logs = _filterLogs(rawLogs, query: query);
                  final filteredCount = logs.length;
                  final signature = _computeLogSignature(state, selectedId);

                  if (signature != _lastCompositeSignature ||
                      selectedId != _lastSelectedId ||
                      query != _lastQuery ||
                      _levelFilter != _lastLevelFilter) {
                    _lastCompositeSignature = signature;
                    _lastSelectedId = selectedId;
                    _lastQuery = query;
                    _lastLevelFilter = _levelFilter;
                    if (_autoScroll) {
                      WidgetsBinding.instance.addPostFrameCallback(
                        (_) => _scrollToBottom(),
                      );
                    }
                  }

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          ChoiceChip(
                            label: Text(i18n.pick('全部', 'All')),
                            selected: _levelFilter == _LogLevelFilter.all,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) => setState(
                              () => _levelFilter = _LogLevelFilter.all,
                            ),
                          ),
                          ChoiceChip(
                            label: Text(i18n.pick('仅错误', 'Errors')),
                            selected: _levelFilter == _LogLevelFilter.error,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) => setState(
                              () => _levelFilter = _LogLevelFilter.error,
                            ),
                          ),
                          ChoiceChip(
                            label: Text(i18n.pick('仅警告', 'Warnings')),
                            selected: _levelFilter == _LogLevelFilter.warn,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) => setState(
                              () => _levelFilter = _LogLevelFilter.warn,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            filteredCount == totalCount
                                ? i18n.pick(
                                    '共 $totalCount 条',
                                    '$totalCount lines',
                                  )
                                : i18n.pick(
                                    '显示 $filteredCount / $totalCount 条',
                                    'Showing $filteredCount / $totalCount',
                                  ),
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0F172A),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: Colors.blueAccent.withValues(alpha: 0.2),
                            ),
                          ),
                          child: logs.isEmpty
                              ? Center(
                                  child: Text(
                                    i18n.t('logs_empty'),
                                    style: const TextStyle(
                                      color: Colors.grey,
                                      fontFamily: 'Consolas',
                                      fontFamilyFallback: [
                                        'Courier New',
                                        'monospace',
                                      ],
                                    ),
                                  ),
                                )
                              : RepaintBoundary(
                                  child: ListView.builder(
                                    controller: _scrollCtrl,
                                    itemCount: logs.length,
                                    itemBuilder: (context, index) {
                                      final line = logs[index];
                                      final level = LogLineParser.detectLevel(
                                        line,
                                      );
                                      final textColor = switch (level) {
                                        ParsedLogLevel.error => const Color(
                                          0xFFF87171,
                                        ),
                                        ParsedLogLevel.warn => const Color(
                                          0xFFFBBF24,
                                        ),
                                        ParsedLogLevel.debug => const Color(
                                          0xFF60A5FA,
                                        ),
                                        ParsedLogLevel.info ||
                                        ParsedLogLevel.unknown =>
                                          (line.contains('P2P') ||
                                                  line.contains('connected') ||
                                                  line.contains('registered'))
                                              ? const Color(0xFF38BDF8)
                                              : const Color(0xFFE2E8F0),
                                      };

                                      return InkWell(
                                        borderRadius: BorderRadius.circular(6),
                                        onTap: () {
                                          unawaited(
                                            Clipboard.setData(
                                              ClipboardData(text: line),
                                            ),
                                          );
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                i18n.pick(
                                                  '已复制该行日志',
                                                  'Copied log line',
                                                ),
                                              ),
                                              duration: const Duration(
                                                seconds: 1,
                                              ),
                                            ),
                                          );
                                        },
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 2.0,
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
                                              fontSize: 12.5,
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
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  int _computeLogSignature(AppState state, String? selectedId) {
    if (selectedId == null) {
      var sum = state.supervisor.globalLogVersion * 31 +
          state.supervisor.getSignalState().logVersion;
      for (final p in state.profiles) {
        sum = sum * 31 + state.getRuntimeState(p.id).logVersion;
      }
      return sum;
    } else if (selectedId == '__signal__') {
      return state.supervisor.getSignalState().logVersion;
    } else {
      return state.getRuntimeState(selectedId).logVersion;
    }
  }

  List<String> _collectRawLogs(AppState state, String? selectedId) {
    if (selectedId == null) {
      final global = state.supervisor.globalLogs;
      if (global.isNotEmpty) {
        return global.map((e) => e.formatted).toList(growable: false);
      }
      // Fallback when logs were injected directly onto AgentRuntimeState (e.g. unit tests).
      final logs = <String>[];
      for (final p in state.profiles) {
        final runtime = state.getRuntimeState(p.id);
        logs.addAll(runtime.recentLogs.map((l) => '[${p.nodeId}] $l'));
      }
      final signal = state.supervisor.getSignalState();
      logs.addAll(signal.recentLogs.map((l) => '[SIGNAL] $l'));
      return logs;
    } else if (selectedId == '__signal__') {
      return state.supervisor.getSignalState().recentLogs;
    } else {
      return state.getRuntimeState(selectedId).recentLogs;
    }
  }

  List<String> _filterLogs(List<String> rawLogs, {String? query}) {
    final normalizedQuery = query ?? _searchCtrl.text.trim().toLowerCase();
    if (_levelFilter == _LogLevelFilter.all && normalizedQuery.isEmpty) {
      return rawLogs;
    }

    Iterable<String> logs = rawLogs;
    switch (_levelFilter) {
      case _LogLevelFilter.all:
        break;
      case _LogLevelFilter.error:
        logs = logs.where(_isErrorLine);
      case _LogLevelFilter.warn:
        logs = logs.where(_isWarnLine);
    }

    if (normalizedQuery.isNotEmpty) {
      logs = logs.where((l) => l.toLowerCase().contains(normalizedQuery));
    }
    return logs.toList(growable: false);
  }

  List<String> _collectFilteredLogs(AppState state, String? selectedId) =>
      _filterLogs(_collectRawLogs(state, selectedId));
}
