import 'dart:math';

/// Generates a URL-safe alphanumeric secret using [Random.secure].
String generateSecureSecret([int length = 24]) {
  const chars =
      'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789';
  final rand = Random.secure();
  return List<String>.generate(
    length,
    (_) => chars[rand.nextInt(chars.length)],
  ).join();
}
