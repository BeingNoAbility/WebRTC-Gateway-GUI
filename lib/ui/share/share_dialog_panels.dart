import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/i18n.dart';
import '../../models/agent_profile.dart';
import '../../models/issued_share_record.dart';
import '../../services/desktop_service.dart';

enum ShareLedgerFilter { all, active, inactive }

class ShareLinkPanel extends StatelessWidget {
  final AgentProfile profile;
  final String url;
  final String heading;
  final bool isPinned;
  final bool remoteHttp;
  final String? formattedExpiry;
  final bool hasIssuedShare;
  final bool busy;
  final double qrSize;
  final ValueChanged<String> onCopy;
  final VoidCallback onRevokeCurrent;

  const ShareLinkPanel({
    super.key,
    required this.profile,
    required this.url,
    required this.heading,
    required this.isPinned,
    required this.remoteHttp,
    required this.formattedExpiry,
    required this.hasIssuedShare,
    required this.busy,
    this.qrSize = 172.0,
    required this.onCopy,
    required this.onRevokeCurrent,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                heading,
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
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
              border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
            ),
            child: SizedBox.square(
              dimension: qrSize,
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
                      size: qrSize,
                      backgroundColor: Colors.white,
                      errorStateBuilder: (context, _) => Center(
                        child: Text(
                          i18n.pick('链接过长，请复制文本。', 'Link too long for QR.'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 12, color: Colors.black54),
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
              onPressed: url.isEmpty ? null : () => onCopy(url),
              icon: const Icon(Icons.link_rounded, size: 17),
              label: Text(i18n.t('share_link_btn')),
            ),
            OutlinedButton.icon(
              onPressed: url.isEmpty ? null : () => unawaited(DesktopService.openExternalUrl(url)),
              icon: const Icon(Icons.open_in_browser_rounded, size: 17),
              label: Text(i18n.pick('浏览器打开', 'Open')),
            ),
            OutlinedButton.icon(
              onPressed: url.isEmpty
                  ? null
                  : () => onCopy(
                      '${profile.name} (${profile.nodeId})\n$url'
                      '${formattedExpiry == null ? '' : '\n$formattedExpiry'}',
                    ),
              icon: const Icon(Icons.copy_all_rounded, size: 17),
              label: Text(i18n.t('share_card_btn')),
            ),
            if (hasIssuedShare)
              TextButton.icon(
                onPressed: busy ? null : onRevokeCurrent,
                icon: const Icon(Icons.block_rounded, size: 16, color: Colors.redAccent),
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
            i18n.pick('远程浏览器需要通过 HTTPS 打开门户。', 'Remote browsers need an HTTPS Portal URL.'),
            style: TextStyle(fontSize: 12, color: cs.error),
          ),
        ],
      ],
    );
  }
}

class ShareMintFormPanel extends StatelessWidget {
  static const int customLifetimeSentinel = -1;

  final bool isEphemeral;
  final bool capDisabled;
  final int expireMinutes;
  final bool readOnly;
  final TextEditingController customHoursCtrl;
  final TextEditingController noteCtrl;
  final TextEditingController pathCtrl;
  final TextEditingController maxConnectionsCtrl;
  final ValueChanged<int> onExpireMinutesChanged;
  final ValueChanged<bool> onReadOnlyChanged;
  final VoidCallback onMint;

  const ShareMintFormPanel({
    super.key,
    required this.isEphemeral,
    required this.capDisabled,
    required this.expireMinutes,
    required this.readOnly,
    required this.customHoursCtrl,
    required this.noteCtrl,
    required this.pathCtrl,
    required this.maxConnectionsCtrl,
    required this.onExpireMinutesChanged,
    required this.onReadOnlyChanged,
    required this.onMint,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          i18n.pick('签发临时免密链接', 'Issue Temporary Capability Link'),
          style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
        ),
        if (isEphemeral) ...[
          const SizedBox(height: 6),
          Text(
            i18n.pick(
              '此节点启用了临时内存身份 (-ephemeral-identity)，不支持签发或撤销持久化临时分享链接。',
              'This node uses ephemeral identity (-ephemeral-identity) and cannot issue or revoke persistent share links.',
            ),
            style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12),
          ),
        ],
        const SizedBox(height: 10),
        DropdownButtonFormField<int>(
          initialValue: expireMinutes,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: i18n.pick('有效时长', 'Lifetime'),
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          items: [
            DropdownMenuItem(
              value: 15,
              child: Text(i18n.pick('15 分钟', '15 minutes'), overflow: TextOverflow.ellipsis),
            ),
            DropdownMenuItem(
              value: 30,
              child: Text(i18n.pick('30 分钟', '30 minutes'), overflow: TextOverflow.ellipsis),
            ),
            DropdownMenuItem(
              value: 60,
              child: Text(i18n.pick('1 小时', '1 hour'), overflow: TextOverflow.ellipsis),
            ),
            DropdownMenuItem(
              value: 12 * 60,
              child: Text(i18n.pick('12 小时', '12 hours'), overflow: TextOverflow.ellipsis),
            ),
            DropdownMenuItem(
              value: 24 * 60,
              child: Text(i18n.pick('24 小时', '24 hours'), overflow: TextOverflow.ellipsis),
            ),
            DropdownMenuItem(
              value: 7 * 24 * 60,
              child: Text(i18n.pick('7 天', '7 days'), overflow: TextOverflow.ellipsis),
            ),
            DropdownMenuItem(
              value: 30 * 24 * 60,
              child: Text(i18n.pick('30 天', '30 days'), overflow: TextOverflow.ellipsis),
            ),
            DropdownMenuItem(
              value: customLifetimeSentinel,
              child: Text(
                i18n.pick('自定义小时数...', 'Custom hours...'),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
          onChanged: capDisabled
              ? null
              : (value) {
                  if (value != null) onExpireMinutesChanged(value);
                },
        ),
        if (expireMinutes == customLifetimeSentinel) ...[
          const SizedBox(height: 10),
          TextField(
            controller: customHoursCtrl,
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
          controller: noteCtrl,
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
                controller: pathCtrl,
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
                controller: maxConnectionsCtrl,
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
          value: readOnly,
          onChanged: capDisabled ? null : (value) => onReadOnlyChanged(value ?? false),
          title: Text(i18n.pick('只读访问（仅允许 GET/HEAD/OPTIONS，禁 WS）', 'Read-only access')),
        ),
        const SizedBox(height: 4),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton.icon(
            onPressed: capDisabled ? null : onMint,
            icon: const Icon(Icons.add_link_rounded, size: 17),
            label: Text(i18n.pick('签发链接', 'Issue link')),
          ),
        ),
      ],
    );
  }
}

class ShareLedgerPanel extends StatelessWidget {
  final List<IssuedShareRecord> allRecords;
  final ShareLedgerFilter filter;
  final TextEditingController searchCtrl;
  final TextEditingController previousLinkCtrl;
  final bool capDisabled;
  final String Function(DateTime utc) formatDateTime;
  final ValueChanged<ShareLedgerFilter> onFilterChanged;
  final VoidCallback onSearchChanged;
  final VoidCallback onPruneInactive;
  final ValueChanged<String> onCopyUrl;
  final ValueChanged<String> onRevokeUrl;
  final ValueChanged<String> onRemoveRecord;
  final VoidCallback onRevokeManual;

  const ShareLedgerPanel({
    super.key,
    required this.allRecords,
    required this.filter,
    required this.searchCtrl,
    required this.previousLinkCtrl,
    required this.capDisabled,
    required this.formatDateTime,
    required this.onFilterChanged,
    required this.onSearchChanged,
    required this.onPruneInactive,
    required this.onCopyUrl,
    required this.onRevokeUrl,
    required this.onRemoveRecord,
    required this.onRevokeManual,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final cs = Theme.of(context).colorScheme;
    final inactiveCount = allRecords.where((r) => !r.isActive).length;
    final query = searchCtrl.text.trim().toLowerCase();
    final filtered = allRecords.where((rec) {
      if (filter == ShareLedgerFilter.active && !rec.isActive) return false;
      if (filter == ShareLedgerFilter.inactive && rec.isActive) return false;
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
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
            if (inactiveCount > 0)
              TextButton.icon(
                onPressed: onPruneInactive,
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
                selected: filter == ShareLedgerFilter.all,
                onSelected: (_) => onFilterChanged(ShareLedgerFilter.all),
              ),
              ChoiceChip(
                label: Text(
                  i18n.pick('仅生效', 'Only Active'),
                  style: const TextStyle(fontSize: 11.5),
                ),
                selected: filter == ShareLedgerFilter.active,
                onSelected: (_) => onFilterChanged(ShareLedgerFilter.active),
              ),
              ChoiceChip(
                label: Text(i18n.pick('已失效', 'Inactive'), style: const TextStyle(fontSize: 11.5)),
                selected: filter == ShareLedgerFilter.inactive,
                onSelected: (_) => onFilterChanged(ShareLedgerFilter.inactive),
              ),
            ],
          ),
          if (allRecords.length > 4) ...[
            const SizedBox(height: 8),
            TextField(
              controller: searchCtrl,
              onChanged: (_) => onSearchChanged(),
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
            for (final rec in filtered) _buildRecordCard(i18n, cs, rec),
        ],
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text(
            i18n.pick('手动粘贴撤销历史链接', 'Revoke a previous link manually'),
            style: const TextStyle(fontSize: 13.5),
          ),
          children: [
            TextField(
              controller: previousLinkCtrl,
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
                onPressed: capDisabled ? null : onRevokeManual,
                child: Text(i18n.pick('撤销链接', 'Revoke link')),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildRecordCard(AppI18n i18n, ColorScheme cs, IssuedShareRecord rec) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.65)),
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
                          : (rec.pathScope.isNotEmpty ? rec.pathScope : rec.id),
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color:
                            (rec.revoked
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
                  '${formatDateTime(rec.expiresAt)}'
                  '${rec.note.isNotEmpty && rec.pathScope.isNotEmpty ? i18n.pick(" · 路径 ${rec.pathScope}", " · path ${rec.pathScope}") : ""}'
                  '${rec.readOnly ? i18n.pick(" · 只读", " · Read-only") : ""}'
                  '${rec.maxConnections != null ? i18n.pick(" · ≤${rec.maxConnections} 并发", " · max ${rec.maxConnections}") : ""}',
                  style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (rec.isActive) ...[
            IconButton(
              tooltip: i18n.pick('复制链接', 'Copy link'),
              icon: const Icon(Icons.copy_rounded, size: 18),
              onPressed: () => onCopyUrl(rec.url),
            ),
            IconButton(
              tooltip: i18n.pick('撤销链接', 'Revoke link'),
              icon: const Icon(Icons.block_rounded, size: 18, color: Colors.redAccent),
              onPressed: capDisabled ? null : () => onRevokeUrl(rec.url),
            ),
          ] else
            IconButton(
              tooltip: i18n.pick('删除记录', 'Remove record'),
              icon: Icon(Icons.delete_outline, size: 18, color: cs.onSurfaceVariant),
              onPressed: () => onRemoveRecord(rec.id),
            ),
        ],
      ),
    );
  }
}
