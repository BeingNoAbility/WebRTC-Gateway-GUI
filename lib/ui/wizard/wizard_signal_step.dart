import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../../core/proxy_templates.dart';
import '../../services/binary_manager.dart';

enum WizardSandboxTier { tier1Wildcard, tier2SameSite, tier2Fixed }

class WizardSignalStepView extends StatelessWidget {
  final int step;
  final bool signalBusy;
  final WizardSandboxTier sandboxTier;
  final TextEditingController addrCtrl;
  final TextEditingController portalOriginCtrl;
  final TextEditingController sandboxOriginCtrl;
  final TextEditingController secretCtrl;
  final bool autoStart;
  final int proxyTemplateTab;
  final ValueChanged<WizardSandboxTier> onSandboxTierChanged;
  final VoidCallback onSuggestSandboxOrigin;
  final VoidCallback onRegenerateSecret;
  final ValueChanged<bool> onAutoStartChanged;
  final ValueChanged<int> onProxyTemplateTabChanged;

  const WizardSignalStepView({
    super.key,
    required this.step,
    this.signalBusy = false,
    required this.sandboxTier,
    required this.addrCtrl,
    required this.portalOriginCtrl,
    required this.sandboxOriginCtrl,
    required this.secretCtrl,
    required this.autoStart,
    required this.proxyTemplateTab,
    required this.onSandboxTierChanged,
    required this.onSuggestSandboxOrigin,
    required this.onRegenerateSecret,
    required this.onAutoStartChanged,
    required this.onProxyTemplateTabChanged,
  });

  Widget _buildStep0(AppI18n i18n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          i18n.pick(
            '1. 监听地址与 Portal / Sandbox 双源隔离',
            '1. Listen Address & Portal / Sandbox Origins',
          ),
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        SegmentedButton<WizardSandboxTier>(
          segments: [
            ButtonSegment(
              value: WizardSandboxTier.tier1Wildcard,
              label: Text(i18n.pick('双域泛域 (推荐)', 'Tier 1 Dual-Domain')),
            ),
            ButtonSegment(
              value: WizardSandboxTier.tier2SameSite,
              label: Text(i18n.pick('单域泛域 (Tier 2)', 'Tier 2 Same-Site')),
            ),
            ButtonSegment(
              value: WizardSandboxTier.tier2Fixed,
              label: Text(i18n.pick('双域无泛域 (Tier 2)', 'Tier 2 Fixed Host')),
            ),
          ],
          selected: {sandboxTier},
          onSelectionChanged: (sel) => onSandboxTierChanged(sel.first),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: addrCtrl,
          decoration: InputDecoration(
            labelText: i18n.pick('监听地址 (-addr)', 'Listen Address (-addr)'),
            hintText: '127.0.0.1:8888',
            helperText: i18n.pick(
              '前置 Caddy / Nginx 反代时保持 127.0.0.1:8888 最安全',
              'Keep 127.0.0.1:8888 when running behind Caddy or Nginx TLS',
            ),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: portalOriginCtrl,
          decoration: InputDecoration(
            labelText: i18n.pick(
              '门户来源 (-portal-origin，单域名)',
              'Portal Origin (-portal-origin, single origin)',
            ),
            hintText: 'https://portal.example.com',
            helperText: i18n.pick(
              '仅支持单个源地址（不可逗号分隔、不可含路径）；与下方沙箱来源必须成对填写',
              'Single origin only (no commas or paths); must be paired with Sandbox origin',
            ),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: sandboxOriginCtrl,
          decoration: InputDecoration(
            labelText: i18n.pick('隔离沙箱来源 (-sandbox-origin)', 'Sandbox Origin (-sandbox-origin)'),
            hintText: switch (sandboxTier) {
              WizardSandboxTier.tier1Wildcard => 'https://*.sandbox.example.net',
              WizardSandboxTier.tier2SameSite => 'https://*.sbx.example.com',
              WizardSandboxTier.tier2Fixed => 'https://app.example.net',
            },
            helperText: switch (sandboxTier) {
              WizardSandboxTier.tier1Wildcard => i18n.pick(
                '使用另一独立根域的泛域名，实现跨站完全隔离',
                'Wildcard on a second registrable domain for full cross-site isolation',
              ),
              WizardSandboxTier.tier2SameSite => i18n.pick(
                '与门户同主域的泛子域，向导将自动启用 -allow-same-site-sandbox',
                'Same-site wildcard subdomain; auto-enables -allow-same-site-sandbox',
              ),
              WizardSandboxTier.tier2Fixed => i18n.pick(
                '另一独立根域的普通单域名（无需泛域证书）',
                'Fixed single host on a distinct registrable domain (no wildcard cert needed)',
              ),
            },
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              tooltip: i18n.pick('根据门户域名填入示例', 'Fill example from Portal'),
              onPressed: onSuggestSandboxOrigin,
              icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStep1(BuildContext context, AppI18n i18n, ColorScheme cs) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          i18n.pick('2. 配置 Agent 接入鉴权密钥', '2. Agent Registration Secret'),
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          i18n.pick(
            '所有连接到此信令的内网 Agent 都需要填写相同的密钥（至少 16 字节），防止公网陌生节点蹭用中转资源。',
            'Every Agent connecting to this server must provide this secret (>= 16 bytes) to prevent unauthorized use.',
          ),
          style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: secretCtrl,
          decoration: InputDecoration(
            labelText: i18n.pick(
              '信令接入密钥 (-signal-secret，至少 16 字节)',
              'Signal Secret (-signal-secret, >= 16 bytes)',
            ),
            border: const OutlineInputBorder(),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: i18n.pick('重新生成', 'Regenerate'),
                  onPressed: onRegenerateSecret,
                  icon: const Icon(Icons.refresh_rounded),
                ),
                IconButton(
                  tooltip: i18n.pick('复制密钥', 'Copy secret'),
                  onPressed: () {
                    unawaited(Clipboard.setData(ClipboardData(text: secretCtrl.text)));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(i18n.pick('已复制信令密钥', 'Signal secret copied'))),
                    );
                  },
                  icon: const Icon(Icons.copy_rounded),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: autoStart,
          onChanged: (v) => onAutoStartChanged(v ?? false),
          title: Text(
            i18n.pick('随软件启动自动运行本地信令服务', 'Auto-start local signaling server on launch'),
            style: const TextStyle(fontSize: 13.5),
          ),
        ),
      ],
    );
  }

  Widget _buildSignalRunningBanner(AppI18n i18n, ColorScheme cs) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cs.errorContainer.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.error.withValues(alpha: 0.45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, size: 19, color: cs.onErrorContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              i18n.pick(
                '本地信令服务正在运行（或启停中），向导已禁用保存覆盖以免影响运行中服务。请先停止信令服务后再修改配置。',
                'Local Signal Server is running (or starting/stopping). Saving is disabled to avoid overwriting active configuration. Stop it first.',
              ),
              style: TextStyle(fontSize: 12.5, height: 1.4, color: cs.onErrorContainer),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStep2(BuildContext context, AppI18n i18n, ColorScheme cs) {
    final snippet = proxyTemplateTab == 0
        ? ReverseProxyTemplates.buildCaddy(
            portalOrigin: portalOriginCtrl.text,
            sandboxOrigin: sandboxOriginCtrl.text,
            listenAddr: addrCtrl.text,
          )
        : ReverseProxyTemplates.buildNginx(
            portalOrigin: portalOriginCtrl.text,
            sandboxOrigin: sandboxOriginCtrl.text,
            listenAddr: addrCtrl.text,
            separateCerts: sandboxTier != WizardSandboxTier.tier2SameSite,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          i18n.pick(
            '3. HTTPS / WSS 反向代理参考（与上游 ${BinaryManager.supportedReleaseTag} 对齐）',
            '3. HTTPS / WSS Reverse Proxy Reference (Upstream ${BinaryManager.supportedReleaseTag} Parity)',
          ),
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          i18n.pick(
            '反代必须同时代理 Portal 与 Sandbox 域名并保留原始 Host（\$http_host / {http.request.hostport}）及 /ws/ WebSocket 升级头：',
            'Your reverse proxy must route both Portal and Sandbox domains, preserve raw Host (\$http_host / {http.request.hostport}), and forward /ws/ upgrades:',
          ),
          style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            ChoiceChip(
              label: const Text('Caddy'),
              selected: proxyTemplateTab == 0,
              onSelected: (_) => onProxyTemplateTabChanged(0),
            ),
            const SizedBox(width: 8),
            ChoiceChip(
              label: const Text('Nginx'),
              selected: proxyTemplateTab == 1,
              onSelected: (_) => onProxyTemplateTabChanged(1),
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: () {
                unawaited(Clipboard.setData(ClipboardData(text: snippet)));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(i18n.pick('已复制反代配置片段', 'Proxy snippet copied'))),
                );
              },
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: Text(i18n.pick('复制配置', 'Copy')),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.45)),
          ),
          child: SelectableText(
            snippet,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.45),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final cs = Theme.of(context).colorScheme;
    final body = step == 0
        ? _buildStep0(i18n)
        : step == 1
        ? _buildStep1(context, i18n, cs)
        : _buildStep2(context, i18n, cs);
    if (!signalBusy) return body;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [_buildSignalRunningBanner(i18n, cs), body],
    );
  }
}
