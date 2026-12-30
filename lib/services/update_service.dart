import 'dart:convert';

import 'package:http/http.dart' as http;

class UpdateService {
  static const currentGuiVersion = 'v1.9.0';
  static const _guiRepo = 'BeingNoAbility/WebRTC-Gateway-GUI';
  static const _coreRepo = 'BeingNoAbility/WebRTC-Gateway';

  static const List<String> presetMirrors = [
    '',
    'https://ghproxy.net/',
    'https://mirror.ghproxy.com/',
    'https://cf.ghproxy.cc/',
  ];

  static String guiReleasePage(String tag) =>
      'https://github.com/$_guiRepo/releases/tag/${Uri.encodeComponent(tag)}';

  static String coreReleasePage(String tag) =>
      'https://github.com/$_coreRepo/releases/tag/${Uri.encodeComponent(tag)}';

  static String formatUrlWithMirror(String originalUrl, String mirrorPrefix) {
    final prefix = mirrorPrefix.trim();
    final mirror = Uri.tryParse(prefix);
    if (mirror == null || mirror.scheme != 'https' || mirror.host.isEmpty) {
      return originalUrl;
    }
    final normalized = prefix.endsWith('/') ? prefix : '$prefix/';
    return '$normalized$originalUrl';
  }

  /// Compares two `vMAJOR.MINOR.PATCH` version strings. Returns >0 if [a] > [b].
  static int compareSemVer(String a, String b) {
    List<int>? parse(String raw) {
      final m = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)').firstMatch(raw.trim());
      if (m == null) return null;
      return [int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!)];
    }

    final pa = parse(a);
    final pb = parse(b);
    if (pa == null || pb == null) return a.compareTo(b);
    for (var i = 0; i < 3; i++) {
      if (pa[i] != pb[i]) return pa[i].compareTo(pb[i]);
    }
    return 0;
  }

  static bool isNewerVersion(String latest, [String current = currentGuiVersion]) =>
      compareSemVer(latest, current) > 0;

  /// Queries the official GitHub API directly first, falling back to [mirrorPrefix]
  /// only if configured and direct access fails.
  static Future<String?> fetchLatestGuiTag({String mirrorPrefix = ''}) async {
    const direct = 'https://api.github.com/repos/$_guiRepo/releases/latest';
    final mirrored = formatUrlWithMirror(direct, mirrorPrefix);
    final urls = <String>[direct, if (mirrored != direct) mirrored];
    for (final url in urls) {
      try {
        final response = await http
            .get(
              Uri.parse(url),
              headers: const {
                'Accept': 'application/vnd.github+json',
                'User-Agent': 'WebRTC-Gateway-GUI',
              },
            )
            .timeout(const Duration(seconds: 8));
        if (response.statusCode != 200) continue;
        final json = jsonDecode(response.body);
        if (json case {'tag_name': final String tag}) {
          if (RegExp(r'^v\d+\.\d+\.\d+$').hasMatch(tag)) return tag;
        }
      } on Exception {
        // Fall through to the next endpoint.
      }
    }
    return null;
  }
}
