import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/i18n.dart';
import '../../models/agent_profile.dart';
import '../../services/config_crypto_service.dart';
import '../../services/config_repository.dart';
import '../../state/app_state.dart';
import 'config_export_dialog.dart';
import 'safe_file_picker.dart';

export 'config_export_dialog.dart';

typedef ConfigSaveFileCallback = Future<Uri?> Function({
  required String dialogTitle,
  required String fileName,
  required Uint8List bytes,
});

typedef ConfigPickFileCallback = Future<String?> Function();
typedef ConfigChmodCallback = Future<bool> Function(String filePath);
typedef ConfigWriteBytesCallback = Future<void> Function(String filePath, Uint8List bytes);

Future<void> _defaultWriteSecretFile(String filePath, Uint8List bytes) async {
  await File(filePath).writeAsBytes(bytes, flush: true);
}

/// Translates filesystem write failures (e.g. `PathAccessException`, `ENOSPC`,
/// `EROFS`, `ENOENT`) into concise localized user-facing messages.
String formatFileWriteError(Object error, {AppI18n? i18n}) {
  final l = i18n ?? AppI18n();
  if (error is FileSystemException) {
    final code = error.osError?.errorCode;
    final path = error.path?.trim();
    final pathSuffix = (path != null && path.isNotEmpty) ? ' ($path)' : '';
    if (error is PathAccessException ||
        code == 13 ||
        code == 1 ||
        (Platform.isWindows && code == 5)) {
      return '${l.pick('目标路径没有写入权限，请更换可写目录或检查文件权限', 'Permission denied for target path. Choose a writable folder or check file permissions')}$pathSuffix';
    }
    if (code == 28 || (Platform.isWindows && code == 112)) {
      return '${l.pick('磁盘空间不足，请清理空间或更换保存位置', 'Not enough disk space available. Free up space or choose another location')}$pathSuffix';
    }
    if (code == 30 || (Platform.isWindows && code == 19)) {
      return '${l.pick('目标位置位于只读文件系统，无法写入文件', 'Read-only filesystem: target location cannot be written')}$pathSuffix';
    }
    if (error is PathNotFoundException || code == 2 || (Platform.isWindows && code == 3)) {
      return '${l.pick('目标目录或路径不存在，请重新选择保存位置', 'Target directory or path does not exist. Choose another save location')}$pathSuffix';
    }
    if (code == 21) {
      return '${l.pick('目标路径是一个目录而非文件，请指定有效文件名', 'Target path is a directory, not a file. Specify a valid file name')}$pathSuffix';
    }
    final osMsg = error.osError?.message.trim() ?? '';
    final detail = osMsg.isNotEmpty ? osMsg : error.message.trim();
    if (detail.isNotEmpty) {
      return '$detail$pathSuffix';
    }
    return l.pick(
      '文件系统写入失败，请检查保存路径与磁盘状态',
      'Filesystem write failed. Check target path and disk status',
    );
  }
  if (error is StateError) return error.message;
  if (error is FormatException) return error.message;
  return error.toString();
}

/// Unified export workflow for full GUI bundles (`.json` / `.enc.json`),
/// upstream `agent.yaml`, and upstream `server.yaml`.
Future<bool> showConfigExportDialog(
  BuildContext context, {
  required AppState state,
  required ConfigExportKind kind,
  AgentProfile? fixedProfile,
  @visibleForTesting ConfigSaveFileCallback? saveFile,
  @visibleForTesting ConfigChmodCallback? applyPosixPermissions,
  @visibleForTesting ConfigWriteBytesCallback? writeSecretFile,
  Argon2idParams kdfParams = Argon2idParams.defaultParams,
}) async {
  final i18n = AppI18n();
  if (kind == ConfigExportKind.agentYaml && fixedProfile == null && state.profiles.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(i18n.pick('当前暂无穿透节点，请先添加节点', 'No agents available to export.'))),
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
  if (payload == null) return false;

  Uri? uri;
  bool chmodOk = false;
  String? filePath;
  try {
    if (!context.mounted) return false;
    final saver =
        saveFile ??
        ({required dialogTitle, required fileName, required bytes}) => SafeFilePicker.saveFile(
          dialogTitle: dialogTitle,
          fileName: fileName,
          bytes: bytes,
          rethrowOnError: true,
        );
    final isPlaintextPosix =
        !Platform.isWindows &&
        payload.securityMode == ConfigExportSecurityMode.plaintextWithSecrets;
    // On POSIX, create a 0-byte placeholder first via the native save dialog,
    // lock permissions to 0600, and only then write secret bytes so plaintext
    // credentials never exist on disk under a world-readable umask (TOCTOU fix).
    uri = await saver(
      dialogTitle: payload.dialogTitle,
      fileName: payload.fileName,
      bytes: isPlaintextPosix ? Uint8List(0) : payload.bytes,
    );
    if (uri == null) return false;

    filePath = uri.scheme == 'file' ? uri.toFilePath() : null;
    if (isPlaintextPosix) {
      if (filePath == null) {
        throw StateError(
          i18n.pick(
            '无法向非本地文件路径写入明文凭据：$uri',
            'Cannot write plaintext credentials to non-file URI: $uri',
          ),
        );
      }
      final chmodFn = applyPosixPermissions ?? ConfigRepository.applyPosixSecretPermissions;
      chmodOk = await chmodFn(filePath);
      final writer = writeSecretFile ?? _defaultWriteSecretFile;
      await writer(filePath, payload.bytes);
    }
  } catch (error) {
    if (context.mounted) {
      final friendly = formatFileWriteError(error, i18n: i18n);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.redAccent,
          content: Text(i18n.pick('保存导出文件失败：$friendly', 'Failed to save exported file: $friendly')),
        ),
      );
    }
    return false;
  } finally {
    if (payload.securityMode == ConfigExportSecurityMode.plaintextWithSecrets) {
      payload.bytes.fillRange(0, payload.bytes.length, 0);
    }
  }

  if (!context.mounted) return true;
  final displayPath = filePath ?? uri.toString();

  String message;
  Color? snackColor;
  if (payload.securityMode == ConfigExportSecurityMode.plaintextWithSecrets) {
    if (!Platform.isWindows) {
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
      message = i18n.pick(
        '已导出明文含凭据配置到: $displayPath（请妥善保管）',
        'Exported plaintext config with credentials to: $displayPath (keep it secure)',
      );
    }
  } else if (payload.securityMode == ConfigExportSecurityMode.encryptedBundle) {
    message = i18n.pick(
      '已成功导出加密迁移包到: $displayPath',
      'Exported encrypted migration bundle to: $displayPath',
    );
  } else {
    message = i18n.pick('已成功导出到: $displayPath', 'Exported to: $displayPath');
  }

  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(backgroundColor: snackColor, content: Text(message)));
  return true;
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
  builder: (ctx) => _DecryptPassphraseDialog(fileName: fileName, errorText: errorText),
);

class _DecryptPassphraseDialog extends StatefulWidget {
  final String fileName;
  final String? errorText;

  const _DecryptPassphraseDialog({required this.fileName, this.errorText});

  @override
  State<_DecryptPassphraseDialog> createState() => _DecryptPassphraseDialogState();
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
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).pop(null),
      },
      child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.lock_open_rounded, color: Colors.blueAccent),
            const SizedBox(width: 10),
            Expanded(child: Text(i18n.pick('解密加密迁移包', 'Decrypt Migration Bundle'))),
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
                      tooltip: _obscure ? i18n.pick('显示口令', 'Show') : i18n.pick('隐藏口令', 'Hide'),
                      icon: Icon(
                        _obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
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
      ),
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
      final result = await SafeFilePicker.pickFiles(
        context: context,
        dialogTitle: i18n.pick('选择要导入的配置文件', 'Select Configuration File to Import'),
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

        final encryptedSuffix = encrypted ? i18n.pick('（已解密迁移包）', ' (decrypted bundle)') : '';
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
              content: Text(i18n.pick('导入配置文件失败：$detail', 'Import failed: $detail')),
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
