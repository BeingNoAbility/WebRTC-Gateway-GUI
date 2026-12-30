import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('wg_gui_tool_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  void writeLines(String relPath, int count, {String line = 'final int x = 1;'}) {
    final file = File(p.join(tempDir.path, relPath));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('${List<String>.filled(count, line).join('\n')}\n');
  }

  void writeContent(String relPath, String content) {
    final file = File(p.join(tempDir.path, relPath));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  String buildLcov(Map<String, ({int hit, int found})> entries) {
    final buf = StringBuffer();
    for (final entry in entries.entries) {
      buf.writeln('SF:${entry.key}');
      for (var i = 1; i <= entry.value.found; i++) {
        buf.writeln('DA:$i,${i <= entry.value.hit ? 1 : 0}');
      }
      buf.writeln('end_of_record');
    }
    return buf.toString();
  }

  group('tool/check_coverage.dart', () {
    test(
      'passes when all directories meet thresholds and excludes main + Linux DPAPI FFI',
      () async {
        writeLines('lib/main.dart', 5);
        writeLines('lib/models/m.dart', 5);
        writeLines('lib/core/c.dart', 5);
        writeLines('lib/services/s.dart', 5);
        writeLines('lib/services/secret_protector.dart', 5);
        writeLines('lib/state/st.dart', 5);
        writeLines('lib/ui/u.dart', 5);

        final lcovPath = p.join(tempDir.path, 'lcov.info');
        File(lcovPath).writeAsStringSync(
          buildLcov({
            'lib/models/m.dart': (hit: 9, found: 10),
            'lib/core/c.dart': (hit: 17, found: 20),
            'lib/services/s.dart': (hit: 16, found: 20),
            'lib/services/secret_protector.dart': (hit: 1, found: 100),
            'lib/state/st.dart': (hit: 8, found: 10),
            'lib/ui/u.dart': (hit: 13, found: 20),
          }),
        );

        final linuxRes = await Process.run('dart', [
          'run',
          'tool/check_coverage.dart',
          '--root',
          tempDir.path,
          '--lcov',
          lcovPath,
          '--platform',
          'linux',
        ]);
        expect(linuxRes.exitCode, 0, reason: '${linuxRes.stdout}\n${linuxRes.stderr}');
        expect('${linuxRes.stdout}', contains('[PASS] lib/models/'));
        expect('${linuxRes.stdout}', contains('[PASS] overall'));

        // On Windows, secret_protector.dart is NOT excluded, so 1/100 fails lib/services/!
        final winRes = await Process.run('dart', [
          'run',
          'tool/check_coverage.dart',
          '--root',
          tempDir.path,
          '--lcov',
          lcovPath,
          '--platform',
          'windows',
        ]);
        expect(winRes.exitCode, 1);
        expect('${winRes.stderr}', contains('lib/services/'));
      },
    );

    test('fails when an invisible lib file is absent from LCOV', () async {
      writeLines('lib/core/covered.dart', 5);
      writeLines('lib/core/invisible.dart', 5);
      final lcovPath = p.join(tempDir.path, 'lcov.info');
      File(lcovPath).writeAsStringSync(buildLcov({'lib/core/covered.dart': (hit: 10, found: 10)}));

      final res = await Process.run('dart', [
        'run',
        'tool/check_coverage.dart',
        '--root',
        tempDir.path,
        '--lcov',
        lcovPath,
        '--platform',
        'linux',
      ]);
      expect(res.exitCode, 1);
      expect('${res.stderr}', contains('lib/core/invisible.dart'));
    });

    test(
      'fails when a directory drops below threshold and merges duplicate/Windows SF records',
      () async {
        writeLines('lib/state/app_state.dart', 5);
        final lcovPath = p.join(tempDir.path, 'lcov.info');
        File(lcovPath).writeAsStringSync('''
SF:lib\\state\\app_state.dart
DA:1,1
DA:2,0
DA:3,0
DA:4,0
DA:5,0
end_of_record
SF:lib/state/app_state.dart
DA:1,0
DA:2,1
DA:3,0
DA:4,0
DA:5,0
end_of_record
''');

        final res = await Process.run('dart', [
          'run',
          'tool/check_coverage.dart',
          '--root',
          tempDir.path,
          '--lcov',
          lcovPath,
          '--platform',
          'linux',
        ]);
        expect(res.exitCode, 1);
        expect('${res.stdout}', contains('40.0%'));
        expect('${res.stderr}', contains('lib/state/'));
      },
    );

    test('fails cleanly when LCOV file does not exist', () async {
      writeLines('lib/core/a.dart', 5);
      final res = await Process.run('dart', [
        'run',
        'tool/check_coverage.dart',
        '--root',
        tempDir.path,
        '--lcov',
        p.join(tempDir.path, 'missing.info'),
      ]);
      expect(res.exitCode, 1);
      expect('${res.stderr}', contains('LCOV file not found'));
    });

    test('normalizes LCOV SF paths containing /var/lib/ parent directories', () async {
      writeLines('lib/models/m.dart', 5);
      writeLines('lib/core/c.dart', 5);
      writeLines('lib/services/s.dart', 5);
      writeLines('lib/state/st.dart', 5);
      writeLines('lib/ui/u.dart', 5);

      final lcovPath = p.join(tempDir.path, 'lcov.info');
      File(lcovPath).writeAsStringSync(
        buildLcov({
          '/var/lib/runner/work/repo/lib/models/m.dart': (hit: 9, found: 10),
          '/var/lib/buildkite/lib/work/lib/core/c.dart': (hit: 17, found: 20),
          r'C:\var\lib\runner\repo\lib\services\s.dart': (hit: 16, found: 20),
          '/var/lib/ci/lib/state/st.dart': (hit: 8, found: 10),
          '/var/lib/runner/symlinked/lib/ui/u.dart': (hit: 13, found: 20),
        }),
      );

      final res = await Process.run('dart', [
        'run',
        'tool/check_coverage.dart',
        '--root',
        tempDir.path,
        '--lcov',
        lcovPath,
        '--platform',
        'linux',
      ]);
      expect(res.exitCode, 0, reason: '${res.stdout}\n${res.stderr}');
      expect('${res.stdout}', contains('0 invisible'));
      expect('${res.stdout}', contains('[PASS] overall'));
    });
  });

  group('tool/check_repo_hygiene.dart', () {
    test('exits 0 with warnings on soft-limit breach and exits 1 on hard-limit breach', () async {
      writeLines('lib/core/soft.dart', 605);
      writeLines('test/soft_test.dart', 805);
      writeLines('tool/soft_tool.dart', 255);

      final softRes = await Process.run('dart', [
        'run',
        'tool/check_repo_hygiene.dart',
        '--root',
        tempDir.path,
      ]);
      expect(softRes.exitCode, 0, reason: '${softRes.stdout}\n${softRes.stderr}');
      expect('${softRes.stdout}', contains('::warning file=lib/core/soft.dart'));
      expect('${softRes.stdout}', contains('::warning file=test/soft_test.dart'));
      expect('${softRes.stdout}', contains('::warning file=tool/soft_tool.dart'));

      writeLines('lib/core/hard.dart', 805);
      final hardRes = await Process.run('dart', [
        'run',
        'tool/check_repo_hygiene.dart',
        '--root',
        tempDir.path,
      ]);
      expect(hardRes.exitCode, 1);
      expect('${hardRes.stderr}', contains('::error file=lib/core/hard.dart'));

      final warnOnlyRes = await Process.run('dart', [
        'run',
        'tool/check_repo_hygiene.dart',
        '--root',
        tempDir.path,
        '--warn-only',
      ]);
      expect(warnOnlyRes.exitCode, 0);
      expect('${warnOnlyRes.stdout}', contains('::warning file=lib/core/hard.dart'));
    });

    test(
      'distinguishes logic (120L) vs UI build (200L) soft limits and ignores comment/string braces',
      () async {
        // 1. Braces inside comments, nested block comments, raw/triple/interpolated strings must NOT cause false warnings.
        writeContent('lib/core/tricky_lexer.dart', '''
// Unbalanced { { { in line comment
/* Outer { /* nested { { */ still comment } */
class LexerSafe {
  static const Map<String, String> hugeLiteralMap = {
${List<String>.generate(140, (i) => "    'k$i': r'{{{' + '''{{{''' + \"\"\"}}}\"\"\" + 'a \${'{' }',").join('\n')}
  };

  String shortMethod(Map<String, String> m) {
    const a = r'{{{{{{';
    const b = \'\'\'{{{\'\'\';
    const c = """}}}""";
    final d = 'interp \${m['{'] ?? '{'}';
    return '\$a\$b\$c\$d';
  }
}
''');

        // 2. Logic method with multi-line named parameters > 120L triggers soft warning (still exit 0).
        writeContent('lib/services/long_logic.dart', '''
class Worker {
  int longWork({
    required int seed,
    Map<String, int> extra = const {'a': 1},
  }) {
    var acc = seed + (extra['a'] ?? 0);
${List<String>.generate(125, (i) => '    acc += $i;').join('\n')}
    return acc;
  }

  @Deprecated('old')
  int get hugeGetter {
    var acc = 0;
${List<String>.generate(125, (i) => '    acc += $i;').join('\n')}
    return acc;
  }
}

void topLevelWithExtensionParam(String extension) {
  var acc = extension.length;
${List<String>.generate(125, (i) => '  acc += $i;').join('\n')}
  if (acc < 0) return;
}
''');

        // 3. UI build() of 180L is allowed (<= 200L), while 205L triggers soft warning.
        writeContent('lib/ui/widgets_ok_and_warn.dart', '''
class OkWidget {
  Object build() {
    var acc = 0;
${List<String>.generate(175, (i) => '    acc += $i;').join('\n')}
    return acc;
  }

  Object _buildHugeSection() {
    var acc = 0;
${List<String>.generate(205, (i) => '    acc += $i;').join('\n')}
    return acc;
  }
}
''');

        final res = await Process.run('dart', [
          'run',
          'tool/check_repo_hygiene.dart',
          '--root',
          tempDir.path,
        ]);
        expect(res.exitCode, 0, reason: '${res.stdout}\n${res.stderr}');
        final out = '${res.stdout}';
        expect(out, isNot(contains('tricky_lexer.dart')));
        expect(out, contains('Function longWork is'));
        expect(out, contains('Function hugeGetter is'));
        expect(out, isNot(contains('Function Deprecated is')));
        expect(out, contains('Function topLevelWithExtensionParam is'));
        expect(out, isNot(contains('Function build is')));
        expect(out, contains('Function _buildHugeSection is'));
        expect(out, contains('4 function soft warning(s)'));
      },
    );
  });
}
