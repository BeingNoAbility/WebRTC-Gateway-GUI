import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../../core/ui_scale.dart';
import '../../core/validators.dart';
import '../../models/agent_profile.dart';
import '../../services/diagnostic_service.dart';

class AgentModeSection extends StatelessWidget {
  final bool readOnly;
  final double dialogContentWidth;
  final TunnelMode mode;
  final bool isHttpsTarget;
  final TextEditingController targetCtrl;
  final TextEditingController upstreamHostCtrl;
  final TextEditingController proxyCtrl;
  final TextEditingController sniCtrl;
  final TextEditingController dirPathCtrl;
  final TextEditingController filePathCtrl;
  final bool insecureTarget;
  final bool hideDotfiles;
  final bool followSymlinks;
  final bool fileInlineActive;
  final bool probingTarget;
  final TargetProbeResult? targetProbe;
  final ValueChanged<TunnelMode> onModeChanged;
  final VoidCallback onTargetTextChanged;
  final VoidCallback onProbeTarget;
  final ValueChanged<String> onSelectPresetTarget;
  final ValueChanged<bool> onInsecureTargetChanged;
  final VoidCallback onPickDirectory;
  final VoidCallback onPickFile;
  final ValueChanged<bool> onHideDotfilesChanged;
  final ValueChanged<bool> onFollowSymlinksChanged;
  final ValueChanged<bool> onFileInlineActiveChanged;

  const AgentModeSection({
    super.key,
    required this.readOnly,
    required this.dialogContentWidth,
    required this.mode,
    required this.isHttpsTarget,
    required this.targetCtrl,
    required this.upstreamHostCtrl,
    required this.proxyCtrl,
    required this.sniCtrl,
    required this.dirPathCtrl,
    required this.filePathCtrl,
    required this.insecureTarget,
    required this.hideDotfiles,
    required this.followSymlinks,
    required this.fileInlineActive,
    required this.probingTarget,
    required this.targetProbe,
    required this.onModeChanged,
    required this.onTargetTextChanged,
    required this.onProbeTarget,
    required this.onSelectPresetTarget,
    required this.onInsecureTargetChanged,
    required this.onPickDirectory,
    required this.onPickFile,
    required this.onHideDotfilesChanged,
    required this.onFollowSymlinksChanged,
    required this.onFileInlineActiveChanged,
  });

  Widget _buildTargetFields(AppI18n i18n, ColorScheme cs) {
    final muted = cs.onSurfaceVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextFormField(
                controller: targetCtrl,
                enabled: !readOnly,
                onChanged: (_) => onTargetTextChanged(),
                decoration: InputDecoration(
                  labelText: i18n.pick('本地目标 URL (-target)', 'Target URL (-target)'),
                  hintText: 'http://127.0.0.1:8080',
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.link_rounded),
                ),
                validator: (v) => GatewayValidators.validateTargetUrl(v, i18n: i18n),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 52,
              child: OutlinedButton.icon(
                onPressed: probingTarget ? null : onProbeTarget,
                icon: probingTarget
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.bolt_rounded, size: 17),
                label: Text(i18n.pick('测试', 'Test')),
              ),
            ),
          ],
        ),
        if (targetProbe != null) ...[
          const SizedBox(height: 6),
          Text(
            targetProbe!.reachable
                ? i18n.pick(
                    '✓ 本地服务可达：${targetProbe!.detail}',
                    '✓ Local target reachable: ${targetProbe!.detail}',
                  )
                : i18n.pick(
                    '✗ 探测失败：${targetProbe!.detail}',
                    '✗ Probe failed: ${targetProbe!.detail}',
                  ),
            style: TextStyle(fontSize: 12, color: targetProbe!.reachable ? Colors.green : cs.error),
          ),
        ],
        if (!readOnly) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(i18n.pick('常用预设: ', 'Presets: '), style: TextStyle(fontSize: 12, color: muted)),
              for (final preset in [
                ('Ollama (11434)', 'http://127.0.0.1:11434'),
                ('ComfyUI (8188)', 'http://127.0.0.1:8188'),
                ('Jellyfin (8096)', 'http://127.0.0.1:8096'),
                (i18n.pick('群晖 NAS (5000)', 'Synology NAS (5000)'), 'http://127.0.0.1:5000'),
                (i18n.pick('前端 Dev (3000)', 'Frontend Dev (3000)'), 'http://127.0.0.1:3000'),
              ])
                ActionChip(
                  label: Text(preset.$1, style: const TextStyle(fontSize: 11)),
                  onPressed: () => onSelectPresetTarget(preset.$2),
                ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        TextFormField(
          controller: upstreamHostCtrl,
          enabled: !readOnly,
          decoration: InputDecoration(
            labelText: i18n.pick(
              '上游 Host 请求头覆盖 (-upstream-host)',
              'Upstream Host Override (-upstream-host)',
            ),
            hintText: 'app.internal.example',
            helperText: i18n.pick(
              '可选，用于本地 Nginx/Caddy 虚拟主机（RFC 9110 host[:port]，不含协议和路径）',
              'Optional RFC 9110 host[:port] override for local virtual hosts',
            ),
            helperMaxLines: 2,
            border: const OutlineInputBorder(),
            prefixIcon: const Icon(Icons.dns_outlined),
          ),
          validator: (v) => GatewayValidators.validateHostPort(
            v,
            fieldLabelZh: '上游 Host',
            fieldLabelEn: 'Upstream Host',
            i18n: i18n,
          ),
        ),
        const SizedBox(height: 12),
        AdaptiveFieldRow(
          availableWidth: dialogContentWidth,
          children: [
            TextFormField(
              controller: proxyCtrl,
              enabled: !readOnly,
              decoration: InputDecoration(
                labelText: i18n.pick('目标出站代理', 'Outbound Proxy'),
                hintText: 'socks5://127.0.0.1:1080',
                helperText: i18n.pick(
                  '-proxy · 例如 socks5://127.0.0.1:1080',
                  '-proxy · e.g. socks5://127.0.0.1:1080',
                ),
                helperMaxLines: 2,
                border: const OutlineInputBorder(),
              ),
              validator: (v) => GatewayValidators.validateProxyUrl(v, i18n: i18n),
            ),
            TextFormField(
              controller: sniCtrl,
              enabled: !readOnly,
              decoration: InputDecoration(
                labelText: i18n.pick('目标 TLS SNI', 'Target TLS SNI'),
                hintText: 'app.internal.example',
                helperText: i18n.pick(
                  '-sni · 仅限 https:// 目标纯主机名（不含端口）',
                  '-sni · DNS hostname for https:// targets only (no port)',
                ),
                helperMaxLines: 2,
                border: const OutlineInputBorder(),
              ),
              validator: (v) {
                final err = GatewayValidators.validateSni(v, i18n: i18n);
                if (err != null) return err;
                if ((v ?? '').trim().isNotEmpty && !isHttpsTarget) {
                  return i18n.pick(
                    '-sni 仅适用于 https:// 目标地址',
                    '-sni is only valid for https:// targets',
                  );
                }
                return null;
              },
            ),
          ],
        ),
        const SizedBox(height: 6),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(
            i18n.pick('信任目标服务自签证书 (-insecure-target)', 'Skip Target TLS Verify (-insecure-target)'),
          ),
          subtitle: Text(
            !isHttpsTarget && insecureTarget
                ? i18n.pick(
                    '错误：-insecure-target 仅适用于 https:// 目标，请取消勾选或改用 https://',
                    'Invalid: -insecure-target is only valid for https:// targets',
                  )
                : i18n.pick(
                    '反代局域网自签 HTTPS 服务（如 TrueNAS/PVE/路由器）时开启',
                    'For self-signed LAN HTTPS backends',
                  ),
            style: !isHttpsTarget && insecureTarget ? TextStyle(color: cs.error) : null,
          ),
          value: insecureTarget,
          onChanged: readOnly ? null : (v) => onInsecureTargetChanged(v ?? false),
        ),
      ],
    );
  }

  Widget _buildStaticFields(AppI18n i18n) {
    final isDirMode = mode == TunnelMode.dir;
    final showHideDotfiles = isDirMode || !hideDotfiles;
    final showFollowSymlinks = isDirMode || followSymlinks;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isDirMode)
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: dirPathCtrl,
                  enabled: !readOnly,
                  decoration: InputDecoration(
                    labelText: i18n.pick('静态目录路径 (-dir)', 'Directory Path (-dir)'),
                    border: const OutlineInputBorder(),
                    prefixIcon: const Icon(Icons.folder_shared_outlined),
                  ),
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) {
                      return i18n.pick('请选择目录', 'Please select a directory');
                    }
                    return GatewayValidators.validateLocalPathType(
                      v,
                      expectDirectory: true,
                      fieldLabelZh: '静态目录路径',
                      fieldLabelEn: 'Directory path',
                      i18n: i18n,
                    );
                  },
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                onPressed: readOnly ? null : onPickDirectory,
                icon: const Icon(Icons.folder_open),
                label: Text(i18n.t('common_browse')),
              ),
            ],
          )
        else
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: filePathCtrl,
                  enabled: !readOnly,
                  decoration: InputDecoration(
                    labelText: i18n.pick('单文件路径 (-file)', 'File Path (-file)'),
                    border: const OutlineInputBorder(),
                    prefixIcon: const Icon(Icons.file_present_outlined),
                  ),
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) {
                      return i18n.pick('请选择文件', 'Please select a file');
                    }
                    return GatewayValidators.validateLocalPathType(
                      v,
                      expectDirectory: false,
                      fieldLabelZh: '单文件路径',
                      fieldLabelEn: 'File path',
                      i18n: i18n,
                    );
                  },
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                onPressed: readOnly ? null : onPickFile,
                icon: const Icon(Icons.file_open),
                label: Text(i18n.t('common_select')),
              ),
            ],
          ),
        const SizedBox(height: 8),
        if (showHideDotfiles)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(
              isDirMode
                  ? i18n.pick(
                      '隐藏点文件及指向点文件的符号链接 (-hide-dotfiles)',
                      'Hide dotfiles & dotfile symlinks (-hide-dotfiles)',
                    )
                  : i18n.pick(
                      '隐藏指向点文件的符号链接 (-hide-dotfiles)',
                      'Hide dotfile symlink targets (-hide-dotfiles)',
                    ),
            ),
            subtitle: Text(
              isDirMode
                  ? i18n.pick(
                      '默认开启，防止意外暴露 .git / .env 等隐藏文件',
                      'Enabled by default to protect hidden files like .git or .env',
                    )
                  : i18n.pick(
                      '当前单文件配置显式关闭了默认隐藏点文件策略；勾选可恢复默认安全行为',
                      'Imported single-file config disabled dotfile hiding; check to restore Fail-Closed default',
                    ),
            ),
            value: hideDotfiles,
            onChanged: readOnly ? null : (v) => onHideDotfilesChanged(v ?? true),
          ),
        if (showFollowSymlinks)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(
              isDirMode
                  ? i18n.pick(
                      '允许跟随根目录内的符号链接 (-follow-symlinks)',
                      'Follow in-root symlinks (-follow-symlinks)',
                    )
                  : i18n.pick(
                      '允许跟随符号链接（所选单文件为软链接时生效）(-follow-symlinks)',
                      'Follow symlinks when selected file is a symlink (-follow-symlinks)',
                    ),
            ),
            subtitle: Text(
              isDirMode
                  ? i18n.pick(
                      '默认关闭（Fail-Closed O_NOFOLLOW）',
                      'Disabled by default (Fail-Closed O_NOFOLLOW)',
                    )
                  : i18n.pick(
                      '当前单文件配置显式启用了符号链接跟随；取消勾选可恢复默认 Fail-Closed (O_NOFOLLOW)',
                      'Imported single-file config enabled symlink following; uncheck to restore Fail-Closed O_NOFOLLOW',
                    ),
            ),
            value: followSymlinks,
            onChanged: readOnly ? null : (v) => onFollowSymlinksChanged(v ?? false),
          ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(
            i18n.pick(
              '允许静态文件执行内联脚本 (-file-inline-active)',
              'Allow inline scripts on static files (-file-inline-active)',
            ),
          ),
          subtitle: Text(
            i18n.pick(
              '关闭默认的 CSP: sandbox，仅对完全受信任的静态前端应用开启',
              'Disables default CSP: sandbox; enable only for trusted static apps',
            ),
          ),
          value: fileInlineActive,
          onChanged: readOnly ? null : (v) => onFileInlineActiveChanged(v ?? false),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          i18n.pick('2. 穿透工作模式', '2. Tunnel Mode'),
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
        ),
        const SizedBox(height: 8),
        SegmentedButton<TunnelMode>(
          segments: [
            ButtonSegment(
              value: TunnelMode.target,
              label: Text(i18n.pick('本地服务反代 (-target)', 'Reverse Proxy (-target)')),
              icon: const Icon(Icons.http_rounded),
            ),
            ButtonSegment(
              value: TunnelMode.dir,
              label: Text(i18n.pick('静态目录托管 (-dir)', 'Static Dir (-dir)')),
              icon: const Icon(Icons.folder_outlined),
            ),
            ButtonSegment(
              value: TunnelMode.file,
              label: Text(i18n.pick('单文件直传 (-file)', 'Single File (-file)')),
              icon: const Icon(Icons.insert_drive_file_outlined),
            ),
          ],
          selected: {mode},
          onSelectionChanged: readOnly ? null : (set) => onModeChanged(set.first),
        ),
        const SizedBox(height: 12),
        if (mode == TunnelMode.target) _buildTargetFields(i18n, cs) else _buildStaticFields(i18n),
      ],
    );
  }
}
