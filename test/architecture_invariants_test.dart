import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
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

    test('CI workflow enforces top-level read-only permissions and persist-credentials: false', () {
      final workflow = File('.github/workflows/build-and-release.yml').readAsStringSync();
      expect(
        RegExp(r'^permissions:\s*\n\s+contents:\s*read\b', multiLine: true).hasMatch(workflow),
        isTrue,
      );
      expect(workflow, contains('persist-credentials: false'));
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
        'turn_url',
        'proxy_url',
        'upstream_host',
        'cap_path',
      ]) {
        expect(decoded[section], isA<Map<String, dynamic>>(), reason: 'Missing section $section');
      }

      final upstreamFile = File(
        '/home/agent/webrtc-gateway/test/fixtures/config_validation_vectors.json',
      );
      if (upstreamFile.existsSync()) {
        expect(localBytes, equals(upstreamFile.readAsBytesSync()));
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

    test('CI macOS release signing applies Release.entitlements and the file exists', () {
      final entitlements = File('macos/Runner/Release.entitlements');
      expect(entitlements.existsSync(), isTrue);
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
  });
}

String _stripDartComments(String src) =>
    src.replaceAll(RegExp(r'/\*[\s\S]*?\*/'), ' ').replaceAll(RegExp(r'//[^\n]*'), ' ');
