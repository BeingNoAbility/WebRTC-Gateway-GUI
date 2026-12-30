import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:webrtc_gateway_gui/core/i18n.dart';
import 'package:webrtc_gateway_gui/services/binary_manager.dart';
import 'package:webrtc_gateway_gui/services/update_service.dart';
import 'package:yaml/yaml.dart';

void main() {
  tearDown(() => AppI18n().setLocale('zh'));

  group('Repository & release contract invariants', () {
    test('pubspec.yaml version matches UpdateService.currentGuiVersion', () {
      final pubspec = loadYaml(File('pubspec.yaml').readAsStringSync()) as YamlMap;
      final rawVersion = pubspec['version'] as String;
      final semver = rawVersion.split('+').first.trim();
      expect('v$semver', UpdateService.currentGuiVersion);
    });

    test(
      'CI CORE_VERSION matches BinaryManager.supportedReleaseTag and upstream SHA256 manifest',
      () {
        final workflow = File('.github/workflows/build-and-release.yml').readAsStringSync();
        final coreMatch = RegExp(
          r'^\s*CORE_VERSION:\s*(\S+)\s*$',
          multiLine: true,
        ).firstMatch(workflow);
        expect(coreMatch, isNotNull, reason: 'Missing CORE_VERSION in build-and-release.yml');
        final coreVersion = coreMatch!.group(1)!.replaceAll("'", '').replaceAll('"', '');
        expect(coreVersion, BinaryManager.supportedReleaseTag);

        final shaLines = File('.github/upstream-core.sha256')
            .readAsLinesSync()
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty)
            .toList();
        final entries = <String, String>{};
        final lineRe = RegExp(r'^([0-9a-f]{64})\s+(\S+)$');
        for (final line in shaLines) {
          final match = lineRe.firstMatch(line);
          expect(match, isNotNull, reason: 'Invalid SHA256 line: $line');
          final asset = match!.group(2)!;
          expect(entries.containsKey(asset), isFalse, reason: 'Duplicate SHA256 asset: $asset');
          entries[asset] = match.group(1)!;
        }

        final expectedAssets = {
          'webrtc-gateway_${coreVersion}_windows_amd64.zip',
          'webrtc-gateway_${coreVersion}_linux_amd64.tar.gz',
          'webrtc-gateway_${coreVersion}_darwin_arm64.tar.gz',
        };
        expect(entries.keys.toSet(), expectedAssets);
      },
    );

    test('all CI workflows enforce top-level read-only permissions and persist-credentials: false on every checkout step', () {
      final workflowDir = Directory('.github/workflows');
      expect(workflowDir.existsSync(), isTrue);
      final files =
          workflowDir
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.yml') || f.path.endsWith('.yaml'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      expect(files, isNotEmpty);

      var totalCheckouts = 0;
      for (final file in files) {
        final content = file.readAsStringSync();
        final doc = loadYaml(content) as YamlMap;
        final Object? permissions = doc['permissions'];
        if (permissions is! YamlMap) {
          fail('${file.path} must declare top-level permissions');
        }
        expect(
          permissions['contents'],
          equals('read'),
          reason: '${file.path} must set top-level permissions.contents: read',
        );
        for (final entry in permissions.entries) {
          expect(
            entry.value,
            anyOf(equals('read'), equals('none')),
            reason:
                '${file.path} top-level permission ${entry.key} must be read or none, got ${entry.value}',
          );
        }

        final audit = _auditWorkflowCheckouts(content, file.path);
        expect(audit.violations, isEmpty, reason: audit.violations.join('\n'));
        totalCheckouts += audit.checkoutCount;
      }
      expect(totalCheckouts, greaterThan(0));

      // Self-check: ensure any checkout step omitting persist-credentials: false is caught.
      final missingAudit = _auditWorkflowCheckouts('''
jobs:
  first:
    steps:
      - name: Safe checkout
        uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09
        with:
          persist-credentials: false
  second:
    steps:
      - name: Unsafe checkout
        uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09
  third:
    steps:
      - name: Explicit true checkout
        uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09
        with:
          persist-credentials: true
''', 'synthetic.yml');
      expect(missingAudit.checkoutCount, 3);
      expect(missingAudit.violations, hasLength(2));
      expect(missingAudit.violations[0], contains('second'));
      expect(missingAudit.violations[1], contains('third'));
    });

    test('AppI18n zh and en translation tables have symmetric non-empty keys', () {
      final source = File('lib/core/i18n.dart').readAsStringSync();
      final zhStart = source.indexOf("'zh': {");
      final enStart = source.indexOf("'en': {");
      final tableEnd = source.indexOf('};', enStart);
      expect(zhStart, greaterThan(0));
      expect(enStart, greaterThan(zhStart));
      expect(tableEnd, greaterThan(enStart));

      final keyRe = RegExp(r"^\s*'([a-z0-9_]+)':\s*'", multiLine: true);
      final zhKeys = keyRe
          .allMatches(source.substring(zhStart, enStart))
          .map((m) => m.group(1)!)
          .toList();
      final enKeys = keyRe
          .allMatches(source.substring(enStart, tableEnd))
          .map((m) => m.group(1)!)
          .toList();

      expect(zhKeys.length, zhKeys.toSet().length, reason: 'Duplicate keys in zh table');
      expect(enKeys.length, enKeys.toSet().length, reason: 'Duplicate keys in en table');
      expect(zhKeys.toSet(), equals(enKeys.toSet()));
      expect(zhKeys, isNotEmpty);

      final i18n = AppI18n();
      for (final key in zhKeys) {
        i18n.setLocale('zh');
        final zhVal = i18n.t(key);
        expect(zhVal, isNotEmpty, reason: 'Empty zh value for $key');
        expect(zhVal, isNot(equals(key)), reason: 'Unresolved zh key $key');

        i18n.setLocale('en');
        final enVal = i18n.t(key);
        expect(enVal, isNotEmpty, reason: 'Empty en value for $key');
        expect(enVal, isNot(equals(key)), reason: 'Unresolved en key $key');
      }
    });

    test('config_validation_vectors.json is well-formed and matches local upstream reference when present', () {
      final localFile = File('test/fixtures/config_validation_vectors.json');
      final localBytes = localFile.readAsBytesSync();
      final decoded = jsonDecode(utf8.decode(localBytes)) as Map<String, dynamic>;
      expect(decoded['version'], 1);
      for (final section in const [
        'node_id',
        'portal_url',
        'secret',
        'stun_url',
        'turn_url',
        'proxy_url',
        'upstream_host',
        'cap_path',
      ]) {
        expect(decoded[section], isA<Map<String, dynamic>>(), reason: 'Missing section $section');
      }

      final envUpstreamDir = Platform.environment['WEBRTC_GATEWAY_UPSTREAM_DIR']?.trim();
      final upstreamDir = envUpstreamDir != null && envUpstreamDir.isNotEmpty
          ? Directory(envUpstreamDir)
          : Directory(p.join('..', 'webrtc-gateway'));
      final upstreamBytes = _readPinnedUpstreamVectors(upstreamDir);
      if (upstreamBytes != null) {
        expect(
          utf8.decode(localBytes).replaceAll('\r\n', '\n'),
          equals(utf8.decode(upstreamBytes).replaceAll('\r\n', '\n')),
        );
      }
    });

    test('all GitHub Actions workflow uses entries are pinned to 40-char hex SHAs', () {
      final workflowDir = Directory('.github/workflows');
      expect(workflowDir.existsSync(), isTrue);
      final files =
          workflowDir
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.yml') || f.path.endsWith('.yaml'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      expect(files, isNotEmpty);

      final usesRe = RegExp(r'^\s*(?:-\s*)?uses:\s*([^\s#]+)');
      final pinnedShaRe = RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+@[0-9a-f]{40}$');
      var checkedCount = 0;

      for (final file in files) {
        final content = file.readAsStringSync();
        expect(loadYaml(content), isA<YamlMap>(), reason: 'Invalid YAML in ${file.path}');
        final lines = content.split('\n');
        for (var i = 0; i < lines.length; i++) {
          final match = usesRe.firstMatch(lines[i]);
          if (match == null) continue;
          final ref = match.group(1)!.replaceAll("'", '').replaceAll('"', '');
          if (ref.startsWith('./')) continue;
          checkedCount++;
          expect(
            pinnedShaRe.hasMatch(ref),
            isTrue,
            reason: 'Unpinned GitHub Action in ${file.path}:${i + 1}: $ref',
          );
        }
      }
      expect(checkedCount, greaterThan(0));
    });

    test('.git-blame-ignore-revs exists and contains only valid 40-char hex SHAs', () {
      final ignoreFile = File('.git-blame-ignore-revs');
      expect(ignoreFile.existsSync(), isTrue);
      final shaRe = RegExp(r'^[0-9a-f]{40}$');
      final shas = <String>[];
      for (final rawLine in ignoreFile.readAsLinesSync()) {
        final line = rawLine.trim();
        if (line.isEmpty || line.startsWith('#')) continue;
        expect(
          shaRe.hasMatch(line),
          isTrue,
          reason: 'Invalid SHA in .git-blame-ignore-revs: $line',
        );
        expect(
          shas.contains(line),
          isFalse,
          reason: 'Duplicate SHA in .git-blame-ignore-revs: $line',
        );
        shas.add(line);
      }
      expect(shas, isNotEmpty);
    });

    test('CI macOS release signing applies Release.entitlements with app-sandbox disabled', () {
      final entitlements = File('macos/Runner/Release.entitlements');
      expect(entitlements.existsSync(), isTrue);
      final entitlementsXml = entitlements.readAsStringSync();
      expect(
        RegExp(r'<key>com\.apple\.security\.app-sandbox</key>\s*<false\s*/>')
            .hasMatch(entitlementsXml),
        isTrue,
        reason: 'macos/Runner/Release.entitlements must declare com.apple.security.app-sandbox as <false/>',
      );
      final workflow = File('.github/workflows/build-and-release.yml').readAsStringSync();
      expect(
        workflow,
        contains(
          'codesign --force --sign - --entitlements macos/Runner/Release.entitlements "\$app"',
        ),
      );
    });

    test('macOS FilePicker entitlements bypass and SafeFilePicker boundary are enforced', () {
      final mainSource = _stripDartComments(File('lib/main.dart').readAsStringSync());
      final bindingIdx = mainSource.indexOf('WidgetsFlutterBinding.ensureInitialized()');
      final bypassMatch = RegExp(
        r'Platform\.isMacOS[\s\S]{0,160}FilePicker\.skipEntitlementsChecks\(\)',
      ).firstMatch(mainSource);
      expect(bindingIdx, greaterThanOrEqualTo(0));
      expect(
        bypassMatch,
        isNotNull,
        reason:
            'lib/main.dart must call FilePicker.skipEntitlementsChecks() under Platform.isMacOS',
      );
      expect(bypassMatch!.start, greaterThan(bindingIdx));

      final safePickerFile = File('lib/ui/common/safe_file_picker.dart');
      expect(
        safePickerFile.existsSync(),
        isTrue,
        reason: 'Missing lib/ui/common/safe_file_picker.dart wrapper',
      );

      final allowed = {'lib/main.dart', 'lib/ui/common/safe_file_picker.dart'};
      final directCallRe = RegExp(r'\bFilePicker\.');
      final rootPrefix = '${Directory.current.absolute.path.replaceAll(r'\', '/')}/';
      final libFiles = Directory('lib')
          .listSync(recursive: true, followLinks: false)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));
      for (final file in libFiles) {
        final norm = file.absolute.path.replaceAll(r'\', '/');
        final rel = norm.startsWith(rootPrefix) ? norm.substring(rootPrefix.length) : norm;
        if (allowed.contains(rel)) continue;
        final stripped = _stripDartComments(file.readAsStringSync());
        expect(
          directCallRe.hasMatch(stripped),
          isFalse,
          reason: 'Direct FilePicker. call forbidden outside SafeFilePicker/main.dart: $rel',
        );
      }
    });

    test('lib/main.dart acquires single-instance lock before ConfigRepository.init()', () {
      final mainSource = _stripDartComments(File('lib/main.dart').readAsStringSync());
      final resolveIdx = mainSource.indexOf('ConfigRepository.resolveDataDir(');
      final acquireIdx = mainSource.indexOf('singleInstance.acquire(');
      final initIdx = mainSource.indexOf('configRepo.init(');
      expect(resolveIdx, greaterThanOrEqualTo(0), reason: 'Missing resolveDataDir() in main.dart');
      expect(
        acquireIdx,
        greaterThan(resolveIdx),
        reason: 'acquire() must run after resolveDataDir()',
      );
      expect(
        initIdx,
        greaterThan(acquireIdx),
        reason: 'configRepo.init() must run after acquire()',
      );
    });

    test('native desktop runners preserve --minimized and macOS lifecycle invariants', () {
      final mainWindowSwift = File('macos/Runner/MainFlutterWindow.swift');
      expect(mainWindowSwift.existsSync(), isTrue);
      expect(mainWindowSwift.readAsStringSync(), contains('hiddenWindowAtLaunch('));

      final appDelegateSwift = File('macos/Runner/AppDelegate.swift');
      expect(appDelegateSwift.existsSync(), isTrue);
      final appDelegateSource = appDelegateSwift.readAsStringSync();
      expect(appDelegateSource, contains('applicationShouldTerminate'));
      expect(appDelegateSource, isNot(contains('NSApp.windows.first')));

      final linuxRunner = File('linux/runner/my_application.cc');
      expect(linuxRunner.existsSync(), isTrue);
      expect(linuxRunner.readAsStringSync(), contains('--minimized'));

      final windowsRunner = File('windows/runner/flutter_window.cpp');
      expect(windowsRunner.existsSync(), isTrue);
      expect(windowsRunner.readAsStringSync(), contains('--minimized'));
    });

    test('_stripDartComments preserves code after string URLs and strips nested comments', () {
      const sample = '''
final u1 = 'https://example.com'; FilePicker.platform.pickFiles(); // trailing comment
final u2 = "https://example.com /* not comment */"; FilePicker.platform;
final u3 = \'\'\'line1 // keep
/* keep */\'\'\'; FilePicker.platform;
final u4 = """line1 // keep
/* keep */"""; FilePicker.platform;
final r1 = r'https://raw\\'; FilePicker.platform;
final r2 = r"/* raw */"; FilePicker.platform;
final r3 = r\'\'\'// raw\'\'\'; FilePicker.platform;
final r4 = r"""/* raw */"""; FilePicker.platform;
final esc = 'it\\'s // still string'; FilePicker.platform;
final interp = 'pre \${/* drop */ FilePicker.platform} // keep' // drop end
/* outer /* nested */ FilePicker.platform */ final kept = 1;
''';
      final stripped = _stripDartComments(sample);
      expect(stripped, isNot(contains('trailing comment')));
      expect(stripped, isNot(contains('drop end')));
      expect(stripped, isNot(contains('/* drop */')));
      expect(stripped, isNot(contains('/* nested */')));
      expect(stripped, contains('final kept = 1;'));
      expect(RegExp(r'\bFilePicker\.').allMatches(stripped).length, 10);
    });
  });
}

({int checkoutCount, List<String> violations}) _auditWorkflowCheckouts(
  String yamlContent,
  String sourceName,
) {
  final Object? doc = loadYaml(yamlContent);
  if (doc is! YamlMap) {
    return (checkoutCount: 0, violations: ['$sourceName: root YAML document is not a map']);
  }
  final Object? jobs = doc['jobs'];
  if (jobs is! YamlMap) {
    return (checkoutCount: 0, violations: ['$sourceName: missing jobs map']);
  }
  var checkoutCount = 0;
  final violations = <String>[];
  for (final jobEntry in jobs.entries) {
    final jobName = '${jobEntry.key}';
    final Object? job = jobEntry.value;
    if (job is! YamlMap) continue;
    final Object? steps = job['steps'];
    if (steps is! YamlList) continue;
    for (var i = 0; i < steps.length; i++) {
      final Object? step = steps[i];
      if (step is! YamlMap) continue;
      final Object? uses = step['uses'];
      if (uses is! String) continue;
      final trimmedUses = uses.trim();
      if (!trimmedUses.startsWith('actions/checkout@') && trimmedUses != 'actions/checkout') {
        continue;
      }
      checkoutCount++;
      final Object? withMap = step['with'];
      final Object? persist = withMap is YamlMap ? withMap['persist-credentials'] : null;
      if (persist is! bool || persist) {
        final stepName = step['name'] is String ? ' ("${step['name']}")' : '';
        violations.add(
          '$sourceName job "$jobName" step #${i + 1}$stepName ($trimmedUses) '
          'must explicitly set with.persist-credentials: false',
        );
      }
    }
  }
  return (checkoutCount: checkoutCount, violations: violations);
}

List<int>? _readPinnedUpstreamVectors(Directory upstreamDir) {
  if (!upstreamDir.existsSync()) return null;
  final isGitRepo =
      Directory(p.join(upstreamDir.path, '.git')).existsSync() ||
      File(p.join(upstreamDir.path, '.git')).existsSync();
  if (isGitRepo) {
    try {
      final result = Process.runSync('git', [
        '-C',
        upstreamDir.path,
        'show',
        '${BinaryManager.supportedReleaseTag}:test/fixtures/config_validation_vectors.json',
      ], stdoutEncoding: null);
      final Object? stdoutBytes = result.stdout;
      if (result.exitCode == 0 && stdoutBytes is List<int>) {
        return stdoutBytes;
      }
    } on ProcessException {
      return null;
    }
    return null;
  }
  final upstreamFile = File(
    p.join(upstreamDir.path, 'test', 'fixtures', 'config_validation_vectors.json'),
  );
  return upstreamFile.existsSync() ? upstreamFile.readAsBytesSync() : null;
}

final _dartIdentCharRe = RegExp(r'[A-Za-z0-9_$]');

String? _matchStringDelim(String src, int index) {
  for (final delim in const ["'''", '"""', "'", '"']) {
    if (src.startsWith(delim, index)) return delim;
  }
  return null;
}

String _stripDartComments(String src) {
  final out = StringBuffer();
  final stack = <({String delim, bool raw, int interpDepth})>[];
  var i = 0;

  while (i < src.length) {
    if (stack.isNotEmpty && stack.last.interpDepth == 0) {
      final top = stack.last;
      if (src.startsWith(top.delim, i)) {
        out.write(top.delim);
        i += top.delim.length;
        stack.removeLast();
      } else if (!top.raw && src.codeUnitAt(i) == 0x5C && i + 1 < src.length) {
        out.writeCharCode(src.codeUnitAt(i++));
        out.writeCharCode(src.codeUnitAt(i++));
      } else if (!top.raw && src.startsWith(r'${', i)) {
        out.write(r'${');
        i += 2;
        stack[stack.length - 1] = (delim: top.delim, raw: top.raw, interpDepth: 1);
      } else {
        out.writeCharCode(src.codeUnitAt(i++));
      }
      continue;
    }

    if (src.startsWith('//', i)) {
      out.write(' ');
      i += 2;
      while (i < src.length && src.codeUnitAt(i) != 0x0A) {
        i++;
      }
    } else if (src.startsWith('/*', i)) {
      out.write(' ');
      i += 2;
      var depth = 1;
      while (i < src.length && depth > 0) {
        if (src.startsWith('/*', i)) {
          depth++;
          i += 2;
        } else if (src.startsWith('*/', i)) {
          depth--;
          i += 2;
        } else {
          if (src.codeUnitAt(i) == 0x0A) out.writeCharCode(0x0A);
          i++;
        }
      }
    } else {
      final c = src.codeUnitAt(i);
      final isRawPrefix = c == 0x72 && (i == 0 || !_dartIdentCharRe.hasMatch(src[i - 1]));
      final rawDelim = isRawPrefix ? _matchStringDelim(src, i + 1) : null;
      final delim = rawDelim ?? _matchStringDelim(src, i);
      if (delim != null) {
        if (rawDelim != null) {
          out.writeCharCode(src.codeUnitAt(i++));
        }
        out.write(delim);
        i += delim.length;
        stack.add((delim: delim, raw: rawDelim != null, interpDepth: 0));
      } else if (stack.isNotEmpty && stack.last.interpDepth > 0) {
        final top = stack.last;
        if (c == 0x7B) {
          stack[stack.length - 1] = (
            delim: top.delim,
            raw: top.raw,
            interpDepth: top.interpDepth + 1,
          );
        } else if (c == 0x7D) {
          stack[stack.length - 1] = (
            delim: top.delim,
            raw: top.raw,
            interpDepth: top.interpDepth - 1,
          );
        }
        out.writeCharCode(src.codeUnitAt(i++));
      } else {
        out.writeCharCode(src.codeUnitAt(i++));
      }
    }
  }
  return out.toString();
}
