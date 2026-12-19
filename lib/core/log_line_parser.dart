import 'dart:convert';

import 'i18n.dart';

enum ParsedLogLevel { debug, info, warn, error, unknown }

/// Pure parser for upstream WebRTC-Gateway v5.1 `log/slog` (text & JSON) and
/// v5.0.x legacy log output.
class LogLineParser {
  static final RegExp _jsonTagPrefixRe = RegExp(r'^\[[^\]]+\]\s+(\{.*)$');
  static final RegExp _truncatedJsonLevelRe = RegExp(
    r'^(?:\[[^\]]+\]\s+)?\{[^}]*"level"\s*:\s*"(DEBUG|INFO|WARN|WARNING|ERROR|FATAL|PANIC)"',
    caseSensitive: false,
  );
  static final RegExp _slogTextLevelRe = RegExp(
    r'(?:^|\s)level=(ERROR|WARN|WARNING|INFO|DEBUG)(?:\s|$)',
    caseSensitive: false,
  );
  static final RegExp _leadingTagLevelRe = RegExp(
    r'^(?:\[[^\]]+\]\s+)?\[(ERR|WRN|INF|DBG)\]',
    caseSensitive: false,
  );
  static final RegExp _bracketErrRe = RegExp(r'\[ERR\]', caseSensitive: false);
  static final RegExp _bracketWrnRe = RegExp(r'\[WRN\]', caseSensitive: false);
  static final RegExp _bracketDbgRe = RegExp(r'\[DBG\]', caseSensitive: false);
  static final RegExp _bracketInfRe = RegExp(r'\[INF\]', caseSensitive: false);
  static final RegExp _leadingWordLevelRe = RegExp(
    r'^(?:\[[^\]]+\]\s+)?(ERROR|FATAL|PANIC|WARN(?:ING)?|DEBUG|INFO)\b',
    caseSensitive: false,
  );
  static final RegExp _wordErrorRe = RegExp(
    r'\b(?:ERROR|FATAL|PANIC)\b',
    caseSensitive: false,
  );
  static final RegExp _wordWarnRe = RegExp(
    r'\bWARN(?:ING)?\b',
    caseSensitive: false,
  );
  static final RegExp _wordDebugRe = RegExp(r'\bDEBUG\b', caseSensitive: false);
  static final RegExp _wordInfoRe = RegExp(r'\bINFO\b', caseSensitive: false);

  static final RegExp _pkHashPattern = RegExp(r'^[A-Za-z0-9_-]{22}$');
  static final RegExp _legacyCheckPkHashRe = RegExp(
    r'\b[Ii]dentity=pk:([A-Za-z0-9_-]{22})\b',
  );
  static final RegExp _legacyAgentMetricsRe = RegExp(
    r'\[Agent\] Metrics/Health listening on 127\.0\.0\.1:(\d+)',
  );
  static final RegExp _legacySignalMetricsRe = RegExp(
    r'\[Signal\] Metrics listening on 127\.0\.0\.1:(\d+)',
  );
  static final RegExp _legacyPinnedPortalRe = RegExp(
    r'\[Agent\] Pinned Portal URL: (https?://[^\s"]+)',
  );

  /// Classifies a log line across `slog` JSON, `slog` text, and legacy v5.0.x lines.
  /// Never strips `[ERR]`/`[WRN]`/`[INF]`/`[DBG]` tags from non-JSON lines.
  static ParsedLogLevel detectLevel(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return ParsedLogLevel.unknown;

    // 1. Structured slog JSON (raw or with a single `[sourceTag] ` prefix).
    final jsonMap = _tryParseJsonObject(trimmed);
    if (jsonMap != null) {
      final level = _levelFromName(jsonMap['level']?.toString());
      if (level != ParsedLogLevel.unknown) return level;
    } else {
      final truncMatch = _truncatedJsonLevelRe.firstMatch(trimmed);
      if (truncMatch != null) {
        final level = _levelFromName(truncMatch.group(1));
        if (level != ParsedLogLevel.unknown) return level;
      }
    }

    // 2. Structured slog text (`level=INFO`, `level=ERROR`, etc.) on the raw line.
    final slogMatch = _slogTextLevelRe.firstMatch(trimmed);
    if (slogMatch != null) {
      return _levelFromName(slogMatch.group(1));
    }

    // 3. Legacy v5.0.x fallback.
    final leadingBracket = _leadingTagLevelRe.firstMatch(trimmed);
    if (leadingBracket != null) {
      return _levelFromShortTag(leadingBracket.group(1)!);
    }
    if (_bracketErrRe.hasMatch(trimmed)) return ParsedLogLevel.error;
    if (_bracketWrnRe.hasMatch(trimmed)) return ParsedLogLevel.warn;
    if (_bracketDbgRe.hasMatch(trimmed)) return ParsedLogLevel.debug;
    if (_bracketInfRe.hasMatch(trimmed)) return ParsedLogLevel.info;

    final leadingWord = _leadingWordLevelRe.firstMatch(trimmed);
    if (leadingWord != null) {
      return _levelFromName(leadingWord.group(1));
    }
    if (_wordErrorRe.hasMatch(trimmed)) return ParsedLogLevel.error;
    if (_wordWarnRe.hasMatch(trimmed)) return ParsedLogLevel.warn;
    if (_wordDebugRe.hasMatch(trimmed)) return ParsedLogLevel.debug;
    if (_wordInfoRe.hasMatch(trimmed)) return ParsedLogLevel.info;
    if (trimmed.toLowerCase().contains('failed')) return ParsedLogLevel.error;
    return ParsedLogLevel.unknown;
  }

  /// Parses structured fields from either a `slog` JSON line or a `slog` text line
  /// (with full quote-aware scanning for Go `strconv.Quote` escaped quotes/paths).
  static Map<String, String> parseSlogFields(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return const {};

    final jsonMap = _tryParseJsonObject(trimmed);
    if (jsonMap != null) {
      return {
        for (final entry in jsonMap.entries)
          if (entry.value != null) entry.key: entry.value.toString(),
      };
    }

    return _parseSlogTextFields(trimmed);
  }

  /// Extracts a 22-character base64url Ed25519 `pk` fingerprint from `-check`
  /// output in v5.1 `slog` text/JSON (`identity=pk:...`) or v5.0.x (`Identity=pk:...`).
  static String? extractPkHashFromCheckLine(String line) {
    final fields = parseSlogFields(line);
    final identity = fields['identity'] ?? fields['Identity'];
    if (identity != null && identity.startsWith('pk:')) {
      final hash = identity.substring(3);
      if (_pkHashPattern.hasMatch(hash)) return hash;
    }
    final match = _legacyCheckPkHashRe.firstMatch(line);
    return match?.group(1);
  }

  /// Extracts a clean user-facing error summary (and optional `Startup hint`) from
  /// redacted stderr lines produced by `-check`, `-mint-link`, or `-revoke-cap`.
  static String? extractFailureSummary(
    Iterable<String> redactedStderrLines, {
    AppI18n? i18n,
  }) {
    String? lastError;
    String? lastHint;
    String? lastNonEmpty;

    for (final raw in redactedStderrLines) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      lastNonEmpty = trimmed;

      final fields = parseSlogFields(trimmed);
      if (fields.isEmpty) continue;
      final level = _levelFromName(fields['level']);
      final msg = fields['msg']?.trim() ?? '';
      final errField = fields['err']?.trim() ?? '';
      final hintField = fields['hint']?.trim() ?? '';

      if (msg == 'Startup hint' && hintField.isNotEmpty) {
        lastHint = hintField;
      } else if (level == ParsedLogLevel.error &&
          (msg.isNotEmpty || errField.isNotEmpty)) {
        if (msg.isNotEmpty && errField.isNotEmpty) {
          lastError = '$msg: $errField';
        } else {
          lastError = msg.isNotEmpty ? msg : errField;
        }
      }
    }

    if (lastError != null) {
      if (lastHint != null && lastHint.isNotEmpty) {
        final l = i18n ?? AppI18n();
        return '$lastError\n${l.pick('提示', 'Hint')}: $lastHint';
      }
      return lastError;
    }
    return lastNonEmpty;
  }

  /// Legacy v5.0.x Agent metrics port log extractor.
  static int? extractLegacyAgentMetricsPort(String line) {
    final port = int.tryParse(
      _legacyAgentMetricsRe.firstMatch(line)?.group(1) ?? '',
    );
    return port != null && port > 0 ? port : null;
  }

  /// Legacy v5.0.x Signal metrics port log extractor.
  static int? extractLegacySignalMetricsPort(String line) {
    final port = int.tryParse(
      _legacySignalMetricsRe.firstMatch(line)?.group(1) ?? '',
    );
    return port != null && port > 0 ? port : null;
  }

  /// Legacy v5.0.x Agent pinned Portal URL log extractor.
  static String? extractLegacyPinnedPortalUrl(String line) =>
      _legacyPinnedPortalRe.firstMatch(line)?.group(1);

  static Map<String, dynamic>? _tryParseJsonObject(String trimmed) {
    String? candidate;
    if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      candidate = trimmed;
    } else {
      final match = _jsonTagPrefixRe.firstMatch(trimmed);
      if (match != null) {
        final tail = match.group(1)!;
        if (tail.endsWith('}')) candidate = tail;
      }
    }
    if (candidate == null) return null;
    try {
      final decoded = jsonDecode(candidate);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return null;
  }

  static ParsedLogLevel _levelFromName(String? raw) {
    switch (raw?.trim().toUpperCase()) {
      case 'DEBUG':
        return ParsedLogLevel.debug;
      case 'INFO':
        return ParsedLogLevel.info;
      case 'WARN':
      case 'WARNING':
        return ParsedLogLevel.warn;
      case 'ERROR':
      case 'FATAL':
      case 'PANIC':
        return ParsedLogLevel.error;
      default:
        return ParsedLogLevel.unknown;
    }
  }

  static ParsedLogLevel _levelFromShortTag(String raw) {
    switch (raw.toUpperCase()) {
      case 'ERR':
        return ParsedLogLevel.error;
      case 'WRN':
        return ParsedLogLevel.warn;
      case 'DBG':
        return ParsedLogLevel.debug;
      case 'INF':
        return ParsedLogLevel.info;
      default:
        return ParsedLogLevel.unknown;
    }
  }

  static Map<String, String> _parseSlogTextFields(String line) {
    final result = <String, String>{};
    final len = line.length;
    var i = 0;

    bool isWs(int c) => c == 0x20 || c == 0x09 || c == 0x0D || c == 0x0A;

    while (i < len) {
      while (i < len && isWs(line.codeUnitAt(i))) {
        i++;
      }
      if (i >= len) break;

      final tokenStart = i;
      var eqIndex = -1;
      while (i < len && !isWs(line.codeUnitAt(i))) {
        if (line.codeUnitAt(i) == 0x3D /* = */) {
          eqIndex = i;
          break;
        }
        i++;
      }

      if (eqIndex <= tokenStart) {
        // Not a key=value pair (e.g. a `[node]` prefix); advance past token.
        while (i < len && !isWs(line.codeUnitAt(i))) {
          i++;
        }
        continue;
      }

      final key = line.substring(tokenStart, eqIndex);
      i = eqIndex + 1; // move past '='
      if (i >= len) {
        result[key] = '';
        break;
      }

      if (line.codeUnitAt(i) == 0x22 /* " */) {
        final quoteStart = i;
        i++; // skip opening quote
        var closed = false;
        while (i < len) {
          final c = line.codeUnitAt(i);
          if (c == 0x5C /* \ */) {
            i += (i + 1 < len) ? 2 : 1;
            continue;
          }
          if (c == 0x22 /* " */) {
            i++; // include closing quote
            closed = true;
            break;
          }
          i++;
        }
        final rawQuoted = line.substring(quoteStart, i);
        result[key] = closed
            ? _unescapeGoQuoted(rawQuoted)
            : rawQuoted.substring(1);
      } else {
        final valStart = i;
        while (i < len && !isWs(line.codeUnitAt(i))) {
          i++;
        }
        result[key] = line.substring(valStart, i);
      }
    }

    return result;
  }

  static String _unescapeGoQuoted(String rawQuoted) {
    try {
      final decoded = jsonDecode(rawQuoted);
      if (decoded is String) return decoded;
    } catch (_) {}
    // Safe fallback for Go escapes not valid in strict JSON (e.g. \xHH, \v).
    final inner = rawQuoted.substring(1, rawQuoted.length - 1);
    final out = StringBuffer();
    for (var i = 0; i < inner.length; i++) {
      final c = inner[i];
      if (c == r'\' && i + 1 < inner.length) {
        final next = inner[++i];
        switch (next) {
          case '"':
            out.write('"');
          case r'\':
            out.write(r'\');
          case 'n':
            out.write('\n');
          case 'r':
            out.write('\r');
          case 't':
            out.write('\t');
          default:
            out
              ..write(r'\')
              ..write(next);
        }
      } else {
        out.write(c);
      }
    }
    return out.toString();
  }
}
