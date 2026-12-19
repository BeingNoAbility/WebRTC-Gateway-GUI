import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../core/secret_utils.dart';
import '../../models/metrics_data.dart';
import '../../models/runtime_state.dart';
import '../../services/desktop_service.dart';
import '../../state/app_state.dart';
import 'activity_sparkline_card.dart';
import 'stream_inspector_view.dart';

class DashboardView extends StatelessWidget {
  const DashboardView({super.key});

  static const _configGeneratorUrl =
      'https://beingnoability.github.io/WebRTC-Gateway/guide/config-generator';

  void _quickInitLocalTest(BuildContext context, AppState state) {
    final i18n = AppI18n();
    final secret = state.signalConfig.signalSecret.trim().isNotEmpty
        ? state.signalConfig.signalSecret.trim()
        : generateSecureSecret();
    if (state.signalConfig.signalSecret.trim().isEmpty) {
      state.signalConfig.signalSecret = secret;
      state.syncSignalConfig(bumpRevision: true);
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
            '已生成本机回环测试密钥并同步至 $syncedNodes 个节点（仅限本机体验，公网访问请使用公网信令服务器）。',
            'Local loopback test secret initialized and synced to $syncedNodes node(s) (local testing only; public access requires a public signaling server).',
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
    final signalStatus = state.signalState.status;
    final signal = state.supervisor.activeSignalConfig ?? state.signalConfig;
    const missing = '—';
    final showQuickStart = !state.onboardingCompleted && running.isEmpty && !signalRunning;
    final showExpandedSignal =
        signalRunning ||
        signalStatus == ProcessStatus.starting ||
        signalStatus == ProcessStatus.error ||
        signal.autoStart;

    final localSignalSwitch = SwitchListTile(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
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
    );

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
            needsLocalSecret: state.signalConfig.signalSecret.trim().isEmpty,
            onOpenAgents: () => state.setTabIndex(1),
            onOpenConfigGenerator: () =>
                unawaited(DesktopService.openExternalUrl(_configGeneratorUrl)),
            onLocalLoopbackInit: () => _quickInitLocalTest(context, state),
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
        const ActivitySparklineCard(),
        const SizedBox(height: 16),
        const StreamInspectorView(),
        const SizedBox(height: 24),
        if (showExpandedSignal) ...[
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
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _MetricCards(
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
                        value:
                            sample?.signalingMessagesTotal.toString() ??
                            missing,
                        icon: Icons.swap_horiz_rounded,
                      ),
                      _MetricCard(
                        label: i18n.pick('累计限流拒绝', 'Rate-limited requests'),
                        value:
                            sample?.ratelimitRejectedTotal.toString() ??
                            missing,
                        icon: Icons.speed_rounded,
                      ),
                    ],
                  ),
                  if (sample != null && sample.totalAgentRejections > 0) ...[
                    const SizedBox(height: 10),
                    _AgentRejectionsBar(
                      rejections: sample.agentRejectionsByCode,
                    ),
                  ],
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
                style: TextStyle(
                  color: colorScheme.onSurfaceVariant,
                  fontSize: 12.5,
                ),
              ),
            ),
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: localSignalSwitch,
          ),
        ] else
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                initiallyExpanded: false,
                tilePadding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 4,
                ),
                leading: const Icon(
                  Icons.dns_outlined,
                  size: 20,
                  color: Color(0xFF6366F1),
                ),
                title: Text(
                  i18n.pick(
                    '本地信令服务（未启用）',
                    'Local Signaling Server (Inactive)',
                  ),
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                subtitle: Text(
                  i18n.pick(
                    '仅供拥有公网服务器/域名的自建用户或本机回环体验使用；普通 Agent 用户无需开启',
                    'Only for self-hosting on a public server/domain or local loopback testing; regular Agent users can leave this off',
                  ),
                  style: TextStyle(
                    color: colorScheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
                children: [
                  const Divider(height: 1),
                  localSignalSwitch,
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton.icon(
                        onPressed: () => state.setTabIndex(2),
                        icon: const Icon(Icons.arrow_forward_rounded, size: 15),
                        label: Text(i18n.t('dashboard_signal_workspace')),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _QuickStartCard extends StatelessWidget {
  final bool needsLocalSecret;
  final VoidCallback onOpenAgents;
  final VoidCallback onOpenConfigGenerator;
  final VoidCallback onLocalLoopbackInit;
  final VoidCallback onOpenSignal;

  const _QuickStartCard({
    required this.needsLocalSecret,
    required this.onOpenAgents,
    required this.onOpenConfigGenerator,
    required this.onLocalLoopbackInit,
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
                Flexible(
                  child: Text(
                    i18n.pick(
                      '开始分享本机服务或文件（Agent 模式）',
                      'Start Sharing a Local Service or Folder (Agent Mode)',
                    ),
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              i18n.pick(
                'WebRTC Gateway 的信令端（signal）与内网端（agent）通常分别部署：公网访问需填写一个公网可达的信令地址（使用他人提供的信令，或在有公网 IP/域名的 VPS 上自建），然后添加本机服务或目录并启动即可。',
                'Signaling (signal) and Agent (agent) usually run on separate machines: for remote access, connect to a publicly reachable signaling server (provided by someone else or self-hosted on a VPS with a domain), then add your local service/folder and start.',
              ),
              style: TextStyle(color: muted, fontSize: 13, height: 1.45),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: onOpenAgents,
                  icon: const Icon(Icons.hub_outlined, size: 16),
                  label: Text(i18n.pick('配置穿透节点', 'Configure Agents')),
                ),
                OutlinedButton.icon(
                  onPressed: onOpenConfigGenerator,
                  icon: const Icon(Icons.open_in_new_rounded, size: 15),
                  label: Text(
                    i18n.pick('没有信令？查看自建配置生成器', 'No Signal Server? Config Generator'),
                  ),
                ),
                TextButton.icon(
                  onPressed: needsLocalSecret
                      ? onLocalLoopbackInit
                      : onOpenSignal,
                  icon: const Icon(Icons.science_outlined, size: 15),
                  label: Text(
                    needsLocalSecret
                        ? i18n.pick(
                            '仅本机回环体验（初始化测试密钥）',
                            'Local Loopback Demo Only (Init Secret)',
                          )
                        : i18n.pick(
                            '仅本机回环体验 / 自建信令设置',
                            'Local Demo / Self-Hosted Signal',
                          ),
                  ),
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

class _AgentRejectionsBar extends StatelessWidget {
  final Map<String, int> rejections;

  const _AgentRejectionsBar({required this.rejections});

  static String _labelForCode(String code, AppI18n i18n) => switch (code) {
    'auth_failed' => i18n.pick('密钥鉴权失败', 'Auth failed'),
    'key_mismatch' => i18n.pick('公钥绑定冲突', 'Key mismatch'),
    'rate_limited' => i18n.pick('触发限流', 'Rate limited'),
    'invalid_node' => i18n.pick('节点名非法', 'Invalid node'),
    'capacity' => i18n.pick('容量上限', 'Capacity'),
    'protocol_error' => i18n.pick('协议错误', 'Protocol error'),
    _ => code,
  };

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final cs = Theme.of(context).colorScheme;
    final nonZero = rejections.entries.where((e) => e.value > 0).toList();
    if (nonZero.isEmpty) return const SizedBox.shrink();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cs.errorContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.error.withValues(alpha: 0.25)),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.gpp_bad_outlined, size: 16, color: cs.error),
              const SizedBox(width: 6),
              Text(
                i18n.pick('Agent 注册拒绝明细:', 'Agent registration rejections:'),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: cs.error,
                ),
              ),
            ],
          ),
          for (final entry in nonZero)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: cs.error.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                '${_labelForCode(entry.key, i18n)}: ${entry.value}',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: cs.error,
                ),
              ),
            ),
        ],
      ),
    );
  }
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
