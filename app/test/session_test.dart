import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:masih_messenger/services/session.dart';

/// Fake unsigned JWT with a chosen `exp` claim (expiry only — the
/// client never verifies the signature, it only reads the claim).
String fakeJwt({required int expSeconds}) {
  String part(Object o) =>
      base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${part({'alg': 'none'})}.${part({'exp': expSeconds})}.sig';
}

void main() {
  group('Session.accessTokenExpiringSoon (issue 6)', () {
    test('token expiring in 1 hour is fine', () {
      final s = Session();
      final exp = DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000;
      s.accessToken = fakeJwt(expSeconds: exp);
      expect(s.accessTokenExpiringSoon(), isFalse);
    });

    test('token expiring in 1 minute counts as expiring (2-min margin)', () {
      final s = Session();
      final exp = DateTime.now().add(const Duration(minutes: 1)).millisecondsSinceEpoch ~/ 1000;
      s.accessToken = fakeJwt(expSeconds: exp);
      expect(s.accessTokenExpiringSoon(), isTrue);
    });

    test('already-expired token counts as expiring', () {
      final s = Session();
      final exp = DateTime.now().subtract(const Duration(minutes: 5)).millisecondsSinceEpoch ~/ 1000;
      s.accessToken = fakeJwt(expSeconds: exp);
      expect(s.accessTokenExpiringSoon(), isTrue);
    });

    test('missing / unparseable token counts as expiring (refresh, do not gamble)', () {
      final s = Session();
      s.accessToken = 'not-a-jwt';
      expect(s.accessTokenExpiringSoon(), isTrue);
      s.accessToken = '';
      expect(s.accessTokenExpiringSoon(), isTrue);
    });
  });
}
