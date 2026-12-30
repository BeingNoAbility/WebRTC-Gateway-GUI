import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// Cross-platform single-instance lock for Linux & macOS with POSIX Unix Domain
/// Socket wake signaling (Windows enforces single-instance and window activation
/// natively via Win32 Mutex in `windows/runner/main.cpp`).
class SingleInstanceService {
  static const int maxSocketPathBytes = 96;
  static const int _maxWakePayloadBytes = 64;
  static const Duration _clientReadTimeout = Duration(milliseconds: 500);
  static const Duration _connectTimeout = Duration(milliseconds: 500);
  static const Duration _ackReadTimeout = Duration(milliseconds: 300);

  RandomAccessFile? _lockHandle;
  ServerSocket? _ipcServer;
  String? _boundSocketPath;
  void Function()? _onWakeRequested;
  bool _pendingWake = false;

  void Function()? get onWakeRequested => _onWakeRequested;

  /// Registers a wake callback invoked when a secondary instance signals this
  /// primary instance. If a wake signal arrived before registration, it is
  /// replayed immediately.
  set onWakeRequested(void Function()? callback) {
    _onWakeRequested = callback;
    if (callback != null && _pendingWake) {
      _pendingWake = false;
      callback();
    }
  }

  /// Resolves the deterministic POSIX Unix Domain Socket path for [dataDir],
  /// staying within the 96-byte UTF-8 safety margin below macOS's 104B `sun_path` cap:
  /// `dataDir/run/ipc.sock` -> `systemTemp/wgg_<hash12>/w.sock` -> `/tmp/wgg_<hash12>/w.sock`.
  static String resolveSocketPath(Directory dataDir, {@visibleForTesting String? tempDirOverride}) {
    String canonicalPath;
    try {
      canonicalPath = dataDir.resolveSymbolicLinksSync();
    } catch (_) {
      canonicalPath = p.normalize(dataDir.absolute.path);
    }
    final preferred = p.join(canonicalPath, 'run', 'ipc.sock');
    if (utf8.encode(preferred).length <= maxSocketPathBytes) {
      return preferred;
    }
    final hash12 = sha256.convert(utf8.encode(canonicalPath)).toString().substring(0, 12);
    final tempBase = tempDirOverride ?? Directory.systemTemp.path;
    final tempCandidate = p.join(tempBase, 'wgg_$hash12', 'w.sock');
    if (utf8.encode(tempCandidate).length <= maxSocketPathBytes) {
      return tempCandidate;
    }
    return '/tmp/wgg_$hash12/w.sock';
  }

  Future<bool> acquire(Directory dataDir) async {
    if (Platform.isWindows) return true;
    try {
      await dataDir.create(recursive: true);
      final sockPath = resolveSocketPath(dataDir);
      final file = File(p.join(dataDir.path, 'webrtc_gateway_gui.lock'));
      // Open in append mode so a second instance never truncates an active
      // holder's lock file before acquiring the advisory exclusive lock.
      final raf = await file.open(mode: FileMode.append);
      try {
        await raf.lock(FileLock.exclusive);
      } on FileSystemException {
        await raf.close();
        await _sendWakeSignal(sockPath);
        return false;
      }
      await raf.truncate(0);
      await raf.setPosition(0);
      await raf.writeString('$pid\n');
      await raf.flush();
      _lockHandle = raf;
      await _startWakeListener(sockPath);
      return true;
    } catch (_) {
      // Fail open on unexpected filesystem lock errors (e.g. unsupported FS).
      return true;
    }
  }

  Future<void> release() async {
    final server = _ipcServer;
    _ipcServer = null;
    final sockPath = _boundSocketPath;
    _boundSocketPath = null;
    _pendingWake = false;
    if (server != null) {
      try {
        await server.close();
      } catch (_) {}
    }
    final handle = _lockHandle;
    _lockHandle = null;
    if (handle != null) {
      if (sockPath != null) {
        try {
          if (FileSystemEntity.typeSync(sockPath, followLinks: false) ==
              FileSystemEntityType.unixDomainSock) {
            await File(sockPath).delete();
          }
        } catch (_) {}
      }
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

  void _triggerWake() {
    final callback = _onWakeRequested;
    if (callback != null) {
      _pendingWake = false;
      callback();
    } else {
      _pendingWake = true;
    }
  }

  Future<bool> _prepareSocketDirectory(String sockPath) async {
    final sockDirPath = p.dirname(sockPath);
    final existingType = FileSystemEntity.typeSync(sockDirPath, followLinks: false);
    if (existingType == FileSystemEntityType.link) return false;
    if (existingType != FileSystemEntityType.notFound &&
        existingType != FileSystemEntityType.directory) {
      return false;
    }
    if (existingType == FileSystemEntityType.notFound) {
      await Directory(sockDirPath).create(recursive: true);
    }
    if (FileSystemEntity.typeSync(sockDirPath, followLinks: false) !=
        FileSystemEntityType.directory) {
      return false;
    }
    try {
      final chmod = await Process.run('chmod', ['700', sockDirPath]);
      return chmod.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  Future<void> _startWakeListener(String sockPath) async {
    try {
      if (!await _prepareSocketDirectory(sockPath)) return;
      final existing = FileSystemEntity.typeSync(sockPath, followLinks: false);
      if (existing == FileSystemEntityType.unixDomainSock ||
          existing == FileSystemEntityType.file) {
        await File(sockPath).delete();
      } else if (existing == FileSystemEntityType.link) {
        await Link(sockPath).delete();
      } else if (existing != FileSystemEntityType.notFound) {
        return;
      }
      final server = await ServerSocket.bind(
        InternetAddress(sockPath, type: InternetAddressType.unix),
        0,
      );
      try {
        await Process.run('chmod', ['600', sockPath]);
      } catch (_) {}
      _ipcServer = server;
      _boundSocketPath = sockPath;
      server.listen(
        (client) => unawaited(_handleWakeClient(client)),
        onError: (Object _) {},
        cancelOnError: false,
      );
    } catch (_) {
      // Wake IPC is best-effort; exclusive flock still protects single-instance.
    }
  }

  Future<void> _handleWakeClient(Socket client) async {
    final buffer = <int>[];
    final receivedWake = Completer<bool>();
    StreamSubscription<Uint8List>? sub;
    final timer = Timer(_clientReadTimeout, () {
      if (!receivedWake.isCompleted) receivedWake.complete(false);
    });
    try {
      sub = client.listen(
        (chunk) {
          final remaining = _maxWakePayloadBytes - buffer.length;
          if (remaining > 0) {
            buffer.addAll(chunk.length <= remaining ? chunk : chunk.sublist(0, remaining));
          }
          final text = utf8.decode(buffer, allowMalformed: true);
          if (text.contains('WAKE')) {
            if (!receivedWake.isCompleted) receivedWake.complete(true);
          } else if (buffer.length >= _maxWakePayloadBytes) {
            if (!receivedWake.isCompleted) receivedWake.complete(false);
          }
        },
        onError: (Object _) {
          if (!receivedWake.isCompleted) receivedWake.complete(false);
        },
        onDone: () {
          if (!receivedWake.isCompleted) {
            final text = utf8.decode(buffer, allowMalformed: true);
            receivedWake.complete(text.contains('WAKE'));
          }
        },
        cancelOnError: true,
      );
      if (await receivedWake.future) {
        try {
          client.write('OK\n');
          await client.flush().timeout(const Duration(milliseconds: 200));
        } catch (_) {}
        _triggerWake();
      }
    } catch (_) {
      // Ignore malformed or aborted client connections.
    } finally {
      timer.cancel();
      await sub?.cancel();
      try {
        client.destroy();
      } catch (_) {}
    }
  }

  Future<void> _sendWakeSignal(String sockPath) async {
    Socket? socket;
    try {
      if (FileSystemEntity.typeSync(p.dirname(sockPath), followLinks: false) !=
          FileSystemEntityType.directory) {
        return;
      }
      if (FileSystemEntity.typeSync(sockPath, followLinks: false) !=
          FileSystemEntityType.unixDomainSock) {
        return;
      }
      socket = await Socket.connect(
        InternetAddress(sockPath, type: InternetAddressType.unix),
        0,
        timeout: _connectTimeout,
      );
      socket.write('WAKE\n');
      await socket.flush().timeout(const Duration(milliseconds: 200));
      await socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .first
          .timeout(_ackReadTimeout, onTimeout: () => '');
    } catch (_) {
      // Swallow IPC errors silently so the secondary instance exits cleanly.
    } finally {
      try {
        socket?.destroy();
      } catch (_) {}
    }
  }
}
