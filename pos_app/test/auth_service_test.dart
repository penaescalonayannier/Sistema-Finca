import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_offline/models/models.dart';
import 'package:pos_offline/services/auth_service.dart';
import 'package:pos_offline/services/password_verifier.dart';

class MemoryStore implements KeyValueStore {
  final Map<String, String> data = {};

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      data.remove(key);
    } else {
      data[key] = value;
    }
  }

  @override
  Future<void> delete(String key) async => data.remove(key);
}

class FakeApi implements AuthApi {
  /// What the next login does: a User to return, or an error to throw.
  Object? next;
  int loginCalls = 0;
  String? token;
  String? fincaId;

  @override
  Future<User> login(String username, String password) async {
    loginCalls++;
    final result = next;
    if (result is User) return result;
    throw result!;
  }

  @override
  void setToken(String? token) => this.token = token;

  @override
  void setFincaId(String? fincaId) => this.fincaId = fincaId;

  @override
  void clearAuth() {
    token = null;
    fincaId = null;
  }

  @override
  void configure({required String baseUrl}) {}

  @override
  Future<bool> validateToken() async => true;
}

User _user({String username = 'Pedro', String token = 'tok-1'}) => User(
      token: token,
      usuarioId: 'u1',
      username: username,
      rol: 'RESPONSABLE',
      fincaId: 'f1',
      fincaName: 'Finca 1',
    );

DioException _unreachable() => DioException(
      requestOptions: RequestOptions(path: '/auth/login'),
      type: DioExceptionType.connectionError,
    );

DioException _timeout() => DioException(
      requestOptions: RequestOptions(path: '/auth/login'),
      type: DioExceptionType.connectionTimeout,
    );

DioException _status(int code) {
  final options = RequestOptions(path: '/auth/login');
  return DioException(
    requestOptions: options,
    type: DioExceptionType.badResponse,
    response: Response(requestOptions: options, statusCode: code),
  );
}

void main() {
  late MemoryStore store;
  late FakeApi api;
  late AuthService auth;

  setUp(() {
    store = MemoryStore();
    api = FakeApi();
    auth = AuthService.forTesting(
      api: api,
      storage: store,
      verifier: const PasswordVerifier(iterations: 1000),
    );
  });

  Future<void> onlineLogin({String username = 'Pedro', String password = 'clave'}) async {
    api.next = _user(username: username);
    await auth.login(username, password);
  }

  group('online login', () {
    test('logs in and caches a verifier and the profile, never the password', () async {
      api.next = _user();

      final result = await auth.login('Pedro', 'clave');

      expect(result.offline, isFalse);
      expect(result.user.token, 'tok-1');
      expect(auth.currentUser?.username, 'Pedro');
      expect(api.token, 'tok-1');
      final cached = store.data.entries.where((e) => e.key.startsWith('offline_login.'));
      expect(cached, hasLength(1));
      expect(cached.single.value.contains('clave'), isFalse);
      final json = jsonDecode(cached.single.value) as Map<String, dynamic>;
      expect((json['user'] as Map)['token'], 'tok-1');
    });

    test('a later online login refreshes the cached profile and verifier', () async {
      await onlineLogin(password: 'vieja');
      api.next = _user(token: 'tok-2');
      await auth.login('Pedro', 'nueva');
      await auth.logout();

      api.next = _unreachable();
      final result = await auth.login('pedro', 'nueva');

      expect(result.user.token, 'tok-2');
      await expectLater(auth.login('pedro', 'vieja'), throwsA(isA<LoginException>()));
    });

    test('401 rejects and does not fall back to the cache', () async {
      await onlineLogin();
      await auth.logout();
      api.next = _status(401);

      await expectLater(
        auth.login('Pedro', 'clave'),
        throwsA(isA<LoginException>().having((e) => e.message, 'message', 'Usuario o contraseña incorrectos')),
      );
      expect(auth.currentUser, isNull);
    });

    test('a server error (5xx) is not treated as offline', () async {
      await onlineLogin();
      await auth.logout();
      api.next = _status(500);

      await expectLater(auth.login('Pedro', 'clave'), throwsA(isA<DioException>()));
      expect(auth.currentUser, isNull);
    });
  });

  group('server unreachable', () {
    test('cached user with the right password logs in offline (case-insensitive, trimmed)', () async {
      await onlineLogin();
      await auth.logout();
      api.next = _unreachable();

      final result = await auth.login('  PEDRO ', 'clave');

      expect(result.offline, isTrue);
      expect(result.user.username, 'Pedro');
      expect(auth.currentUser?.token, 'tok-1');
      expect(api.token, 'tok-1');
      expect(api.fincaId, 'f1');
    });

    test('a timeout also falls back to the cache', () async {
      await onlineLogin();
      await auth.logout();
      api.next = _timeout();

      expect((await auth.login('Pedro', 'clave')).offline, isTrue);
    });

    test('cached user with a wrong password fails', () async {
      await onlineLogin();
      await auth.logout();
      api.next = _unreachable();

      await expectLater(
        auth.login('Pedro', 'otra'),
        throwsA(isA<LoginException>().having((e) => e.message, 'message', 'Usuario o contraseña incorrectos')),
      );
      expect(auth.currentUser, isNull);
    });

    test('a user that never logged in on this device fails with a clear message', () async {
      await onlineLogin();
      await auth.logout();
      api.next = _unreachable();

      await expectLater(
        auth.login('maria', 'clave'),
        throwsA(isA<LoginException>().having(
          (e) => e.message,
          'message',
          'Sin conexión con el servidor. Este usuario nunca inició sesión en este dispositivo.',
        )),
      );
    });

    test('the offline session is restored after a restart', () async {
      await onlineLogin();
      await auth.logout();
      api.next = _unreachable();
      await auth.login('Pedro', 'clave');

      final restarted = AuthService.forTesting(api: FakeApi(), storage: store);
      await restarted.init();

      expect(restarted.currentUser?.username, 'Pedro');
    });
  });

  test('logout ends the session but keeps the offline cache', () async {
    await onlineLogin();
    final cacheBefore = Map.of(store.data)..removeWhere((k, _) => !k.startsWith('offline_login.'));

    await auth.logout();

    expect(auth.currentUser, isNull);
    expect(api.token, isNull);
    expect(store.data['user_data'], isNull);
    cacheBefore.forEach((key, value) => expect(store.data[key], value));
  });
}
