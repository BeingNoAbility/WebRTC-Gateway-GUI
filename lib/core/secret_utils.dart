import 'dart:math';

/// Generates a URL-safe alphanumeric secret using [Random.secure].
/// Suitable for cluster secrets (`-signal-secret`) and bearer tokens.
String generateSecureSecret([int length = 24]) {
  const chars =
      'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789';
  final rand = Random.secure();
  return List<String>.generate(
    length,
    (_) => chars[rand.nextInt(chars.length)],
  ).join();
}

/// Generates a strong visitor password (`-access-secret`) with alphanumeric
/// characters and safe punctuation (no leading/trailing whitespace or quotes).
String generateVisitorPassword([int length = 16]) {
  const chars =
      'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#%*';
  final rand = Random.secure();
  return List<String>.generate(
    length,
    (_) => chars[rand.nextInt(chars.length)],
  ).join();
}
