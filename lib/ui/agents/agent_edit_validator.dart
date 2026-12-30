import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../../core/validators.dart';
import '../../models/agent_profile.dart';

/// Walks the [Element] subtree rooted at [sectionKey] (including offstage
/// collapsed `ExpansionTile` children when `maintainState: true`) to report
/// whether any [FormFieldState] inside that section currently has an error.
bool sectionHasFormError(GlobalKey sectionKey) {
  var found = false;
  void visit(Element el) {
    if (found) return;
    if (el is StatefulElement) {
      final state = el.state;
      if (state is FormFieldState<Object?> && state.hasError) {
        found = true;
        return;
      }
    }
    el.visitChildren(visit);
  }

  sectionKey.currentContext?.visitChildElements(visit);
  return found;
}

/// Validates cross-field and advanced Fail-Closed rules for [AgentEditDialog].
///
/// Returns `isAdvanced: true` whenever the failing rule belongs inside the
/// collapsible `AgentAdvancedSection` so the dialog can auto-expand it.
({String message, bool isAdvanced})? validateAgentEditExtraFields({
  required AppI18n i18n,
  required TunnelMode mode,
  required bool isHttpsTarget,
  required bool insecureTarget,
  required String sni,
  required String accessSecret,
  required bool allowPublic,
  required bool ephemeralIdentity,
  required String identityKey,
  required String stateFile,
  required String maxStreamsText,
  required String stunServersText,
  required String turnUrl,
  required String turnUser,
  required String turnPass,
}) {
  if (mode == TunnelMode.target && !isHttpsTarget && (insecureTarget || sni.trim().isNotEmpty)) {
    return (
      message: i18n.pick(
        '-sni 和 -insecure-target 仅适用于 https:// 目标地址',
        '-sni and -insecure-target are only valid for https:// targets.',
      ),
      isAdvanced: false,
    );
  }

  final maxStreamsCount = int.tryParse(maxStreamsText.trim());
  if (maxStreamsCount == null || maxStreamsCount < 1 || maxStreamsCount > 16384) {
    return (
      message: i18n.pick(
        '最大并发流 (-max-streams) 须为 1～16384',
        'Max streams (-max-streams) must be between 1 and 16384.',
      ),
      isAdvanced: true,
    );
  }

  final stunErr = GatewayValidators.validateStunServers(stunServersText, i18n: i18n);
  if (stunErr != null) return (message: stunErr, isAdvanced: true);

  final turnErr = GatewayValidators.validateTurnUrl(turnUrl, i18n: i18n);
  if (turnErr != null) return (message: turnErr, isAdvanced: true);

  if (turnUrl.trim().isNotEmpty) {
    if (turnUser.trim().isEmpty) {
      return (
        message: i18n.pick(
          '配置 TURN 时须填写 TURN 用户名',
          'TURN username is required when TURN URL is set.',
        ),
        isAdvanced: true,
      );
    }
    final turnPassErr = GatewayValidators.validateSecretHygiene(
      turnPass,
      fieldLabelZh: 'TURN 凭证',
      fieldLabelEn: 'TURN password',
      required: true,
      i18n: i18n,
    );
    if (turnPassErr != null) return (message: turnPassErr, isAdvanced: true);
  }

  if (!ephemeralIdentity) {
    final keyErr = GatewayValidators.validateLocalPathType(
      identityKey,
      expectDirectory: false,
      fieldLabelZh: '身份私钥路径',
      fieldLabelEn: 'Identity key path',
      i18n: i18n,
    );
    if (keyErr != null) return (message: keyErr, isAdvanced: true);
  }

  final stateErr = GatewayValidators.validateLocalPathType(
    stateFile,
    expectDirectory: false,
    fieldLabelZh: '能力状态文件路径',
    fieldLabelEn: 'State file path',
    i18n: i18n,
  );
  if (stateErr != null) return (message: stateErr, isAdvanced: true);

  if (accessSecret.trim().isEmpty && !allowPublic) {
    return (
      message: i18n.pick(
        '请设置访客密码，或勾选“确认允许公开免密访问”后再保存',
        'Please set a visitor password or confirm public mode before saving.',
      ),
      isAdvanced: false,
    );
  }

  return null;
}

/// Resolves the banner message shown inside [AgentEditDialog] when save
/// validation fails.
String resolveAgentSaveBannerMessage({
  required AppI18n i18n,
  required bool formValid,
  required bool hitAdvanced,
  required ({String message, bool isAdvanced})? extraErr,
}) {
  if (extraErr != null && (extraErr.isAdvanced || formValid)) {
    return extraErr.message;
  }
  if (hitAdvanced) {
    return i18n.pick(
      '高级配置存在无效项，已自动展开，请修正标红字段后再保存。',
      'Invalid fields in Advanced Options (expanded above). Fix highlighted fields before saving.',
    );
  }
  return i18n.pick(
    '表单中存在无效项，请修正上方标红字段后再保存。',
    'Please fix the highlighted fields above before saving.',
  );
}

/// Lightweight bilingual confirmation dialog shown when pressing `Esc` in
/// [AgentEditDialog] with unsaved edits.
Future<bool> confirmDiscardAgentEdits(BuildContext context) async {
  final i18n = AppI18n();
  final discard = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      title: Text(i18n.pick('放弃未保存更改？', 'Discard unsaved changes?')),
      content: Text(
        i18n.pick(
          '当前节点配置有未保存的修改，确定要放弃并关闭吗？',
          'You have unsaved edits to this node configuration. Discard them and close?',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(i18n.pick('继续编辑', 'Keep Editing')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(i18n.pick('放弃更改', 'Discard')),
        ),
      ],
    ),
  );
  return discard == true;
}

/// Title header for [AgentEditDialog] supporting add, edit, and read-only modes.
class AgentEditDialogTitle extends StatelessWidget {
  final bool readOnly;
  final bool isNew;

  const AgentEditDialogTitle({super.key, required this.readOnly, required this.isNew});

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    return Row(
      children: [
        Icon(
          readOnly
              ? Icons.visibility_outlined
              : isNew
              ? Icons.add_circle_outline
              : Icons.edit_note_rounded,
          color: Colors.blueAccent,
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            readOnly
                ? i18n.pick('查看运行中节点配置（只读）', 'Node Configuration (Read-Only)')
                : isNew
                ? i18n.pick('添加新穿透节点', 'Add Tunnel Agent')
                : i18n.pick('编辑穿透节点配置', 'Edit Tunnel Agent'),
          ),
        ),
      ],
    );
  }
}

/// Fixed error banner rendered inside [AgentEditDialog] below the scrollable
/// form and above dialog actions so validation feedback is never hidden behind
/// the modal dialog.
class AgentSaveErrorBanner extends StatelessWidget {
  final String message;
  final VoidCallback onDismiss;

  const AgentSaveErrorBanner({super.key, required this.message, required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final i18n = AppI18n();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: cs.errorContainer.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.error.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 18, color: cs.onErrorContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12.5, height: 1.35, color: cs.onErrorContainer),
            ),
          ),
          IconButton(
            tooltip: i18n.t('common_close'),
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            onPressed: onDismiss,
            icon: Icon(Icons.close_rounded, size: 16, color: cs.onErrorContainer),
          ),
        ],
      ),
    );
  }
}
