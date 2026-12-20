import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Thrown when local secret envelope protection or decryption fails
/// (for example Windows DPAPI failure or storage-mode mismatch).
class SecretProtectionException implements Exception {
  final String message;

  const SecretProtectionException(this.message);

  @override
  String toString() => 'SecretProtectionException: $message';
}

/// Abstracts OS-level at-rest protection for sensitive credentials persisted
/// inside `webrtc_gateway_config.json`.
abstract interface class SecretProtector {
  String get scheme;
  bool get isActive;

  Uint8List protect(Uint8List plaintext);
  Uint8List unprotect(Uint8List ciphertext);
}

/// Pass-through protector used on macOS, Linux, portable mode, and in-memory tests.
final class NoopSecretProtector implements SecretProtector {
  const NoopSecretProtector();

  @override
  String get scheme => 'none';

  @override
  bool get isActive => false;

  @override
  Uint8List protect(Uint8List plaintext) => Uint8List.fromList(plaintext);

  @override
  Uint8List unprotect(Uint8List ciphertext) => Uint8List.fromList(ciphertext);
}

final class _DataBlob extends Struct {
  @Uint32()
  external int cbData;

  external Pointer<Uint8> pbData;
}

typedef _CryptProtectDataNative =
    Int32 Function(
      Pointer<_DataBlob> pDataIn,
      Pointer<Void> szDataDescr,
      Pointer<_DataBlob> pOptionalEntropy,
      Pointer<Void> pvReserved,
      Pointer<Void> pPromptStruct,
      Uint32 dwFlags,
      Pointer<_DataBlob> pDataOut,
    );
typedef _CryptProtectDataDart =
    int Function(
      Pointer<_DataBlob> pDataIn,
      Pointer<Void> szDataDescr,
      Pointer<_DataBlob> pOptionalEntropy,
      Pointer<Void> pvReserved,
      Pointer<Void> pPromptStruct,
      int dwFlags,
      Pointer<_DataBlob> pDataOut,
    );

typedef _CryptUnprotectDataNative =
    Int32 Function(
      Pointer<_DataBlob> pDataIn,
      Pointer<Void> ppszDataDescr,
      Pointer<_DataBlob> pOptionalEntropy,
      Pointer<Void> pvReserved,
      Pointer<Void> pPromptStruct,
      Uint32 dwFlags,
      Pointer<_DataBlob> pDataOut,
    );
typedef _CryptUnprotectDataDart =
    int Function(
      Pointer<_DataBlob> pDataIn,
      Pointer<Void> ppszDataDescr,
      Pointer<_DataBlob> pOptionalEntropy,
      Pointer<Void> pvReserved,
      Pointer<Void> pPromptStruct,
      int dwFlags,
      Pointer<_DataBlob> pDataOut,
    );

typedef _LocalFreeNative = Pointer<Void> Function(Pointer<Void> hMem);
typedef _LocalFreeDart = Pointer<Void> Function(Pointer<Void> hMem);

typedef _GetLastErrorNative = Uint32 Function();
typedef _GetLastErrorDart = int Function();

/// Windows current-user DPAPI protector backed directly by `crypt32.dll` and
/// `kernel32.dll` via `dart:ffi`. Never spawns UI prompts so `--minimized`
/// autostart remains completely non-interactive.
final class WindowsDpapiProtector implements SecretProtector {
  static const String dpapiScheme = 'windows-dpapi-v1';
  static const int _cryptProtectUiForbidden = 0x01;
  static final Uint8List _entropy = Uint8List.fromList(
    utf8.encode('WebRTC-Gateway-GUI:dpapi:v1'),
  );

  late final _CryptProtectDataDart _cryptProtectData;
  late final _CryptUnprotectDataDart _cryptUnprotectData;
  late final _LocalFreeDart _localFree;
  late final _GetLastErrorDart _getLastError;

  WindowsDpapiProtector() {
    if (!Platform.isWindows) {
      throw UnsupportedError(
        'WindowsDpapiProtector is only supported on Windows.',
      );
    }
    final crypt32 = DynamicLibrary.open('crypt32.dll');
    final kernel32 = DynamicLibrary.open('kernel32.dll');

    _cryptProtectData = crypt32
        .lookupFunction<_CryptProtectDataNative, _CryptProtectDataDart>(
          'CryptProtectData',
        );
    _cryptUnprotectData = crypt32
        .lookupFunction<_CryptUnprotectDataNative, _CryptUnprotectDataDart>(
          'CryptUnprotectData',
        );
    _localFree = kernel32.lookupFunction<_LocalFreeNative, _LocalFreeDart>(
      'LocalFree',
    );
    _getLastError = kernel32
        .lookupFunction<_GetLastErrorNative, _GetLastErrorDart>(
          'GetLastError',
          isLeaf: true,
        );
    // Warm up the leaf FFI binding before first real DPAPI invocation.
    _getLastError();
  }

  @override
  String get scheme => dpapiScheme;

  @override
  bool get isActive => true;

  @override
  Uint8List protect(Uint8List plaintext) {
    Pointer<_DataBlob> inBlob = nullptr;
    Pointer<Uint8> inBuf = nullptr;
    Pointer<_DataBlob> entropyBlob = nullptr;
    Pointer<Uint8> entropyBuf = nullptr;
    Pointer<_DataBlob> outBlob = nullptr;

    try {
      inBlob = calloc<_DataBlob>();
      inBuf = calloc<Uint8>(plaintext.isEmpty ? 1 : plaintext.length);
      if (plaintext.isNotEmpty) {
        inBuf.asTypedList(plaintext.length).setAll(0, plaintext);
      }
      inBlob.ref
        ..cbData = plaintext.length
        ..pbData = inBuf;

      entropyBlob = calloc<_DataBlob>();
      entropyBuf = calloc<Uint8>(_entropy.length);
      entropyBuf.asTypedList(_entropy.length).setAll(0, _entropy);
      entropyBlob.ref
        ..cbData = _entropy.length
        ..pbData = entropyBuf;

      outBlob = calloc<_DataBlob>();

      final result = _cryptProtectData(
        inBlob,
        nullptr,
        entropyBlob,
        nullptr,
        nullptr,
        _cryptProtectUiForbidden,
        outBlob,
      );
      if (result == 0) {
        final code = _getLastError();
        throw SecretProtectionException(
          'Windows DPAPI CryptProtectData failed (error=$code).',
        );
      }

      final outLen = outBlob.ref.cbData;
      final outPtr = outBlob.ref.pbData;
      if (outLen == 0) {
        return Uint8List(0);
      }
      if (outPtr == nullptr) {
        throw const SecretProtectionException(
          'Windows DPAPI CryptProtectData returned a null buffer.',
        );
      }
      return Uint8List.fromList(outPtr.asTypedList(outLen));
    } finally {
      if (inBuf != nullptr) {
        if (plaintext.isNotEmpty) {
          inBuf.asTypedList(plaintext.length).fillRange(0, plaintext.length, 0);
        }
        calloc.free(inBuf);
      }
      if (entropyBuf != nullptr) {
        entropyBuf.asTypedList(_entropy.length).fillRange(0, _entropy.length, 0);
        calloc.free(entropyBuf);
      }
      if (outBlob != nullptr) {
        final outPtr = outBlob.ref.pbData;
        if (outPtr != nullptr) {
          _localFree(outPtr.cast<Void>());
        }
        calloc.free(outBlob);
      }
      if (inBlob != nullptr) calloc.free(inBlob);
      if (entropyBlob != nullptr) calloc.free(entropyBlob);
    }
  }

  @override
  Uint8List unprotect(Uint8List ciphertext) {
    if (ciphertext.isEmpty) {
      throw const SecretProtectionException(
        'Protected secrets blob must not be empty.',
      );
    }

    Pointer<_DataBlob> inBlob = nullptr;
    Pointer<Uint8> inBuf = nullptr;
    Pointer<_DataBlob> entropyBlob = nullptr;
    Pointer<Uint8> entropyBuf = nullptr;
    Pointer<_DataBlob> outBlob = nullptr;

    try {
      inBlob = calloc<_DataBlob>();
      inBuf = calloc<Uint8>(ciphertext.length);
      inBuf.asTypedList(ciphertext.length).setAll(0, ciphertext);
      inBlob.ref
        ..cbData = ciphertext.length
        ..pbData = inBuf;

      entropyBlob = calloc<_DataBlob>();
      entropyBuf = calloc<Uint8>(_entropy.length);
      entropyBuf.asTypedList(_entropy.length).setAll(0, _entropy);
      entropyBlob.ref
        ..cbData = _entropy.length
        ..pbData = entropyBuf;

      outBlob = calloc<_DataBlob>();

      final result = _cryptUnprotectData(
        inBlob,
        nullptr,
        entropyBlob,
        nullptr,
        nullptr,
        _cryptProtectUiForbidden,
        outBlob,
      );
      if (result == 0) {
        final code = _getLastError();
        throw SecretProtectionException(
          'Windows DPAPI CryptUnprotectData failed (error=$code).',
        );
      }

      final outLen = outBlob.ref.cbData;
      final outPtr = outBlob.ref.pbData;
      if (outLen == 0) {
        return Uint8List(0);
      }
      if (outPtr == nullptr) {
        throw const SecretProtectionException(
          'Windows DPAPI CryptUnprotectData returned a null buffer.',
        );
      }
      return Uint8List.fromList(outPtr.asTypedList(outLen));
    } finally {
      if (inBuf != nullptr) {
        calloc.free(inBuf);
      }
      if (entropyBuf != nullptr) {
        entropyBuf.asTypedList(_entropy.length).fillRange(0, _entropy.length, 0);
        calloc.free(entropyBuf);
      }
      if (outBlob != nullptr) {
        final outPtr = outBlob.ref.pbData;
        final outLen = outBlob.ref.cbData;
        if (outPtr != nullptr) {
          if (outLen > 0) {
            outPtr.asTypedList(outLen).fillRange(0, outLen, 0);
          }
          _localFree(outPtr.cast<Void>());
        }
        calloc.free(outBlob);
      }
      if (inBlob != nullptr) calloc.free(inBlob);
      if (entropyBlob != nullptr) calloc.free(entropyBlob);
    }
  }
}
