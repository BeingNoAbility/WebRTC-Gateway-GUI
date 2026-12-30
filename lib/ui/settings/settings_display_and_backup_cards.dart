import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../../services/config_repository.dart';

class SettingsDisplayScalingCard extends StatelessWidget {
  final double fontScale;
  final bool autoDpi;
  final double customDpiScale;
  final VoidCallback onReset;
  final ValueChanged<double> onFontScaleChanged;
  final ValueChanged<bool> onAutoDpiChanged;
  final ValueChanged<double> onCustomDpiScaleChanged;

  const SettingsDisplayScalingCard({
    super.key,
    required this.fontScale,
    required this.autoDpi,
    required this.customDpiScale,
    required this.onReset,
    required this.onFontScaleChanged,
    required this.onAutoDpiChanged,
    required this.onCustomDpiScaleChanged,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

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
                const Icon(Icons.format_size_rounded, color: Colors.indigoAccent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    i18n.pick('界面缩放与字体显示', 'Display & Font Scaling'),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: onReset,
                  icon: const Icon(Icons.restore_rounded, size: 16),
                  label: Text(i18n.pick('恢复默认比例', 'Reset')),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _AdaptiveSliderRow(
              label: i18n.pick('全局字体大小缩放:', 'Font Scale:'),
              valueText: '${(fontScale * 100).round()}%',
              accentColor: Colors.blueAccent,
              slider: Slider(
                value: fontScale,
                min: 0.80,
                max: 1.40,
                divisions: 12,
                label: '${(fontScale * 100).round()}%',
                onChanged: onFontScaleChanged,
              ),
            ),
            const Divider(height: 16),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(i18n.pick('自动跟随系统 DPI 缩放', 'Follow OS DPI Scaling')),
              subtitle: Text(
                i18n.pick(
                  '开启后遵循系统原生 Per-Monitor DPI；关闭后按自定义倍率自适应调整字体、控件密度与响应式布局',
                  'Uses native OS Per-Monitor DPI; disable to adapt typography, control density, and layout',
                ),
              ),
              trailing: Switch(
                value: autoDpi,
                activeThumbColor: Colors.indigoAccent,
                onChanged: onAutoDpiChanged,
              ),
            ),
            if (!autoDpi) ...[
              const SizedBox(height: 8),
              _AdaptiveSliderRow(
                label: i18n.pick('自定义界面自适应倍率:', 'Custom Adaptive UI Scale:'),
                valueText: '${(customDpiScale * 100).round()}%',
                accentColor: Colors.indigoAccent,
                slider: Slider(
                  value: customDpiScale,
                  min: 0.75,
                  max: 2.00,
                  divisions: 25,
                  label: '${(customDpiScale * 100).round()}%',
                  onChanged: onCustomDpiScaleChanged,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    i18n.pick('快捷档位: ', 'Quick presets: '),
                    style: TextStyle(color: muted, fontSize: 12),
                  ),
                  ActionChip(
                    label: const Text('75%'),
                    onPressed: () => onCustomDpiScaleChanged(0.75),
                  ),
                  ActionChip(
                    label: const Text('100%'),
                    onPressed: () => onCustomDpiScaleChanged(1.0),
                  ),
                  ActionChip(
                    label: const Text('125%'),
                    onPressed: () => onCustomDpiScaleChanged(1.25),
                  ),
                  ActionChip(
                    label: const Text('150%'),
                    onPressed: () => onCustomDpiScaleChanged(1.50),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class SettingsBackupCard extends StatelessWidget {
  final CredentialStorageMode credentialStorageMode;
  final VoidCallback onExportAll;
  final VoidCallback onExportAgentYaml;
  final VoidCallback onExportSignalYaml;
  final VoidCallback onImportAny;

  const SettingsBackupCard({
    super.key,
    required this.credentialStorageMode,
    required this.onExportAll,
    required this.onExportAgentYaml,
    required this.onExportSignalYaml,
    required this.onImportAny,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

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
                const Icon(Icons.backup_rounded, color: Colors.blueAccent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    i18n.pick('配置导入与导出', 'Import & Export Configuration'),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _CredentialProtectionStatusBox(mode: credentialStorageMode),
            const SizedBox(height: 12),
            Text(
              i18n.pick(
                '导出默认采用脱敏模式（省略密钥/密码，保留非敏感目录与证书路径）；跨设备无损迁移请选用口令加密迁移包（.enc.json），亦可按需导出含凭据明文配置（需风险确认）或上游 agent.yaml / server.yaml。所有导出均不含分享链接记录与自定义核心路径（custom_binary_path）。',
                'Exports are sanitized by default (omits secrets/passwords while preserving non-secret directory and certificate paths). Use password-encrypted migration bundles (.enc.json) to move credentials safely across devices, or export plaintext configs with explicit confirmation and upstream agent.yaml / server.yaml. Issued shares and custom_binary_path are never exported.',
              ),
              style: TextStyle(color: muted, fontSize: 13),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [
                FilledButton.icon(
                  onPressed: onExportAll,
                  icon: const Icon(Icons.save_alt_rounded, size: 16),
                  label: Text(
                    i18n.pick('导出配置 (.json / .enc.json)', 'Export Config (.json / .enc.json)'),
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: onExportAgentYaml,
                  icon: const Icon(Icons.save_alt_rounded, size: 16),
                  label: Text(i18n.pick('导出源项目 agent.yaml', 'Export agent.yaml')),
                ),
                FilledButton.tonalIcon(
                  onPressed: onExportSignalYaml,
                  icon: const Icon(Icons.save_alt_rounded, size: 16),
                  label: Text(i18n.pick('导出源项目 server.yaml', 'Export server.yaml')),
                ),
                OutlinedButton.icon(
                  onPressed: onImportAny,
                  icon: const Icon(Icons.file_open_rounded, size: 16),
                  label: Text(i18n.pick('导入配置 (.yaml / .yml / .json)', 'Import (.yaml / .json)')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AdaptiveSliderRow extends StatelessWidget {
  final String label;
  final String valueText;
  final Color accentColor;
  final Widget slider;

  const _AdaptiveSliderRow({
    required this.label,
    required this.valueText,
    required this.accentColor,
    required this.slider,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 520) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(label, style: const TextStyle(fontWeight: FontWeight.w500)),
                  ),
                  Text(
                    valueText,
                    style: TextStyle(fontWeight: FontWeight.bold, color: accentColor),
                  ),
                ],
              ),
              slider,
            ],
          );
        }
        return Row(
          children: [
            Flexible(
              flex: 2,
              child: Text(label, style: const TextStyle(fontWeight: FontWeight.w500)),
            ),
            const SizedBox(width: 12),
            Expanded(flex: 5, child: slider),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 52),
              child: Text(
                valueText,
                style: TextStyle(fontWeight: FontWeight.bold, color: accentColor),
                textAlign: TextAlign.end,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _CredentialProtectionStatusBox extends StatelessWidget {
  final CredentialStorageMode mode;

  const _CredentialProtectionStatusBox({required this.mode});

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final colorScheme = Theme.of(context).colorScheme;
    final muted = colorScheme.onSurfaceVariant;

    final (IconData icon, Color accent, String badge, String detail) = switch (mode) {
      CredentialStorageMode.windowsDpapi => (
        Icons.verified_user_rounded,
        Colors.green,
        i18n.pick('Windows DPAPI（本机用户加密）', 'Windows DPAPI (Encrypted)'),
        i18n.pick(
          '本地凭据（集群密钥、访问密码、TURN/代理认证及分享记录）已使用当前 Windows 用户 DPAPI 信封保护；直接复制配置文件到其他设备或用户将无法解密。',
          'Local secrets (cluster secret, visitor passwords, TURN/proxy credentials, and issued shares) are encrypted with your Windows DPAPI user envelope and cannot be decrypted on another machine or account.',
        ),
      ),
      CredentialStorageMode.portablePlaintext => (
        Icons.folder_open_rounded,
        Colors.orange.shade800,
        i18n.pick('便携模式（明文）', 'Portable Mode (Plaintext)'),
        i18n.pick(
          '便携模式以明文 JSON 存储配置以保持跨目录可移动性（macOS / Linux 同步应用 0600 权限）；跨设备迁移或异地备份建议使用口令加密迁移包（.enc.json）。',
          'Portable mode stores config as plaintext JSON to stay movable across directories (0600 permissions applied on macOS/Linux). Use an encrypted migration bundle (.enc.json) for backups.',
        ),
      ),
      CredentialStorageMode.posixFilePermissions => (
        Icons.lock_outline_rounded,
        Colors.blueAccent,
        i18n.pick('POSIX 0600 文件权限', 'POSIX 0600 File Permissions'),
        i18n.pick(
          '本地配置文件保存在当前用户应用数据目录并收紧为 0600 权限（仅当前系统用户可读写）；跨设备迁移请优先使用口令加密迁移包（.enc.json）。',
          'Local configuration is stored in the user application support directory with 0600 permissions (owner read/write only). Prefer encrypted migration bundles (.enc.json) when transferring across devices.',
        ),
      ),
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(icon, size: 18, color: accent),
              Text(
                i18n.pick('本机凭据落盘保护：', 'Local Credential Protection:'),
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  badge,
                  style: TextStyle(color: accent, fontSize: 11.5, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(detail, style: TextStyle(color: muted, fontSize: 12, height: 1.4)),
          const SizedBox(height: 4),
          Text(
            i18n.pick(
              '边界说明：各节点托管的 Ed25519 身份私钥由上游核心独立落盘并受操作系统用户权限保护，不包含在 GUI 配置导出包内。',
              'Boundary: Managed Ed25519 identity private keys are stored separately by the core binary under OS user permissions and are not included in GUI config exports.',
            ),
            style: TextStyle(color: muted.withValues(alpha: 0.9), fontSize: 11.5, height: 1.35),
          ),
        ],
      ),
    );
  }
}
