import 'package:flutter/foundation.dart';
import '../database/database_service.dart';
import '../models/models.dart';
import '../services/services.dart';

enum AuthStatus { unknown, authenticated, unauthenticated }

class AuthProvider extends ChangeNotifier {
  final _authService = AuthService();

  AuthStatus _status = AuthStatus.unknown;
  User? _user;
  String? _error;
  bool _isLoading = false;
  bool _lastLoginOffline = false;

  AuthStatus get status => _status;
  User? get user => _user;
  String? get error => _error;
  bool get isLoading => _isLoading;

  /// True when the last successful login used the offline credential cache.
  bool get lastLoginOffline => _lastLoginOffline;
  bool get isAuthenticated => _status == AuthStatus.authenticated;
  String? get almacenId => _authService.almacenId;
  String? get almacenNombre => _authService.almacenNombre;
  String? get almacenFincaId => _authService.almacenFincaId;
  bool get needsAlmacen => _authService.needsAlmacen;

  /// Route to open after a successful login or session restore.
  String get homeRoute => needsAlmacen ? '/almacen' : '/home';

  Future<List<Almacen>> fetchAlmacenes() async {
    final fincaId = _user?.fincaId;
    if (fincaId == null) {
      throw Exception('Su usuario no tiene finca asignada');
    }
    return ApiService().fetchAlmacenes(fincaId);
  }

  /// Binds the device to [almacen]. The local catalog (products and workers)
  /// belongs to the previous almacen, so it is cleared.
  /// Refused while the caja is open, because its inventory belongs to the
  /// current almacen.
  Future<void> setAlmacen(Almacen almacen) async {
    final db = DatabaseService();
    final hasInventory = almacenId != null || (await db.getProducts()).isNotEmpty;
    if (hasInventory && await db.getOpenCashSession() != null) {
      throw const CashSessionException('Cierre la caja antes de cambiar el almacén.');
    }
    await _authService.saveAlmacen(almacen, fincaId: _user?.fincaId);
    await DatabaseService().clearCatalog();
    notifyListeners();
  }

  Future<void> init() async {
    _isLoading = true;
    notifyListeners();

    try {
      await _authService.init();
      _user = _authService.currentUser;
      _status = _user != null
          ? AuthStatus.authenticated
          : AuthStatus.unauthenticated;
    } catch (e) {
      _status = AuthStatus.unauthenticated;
      _error = e.toString();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> login(String username, String password) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final result = await _authService.login(username, password);
      _user = result.user;
      _lastLoginOffline = result.offline;
      _status = AuthStatus.authenticated;
      return true;
    } catch (e) {
      _error = _parseError(e);
      _status = AuthStatus.unauthenticated;
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> logout() async {
    await _authService.logout();
    _user = null;
    _status = AuthStatus.unauthenticated;
    notifyListeners();
  }

  Future<void> setServerUrl(String url) async {
    await _authService.saveBaseUrl(url);
  }

  Future<String?> getServerUrl() async {
    return await _authService.getBaseUrl();
  }

  String _parseError(Object e) {
    if (e is LoginException) return e.message;
    if (ApiService.isUnreachable(e)) return 'No se pudo conectar al servidor';
    return 'Error de autenticación: $e';
  }
}
