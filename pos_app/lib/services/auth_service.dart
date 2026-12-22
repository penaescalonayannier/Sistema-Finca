import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../models/models.dart';
import 'api_service.dart';
import 'password_verifier.dart';

/// Minimal key-value storage used by [AuthService] (secure storage in the app).
abstract class KeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String? value);
  Future<void> delete(String key);
}

class SecureKeyValueStore implements KeyValueStore {
  final FlutterSecureStorage _storage;

  const SecureKeyValueStore([this._storage = const FlutterSecureStorage()]);

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String? value) => _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Server calls needed by [AuthService]; implemented by [ApiService].
abstract class AuthApi {
  Future<User> login(String username, String password);
  void setToken(String? token);
  void setFincaId(String? fincaId);
  void clearAuth();
  void configure({required String baseUrl});
  Future<bool> validateToken();
}

/// Login rejected with a message ready to show to the user.
class LoginException implements Exception {
  final String message;

  const LoginException(this.message);

  static const invalidCredentials = LoginException('Usuario o contraseña incorrectos');
  static const unknownOfflineUser = LoginException(
    'Sin conexión con el servidor. Este usuario nunca inició sesión en este dispositivo.',
  );

  @override
  String toString() => message;
}

class LoginResult {
  final User user;

  /// True when the server was unreachable and the cached credentials were used.
  final bool offline;

  const LoginResult(this.user, {required this.offline});
}

class AuthService {
  static final AuthService _instance = AuthService._(
    api: ApiService(),
    storage: const SecureKeyValueStore(),
    verifier: const PasswordVerifier(),
    hashInBackground: true,
  );
  factory AuthService() => _instance;

  /// Instance with injected dependencies; hashing runs inline.
  @visibleForTesting
  factory AuthService.forTesting({
    required AuthApi api,
    required KeyValueStore storage,
    PasswordVerifier verifier = const PasswordVerifier(iterations: 1000),
  }) =>
      AuthService._(api: api, storage: storage, verifier: verifier, hashInBackground: false);

  AuthService._({
    required AuthApi api,
    required KeyValueStore storage,
    required PasswordVerifier verifier,
    required bool hashInBackground,
  })  : _api = api,
        _storage = storage,
        _verifier = verifier,
        _hashInBackground = hashInBackground;

  final AuthApi _api;
  final KeyValueStore _storage;
  final PasswordVerifier _verifier;
  final bool _hashInBackground;

  static const _keyUser = 'user_data';
  static const _keyToken = 'auth_token';
  static const _keyBaseUrl = 'base_url';
  // The almacen is bound to the device, so it survives logout and restarts.
  static const _keyAlmacenId = 'almacen_id';
  static const _keyAlmacenNombre = 'almacen_nombre';
  static const _keyAlmacenFincaId = 'almacen_finca_id';
  // Offline login cache, one entry per normalized username. Survives logout.
  static const _keyOfflinePrefix = 'offline_login.';

  User? _currentUser;
  String? _almacenId;
  String? _almacenNombre;
  String? _almacenFincaId;

  String? get almacenId => _almacenId;
  String? get almacenNombre => _almacenNombre;

  /// Finca of the device's almacen (saved with it); new products are assigned to it.
  String? get almacenFincaId => _almacenFincaId ?? _currentUser?.fincaId;

  /// True when the device has no almacen, or it belongs to another finca
  /// than the logged-in user's one.
  bool get needsAlmacen =>
      _almacenId == null ||
      (_currentUser?.fincaId != null && _almacenFincaId != _currentUser!.fincaId);

  User? get currentUser => _currentUser;
  bool get isLoggedIn => _currentUser != null;
  String? get token => _currentUser?.token;
  String? get fincaId => _currentUser?.fincaId;

  Future<void> init() async {
    // Load saved base URL
    final savedUrl = await _storage.read(_keyBaseUrl);
    if (savedUrl != null) {
      _api.configure(baseUrl: savedUrl);
    }

    _almacenId = await _storage.read(_keyAlmacenId);
    _almacenNombre = await _storage.read(_keyAlmacenNombre);
    _almacenFincaId = await _storage.read(_keyAlmacenFincaId);

    // Try to restore session
    await _restoreSession();
  }

  Future<void> _restoreSession() async {
    try {
      final userData = await _storage.read(_keyUser);
      if (userData != null) {
        _setSession(User.fromJson(jsonDecode(userData)));
        // The token is not validated here: the app works offline. An expired
        // token surfaces as HTTP 401 on the next sync.
      }
    } catch (e) {
      // If restore fails, clear everything
      await logout();
    }
  }

  /// Server first. Wrong credentials (401) are rejected without looking at
  /// the cache; only an unreachable server falls back to the offline cache.
  Future<LoginResult> login(String username, String password) async {
    final User user;
    try {
      user = await _api.login(username.trim(), password);
    } catch (e) {
      if (ApiService.isUnauthorized(e)) throw LoginException.invalidCredentials;
      if (ApiService.isUnreachable(e)) return _offlineLogin(username, password);
      rethrow;
    }

    await _startSession(user);
    await _cacheCredentials(username, password, user);
    return LoginResult(user, offline: false);
  }

  Future<LoginResult> _offlineLogin(String username, String password) async {
    final raw = await _storage.read(_offlineKey(username));
    if (raw == null) throw LoginException.unknownOfflineUser;

    final Map<String, dynamic> entry;
    try {
      entry = jsonDecode(raw) as Map<String, dynamic>;
    } on FormatException {
      throw LoginException.unknownOfflineUser;
    }

    final encoded = entry['verifier'] as String? ?? '';
    final matches = _hashInBackground
        ? await compute(_verifyTask, (_verifier.iterations, password, encoded))
        : _verifier.verify(password, encoded);
    if (!matches) throw LoginException.invalidCredentials;

    final user = User.fromJson(entry['user'] as Map<String, dynamic>);
    await _startSession(user);
    return LoginResult(user, offline: true);
  }

  Future<void> _cacheCredentials(String username, String password, User user) async {
    final encoded = _hashInBackground
        ? await compute(_createTask, (_verifier.iterations, password))
        : _verifier.create(password);
    await _storage.write(
      _offlineKey(username),
      jsonEncode({'verifier': encoded, 'user': user.toJson()}),
    );
  }

  static String _offlineKey(String username) =>
      '$_keyOfflinePrefix${username.trim().toLowerCase()}';

  Future<void> _startSession(User user) async {
    _setSession(user);
    await _storage.write(_keyUser, jsonEncode(user.toJson()));
    await _storage.write(_keyToken, user.token);
  }

  void _setSession(User user) {
    _currentUser = user;
    _api.setToken(user.token);
    _api.setFincaId(user.fincaId);
  }

  /// Ends the active session. The offline login cache and the device almacen
  /// are kept.
  Future<void> logout() async {
    _currentUser = null;
    _api.clearAuth();
    await _storage.delete(_keyUser);
    await _storage.delete(_keyToken);
  }

  Future<void> saveAlmacen(Almacen almacen, {required String? fincaId}) async {
    await _storage.write(_keyAlmacenId, almacen.id);
    await _storage.write(_keyAlmacenNombre, almacen.nombre);
    await _storage.write(_keyAlmacenFincaId, fincaId);
    _almacenId = almacen.id;
    _almacenNombre = almacen.nombre;
    _almacenFincaId = fincaId;
  }

  Future<void> saveBaseUrl(String url) async {
    await _storage.write(_keyBaseUrl, url);
    _api.configure(baseUrl: url);
  }

  Future<String?> getBaseUrl() async {
    return await _storage.read(_keyBaseUrl);
  }

  Future<bool> validateSession() async {
    if (_currentUser == null) return false;
    try {
      return await _api.validateToken();
    } catch (e) {
      return false;
    }
  }
}

// PBKDF2 is deliberately slow: the app runs it in a background isolate via
// compute(), which needs top-level functions with sendable arguments.
String _createTask((int, String) args) =>
    PasswordVerifier(iterations: args.$1).create(args.$2);

bool _verifyTask((int, String, String) args) =>
    PasswordVerifier(iterations: args.$1).verify(args.$2, args.$3);
