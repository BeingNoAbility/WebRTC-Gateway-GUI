import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../../models/agent_profile.dart';
import '../../services/desktop_service.dart';
import '../../services/diagnostic_service.dart';
import 'wizard_widgets.dart';

class WizardAgentStepView extends StatelessWidget {
  static const _configGeneratorUrl =
      'https://beingnoability.github.io/WebRTC-Gateway/guide/config-generator';

  final int step;
  final TunnelMode mode;
  final TextEditingController targetCtrl;
  final TextEditingController agentNameCtrl;
  final TextEditingController nodeIdCtrl;
  final TextEditingController signalUrlCtrl;
  final TextEditingController portalUrlCtrl;
  final TextEditingController agentSignalSecretCtrl;
  final TextEditingController accessSecretCtrl;
  final bool allowPublic;
  final bool autoStart;
  final bool autoRestart;
  final bool obscureAccessSecret;
  final bool obscureAgentSignalSecret;
  final bool probingTarget;
  final TargetProbeResult? targetProbeResult;
  final bool probingSignal;
  final SignalProbeResult? signalProbeResult;
  final ValueChanged<TunnelMode> onModeChanged;
  final VoidCallback onTargetChanged;
  final VoidCallback onPickLocalPath;
  final VoidCallback onProbeLocalTarget;
  final ValueChanged<String> onSelectPresetTarget;
  final VoidCallback onSignalUrlChanged;
  final VoidCallback onProbeSignal;
  final VoidCallback onToggleObscureSignalSecret;
  final VoidCallback onGenerateVisitorPassword;
  final VoidCallback onToggleObscureAccessSecret;
  final ValueChanged<bool> onAllowPublicChanged;
  final ValueChanged<bool> onAutoStartChanged;
  final ValueChanged<bool> onAutoRestartChanged;

  const WizardAgentStepView({
    super.key,
    required this.step,
    required this.mode,
    required this.targetCtrl,
    required this.agentNameCtrl,
    required this.nodeIdCtrl,
    required this.signalUrlCtrl,
    required this.portalUrlCtrl,
    required this.agentSignalSecretCtrl,
    required this.accessSecretCtrl,
    required this.allowPublic,
    required this.autoStart,
    required this.autoRestart,
    required this.obscureAccessSecret,
    required this.obscureAgentSignalSecret,
    required this.probingTarget,
    required this.targetProbeResult,
    required this.probingSignal,
    required this.signalProbeResult,
    required this.onModeChanged,
    required this.onTargetChanged,
    required this.onPickLocalPath,
    required this.onProbeLocalTarget,
    required this.onSelectPresetTarget,
    required this.onSignalUrlChanged,
    required this.onProbeSignal,
    required this.onToggleObscureSignalSecret,
    required this.onGenerateVisitorPassword,
    required this.onToggleObscureAccessSecret,
    required this.onAllowPublicChanged,
    required this.onAutoStartChanged,
    required this.onAutoRestartChanged,
  });

  Widget _buildStep0(AppI18n i18n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          i18n.pick('1. 选择要分享的本地目标', '1. Choose what to share locally'),
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 12),
        SegmentedButton<TunnelMode>(
          segments: [
            ButtonSegment(
              value: TunnelMode.target,
              icon: const Icon(Icons.language_rounded, size: 17),
              label: Text(i18n.pick('本地服务反代', 'Reverse Proxy')),
            ),
            ButtonSegment(
              value: TunnelMode.dir,
              icon: const Icon(Icons.folder_outlined, size: 17),
              label: Text(i18n.pick('静态目录', 'Directory')),
            ),
            ButtonSegment(
              value: TunnelMode.file,
              icon: const Icon(Icons.insert_drive_file_outlined, size: 17),
              label: Text(i18n.pick('单文件直传', 'Single File')),
            ),
          ],
          selected: {mode},
          onSelectionChanged: (sel) => onModeChanged(sel.first),
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: targetCtrl,
                onChanged: (_) => onTargetChanged(),
                decoration: InputDecoration(
                  labelText: mode == TunnelMode.target
                      ? i18n.pick('本地服务地址 (-target)', 'Local Target URL (-target)')
                      : mode == TunnelMode.dir
                      ? i18n.pick('本地目录路径 (-dir)', 'Local Directory (-dir)')
                      : i18n.pick('本地文件路径 (-file)', 'Local File Path (-file)'),
                  hintText: mode == TunnelMode.target
                      ? 'http://127.0.0.1:8080'
                      : i18n.pick('点击右侧按钮浏览选择', 'Browse to choose path'),
                  border: const OutlineInputBorder(),
                  suffixIcon: mode == TunnelMode.target
                      ? null
                      : IconButton(
                          tooltip: i18n.pick('浏览', 'Browse'),
                          onPressed: onPickLocalPath,
                          icon: const Icon(Icons.folder_open_rounded),
                        ),
                ),
              ),
            ),
            if (mode == TunnelMode.target) ...[
              const SizedBox(width: 10),
              SizedBox(
                height: 52,
                child: FilledButton.tonalIcon(
                  onPressed: probingTarget ? null : onProbeLocalTarget,
                  icon: probingTarget
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.bolt_rounded, size: 18),
                  label: Text(i18n.pick('测试服务', 'Test')),
                ),
              ),
            ],
          ],
        ),
        if (targetProbeResult != null) ...[
          const SizedBox(height: 10),
          WizardProbeStatusBox(
            reachable: targetProbeResult!.reachable,
            message: targetProbeResult!.reachable
                ? i18n.pick(
                    '本地服务响应正常：${targetProbeResult!.detail}',
                    'Local service reachable: ${targetProbeResult!.detail}',
                  )
                : i18n.pick(
                    '本地服务探测失败：${targetProbeResult!.detail}',
                    'Local service probe failed: ${targetProbeResult!.detail}',
                  ),
          ),
        ],
        if (mode == TunnelMode.target) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in [
                ('Ollama (11434)', 'http://127.0.0.1:11434'),
                ('ComfyUI (8188)', 'http://127.0.0.1:8188'),
                ('Jellyfin (8096)', 'http://127.0.0.1:8096'),
                (i18n.pick('群晖 NAS (5000)', 'Synology NAS (5000)'), 'http://127.0.0.1:5000'),
                (i18n.pick('前端 Dev (3000)', 'Frontend Dev (3000)'), 'http://127.0.0.1:3000'),
              ])
                ActionChip(
                  label: Text(preset.$1, style: const TextStyle(fontSize: 12)),
                  onPressed: () => onSelectPresetTarget(preset.$2),
                ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: agentNameCtrl,
                decoration: InputDecoration(
                  labelText: i18n.pick('节点名称', 'Node Name'),
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: nodeIdCtrl,
                decoration: InputDecoration(
                  labelText: i18n.pick('唯一 Node ID (-id)', 'Unique Node ID'),
                  helperText: i18n.pick('小写字母/数字/点/横杠，禁 _ 与 sbx-', 'Lowercase a-z, 0-9, ., -'),
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildStep1(AppI18n i18n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                i18n.pick('2. 连接公网信令服务器', '2. Connect to Public Signaling'),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
            TextButton.icon(
              onPressed: () => unawaited(DesktopService.openExternalUrl(_configGeneratorUrl)),
              icon: const Icon(Icons.open_in_new_rounded, size: 15),
              label: Text(
                i18n.pick('官方配置生成器', 'Config Generator'),
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: signalUrlCtrl,
                onChanged: (_) => onSignalUrlChanged(),
                decoration: InputDecoration(
                  labelText: i18n.pick('公网信令地址 (-signal)', 'Signaling URL (-signal)'),
                  hintText: 'wss://portal.example.com/ws',
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              height: 52,
              child: FilledButton.tonalIcon(
                onPressed: probingSignal ? null : onProbeSignal,
                icon: probingSignal
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.network_check_rounded, size: 18),
                label: Text(i18n.pick('测试连通性', 'Probe')),
              ),
            ),
          ],
        ),
        if (signalProbeResult != null) ...[
          const SizedBox(height: 10),
          WizardProbeStatusBox(
            reachable: signalProbeResult!.reachable,
            message: signalProbeResult!.reachable
                ? i18n.pick(
                    '信令端点可达：${signalProbeResult!.detail}',
                    'Endpoint reachable: ${signalProbeResult!.detail}',
                  )
                : i18n.pick(
                    '探测失败：${signalProbeResult!.detail}',
                    'Probe failed: ${signalProbeResult!.detail}',
                  ),
          ),
        ],
        const SizedBox(height: 14),
        TextField(
          controller: portalUrlCtrl,
          decoration: InputDecoration(
            labelText: i18n.pick('访客 Portal 源地址（可选，不含路径）', 'Portal Origin (optional, origin only)'),
            hintText: 'https://portal.example.com',
            helperText: i18n.pick(
              '留空自动从信令地址推导；仅填写 scheme://host[:port]',
              'Leave blank to derive from signaling URL; origin only (no path)',
            ),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: agentSignalSecretCtrl,
          obscureText: obscureAgentSignalSecret,
          decoration: InputDecoration(
            labelText: i18n.pick(
              '信令接入密钥 (-signal-secret，视服务端要求填写)',
              'Signal Registration Secret (if required)',
            ),
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              onPressed: onToggleObscureSignalSecret,
              icon: Icon(
                obscureAgentSignalSecret
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStep2(AppI18n i18n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          i18n.pick('3. 访问安全与保活策略', '3. Access Security & Reliability'),
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: accessSecretCtrl,
          obscureText: obscureAccessSecret,
          enabled: !allowPublic,
          decoration: InputDecoration(
            labelText: i18n.pick('访客访问密码（强烈建议设置）', 'Visitor Access Password (Recommended)'),
            hintText: i18n.pick('访客打开链接时需输入此密码', 'Visitors must enter this password to connect'),
            border: const OutlineInputBorder(),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!allowPublic)
                  IconButton(
                    tooltip: i18n.pick('生成随机强密码', 'Generate Random Password'),
                    onPressed: onGenerateVisitorPassword,
                    icon: const Icon(Icons.casino_outlined, size: 19),
                  ),
                IconButton(
                  onPressed: onToggleObscureAccessSecret,
                  icon: Icon(
                    obscureAccessSecret ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: allowPublic,
          onChanged: (v) => onAllowPublicChanged(v ?? false),
          title: Text(
            i18n.pick('允许无密码公开访问（仅限公开静态站）', 'Allow passwordless public access'),
            style: const TextStyle(fontSize: 13.5),
          ),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: autoStart,
          onChanged: (v) => onAutoStartChanged(v ?? false),
          title: Text(
            i18n.pick('随软件启动自动运行该节点', 'Auto-start this node on launch'),
            style: const TextStyle(fontSize: 13.5),
          ),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: autoRestart,
          onChanged: (v) => onAutoRestartChanged(v ?? false),
          title: Text(
            i18n.pick('异常退出自动退避重启（最多 5 次）', 'Auto-restart on crash with backoff (up to 5x)'),
            style: const TextStyle(fontSize: 13.5),
          ),
          subtitle: Text(
            i18n.pick(
              '按 3s / 6s / 15s / 30s / 60s 退避重试，适合 NAS 与无人值守场景',
              'Retries at 3s / 6s / 15s / 30s / 60s; ideal for NAS & unattended hosts',
            ),
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    if (step == 0) return _buildStep0(i18n);
    if (step == 1) return _buildStep1(i18n);
    return _buildStep2(i18n);
  }
}
