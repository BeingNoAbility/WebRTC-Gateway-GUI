import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../../core/ui_scale.dart';
import '../../core/validators.dart';
import '../../models/agent_profile.dart';
import '../../services/diagnostic_service.dart';

class AgentIdentitySection extends StatelessWidget {
  final bool readOnly;
  final double dialogContentWidth;
  final String profileId;
  final List<AgentProfile> existingProfiles;
  final TextEditingController nameCtrl;
  final TextEditingController nodeIdCtrl;
  final bool autoStart;
  final bool autoRestart;
  final ValueChanged<bool> onAutoStartChanged;
  final ValueChanged<bool> onAutoRestartChanged;

  const AgentIdentitySection({
    super.key,
    required this.readOnly,
    required this.dialogContentWidth,
    required this.profileId,
    required this.existingProfiles,
    required this.nameCtrl,
    required this.nodeIdCtrl,
    required this.autoStart,
    required this.autoRestart,
    required this.onAutoStartChanged,
    required this.onAutoRestartChanged,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (readOnly)
          Container(
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: cs.primaryContainer.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(Icons.info_outline, size: 17, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    i18n.pick(
                      '该节点正在运行，当前为只读模式（可查看和复制密码）；如需修改配置请先停止节点。',
                      'This node is running (read-only view; passwords can be revealed/copied). Stop the node to edit.',
                    ),
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ),
        Text(
          i18n.pick('1. 基础标识', '1. Basic Identity'),
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
        ),
        const SizedBox(height: 8),
        AdaptiveFieldRow(
          availableWidth: dialogContentWidth,
          children: [
            TextFormField(
              controller: nameCtrl,
              enabled: !readOnly,
              decoration: InputDecoration(
                labelText: i18n.pick('节点友好名称', 'Display Name'),
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.label_outline),
              ),
              validator: (v) => (v == null || v.trim().isEmpty)
                  ? i18n.pick('请输入名称', 'Please enter a name')
                  : null,
            ),
            TextFormField(
              controller: nodeIdCtrl,
              enabled: !readOnly,
              decoration: InputDecoration(
                labelText: i18n.pick('Node ID (唯一标识 -id)', 'Node ID (-id)'),
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.fingerprint),
              ),
              validator: (v) {
                final err = GatewayValidators.validateNodeId(v, i18n: i18n);
                if (err != null) return err;
                final norm = GatewayValidators.normalizeNodeId(v!);
                final duplicate = existingProfiles.any(
                  (other) => other.id != profileId && other.nodeId.toLowerCase() == norm,
                );
                if (duplicate) {
                  return i18n.pick('该 Node ID 已被其他节点占用，请更换', 'Duplicate Node ID already exists');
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
          title: Text(i18n.pick('随软件启动自动运行该节点', 'Auto-start this node on app launch')),
          value: autoStart,
          onChanged: readOnly ? null : (v) => onAutoStartChanged(v ?? false),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(
            i18n.pick(
              '异常退出自动退避重启（最多 5 次）',
              'Auto-restart with exponential backoff on crash (up to 5x)',
            ),
          ),
          subtitle: Text(
            i18n.pick(
              '适合 NAS / 长期无人值守挂载，按 3s / 6s / 15s / 30s / 60s 退避重试',
              'Retries after 3s, 6s, 15s, 30s, 60s on unexpected non-zero exit',
            ),
          ),
          value: autoRestart,
          onChanged: readOnly ? null : (v) => onAutoRestartChanged(v ?? false),
        ),
      ],
    );
  }
}

class AgentSecuritySection extends StatelessWidget {
  final bool readOnly;
  final double dialogContentWidth;
  final TextEditingController signalUrlCtrl;
  final TextEditingController portalUrlCtrl;
  final TextEditingController signalSecretCtrl;
  final TextEditingController accessSecretCtrl;
  final bool showSignalSecret;
  final bool showAccessSecret;
  final bool allowPublic;
  final bool probingSignal;
  final SignalProbeResult? signalProbe;
  final VoidCallback onProbeSignal;
  final void Function(String value, String label) onCopyField;
  final VoidCallback onToggleShowSignalSecret;
  final VoidCallback onToggleShowAccessSecret;
  final VoidCallback onAccessSecretChanged;
  final VoidCallback onGenerateVisitorPassword;
  final ValueChanged<bool> onAllowPublicChanged;

  const AgentSecuritySection({
    super.key,
    required this.readOnly,
    required this.dialogContentWidth,
    required this.signalUrlCtrl,
    required this.portalUrlCtrl,
    required this.signalSecretCtrl,
    required this.accessSecretCtrl,
    required this.showSignalSecret,
    required this.showAccessSecret,
    required this.allowPublic,
    required this.probingSignal,
    required this.signalProbe,
    required this.onProbeSignal,
    required this.onCopyField,
    required this.onToggleShowSignalSecret,
    required this.onToggleShowAccessSecret,
    required this.onAccessSecretChanged,
    required this.onGenerateVisitorPassword,
    required this.onAllowPublicChanged,
  });

  Widget _buildPublicWarningCard(AppI18n i18n) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Material(
        color: Colors.amber.withValues(alpha: 0.14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: Colors.amber.shade700.withValues(alpha: 0.5)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: Colors.amber.shade800, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      i18n.pick(
                        '安全警告：当前未设置访客访问密码 (-access-secret)',
                        'Security Warning: No Visitor Password Set',
                      ),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Colors.amber.shade900,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  if (!readOnly)
                    TextButton.icon(
                      onPressed: onGenerateVisitorPassword,
                      icon: const Icon(Icons.lock_rounded, size: 15),
                      label: Text(i18n.pick('一键设密码', 'Set Password')),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                i18n.pick(
                  '公开免密模式下，任何获取链接或猜出 Node ID 的访客均可直接访问该节点暴露的服务/文件。普通用户建议点击上方“一键设密码”，然后通过“分享”生成免输密码的限时链接。',
                  'In public mode, anyone knowing the link or Node ID can access your exposed service/files directly.',
                ),
                style: const TextStyle(fontSize: 11.5),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  i18n.pick(
                    '我已了解安全风险，确认允许公开免密访问 (-allow-public)',
                    'I understand the risks and allow public unauthenticated access (-allow-public)',
                  ),
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                value: allowPublic,
                onChanged: readOnly ? null : (v) => onAllowPublicChanged(v ?? false),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final cs = Theme.of(context).colorScheme;
    final isPublicNoPassword = accessSecretCtrl.text.trim().isEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          i18n.pick('3. 信令连接与访问安全', '3. Signaling, Security & Identity'),
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
        ),
        const SizedBox(height: 8),
        AdaptiveFieldRow(
          availableWidth: dialogContentWidth,
          flexes: const [3, 2],
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: signalUrlCtrl,
                        enabled: !readOnly,
                        decoration: InputDecoration(
                          labelText: i18n.pick('信令服务地址 (-signal)', 'Signaling URL (-signal)'),
                          hintText: 'wss://portal.example.com/ws',
                          border: const OutlineInputBorder(),
                          prefixIcon: const Icon(Icons.hub_outlined),
                        ),
                        validator: (v) {
                          final text = v?.trim() ?? '';
                          if (text.isEmpty) {
                            return i18n.pick('请输入信令 URL', 'Signaling URL is required');
                          }
                          final uri = Uri.tryParse(text);
                          if (uri == null ||
                              (uri.scheme != 'ws' && uri.scheme != 'wss') ||
                              uri.host.isEmpty) {
                            return i18n.pick(
                              '信令地址必须以 ws:// 或 wss:// 开头',
                              'Must start with ws:// or wss://',
                            );
                          }
                          return null;
                        },
                      ),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      height: 52,
                      child: IconButton.outlined(
                        tooltip: i18n.pick('测试信令连通性', 'Probe Signal'),
                        onPressed: probingSignal ? null : onProbeSignal,
                        icon: probingSignal
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.network_check_rounded, size: 18),
                      ),
                    ),
                  ],
                ),
                if (signalProbe != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    signalProbe!.reachable
                        ? '✓ ${signalProbe!.detail}'
                        : '✗ ${signalProbe!.detail}',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: signalProbe!.reachable ? Colors.green : cs.error,
                    ),
                  ),
                ],
              ],
            ),
            TextFormField(
              controller: portalUrlCtrl,
              enabled: !readOnly,
              decoration: InputDecoration(
                labelText: i18n.pick('Web 门户源地址 (-portal-url)', 'Portal Origin (-portal-url)'),
                hintText: 'https://portal.example.com',
                helperText: i18n.pick(
                  '可选纯源地址（不含路径），留空自动推导',
                  'Optional pure origin (no path); inferred if blank',
                ),
                border: const OutlineInputBorder(),
              ),
              validator: (v) => GatewayValidators.validatePortalUrl(v, i18n: i18n),
            ),
          ],
        ),
        const SizedBox(height: 12),
        AdaptiveFieldRow(
          availableWidth: dialogContentWidth,
          children: [
            TextFormField(
              controller: signalSecretCtrl,
              readOnly: readOnly,
              obscureText: !showSignalSecret,
              validator: (v) => GatewayValidators.validateSecretHygiene(
                v,
                fieldLabelZh: '集群准入密钥',
                fieldLabelEn: 'Cluster secret',
                minUtf8Bytes: (v ?? '').isNotEmpty ? GatewayValidators.minSignalSecretBytes : 0,
                i18n: i18n,
              ),
              decoration: InputDecoration(
                labelText: i18n.pick('集群准入密钥 (-signal-secret)', 'Cluster Secret (-signal-secret)'),
                helperText: i18n.pick('控制面鉴权，防未授权节点入群', 'Control-plane cluster auth'),
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.vpn_key_outlined),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (readOnly && signalSecretCtrl.text.isNotEmpty)
                      IconButton(
                        tooltip: i18n.t('common_copy'),
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        onPressed: () =>
                            onCopyField(signalSecretCtrl.text, i18n.pick('集群密钥', 'cluster secret')),
                      ),
                    IconButton(
                      tooltip: i18n.pick('显示/隐藏', 'Show/Hide'),
                      icon: Icon(
                        showSignalSecret
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                      onPressed: onToggleShowSignalSecret,
                    ),
                  ],
                ),
              ),
            ),
            TextFormField(
              controller: accessSecretCtrl,
              readOnly: readOnly,
              obscureText: !showAccessSecret,
              onChanged: (_) => onAccessSecretChanged(),
              validator: (v) => GatewayValidators.validateSecretHygiene(
                v,
                fieldLabelZh: '访客访问密码',
                fieldLabelEn: 'Visitor password',
                i18n: i18n,
              ),
              decoration: InputDecoration(
                labelText: i18n.pick(
                  '访客访问密码 (-access-secret)',
                  'Visitor Password (-access-secret)',
                ),
                helperText: i18n.pick(
                  '强烈建议设置（≥6 位），可配合分享弹窗生成免密限时链接',
                  'Strongly recommended (>=6 chars) for safety',
                ),
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.lock_person_outlined),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (readOnly && accessSecretCtrl.text.isNotEmpty)
                      IconButton(
                        tooltip: i18n.t('common_copy'),
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        onPressed: () => onCopyField(
                          accessSecretCtrl.text,
                          i18n.pick('访客密码', 'visitor password'),
                        ),
                      ),
                    if (!readOnly)
                      IconButton(
                        tooltip: i18n.pick('生成随机强密码', 'Generate Random Password'),
                        icon: const Icon(Icons.casino_outlined, size: 19),
                        onPressed: onGenerateVisitorPassword,
                      ),
                    IconButton(
                      tooltip: i18n.pick('显示/隐藏', 'Show/Hide'),
                      icon: Icon(
                        showAccessSecret
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                      onPressed: onToggleShowAccessSecret,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (isPublicNoPassword) _buildPublicWarningCard(i18n),
      ],
    );
  }
}
