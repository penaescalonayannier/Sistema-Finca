import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_offline/services/password_verifier.dart';

void main() {
  // Low iteration count keeps the tests fast; production uses the default.
  const verifier = PasswordVerifier(iterations: 1000);

  test('verifies the right password and rejects a wrong one', () {
    final encoded = verifier.create('secreto123');

    expect(verifier.verify('secreto123', encoded), isTrue);
    expect(verifier.verify('secreto124', encoded), isFalse);
    expect(verifier.verify('', encoded), isFalse);
  });

  test('never stores the plain password', () {
    final encoded = verifier.create('secreto123');

    expect(encoded.contains('secreto123'), isFalse);
    expect(encoded.startsWith('pbkdf2-sha256\$1000\$'), isTrue);
  });

  test('a different random salt produces a different hash', () {
    final a = verifier.create('secreto123');
    final b = verifier.create('secreto123');

    expect(a, isNot(b));
    expect(a.split('\$')[2], isNot(b.split('\$')[2]));
    expect(a.split('\$')[3], isNot(b.split('\$')[3]));
    expect(verifier.verify('secreto123', a), isTrue);
    expect(verifier.verify('secreto123', b), isTrue);
  });

  test('uses the iteration count stored in the verifier', () {
    final encoded = const PasswordVerifier(iterations: 1500).create('clave');

    expect(verifier.verify('clave', encoded), isTrue);
  });

  test('rejects malformed verifiers instead of throwing', () {
    expect(verifier.verify('x', 'garbage'), isFalse);
    expect(verifier.verify('x', 'pbkdf2-sha256\$abc\$AAAA\$AAAA'), isFalse);
    expect(verifier.verify('x', 'md5\$1000\$AAAA\$AAAA'), isFalse);
  });

  test('matches the RFC 7914 PBKDF2-HMAC-SHA256 test vector', () {
    final derived = PasswordVerifier.pbkdf2(
      utf8.encode('passwd'),
      Uint8List.fromList(utf8.encode('salt')),
      1,
      64,
    );
    expect(
      derived.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
      '55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc'
      '49ca9cccf179b645991664b39d77ef317c71b845b1e30bd509112041d3a19783',
    );
  });

  test('constant-time comparison', () {
    expect(PasswordVerifier.constantTimeEquals([1, 2, 3], [1, 2, 3]), isTrue);
    expect(PasswordVerifier.constantTimeEquals([1, 2, 3], [1, 2, 4]), isFalse);
    expect(PasswordVerifier.constantTimeEquals([1, 2, 3], [1, 2]), isFalse);
  });
}
