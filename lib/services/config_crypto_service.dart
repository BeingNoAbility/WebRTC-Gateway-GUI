import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:flutter/foundation.dart';

import '../core/i18n.dart';

/// Argon2id KDF cost parameters for encrypted migration bundles.
class Argon2idParams {
  final int memoryKib;
  final int iterations;
  final int parallelism;

  const Argon2idParams({
    required this.memoryKib,
    required this.iterations,
    required this.parallelism,
  });

  /// Production OWASP Argon2id baseline (19 MiB, t=2, p=1).
  static const Argon2idParams defaultParams = Argon2idParams(
    memoryKib: ConfigCryptoService.defaultMemoryKib,
    iterations: ConfigCryptoService.defaultIterations,
    parallelism: ConfigCryptoService.defaultParallelism,
  );

  /// Lightweight valid parameters within production DoS/security bounds for
  /// fast unit and widget tests.
  @visibleForTesting
  static const Argon2idParams fastTestParams = Argon2idParams(
    memoryKib: ConfigCryptoService.minMemoryKib,
    iterations: ConfigCryptoService.minIterations,
    parallelism: ConfigCryptoService.minParallelism,
  );
}

/// Thrown when decrypting an encrypted migration bundle fails authentication
/// (e.g. incorrect passphrase, modified ciphertext/MAC, or modified KDF/AAD header).
class EncryptedConfigAuthException implements Exception {
  final String message;

  const EncryptedConfigAuthException(this.message);

  @override
  String toString() => 'EncryptedConfigAuthException: $message';
}

/// Thrown when an encrypted migration bundle envelope or its decrypted payload
/// violates the schema, type, size, or KDF DoS bounds.
class EncryptedConfigFormatException implements Exception {
  final String message;

  const EncryptedConfigFormatException(this.message);

  @override
  String toString() => 'EncryptedConfigFormatException: $message';
}

/// Validated binary fields of an encrypted configuration envelope, safe to send
/// across Dart Isolates.
class ParsedEncryptedEnvelope {
  final int memoryKib;
  final int iterations;
  final int parallelism;
  final Uint8List salt;
  final Uint8List nonce;
  final Uint8List ciphertext;
  final Uint8List mac;

  const ParsedEncryptedEnvelope({
    required this.memoryKib,
    required this.iterations,
    required this.parallelism,
    required this.salt,
    required this.nonce,
    required this.ciphertext,
    required this.mac,
  });
}

typedef _EncryptWorkerInput = ({
  Uint8List plaintext,
  String passphrase,
  int memoryKib,
  int iterations,
  int parallelism,
  Uint8List salt,
  Uint8List nonce,
});

typedef _EncryptWorkerOutput = ({Uint8List ciphertext, Uint8List mac});

typedef _DecryptWorkerInput = ({
  String passphrase,
  int memoryKib,
  int iterations,
  int parallelism,
  Uint8List salt,
  Uint8List nonce,
  Uint8List ciphertext,
  Uint8List mac,
});

/// Pure-Dart Argon2id + AES-256-GCM encryption service for cross-platform
/// `.enc.json` configuration migration bundles.
class ConfigCryptoService {
  static const String envelopeFormat = 'webrtc-gateway-gui-encrypted-bundle';
  static const int envelopeVersion = 1;
  static const String kdfName = 'argon2id';
  static const String cipherName = 'aes-256-gcm';

  static const int defaultMemoryKib = 19456; // 19 MiB (OWASP Argon2id baseline)
  static const int defaultIterations = 2;
  static const int defaultParallelism = 1;

  static const int minMemoryKib = 8192;
  static const int maxMemoryKib = 65536;
  static const int minIterations = 1;
  static const int maxIterations = 6;
  static const int minParallelism = 1;
  static const int maxParallelism = 4;
  static const int maxMemoryIterationsProduct = 131072;

  static const int saltLength = 16;
  static const int nonceLength = 12;
  static const int macLength = 16;
  static const int keyLength = 32;
  static const int minPassphraseRunes = 8;
  static const int maxCiphertextBase64Length = 14 * 1024 * 1024;
  static const int _maxSmallFieldBase64Length = 64;

  static bool isEncryptedEnvelope(Map<dynamic, dynamic> map) =>
      map['format'] == envelopeFormat;

  static String buildAadString({
    required int memoryKib,
    required int iterations,
    required int parallelism,
  }) =>
      '$envelopeFormat:v$envelopeVersion:$kdfName:$memoryKib:$iterations:$parallelism:$cipherName';

  /// Validates a passphrase intended for exporting a new encrypted migration
  /// bundle. Passphrases are never trimmed silently.
  static String? validateExportPassphrase(String passphrase, {AppI18n? i18n}) {
    final l10n = i18n ?? AppI18n();
    if (passphrase.isEmpty) {
      return l10n.pick('请输入加密口令', 'Please enter an encryption passphrase.');
    }
    if (passphrase != passphrase.trim()) {
      return l10n.pick(
        '口令首尾不能包含空白字符',
        'Passphrase must not start or end with whitespace.',
      );
    }
    if (passphrase.runes.length < minPassphraseRunes) {
      return l10n.pick(
        '口令长度至少需要 $minPassphraseRunes 个字符',
        'Passphrase must be at least $minPassphraseRunes characters long.',
      );
    }
    return null;
  }

  static void _validateKdfParams({
    required int memoryKib,
    required int iterations,
    required int parallelism,
  }) {
    if (memoryKib < minMemoryKib || memoryKib > maxMemoryKib) {
      throw const EncryptedConfigFormatException(
        'Unsupported Argon2id memory_kib parameter.',
      );
    }
    if (iterations < minIterations || iterations > maxIterations) {
      throw const EncryptedConfigFormatException(
        'Unsupported Argon2id iterations parameter.',
      );
    }
    if (parallelism < minParallelism || parallelism > maxParallelism) {
      throw const EncryptedConfigFormatException(
        'Unsupported Argon2id parallelism parameter.',
      );
    }
    if (memoryKib * iterations > maxMemoryIterationsProduct) {
      throw const EncryptedConfigFormatException(
        'Argon2id cost exceeds safety limit.',
      );
    }
  }

  /// Validates the outer JSON/YAML envelope structure, base64 lengths, decoded
  /// byte lengths, and Argon2id DoS bounds before prompting for a passphrase.
  static ParsedEncryptedEnvelope parseAndValidateEnvelope(
    Map<dynamic, dynamic> rawMap,
  ) {
    if (!rawMap.keys.every((k) => k is String)) {
      throw const EncryptedConfigFormatException(
        'Encrypted bundle header must use string keys.',
      );
    }
    final map = Map<String, dynamic>.from(rawMap);
    if (map['format'] != envelopeFormat) {
      throw const EncryptedConfigFormatException(
        'Unrecognized encrypted bundle format.',
      );
    }
    final version = map['version'];
    if (version is! int || version != envelopeVersion) {
      throw const EncryptedConfigFormatException(
        'Unsupported encrypted bundle version.',
      );
    }
    if (map['kdf'] != kdfName) {
      throw const EncryptedConfigFormatException(
        'Unsupported encrypted bundle KDF.',
      );
    }
    if (map['cipher'] != cipherName) {
      throw const EncryptedConfigFormatException(
        'Unsupported encrypted bundle cipher.',
      );
    }

    final rawKdfParams = map['kdf_params'];
    if (rawKdfParams is! Map || !rawKdfParams.keys.every((k) => k is String)) {
      throw const EncryptedConfigFormatException(
        'Missing or invalid kdf_params object.',
      );
    }
    final kdfParams = Map<String, dynamic>.from(rawKdfParams);
    final memoryKib = kdfParams['memory_kib'];
    final iterations = kdfParams['iterations'];
    final parallelism = kdfParams['parallelism'];
    if (memoryKib is! int || iterations is! int || parallelism is! int) {
      throw const EncryptedConfigFormatException(
        'Argon2id parameters must be integers.',
      );
    }
    _validateKdfParams(
      memoryKib: memoryKib,
      iterations: iterations,
      parallelism: parallelism,
    );

    final saltB64 = map['salt'];
    final nonceB64 = map['nonce'];
    final ciphertextB64 = map['ciphertext'];
    final macB64 = map['mac'];
    if (saltB64 is! String ||
        nonceB64 is! String ||
        ciphertextB64 is! String ||
        macB64 is! String) {
      throw const EncryptedConfigFormatException(
        'Encrypted bundle binary fields must be base64 strings.',
      );
    }
    if (saltB64.isEmpty ||
        saltB64.length > _maxSmallFieldBase64Length ||
        nonceB64.isEmpty ||
        nonceB64.length > _maxSmallFieldBase64Length ||
        macB64.isEmpty ||
        macB64.length > _maxSmallFieldBase64Length) {
      throw const EncryptedConfigFormatException(
        'Invalid salt, nonce, or mac field size.',
      );
    }
    if (ciphertextB64.isEmpty ||
        ciphertextB64.length > maxCiphertextBase64Length) {
      throw const EncryptedConfigFormatException(
        'Invalid ciphertext field size.',
      );
    }

    final Uint8List salt;
    final Uint8List nonce;
    final Uint8List ciphertext;
    final Uint8List mac;
    try {
      salt = base64Decode(saltB64);
      nonce = base64Decode(nonceB64);
      ciphertext = base64Decode(ciphertextB64);
      mac = base64Decode(macB64);
    } on FormatException {
      throw const EncryptedConfigFormatException(
        'Invalid base64 encoding in encrypted bundle.',
      );
    }

    if (salt.length != saltLength) {
      throw const EncryptedConfigFormatException(
        'Salt must be exactly 16 bytes.',
      );
    }
    if (nonce.length != nonceLength) {
      throw const EncryptedConfigFormatException(
        'Nonce must be exactly 12 bytes.',
      );
    }
    if (mac.length != macLength) {
      throw const EncryptedConfigFormatException(
        'MAC must be exactly 16 bytes.',
      );
    }
    if (ciphertext.isEmpty) {
      throw const EncryptedConfigFormatException(
        'Ciphertext must not be empty.',
      );
    }

    return ParsedEncryptedEnvelope(
      memoryKib: memoryKib,
      iterations: iterations,
      parallelism: parallelism,
      salt: salt,
      nonce: nonce,
      ciphertext: ciphertext,
      mac: mac,
    );
  }

  static Uint8List _randomBytes(int length) {
    final rng = Random.secure();
    final bytes = Uint8List(length);
    for (var i = 0; i < length; i++) {
      bytes[i] = rng.nextInt(256);
    }
    return bytes;
  }

  /// Encrypts [bundle] into a self-describing `.enc.json` string inside a
  /// background Isolate so Argon2id derivation never blocks the UI thread.
  static Future<String> encryptBundleMap(
    Map<String, dynamic> bundle,
    String passphrase, {
    Argon2idParams kdfParams = Argon2idParams.defaultParams,
  }) async {
    final memoryKib = kdfParams.memoryKib;
    final iterations = kdfParams.iterations;
    final parallelism = kdfParams.parallelism;
    final passError = validateExportPassphrase(passphrase);
    if (passError != null) {
      throw FormatException(passError);
    }
    if (bundle.containsKey('protected_secrets') ||
        isEncryptedEnvelope(bundle)) {
      throw const EncryptedConfigFormatException(
        'Cannot encrypt a DPAPI-protected or already encrypted payload.',
      );
    }
    _validateKdfParams(
      memoryKib: memoryKib,
      iterations: iterations,
      parallelism: parallelism,
    );

    final plaintext = utf8.encode(jsonEncode(bundle));
    final salt = _randomBytes(saltLength);
    final nonce = _randomBytes(nonceLength);

    final _EncryptWorkerOutput encrypted;
    try {
      encrypted = await _runEncryptInIsolate((
        plaintext: plaintext,
        passphrase: passphrase,
        memoryKib: memoryKib,
        iterations: iterations,
        parallelism: parallelism,
        salt: salt,
        nonce: nonce,
      ));
    } finally {
      plaintext.fillRange(0, plaintext.length, 0);
    }

    final envelope = <String, dynamic>{
      'format': envelopeFormat,
      'version': envelopeVersion,
      'kdf': kdfName,
      'kdf_params': {
        'memory_kib': memoryKib,
        'iterations': iterations,
        'parallelism': parallelism,
      },
      'cipher': cipherName,
      'salt': base64Encode(salt),
      'nonce': base64Encode(nonce),
      'ciphertext': base64Encode(encrypted.ciphertext),
      'mac': base64Encode(encrypted.mac),
    };
    return const JsonEncoder.withIndent('  ').convert(envelope);
  }

  /// Decrypts a previously validated [ParsedEncryptedEnvelope] inside a
  /// background Isolate and validates the inner JSON object structure.
  static Future<Map<String, dynamic>> decryptEnvelope(
    ParsedEncryptedEnvelope envelope,
    String passphrase,
  ) async {
    if (passphrase.isEmpty) {
      throw const EncryptedConfigAuthException(
        'Passphrase must not be empty.',
      );
    }

    final plaintextBytes = await _runDecryptInIsolate((
      passphrase: passphrase,
      memoryKib: envelope.memoryKib,
      iterations: envelope.iterations,
      parallelism: envelope.parallelism,
      salt: envelope.salt,
      nonce: envelope.nonce,
      ciphertext: envelope.ciphertext,
      mac: envelope.mac,
    ));

    final Object? decoded;
    try {
      final jsonText = utf8.decode(plaintextBytes);
      decoded = jsonDecode(jsonText);
    } on FormatException {
      throw const EncryptedConfigFormatException(
        'Decrypted payload is not valid UTF-8 JSON.',
      );
    } finally {
      plaintextBytes.fillRange(0, plaintextBytes.length, 0);
    }

    if (decoded is! Map || !decoded.keys.every((k) => k is String)) {
      throw const EncryptedConfigFormatException(
        'Decrypted configuration payload must be a JSON object.',
      );
    }
    final innerMap = Map<String, dynamic>.from(decoded);
    if (isEncryptedEnvelope(innerMap)) {
      throw const EncryptedConfigFormatException(
        'Nested encrypted configuration bundles are not allowed.',
      );
    }
    if (innerMap.containsKey('protected_secrets')) {
      throw const EncryptedConfigFormatException(
        'Encrypted bundle must not contain local protected_secrets.',
      );
    }
    return innerMap;
  }

  /// Validates and decrypts a parsed outer JSON/YAML map.
  static Future<Map<String, dynamic>> decryptBundleMap(
    Map<dynamic, dynamic> rawMap,
    String passphrase,
  ) {
    final envelope = parseAndValidateEnvelope(rawMap);
    return decryptEnvelope(envelope, passphrase);
  }

  /// Parses, validates, and decrypts an `.enc.json` document string.
  static Future<Map<String, dynamic>> decryptBundleJson(
    String jsonText,
    String passphrase,
  ) {
    final Object? decoded;
    try {
      decoded = jsonDecode(jsonText);
    } on FormatException {
      throw const EncryptedConfigFormatException(
        'Invalid encrypted bundle JSON.',
      );
    }
    if (decoded is! Map) {
      throw const EncryptedConfigFormatException(
        'Encrypted bundle root must be a JSON object.',
      );
    }
    return decryptBundleMap(decoded, passphrase);
  }

  static Future<_EncryptWorkerOutput> _runEncryptInIsolate(
    _EncryptWorkerInput input,
  ) => Isolate.run(() => _encryptWorker(input));

  static Future<Uint8List> _runDecryptInIsolate(
    _DecryptWorkerInput input,
  ) => Isolate.run(() => _decryptWorker(input));
}

Future<Uint8List> _deriveArgon2idKeyBytes({
  required Uint8List passwordBytes,
  required Uint8List salt,
  required int memoryKib,
  required int iterations,
  required int parallelism,
}) async {
  // RFC 9106 block count: m' = 4 * p * floor(m / 4p), 1024 bytes (256 u32) per block.
  final blockCount = 4 * parallelism * (memoryKib ~/ (4 * parallelism));
  final scratchBlocks = Uint32List(256 * blockCount);
  final state = DartArgon2State(
    mode: DartArgon2Mode.argon2id,
    memory: memoryKib,
    iterations: iterations,
    parallelism: parallelism,
    hashLength: ConfigCryptoService.keyLength,
    // Already running inside a dedicated Isolate.run worker: disable nested
    // sub-isolates to avoid cryptography's raw-pointer sub-isolate allocation,
    // hardcoded 10s slice timeout, and non-4p-aligned memory buffer over-views.
    maxIsolates: 0,
    blocksPerProcessingChunk: -1,
    buffer: scratchBlocks.buffer,
  );
  try {
    final derived = await state.deriveKeyBytes(
      password: passwordBytes,
      nonce: salt,
    );
    return derived is Uint8List ? derived : Uint8List.fromList(derived);
  } finally {
    scratchBlocks.fillRange(0, scratchBlocks.length, 0);
    state.tryReleaseMemory();
  }
}

Future<_EncryptWorkerOutput> _encryptWorker(_EncryptWorkerInput input) async {
  final passwordBytes = utf8.encode(input.passphrase);
  Uint8List? rawKeyBytes;
  SecretKeyData? derivedKeyData;
  try {
    rawKeyBytes = await _deriveArgon2idKeyBytes(
      passwordBytes: passwordBytes,
      salt: input.salt,
      memoryKib: input.memoryKib,
      iterations: input.iterations,
      parallelism: input.parallelism,
    );
    derivedKeyData = SecretKeyData(
      rawKeyBytes,
      overwriteWhenDestroyed: true,
    );
    final aad = utf8.encode(
      ConfigCryptoService.buildAadString(
        memoryKib: input.memoryKib,
        iterations: input.iterations,
        parallelism: input.parallelism,
      ),
    );
    final cipher = AesGcm.with256bits();
    final box = await cipher.encrypt(
      input.plaintext,
      secretKey: derivedKeyData,
      nonce: input.nonce,
      aad: aad,
    );
    return (
      ciphertext: Uint8List.fromList(box.cipherText),
      mac: Uint8List.fromList(box.mac.bytes),
    );
  } finally {
    input.plaintext.fillRange(0, input.plaintext.length, 0);
    passwordBytes.fillRange(0, passwordBytes.length, 0);
    derivedKeyData?.destroy();
    rawKeyBytes?.fillRange(0, rawKeyBytes.length, 0);
  }
}

Future<Uint8List> _decryptWorker(_DecryptWorkerInput input) async {
  final passwordBytes = utf8.encode(input.passphrase);
  Uint8List? rawKeyBytes;
  SecretKeyData? derivedKeyData;
  try {
    rawKeyBytes = await _deriveArgon2idKeyBytes(
      passwordBytes: passwordBytes,
      salt: input.salt,
      memoryKib: input.memoryKib,
      iterations: input.iterations,
      parallelism: input.parallelism,
    );
    derivedKeyData = SecretKeyData(
      rawKeyBytes,
      overwriteWhenDestroyed: true,
    );
    final aad = utf8.encode(
      ConfigCryptoService.buildAadString(
        memoryKib: input.memoryKib,
        iterations: input.iterations,
        parallelism: input.parallelism,
      ),
    );
    final cipher = AesGcm.with256bits();
    final box = SecretBox(
      input.ciphertext,
      nonce: input.nonce,
      mac: Mac(input.mac),
    );
    final clear = await cipher.decrypt(
      box,
      secretKey: derivedKeyData,
      aad: aad,
    );
    final result = Uint8List.fromList(clear);
    if (clear is Uint8List) {
      clear.fillRange(0, clear.length, 0);
    }
    return result;
  } on SecretBoxAuthenticationError {
    throw const EncryptedConfigAuthException(
      'Incorrect passphrase or corrupted encrypted bundle.',
    );
  } finally {
    passwordBytes.fillRange(0, passwordBytes.length, 0);
    derivedKeyData?.destroy();
    rawKeyBytes?.fillRange(0, rawKeyBytes.length, 0);
  }
}
