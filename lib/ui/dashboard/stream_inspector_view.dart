import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../models/agent_profile.dart';
import '../../state/app_state.dart';

class StreamInspectorView extends StatelessWidget {
  const StreamInspectorView({super.key});

  Future<void> _restart(
    BuildContext context,
    AppState state,
    AgentProfile profile,
  ) async {
    final i18n = AppI18n();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(i18n.pick('重启 Agent 进程？', 'Restart the agent process?')),
        content: Text(
          i18n.pick(
            '当前正在访问 ${profile.name} 的访客将断开。',
            'Visitors connected to ${profile.name} will be disconnected.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(i18n.t('common_cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(i18n.t('stream_reset_btn')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await state.stopAgent(profile.id);
    final started = await state.startAgent(profile);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          started
              ? i18n.pick('Agent 进程已启动。', 'Agent process started.')
              : i18n.pick(
                  'Agent 启动失败，请查看日志。',
                  'Agent failed to start. Check the logs.',
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final i18n = AppI18n();
    final running = state.profiles.where((p) => state.isRunning(p.id)).toList();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: AnimatedBuilder(
          animation: state.metricsNotifier,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                i18n.t('stream_inspector_title'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (running.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(i18n.t('stream_no_active')),
                ),
              for (final profile in running) ...[
                const Divider(),
                _AgentTelemetry(
                  profile:
                      state.supervisor.activeAgentProfile(profile.id) ??
                      profile,
                  onRestart: () => unawaited(_restart(context, state, profile)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _AgentTelemetry extends StatelessWidget {
  final AgentProfile profile;
  final VoidCallback onRestart;

  const _AgentTelemetry({required this.profile, required this.onRestart});

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final i18n = AppI18n();
    final registered = state.metricsService.getSignalingRegistered(profile.id);
    final sample = state.metricsService.getLatest(profile.id);
    final registration = switch (registered) {
      true => i18n.pick('已注册信令', 'Registered with signaling'),
      false => i18n.pick('正在连接信令', 'Connecting to signaling'),
      null => i18n.pick('信令状态未知', 'Signaling status unavailable'),
    };
    final target = switch (profile.mode) {
      TunnelMode.target => profile.target,
      TunnelMode.dir => profile.dirPath,
      TunnelMode.file => profile.filePath,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '${profile.name} (${profile.nodeId})',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text(registration),
            OutlinedButton.icon(
              onPressed: onRestart,
              icon: const Icon(Icons.restart_alt_rounded, size: 16),
              label: Text(i18n.t('stream_reset_btn')),
            ),
          ],
        ),
        Text(target, overflow: TextOverflow.ellipsis),
        if (sample == null)
          Text(i18n.pick('暂无指标数据', 'Metrics unavailable'))
        else
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              Text(
                i18n.pick(
                  '活跃会话 ${sample.activeSessions}',
                  'Active sessions ${sample.activeSessions}',
                ),
              ),
              Text(
                i18n.pick(
                  '活跃流 ${sample.activeStreams}',
                  'Active streams ${sample.activeStreams}',
                ),
              ),
              Text(
                i18n.pick(
                  '累计处理流 ${sample.streamsServedTotal}',
                  'Streams served ${sample.streamsServedTotal}',
                ),
              ),
              Text(
                i18n.pick(
                  '鉴权成功 ${sample.authSuccessTotal} · 失败 ${sample.authFailureTotal}',
                  'Auth success ${sample.authSuccessTotal} · failure ${sample.authFailureTotal}',
                ),
              ),
              Text(
                i18n.pick(
                  'Mux 入站缓冲 ${sample.muxInboundBytes} B',
                  'Mux inbound buffer ${sample.muxInboundBytes} B',
                ),
              ),
            ],
          ),
      ],
    );
  }
}
