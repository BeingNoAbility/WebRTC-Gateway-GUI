import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../../core/ui_scale.dart';
import '../../core/validators.dart';
import '../../models/agent_profile.dart';

class AgentAdvancedSection extends StatelessWidget {
  final ExpansibleController? controller;
  final bool readOnly;
  final double dialogContentWidth;
  final TunnelMode mode;
  final bool allowInsecureSignal;
  final bool insecureTarget;
  final bool forceRekey;
  final bool ephemeralIdentity;
  final TextEditingController identityKeyCtrl;
  final TextEditingController stateFileCtrl;
  final TextEditingController maxStreamsCtrl;
  final bool crossOriginIsolated;
  final bool iceMdns;
  final TextEditingController stunServersCtrl;
  final TextEditingController turnUrlCtrl;
  final TextEditingController turnUserCtrl;
  final TextEditingController turnPassCtrl;
  final bool showTurnPass;
  final String logLevel;
  final String logFormat;
  final TextEditingController customBinaryCtrl;

  final ValueChanged<bool> onAllowInsecureSignalChanged;
  final ValueChanged<bool> onForceRekeyChanged;
  final ValueChanged<bool> onEphemeralIdentityChanged;
  final VoidCallback onPickIdentityKey;
  final VoidCallback onPickStateFile;
  final ValueChanged<bool> onCrossOriginIsolatedChanged;
  final ValueChanged<bool> onIceMdnsChanged;
  final VoidCallback onToggleShowTurnPass;
  final ValueChanged<String> onLogLevelChanged;
  final ValueChanged<String> onLogFormatChanged;
  final VoidCallback onPickCustomBinary;

  const AgentAdvancedSection({
    super.key,
    this.controller,
    required this.readOnly,
    required this.dialogContentWidth,
    required this.mode,
    required this.allowInsecureSignal,
    required this.insecureTarget,
    required this.forceRekey,
    required this.ephemeralIdentity,
    required this.identityKeyCtrl,
    required this.stateFileCtrl,
    required this.maxStreamsCtrl,
    required this.crossOriginIsolated,
    required this.iceMdns,
    required this.stunServersCtrl,
    required this.turnUrlCtrl,
    required this.turnUserCtrl,
    required this.turnPassCtrl,
    required this.showTurnPass,
    required this.logLevel,
    required this.logFormat,
    required this.customBinaryCtrl,
    required this.onAllowInsecureSignalChanged,
    required this.onForceRekeyChanged,
    required this.onEphemeralIdentityChanged,
    required this.onPickIdentityKey,
    required this.onPickStateFile,
    required this.onCrossOriginIsolatedChanged,
    required this.onIceMdnsChanged,
    required this.onToggleShowTurnPass,
    required this.onLogLevelChanged,
    required this.onLogFormatChanged,
    required this.onPickCustomBinary,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(
          color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.6),
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          controller: controller,
          maintainState: true,
          initiallyExpanded: false,
          tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
          leading: Icon(Icons.tune_rounded, size: 18, color: Theme.of(context).colorScheme.primary),
          title: Text(
            i18n.pick(
              '高级配置（节点身份、并发隔离、STUN/TURN 与核心覆盖）',
              'Advanced Options (Identity, Isolation, STUN/TURN & Binary)',
            ),
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
          ),
          children: [
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(
                i18n.pick(
                  '允许信令密钥经非本机 ws:// 传输 (-allow-insecure-signal)',
                  'Allow Signal secret over remote ws:// (-allow-insecure-signal)',
                ),
              ),
              subtitle: Text(
                i18n.pick(
                  '仅用于隔离测试网络，密钥将明文传输',
                  'Isolated test networks only; secret is sent in cleartext',
                ),
              ),
              value: allowInsecureSignal,
              onChanged: readOnly ? null : (v) => onAllowInsecureSignalChanged(v ?? false),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(
                i18n.pick(
                  '强制轮换信令端绑定的 Ed25519 公钥 (-force-rekey)',
                  'Force rotate bound Ed25519 key on signal server (-force-rekey)',
                ),
              ),
              subtitle: Text(
                i18n.pick(
                  '需要配置集群密钥且信令端允许轮换，用于重装/更换节点密钥后覆盖旧绑定',
                  'Requires signal secret and server support; overwrites existing node key binding',
                ),
              ),
              value: forceRekey,
              onChanged: readOnly ? null : (v) => onForceRekeyChanged(v ?? false),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(
                i18n.pick(
                  '使用临时内存 Ed25519 身份 (-ephemeral-identity)',
                  'Use ephemeral in-memory Ed25519 identity (-ephemeral-identity)',
                ),
              ),
              subtitle: Text(
                i18n.pick(
                  '与 -identity-key 互斥；每次重启都会更换公钥指纹，不支持持久化分享链接',
                  'Mutually exclusive with -identity-key; breaks pinned links across restarts',
                ),
              ),
              value: ephemeralIdentity,
              onChanged: readOnly ? null : (v) => onEphemeralIdentityChanged(v ?? false),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: identityKeyCtrl,
                    enabled: !readOnly && !ephemeralIdentity,
                    decoration: InputDecoration(
                      labelText: i18n.pick('Ed25519 身份私钥路径', 'Ed25519 Identity Key'),
                      hintText: i18n.pick(
                        '留空自动在 GUI 数据目录生成并持久化',
                        'Empty auto-manages key in GUI data directory',
                      ),
                      helperText: i18n.pick(
                        '-identity-key · 持久化身份私钥文件路径',
                        '-identity-key · Persistent Ed25519 private key file path',
                      ),
                      helperMaxLines: 2,
                      border: const OutlineInputBorder(),
                      prefixIcon: const Icon(Icons.key_outlined),
                    ),
                    validator: (v) {
                      if (ephemeralIdentity) return null;
                      return GatewayValidators.validateLocalPathType(
                        v,
                        expectDirectory: false,
                        fieldLabelZh: '身份私钥路径',
                        fieldLabelEn: 'Identity key path',
                        i18n: i18n,
                      );
                    },
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: readOnly || ephemeralIdentity ? null : onPickIdentityKey,
                  child: Text(i18n.t('common_browse')),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: stateFileCtrl,
                    enabled: !readOnly,
                    decoration: InputDecoration(
                      labelText: i18n.pick('能力撤销状态文件', 'Capability State File'),
                      hintText: i18n.pick(
                        '留空自动使用 <identity-key>.state.json',
                        'Empty defaults to <identity-key>.state.json',
                      ),
                      helperText: i18n.pick(
                        '-state-file · 能力链接撤销状态文件路径',
                        '-state-file · Capability revocation state file path',
                      ),
                      helperMaxLines: 2,
                      border: const OutlineInputBorder(),
                      prefixIcon: const Icon(Icons.fact_check_outlined),
                    ),
                    validator: (v) => GatewayValidators.validateLocalPathType(
                      v,
                      expectDirectory: false,
                      fieldLabelZh: '能力状态文件路径',
                      fieldLabelEn: 'State file path',
                      i18n: i18n,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: readOnly ? null : onPickStateFile,
                  child: Text(i18n.t('common_browse')),
                ),
              ],
            ),
            if (allowInsecureSignal || (mode == TunnelMode.target && insecureTarget)) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.orange.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.gpp_maybe_outlined, color: Colors.orange, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        i18n.pick(
                          '明文信令可泄露集群密钥。跳过目标证书校验时，无法验证对方就是指定的服务。',
                          'Plaintext signaling can expose the cluster secret. Skipping target TLS verification prevents verifying the backend identity.',
                        ),
                        style: const TextStyle(fontSize: 11.5),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                i18n.pick('并发限制与浏览器隔离', 'Limits & Browser Isolation'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: maxStreamsCtrl,
              enabled: !readOnly,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: i18n.pick(
                  '最大并发流 (-max-streams)',
                  'Max Concurrent Streams (-max-streams)',
                ),
                border: const OutlineInputBorder(),
              ),
              validator: (value) {
                final count = int.tryParse(value?.trim() ?? '');
                return count == null || count < 1 || count > 16384
                    ? i18n.pick('请输入 1～16384', 'Enter 1–16384')
                    : null;
              },
            ),
            const SizedBox(height: 6),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(
                i18n.pick(
                  '请求跨源隔离 COOP/COEP (-cross-origin-isolated)',
                  'Request Cross-Origin Isolation (-cross-origin-isolated)',
                ),
              ),
              subtitle: Text(
                i18n.pick(
                  '为需要 SharedArrayBuffer / 多线程 WASM 的前端应用启用 Portal COOP+COEP',
                  'Enables Portal COOP/COEP for SharedArrayBuffer & threaded WASM apps',
                ),
              ),
              value: crossOriginIsolated,
              onChanged: readOnly ? null : (v) => onCrossOriginIsolatedChanged(v ?? false),
            ),
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                i18n.pick('网络穿越与 STUN/TURN', 'Network & ICE Traversal'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
            ),
            const SizedBox(height: 6),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(
                i18n.pick(
                  '通过 mDNS 混淆局域网/Docker/VPN 本机 ICE 候选 (-ice-mdns)',
                  'Obfuscate local host ICE candidates via mDNS (-ice-mdns)',
                ),
              ),
              subtitle: Text(
                i18n.pick(
                  '默认开启以隐藏内网 IP；仅在内网直连异常时关闭',
                  'Enabled by default to hide LAN/Docker/VPN IPs',
                ),
              ),
              value: iceMdns,
              onChanged: readOnly ? null : (v) => onIceMdnsChanged(v ?? true),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: stunServersCtrl,
              enabled: !readOnly,
              decoration: InputDecoration(
                labelText: i18n.pick('STUN 服务器列表', 'STUN Servers'),
                hintText: AgentProfile.defaultStunServers.join(','),
                helperText: i18n.pick(
                  '-stun-servers · 逗号分隔的 STUN 地址，填 none 可禁用（也可在“网络诊断”测速应用）',
                  '-stun-servers · Comma-separated STUN URIs, or "none" to disable',
                ),
                helperMaxLines: 2,
                border: const OutlineInputBorder(),
              ),
              validator: (v) => GatewayValidators.validateStunServers(v, i18n: i18n),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: turnUrlCtrl,
              enabled: !readOnly,
              decoration: InputDecoration(
                labelText: i18n.pick('TURN 中继地址', 'TURN Relay URL'),
                hintText: 'turn:relay.example.com:3478?transport=udp',
                helperText: i18n.pick(
                  '-turn-url · RFC 7065 中继地址（例如 turn:host:3478?transport=udp）',
                  '-turn-url · RFC 7065 relay URI (e.g. turn:host:3478?transport=udp)',
                ),
                helperMaxLines: 2,
                border: const OutlineInputBorder(),
              ),
              validator: (v) => GatewayValidators.validateTurnUrl(v, i18n: i18n),
            ),
            const SizedBox(height: 12),
            AdaptiveFieldRow(
              availableWidth: dialogContentWidth,
              children: [
                TextFormField(
                  controller: turnUserCtrl,
                  enabled: !readOnly,
                  decoration: InputDecoration(
                    labelText: i18n.pick('TURN 用户名', 'TURN Username'),
                    helperText: i18n.pick(
                      '-turn-user · 配置 TURN 地址时必填',
                      '-turn-user · Required when TURN URL is set',
                    ),
                    helperMaxLines: 2,
                    border: const OutlineInputBorder(),
                  ),
                  validator: (v) {
                    if (turnUrlCtrl.text.trim().isNotEmpty && (v ?? '').trim().isEmpty) {
                      return i18n.pick('配置 TURN 时须填写用户名', 'Required with TURN URL');
                    }
                    return null;
                  },
                ),
                TextFormField(
                  controller: turnPassCtrl,
                  enabled: !readOnly,
                  obscureText: !showTurnPass,
                  decoration: InputDecoration(
                    labelText: i18n.pick('TURN 凭证', 'TURN Credential'),
                    helperText: i18n.pick(
                      '-turn-pass · 配置 TURN 地址时必填',
                      '-turn-pass · Required when TURN URL is set',
                    ),
                    helperMaxLines: 2,
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: Icon(
                        showTurnPass ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                        size: 18,
                      ),
                      onPressed: onToggleShowTurnPass,
                    ),
                  ),
                  validator: (v) => GatewayValidators.validateSecretHygiene(
                    v,
                    fieldLabelZh: 'TURN 凭证',
                    fieldLabelEn: 'TURN password',
                    required: turnUrlCtrl.text.trim().isNotEmpty,
                    i18n: i18n,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                i18n.pick('日志输出（v5.1+ 核心生效）', 'Logging (v5.1+ core)'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
            ),
            const SizedBox(height: 4),
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(i18n.pick('日志级别 (-log-level)', 'Log Level (-log-level)')),
              subtitle: Text(
                i18n.pick(
                  '仅对 v5.1+ 核心生效，v5.0.x 核心自动忽略',
                  'Applies to v5.1+ cores; ignored on v5.0.x',
                ),
              ),
              trailing: DropdownButton<String>(
                value: GatewayValidators.normalizeLogLevel(logLevel),
                underline: const SizedBox(),
                items: const [
                  DropdownMenuItem(value: 'debug', child: Text('debug')),
                  DropdownMenuItem(value: 'info', child: Text('info')),
                  DropdownMenuItem(value: 'warn', child: Text('warn')),
                  DropdownMenuItem(value: 'error', child: Text('error')),
                ],
                onChanged: readOnly
                    ? null
                    : (v) {
                        if (v != null) onLogLevelChanged(v);
                      },
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(i18n.pick('日志格式 (-log-format)', 'Log Format (-log-format)')),
              subtitle: Text(
                i18n.pick(
                  'text 便于阅读，json 便于机器检索（仅 v5.1+ 核心生效）',
                  'text for readability or json for structured parsing (v5.1+)',
                ),
              ),
              trailing: DropdownButton<String>(
                value: GatewayValidators.normalizeLogFormat(logFormat),
                underline: const SizedBox(),
                items: const [
                  DropdownMenuItem(value: 'text', child: Text('text')),
                  DropdownMenuItem(value: 'json', child: Text('json')),
                ],
                onChanged: readOnly
                    ? null
                    : (v) {
                        if (v != null) onLogFormatChanged(v);
                      },
              ),
            ),
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                i18n.pick('专属核心覆盖', 'Custom Binary Override'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: customBinaryCtrl,
                    enabled: !readOnly,
                    decoration: InputDecoration(
                      labelText: i18n.pick('专属 agent 核心路径', 'Custom Agent Binary'),
                      helperText: i18n.pick(
                        '可选，指定专属 agent 可执行文件（留空使用全局配置）',
                        'Optional per-node agent executable (leave blank for global)',
                      ),
                      helperMaxLines: 2,
                      border: const OutlineInputBorder(),
                      prefixIcon: const Icon(Icons.terminal_rounded),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: readOnly ? null : onPickCustomBinary,
                  child: Text(i18n.t('common_browse')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
