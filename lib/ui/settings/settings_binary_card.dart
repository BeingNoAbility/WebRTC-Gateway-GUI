import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../../services/binary_manager.dart';

class SettingsBinaryCard extends StatelessWidget {
  final String? customAgentPath;
  final String? customSignalPath;
  final String? detectedAgentVersion;
  final String? detectedSignalVersion;
  final bool agentValid;
  final bool signalValid;
  final VoidCallback onChooseAgent;
  final VoidCallback onResetAgent;
  final VoidCallback onChooseSignal;
  final VoidCallback onResetSignal;

  const SettingsBinaryCard({
    super.key,
    required this.customAgentPath,
    required this.customSignalPath,
    required this.detectedAgentVersion,
    required this.detectedSignalVersion,
    required this.agentValid,
    required this.signalValid,
    required this.onChooseAgent,
    required this.onResetAgent,
    required this.onChooseSignal,
    required this.onResetSignal,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final colorScheme = Theme.of(context).colorScheme;
    final muted = colorScheme.onSurfaceVariant;

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.terminal_rounded, color: Colors.blueAccent),
                const SizedBox(width: 8),
                Text(
                  i18n.pick('核心可执行程序管理', 'Core Binary Management'),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              i18n.pick(
                '穿透节点核心与信令服务核心支持自定义路径及自动版本校验（兼容核心系列 ${BinaryManager.compatibleVersionLabel}，推荐 ${BinaryManager.supportedReleaseTag}）：',
                'Agent & Signal core binaries support custom overrides and version detection (compatible with ${BinaryManager.compatibleVersionLabel}, recommended ${BinaryManager.supportedReleaseTag}):',
              ),
              style: TextStyle(color: muted, fontSize: 13),
            ),
            const SizedBox(height: 16),
            _BinaryEntryBox(
              icon: Icons.hub_outlined,
              accentColor: Colors.blueAccent,
              title: i18n.pick('Agent 穿透节点核心', 'Agent Core Binary'),
              detectedVersion: detectedAgentVersion,
              isValid: agentValid,
              customPath: customAgentPath,
              defaultLabel: i18n.pick(
                '默认使用内置核心 (bin/agent)',
                'Built-in binary (bin/agent)',
              ),
              resetTooltip: i18n.pick('恢复内置 agent', 'Reset to built-in'),
              onChoose: onChooseAgent,
              onReset: onResetAgent,
            ),
            const SizedBox(height: 14),
            _BinaryEntryBox(
              icon: Icons.dns_outlined,
              accentColor: const Color(0xFF6366F1),
              title: i18n.pick('Signal 信令服务核心', 'Signal Server Core Binary'),
              detectedVersion: detectedSignalVersion,
              isValid: signalValid,
              customPath: customSignalPath,
              defaultLabel: i18n.pick(
                '默认使用内置信令 (bin/signal)',
                'Built-in binary (bin/signal)',
              ),
              resetTooltip: i18n.pick('恢复内置 signal', 'Reset to built-in'),
              onChoose: onChooseSignal,
              onReset: onResetSignal,
            ),
          ],
        ),
      ),
    );
  }
}

class _BinaryEntryBox extends StatelessWidget {
  final IconData icon;
  final Color accentColor;
  final String title;
  final String? detectedVersion;
  final bool isValid;
  final String? customPath;
  final String defaultLabel;
  final String resetTooltip;
  final VoidCallback onChoose;
  final VoidCallback onReset;

  const _BinaryEntryBox({
    required this.icon,
    required this.accentColor,
    required this.title,
    required this.detectedVersion,
    required this.isValid,
    required this.customPath,
    required this.defaultLabel,
    required this.resetTooltip,
    required this.onChoose,
    required this.onReset,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final colorScheme = Theme.of(context).colorScheme;
    final muted = colorScheme.onSurfaceVariant;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: Border.all(color: accentColor.withValues(alpha: 0.25)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: accentColor, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ),
              if (detectedVersion != null)
                Chip(
                  avatar: Icon(
                    isValid
                        ? Icons.verified_rounded
                        : Icons.error_outline_rounded,
                    size: 14,
                    color: isValid ? Colors.green : Colors.redAccent,
                  ),
                  label: Text(
                    detectedVersion!,
                    style: const TextStyle(fontSize: 11),
                  ),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(color: colorScheme.outlineVariant),
                    borderRadius: BorderRadius.circular(8),
                    color: colorScheme.surfaceContainerHighest.withValues(
                      alpha: 0.3,
                    ),
                  ),
                  child: Text(
                    customPath ?? defaultLabel,
                    style: TextStyle(
                      fontFamily: 'Consolas',
                      fontFamilyFallback: const ['Courier New', 'monospace'],
                      fontSize: 12,
                      color: customPath != null ? accentColor : muted,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: onChoose,
                icon: const Icon(Icons.folder_open_rounded, size: 16),
                label: Text(i18n.t('common_browse')),
              ),
              if (customPath != null) ...[
                const SizedBox(width: 6),
                IconButton(
                  tooltip: resetTooltip,
                  icon: const Icon(
                    Icons.restore_rounded,
                    color: Colors.orangeAccent,
                  ),
                  onPressed: onReset,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
