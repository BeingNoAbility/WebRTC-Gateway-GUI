import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../services/diagnostic_service.dart';
import '../../state/app_state.dart';

class DiagnosticsView extends StatefulWidget {
  const DiagnosticsView({super.key});

  @override
  State<DiagnosticsView> createState() => _DiagnosticsViewState();
}

class _DiagnosticsViewState extends State<DiagnosticsView> {
  NatType _natType = NatType.unknown;
  NatDetectionDetail? _natDetail;
  String? _natStage;
  bool _detectingNat = false;

  List<StunLatencyResult> _stunResults = [];
  bool _pingingStun = false;
  bool _hasPingedStun = false;

  final TextEditingController _endpointCtrl = TextEditingController();
  bool _probingEndpoint = false;
  SignalProbeResult? _endpointResult;

  @override
  void initState() {
    super.initState();
    _loadInitialStunList();
    final state = context.read<AppState>();
    if (state.profiles.isNotEmpty) {
      _endpointCtrl.text = state.profiles.first.signalUrl;
    }
  }

  @override
  void dispose() {
    _endpointCtrl.dispose();
    super.dispose();
  }

  void _loadInitialStunList() {
    _stunResults = DiagnosticService.defaultStunServers
        .map((s) => StunLatencyResult(server: s, latencyMs: 0, available: true))
        .toList();
  }

  Future<void> _runNatDetection(DiagnosticService service) async {
    setState(() {
      _detectingNat = true;
      _natType = NatType.detecting;
      _natStage = null;
    });

    final detail = await service.detectNatTypeDetailed(
      onProgress: (stage) {
        if (mounted) {
          setState(() => _natStage = stage);
        }
      },
    );

    if (mounted) {
      setState(() {
        _natDetail = detail;
        _natType = detail.type;
        _natStage = null;
        _detectingNat = false;
      });
    }
  }

  Future<void> _runStunPing(DiagnosticService service) async {
    setState(() => _pingingStun = true);

    final results = await service.rankStunServers();

    if (mounted) {
      setState(() {
        _stunResults = results;
        _pingingStun = false;
        _hasPingedStun = true;
      });
    }
  }

  Future<void> _runEndpointProbe(DiagnosticService service) async {
    final target = _endpointCtrl.text.trim();
    if (target.isEmpty) return;
    setState(() {
      _probingEndpoint = true;
      _endpointResult = null;
    });

    final lower = target.toLowerCase();
    final SignalProbeResult result;
    if (lower.startsWith('turn:') || lower.startsWith('turns:')) {
      result = await service.probeTurnEndpoint(target);
    } else {
      result = await service.probeSignalEndpoint(target);
    }

    if (mounted) {
      setState(() {
        _probingEndpoint = false;
        _endpointResult = result;
      });
    }
  }

  void _applyBestStunToAll(AppState state, AppI18n i18n) {
    final available = _stunResults
        .where((r) => r.available && r.latencyMs >= 0)
        .take(3)
        .map((r) => r.server.startsWith('stun:') ? r.server : 'stun:${r.server}')
        .toList();
    if (available.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            i18n.pick(
              '当前没有可用的 STUN 服务器，请先完成测速',
              'No reachable STUN servers found. Run ping first.',
            ),
          ),
        ),
      );
      return;
    }

    state.applyBestStunServers(available);
    final runningCount = state.runningCount;
    final restartHintZh = runningCount > 0
        ? '（当前有 $runningCount 个运行中节点，重启后生效）'
        : '';
    final restartHintEn = runningCount > 0
        ? ' ($runningCount running node(s) require restart to take effect)'
        : '';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          i18n.pick(
            '已将最优 STUN (${available.join(", ")}) 应用到全部 ${state.profiles.length} 个穿透节点$restartHintZh',
            'Applied fastest STUN servers (${available.join(", ")}) to all ${state.profiles.length} agents$restartHintEn.',
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    context.select<AppState, String>((s) => s.appSettings.locale);
    final state = context.watch<AppState>();
    final i18n = AppI18n();
    final diag = state.diagnosticService;
    final colorScheme = Theme.of(context).colorScheme;
    final muted = colorScheme.onSurfaceVariant;

    final Color bannerColor;
    final IconData bannerIcon;
    final String bannerHint;

    if (_natType == NatType.unknown || _natType == NatType.detecting) {
      bannerColor = Colors.blueGrey;
      bannerIcon = Icons.help_outline_rounded;
      bannerHint = _detectingNat && _natStage != null
          ? i18n.pick('正在探测: $_natStage', 'Probing: $_natStage')
          : i18n.pick(
              '点击右上角按钮即可探测本地 UDP 与 NAT 类型，提前预判 P2P 直连成功率与是否需要配置 TURN 中继。',
              'Click the button on the top-right to probe local UDP & NAT type and see whether TURN relay is needed.',
            );
    } else if (_natType.isDirectP2PRecommended) {
      bannerColor = Colors.green;
      bannerIcon = Icons.check_circle_rounded;
      bannerHint = i18n.pick(
        '当前宽带网络环境良好，支持纯点对点直连（零中继流量消耗，最高带宽）。',
        'Your network supports direct P2P hole-punching with zero relay cost.',
      );
    } else {
      bannerColor = Colors.orange;
      bannerIcon = Icons.info_rounded;
      bannerHint = i18n.pick(
        '当前网络为对称型 NAT 或 UDP 受阻，跨网络打洞可能失败，建议在节点设置中填入 TURN 中继服务器保底连通。',
        'Symmetric NAT or UDP block detected. Configure a TURN relay server in agent settings for reliable fallback.',
      );
    }

    final hasReachablePing =
        _hasPingedStun && _stunResults.any((r) => r.available && r.latencyMs >= 0);

    // Collect distinct preset endpoints from configured agents (Signal + TURN).
    final presetEndpoints = <String>{};
    for (final p in state.profiles) {
      if (p.signalUrl.trim().isNotEmpty) presetEndpoints.add(p.signalUrl.trim());
      if (p.turnUrl.trim().isNotEmpty) presetEndpoints.add(p.turnUrl.trim());
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            i18n.t('nav_diagnostics'),
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 20),

          // 1. NAT Type Diagnostic Card
          Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(20.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.security_rounded,
                              color: Colors.blueAccent,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                i18n.t('diag_nat_title'),
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                        FilledButton.icon(
                          onPressed: _detectingNat
                              ? null
                              : () => unawaited(_runNatDetection(diag)),
                          icon: _detectingNat
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.refresh_rounded, size: 18),
                          label: Text(i18n.t('diag_nat_btn')),
                        ),
                      ],
                    ),
                  ),
                  if (_detectingNat) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(minHeight: 3),
                  ],
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: bannerColor.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: bannerColor.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(bannerIcon, color: bannerColor, size: 32),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    i18n.isEnglish
                                        ? _natType.displayNameEn
                                        : _natType.displayNameZh,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    bannerHint,
                                    style: TextStyle(color: muted, fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (_natDetail != null && !_detectingNat) ...[
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              if (_natDetail!.mappedAddress case final mapped?)
                                ActionChip(
                                  avatar: const Icon(
                                    Icons.public_rounded,
                                    size: 15,
                                  ),
                                  label: Text(
                                    i18n.pick(
                                      '公网映射: $mapped',
                                      'Mapped: $mapped',
                                    ),
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontFamily: 'Consolas',
                                      fontFamilyFallback: [
                                        'Courier New',
                                        'monospace',
                                      ],
                                    ),
                                  ),
                                  tooltip: i18n.pick('点击复制公网映射地址', 'Click to copy'),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () {
                                    unawaited(
                                      Clipboard.setData(
                                        ClipboardData(text: mapped.toString()),
                                      ),
                                    );
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          i18n.pick(
                                            '已复制映射地址: $mapped',
                                            'Copied mapped address: $mapped',
                                          ),
                                        ),
                                        duration: const Duration(seconds: 1),
                                      ),
                                    );
                                  },
                                ),
                              if (_natDetail!.serverUsed case final server?)
                                Chip(
                                  avatar: const Icon(Icons.dns_outlined, size: 14),
                                  label: Text(
                                    i18n.pick(
                                      '探测服务器: $server',
                                      'Probe server: $server',
                                    ),
                                    style: const TextStyle(fontSize: 11.5),
                                  ),
                                  visualDensity: VisualDensity.compact,
                                ),
                              Chip(
                                avatar: Icon(
                                  _natDetail!.hasGlobalIPv6
                                      ? Icons.check_circle_outline
                                      : Icons.remove_circle_outline,
                                  size: 14,
                                  color: _natDetail!.hasGlobalIPv6
                                      ? Colors.green
                                      : muted,
                                ),
                                label: Text(
                                  _natDetail!.hasGlobalIPv6
                                      ? i18n.pick('检测到公网 IPv6', 'Global IPv6 Ready')
                                      : i18n.pick('未检测到公网 IPv6', 'No Global IPv6'),
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),

          // 2. Public STUN Server Latency Ranking
          Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(20.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.network_ping_rounded,
                              color: Colors.teal,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              i18n.t('diag_stun_title'),
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (hasReachablePing &&
                                state.profiles.isNotEmpty) ...[
                              OutlinedButton.icon(
                                onPressed: () =>
                                    _applyBestStunToAll(state, i18n),
                                icon: const Icon(
                                  Icons.auto_fix_high_rounded,
                                  size: 16,
                                ),
                                label: Text(i18n.t('diag_apply_stun_btn')),
                              ),
                              const SizedBox(width: 8),
                            ],
                            FilledButton.icon(
                              onPressed: _pingingStun
                                  ? null
                                  : () => unawaited(_runStunPing(diag)),
                              icon: _pingingStun
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.speed_rounded, size: 18),
                              label: Text(i18n.t('diag_stun_btn')),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: _stunResults.length,
                    separatorBuilder: (ctx, i) => const Divider(height: 1),
                    itemBuilder: (ctx, i) {
                      final item = _stunResults[i];
                      Color latencyColor = Colors.green;
                      if (!item.available) {
                        latencyColor = Colors.red;
                      } else if (!_hasPingedStun) {
                        latencyColor = muted;
                      } else if (item.latencyMs > 150) {
                        latencyColor = Colors.orange;
                      }

                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10.0),
                        child: Row(
                          children: [
                            Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: i < 3
                                    ? Colors.blueAccent.withValues(alpha: 0.15)
                                    : colorScheme.surfaceContainerHighest,
                              ),
                              child: Center(
                                child: Text(
                                  '${i + 1}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12,
                                    color: i < 3 ? Colors.blueAccent : muted,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Text(
                                item.server,
                                style: const TextStyle(
                                  fontFamily: 'Consolas',
                                  fontFamilyFallback: [
                                    'Courier New',
                                    'monospace',
                                  ],
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            Text(
                              item.available
                                  ? (!_hasPingedStun
                                        ? i18n.pick('待测速', 'Pending')
                                        : '${item.latencyMs} ms')
                                  : i18n.pick('连接超时', 'Timeout'),
                              style: TextStyle(
                                color: latencyColor,
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),

          // 3. Signal & TURN Endpoint Reachability Probe Card
          Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(20.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.cable_rounded,
                        color: Color(0xFF6366F1),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          i18n.pick(
                            '信令与 TURN 端点连通性测试',
                            'Signaling & TURN Endpoint Probe',
                          ),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    i18n.pick(
                      '检测任意 ws(s):// 信令网关或 RFC 7065 turn(s): 中继服务器的 DNS、TCP/UDP 与 TLS 握手连通性。',
                      'Verify DNS, TCP/UDP, and TLS handshake reachability for any ws(s):// signaling server or RFC 7065 turn(s): relay.',
                    ),
                    style: TextStyle(color: muted, fontSize: 12.5),
                  ),
                  if (presetEndpoints.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: presetEndpoints
                          .map(
                            (ep) => ActionChip(
                              label: Text(
                                ep,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontFamily: 'Consolas',
                                  fontFamilyFallback: [
                                    'Courier New',
                                    'monospace',
                                  ],
                                ),
                              ),
                              visualDensity: VisualDensity.compact,
                              onPressed: () {
                                setState(() {
                                  _endpointCtrl.text = ep;
                                  _endpointResult = null;
                                });
                              },
                            ),
                          )
                          .toList(),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _endpointCtrl,
                          style: const TextStyle(
                            fontSize: 13,
                            fontFamily: 'Consolas',
                            fontFamilyFallback: ['Courier New', 'monospace'],
                          ),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: i18n.pick(
                              'wss://signal.example.com/ws/agent 或 turn:relay.example.com:3478?transport=udp',
                              'wss://signal.example.com/ws/agent or turn:relay.example.com:3478?transport=udp',
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onSubmitted: (_) =>
                              unawaited(_runEndpointProbe(diag)),
                        ),
                      ),
                      const SizedBox(width: 10),
                      FilledButton.icon(
                        onPressed: _probingEndpoint
                            ? null
                            : () => unawaited(_runEndpointProbe(diag)),
                        icon: _probingEndpoint
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.radar_rounded, size: 17),
                        label: Text(i18n.pick('测试连通性', 'Probe')),
                      ),
                    ],
                  ),
                  if (_endpointResult case final res?) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: (res.reachable ? Colors.green : Colors.redAccent)
                            .withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color:
                              (res.reachable ? Colors.green : Colors.redAccent)
                                  .withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            res.reachable
                                ? Icons.check_circle_rounded
                                : Icons.error_outline_rounded,
                            size: 18,
                            color: res.reachable
                                ? Colors.green
                                : Colors.redAccent,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              res.reachable
                                  ? i18n.pick(
                                      '连通正常 · ${res.detail}',
                                      'Reachable · ${res.detail}',
                                    )
                                  : i18n.pick(
                                      '连接失败 · ${res.detail}',
                                      'Unreachable · ${res.detail}',
                                    ),
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: res.reachable
                                    ? Colors.green
                                    : Colors.redAccent,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
