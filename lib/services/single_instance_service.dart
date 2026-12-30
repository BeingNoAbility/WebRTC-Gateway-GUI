import 'dart:io';

import 'package:path/path.dart' as p;

/// Cross-platform single-instance lock for Linux & macOS (Windows enforces
/// single-instance natively via Win32 Mutex in `windows/runner/main.cpp`).
class SingleInstanceService {
  RandomAccessFile? _lockHandle;

  Future<bool> acquire(Directory dataDir) async {
    if (Platform.isWindows) return true;
    try {
      await dataDir.create(recursive: true);
      final file = File(p.join(dataDir.path, 'webrtc_gateway_gui.lock'));
      // Open in append mode so a second instance never truncates an active
      // holder's lock file before acquiring the advisory exclusive lock.
      final raf = await file.open(mode: FileMode.append);
      try {
        await raf.lock(FileLock.exclusive);
      } on FileSystemException {
        await raf.close();
        return false;
      }
      await raf.truncate(0);
      await raf.setPosition(0);
      await raf.writeString('$pid\n');
      await raf.flush();
      _lockHandle = raf;
      return true;
    } catch (_) {
      // Fail open on unexpected filesystem lock errors (e.g. unsupported FS).
      return true;
    }
  }

  Future<void> release() async {
    final handle = _lockHandle;
    _lockHandle = null;
    if (handle != null) {
      try {
        await handle.unlock();
      } catch (_) {}
      try {
        await handle.close();
      } catch (_) {}
    }
    // Never unlink the lock file on POSIX: unlinking allows a new process to
    // create and lock a fresh inode while another holder still locks the old inode.
  }
}
