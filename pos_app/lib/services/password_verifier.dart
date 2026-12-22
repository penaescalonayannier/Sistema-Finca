import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Password verifier for offline login: PBKDF2-HMAC-SHA256 with a random
/// 16-byte salt. Encoded as `pbkdf2-sha256$<iterations>$<salt>$<hash>`
/// (base64). The plain password is never stored.
class PasswordVerifier {
  static const String _scheme = 'pbkdf2-sha256';
  static const int _saltLength = 16;
  static const int _hashLength = 32;

  /// 60,000 iterations: measured at ~0.1 s on a desktop with Dart AOT, which
  /// leaves headroom for low-end phones (roughly 5-8x slower) to stay under
  /// ~1 s. Each verifier stores its own count, so it can be raised later.
  static const int defaultIterations = 60000;

  final int iterations;

  const PasswordVerifier({this.iterations = defaultIterations});

  String create(String password, {Random? random}) {
    final rng = random ?? Random.secure();
    final salt = Uint8List.fromList(List.generate(_saltLength, (_) => rng.nextInt(256)));
    final hash = pbkdf2(utf8.encode(password), salt, iterations, _hashLength);
    return '$_scheme\$$iterations\$${base64Encode(salt)}\$${base64Encode(hash)}';
  }

  /// True when [password] matches [encoded]. Malformed input returns false.
  bool verify(String password, String encoded) {
    final parts = encoded.split('\$');
    if (parts.length != 4 || parts[0] != _scheme) return false;
    final rounds = int.tryParse(parts[1]);
    if (rounds == null || rounds < 1) return false;
    try {
      final salt = base64Decode(parts[2]);
      final expected = base64Decode(parts[3]);
      if (expected.isEmpty) return false;
      final actual = pbkdf2(utf8.encode(password), salt, rounds, expected.length);
      return constantTimeEquals(actual, expected);
    } on FormatException {
      return false;
    }
  }

  /// PBKDF2 (RFC 8018) with HMAC-SHA256.
  static Uint8List pbkdf2(List<int> password, List<int> salt, int iterations, int length) {
    final hmac = Hmac(sha256, password);
    final output = Uint8List(length);
    var offset = 0;
    for (var block = 1; offset < length; block++) {
      final blockIndex = Uint8List(4)..buffer.asByteData().setUint32(0, block);
      var u = hmac.convert([...salt, ...blockIndex]).bytes;
      final t = Uint8List.fromList(u);
      for (var i = 1; i < iterations; i++) {
        u = hmac.convert(u).bytes;
        for (var j = 0; j < t.length; j++) {
          t[j] ^= u[j];
        }
      }
      final take = min(t.length, length - offset);
      output.setRange(offset, offset + take, t);
      offset += take;
    }
    return output;
  }

  /// Compares without exiting early, so timing does not reveal the position
  /// of the first different byte.
  static bool constantTimeEquals(List<int> a, List<int> b) {
    var diff = a.length ^ b.length;
    for (var i = 0; i < a.length && i < b.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
