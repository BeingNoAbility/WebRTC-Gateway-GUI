import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/i18n.dart';
import '../../models/agent_profile.dart';
import '../../models/issued_share_record.dart';
import '../../services/gateway_share_service.dart';
import '../../state/app_state.dart';

class ShareDialog extends StatefulWidget {
  final AgentProfile profile;

  const ShareDialog({super.key, required this.profile});

  static void show(BuildContext context, AgentProfile profile) {
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => ShareDialog(profile: profile),
      ),
    );
  }

  @override
  State<ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends State<ShareDialog> {
  final _note = TextEditingController();
  final _path = TextEditingController();
  final _maxConnections = TextEditingController();
  final _previousLink = TextEditingController();
  CapabilityShare? _share;
  String? _error;
  int _expireHours = 24;
  bool _readOnly = true;
  bool _busy = false;

  @override
  void dispose() {
    _note.dispose();
    _path.dispose();
    _maxConnections.dispose();
    _previousLink.dispose();
    super.dispose();
  }

  Future<void> _mint(AgentProfile profile, GatewayShareService shares) async {
    if (_busy) return;
    final i18n = AppI18n();
    final connectionLimit = _maxConnections.text.trim();
    final maxConnections = int.tryParse(connectionLimit);
    if (connectionLimit.isNotEmpty &&
        (maxConnections == null || maxConnections < 0)) {
      setState(() {
        _error = i18n.pick(
          '并发访客上限须为非负整数。',
          'Enter a non-negative connection limit.',
        );
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final issued = await shares.mint(
        profile,
        lifetime: Duration(hours: _expireHours),
        path: _path.text.trim(),
        readOnly: _readOnly,
        maxConnections: maxConnections,
      );
      if (mounted) {
        context.read<AppState>().recordIssuedShare(
          IssuedShareRecord(
            id: issued.id,
            profileId: profile.id,
            nodeId: profile.nodeId,
            url: issued.url,
            note: _note.text.trim(),
            pathScope: _path.text.trim(),
            readOnly: _readOnly,
            maxConnections: maxConnections,
            createdAt: DateTime.now().toUtc(),
            expiresAt: issued.expiresAt,
          ),
        );
        setState(() {
          _share = issued;
          _note.clear();
        });
      }
    } on StateError catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = i18n.pick(
            '签发失败，请检查核心程序、门户地址及分享范围。',
            'Could not issue the link. Check the core, Portal URL, and share scope.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revoke(
    AgentProfile profile,
    GatewayShareService shares, {
    CapabilityShare? issued,
    String? rawUrl,
  }) async {
    if (_busy) return;
    final i18n = AppI18n();
    final CapabilityShare share;
    try {
      share =
          issued ??
          GatewayShareService.parseShare(
            profile,
            (rawUrl ?? _previousLink.text).trim(),
          );
    } on FormatException {
      setState(() {
        _error = i18n.pick(
          '请输入此节点的临时分享链接。',
          'Enter a temporary share link for this node.',
        );
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(i18n.pick('撤销临时分享？', 'Revoke temporary link?')),
          content: Text(
            i18n.pick(
              '链接将失效，使用此链接的访客会断开。',
              'The link will become invalid and its visitors will disconnect.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(i18n.t('common_cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(i18n.pick('撤销链接', 'Revoke link')),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      await shares.revoke(profile, share);
      if (!mounted) return;
      context.read<AppState>().markShareRevoked(share.id);
      setState(() {
        if (_share?.id == share.id) _share = null;
        if (issued == null) _previousLink.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(i18n.pick('已撤销链接', 'Link revoked'))),
      );
    } on StateError catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = i18n.pick(
            '核心程序未能撤销此链接。',
            'The core could not revoke the link.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(AppI18n().pick('已复制到剪贴板', 'Copied to clipboard'))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final state = context.watch<AppState>();
    final id = widget.profile.id;
    final activeProfile = state.supervisor.activeAgentProfile(id);
    final profile = activeProfile ?? widget.profile;
    final pin = activeProfile == null
        ? null
        : GatewayShareService.pinnedAccessUrl(
            activeProfile,
            state.getRuntimeState(id).pinnedPortalUrl,
          );
    final share = _share;
    final url = share?.url ?? pin ?? profile.directPortalUrl;
    final portal = Uri.tryParse(url);
    final remoteHttp =
        portal != null &&
        portal.scheme == 'http' &&
        portal.host != '::1' &&
        portal.host != 'localhost' &&
        !portal.host.startsWith('127.');
    final expiry = share?.expiresAt.toLocal();
    final localizations = MaterialLocalizations.of(context);
    final formattedExpiry = expiry == null
        ? null
        : '${localizations.formatMediumDate(expiry)} '
              '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(expiry))}';
    final shares = GatewayShareService(state.supervisor.runAgentCommand);
    final isEphemeral = profile.ephemeralIdentity;
    final capDisabled = _busy || isEphemeral;
    final heading = share != null
        ? i18n.pick('临时访客链接', 'Temporary visitor link')
        : pin != null
        ? i18n.pick('公钥钉扎访问链接', 'Pinned access link')
        : i18n.pick('节点访问链接', 'Node access link');

    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(i18n.t('share_dialog_title')),
        scrollable: true,
        content: SizedBox(
          width: 500,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${profile.name} (${profile.nodeId})',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(i18n.t('share_tip')),
              if (profile.allowPublic) ...[
                const SizedBox(height: 8),
                Text(
                  i18n.pick(
                    '此节点允许公开访问，拥有常规链接的访客也可免密访问。',
                    'This node is public. Its regular link also allows access without a password.',
                  ),
                ),
              ],
              if (remoteHttp) ...[
                const SizedBox(height: 8),
                Text(
                  i18n.pick(
                    '远程浏览器需要通过 HTTPS 打开门户。',
                    'Remote browsers need an HTTPS Portal URL.',
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Text(heading, style: Theme.of(context).textTheme.titleSmall),
              if (formattedExpiry != null)
                Text(
                  i18n.pick(
                    '到期时间 $formattedExpiry',
                    'Expires $formattedExpiry',
                  ),
                ),
              const SizedBox(height: 8),
              Center(
                child: SizedBox.square(
                  dimension: 180,
                  child: QrImageView(
                    data: url,
                    version: QrVersions.auto,
                    size: 180,
                    backgroundColor: Colors.white,
                    errorStateBuilder: (context, _) => Text(
                      i18n.pick('链接过长，请复制文本。', 'Link too long for a QR code.'),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SelectableText(url, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => unawaited(_copy(url)),
                    icon: const Icon(Icons.link_rounded),
                    label: Text(i18n.t('share_link_btn')),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => unawaited(
                      _copy(
                        '${profile.name} (${profile.nodeId})\n$url'
                        '${formattedExpiry == null ? '' : '\n$formattedExpiry'}',
                      ),
                    ),
                    icon: const Icon(Icons.copy_all_rounded),
                    label: Text(i18n.t('share_card_btn')),
                  ),
                  if (share != null)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => unawaited(
                              _revoke(profile, shares, issued: share),
                            ),
                      child: Text(i18n.pick('撤销链接', 'Revoke link')),
                    ),
                ],
              ),
              const Divider(height: 24),
              Text(
                i18n.pick('签发临时分享', 'Issue a temporary link'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              if (isEphemeral) ...[
                const SizedBox(height: 6),
                Text(
                  i18n.pick(
                    '此节点启用了临时内存身份 (-ephemeral-identity)，不支持签发或撤销持久化临时分享链接。',
                    'This node uses ephemeral identity (-ephemeral-identity) and cannot issue or revoke persistent share links.',
                  ),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontSize: 12,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              DropdownButtonFormField<int>(
                initialValue: _expireHours,
                decoration: InputDecoration(
                  labelText: i18n.pick('有效时长', 'Lifetime'),
                ),
                items: [
                  for (final hours in [1, 12, 24, 168])
                    DropdownMenuItem(
                      value: hours,
                      child: Text(
                        hours == 168
                            ? i18n.pick('7 天', '7 days')
                            : i18n.pick('$hours 小时', '$hours hours'),
                      ),
                    ),
                ],
                onChanged: capDisabled
                    ? null
                    : (value) {
                        if (value != null) setState(() => _expireHours = value);
                      },
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _note,
                enabled: !capDisabled,
                decoration: InputDecoration(
                  labelText: i18n.pick('链接备注（可选）', 'Note (optional)'),
                  hintText: i18n.pick('例如：给朋友看相册 / 临时演示', 'e.g. Demo for friend'),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _path,
                enabled: !capDisabled,
                decoration: InputDecoration(
                  labelText: i18n.pick('路径范围（可选）', 'Path scope (optional)'),
                  hintText: '/public',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _maxConnections,
                enabled: !capDisabled,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: i18n.pick(
                    '并发访客上限（可选）',
                    'Concurrent visitor limit (optional)',
                  ),
                ),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _readOnly,
                onChanged: capDisabled
                    ? null
                    : (value) => setState(() => _readOnly = value ?? false),
                title: Text(i18n.pick('只读访问', 'Read-only access')),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton(
                  onPressed: capDisabled
                      ? null
                      : () => unawaited(_mint(profile, shares)),
                  child: Text(i18n.pick('签发链接', 'Issue link')),
                ),
              ),
              Builder(
                builder: (context) {
                  final records = state.issuedSharesFor(profile.id);
                  if (records.isEmpty) return const SizedBox.shrink();
                  final cs = Theme.of(context).colorScheme;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Divider(height: 24),
                      Text(
                        i18n.pick(
                          '本机已签发临时链接 (${records.length})',
                          'Issued Temporary Links (${records.length})',
                        ),
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      for (final rec in records.take(10))
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: cs.outlineVariant.withValues(alpha: 0.65),
                            ),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          rec.note.isNotEmpty
                                              ? rec.note
                                              : (rec.pathScope.isNotEmpty
                                                    ? rec.pathScope
                                                    : rec.id),
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 13,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1,
                                          ),
                                          decoration: BoxDecoration(
                                            color: (rec.revoked
                                                    ? Colors.redAccent
                                                    : rec.isExpired
                                                    ? Colors.grey
                                                    : Colors.green)
                                                .withValues(alpha: 0.14),
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                          ),
                                          child: Text(
                                            rec.revoked
                                                ? i18n.pick('已撤销', 'Revoked')
                                                : rec.isExpired
                                                ? i18n.pick('已过期', 'Expired')
                                                : i18n.pick('生效中', 'Active'),
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w600,
                                              color: rec.revoked
                                                  ? Colors.redAccent
                                                  : rec.isExpired
                                                  ? cs.onSurfaceVariant
                                                  : Colors.green,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${i18n.pick("到期", "Expires")}: '
                                      '${localizations.formatMediumDate(rec.expiresAt.toLocal())} '
                                      '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(rec.expiresAt.toLocal()))}'
                                      '${rec.readOnly ? i18n.pick(" · 只读", " · Read-only") : ""}',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (rec.isActive) ...[
                                IconButton(
                                  tooltip: i18n.pick('复制链接', 'Copy link'),
                                  icon: const Icon(
                                    Icons.copy_rounded,
                                    size: 18,
                                  ),
                                  onPressed: () => unawaited(_copy(rec.url)),
                                ),
                                IconButton(
                                  tooltip: i18n.pick('撤销链接', 'Revoke link'),
                                  icon: const Icon(
                                    Icons.block_rounded,
                                    size: 18,
                                    color: Colors.redAccent,
                                  ),
                                  onPressed: capDisabled
                                      ? null
                                      : () => unawaited(
                                          _revoke(
                                            profile,
                                            shares,
                                            rawUrl: rec.url,
                                          ),
                                        ),
                                ),
                              ] else
                                IconButton(
                                  tooltip: i18n.pick('删除记录', 'Remove record'),
                                  icon: Icon(
                                    Icons.delete_outline,
                                    size: 18,
                                    color: cs.onSurfaceVariant,
                                  ),
                                  onPressed: () =>
                                      state.removeIssuedShare(rec.id),
                                ),
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(i18n.pick('撤销先前分享', 'Revoke a previous link')),
                children: [
                  TextField(
                    controller: _previousLink,
                    enabled: !capDisabled,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: i18n.pick('临时分享链接', 'Temporary share URL'),
                    ),
                  ),
                  TextButton(
                    onPressed: capDisabled
                        ? null
                        : () => unawaited(_revoke(profile, shares)),
                    child: Text(i18n.pick('撤销链接', 'Revoke link')),
                  ),
                ],
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (_busy) const LinearProgressIndicator(),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(i18n.t('common_close')),
          ),
        ],
      ),
    );
  }
}
