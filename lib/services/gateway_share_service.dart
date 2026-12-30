import 'dart:convert';
import 'dart:io';

import '../core/log_line_parser.dart';
import '../core/validators.dart';
import '../models/agent_profile.dart';

class GatewayShareException implements Exception {
  final String message;

  const GatewayShareException(this.message);

  @override
  String toString() => message;
}

class CapabilityShare {
  final String url;
  final String id;
  final DateTime expiresAt;

  const CapabilityShare._(this.url, this.id, this.expiresAt);
}

class GatewayShareService {
  static final _pinPattern = RegExp(r'^[A-Za-z0-9_-]{22}$');
  final Future<ProcessResult> Function(AgentProfile, List<String>) _runCommand;

  const GatewayShareService(this._runCommand);

  Future<CapabilityShare> mint(
    AgentProfile profile, {
    required Duration lifetime,
    String path = '',
    bool readOnly = false,
    int? maxConnections,
  }) async {
    final portal = _portalUri(profile);
    if (portal == null) {
      throw const FormatException(
        'Invalid Portal URL for this node (upstream v5.0.1+ requires a pure http(s) origin).',
      );
    }
    if (lifetime < const Duration(seconds: 1) || lifetime > const Duration(days: 365)) {
      throw const FormatException('Share lifetime must be between 1 second and 365 days.');
    }
    final pathError = GatewayValidators.validateCapPathPrefix(path);
    if (pathError != null) {
      throw FormatException(pathError);
    }
    final result = await _runCommand(profile, [
      '-mint-link',
      '${lifetime.inSeconds}s',
      if (path.isNotEmpty) ...['-mint-path', path],
      if (readOnly) '-mint-readonly',
      if (maxConnections != null) ...['-mint-max-conns', maxConnections.toString()],
    ]);
    if (result.exitCode != 0) {
      final rawStderr = result.stderr as String;
      final detail =
          LogLineParser.extractFailureSummary(LineSplitter.split(rawStderr)) ?? rawStderr.trim();
      throw GatewayShareException(
        detail.isNotEmpty ? detail : 'The core rejected the sharing options.',
      );
    }
    final share = parseShare(profile, (result.stdout as String).trim());
    return CapabilityShare._(
      _replaceFragment(portal, _rawFragment(share.url)),
      share.id,
      share.expiresAt,
    );
  }

  Future<void> revoke(AgentProfile profile, CapabilityShare share) async {
    final validated = parseShare(profile, share.url);
    final result = await _runCommand(profile, ['-revoke-cap', validated.id]);
    if (result.exitCode != 0) {
      final rawStderr = result.stderr as String;
      final detail =
          LogLineParser.extractFailureSummary(LineSplitter.split(rawStderr)) ?? rawStderr.trim();
      throw GatewayShareException(
        detail.isNotEmpty ? detail : 'The core could not revoke the share.',
      );
    }
  }

  /// Constructs a pinned access URL from a previously observed 22-char `pk` hash.
  static String? pinnedUrlFromPkHash(AgentProfile profile, String? pkHash) {
    if (pkHash == null || !_pinPattern.hasMatch(pkHash)) return null;
    final portal = _portalUri(profile);
    if (portal == null) return null;
    final node = profile.nodeId.trim().toLowerCase();
    return _replaceFragment(portal, '$node?pk=$pkHash');
  }

  static String? pinnedAccessUrl(AgentProfile profile, String? coreUrl) {
    if (coreUrl == null) return null;
    final portal = _portalUri(profile);
    final uri = Uri.tryParse(coreUrl);
    if (portal == null ||
        uri == null ||
        !_matchesPortalOrigin(portal, uri) ||
        uri.hasQuery ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        !uri.hasFragment) {
      return null;
    }
    final fragment = _rawFragment(coreUrl);
    final prefix = '${profile.nodeId.trim().toLowerCase()}?pk=';
    if (!fragment.startsWith(prefix) || !_pinPattern.hasMatch(fragment.substring(prefix.length))) {
      return null;
    }
    return _replaceFragment(portal, fragment);
  }

  /// Extracts the 22-char `pk` fingerprint from a validated pinned URL, if present.
  static String? extractPkHash(String? pinnedUrl) {
    if (pinnedUrl == null) return null;
    final match = RegExp(r'[?&]pk=([A-Za-z0-9_-]{22})(?:&|$)').firstMatch(pinnedUrl);
    return match?.group(1);
  }

  /// Reads the public link's identifier for the core's revoke command.
  /// Signature verification and revocation remain the core's responsibility.
  static CapabilityShare parseShare(AgentProfile profile, String url) {
    const invalidLink = FormatException('Invalid share link for this node.');
    if (url.length > 8192 || url.contains(RegExp(r'\s'))) throw invalidLink;
    final uri = Uri.tryParse(url);
    final portal = _portalUri(profile);
    if (uri == null || portal == null || !_matchesPortalOrigin(portal, uri) || !uri.hasFragment) {
      throw invalidLink;
    }

    try {
      final fragment = _rawFragment(url);
      final separator = fragment.indexOf('?');
      if (separator < 0) throw invalidLink;
      final node = Uri.decodeComponent(fragment.substring(0, separator));
      final options = Uri.splitQueryString(fragment.substring(separator + 1));
      final pin = options['pk'];
      final token = options['cap']?.split('.');
      if (node != profile.nodeId.trim().toLowerCase() ||
          pin == null ||
          !_pinPattern.hasMatch(pin) ||
          token == null ||
          token.length != 2 ||
          !RegExp(r'^[A-Za-z0-9_-]{86}$').hasMatch(token[1])) {
        throw invalidLink;
      }
      final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(token[0]))));
      if (payload is! Map<String, dynamic> || payload['node'] != node) {
        throw invalidLink;
      }
      final id = payload['jti'];
      final expiration = payload['exp'];
      if (id is! String ||
          !RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(id) ||
          expiration is! int ||
          expiration <= 0 ||
          expiration > 8640000000000) {
        throw invalidLink;
      }
      return CapabilityShare._(url, id, DateTime.fromMillisecondsSinceEpoch(expiration * 1000));
    } on FormatException {
      throw invalidLink;
    }
  }

  static Uri? _portalUri(AgentProfile profile) {
    final raw = profile.portalUrl.trim();
    if (raw.isNotEmpty && GatewayValidators.validatePortalUrl(raw) != null) {
      return null;
    }
    final uri = Uri.tryParse(profile.directPortalUrl);
    return uri != null &&
            uri.hasFragment &&
            _isHttpUrl(uri) &&
            (uri.path.isEmpty || uri.path == '/') &&
            !uri.hasQuery
        ? uri
        : null;
  }

  static bool _isHttpUrl(Uri uri) =>
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.hasAuthority &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;

  static bool _matchesPortalOrigin(Uri portal, Uri reported) =>
      _isHttpUrl(reported) && reported.origin == portal.origin;

  static String _rawFragment(String url) => url.substring(url.indexOf('#') + 1);

  static String _replaceFragment(Uri portal, String rawFragment) {
    final url = portal.toString();
    return '${url.substring(0, url.indexOf('#'))}#$rawFragment';
  }
}
