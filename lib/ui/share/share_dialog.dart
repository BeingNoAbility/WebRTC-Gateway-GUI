import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/i18n.dart';
import '../../core/validators.dart';
import '../../models/agent_profile.dart';
import '../../models/issued_share_record.dart';
import '../../services/desktop_service.dart';
import '../../services/gateway_share_service.dart';
import '../../state/app_state.dart';

enum _LedgerFilter { all, active, inactive }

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
  static const int _customLifetimeSentinel = -1;

  final _note = TextEditingController();
  final _path = TextEditingController();
  final _maxConnections = TextEditingController();
  final _customHours = TextEditingController(text: '48');
  final _previousLink = TextEditingController();
  final _ledgerSearch = TextEditingController();

  CapabilityShare? _share;
  String? _error;
  int _expireMinutes = 24 * 60;
  bool _readOnly = true;
  bool _busy = false;
  _LedgerFilter _ledgerFilter = _LedgerFilter.all;

  @override
  void initState() {
    super.initState();
    // Read-only reconciliation against upstream <state_file> so external revocations
    // performed via CLI or the Web Portal are reflected accurately.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        context.read<AppState>().reconcileSharesFromStateFile(widget.profile),
      );
    });
  }

  @override
  void dispose() {
    _note.dispose();
    _path.dispose();
    _maxConnections.dispose();
    _customHours.dispose();
    _previousLink.dispose();
    _ledgerSearch.dispose();
    super.dispose();
  }

  Duration? _resolveLifetime() {
    if (_expireMinutes != _customLifetimeSentinel) {
      return Duration(minutes: _expireMinutes);
    }
    final hours = int.tryParse(_customHours.text.trim());
    if (hours == null || hours < 1 || hours > 365 * 24) return null;
    return Duration(hours: hours);
  }

  Future<void> _mint(AgentProfile profile, GatewayShareService shares) async {
    if (_busy) return;
    final i18n = AppI18n();
    final lifetime = _resolveLifetime();
    if (lifetime == null) {
      setState(() {
        _error = i18n.pick(
          '自定义有效时长须为 1~8760 小时（最多 365 天）。',
          'Custom lifetime must be 1–8760 hours (up to 365 days).',
        );
      });
      return;
    }
    final pathErr = GatewayValidators.validateCapPathPrefix(
      _path.text.trim(),
      i18n: i18n,
    );
    if (pathErr != null) {
      setState(() => _error = pathErr);
      return;
    }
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
        lifetime: lifetime,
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
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on StateError catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = i18n.pick(
            '签发失败，请检查核心程序、门户源地址及分享范围。',
            'Could not issue the link. Check the core, Portal origin, and share scope.',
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
        if (issued == null && rawUrl == null) _previousLink.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(i18n.pick('已撤销链接', 'Link revoked'))),
      );
    } on StateError catch (error) {
      if (mounted) setState(() => _error = error.message);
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

  String _formatDateTime(BuildContext context, DateTime utc) {
    final local = utc.toLocal();
    final loc = MaterialLocalizations.of(context);
    return '${loc.formatMediumDate(local)} ${loc.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  Widget _buildLeftLinkPanel(
    BuildContext context, {
    required AgentProfile profile,
    required String url,
    required String heading,
    required bool isPinned,
    required bool remoteHttp,
    required String? formattedExpiry,
    required GatewayShareService shares,
  }) {
    final i18n = AppI18n();
    final cs = Theme.of(context).colorScheme;
    final share = _share;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                heading,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (isPinned)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  i18n.pick('TOFU 钉扎', 'PK Pinned'),
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Colors.green,
                  ),
                ),
              ),
          ],
        ),
        if (formattedExpiry != null) ...[
          const SizedBox(height: 4),
          Text(
            i18n.pick('到期时间 $formattedExpiry', 'Expires $formattedExpiry'),
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 10),
        Center(
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: cs.outlineVariant.withValues(alpha: 0.5),
              ),
            ),
            child: SizedBox.square(
              dimension: 172,
              child: url.isEmpty
                  ? Center(
                      child: Text(
                        i18n.pick('请先配置合法门户源地址', 'Configure a valid Portal origin'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12, color: Colors.black54),
                      ),
                    )
                  : QrImageView(
                      data: url,
                      version: QrVersions.auto,
                      size: 172,
                      backgroundColor: Colors.white,
                      errorStateBuilder: (context, _) => Center(
                        child: Text(
                          i18n.pick('链接过长，请复制文本。', 'Link too long for QR.'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.black54,
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.4)),
          ),
          child: SelectableText(
            url,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: 'Consolas',
              fontFamilyFallback: ['Courier New', 'monospace'],
              fontSize: 12,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              onPressed: url.isEmpty ? null : () => unawaited(_copy(url)),
              icon: const Icon(Icons.link_rounded, size: 17),
              label: Text(i18n.t('share_link_btn')),
            ),
            OutlinedButton.icon(
              onPressed: url.isEmpty
                  ? null
                  : () => unawaited(DesktopService.openExternalUrl(url)),
              icon: const Icon(Icons.open_in_browser_rounded, size: 17),
              label: Text(i18n.pick('浏览器打开', 'Open')),
            ),
            OutlinedButton.icon(
              onPressed: url.isEmpty
                  ? null
                  : () => unawaited(
                      _copy(
                        '${profile.name} (${profile.nodeId})\n$url'
                        '${formattedExpiry == null ? '' : '\n$formattedExpiry'}',
                      ),
                    ),
              icon: const Icon(Icons.copy_all_rounded, size: 17),
              label: Text(i18n.t('share_card_btn')),
            ),
            if (share != null)
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () => unawaited(_revoke(profile, shares, issued: share)),
                icon: const Icon(
                  Icons.block_rounded,
                  size: 16,
                  color: Colors.redAccent,
                ),
                label: Text(
                  i18n.pick('撤销当前链接', 'Revoke current'),
                  style: const TextStyle(color: Colors.redAccent),
                ),
              ),
          ],
        ),
        if (profile.allowPublic) ...[
          const SizedBox(height: 10),
          Text(
            i18n.pick(
              '此节点允许公开访问，拥有常规链接的访客也可免密访问。',
              'This node is public. Its regular link also allows access without a password.',
            ),
            style: TextStyle(fontSize: 12, color: Colors.amber.shade800),
          ),
        ],
        if (remoteHttp) ...[
          const SizedBox(height: 6),
          Text(
            i18n.pick(
              '远程浏览器需要通过 HTTPS 打开门户。',
              'Remote browsers need an HTTPS Portal URL.',
            ),
            style: TextStyle(fontSize: 12, color: cs.error),
          ),
        ],
      ],
    );
  }

  Widget _buildMintForm(
    BuildContext context, {
    required AgentProfile profile,
    required GatewayShareService shares,
    required bool isEphemeral,
    required bool capDisabled,
  }) {
    final i18n = AppI18n();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          i18n.pick('签发临时免密链接', 'Issue Temporary Capability Link'),
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.bold,
          ),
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
        const SizedBox(height: 10),
        DropdownButtonFormField<int>(
          initialValue: _expireMinutes,
          decoration: InputDecoration(
            labelText: i18n.pick('有效时长', 'Lifetime'),
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          items: [
            DropdownMenuItem(value: 15, child: Text(i18n.pick('15 分钟', '15 minutes'))),
            DropdownMenuItem(value: 30, child: Text(i18n.pick('30 分钟', '30 minutes'))),
            DropdownMenuItem(value: 60, child: Text(i18n.pick('1 小时', '1 hour'))),
            DropdownMenuItem(value: 12 * 60, child: Text(i18n.pick('12 小时', '12 hours'))),
            DropdownMenuItem(value: 24 * 60, child: Text(i18n.pick('24 小时', '24 hours'))),
            DropdownMenuItem(value: 7 * 24 * 60, child: Text(i18n.pick('7 天', '7 days'))),
            DropdownMenuItem(value: 30 * 24 * 60, child: Text(i18n.pick('30 天', '30 days'))),
            DropdownMenuItem(
              value: _customLifetimeSentinel,
              child: Text(i18n.pick('自定义小时数...', 'Custom hours...')),
            ),
          ],
          onChanged: capDisabled
              ? null
              : (value) {
                  if (value != null) setState(() => _expireMinutes = value);
                },
        ),
        if (_expireMinutes == _customLifetimeSentinel) ...[
          const SizedBox(height: 10),
          TextField(
            controller: _customHours,
            enabled: !capDisabled,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText: i18n.pick('自定义时长（小时，1~8760）', 'Custom lifetime (hours, 1–8760)'),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ],
        const SizedBox(height: 10),
        TextField(
          controller: _note,
          enabled: !capDisabled,
          decoration: InputDecoration(
            labelText: i18n.pick('链接备注（可选）', 'Note (optional)'),
            hintText: i18n.pick('例如：给朋友看相册 / 临时演示', 'e.g. Demo for friend'),
            border: const OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              flex: 3,
              child: TextField(
                controller: _path,
                enabled: !capDisabled,
                decoration: InputDecoration(
                  labelText: i18n.pick('路径范围（可选）', 'Path scope (optional)'),
                  hintText: '/public',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: TextField(
                controller: _maxConnections,
                enabled: !capDisabled,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: i18n.pick('并发上限', 'Max conns'),
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: _readOnly,
          onChanged: capDisabled
              ? null
              : (value) => setState(() => _readOnly = value ?? false),
          title: Text(i18n.pick('只读访问（仅允许 GET/HEAD/OPTIONS，禁 WS）', 'Read-only access')),
        ),
        const SizedBox(height: 4),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton.icon(
            onPressed: capDisabled ? null : () => unawaited(_mint(profile, shares)),
            icon: const Icon(Icons.add_link_rounded, size: 17),
            label: Text(i18n.pick('签发链接', 'Issue link')),
          ),
        ),
      ],
    );
  }

  Widget _buildLedgerSection(
    BuildContext context, {
    required AppState state,
    required AgentProfile profile,
    required GatewayShareService shares,
    required bool capDisabled,
  }) {
    final i18n = AppI18n();
    final cs = Theme.of(context).colorScheme;
    final allRecords = state.issuedSharesFor(profile.id);
    final inactiveCount = allRecords.where((r) => !r.isActive).length;
    final query = _ledgerSearch.text.trim().toLowerCase();
    final filtered = allRecords.where((rec) {
      if (_ledgerFilter == _LedgerFilter.active && !rec.isActive) return false;
      if (_ledgerFilter == _LedgerFilter.inactive && rec.isActive) return false;
      if (query.isNotEmpty) {
        return rec.note.toLowerCase().contains(query) ||
            rec.pathScope.toLowerCase().contains(query) ||
            rec.id.toLowerCase().contains(query);
      }
      return true;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                i18n.pick(
                  '本机已签发临时链接 (${allRecords.length})',
                  'Issued Temporary Links (${allRecords.length})',
                ),
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (inactiveCount > 0)
              TextButton.icon(
                onPressed: () {
                  final removed = state.pruneInactiveShares(profile.id);
                  if (removed > 0 && mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          i18n.pick(
                            '已清理 $removed 条失效记录',
                            'Pruned $removed inactive record(s)',
                          ),
                        ),
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.cleaning_services_outlined, size: 15),
                label: Text(
                  i18n.pick('清理失效 ($inactiveCount)', 'Prune ($inactiveCount)'),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
          ],
        ),
        if (allRecords.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ChoiceChip(
                label: Text(i18n.pick('全部', 'All'), style: const TextStyle(fontSize: 11.5)),
                selected: _ledgerFilter == _LedgerFilter.all,
                onSelected: (_) => setState(() => _ledgerFilter = _LedgerFilter.all),
              ),
              ChoiceChip(
                label: Text(i18n.pick('仅生效', 'Only Active'), style: const TextStyle(fontSize: 11.5)),
                selected: _ledgerFilter == _LedgerFilter.active,
                onSelected: (_) => setState(() => _ledgerFilter = _LedgerFilter.active),
              ),
              ChoiceChip(
                label: Text(i18n.pick('已失效', 'Inactive'), style: const TextStyle(fontSize: 11.5)),
                selected: _ledgerFilter == _LedgerFilter.inactive,
                onSelected: (_) => setState(() => _ledgerFilter = _LedgerFilter.inactive),
              ),
            ],
          ),
          if (allRecords.length > 4) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _ledgerSearch,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: i18n.pick('按备注 / 路径 / JTI 搜索...', 'Filter by note, path, or JTI...'),
                prefixIcon: const Icon(Icons.search, size: 17),
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
          const SizedBox(height: 8),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                i18n.pick('没有匹配的分享记录', 'No matching share records'),
                style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
              ),
            )
          else
            for (final rec in filtered)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
                            crossAxisAlignment: WrapCrossAlignment.center,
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
                                  borderRadius: BorderRadius.circular(4),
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
                            '${_formatDateTime(context, rec.expiresAt)}'
                            '${rec.readOnly ? i18n.pick(" · 只读", " · Read-only") : ""}'
                            '${rec.maxConnections != null ? i18n.pick(" · ≤${rec.maxConnections} 并发", " · max ${rec.maxConnections}") : ""}',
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
                        icon: const Icon(Icons.copy_rounded, size: 18),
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
                                _revoke(profile, shares, rawUrl: rec.url),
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
                        onPressed: () => state.removeIssuedShare(rec.id),
                      ),
                  ],
                ),
              ),
        ],
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text(
            i18n.pick('手动粘贴撤销历史链接', 'Revoke a previous link manually'),
            style: const TextStyle(fontSize: 13.5),
          ),
          children: [
            TextField(
              controller: _previousLink,
              enabled: !capDisabled,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: i18n.pick('临时分享链接', 'Temporary share URL'),
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 6),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: capDisabled
                    ? null
                    : () => unawaited(_revoke(profile, shares)),
                child: Text(i18n.pick('撤销链接', 'Revoke link')),
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final state = context.watch<AppState>();
    final id = widget.profile.id;
    final activeProfile = state.supervisor.activeAgentProfile(id);
    final profile = activeProfile ?? widget.profile;
    final runtime = state.getRuntimeState(id);
    final pin = activeProfile != null
        ? GatewayShareService.pinnedAccessUrl(
            activeProfile,
            runtime.pinnedPortalUrl,
          )
        : GatewayShareService.pinnedUrlFromPkHash(
            profile,
            runtime.lastKnownPkHash,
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
    final formattedExpiry =
        share == null ? null : _formatDateTime(context, share.expiresAt);
    final shares = GatewayShareService(state.supervisor.runAgentCommand);
    final isEphemeral = profile.ephemeralIdentity;
    final capDisabled = _busy || isEphemeral;
    final heading = share != null
        ? i18n.pick('临时访客链接', 'Temporary visitor link')
        : pin != null
        ? i18n.pick('公钥钉扎访问链接', 'Pinned access link')
        : i18n.pick('节点访问链接', 'Node access link');

    final viewport = MediaQuery.sizeOf(context);
    final useTwoColumns = viewport.width >= 820;
    final dialogWidth = useTwoColumns
        ? (viewport.width * 0.84).clamp(760.0, 960.0)
        : (viewport.width * 0.90).clamp(320.0, 560.0);
    final maxBodyHeight = (viewport.height * 0.72).clamp(340.0, 620.0);

    final leftPanel = _buildLeftLinkPanel(
      context,
      profile: profile,
      url: url,
      heading: heading,
      isPinned: share != null || pin != null,
      remoteHttp: remoteHttp,
      formattedExpiry: formattedExpiry,
      shares: shares,
    );
    final rightPanel = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildMintForm(
          context,
          profile: profile,
          shares: shares,
          isEphemeral: isEphemeral,
          capDisabled: capDisabled,
        ),
        const Divider(height: 24),
        _buildLedgerSection(
          context,
          state: state,
          profile: profile,
          shares: shares,
          capDisabled: capDisabled,
        ),
      ],
    );

    return PopScope(
      canPop: !_busy,
      child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: SizedBox(
          width: dialogWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Fixed header (never scrolls out of view)
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 16, 14, 12),
                child: Row(
                  children: [
                    const Icon(Icons.qr_code_2_rounded, color: Colors.blueAccent),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${i18n.t("share_dialog_title")} · ${profile.name} (${profile.nodeId})',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            i18n.t('share_tip'),
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: i18n.t('common_close'),
                      onPressed: _busy ? null : () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxBodyHeight),
                child: useTwoColumns
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: dialogWidth * 0.42,
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(20),
                              child: leftPanel,
                            ),
                          ),
                          const VerticalDivider(width: 1),
                          Expanded(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(20),
                              child: rightPanel,
                            ),
                          ),
                        ],
                      )
                    : SingleChildScrollView(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            leftPanel,
                            const Divider(height: 24),
                            rightPanel,
                          ],
                        ),
                      ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              if (_busy) const LinearProgressIndicator(),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    child: Text(i18n.t('common_close')),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
