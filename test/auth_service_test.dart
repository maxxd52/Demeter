import 'package:demeter_app/services/auth_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AuthService (ISO 27400)', () {
    test('rejects invalid password with generic Spanish error', () async {
      final store = InMemorySecureStore();
      final auth = AuthService(store: store);

      final ok = await auth.login('admin', 'wrong-pass');

      expect(ok, isFalse);
      expect(auth.isAuthenticated, isFalse);
      expect(
        auth.lastError,
        'Credenciales inválidas. Verifica tu usuario y contraseña.',
      );
      expect(await store.read('demeter_session_token'), isNull);
    });

    test('valid login stores encrypted session token without plaintext password',
        () async {
      final store = InMemorySecureStore();
      final auth = AuthService(store: store);

      final ok = await auth.login('admin', '12345');

      expect(ok, isTrue);
      expect(auth.isAuthenticated, isTrue);
      expect(auth.currentUser?.email, 'admin');
      expect(auth.lastError, isNull);

      final token = await store.read('demeter_session_token');
      expect(token, isNotNull);
      expect(token, isNot(contains('12345')));
      expect(store.values.values.any((v) => v.contains('12345')), isFalse);
    });

    test('restoreSession restores authenticated state and logout clears it',
        () async {
      final store = InMemorySecureStore();
      final auth1 = AuthService(store: store);
      await auth1.login('admin', '12345');

      final auth2 = AuthService(store: store);
      await auth2.restoreSession();
      expect(auth2.isAuthenticated, isTrue);
      expect(auth2.currentUser?.email, 'admin');

      await auth2.logout();
      expect(auth2.isAuthenticated, isFalse);
      expect(auth2.currentUser, isNull);
      expect(await store.read('demeter_session_token'), isNull);
    });
  });
}
