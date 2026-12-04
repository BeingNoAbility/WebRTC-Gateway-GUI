import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../models/metrics_data.dart';
import '../../state/app_state.dart';
import 'stream_inspector_view.dart';

class DashboardView extends StatelessWidget {
  const DashboardView({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final i18n = AppI18n();
    final running = state.profiles.where((p) => state.isRunning(p.id)).toList();
    final public = running
        .where((p) {
          final active = state.supervisor.activeAgentProfile(p.id) ?? p;
          return active.allowPublic;
        })
        .map((p) => p.name)
        .join(', ');
    final signalRunning = state.isSignalRunning();
    final signal = state.supervisor.activeSignalConfig ?? state.signalConfig;
    const missing = '—';

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(
          i18n.t('dashboard_title'),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        if (public.isNotEmpty || (signalRunning && signal.allowAnonymousAgents))
          Card(
            color: Theme.of(context).colorScheme.tertiaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (public.isNotEmpty)
                    Text(
                      i18n.pick('允许公开访问的节点：$public', 'Public nodes: $public'),
                    ),
                  if (signalRunning && signal.allowAnonymousAgents)
                    Text(
                      i18n.pick(
                        '本地信令允许无密钥的 Agent 注册。',
                        'Local signaling allows agents to register without a secret.',
                      ),
                    ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 16),
        _SectionHeader(
          title: i18n.t('dashboard_agent_section'),
          action: i18n.t('dashboard_manage_nodes'),
          onPressed: () => state.setTabIndex(1),
        ),
        AnimatedBuilder(
          animation: state.metricsNotifier,
          builder: (context, _) {
            final samples = [
              for (final profile in running)
                state.metricsService.getLatest(profile.id),
            ].whereType<MetricsSnapshot>().toList();
            final hasAllSamples =
                samples.isNotEmpty && samples.length == running.length;
            final sessions = samples.fold(
              0,
              (sum, sample) => sum + sample.activeSessions,
            );
            final streams = samples.fold(
              0,
              (sum, sample) => sum + sample.activeStreams,
            );
            final registered = running
                .where(
                  (profile) =>
                      state.metricsService.getSignalingRegistered(profile.id) ==
                      true,
                )
                .length;
            return _MetricCards(
              cards: [
                _MetricCard(
                  label: i18n.pick('运行中的 Agent 进程', 'Running agent processes'),
                  value: '${running.length} / ${state.profiles.length}',
                  icon: Icons.devices_rounded,
                ),
                _MetricCard(
                  label: i18n.pick('已确认注册', 'Confirmed registrations'),
                  value: '$registered / ${running.length}',
                  icon: Icons.hub_outlined,
                ),
                _MetricCard(
                  label: i18n.pick('活跃访客会话', 'Active visitor sessions'),
                  value: hasAllSamples ? '$sessions' : missing,
                  icon: Icons.people_outline_rounded,
                ),
                _MetricCard(
                  label: i18n.t('dashboard_active_streams'),
                  value: hasAllSamples ? '$streams' : missing,
                  icon: Icons.alt_route_rounded,
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        const StreamInspectorView(),
        const SizedBox(height: 24),
        _SectionHeader(
          title: i18n.t('dashboard_signal_section'),
          action: i18n.t('dashboard_signal_workspace'),
          onPressed: () => state.setTabIndex(2),
        ),
        AnimatedBuilder(
          animation: state.metricsNotifier,
          builder: (context, _) {
            final sample = signalRunning
                ? state.metricsService.latestSignalMetrics
                : null;
            return _MetricCards(
              cards: [
                _MetricCard(
                  label: i18n.pick('已注册 Agent', 'Registered agents'),
                  value: sample?.registeredNodes.toString() ?? missing,
                  icon: Icons.hub_rounded,
                ),
                _MetricCard(
                  label: i18n.pick('已连接访客', 'Connected visitors'),
                  value: sample?.activeClients.toString() ?? missing,
                  icon: Icons.people_outline_rounded,
                ),
                _MetricCard(
                  label: i18n.pick('累计信令消息', 'Signaling messages'),
                  value: sample?.signalingMessagesTotal.toString() ?? missing,
                  icon: Icons.swap_horiz_rounded,
                ),
                _MetricCard(
                  label: i18n.pick('累计限流拒绝', 'Rate-limited requests'),
                  value: sample?.ratelimitRejectedTotal.toString() ?? missing,
                  icon: Icons.speed_rounded,
                ),
              ],
            );
          },
        ),
        if (signal.metricsAddr.trim().isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              i18n.pick(
                '在信令设置中指定指标监听地址即可查看信令指标。',
                'Set a metrics listen address in signaling settings to see these metrics.',
              ),
            ),
          ),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          child: SwitchListTile(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 4,
            ),
            title: Text(i18n.pick('本地信令进程', 'Local signaling process')),
            subtitle: Text(state.signalState.lastError ?? signal.addr),
            value: signalRunning,
            onChanged: (value) {
              if (value) {
                unawaited(state.startSignalServer());
              } else {
                unawaited(state.stopSignalServer());
              }
            },
          ),
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final String action;
  final VoidCallback onPressed;

  const _SectionHeader({
    required this.title,
    required this.action,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(title, style: Theme.of(context).textTheme.titleLarge),
      ),
      TextButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.arrow_forward_rounded),
        label: Text(action),
      ),
    ],
  );
}

class _MetricCards extends StatelessWidget {
  final List<Widget> cards;

  const _MetricCards({required this.cards});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 8.0;
      final columns = constraints.maxWidth >= 760
          ? 4
          : constraints.maxWidth >= 320
          ? 2
          : 1;
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final card in cards) SizedBox(width: width, child: card),
        ],
      );
    },
  );
}

class _MetricCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;

  const _MetricCard({
    required this.label,
    required this.value,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          Icon(icon, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(value, style: Theme.of(context).textTheme.titleMedium),
                Text(label, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
