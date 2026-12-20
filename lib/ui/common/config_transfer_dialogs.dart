import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/i18n.dart';
import '../../models/agent_profile.dart';
import '../../services/config_crypto_service.dart';
import '../../services/config_repository.dart';
import '../../state/app_state.dart';

enum ConfigExportKind { fullBundle, agentYaml, signalYaml }

enum ConfigExportSecurityMode {
  sanitized,
  encryptedBundle,
  plaintextWithSecrets,
}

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

typedef ConfigSaveFileCallback =
    Future<Uri?> Function({
      required String dialogTitle,
      required String fileName,
      required Uint8List bytes,
    });

typedef ConfigPickFileCallback = Future<String?> Function();
typedef ConfigChmodCallback = Future<bool> Function(String filePath);

/// Unified export workflow for full GUI bundles (`.json` / `.enc.json`),
/// upstream `agent.yaml`, and upstream `server.yaml`.
Future<bool> showConfigExportDialog(
  BuildContext context, {
  required AppState state,
  required ConfigExportKind kind,
  AgentProfile? fixedProfile,
  @visibleForTesting ConfigSaveFileCallback? saveFile,
  @visibleForTesting ConfigChmodCallback? applyPosixPermissions,
  Argon2idParams kdfParams = Argon2idParams.defaultParams,
}) async {
  final i18n = AppI18n();
  if (kind == ConfigExportKind.agentYaml &&
      fixedProfile == null &&
      state.profiles.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          i18n.pick('当前暂无穿透节点，请先添加节点', 'No agents available to export.'),
        ),
      ),
    );
    return false;
  }

  final payload = await showDialog<ConfigExportPayload>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => ConfigExportDialog(
      state: state,
      kind: kind,
      fixedProfile: fixedProfile,
      kdfParams: kdfParams,
    ),
  );
  if (payload == null || !context.mounted) return false;

  final saver =
      saveFile ??
      ({
        required String dialogTitle,
        required String fileName,
        required Uint8List bytes,
      }) => FilePicker.saveFile(
        dialogTitle: dialogTitle,
        fileName: fileName,
        bytes: bytes,
      );

  final Uri? uri;
  try {
    uri = await saver(
      dialogTitle: payload.dialogTitle,
      fileName: payload.fileName,
      bytes: payload.bytes,
    );
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.redAccent,
          content: Text(
            i18n.pick('保存导出文件失败：$error', 'Failed to save exported file: $error'),
          ),
        ),
      );
    }
    return false;
  } finally {
    if (payload.securityMode == ConfigExportSecurityMode.plaintextWithSecrets) {
      payload.bytes.fillRange(0, payload.bytes.length, 0);
    }
  }
  if (uri == null) return false;

  final filePath = uri.scheme == 'file' ? uri.toFilePath() : null;
  final displayPath = filePath ?? uri.toString();

  String message;
  Color? snackColor;
  if (payload.securityMode == ConfigExportSecurityMode.plaintextWithSecrets) {
    if (!Platform.isWindows) {
      final chmodFn =
          applyPosixPermissions ?? ConfigRepository.applyPosixSecretPermissions;
      final chmodOk = filePath != null && await chmodFn(filePath);
      if (!context.mounted) return true;
      if (chmodOk) {
        message = i18n.pick(
          '已导出明文含凭据配置到: $displayPath（已设 0600 权限）',
          'Exported plaintext config with credentials to: $displayPath (0600 permissions applied)',
        );
      } else {
        snackColor = Colors.orange.shade800;
        message = i18n.pick(
          '已导出明文含凭据配置到: $displayPath（未能自动设置 0600 权限，请手动收紧文件权限）',
          'Exported plaintext config with credentials to: $displayPath (could not apply 0600 permissions automatically; restrict file permissions manually)',
        );
      }
    } else {
      if (!context.mounted) return true;
      message = i18n.pick(
        '已导出明文含凭据配置到: $displayPath（请妥善保管）',
        'Exported plaintext config with credentials to: $displayPath (keep it secure)',
      );
    }
  } else if (payload.securityMode == ConfigExportSecurityMode.encryptedBundle) {
    if (!context.mounted) return true;
    message = i18n.pick(
      '已成功导出加密迁移包到: $displayPath',
      'Exported encrypted migration bundle to: $displayPath',
    );
  } else {
    if (!context.mounted) return true;
    message = i18n.pick(
      '已成功导出到: $displayPath',
      'Exported to: $displayPath',
    );
  }

  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(backgroundColor: snackColor, content: Text(message)),
  );
  return true;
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
        (widget.state.profiles.isNotEmpty
            ? widget.state.profiles.first.id
            : null);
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

  bool get _canConfirm {
    if (_isDeriving) return false;
    if (widget.kind == ConfigExportKind.agentYaml && _resolvedProfile == null) {
      return false;
    }
    return switch (_mode) {
      ConfigExportSecurityMode.sanitized => true,
      ConfigExportSecurityMode.plaintextWithSecrets =>
        _acknowledgePlaintextRisk,
      ConfigExportSecurityMode.encryptedBundle =>
        ConfigCryptoService.validateExportPassphrase(_passphraseCtrl.text) ==
                null &&
            _confirmCtrl.text == _passphraseCtrl.text,
    };
  }

  Future<void> _submit() async {
    if (!_canConfirm) return;
    final i18n = AppI18n();
    final includeSecrets =
        _mode == ConfigExportSecurityMode.plaintextWithSecrets;

    if (_mode == ConfigExportSecurityMode.encryptedBundle) {
      setState(() {
        _isDeriving = true;
        _deriveError = null;
      });
      try {
        final jsonText = await widget.state.configRepo
            .exportEncryptedBundleJson(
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
        final jsonText = widget.state.configRepo.exportBundleJson(
          includeSecrets: includeSecrets,
        );
        Navigator.of(context).pop(
          ConfigExportPayload(
            fileName: includeSecrets
                ? 'webrtc_gateway_full_config.secrets.json'
                : 'webrtc_gateway_full_config.json',
            dialogTitle: includeSecrets
                ? i18n.pick(
                    '导出完整配置（明文含凭据）',
                    'Export Full Config (Plaintext with Secrets)',
                  )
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
                ? i18n.pick(
                    '导出 agent.yaml（明文含凭据）',
                    'Export agent.yaml (Plaintext with Secrets)',
                  )
                : i18n.pick(
                    '导出源项目 agent.yaml（脱敏）',
                    'Export agent.yaml (Sanitized)',
                  ),
            bytes: Uint8List.fromList(utf8.encode(yamlText)),
            securityMode: _mode,
          ),
        );
      case ConfigExportKind.signalYaml:
        final yamlText = widget.state.signalConfig.toYamlString(
          includeSecrets: includeSecrets,
        );
        Navigator.of(context).pop(
          ConfigExportPayload(
            fileName: 'server.yaml',
            dialogTitle: includeSecrets
                ? i18n.pick(
                    '导出 server.yaml（明文含凭据）',
                    'Export server.yaml (Plaintext with Secrets)',
                  )
                : i18n.pick(
                    '导出源项目 server.yaml（脱敏）',
                    'Export server.yaml (Sanitized)',
                  ),
            bytes: Uint8List.fromList(utf8.encode(yamlText)),
            securityMode: _mode,
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final colorScheme = Theme.of(context).colorScheme;
    final muted = colorScheme.onSurfaceVariant;

    final title = switch (widget.kind) {
      ConfigExportKind.fullBundle => i18n.pick(
        '导出完整配置',
        'Export Full Configuration',
      ),
      ConfigExportKind.agentYaml => i18n.pick(
        '导出源项目 agent.yaml',
        'Export agent.yaml',
      ),
      ConfigExportKind.signalYaml => i18n.pick(
        '导出源项目 server.yaml',
        'Export server.yaml',
      ),
    };

    return PopScope(
      canPop: !_isDeriving,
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
                    '省略所有密钥、访问密码、TURN 密码、含认证代理与本机路径，适合分享或排查问题。',
                    'Omits passwords, cluster secrets, credentialed proxies, and local paths. Safe to share.',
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
                    selected:
                        _mode == ConfigExportSecurityMode.encryptedBundle,
                    enabled: !_isDeriving,
                    icon: Icons.enhanced_encryption_rounded,
                    accentColor: Colors.blueAccent,
                    title: i18n.pick(
                      '口令加密迁移包（.enc.json，推荐跨设备迁移）',
                      'Encrypted Migration Bundle (.enc.json)',
                    ),
                    subtitle: i18n.pick(
                      '使用 Argon2id + AES-256-GCM 加密全部凭据，支持跨平台无损迁移（不含分享记录与本机路径）。',
                      'Encrypts all credentials with Argon2id + AES-256-GCM for cross-platform migration (omits issued shares and local paths).',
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
                  selected:
                      _mode == ConfigExportSecurityMode.plaintextWithSecrets,
                  enabled: !_isDeriving,
                  icon: Icons.warning_amber_rounded,
                  accentColor: Colors.orange.shade800,
                  title: i18n.pick(
                    '明文含凭据导出（高风险）',
                    'Plaintext with Credentials (High Risk)',
                  ),
                  subtitle: i18n.pick(
                    '在导出文件中以可读明文写入密钥与密码（不含分享记录与本机路径），请仅在受信任环境使用。',
                    'Writes secrets and passwords in readable plaintext (omits issued shares and local paths). Use only in trusted environments.',
                  ),
                  onTap: () => setState(() {
                    _mode = ConfigExportSecurityMode.plaintextWithSecrets;
                    _deriveError = null;
                  }),
                ),
                if (_mode == ConfigExportSecurityMode.encryptedBundle) ...[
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
                        tooltip: _obscurePassphrase
                            ? i18n.pick('显示口令', 'Show')
                            : i18n.pick('隐藏口令', 'Hide'),
                        icon: Icon(
                          _obscurePassphrase
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () => setState(
                          () => _obscurePassphrase = !_obscurePassphrase,
                        ),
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
                        tooltip: _obscureConfirm
                            ? i18n.pick('显示口令', 'Show')
                            : i18n.pick('隐藏口令', 'Hide'),
                        icon: Icon(
                          _obscureConfirm
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () => setState(
                          () => _obscureConfirm = !_obscureConfirm,
                        ),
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
                if (_mode == ConfigExportSecurityMode.plaintextWithSecrets) ...[
                  const SizedBox(height: 12),
                  Material(
                    color: Colors.orange.withValues(alpha: 0.12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: BorderSide(
                        color: Colors.orange.withValues(alpha: 0.45),
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      child: CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: _acknowledgePlaintextRisk,
                        onChanged: _isDeriving
                            ? null
                            : (val) => setState(
                                () => _acknowledgePlaintextRisk = val ?? false,
                              ),
                        title: Text(
                          i18n.pick(
                            '我已知晓导出文件包含明文密钥与密码，将自行妥善保管',
                            'I understand the exported file contains plaintext secrets and passwords',
                          ),
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                if (_deriveError != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _deriveError!,
                    style: TextStyle(color: colorScheme.error, fontSize: 12),
                  ),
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
      color: selected
          ? accentColor.withValues(alpha: 0.09)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: enabled ? onTap : null,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? accentColor.withValues(alpha: 0.75)
                  : colorScheme.outlineVariant,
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
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                      ),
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

/// Prompts the user for the decryption passphrase of an `.enc.json` migration
/// bundle. Does not trim the input passphrase.
Future<String?> showDecryptPassphraseDialog(
  BuildContext context, {
  required String fileName,
  String? errorText,
}) => showDialog<String>(
  context: context,
  barrierDismissible: false,
  builder: (ctx) =>
      _DecryptPassphraseDialog(fileName: fileName, errorText: errorText),
);

class _DecryptPassphraseDialog extends StatefulWidget {
  final String fileName;
  final String? errorText;

  const _DecryptPassphraseDialog({required this.fileName, this.errorText});

  @override
  State<_DecryptPassphraseDialog> createState() =>
      _DecryptPassphraseDialogState();
}

class _DecryptPassphraseDialogState extends State<_DecryptPassphraseDialog> {
  final _ctrl = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _ctrl.clear();
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    if (_ctrl.text.isEmpty) return;
    Navigator.of(context).pop(_ctrl.text);
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final colorScheme = Theme.of(context).colorScheme;
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          const Icon(Icons.lock_open_rounded, color: Colors.blueAccent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              i18n.pick('解密加密迁移包', 'Decrypt Migration Bundle'),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                i18n.pick(
                  '请输入用于解锁 "${widget.fileName}" 的加密口令：',
                  'Enter the passphrase to unlock "${widget.fileName}":',
                ),
                style: const TextStyle(fontSize: 13),
              ),
              if (widget.errorText != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colorScheme.errorContainer.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    widget.errorText!,
                    style: TextStyle(
                      color: colorScheme.onErrorContainer,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _ctrl,
                autofocus: true,
                obscureText: _obscure,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: i18n.pick('解密口令', 'Passphrase'),
                  border: const OutlineInputBorder(),
                  isDense: true,
                  suffixIcon: IconButton(
                    tooltip: _obscure
                        ? i18n.pick('显示口令', 'Show')
                        : i18n.pick('隐藏口令', 'Hide'),
                    icon: Icon(
                      _obscure
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: Text(i18n.t('common_cancel')),
        ),
        FilledButton.icon(
          onPressed: _ctrl.text.isEmpty ? null : _submit,
          icon: const Icon(Icons.lock_open_rounded, size: 16),
          label: Text(i18n.pick('解密并导入', 'Decrypt & Import')),
        ),
      ],
    );
  }
}

bool _importDialogInFlight = false;

/// Unified import helper shared across Settings, Agents, and Signal views.
/// Guards against active processes up front, retries wrong passphrases in place
/// without re-picking the file, and returns silently on cancellation.
Future<Map<String, dynamic>?> importConfigWithDialog(
  BuildContext context,
  AppState state, {
  VoidCallback? onImported,
  @visibleForTesting ConfigPickFileCallback? pickFilePath,
}) async {
  if (_importDialogInFlight) return null;
  _importDialogInFlight = true;
  try {
    final i18n = AppI18n();
    if (state.supervisor.hasActiveProcesses) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.orange.shade800,
          content: Text(
            i18n.pick(
              '请先停止所有运行中的穿透节点和信令服务后再导入配置。',
              'Stop all running agents and the signal server before importing configuration.',
            ),
          ),
        ),
      );
      return null;
    }

    final String? selectedPath;
    if (pickFilePath != null) {
      selectedPath = await pickFilePath();
    } else {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['yaml', 'yml', 'json'],
      );
      selectedPath = result.isNotEmpty ? result.first.path : null;
    }
    if (selectedPath == null || selectedPath.isEmpty || !context.mounted) {
      return null;
    }
    final path = selectedPath;

    String? authError;
    while (true) {
      if (!context.mounted) return null;
      try {
        final summary = await state.importConfigFile(
          path,
          onPassphraseRequired: () {
            if (!context.mounted) return Future<String?>.value(null);
            return showDecryptPassphraseDialog(
              context,
              fileName: p.basename(path),
              errorText: authError,
            );
          },
        );
        if (!context.mounted) return null;
        if (summary['cancelled'] == true) {
          return null;
        }

        onImported?.call();

        final agentsCount = summary['agents'] as int? ?? 0;
        final signalUpdated = summary['signal'] as bool? ?? false;
        final settingsUpdated = summary['settings'] as bool? ?? false;
        final encrypted = summary['encrypted'] == true;

        final parts = <String>[];
        if (agentsCount > 0) {
          parts.add('$agentsCount ${i18n.pick('个节点', 'agent(s)')}');
        }
        if (signalUpdated) parts.add(i18n.pick('信令服务配置', 'signal config'));
        if (settingsUpdated) parts.add(i18n.pick('全局偏好设置', 'app settings'));

        final encryptedSuffix = encrypted
            ? i18n.pick('（已解密迁移包）', ' (decrypted bundle)')
            : '';
        final readySuffix = summary['ignored_ready_file'] == true
            ? i18n.pick('（已忽略外部 ready_file）', ' (external ready_file ignored)')
            : '';

        final saveError = state.configRepo.lastSaveError;
        if (saveError != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: Colors.orange.shade800,
              content: Text(
                i18n.pick(
                  '配置已加载到当前会话，但保存到磁盘失败：$saveError',
                  'Configuration loaded into this session, but saving to disk failed: $saveError',
                ),
              ),
            ),
          );
          return summary;
        }

        final msg = parts.isNotEmpty
            ? '${i18n.pick('已成功导入:', 'Imported:')} ${parts.join(', ')}$encryptedSuffix$readySuffix'
            : i18n.pick('未在配置文件中识别到可导入项', 'No importable items found.');

        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
        return summary;
      } on EncryptedConfigAuthException {
        authError = i18n.pick(
          '口令不正确或密文已损坏，请重新输入口令。',
          'Incorrect passphrase or corrupted ciphertext. Please try again.',
        );
      } on EncryptedConfigFormatException catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: Colors.redAccent,
              content: Text(
                i18n.pick(
                  '加密迁移包格式无效或不受支持：${error.message}',
                  'Invalid or unsupported encrypted bundle: ${error.message}',
                ),
              ),
            ),
          );
        }
        return null;
      } catch (error) {
        if (context.mounted) {
          final detail = error is FormatException
              ? error.message
              : error is StateError
              ? error.message
              : error.toString();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: Colors.redAccent,
              content: Text(
                i18n.pick('导入配置文件失败：$detail', 'Import failed: $detail'),
              ),
            ),
          );
        }
        return null;
      }
    }
  } finally {
    _importDialogInFlight = false;
  }
}
