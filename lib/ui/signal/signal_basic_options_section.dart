import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../../core/ui_scale.dart';
import '../../core/validators.dart';

class SignalBasicOptionsSection extends StatelessWidget {
  final bool busy;
  final bool hasUnsavedChanges;
  final bool autoStart;
  final bool allowAnonymousAgents;
  final bool showSignalSecret;
  final TextEditingController addrCtrl;
  final TextEditingController metricsCtrl;
  final TextEditingController signalSecretCtrl;
  final TextEditingController staticCtrl;
  final ValueChanged<bool> onAutoStartChanged;
  final VoidCallback onScheduleSync;
  final VoidCallback onSignalSecretChanged;
  final VoidCallback onGenerateSecret;
  final VoidCallback onToggleShowSecret;
  final VoidCallback onPickStaticDir;

  const SignalBasicOptionsSection({
    super.key,
    required this.busy,
    required this.hasUnsavedChanges,
    required this.autoStart,
    required this.allowAnonymousAgents,
    required this.showSignalSecret,
    required this.addrCtrl,
    required this.metricsCtrl,
    required this.signalSecretCtrl,
    required this.staticCtrl,
    required this.onAutoStartChanged,
    required this.onScheduleSync,
    required this.onSignalSecretChanged,
    required this.onGenerateSecret,
    required this.onToggleShowSecret,
    required this.onPickStaticDir,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.tune_rounded, color: Color(0xFF6366F1)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                i18n.pick('信令服务参数配置', 'Signal Server Options'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (hasUnsavedChanges) ...[
              const SizedBox(width: 8),
              Text(
                i18n.pick('自动保存中...', 'Saving...'),
                style: TextStyle(fontSize: 11.5, color: muted),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(i18n.pick('随软件启动自动拉起本地信令服务', 'Auto-start local signal server on launch')),
          value: autoStart,
          onChanged: busy ? null : (v) => onAutoStartChanged(v ?? false),
        ),
        const SizedBox(height: 12),
        Text(
          i18n.pick('基础服务与安全配置', 'Server & Network'),
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
        ),
        const SizedBox(height: 8),
        AdaptiveFieldRow(
          children: [
            TextFormField(
              controller: addrCtrl,
              enabled: !busy,
              decoration: InputDecoration(
                labelText: i18n.pick('HTTP/WS 监听地址 (-addr)', 'Listen Address (-addr)'),
                hintText: i18n.pick(
                  '127.0.0.1:8888 或 0.0.0.0:8888',
                  '127.0.0.1:8888 or 0.0.0.0:8888',
                ),
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.settings_input_component_rounded),
              ),
              validator: (v) {
                final parsed = GatewayValidators.parseListenAddr(v ?? '');
                if (parsed == null || parsed.port == 0) {
                  return i18n.pick(
                    '须为有效固定端口（如 127.0.0.1:8888）',
                    'Enter a valid host:port (e.g. 127.0.0.1:8888)',
                  );
                }
                if (metricsCtrl.text.trim().isNotEmpty &&
                    GatewayValidators.listenAddrsConflict(v ?? '', metricsCtrl.text)) {
                  return i18n.pick('监听地址与指标端口冲突', 'Listen address conflicts with metrics address');
                }
                return null;
              },
              onChanged: (_) => onScheduleSync(),
            ),
            TextFormField(
              controller: metricsCtrl,
              enabled: !busy,
              decoration: InputDecoration(
                labelText: i18n.pick(
                  'Prometheus 指标地址 (-metrics-addr)',
                  'Metrics Addr (-metrics-addr)',
                ),
                hintText: '127.0.0.1:9090',
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.analytics_outlined),
              ),
              validator: (v) {
                final raw = (v ?? '').trim();
                if (raw.isEmpty) return null;
                if (GatewayValidators.parseListenAddr(raw) == null) {
                  return i18n.pick(
                    '须为本机地址，如 127.0.0.1:9090',
                    'Expected loopback address, e.g. 127.0.0.1:9090',
                  );
                }
                if (GatewayValidators.listenAddrsConflict(addrCtrl.text, raw)) {
                  return i18n.pick('与信令监听地址端口冲突', 'Conflicts with signal listen port');
                }
                return null;
              },
              onChanged: (_) => onScheduleSync(),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: signalSecretCtrl,
          enabled: !busy,
          obscureText: !showSignalSecret,
          validator: (v) {
            if (allowAnonymousAgents && (v ?? '').isNotEmpty) {
              return i18n.pick(
                '启用匿名节点注册时不能同时配置集群密钥',
                'Cannot be combined with -allow-anonymous-agents',
              );
            }
            return GatewayValidators.validateSecretHygiene(
              v,
              fieldLabelZh: '集群密钥',
              fieldLabelEn: 'Cluster secret',
              minUtf8Bytes: (v ?? '').isNotEmpty ? GatewayValidators.minSignalSecretBytes : 0,
              i18n: i18n,
            );
          },
          onChanged: (_) => onSignalSecretChanged(),
          decoration: InputDecoration(
            labelText: i18n.pick(
              '集群准入预共享密钥 (-signal-secret)',
              'Cluster Pre-Shared Secret (-signal-secret)',
            ),
            helperText: i18n.pick(
              '至少 16 字节（无首尾空白）；连接的 Agent 必须匹配此密钥才允许注册',
              'At least 16 bytes (no outer whitespace); Agents must match to register',
            ),
            border: const OutlineInputBorder(),
            prefixIcon: const Icon(Icons.key_rounded),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!busy)
                  IconButton(
                    tooltip: i18n.pick('生成随机集群密钥', 'Generate Random Secret'),
                    icon: const Icon(Icons.casino_outlined, size: 19),
                    onPressed: onGenerateSecret,
                  ),
                IconButton(
                  icon: Icon(
                    showSignalSecret ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                  ),
                  onPressed: onToggleShowSecret,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextFormField(
                controller: staticCtrl,
                enabled: !busy,
                decoration: InputDecoration(
                  labelText: i18n.pick('外部 Web 静态目录 (-static)', 'Static Portal Dir (-static)'),
                  hintText: i18n.pick('留空使用内置嵌入式 Web 门户控制台', 'Empty uses built-in Web Portal'),
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.folder_copy_outlined),
                ),
                validator: (v) => GatewayValidators.validateLocalPathType(
                  v,
                  expectDirectory: true,
                  fieldLabelZh: '外部 Web 静态目录',
                  fieldLabelEn: 'Static portal dir',
                  i18n: i18n,
                ),
                onChanged: (_) => onScheduleSync(),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: busy ? null : onPickStaticDir,
              child: Text(i18n.t('common_browse')),
            ),
          ],
        ),
      ],
    );
  }
}
