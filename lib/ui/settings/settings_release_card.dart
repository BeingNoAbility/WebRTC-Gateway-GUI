import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../../services/binary_manager.dart';
import '../../services/update_service.dart';

class SettingsReleaseCard extends StatelessWidget {
  final TextEditingController mirrorController;
  final bool isCheckingGui;
  final String? latestGuiTag;
  final ValueChanged<String> onMirrorSelected;
  final ValueChanged<String> onMirrorChanged;
  final VoidCallback onCheckGuiUpdate;
  final ValueChanged<String> onOpenReleasePage;

  const SettingsReleaseCard({
    super.key,
    required this.mirrorController,
    required this.isCheckingGui,
    required this.latestGuiTag,
    required this.onMirrorSelected,
    required this.onMirrorChanged,
    required this.onCheckGuiUpdate,
    required this.onOpenReleasePage,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final colorScheme = Theme.of(context).colorScheme;
    final muted = colorScheme.onSurfaceVariant;
    final latestTag = latestGuiTag;
    final hasUpdate =
        latestTag != null && UpdateService.isNewerVersion(latestTag);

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
                const Icon(
                  Icons.system_update_rounded,
                  color: Colors.blueAccent,
                ),
                const SizedBox(width: 8),
                Text(
                  i18n.pick('发布版本', 'Releases'),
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
                'GUI 版本查询回退代理（默认优先直连 GitHub 官方 API，直连失败后才使用下方代理）',
                'Fallback Mirror for GUI Version Lookup (queries official GitHub API directly first, falling back to the mirror below only on failure)',
              ),
              style: TextStyle(color: muted, fontSize: 12.5),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 220,
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: UpdateService.presetMirrors.contains(
                      mirrorController.text.trim(),
                    )
                        ? mirrorController.text.trim()
                        : null,
                    hint: Text(i18n.pick('选择公共代理预设', 'Mirror preset')),
                    underline: const SizedBox(),
                    items: UpdateService.presetMirrors.map((mirror) {
                      return DropdownMenuItem(
                        value: mirror,
                        child: Text(
                          mirror.isEmpty
                              ? i18n.pick('直接访问 (Direct)', 'Direct (No Mirror)')
                              : mirror,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                      );
                    }).toList(),
                    onChanged: (mirror) {
                      if (mirror == null) return;
                      onMirrorSelected(mirror);
                    },
                  ),
                ),
                SizedBox(
                  width: 320,
                  child: TextField(
                    controller: mirrorController,
                    style: const TextStyle(
                      fontSize: 13,
                      fontFamily: 'Consolas',
                      fontFamilyFallback: ['Courier New', 'monospace'],
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: i18n.pick(
                        '留空则仅直连，例如 https://ghproxy.net/',
                        'Leave empty for direct-only, e.g. https://ghproxy.net/',
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onChanged: onMirrorChanged,
                    onSubmitted: onMirrorChanged,
                  ),
                ),
              ],
            ),
            const Divider(height: 24),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.blueAccent.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    i18n.pick(
                      'GUI 客户端（当前 ${UpdateService.currentGuiVersion}）',
                      'GUI Client (Current ${UpdateService.currentGuiVersion})',
                    ),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  if (latestTag != null) ...[
                    Chip(
                      avatar: Icon(
                        hasUpdate
                            ? Icons.new_releases_rounded
                            : Icons.check_circle_rounded,
                        size: 15,
                        color: hasUpdate ? Colors.orange : Colors.green,
                      ),
                      label: Text(
                        hasUpdate
                            ? i18n.pick(
                                '有新版本可用: $latestTag',
                                'Update available: $latestTag',
                              )
                            : i18n.pick(
                                '已是最新 ($latestTag)',
                                'Up to date ($latestTag)',
                              ),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: hasUpdate ? Colors.orange : Colors.green,
                        ),
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                    FilledButton.tonal(
                      onPressed: () => onOpenReleasePage(
                        UpdateService.guiReleasePage(latestTag),
                      ),
                      child: Text(i18n.pick('GUI 发布页', 'GUI Release Page')),
                    ),
                  ],
                  OutlinedButton.icon(
                    onPressed: isCheckingGui ? null : onCheckGuiUpdate,
                    icon: isCheckingGui
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync_rounded, size: 16),
                    label: Text(i18n.pick('检查 GUI 更新', 'Check GUI')),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF6366F1).withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        i18n.pick(
                          '兼容核心 ${BinaryManager.compatibleVersionLabel}（推荐 ${BinaryManager.supportedReleaseTag}）',
                          'Compatible core ${BinaryManager.compatibleVersionLabel} (recommended ${BinaryManager.supportedReleaseTag})',
                        ),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => onOpenReleasePage(
                          UpdateService.coreReleasePage(
                            BinaryManager.supportedReleaseTag,
                          ),
                        ),
                        icon: const Icon(Icons.open_in_new_rounded, size: 16),
                        label: Text(
                          i18n.pick('官方核心发布页', 'Official Core Release'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    i18n.pick(
                      'GUI 分发包已包含配套的 agent 和 signal。手动下载时，请选择本机平台的官方包，并在核心路径设置中选择解压后的程序。',
                      'GUI distributions include the matched agent and signal. For a manual install, download the official package for your platform and select the extracted binaries in Core Paths.',
                    ),
                    style: TextStyle(color: muted, fontSize: 13),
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
