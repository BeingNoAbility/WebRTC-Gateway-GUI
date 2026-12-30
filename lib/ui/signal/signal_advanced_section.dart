import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../../core/ui_scale.dart';
import '../../core/validators.dart';

class SignalAdvancedSection extends StatelessWidget {
  final ExpansibleController? controller;
  final bool busy;
  final bool tlsAuto;
  final TextEditingController tlsCertCtrl;
  final TextEditingController tlsKeyCtrl;
  final TextEditingController nodeSecretsFileCtrl;
  final TextEditingController boundKeysFileCtrl;
  final bool? allowForceRekey;
  final bool allowAnonymousAgents;
  final bool dev;
  final TextEditingController portalOriginCtrl;
  final TextEditingController sandboxOriginCtrl;
  final bool allowSameSiteSandbox;
  final bool allowAllOrigins;
  final TextEditingController maxIpConnsCtrl;
  final TextEditingController maxIpMsgsCtrl;
  final TextEditingController trustedProxiesCtrl;
  final TextEditingController clientIpHeaderCtrl;
  final String logLevel;
  final String logFormat;

  final ValueChanged<bool> onTlsAutoChanged;
  final VoidCallback onPickCert;
  final VoidCallback onPickKey;
  final VoidCallback onPickNodeSecretsFile;
  final VoidCallback onPickBoundKeysFile;
  final ValueChanged<bool?> onAllowForceRekeyChanged;
  final ValueChanged<bool> onAllowAnonymousAgentsChanged;
  final ValueChanged<bool> onDevChanged;
  final ValueChanged<bool> onAllowSameSiteSandboxChanged;
  final ValueChanged<bool> onAllowAllOriginsChanged;
  final ValueChanged<String> onLogLevelChanged;
  final ValueChanged<String> onLogFormatChanged;
  final VoidCallback onTextFieldChanged;

  const SignalAdvancedSection({
    super.key,
    this.controller,
    required this.busy,
    required this.tlsAuto,
    required this.tlsCertCtrl,
    required this.tlsKeyCtrl,
    required this.nodeSecretsFileCtrl,
    required this.boundKeysFileCtrl,
    required this.allowForceRekey,
    required this.allowAnonymousAgents,
    required this.dev,
    required this.portalOriginCtrl,
    required this.sandboxOriginCtrl,
    required this.allowSameSiteSandbox,
    required this.allowAllOrigins,
    required this.maxIpConnsCtrl,
    required this.maxIpMsgsCtrl,
    required this.trustedProxiesCtrl,
    required this.clientIpHeaderCtrl,
    required this.logLevel,
    required this.logFormat,
    required this.onTlsAutoChanged,
    required this.onPickCert,
    required this.onPickKey,
    required this.onPickNodeSecretsFile,
    required this.onPickBoundKeysFile,
    required this.onAllowForceRekeyChanged,
    required this.onAllowAnonymousAgentsChanged,
    required this.onDevChanged,
    required this.onAllowSameSiteSandboxChanged,
    required this.onAllowAllOriginsChanged,
    required this.onLogLevelChanged,
    required this.onLogFormatChanged,
    required this.onTextFieldChanged,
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
          leading: const Icon(Icons.tune_rounded, size: 18, color: Color(0xFF6366F1)),
          title: Text(
            i18n.pick(
              '高级配置（TLS 证书、鉴权、双域隔离、反代与限流）',
              'Advanced Options (TLS, Auth, Origins, Proxy & Rate Limits)',
            ),
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
          ),
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                i18n.pick('TLS / HTTPS 证书', 'TLS & HTTPS'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                i18n.pick(
                  '内存自签 ECDSA 证书开启 (-tls-auto)',
                  'Auto In-Memory Self-Signed TLS (-tls-auto)',
                ),
              ),
              subtitle: Text(
                i18n.pick(
                  '自动生成覆盖 localhost 与局域网 IP 的证书以激活浏览器 Service Worker 安全上下文',
                  'Generates self-signed HTTPS certificate for localhost and LAN IPs',
                ),
              ),
              value: tlsAuto,
              onChanged: busy ? null : (v) => onTlsAutoChanged(v ?? false),
            ),
            if (!tlsAuto) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: tlsCertCtrl,
                      enabled: !busy,
                      decoration: InputDecoration(
                        labelText: i18n.pick(
                          'TLS 证书 PEM 路径 (-tls-cert)',
                          'TLS Cert PEM (-tls-cert)',
                        ),
                        hintText: r'/etc/webrtc-gateway/certs/fullchain.pem',
                        border: const OutlineInputBorder(),
                      ),
                      validator: (v) {
                        final pathErr = GatewayValidators.validateLocalPathType(
                          v,
                          expectDirectory: false,
                          fieldLabelZh: 'TLS 证书路径',
                          fieldLabelEn: 'TLS cert path',
                          i18n: i18n,
                        );
                        if (pathErr != null) return pathErr;
                        if (!tlsAuto &&
                            (v ?? '').trim().isEmpty &&
                            tlsKeyCtrl.text.trim().isNotEmpty) {
                          return i18n.pick(
                            'TLS 证书 (-tls-cert) 与私钥 (-tls-key) 必须成对配置',
                            '-tls-cert and -tls-key must be paired',
                          );
                        }
                        return null;
                      },
                      onChanged: (_) => onTextFieldChanged(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: busy ? null : onPickCert,
                    child: Text(i18n.t('common_browse')),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: tlsKeyCtrl,
                      enabled: !busy,
                      decoration: InputDecoration(
                        labelText: i18n.pick('TLS 私钥 PEM 路径 (-tls-key)', 'TLS Key PEM (-tls-key)'),
                        hintText: r'/etc/webrtc-gateway/certs/privkey.pem',
                        border: const OutlineInputBorder(),
                      ),
                      validator: (v) {
                        final pathErr = GatewayValidators.validateLocalPathType(
                          v,
                          expectDirectory: false,
                          fieldLabelZh: 'TLS 私钥路径',
                          fieldLabelEn: 'TLS key path',
                          i18n: i18n,
                        );
                        if (pathErr != null) return pathErr;
                        if (!tlsAuto &&
                            (v ?? '').trim().isEmpty &&
                            tlsCertCtrl.text.trim().isNotEmpty) {
                          return i18n.pick(
                            'TLS 证书 (-tls-cert) 与私钥 (-tls-key) 必须成对配置',
                            '-tls-cert and -tls-key must be paired',
                          );
                        }
                        return null;
                      },
                      onChanged: (_) => onTextFieldChanged(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: busy ? null : onPickKey,
                    child: Text(i18n.t('common_browse')),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                i18n.pick('安全鉴权、双源隔离、反代与限流', 'Security, Origins & Limits'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: nodeSecretsFileCtrl,
                    enabled: !busy,
                    decoration: InputDecoration(
                      labelText: i18n.pick(
                        '节点独立密钥文件 (-node-secrets-file)',
                        'Node secrets file (-node-secrets-file)',
                      ),
                      hintText: i18n.pick(
                        'YAML/JSON 格式的 node_id -> secret 映射文件',
                        'YAML/JSON map of node_id -> per-node secret',
                      ),
                      border: const OutlineInputBorder(),
                    ),
                    validator: (v) {
                      final pathErr = GatewayValidators.validateLocalPathType(
                        v,
                        expectDirectory: false,
                        fieldLabelZh: '节点密钥文件路径',
                        fieldLabelEn: 'Node secrets file',
                        i18n: i18n,
                      );
                      if (pathErr != null) return pathErr;
                      if (allowAnonymousAgents && (v ?? '').trim().isNotEmpty) {
                        return i18n.pick(
                          '不能与匿名节点注册 (-allow-anonymous-agents) 同时使用',
                          'Cannot be combined with -allow-anonymous-agents',
                        );
                      }
                      return null;
                    },
                    onChanged: (_) => onTextFieldChanged(),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: busy ? null : onPickNodeSecretsFile,
                  child: Text(i18n.t('common_browse')),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: boundKeysFileCtrl,
                    enabled: !busy,
                    decoration: InputDecoration(
                      labelText: i18n.pick(
                        '节点公钥绑定持久化文件 (-bound-keys-file)',
                        'Bound Ed25519 keys file (-bound-keys-file)',
                      ),
                      hintText: i18n.pick(
                        '留空默认保存在 GUI 数据目录 bound-keys.json',
                        'Empty defaults to bound-keys.json in GUI data dir',
                      ),
                      border: const OutlineInputBorder(),
                    ),
                    validator: (v) => GatewayValidators.validateLocalPathType(
                      v,
                      expectDirectory: false,
                      fieldLabelZh: '节点公钥绑定文件路径',
                      fieldLabelEn: 'Bound keys file',
                      i18n: i18n,
                    ),
                    onChanged: (_) => onTextFieldChanged(),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: busy ? null : onPickBoundKeysFile,
                  child: Text(i18n.t('common_browse')),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                i18n.pick(
                  '允许节点强制轮换公钥策略 (-allow-force-rekey)',
                  'Node Key Rotation Policy (-allow-force-rekey)',
                ),
              ),
              subtitle: Text(
                i18n.pick(
                  '自动模式下仅在启用 -node-secrets-file 且未设共享密钥时允许轮换',
                  'Auto enables rotation only with node_secrets_file and no shared secret',
                ),
              ),
              trailing: DropdownButton<bool?>(
                value: allowForceRekey,
                underline: const SizedBox(),
                items: [
                  DropdownMenuItem<bool?>(value: null, child: Text(i18n.pick('自动 (Auto)', 'Auto'))),
                  DropdownMenuItem<bool?>(
                    value: true,
                    child: Text(i18n.pick('允许 (true)', 'Allow (true)')),
                  ),
                  DropdownMenuItem<bool?>(
                    value: false,
                    child: Text(i18n.pick('禁止 (false)', 'Deny (false)')),
                  ),
                ],
                onChanged: busy ? null : onAllowForceRekeyChanged,
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                i18n.pick(
                  '允许匿名节点注册 (-allow-anonymous-agents)',
                  'Allow anonymous agent registration (-allow-anonymous-agents)',
                ),
              ),
              value: allowAnonymousAgents,
              onChanged: busy ? null : (v) => onAllowAnonymousAgentsChanged(v ?? false),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(i18n.pick('本机开发模式 (-dev)', 'Loopback development mode (-dev)')),
              subtitle: Text(
                i18n.pick(
                  '使用 localhost 和 *.localhost，仅监听回环地址。',
                  'Uses localhost and *.localhost on a loopback listener.',
                ),
              ),
              value: dev,
              onChanged:
                  busy || portalOriginCtrl.text.isNotEmpty || sandboxOriginCtrl.text.isNotEmpty
                  ? null
                  : (v) => onDevChanged(v ?? false),
            ),
            AdaptiveFieldRow(
              children: [
                TextFormField(
                  controller: portalOriginCtrl,
                  enabled: !busy && !dev,
                  decoration: InputDecoration(
                    labelText: i18n.pick(
                      '访客门户来源 (-portal-origin)',
                      'Portal origin (-portal-origin)',
                    ),
                    hintText: 'https://portal.example.com',
                    border: const OutlineInputBorder(),
                  ),
                  validator: (v) {
                    if (dev) return null;
                    final hasP = (v ?? '').trim().isNotEmpty;
                    final hasS = sandboxOriginCtrl.text.trim().isNotEmpty;
                    if (hasP != hasS) {
                      return i18n.pick('需与 Sandbox 来源成对配置', 'Must be paired with Sandbox origin');
                    }
                    return GatewayValidators.validateSignalOrigin(
                      v,
                      allowWildcard: false,
                      i18n: i18n,
                    );
                  },
                  onChanged: (_) => onTextFieldChanged(),
                ),
                TextFormField(
                  controller: sandboxOriginCtrl,
                  enabled: !busy && !dev,
                  decoration: InputDecoration(
                    labelText: i18n.pick(
                      '隔离页面来源 (-sandbox-origin)',
                      'Sandbox origin (-sandbox-origin)',
                    ),
                    hintText: 'https://*.sandbox.example.net',
                    border: const OutlineInputBorder(),
                  ),
                  validator: (v) {
                    if (dev) return null;
                    final hasS = (v ?? '').trim().isNotEmpty;
                    final hasP = portalOriginCtrl.text.trim().isNotEmpty;
                    if (hasP != hasS) {
                      return i18n.pick('需与 Portal 来源成对配置', 'Must be paired with Portal origin');
                    }
                    final originErr = GatewayValidators.validateSignalOrigin(
                      v,
                      allowWildcard: true,
                      i18n: i18n,
                    );
                    if (originErr != null) return originErr;
                    if (allowSameSiteSandbox &&
                        !RegExp(
                          r'^https?://\*\.',
                          caseSensitive: false,
                        ).hasMatch((v ?? '').trim())) {
                      return i18n.pick(
                        '-allow-same-site-sandbox 需搭配通配符沙箱来源（如 https://*.sbx.example.com）',
                        '-allow-same-site-sandbox requires a wildcard sandbox origin',
                      );
                    }
                    return null;
                  },
                  onChanged: (_) => onTextFieldChanged(),
                ),
              ],
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                i18n.pick(
                  '允许同站通配符沙箱 (-allow-same-site-sandbox)',
                  'Allow same-site wildcard sandbox (-allow-same-site-sandbox)',
                ),
              ),
              subtitle: Text(
                i18n.pick(
                  '单域名 Tier 2 模式（如 portal.example.com + *.sbx.example.com），启用 Origin-Agent-Cluster 隔离',
                  'Single-domain Tier 2 mode with Origin-Agent-Cluster isolation',
                ),
              ),
              value: allowSameSiteSandbox,
              onChanged: busy || dev ? null : (v) => onAllowSameSiteSandboxChanged(v ?? false),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                i18n.pick(
                  '允许所有 WebSocket Origin (-allow-all-origins)',
                  'Allow all WebSocket Origins (-allow-all-origins)',
                ),
              ),
              subtitle: Text(
                i18n.pick('仅限开发/测试环境使用，生产环境切勿开启', 'Dev/testing only; do not enable in production'),
              ),
              value: allowAllOrigins,
              onChanged: busy ? null : (v) => onAllowAllOriginsChanged(v ?? false),
            ),
            const SizedBox(height: 12),
            AdaptiveFieldRow(
              children: [
                TextFormField(
                  controller: maxIpConnsCtrl,
                  enabled: !busy,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: i18n.pick(
                      '单 IP 最大并发连接 (-max-ip-conns)',
                      'Max connections per IP (-max-ip-conns)',
                    ),
                    border: const OutlineInputBorder(),
                  ),
                  validator: (value) {
                    final count = int.tryParse(value?.trim() ?? '');
                    return count == null || count < 1 || count > 10000
                        ? i18n.pick('请输入 1～10000', 'Enter 1–10000')
                        : null;
                  },
                  onChanged: (_) => onTextFieldChanged(),
                ),
                TextFormField(
                  controller: maxIpMsgsCtrl,
                  enabled: !busy,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: i18n.pick(
                      '单 IP 每 10 秒最大信令消息 (-max-ip-msgs)',
                      'Max msgs / 10s per IP (-max-ip-msgs)',
                    ),
                    border: const OutlineInputBorder(),
                  ),
                  validator: (value) {
                    final count = int.tryParse(value?.trim() ?? '');
                    return count == null || count < 1 || count > 100000
                        ? i18n.pick('请输入 1～100000', 'Enter 1–100000')
                        : null;
                  },
                  onChanged: (_) => onTextFieldChanged(),
                ),
              ],
            ),
            const SizedBox(height: 12),
            AdaptiveFieldRow(
              children: [
                TextFormField(
                  controller: trustedProxiesCtrl,
                  enabled: !busy,
                  decoration: InputDecoration(
                    labelText: i18n.pick(
                      '受信任的反代 CIDR 网段 (-trusted-proxies)',
                      'Trusted Proxies (-trusted-proxies)',
                    ),
                    hintText: '127.0.0.0/8,::1/128',
                    helperText: i18n.pick(
                      '用于提取真实客户端 IP，直接暴露公网时填 none',
                      'CIDRs trusted for forwarded IPs, or "none"',
                    ),
                    border: const OutlineInputBorder(),
                  ),
                  onChanged: (_) => onTextFieldChanged(),
                ),
                TextFormField(
                  controller: clientIpHeaderCtrl,
                  enabled: !busy,
                  decoration: InputDecoration(
                    labelText: i18n.pick(
                      '客户端真实 IP 请求头 (-client-ip-header)',
                      'Client IP Header (-client-ip-header)',
                    ),
                    hintText: 'CF-Connecting-IP / X-Real-IP',
                    helperText: i18n.pick(
                      '反代/CDN 透传的单值 IP 请求头，留空默认使用 X-Forwarded-For',
                      'Single-value proxy/CDN header (e.g. CF-Connecting-IP, Fastly-Client-IP)',
                    ),
                    border: const OutlineInputBorder(),
                  ),
                  onChanged: (_) => onTextFieldChanged(),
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
                onChanged: busy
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
                onChanged: busy
                    ? null
                    : (v) {
                        if (v != null) onLogFormatChanged(v);
                      },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
