import 'dart:io';

const Map<String, double> _dirThresholds = {
  'lib/models/': 90.0,
  'lib/core/': 85.0,
  'lib/services/': 78.0,
  'lib/state/': 80.0,
  'lib/ui/': 65.0,
};
const double _overallThreshold = 75.0;

void main(List<String> args) {
  final parsed = _parseArgs(args);
  if (parsed == null) return;

  final rootDir = Directory(parsed.root).absolute;
  final lcovFile = File(parsed.lcovPath);
  if (!lcovFile.existsSync()) {
    stderr.writeln('::error::LCOV file not found: ${lcovFile.path}');
    exitCode = 1;
    return;
  }

  final excluded = <String>{
    'lib/main.dart',
    if (parsed.platform != 'windows') 'lib/services/secret_protector.dart',
  };
  final expectedFiles = _discoverLibFiles(rootDir, excluded);
  if (expectedFiles.isEmpty) {
    stderr.writeln('::error::No Dart source files found under ${rootDir.path}/lib');
    exitCode = 1;
    return;
  }

  final lcovData = _parseLcov(lcovFile, rootDir);
  if (lcovData.isEmpty) {
    stderr.writeln('::error::LCOV file contains no instrumented source records: ${lcovFile.path}');
    exitCode = 1;
    return;
  }

  final invisible = expectedFiles.where((f) => !lcovData.containsKey(f)).toList()..sort();
  final failures = <String>[];
  if (invisible.isNotEmpty) {
    for (final file in invisible) {
      failures.add('Invisible (unimported) lib file missing from LCOV: $file');
      stderr.writeln(
        '::error file=$file,line=1::File is missing from coverage report (0% / invisible).',
      );
    }
  }

  final coveredFiles = expectedFiles.where(lcovData.containsKey).toList()..sort();
  var overallHit = 0;
  var overallFound = 0;
  for (final file in coveredFiles) {
    final counts = lcovData[file]!;
    overallHit += counts.hit;
    overallFound += counts.found;
  }

  stdout.writeln('Coverage Gate Report (platform=${parsed.platform}, lcov=${parsed.lcovPath})');
  stdout.writeln('Excluded: ${excluded.join(', ')}');
  stdout.writeln('---------------------------------------------------------------');

  for (final entry in _dirThresholds.entries) {
    final prefix = entry.key;
    final minPct = entry.value;
    final groupFiles = expectedFiles.where((f) => f.startsWith(prefix)).toList();
    if (groupFiles.isEmpty) continue;
    var hit = 0;
    var found = 0;
    for (final file in groupFiles) {
      final counts = lcovData[file];
      if (counts != null) {
        hit += counts.hit;
        found += counts.found;
      }
    }
    final pct = found == 0 ? 0.0 : (100.0 * hit / found);
    final ok = pct >= minPct;
    final status = ok ? 'PASS' : 'FAIL';
    stdout.writeln(
      '[$status] ${prefix.padRight(16)} ${pct.toStringAsFixed(1).padLeft(5)}% '
      '(min ${minPct.toStringAsFixed(0).padLeft(2)}%)  $hit/$found  [${groupFiles.length} files]',
    );
    if (!ok) {
      final msg =
          '$prefix coverage ${pct.toStringAsFixed(1)}% ($hit/$found) '
          'is below minimum ${minPct.toStringAsFixed(1)}%';
      failures.add(msg);
      stderr.writeln('::error::$msg');
    }
  }

  final overallPct = overallFound == 0 ? 0.0 : (100.0 * overallHit / overallFound);
  final overallOk = overallPct >= _overallThreshold;
  stdout.writeln('---------------------------------------------------------------');
  stdout.writeln(
    '[${overallOk ? 'PASS' : 'FAIL'}] ${'overall'.padRight(16)} '
    '${overallPct.toStringAsFixed(1).padLeft(5)}% '
    '(min ${_overallThreshold.toStringAsFixed(0).padLeft(2)}%)  '
    '$overallHit/$overallFound  [${expectedFiles.length} files, ${invisible.length} invisible]',
  );
  if (!overallOk) {
    final msg =
        'Overall coverage ${overallPct.toStringAsFixed(1)}% ($overallHit/$overallFound) '
        'is below minimum ${_overallThreshold.toStringAsFixed(1)}%';
    failures.add(msg);
    stderr.writeln('::error::$msg');
  }

  if (parsed.platform == 'windows' && lcovData.containsKey('lib/services/secret_protector.dart')) {
    final sp = lcovData['lib/services/secret_protector.dart']!;
    final spPct = sp.found == 0 ? 0.0 : (100.0 * sp.hit / sp.found);
    stdout.writeln(
      'Windows DPAPI secret_protector.dart: ${spPct.toStringAsFixed(1)}% (${sp.hit}/${sp.found})',
    );
  }

  if (failures.isNotEmpty) {
    stderr.writeln('Coverage gate FAILED with ${failures.length} violation(s).');
    exitCode = 1;
  }
}

({String lcovPath, String root, String platform})? _parseArgs(List<String> args) {
  var lcovPath = 'coverage/lcov.info';
  var root = '.';
  var platform = _normalizePlatform(Platform.operatingSystem);

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '-h' || arg == '--help') {
      stdout.writeln(
        'Usage: dart run tool/check_coverage.dart [--lcov <path>] [--root <dir>] [--platform <linux|macos|windows>]',
      );
      return null;
    }
    if (arg == '--lcov' && i + 1 < args.length) {
      lcovPath = args[++i];
    } else if (arg.startsWith('--lcov=')) {
      lcovPath = arg.substring('--lcov='.length);
    } else if (arg == '--root' && i + 1 < args.length) {
      root = args[++i];
    } else if (arg.startsWith('--root=')) {
      root = arg.substring('--root='.length);
    } else if (arg == '--platform' && i + 1 < args.length) {
      platform = _normalizePlatform(args[++i]);
    } else if (arg.startsWith('--platform=')) {
      platform = _normalizePlatform(arg.substring('--platform='.length));
    } else {
      stderr.writeln('Unknown or incomplete argument: $arg');
      exitCode = 2;
      return null;
    }
  }
  return (lcovPath: lcovPath, root: root, platform: platform);
}

String _normalizePlatform(String raw) {
  final lower = raw.trim().toLowerCase();
  if (lower == 'darwin' || lower == 'macos') return 'macos';
  if (lower == 'windows' || lower == 'win32') return 'windows';
  return 'linux';
}

Set<String> _discoverLibFiles(Directory rootDir, Set<String> excluded) {
  final libDir = Directory('${rootDir.path}${Platform.pathSeparator}lib');
  if (!libDir.existsSync()) return const {};
  final files = <String>{};
  final rootPrefix = '${_normalizePath(rootDir.path)}/';
  for (final entity in libDir.listSync(recursive: true, followLinks: false)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    final norm = _normalizePath(entity.absolute.path);
    final rel = norm.startsWith(rootPrefix) ? norm.substring(rootPrefix.length) : norm;
    if (!excluded.contains(rel)) {
      files.add(rel);
    }
  }
  return files;
}

Map<String, ({int hit, int found})> _parseLcov(File lcovFile, Directory rootDir) {
  final perFileLines = <String, Map<int, int>>{};
  final rootPrefix = '${_normalizePath(rootDir.path)}/';
  String? current;

  for (final rawLine in lcovFile.readAsLinesSync()) {
    final line = rawLine.trim();
    if (line.startsWith('SF:')) {
      var sf = _normalizePath(line.substring(3).trim());
      if (sf.startsWith(rootPrefix)) sf = sf.substring(rootPrefix.length);
      if (sf.startsWith('./')) sf = sf.substring(2);
      final libIdx = sf.lastIndexOf('/lib/');
      if (!sf.startsWith('lib/') && libIdx >= 0) {
        sf = sf.substring(libIdx + 1);
      }
      current = sf;
      perFileLines.putIfAbsent(sf, () => <int, int>{});
    } else if (line.startsWith('DA:') && current != null) {
      final parts = line.substring(3).split(',');
      if (parts.length < 2) continue;
      final lineNo = int.tryParse(parts[0]);
      final hits = int.tryParse(parts[1]);
      if (lineNo != null && hits != null) {
        final lineMap = perFileLines[current]!;
        lineMap[lineNo] = (lineMap[lineNo] ?? 0) + hits;
      }
    } else if (line == 'end_of_record') {
      current = null;
    }
  }

  return {
    for (final entry in perFileLines.entries)
      entry.key: (hit: entry.value.values.where((h) => h > 0).length, found: entry.value.length),
  };
}

String _normalizePath(String path) =>
    path.replaceAll(r'\', '/').replaceAll(RegExp(r'/+'), '/').replaceFirst(RegExp(r'/$'), '');
