import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../../models/runtime_state.dart';
import '../../services/desktop_service.dart';
import '../logs/live_log_dialog.dart';

class SignalHeaderBar extends StatelessWidget {
  final bool isRunning;
  final bool canStop;
  final bool busy;
  final bool isStopping;
  final bool isProbingHealth;
  final VoidCallback onExport;
  final VoidCallback onImport;
  final VoidCallback onHealthCheck;
  final VoidCallback onToggleStartStop;

  const SignalHeaderBar({
    super.key,
    required this.isRunning,
    required this.canStop,
    required this.busy,
    required this.isStopping,
    required this.isProbingHealth,
    required this.onExport,
    required this.onImport,
    required this.onHealthCheck,
    required this.onToggleStartStop,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return LayoutBuilder(
      builder: (context, constraints) {
        final titleBlock = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              i18n.t('signal_server_title'),
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 2),
            Text(i18n.t('signal_server_desc'), style: TextStyle(color: muted, fontSize: 12.5)),
          ],
        );
        final actionsBlock = Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: onExport,
              icon: const Icon(Icons.save_alt_rounded, size: 16),
              label: Text(i18n.pick('导出配置', 'Export')),
            ),
            OutlinedButton.icon(
              onPressed: busy ? null : onImport,
              icon: const Icon(Icons.file_open_rounded, size: 16),
              label: Text(i18n.pick('导入配置', 'Import')),
            ),
            if (isRunning)
              OutlinedButton.icon(
                onPressed: onHealthCheck,
                icon: isProbingHealth
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.health_and_safety_outlined, size: 18),
                label: Text(i18n.t('signal_health_btn')),
              ),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: canStop ? Colors.redAccent : const Color(0xFF6366F1),
              ),
              onPressed: isStopping ? null : onToggleStartStop,
              icon: Icon(canStop ? Icons.stop_rounded : Icons.play_arrow_rounded),
              label: Text(canStop ? i18n.t('signal_stop_btn') : i18n.t('signal_start_btn')),
            ),
          ],
        );
        if (constraints.maxWidth >= 760) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: titleBlock),
              const SizedBox(width: 16),
              actionsBlock,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [titleBlock, const SizedBox(height: 12), actionsBlock],
        );
      },
    );
  }
}

class SignalStatusBannerCard extends StatelessWidget {
  final bool isRunning;
  final AgentRuntimeState runtime;
  final Color statusColor;
  final String statusText;
  final String activeAddr;
  final String webUrl;

  const SignalStatusBannerCard({
    super.key,
    required this.isRunning,
    required this.runtime,
    required this.statusColor,
    required this.statusText,
    required this.activeAddr,
    required this.webUrl,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: statusColor.withValues(alpha: 0.4), width: 1.5),
      ),
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(20.0),
        child: Row(
          children: [
            Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: statusColor,
                boxShadow: isRunning
                    ? [
                        BoxShadow(
                          color: Colors.green.withValues(alpha: 0.5),
                          blurRadius: 10,
                          spreadRadius: 3,
                        ),
                      ]
                    : null,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        statusText,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                          color: statusColor,
                        ),
                      ),
                      if (isRunning && runtime.pid != null)
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text('PID: ${runtime.pid} | $activeAddr'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (isRunning)
                    Wrap(
                      spacing: 6,
                      children: [
                        Text(
                          '${i18n.pick("Web 控制台入口:", "Portal URL:")} ',
                          style: TextStyle(color: muted, fontSize: 13),
                        ),
                        SelectableText(
                          webUrl,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Colors.blueAccent,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    )
                  else
                    Text(
                      runtime.lastError ??
                          i18n.pick(
                            '信令服务负责管理集群内节点发现与 WebRTC ICE/SDP 撮合，并内置免客户端 Web Portal。',
                            'Coordinates WebRTC SDP/ICE signaling and hosts the built-in zero-client Web Portal.',
                          ),
                      style: TextStyle(
                        color: runtime.lastError != null ? Colors.redAccent : muted,
                        fontSize: 13,
                      ),
                    ),
                ],
              ),
            ),
            if (isRunning) ...[
              OutlinedButton.icon(
                onPressed: () {
                  LiveLogDialog.show(
                    context,
                    title: i18n.t('logs_signal_node'),
                    profileId: '__signal__',
                    isSignal: true,
                  );
                },
                icon: const Icon(Icons.receipt_long_rounded),
                label: Text(i18n.pick('查看日志', 'Logs')),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => unawaited(DesktopService.openExternalUrl(webUrl)),
                icon: const Icon(Icons.open_in_browser_rounded),
                label: Text(i18n.t('signal_open_portal')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class SignalConflictBanner extends StatelessWidget {
  final bool anonymousSecretConflict;
  final bool sameSiteSandboxConflict;
  final bool halfTlsConflict;
  final bool anonymousForceRekeyConflict;
  final bool missingCredentials;

  const SignalConflictBanner({
    super.key,
    required this.anonymousSecretConflict,
    required this.sameSiteSandboxConflict,
    this.halfTlsConflict = false,
    this.anonymousForceRekeyConflict = false,
    required this.missingCredentials,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final isHardConflict =
        anonymousSecretConflict ||
        sameSiteSandboxConflict ||
        halfTlsConflict ||
        anonymousForceRekeyConflict;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Text(
        anonymousSecretConflict
            ? i18n.pick(
                '配置冲突：启用匿名节点注册 (-allow-anonymous-agents) 时不能同时设置集群密钥或节点密钥文件。',
                'Conflict: -allow-anonymous-agents cannot be combined with a cluster secret or node secrets file.',
              )
            : anonymousForceRekeyConflict
            ? i18n.pick(
                '配置冲突：-allow-anonymous-agents 不能与 -allow-force-rekey=true 同时启用。',
                'Conflict: -allow-anonymous-agents cannot be combined with -allow-force-rekey=true.',
              )
            : halfTlsConflict
            ? i18n.pick(
                '配置冲突：TLS 证书 (-tls-cert) 与私钥 (-tls-key) 必须成对配置。',
                'Conflict: -tls-cert and -tls-key must be configured as a pair.',
              )
            : sameSiteSandboxConflict
            ? i18n.pick(
                '配置冲突：-allow-same-site-sandbox 需搭配通配符 -sandbox-origin（如 https://*.sbx.example.com）。',
                'Conflict: -allow-same-site-sandbox requires a wildcard -sandbox-origin.',
              )
            : missingCredentials
            ? i18n.pick(
                '启动前请设置至少 16 字节的集群密钥，或指定节点密钥文件。',
                'Set a cluster secret of at least 16 bytes or a node secrets file before starting.',
              )
            : i18n.pick(
                '匿名准入允许无需集群密钥的节点注册。仅适用于隔离测试。',
                'Anonymous admission lets agents register without a cluster secret. Use only in isolated testing.',
              ),
        style: TextStyle(
          color: isHardConflict ? Theme.of(context).colorScheme.error : Colors.amber.shade800,
        ),
      ),
    );
  }
}
