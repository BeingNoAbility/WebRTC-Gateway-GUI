import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../models/metrics_data.dart';
import '../../state/app_state.dart';
import 'stream_inspector_view.dart';

class DashboardView extends StatelessWidget {
  const DashboardView({super.key});

  String _generateClusterSecret([int length = 24]) {
    const chars =
        'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789';
    final rand = Random.secure();
    return List<String>.generate(
      length,
      (_) => chars[rand.nextInt(chars.length)],
    ).join();
  }

  void _quickInitLocalSetup(BuildContext context, AppState state) {
    final i18n = AppI18n();
    final secret = state.signalConfig.signalSecret.trim().isNotEmpty
        ? state.signalConfig.signalSecret.trim()
        : _generateClusterSecret();
    if (state.signalConfig.signalSecret.trim().isEmpty) {
      state.signalConfig.signalSecret = secret;
      state.syncSignalConfig();
    }
    var syncedNodes = 0;
    for (final profile in state.profiles) {
      if (profile.signalSecret.trim().isEmpty) {
        state.updateProfile(profile.copyWith(signalSecret: secret));
        syncedNodes++;
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          i18n.pick(
            '已生成本地集群密钥并同步至 $syncedNodes 个节点，可直接启动本地信令与穿透节点。',
            'Cluster secret initialized and synced to $syncedNodes node(s). Ready to start.',
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final i18n = AppI18n();
    final colorScheme = Theme.of(context).colorScheme;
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
    final showQuickStart = running.isEmpty && !signalRunning;

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(
          i18n.t('dashboard_title'),
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        if (public.isNotEmpty ||
            (signalRunning && signal.allowAnonymousAgents)) ...[
          const SizedBox(height: 12),
          Card(
            color: colorScheme.tertiaryContainer,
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
        ],
        if (showQuickStart) ...[
          const SizedBox(height: 14),
          _QuickStartCard(
            needsSecret: state.signalConfig.signalSecret.trim().isEmpty,
            onQuickInit: () => _quickInitLocalSetup(context, state),
            onOpenAgents: () => state.setTabIndex(1),
            onOpenSignal: () => state.setTabIndex(2),
          ),
        ],
        const SizedBox(height: 16),
        _SectionHeader(
          title: i18n.t('dashboard_agent_section'),
          action: i18n.t('dashboard_manage_nodes'),
          onPressed: () => state.setTabIndex(1),
        ),
        const SizedBox(height: 8),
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
                  label: i18n.pick('运行中的 Agent 进程', 'Running agents'),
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
        const SizedBox(height: 8),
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
              style: TextStyle(color: colorScheme.onSurfaceVariant, fontSize: 12.5),
            ),
          ),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: SwitchListTile(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 18,
              vertical: 6,
            ),
            title: Text(
              i18n.pick('本地信令进程', 'Local signaling process'),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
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

class _QuickStartCard extends StatelessWidget {
  final bool needsSecret;
  final VoidCallback onQuickInit;
  final VoidCallback onOpenAgents;
  final VoidCallback onOpenSignal;

  const _QuickStartCard({
    required this.needsSecret,
    required this.onQuickInit,
    required this.onOpenAgents,
    required this.onOpenSignal,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final colorScheme = Theme.of(context).colorScheme;
    final muted = colorScheme.onSurfaceVariant;

    return Card(
      margin: EdgeInsets.zero,
      color: colorScheme.primaryContainer.withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: colorScheme.primary.withValues(alpha: 0.25),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.rocket_launch_rounded,
                  size: 18,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  i18n.pick('3 步快速开始穿透', 'Quick Start in 3 Steps'),
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              i18n.pick(
                '1. 准备信令服务（启用下方本地信令或填写公网信令地址）  ·  2. 配置本地服务或静态目录  ·  3. 启动节点并复制分享链接',
                '1. Start local signaling or set a remote signal URL  ·  2. Configure a target service or folder  ·  3. Start your agent and share the link',
              ),
              style: TextStyle(color: muted, fontSize: 13, height: 1.45),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                if (needsSecret)
                  FilledButton.icon(
                    onPressed: onQuickInit,
                    icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
                    label: Text(
                      i18n.pick('一键初始化本地密钥', 'Init Local Cluster Secret'),
                    ),
                  ),
                FilledButton.tonalIcon(
                  onPressed: onOpenAgents,
                  icon: const Icon(Icons.hub_outlined, size: 16),
                  label: Text(i18n.pick('配置穿透节点', 'Configure Agents')),
                ),
                OutlinedButton.icon(
                  onPressed: onOpenSignal,
                  icon: const Icon(Icons.dns_outlined, size: 16),
                  label: Text(i18n.pick('信令服务设置', 'Signal Settings')),
                ),
              ],
            ),
          ],
        ),
      ),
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
        child: Text(
          title,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      TextButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.arrow_forward_rounded, size: 16),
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
      const gap = 12.0;
      final columns = constraints.maxWidth >= 760
          ? 4
          : constraints.maxWidth >= 360
          ? 2
          : 1;
      final rows = <Widget>[];
      for (var i = 0; i < cards.length; i += columns) {
        final slice = cards.sublist(i, (i + columns).clamp(0, cards.length));
        if (rows.isNotEmpty) rows.add(const SizedBox(height: gap));
        rows.add(
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var j = 0; j < columns; j++) ...[
                  if (j > 0) const SizedBox(width: gap),
                  Expanded(
                    child: j < slice.length
                        ? slice[j]
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
        );
      }
      return Column(children: rows);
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
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: colorScheme.primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 20, color: colorScheme.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
