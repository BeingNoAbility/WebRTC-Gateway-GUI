import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../core/validators.dart';
import '../../models/agent_profile.dart';
import '../../models/issued_share_record.dart';
import '../../services/gateway_share_service.dart';
import '../../state/app_state.dart';
import 'share_dialog_panels.dart';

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
  final _customHours = TextEditingController(text: '48');
  final _previousLink = TextEditingController();
  final _ledgerSearch = TextEditingController();

  CapabilityShare? _share;
  String? _error;
  int _expireMinutes = 24 * 60;
  bool _readOnly = true;
  bool _busy = false;
  ShareLedgerFilter _ledgerFilter = ShareLedgerFilter.all;

  @override
  void initState() {
    super.initState();
    // Read-only reconciliation against upstream <state_file> so external revocations
    // performed via CLI or the Web Portal are reflected accurately.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(context.read<AppState>().reconcileSharesFromStateFile(widget.profile));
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
    if (_expireMinutes != ShareMintFormPanel.customLifetimeSentinel) {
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
    final pathErr = GatewayValidators.validateCapPathPrefix(_path.text.trim(), i18n: i18n);
    if (pathErr != null) {
      setState(() => _error = pathErr);
      return;
    }
    final connectionLimit = _maxConnections.text.trim();
    final maxConnections = int.tryParse(connectionLimit);
    if (connectionLimit.isNotEmpty && (maxConnections == null || maxConnections < 0)) {
      setState(() {
        _error = i18n.pick('并发访客上限须为非负整数。', 'Enter a non-negative connection limit.');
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
          issued ?? GatewayShareService.parseShare(profile, (rawUrl ?? _previousLink.text).trim());
    } on FormatException {
      setState(() {
        _error = i18n.pick('请输入此节点的临时分享链接。', 'Enter a temporary share link for this node.');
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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(i18n.pick('已撤销链接', 'Link revoked'))));
    } on StateError catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = i18n.pick('核心程序未能撤销此链接。', 'The core could not revoke the link.');
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(AppI18n().pick('已复制到剪贴板', 'Copied to clipboard'))));
  }

  String _formatDateTime(BuildContext context, DateTime utc) {
    final local = utc.toLocal();
    final loc = MaterialLocalizations.of(context);
    return '${loc.formatMediumDate(local)} ${loc.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  void _pruneInactiveShares(AppState state, String profileId) {
    final removed = state.pruneInactiveShares(profileId);
    if (removed > 0 && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppI18n().pick('已清理 $removed 条失效记录', 'Pruned $removed inactive record(s)')),
        ),
      );
    }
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
        ? GatewayShareService.pinnedAccessUrl(activeProfile, runtime.pinnedPortalUrl)
        : GatewayShareService.pinnedUrlFromPkHash(profile, runtime.lastKnownPkHash);
    final share = _share;
    final url = share?.url ?? pin ?? profile.directPortalUrl;
    final portal = Uri.tryParse(url);
    final remoteHttp =
        portal != null &&
        portal.scheme == 'http' &&
        portal.host != '::1' &&
        portal.host != 'localhost' &&
        !portal.host.startsWith('127.');
    final formattedExpiry = share == null ? null : _formatDateTime(context, share.expiresAt);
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

    final leftPanel = ShareLinkPanel(
      profile: profile,
      url: url,
      heading: heading,
      isPinned: share != null || pin != null,
      remoteHttp: remoteHttp,
      formattedExpiry: formattedExpiry,
      hasIssuedShare: share != null,
      busy: _busy,
      onCopy: (text) => unawaited(_copy(text)),
      onRevokeCurrent: () {
        if (share != null) unawaited(_revoke(profile, shares, issued: share));
      },
    );
    final rightPanel = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ShareMintFormPanel(
          isEphemeral: isEphemeral,
          capDisabled: capDisabled,
          expireMinutes: _expireMinutes,
          readOnly: _readOnly,
          customHoursCtrl: _customHours,
          noteCtrl: _note,
          pathCtrl: _path,
          maxConnectionsCtrl: _maxConnections,
          onExpireMinutesChanged: (value) => setState(() => _expireMinutes = value),
          onReadOnlyChanged: (value) => setState(() => _readOnly = value),
          onMint: () => unawaited(_mint(profile, shares)),
        ),
        const Divider(height: 24),
        ShareLedgerPanel(
          allRecords: state.issuedSharesFor(profile.id),
          filter: _ledgerFilter,
          searchCtrl: _ledgerSearch,
          previousLinkCtrl: _previousLink,
          capDisabled: capDisabled,
          formatDateTime: (utc) => _formatDateTime(context, utc),
          onFilterChanged: (value) => setState(() => _ledgerFilter = value),
          onSearchChanged: () => setState(() {}),
          onPruneInactive: () => _pruneInactiveShares(state, profile.id),
          onCopyUrl: (u) => unawaited(_copy(u)),
          onRevokeUrl: (u) => unawaited(_revoke(profile, shares, rawUrl: u)),
          onRemoveRecord: state.removeIssuedShare,
          onRevokeManual: () => unawaited(_revoke(profile, shares)),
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
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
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
              Flexible(
                child: ConstrainedBox(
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
                            children: [leftPanel, const Divider(height: 24), rightPanel],
                          ),
                        ),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
                  child: Text(
                    _error!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12.5),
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
