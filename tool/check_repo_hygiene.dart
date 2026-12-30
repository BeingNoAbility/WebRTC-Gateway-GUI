import 'dart:io';

typedef _FnWarn = ({String name, int startLine, int length, int limit});

const _ctrlKeywords = {'if', 'for', 'while', 'switch', 'catch', 'else', 'try', 'do'};
final _typeDeclRe = RegExp(r'\b(?:class|mixin|extension(?:\s+type)?|enum)\s+\w+');
final _tailIdentRe = RegExp(r'([A-Za-z_]\w*(?:\.[A-Za-z_]\w*)?)$');
final _annTailRe = RegExp(r'@[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*$');
final _getterRe = RegExp(r'\b(?:get|set)\s+([A-Za-z_]\w*)$');
final _wordRe = RegExp(r'\w');

void main(List<String> args) {
  final parsed = _parseArgs(args);
  if (parsed == null) return;
  final rootDir = Directory(parsed.root).absolute;
  final files = _discoverDartFiles(rootDir);
  if (files.isEmpty) {
    stderr.writeln('::error::No Dart files found under ${rootDir.path}');
    exitCode = 1;
    return;
  }

  var soft = 0, hard = 0, fnWarns = 0;
  for (final f in files) {
    final raw = f.file.readAsStringSync();
    final n = raw.isEmpty ? 0 : raw.split('\n').length - (raw.endsWith('\n') ? 1 : 0);
    final lim = f.rel.startsWith('lib/')
        ? (soft: 600, hard: 800)
        : (f.rel.startsWith('tool/') ? (soft: 250, hard: 400) : (soft: 800, hard: 1200));
    if (n > lim.hard) {
      hard++;
      final msg = '${f.rel} has $n lines (hard limit ${lim.hard})';
      if (parsed.warnOnly) {
        stdout.writeln('::warning file=${f.rel},line=1::$msg [warn-only]');
      } else {
        stderr.writeln('::error file=${f.rel},line=1::$msg');
      }
    } else if (n > lim.soft) {
      soft++;
      stdout.writeln(
        '::warning file=${f.rel},line=1::${f.rel} has $n lines (soft limit ${lim.soft}, hard ${lim.hard})',
      );
    }
    if (f.rel.startsWith('lib/') || f.rel.startsWith('tool/')) {
      for (final fn in _findLongFunctions(f.rel, raw)) {
        fnWarns++;
        stdout.writeln(
          '::warning file=${f.rel},line=${fn.startLine}::Function ${fn.name} is ${fn.length} lines (soft limit ${fn.limit})',
        );
      }
    }
  }
  stdout.writeln(
    'Repo hygiene summary: ${files.length} files checked, $hard hard violation(s), '
    '$soft file soft warning(s), $fnWarns function soft warning(s)'
    '${parsed.warnOnly ? ' [warn-only]' : ''}.',
  );
  if (hard > 0 && !parsed.warnOnly) exitCode = 1;
}

({String root, bool warnOnly})? _parseArgs(List<String> args) {
  var root = '.', warnOnly = false;
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (a == '-h' || a == '--help') {
      stdout.writeln('Usage: dart run tool/check_repo_hygiene.dart [--root <dir>] [--warn-only]');
      return null;
    } else if (a == '--warn-only') {
      warnOnly = true;
    } else if (a == '--root' && i + 1 < args.length) {
      root = args[++i];
    } else if (a.startsWith('--root=')) {
      root = a.substring(7);
    } else {
      stderr.writeln('Unknown or incomplete argument: $a');
      exitCode = 2;
      return null;
    }
  }
  return (root: root, warnOnly: warnOnly);
}

List<({String rel, File file})> _discoverDartFiles(Directory rootDir) {
  final prefix = '${_norm(rootDir.path)}/';
  final out = <({String rel, File file})>[];
  for (final name in const ['lib', 'test', 'integration_test', 'tool']) {
    final dir = Directory('${rootDir.path}${Platform.pathSeparator}$name');
    if (!dir.existsSync()) continue;
    for (final e in dir.listSync(recursive: true, followLinks: false)) {
      if (e is! File || !e.path.endsWith('.dart')) continue;
      final n = _norm(e.absolute.path);
      out.add((rel: n.startsWith(prefix) ? n.substring(prefix.length) : n, file: e));
    }
  }
  out.sort((a, b) => a.rel.compareTo(b.rel));
  return out;
}

List<_FnWarn> _findLongFunctions(String rel, String raw) {
  final s = _stripCommentsAndStrings(raw);
  final warnings = <_FnWarn>[];
  final stack = <({int brace, int startLine, bool isType, String name})>[];
  var brace = 0, paren = 0, line = 1, memberStart = 0;
  bool atMember() =>
      paren == 0 && (brace == 0 || (brace == 1 && stack.isNotEmpty && stack.last.isType));

  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c == 0x0A) {
      line++;
    } else if (c == 0x28 || c == 0x29) {
      paren = (paren + (c == 0x28 ? 1 : -1)).clamp(0, 1 << 20);
    } else if (c == 0x3B && atMember()) {
      memberStart = i + 1;
    } else if (c == 0x7B) {
      if (atMember()) {
        final h = _classifyHeader(s.substring(memberStart, i).trim(), brace == 0);
        if (h.isType || h.fnName.isNotEmpty) {
          stack.add((brace: brace, startLine: line, isType: h.isType, name: h.fnName));
        }
        if (h.isType) memberStart = i + 1;
      }
      brace++;
    } else if (c == 0x7D && brace > 0) {
      brace--;
      if (stack.isNotEmpty && stack.last.brace == brace) {
        final f = stack.removeLast();
        final ui = rel.startsWith('lib/ui/') && (f.name == 'build' || f.name.startsWith('_build'));
        final len = line - f.startLine + 1, lim = ui ? 200 : 120;
        if (!f.isType && f.name.isNotEmpty && len > lim) {
          warnings.add((name: f.name, startLine: f.startLine, length: len, limit: lim));
        }
      }
      if (atMember()) memberStart = i + 1;
    }
  }
  return warnings;
}

({bool isType, String fnName}) _classifyHeader(String h, bool allowType) {
  final topBuf = StringBuffer();
  final d = [0, 0, 0, 0];
  int? lastParen;
  for (var i = 0; i < h.length; i++) {
    final c = h.codeUnitAt(i);
    final noNest = d[0] + d[1] + d[2] == 0, flat = noNest && d[3] == 0;
    if (flat && c == 0x3D) return (isType: false, fnName: '');
    if (flat && c == 0x3A) break;
    final oi = const [0x28, 0x7B, 0x5B].indexOf(c), ci = const [0x29, 0x7D, 0x5D].indexOf(c);
    if (oi >= 0) {
      if (oi == 0 && flat && !_annTailRe.hasMatch(topBuf.toString().trimRight())) {
        lastParen = topBuf.length;
      }
      d[oi]++;
    } else if (ci >= 0) {
      if (d[ci] > 0) d[ci]--;
    } else if (noNest && (c == 0x3C || c == 0x3E)) {
      d[3] = (d[3] + (c == 0x3C ? 1 : -1)).clamp(0, 1 << 20);
    } else if (flat) {
      topBuf.writeCharCode(c);
    }
  }
  final top = topBuf.toString();
  if (allowType && _typeDeclRe.hasMatch(top)) return (isType: true, fnName: '');
  final m = lastParen == null
      ? null
      : _tailIdentRe.firstMatch(top.substring(0, lastParen).trimRight());
  if (m != null && !_ctrlKeywords.contains(m.group(1))) return (isType: false, fnName: m.group(1)!);
  return (isType: false, fnName: _getterRe.firstMatch(top.trimRight())?.group(1) ?? '');
}

String _stripCommentsAndStrings(String src) {
  final out = StringBuffer();
  final stack = <({String delim, bool raw, int interp})>[];
  var i = 0;
  void sp(int c) => out.writeCharCode(c == 0x0A ? 0x0A : 0x20);
  void pad(int n) {
    out.write(' ' * n);
    i += n;
  }

  while (i < src.length) {
    if (stack.isNotEmpty && stack.last.interp == 0) {
      final top = stack.last;
      if (src.startsWith(top.delim, i)) {
        pad(top.delim.length);
        stack.removeLast();
      } else if (!top.raw && src.codeUnitAt(i) == 0x5C && i + 1 < src.length) {
        sp(src.codeUnitAt(i++));
        sp(src.codeUnitAt(i++));
      } else if (!top.raw && src.startsWith(r'${', i)) {
        pad(2);
        stack[stack.length - 1] = (delim: top.delim, raw: top.raw, interp: 1);
      } else {
        sp(src.codeUnitAt(i++));
      }
      continue;
    }
    if (src.startsWith('//', i)) {
      while (i < src.length && src.codeUnitAt(i) != 0x0A) {
        pad(1);
      }
    } else if (src.startsWith('/*', i)) {
      pad(2);
      for (var nest = 1; i < src.length && nest > 0;) {
        if (src.startsWith('/*', i) || src.startsWith('*/', i)) {
          nest += src.codeUnitAt(i) == 0x2F ? 1 : -1;
          pad(2);
        } else {
          sp(src.codeUnitAt(i++));
        }
      }
    } else {
      final c = src.codeUnitAt(i);
      final isRaw = c == 0x72 && (i == 0 || !_wordRe.hasMatch(src[i - 1]));
      final rawDelim = isRaw ? _matchDelim(src, i + 1) : null;
      final delim = rawDelim ?? _matchDelim(src, i);
      if (delim != null) {
        pad(delim.length + (rawDelim != null ? 1 : 0));
        stack.add((delim: delim, raw: rawDelim != null, interp: 0));
      } else if (stack.isNotEmpty && stack.last.interp > 0) {
        final top = stack.last;
        final delta = c == 0x7B ? 1 : (c == 0x7D ? -1 : 0);
        if (delta != 0) {
          stack[stack.length - 1] = (delim: top.delim, raw: top.raw, interp: top.interp + delta);
        }
        sp(src.codeUnitAt(i++));
      } else {
        out.writeCharCode(src.codeUnitAt(i++));
      }
    }
  }
  return out.toString();
}

String? _matchDelim(String s, int i) {
  for (final d in const ["'''", '"""', "'", '"']) {
    if (s.startsWith(d, i)) return d;
  }
  return null;
}

String _norm(String p) =>
    p.replaceAll(r'\', '/').replaceAll(RegExp(r'/+'), '/').replaceFirst(RegExp(r'/$'), '');
