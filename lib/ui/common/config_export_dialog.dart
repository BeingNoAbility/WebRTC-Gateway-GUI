import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../../core/validators.dart';
import '../../models/agent_profile.dart';
import '../../services/config_crypto_service.dart';
import '../../state/app_state.dart';

enum ConfigExportKind { fullBundle, agentYaml, signalYaml }

enum ConfigExportSecurityMode { sanitized, encryptedBundle, plaintextWithSecrets }

class ConfigExportPayload {
  final String fileName;
  final String dialogTitle;
  final Uint8List bytes;
  final ConfigExportSecurityMode securityMode;

  const ConfigExportPayload({
    required this.fileName,
    required this.dialogTitle,
    required this.bytes,
    required this.securityMode,
  });
}

class ConfigExportDialog extends StatefulWidget {
  final AppState state;
  final ConfigExportKind kind;
  final AgentProfile? fixedProfile;
  final Argon2idParams kdfParams;

  const ConfigExportDialog({
    super.key,
    required this.state,
    required this.kind,
    this.fixedProfile,
    this.kdfParams = Argon2idParams.defaultParams,
  });

  @override
  State<ConfigExportDialog> createState() => _ConfigExportDialogState();
}

class _ConfigExportDialogState extends State<ConfigExportDialog> {
  ConfigExportSecurityMode _mode = ConfigExportSecurityMode.sanitized;
  bool _acknowledgePlaintextRisk = false;
  bool _obscurePassphrase = true;
  bool _obscureConfirm = true;
  bool _isDeriving = false;
  String? _deriveError;
  String? _selectedProfileId;

  final _passphraseCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _selectedProfileId =
        widget.fixedProfile?.id ??
        (widget.state.profiles.isNotEmpty ? widget.state.profiles.first.id : null);
  }

  @override
  void dispose() {
    _passphraseCtrl.clear();
    _confirmCtrl.clear();
    _passphraseCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  AgentProfile? get _resolvedProfile {
    if (widget.fixedProfile != null) return widget.fixedProfile;
    final id = _selectedProfileId;
    if (id == null) return null;
    return widget.state.profiles.where((p) => p.id == id).firstOrNull;
  }

  String? get _passphraseError {
    if (_mode != ConfigExportSecurityMode.encryptedBundle) return null;
    if (_passphraseCtrl.text.isEmpty) return null;
    return ConfigCryptoService.validateExportPassphrase(_passphraseCtrl.text);
  }

  String? get _confirmError {
    if (_mode != ConfigExportSecurityMode.encryptedBundle) return null;
    if (_confirmCtrl.text.isEmpty) return null;
    if (_confirmCtrl.text != _passphraseCtrl.text) {
      return AppI18n().pick('两次输入的口令不一致', 'Passphrases do not match.');
    }
    return null;
  }

  ({String message, bool isAdvanced})? get _signalDraftIssue =>
      widget.kind == ConfigExportKind.signalYaml
      ? GatewayValidators.validateSignalConfigDraft(widget.state.signalConfig)
      : null;

  bool get _canConfirm {
    if (_isDeriving) return false;
    if (widget.kind == ConfigExportKind.agentYaml && _resolvedProfile == null) {
      return false;
    }
    if (_signalDraftIssue != null) return false;
    return switch (_mode) {
      ConfigExportSecurityMode.sanitized => true,
      ConfigExportSecurityMode.plaintextWithSecrets => _acknowledgePlaintextRisk,
      ConfigExportSecurityMode.encryptedBundle =>
        ConfigCryptoService.validateExportPassphrase(_passphraseCtrl.text) == null &&
            _confirmCtrl.text == _passphraseCtrl.text,
    };
  }

  Future<void> _submit() async {
    if (!_canConfirm) return;
    final i18n = AppI18n();
    final includeSecrets = _mode == ConfigExportSecurityMode.plaintextWithSecrets;
    if (widget.kind == ConfigExportKind.signalYaml) {
      final issue = GatewayValidators.validateSignalConfigDraft(
        widget.state.signalConfig,
        i18n: i18n,
      );
      if (issue != null) {
        setState(() => _deriveError = issue.message);
        return;
      }
    }

    if (_mode == ConfigExportSecurityMode.encryptedBundle) {
      setState(() {
        _isDeriving = true;
        _deriveError = null;
      });
      try {
        final jsonText = await widget.state.configRepo.exportEncryptedBundleJson(
          _passphraseCtrl.text,
          kdfParams: widget.kdfParams,
        );
        if (!mounted) return;
        Navigator.of(context).pop(
          ConfigExportPayload(
            fileName: 'webrtc_gateway_backup.enc.json',
            dialogTitle: i18n.pick(
              '导出加密迁移包 (.enc.json)',
              'Export Encrypted Migration Bundle (.enc.json)',
            ),
            bytes: Uint8List.fromList(utf8.encode(jsonText)),
            securityMode: _mode,
          ),
        );
      } catch (error) {
        if (!mounted) return;
        setState(() {
          _isDeriving = false;
          _deriveError = i18n.pick('生成加密迁移包失败：$error', 'Encryption failed: $error');
        });
      }
      return;
    }

    switch (widget.kind) {
      case ConfigExportKind.fullBundle:
        final jsonText = widget.state.configRepo.exportBundleJson(includeSecrets: includeSecrets);
        Navigator.of(context).pop(
          ConfigExportPayload(
            fileName: includeSecrets
                ? 'webrtc_gateway_full_config.secrets.json'
                : 'webrtc_gateway_full_config.json',
            dialogTitle: includeSecrets
                ? i18n.pick('导出完整配置（明文含凭据）', 'Export Full Config (Plaintext with Secrets)')
                : i18n.pick('导出配置文件（脱敏）', 'Export Configuration (Sanitized)'),
            bytes: Uint8List.fromList(utf8.encode(jsonText)),
            securityMode: _mode,
          ),
        );
      case ConfigExportKind.agentYaml:
        final profile = _resolvedProfile!;
        final yamlText = profile.toYamlString(includeSecrets: includeSecrets);
        Navigator.of(context).pop(
          ConfigExportPayload(
            fileName: 'agent.${profile.nodeId}.yaml',
            dialogTitle: includeSecrets
                ? i18n.pick('导出 agent.yaml（明文含凭据）', 'Export agent.yaml (Plaintext with Secrets)')
                : i18n.pick('导出源项目 agent.yaml（脱敏）', 'Export agent.yaml (Sanitized)'),
            bytes: Uint8List.fromList(utf8.encode(yamlText)),
            securityMode: _mode,
          ),
        );
      case ConfigExportKind.signalYaml:
        final yamlText = widget.state.signalConfig.toYamlString(includeSecrets: includeSecrets);
        Navigator.of(context).pop(
          ConfigExportPayload(
            fileName: 'server.yaml',
            dialogTitle: includeSecrets
                ? i18n.pick('导出 server.yaml（明文含凭据）', 'Export server.yaml (Plaintext with Secrets)')
                : i18n.pick('导出源项目 server.yaml（脱敏）', 'Export server.yaml (Sanitized)'),
            bytes: Uint8List.fromList(utf8.encode(yamlText)),
            securityMode: _mode,
          ),
        );
    }
  }

  Widget _buildEncryptedFields(AppI18n i18n, Color muted) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        TextField(
          controller: _passphraseCtrl,
          enabled: !_isDeriving,
          obscureText: _obscurePassphrase,
          onChanged: (_) => setState(() => _deriveError = null),
          decoration: InputDecoration(
            labelText: i18n.pick('设置加密口令', 'Encryption Passphrase'),
            hintText: i18n.pick(
              '至少 8 位字符，首尾不含空格',
              'At least 8 characters, no leading/trailing spaces',
            ),
            border: const OutlineInputBorder(),
            isDense: true,
            errorText: _passphraseError,
            suffixIcon: IconButton(
              tooltip: _obscurePassphrase ? i18n.pick('显示口令', 'Show') : i18n.pick('隐藏口令', 'Hide'),
              icon: Icon(
                _obscurePassphrase ? Icons.visibility_outlined : Icons.visibility_off_outlined,
              ),
              onPressed: () => setState(() => _obscurePassphrase = !_obscurePassphrase),
            ),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _confirmCtrl,
          enabled: !_isDeriving,
          obscureText: _obscureConfirm,
          onChanged: (_) => setState(() => _deriveError = null),
          onSubmitted: (_) => unawaited(_submit()),
          decoration: InputDecoration(
            labelText: i18n.pick('确认加密口令', 'Confirm Passphrase'),
            border: const OutlineInputBorder(),
            isDense: true,
            errorText: _confirmError,
            suffixIcon: IconButton(
              tooltip: _obscureConfirm ? i18n.pick('显示口令', 'Show') : i18n.pick('隐藏口令', 'Hide'),
              icon: Icon(
                _obscureConfirm ? Icons.visibility_outlined : Icons.visibility_off_outlined,
              ),
              onPressed: () => setState(() => _obscureConfirm = !_obscureConfirm),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          i18n.pick(
            '请妥善记住该口令；口令不会保存，遗忘后无法解密恢复迁移包。',
            'Remember this passphrase carefully; it is never stored and lost passphrases cannot be recovered.',
          ),
          style: TextStyle(fontSize: 11.5, color: muted),
        ),
      ],
    );
  }

  Widget _buildPlaintextAcknowledgement(AppI18n i18n) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Material(
        color: Colors.orange.withValues(alpha: 0.12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: Colors.orange.withValues(alpha: 0.45)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: _acknowledgePlaintextRisk,
            onChanged: _isDeriving
                ? null
                : (val) => setState(() => _acknowledgePlaintextRisk = val ?? false),
            title: Text(
              i18n.pick(
                '我已知晓导出文件包含明文密钥与密码，将自行妥善保管',
                'I understand the exported file contains plaintext secrets and passwords',
              ),
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildErrorBanner(ColorScheme colorScheme, String message) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.error.withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.error_outline_rounded, size: 18, color: colorScheme.onErrorContainer),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: colorScheme.onErrorContainer,
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final colorScheme = Theme.of(context).colorScheme;
    final muted = colorScheme.onSurfaceVariant;
    final signalIssue = _signalDraftIssue;
    final activeError = signalIssue?.message ?? _deriveError;

    final title = switch (widget.kind) {
      ConfigExportKind.fullBundle => i18n.pick('导出完整配置', 'Export Full Configuration'),
      ConfigExportKind.agentYaml => i18n.pick('导出源项目 agent.yaml', 'Export agent.yaml'),
      ConfigExportKind.signalYaml => i18n.pick('导出源项目 server.yaml', 'Export server.yaml'),
    };

    return PopScope(
      canPop: !_isDeriving,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (!_isDeriving) Navigator.of(context).pop();
          },
        },
        child: Focus(
          autofocus: true,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                const Icon(Icons.save_alt_rounded, color: Colors.blueAccent),
                const SizedBox(width: 10),
                Expanded(child: Text(title)),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.kind == ConfigExportKind.agentYaml &&
                        widget.fixedProfile == null &&
                        widget.state.profiles.length > 1) ...[
                      DropdownButtonFormField<String>(
                        initialValue: _selectedProfileId,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: i18n.pick('选择要导出的穿透节点', 'Select Agent Node'),
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: widget.state.profiles
                            .map(
                              (profile) => DropdownMenuItem<String>(
                                value: profile.id,
                                child: Text(
                                  '${profile.name} (${profile.nodeId})',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: _isDeriving
                            ? null
                            : (id) => setState(() => _selectedProfileId = id),
                      ),
                      const SizedBox(height: 14),
                    ],
                    _ExportModeTile(
                      selected: _mode == ConfigExportSecurityMode.sanitized,
                      enabled: !_isDeriving,
                      icon: Icons.shield_outlined,
                      accentColor: Colors.green,
                      title: i18n.pick('脱敏导出（默认）', 'Sanitized Export (Default)'),
                      subtitle: i18n.pick(
                        '省略所有密钥、访问密码、TURN 密码、含认证代理与自定义核心路径（custom_binary_path）；非敏感目录/证书路径仍会保留。',
                        'Omits passwords, cluster secrets, credentialed proxies, and custom core binary paths (custom_binary_path); non-secret directory and certificate paths are preserved.',
                      ),
                      onTap: () => setState(() {
                        _mode = ConfigExportSecurityMode.sanitized;
                        _acknowledgePlaintextRisk = false;
                        _deriveError = null;
                      }),
                    ),
                    if (widget.kind == ConfigExportKind.fullBundle) ...[
                      const SizedBox(height: 10),
                      _ExportModeTile(
                        selected: _mode == ConfigExportSecurityMode.encryptedBundle,
                        enabled: !_isDeriving,
                        icon: Icons.enhanced_encryption_rounded,
                        accentColor: Colors.blueAccent,
                        title: i18n.pick(
                          '口令加密迁移包（.enc.json，推荐跨设备迁移）',
                          'Encrypted Migration Bundle (.enc.json)',
                        ),
                        subtitle: i18n.pick(
                          '使用 Argon2id + AES-256-GCM 加密全部凭据，支持跨平台无损迁移（不含分享记录与自定义核心路径 custom_binary_path）。',
                          'Encrypts all credentials with Argon2id + AES-256-GCM for cross-platform migration (omits issued shares and custom_binary_path).',
                        ),
                        onTap: () => setState(() {
                          _mode = ConfigExportSecurityMode.encryptedBundle;
                          _acknowledgePlaintextRisk = false;
                          _deriveError = null;
                        }),
                      ),
                    ],
                    const SizedBox(height: 10),
                    _ExportModeTile(
                      selected: _mode == ConfigExportSecurityMode.plaintextWithSecrets,
                      enabled: !_isDeriving,
                      icon: Icons.warning_amber_rounded,
                      accentColor: Colors.orange.shade800,
                      title: i18n.pick('明文含凭据导出（高风险）', 'Plaintext with Credentials (High Risk)'),
                      subtitle: i18n.pick(
                        '在导出文件中以可读明文写入密钥与密码（不含分享记录与自定义核心路径 custom_binary_path），请仅在受信任环境使用。',
                        'Writes secrets and passwords in readable plaintext (omits issued shares and custom_binary_path). Use only in trusted environments.',
                      ),
                      onTap: () => setState(() {
                        _mode = ConfigExportSecurityMode.plaintextWithSecrets;
                        _deriveError = null;
                      }),
                    ),
                    if (_mode == ConfigExportSecurityMode.encryptedBundle)
                      _buildEncryptedFields(i18n, muted),
                    if (_mode == ConfigExportSecurityMode.plaintextWithSecrets)
                      _buildPlaintextAcknowledgement(i18n),
                    if (activeError != null) ...[
                      const SizedBox(height: 12),
                      _buildErrorBanner(colorScheme, activeError),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: _isDeriving ? null : () => Navigator.of(context).pop(),
                child: Text(i18n.t('common_cancel')),
              ),
              FilledButton.icon(
                onPressed: _canConfirm ? () => unawaited(_submit()) : null,
                icon: _isDeriving
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colorScheme.onPrimary,
                        ),
                      )
                    : const Icon(Icons.save_alt_rounded, size: 16),
                label: Text(
                  _isDeriving
                      ? i18n.pick('正在加密...', 'Encrypting...')
                      : i18n.pick('下一步并保存', 'Continue & Save'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExportModeTile extends StatelessWidget {
  final bool selected;
  final bool enabled;
  final IconData icon;
  final Color accentColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ExportModeTile({
    required this.selected,
    required this.enabled,
    required this.icon,
    required this.accentColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: selected ? accentColor.withValues(alpha: 0.09) : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: enabled ? onTap : null,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? accentColor.withValues(alpha: 0.75) : colorScheme.outlineVariant,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 20,
                color: selected ? accentColor : colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Icon(icon, size: 20, color: accentColor),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: colorScheme.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
