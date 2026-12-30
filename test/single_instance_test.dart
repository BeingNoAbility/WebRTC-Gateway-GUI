import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:webrtc_gateway_gui/services/single_instance_service.dart';

void main() {
  test(
    'SingleInstanceService enforces real cross-process POSIX lock without truncating or unlinking',
    () async {
      final dir = await Directory.systemTemp.createTemp('gw_single_inst_');
      addTearDown(() => dir.delete(recursive: true));

      final holderScript = File(p.join(dir.path, 'lock_holder.dart'));
      await holderScript.writeAsString('''
import 'dart:io';

Future<void> main(List<String> args) async {
  final lockFile = File('\${args[0]}/webrtc_gateway_gui.lock');
  final raf = await lockFile.open(mode: FileMode.append);
  await raf.lock(FileLock.exclusive);
  await raf.truncate(0);
  await raf.setPosition(0);
  await raf.writeString('\$pid\\n');
  await raf.flush();
  stdout.writeln('LOCKED:\$pid');
  await stdin.drain<void>();
  await raf.unlock();
  await raf.close();
}
''');

      final child = await Process.start('dart', [holderScript.path, dir.path]);
      final childStderr = StringBuffer();
      final stderrDone = child.stderr
          .transform(utf8.decoder)
          .forEach(childStderr.write)
          .catchError((Object _) {});
      var childExited = false;
      addTearDown(() async {
        if (!childExited) {
          child.kill(ProcessSignal.sigkill);
          await child.exitCode;
        }
        await stderrDone.timeout(const Duration(seconds: 2), onTimeout: () {});
      });

      final String lockedLine;
      try {
        lockedLine = await child.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .first
            .timeout(const Duration(seconds: 10));
      } catch (error) {
        await stderrDone.timeout(const Duration(milliseconds: 500), onTimeout: () {});
        fail('Lock holder failed before LOCKED handshake ($error)\nstderr:\n$childStderr');
      }
      expect(lockedLine, startsWith('LOCKED:'), reason: 'stderr:\n$childStderr');
      final holderPid = lockedLine.substring('LOCKED:'.length).trim();

      final lockFile = File(p.join(dir.path, 'webrtc_gateway_gui.lock'));
      expect(await lockFile.readAsString(), '$holderPid\n');

      // Second process must fail to acquire AND must NOT truncate the active holder's PID.
      final contender = SingleInstanceService();
      addTearDown(contender.release);
      expect(await contender.acquire(dir), isFalse);
      expect(await lockFile.readAsString(), '$holderPid\n');

      // Release holder gracefully; lock file inode must remain on disk.
      await child.stdin.close();
      final holderExit = await child.exitCode.timeout(const Duration(seconds: 5));
      childExited = true;
      await stderrDone.timeout(const Duration(seconds: 2), onTimeout: () {});
      expect(holderExit, 0, reason: 'Lock holder exited with $holderExit\nstderr:\n$childStderr');
      expect(await lockFile.exists(), isTrue);

      // Now this process acquires the lock, writes its own PID, and release() keeps the lock file.
      final winner = SingleInstanceService();
      addTearDown(winner.release);
      expect(await winner.acquire(dir), isTrue);
      expect(await lockFile.readAsString(), '$pid\n');
      await winner.release();
      expect(await lockFile.exists(), isTrue);

      // Re-acquiring after release succeeds cleanly.
      final secondWin = SingleInstanceService();
      addTearDown(secondWin.release);
      expect(await secondWin.acquire(dir), isTrue);
      await secondWin.release();
    },
    skip: Platform.isWindows,
  );
}
