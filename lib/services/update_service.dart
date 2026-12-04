import 'dart:convert';

import 'package:http/http.dart' as http;

class UpdateService {
  static const _guiRepo = 'BeingNoAbility/WebRTC-Gateway-GUI';
  static const _coreRepo = 'BeingNoAbility/WebRTC-Gateway';

  static const List<String> presetMirrors = [
    'https://ghproxy.net/',
    'https://mirror.ghproxy.com/',
    'https://cf.ghproxy.cc/',
    '直接访问 (Direct)',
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

  static Future<String?> fetchLatestGuiTag({String mirrorPrefix = ''}) async {
    const direct = 'https://api.github.com/repos/$_guiRepo/releases/latest';
    final urls = {formatUrlWithMirror(direct, mirrorPrefix), direct};
    for (final url in urls) {
      try {
        final response = await http.get(
          Uri.parse(url),
          headers: const {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'WebRTC-Gateway-GUI',
          },
        ).timeout(const Duration(seconds: 8));
        if (response.statusCode != 200) continue;
        final json = jsonDecode(response.body);
        if (json case {'tag_name': final String tag}) {
          if (RegExp(r'^v\d+\.\d+\.\d+$').hasMatch(tag)) return tag;
        }
      } on Exception {
        // Try the official API if the selected mirror is unavailable.
      }
    }
    return null;
  }
}
