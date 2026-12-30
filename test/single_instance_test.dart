import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:webrtc_gateway_gui/services/single_instance_service.dart';

Future<String> _sendRawUnixMessage(String sockPath, String message) async {
  final socket = await Socket.connect(
    InternetAddress(sockPath, type: InternetAddressType.unix),
    0,
    timeout: const Duration(seconds: 2),
  );
  try {
    socket.write(message);
    await socket.flush();
    return await socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 2), onTimeout: () => '');
  } finally {
    socket.destroy();
  }
}

void main() {
  test('release() is idempotent on all platforms even without prior acquire()', () async {
    final service = SingleInstanceService();
    await service.release();
    await service.release();

    final dir = await Directory.systemTemp.createTemp('gw_single_idemp_');
    addTearDown(() => dir.delete(recursive: true));
    expect(await service.acquire(dir), isTrue);
    await service.release();
    await service.release();
  });

  test(
    'SingleInstanceService enforces real cross-process POSIX lock and sends WAKE to holder UDS',
    () async {
      final dir = await Directory.systemTemp.createTemp('gw_single_inst_');
      addTearDown(() => dir.delete(recursive: true));

      final sockPath = SingleInstanceService.resolveSocketPath(dir);
      final holderScript = File(p.join(dir.path, 'lock_holder.dart'));
      await holderScript.writeAsString('''
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final dirPath = args[0];
  final sockPath = args[1];
  final lockFile = File('\$dirPath/webrtc_gateway_gui.lock');
  final raf = await lockFile.open(mode: FileMode.append);
  await raf.lock(FileLock.exclusive);
  await raf.truncate(0);
  await raf.setPosition(0);
  await raf.writeString('\$pid\\n');
  await raf.flush();

  await Directory(File(sockPath).parent.path).create(recursive: true);
  final server = await ServerSocket.bind(
    InternetAddress(sockPath, type: InternetAddressType.unix),
    0,
  );
  server.listen((client) async {
    final msg = await client.cast<List<int>>().transform(utf8.decoder).first.timeout(
      const Duration(seconds: 2),
      onTimeout: () => '',
    );
    stdout.writeln('WOKE:\${msg.trim()}');
    client.write('OK\\n');
    await client.flush();
    client.destroy();
  });

  stdout.writeln('LOCKED:\$pid');
  await stdin.drain<void>();
  await server.close();
  if (FileSystemEntity.typeSync(sockPath, followLinks: false) ==
      FileSystemEntityType.unixDomainSock) {
    await File(sockPath).delete();
  }
  await raf.unlock();
  await raf.close();
}
''');

      final child = await Process.start('dart', [holderScript.path, dir.path, sockPath]);
      final childStderr = StringBuffer();
      final stderrDone = child.stderr
          .transform(utf8.decoder)
          .forEach(childStderr.write)
          .catchError((Object _) {});
      final linesController = StreamController<String>.broadcast();
      final stdoutSub = child.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(linesController.add);
      var childExited = false;
      addTearDown(() async {
        await stdoutSub.cancel();
        await linesController.close();
        if (!childExited) {
          child.kill(ProcessSignal.sigkill);
          await child.exitCode;
        }
        await stderrDone.timeout(const Duration(seconds: 2), onTimeout: () {});
      });

      final lockedLine = await linesController.stream.first.timeout(const Duration(seconds: 10));
      expect(lockedLine, startsWith('LOCKED:'), reason: 'stderr:\n$childStderr');
      final holderPid = lockedLine.substring('LOCKED:'.length).trim();

      final lockFile = File(p.join(dir.path, 'webrtc_gateway_gui.lock'));
      expect(await lockFile.readAsString(), '$holderPid\n');

      // Second instance must fail lock, preserve holder PID, AND send WAKE over UDS.
      final wokeFuture = linesController.stream
          .firstWhere((line) => line.startsWith('WOKE:'))
          .timeout(const Duration(seconds: 5));
      final contender = SingleInstanceService();
      addTearDown(contender.release);
      expect(await contender.acquire(dir), isFalse);
      expect(await lockFile.readAsString(), '$holderPid\n');
      expect(await wokeFuture, 'WOKE:WAKE');

      // Release holder gracefully; lock file inode must remain on disk.
      await child.stdin.close();
      final holderExit = await child.exitCode.timeout(const Duration(seconds: 5));
      childExited = true;
      await stderrDone.timeout(const Duration(seconds: 2), onTimeout: () {});
      expect(holderExit, 0, reason: 'Lock holder exited with $holderExit\nstderr:\n$childStderr');
      expect(await lockFile.exists(), isTrue);

      // Now this process acquires the lock, writes its own PID, and release() removes socket only.
      final winner = SingleInstanceService();
      addTearDown(winner.release);
      expect(await winner.acquire(dir), isTrue);
      expect(await lockFile.readAsString(), '$pid\n');
      expect(
        FileSystemEntity.typeSync(sockPath, followLinks: false),
        FileSystemEntityType.unixDomainSock,
      );
      expect((await Directory(p.dirname(sockPath)).stat()).mode & 0x1ff, 0x1c0);
      expect((await File(sockPath).stat()).mode & 0x1ff, 0x180);

      await winner.release();
      expect(await lockFile.exists(), isTrue);
      expect(
        FileSystemEntity.typeSync(sockPath, followLinks: false),
        FileSystemEntityType.notFound,
      );

      // Re-acquiring after release succeeds cleanly.
      final secondWin = SingleInstanceService();
      addTearDown(secondWin.release);
      expect(await secondWin.acquire(dir), isTrue);
      await secondWin.release();
    },
    skip: Platform.isWindows ? 'POSIX UDS only' : false,
  );

  test(
    'primary UDS listener buffers pending wake before callback registration and handles live wakes',
    () async {
      final dir = await Directory.systemTemp.createTemp('gw_uds_wake_');
      addTearDown(() => dir.delete(recursive: true));

      final primary = SingleInstanceService();
      addTearDown(primary.release);
      expect(await primary.acquire(dir), isTrue);

      final sockPath = SingleInstanceService.resolveSocketPath(dir);
      // Send WAKE before onWakeRequested is registered; must buffer and replay on registration.
      expect(await _sendRawUnixMessage(sockPath, 'WAKE\n'), 'OK\n');

      // Malformed / oversized garbage payload must not trigger wake or stall listener.
      expect(await _sendRawUnixMessage(sockPath, 'X' * 128), isEmpty);

      var wakeCount = 0;
      primary.onWakeRequested = () => wakeCount++;
      expect(wakeCount, 1);

      // Subsequent WAKE triggers immediately via registered callback.
      expect(await _sendRawUnixMessage(sockPath, 'WAKE\n'), 'OK\n');
      expect(wakeCount, 2);

      // Re-assigning callback must not double-replay already consumed pending wake.
      primary.onWakeRequested = () => wakeCount += 10;
      expect(wakeCount, 2);
    },
    skip: Platform.isWindows ? 'POSIX UDS only' : false,
  );

  test(
    'primary recovers from stale unix socket, stale file, and symlink without following symlink',
    () async {
      final dir = await Directory.systemTemp.createTemp('gw_uds_stale_');
      addTearDown(() => dir.delete(recursive: true));

      final sockPath = SingleInstanceService.resolveSocketPath(dir);
      final runDir = Directory(p.dirname(sockPath));
      await runDir.create(recursive: true);

      // 1. Real stale Unix domain socket left by a SIGKILL'd process.
      final binderScript = File(p.join(dir.path, 'stale_binder.dart'))
        ..writeAsStringSync('''
import 'dart:io';

Future<void> main(List<String> args) async {
  await ServerSocket.bind(InternetAddress(args[0], type: InternetAddressType.unix), 0);
  stdout.writeln('BOUND');
  await stdin.drain<void>();
}
''');
      final binder = await Process.start('dart', [binderScript.path, sockPath]);
      final boundLine = await binder.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 10));
      expect(boundLine, 'BOUND');
      binder.kill(ProcessSignal.sigkill);
      await binder.exitCode;
      expect(
        FileSystemEntity.typeSync(sockPath, followLinks: false),
        FileSystemEntityType.unixDomainSock,
      );

      final first = SingleInstanceService();
      addTearDown(first.release);
      expect(await first.acquire(dir), isTrue);
      var woke = false;
      first.onWakeRequested = () => woke = true;
      expect(await _sendRawUnixMessage(sockPath, 'WAKE\n'), 'OK\n');
      expect(woke, isTrue);
      await first.release();

      // 2. Stale regular file planted at sockPath is cleaned up.
      File(sockPath).writeAsStringSync('stale-file');
      final staleFileService = SingleInstanceService();
      addTearDown(staleFileService.release);
      expect(await staleFileService.acquire(dir), isTrue);
      expect(
        FileSystemEntity.typeSync(sockPath, followLinks: false),
        FileSystemEntityType.unixDomainSock,
      );
      await staleFileService.release();

      // 3. Symlink planted at sockPath must be unlinked without harming the target file.
      final canary = File(p.join(dir.path, 'canary.txt'))..writeAsStringSync('keep-me');
      await Link(sockPath).create(canary.path);
      final second = SingleInstanceService();
      addTearDown(second.release);
      expect(await second.acquire(dir), isTrue);
      expect(await canary.exists(), isTrue);
      expect(await canary.readAsString(), 'keep-me');
      expect(
        FileSystemEntity.typeSync(sockPath, followLinks: false),
        FileSystemEntityType.unixDomainSock,
      );
      await second.release();
    },
    skip: Platform.isWindows ? 'POSIX UDS only' : false,
  );

  test(
    'long >104B dataDir falls back deterministically to short UDS path and supports WAKE',
    () async {
      final base = await Directory.systemTemp.createTemp('gw_long_uds_');
      addTearDown(() => base.delete(recursive: true));
      final deepDir = Directory(
        p.join(
          base.path,
          'segment_alpha_0123456789',
          'segment_beta_0123456789',
          'segment_gamma_0123456789_deep_portable',
        ),
      );
      await deepDir.create(recursive: true);
      expect(utf8.encode(p.join(deepDir.path, 'run', 'ipc.sock')).length, greaterThan(104));

      // Tier 2 fallback under systemTemp stays <= 96B.
      final resolved = SingleInstanceService.resolveSocketPath(deepDir);
      expect(
        utf8.encode(resolved).length,
        lessThanOrEqualTo(SingleInstanceService.maxSocketPathBytes),
      );
      expect(p.basename(resolved), 'w.sock');
      addTearDown(() async {
        final fallbackDir = Directory(p.dirname(resolved));
        if (await fallbackDir.exists()) await fallbackDir.delete(recursive: true);
      });

      // Tier 3 fallback to /tmp/wgg_<hash12>/w.sock when systemTemp itself is >96B.
      final longTemp = '/var/folders/${'a' * 85}/T';
      final tier3 = SingleInstanceService.resolveSocketPath(deepDir, tempDirOverride: longTemp);
      expect(tier3, startsWith('/tmp/wgg_'));
      expect(tier3, endsWith('/w.sock'));
      expect(utf8.encode(tier3).length, lessThanOrEqualTo(32));

      // Live acquire + WAKE + release over the short fallback socket.
      final primary = SingleInstanceService();
      addTearDown(primary.release);
      expect(await primary.acquire(deepDir), isTrue);
      var woke = false;
      primary.onWakeRequested = () => woke = true;
      expect(await _sendRawUnixMessage(resolved, 'WAKE\n'), 'OK\n');
      expect(woke, isTrue);

      await primary.release();
      expect(
        FileSystemEntity.typeSync(resolved, followLinks: false),
        FileSystemEntityType.notFound,
      );
    },
    skip: Platform.isWindows ? 'POSIX UDS only' : false,
  );
}
