import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';

export 'package:file_picker/file_picker.dart' show FileType, PlatformFile;

typedef SafePickFilesFn = Future<List<PlatformFile>> Function({
  String? dialogTitle,
  FileType type,
  List<String>? allowedExtensions,
});

typedef SafePickDirectoryFn = Future<Uri?> Function({String? dialogTitle});

typedef SafeSaveFileFn = Future<Uri?> Function({
  String? dialogTitle,
  required String fileName,
  required Uint8List bytes,
});

/// Safe wrapper around `file_picker` that isolates native picker failures
/// (e.g. missing Linux `xdg-desktop-portal` or macOS dialog errors) so UI
/// callers never crash with unhandled platform exceptions.
class SafeFilePicker {
  @visibleForTesting
  static SafePickFilesFn? pickFilesOverride;

  @visibleForTesting
  static SafePickDirectoryFn? pickDirectoryOverride;

  @visibleForTesting
  static SafeSaveFileFn? saveFileOverride;

  @visibleForTesting
  static void resetOverrides() {
    pickFilesOverride = null;
    pickDirectoryOverride = null;
    saveFileOverride = null;
  }

  static void _showError(BuildContext? context, Object error) {
    if (context == null || !context.mounted) return;
    final i18n = AppI18n();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: Colors.redAccent,
        content: Text(
          i18n.pick(
            '无法打开系统文件选择器（Linux 环境请确认已安装 xdg-desktop-portal）：$error',
            'Could not open system file dialog (on Linux ensure xdg-desktop-portal is installed): $error',
          ),
        ),
      ),
    );
  }

  static String _resolveDialogTitle(
    String? dialogTitle, {
    required String fallbackZh,
    required String fallbackEn,
  }) {
    final trimmed = dialogTitle?.trim();
    if (trimmed != null && trimmed.isNotEmpty) return trimmed;
    return AppI18n().pick(fallbackZh, fallbackEn);
  }

  static Future<List<PlatformFile>> pickFiles({
    BuildContext? context,
    String? dialogTitle,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
  }) async {
    final resolvedTitle = _resolveDialogTitle(
      dialogTitle,
      fallbackZh: '选择文件',
      fallbackEn: 'Select File',
    );
    try {
      final fn = pickFilesOverride;
      if (fn != null) {
        return await fn(
          dialogTitle: resolvedTitle,
          type: type,
          allowedExtensions: allowedExtensions,
        );
      }
      return await FilePicker.pickFiles(
        dialogTitle: resolvedTitle,
        type: type,
        allowedExtensions: allowedExtensions,
      );
    } catch (error) {
      _showError(context, error);
      return const [];
    }
  }

  static Future<Uri?> pickDirectory({BuildContext? context, String? dialogTitle}) async {
    final resolvedTitle = _resolveDialogTitle(
      dialogTitle,
      fallbackZh: '选择文件夹',
      fallbackEn: 'Select Folder',
    );
    try {
      final fn = pickDirectoryOverride;
      if (fn != null) {
        return await fn(dialogTitle: resolvedTitle);
      }
      return await FilePicker.pickDirectory(dialogTitle: resolvedTitle);
    } catch (error) {
      _showError(context, error);
      return null;
    }
  }

  static Future<Uri?> saveFile({
    BuildContext? context,
    String? dialogTitle,
    required String fileName,
    required Uint8List bytes,
    bool rethrowOnError = false,
  }) async {
    final resolvedTitle = _resolveDialogTitle(
      dialogTitle,
      fallbackZh: '保存文件',
      fallbackEn: 'Save File',
    );
    try {
      final fn = saveFileOverride;
      if (fn != null) {
        return await fn(dialogTitle: resolvedTitle, fileName: fileName, bytes: bytes);
      }
      return await FilePicker.saveFile(
        dialogTitle: resolvedTitle,
        fileName: fileName,
        bytes: bytes,
      );
    } catch (error) {
      if (rethrowOnError) rethrow;
      _showError(context, error);
      return null;
    }
  }
}
