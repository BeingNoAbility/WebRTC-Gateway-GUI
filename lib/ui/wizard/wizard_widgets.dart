import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';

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
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, color: accent, size: 22),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      badge,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: accent,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                description,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: cs.onSurfaceVariant,
                ),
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
                      Expanded(
                        child: Text(
                          b,
                          style: const TextStyle(fontSize: 12, height: 1.35),
                        ),
                      ),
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
    final missing = [
      if (!agentReady) 'agent',
      if (!signalReady) 'signal',
    ].join(' / ');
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
          TextButton(
            onPressed: onOpenSettings,
            child: Text(i18n.pick('前往设置', 'Open Settings')),
          ),
        ],
      ),
    );
  }
}

class WizardProbeStatusBox extends StatelessWidget {
  final bool reachable;
  final String message;

  const WizardProbeStatusBox({
    super.key,
    required this.reachable,
    required this.message,
  });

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
            reachable
                ? Icons.check_circle_outline_rounded
                : Icons.wifi_off_rounded,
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
