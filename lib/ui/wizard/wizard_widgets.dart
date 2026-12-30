import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../../services/binary_manager.dart';

class WizardRoleChoiceCard extends StatelessWidget {
  final IconData icon;
  final Color accent;
  final String badge;
  final String title;
  final String description;
  final List<String> bullets;
  final VoidCallback onTap;

  const WizardRoleChoiceCard({
    super.key,
    required this.icon,
    required this.accent,
    required this.badge,
    required this.title,
    required this.description,
    required this.bullets,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.65)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, color: accent, size: 22),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        badge,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: accent,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(
                description,
                style: TextStyle(fontSize: 12.5, height: 1.45, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              for (final b in bullets)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.check_rounded, size: 15, color: accent),
                      const SizedBox(width: 6),
                      Expanded(child: Text(b, style: const TextStyle(fontSize: 12, height: 1.35))),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class WizardCoreMissingBanner extends StatelessWidget {
  final bool agentReady;
  final bool signalReady;
  final VoidCallback onOpenSettings;

  const WizardCoreMissingBanner({
    super.key,
    required this.agentReady,
    required this.signalReady,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final cs = Theme.of(context).colorScheme;
    final missing = [if (!agentReady) 'agent', if (!signalReady) 'signal'].join(' / ');
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cs.secondaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Icon(Icons.terminal_rounded, size: 18, color: cs.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              i18n.pick(
                '尚未检测到本地核心程序（$missing）。您可先完成配置，再前往「全局设置」获取官方发布包并指定核心路径。',
                'Core binary ($missing) not found yet. Finish setup now, then open Settings to get the official release and select binary paths.',
              ),
              style: const TextStyle(fontSize: 12.5, height: 1.35),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(onPressed: onOpenSettings, child: Text(i18n.pick('前往设置', 'Open Settings'))),
        ],
      ),
    );
  }
}

class WizardErrorBanner extends StatelessWidget {
  final String message;

  const WizardErrorBanner({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cs.errorContainer.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 18, color: cs.onErrorContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(message, style: TextStyle(fontSize: 13, color: cs.onErrorContainer)),
          ),
        ],
      ),
    );
  }
}

class WizardProbeStatusBox extends StatelessWidget {
  final bool reachable;
  final String message;

  const WizardProbeStatusBox({super.key, required this.reachable, required this.message});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: reachable
            ? Colors.green.withValues(alpha: 0.12)
            : cs.errorContainer.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(
            reachable ? Icons.check_circle_outline_rounded : Icons.wifi_off_rounded,
            size: 17,
            color: reachable ? Colors.green.shade700 : cs.onErrorContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12.5,
                color: reachable ? Colors.green.shade800 : cs.onErrorContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class WizardChooseStepView extends StatelessWidget {
  final VoidCallback onChooseAgent;
  final VoidCallback onChooseSignal;
  final VoidCallback onInitLoopbackDemo;

  const WizardChooseStepView({
    super.key,
    required this.onChooseAgent,
    required this.onChooseSignal,
    required this.onInitLoopbackDemo,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final cs = Theme.of(context).colorScheme;
    final agentCard = WizardRoleChoiceCard(
      icon: Icons.hub_rounded,
      accent: cs.primary,
      badge: i18n.pick('推荐 · 90% 用户', 'Recommended'),
      title: i18n.pick('分享本机服务或文件（Agent）', 'Share Local Services (Agent)'),
      description: i18n.pick(
        '把本机 NAS、Web 应用、目录或单文件安全穿透给外部访客。无需公网 IP，只需填入已有公网信令地址即可。',
        'Expose local web apps, NAS, or files via P2P. No public IP needed—just connect to a public signaling server.',
      ),
      bullets: [
        i18n.pick('支持本地服务反代 / 静态目录 / 单文件直传', 'Reverse proxy, static directory, or single file'),
        i18n.pick('内置目标/信令连通探测与自动退避重启', 'Built-in target/signal probe & auto-restart'),
      ],
      onTap: onChooseAgent,
    );

    final signalCard = WizardRoleChoiceCard(
      icon: Icons.dns_rounded,
      accent: cs.tertiary,
      badge: i18n.pick('VPS / 自建运维', 'Self-Host / Ops'),
      title: i18n.pick('自建公网信令服务（Signal）', 'Host Signaling Server (Signal)'),
      description: i18n.pick(
        '在具备公网 IP 与域名的服务器上部署信令节点，按上游双域/同站沙箱规范协调 Agent 与浏览器握手。',
        'Deploy a signaling coordinator on a public server with Portal + Sandbox origin isolation.',
      ),
      bullets: [
        i18n.pick(
          '完整配置 Portal + Sandbox 隔离与强接入密钥',
          'Configures Portal + Sandbox isolation & strong secret',
        ),
        i18n.pick(
          '附带与上游 ${BinaryManager.supportedReleaseTag} 对齐的 Caddy / Nginx 反代模板',
          'Includes upstream ${BinaryManager.supportedReleaseTag} aligned Caddy / Nginx templates',
        ),
      ],
      onTap: onChooseSignal,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          i18n.pick(
            'WebRTC Gateway 的内网端（Agent）与信令端（Signal）通常部署在不同机器上。请先选择当前这台设备的用途：',
            'Agent and Signal usually run on different machines. Choose how you plan to use this device:',
          ),
          style: TextStyle(fontSize: 13.5, height: 1.5, color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 18),
        LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth >= 560) {
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: agentCard),
                    const SizedBox(width: 14),
                    Expanded(child: signalCard),
                  ],
                ),
              );
            }
            return Column(children: [agentCard, const SizedBox(height: 12), signalCard]);
          },
        ),
        const SizedBox(height: 14),
        Center(
          child: TextButton.icon(
            onPressed: onInitLoopbackDemo,
            icon: const Icon(Icons.science_outlined, size: 17),
            label: Text(
              i18n.pick(
                '暂无公网信令？点此初始化本机回环体验（仅限本机测试）',
                'No public signal yet? Initialize local loopback test',
              ),
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
        ),
      ],
    );
  }
}

class WizardDialogHeader extends StatelessWidget {
  final String title;
  final String badge;
  final bool isSignalTrack;
  final VoidCallback? onClose;

  const WizardDialogHeader({
    super.key,
    required this.title,
    required this.badge,
    required this.isSignalTrack,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 18, 16, 16),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: cs.primaryContainer.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              isSignalTrack ? Icons.dns_rounded : Icons.auto_fix_high_rounded,
              color: cs.primary,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(
                  badge,
                  style: TextStyle(fontSize: 12.5, color: cs.primary, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: i18n.pick('关闭向导', 'Close wizard'),
            onPressed: onClose,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }
}

class WizardDialogFooter extends StatelessWidget {
  final bool isChooseTrack;
  final bool isAgentTrack;
  final int step;
  final bool submitting;
  final bool disableSave;
  final VoidCallback onDismiss;
  final VoidCallback onBack;
  final VoidCallback onNext;
  final VoidCallback onSaveOnly;
  final VoidCallback onSaveAndStart;

  const WizardDialogFooter({
    super.key,
    required this.isChooseTrack,
    required this.isAgentTrack,
    required this.step,
    required this.submitting,
    this.disableSave = false,
    required this.onDismiss,
    required this.onBack,
    required this.onNext,
    required this.onSaveOnly,
    required this.onSaveAndStart,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final cs = Theme.of(context).colorScheme;
    if (isChooseTrack) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
        child: Row(
          children: [
            Expanded(
              child: Text(
                i18n.pick('随时可在左下角「配置向导」重新打开', 'Reopen anytime from "Setup Wizard" in the sidebar'),
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: submitting ? null : onDismiss,
              child: Text(i18n.pick('跳过，直接进入主界面', 'Skip for now')),
            ),
          ],
        ),
      );
    }

    final isLast = step == 2;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
      child: Row(
        children: [
          TextButton.icon(
            onPressed: submitting ? null : onBack,
            icon: const Icon(Icons.arrow_back_rounded, size: 16),
            label: Text(step == 0 ? i18n.pick('重选场景', 'Change Role') : i18n.pick('上一步', 'Back')),
          ),
          const Spacer(),
          if (!isLast)
            FilledButton.icon(
              onPressed: onNext,
              icon: const Icon(Icons.arrow_forward_rounded, size: 16),
              label: Text(i18n.pick('下一步', 'Next')),
            )
          else ...[
            OutlinedButton(
              onPressed: submitting || disableSave ? null : onSaveOnly,
              child: Text(i18n.pick('仅保存配置', 'Save Only')),
            ),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: submitting || disableSave ? null : onSaveAndStart,
              icon: const Icon(Icons.rocket_launch_rounded, size: 16),
              label: Text(
                isAgentTrack
                    ? i18n.pick('保存并立即启动', 'Save & Start')
                    : i18n.pick('保存并启动信令', 'Save & Start Signal'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
