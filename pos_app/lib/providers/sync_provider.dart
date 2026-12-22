import 'package:flutter/foundation.dart';
import '../services/services.dart';

class SyncProvider extends ChangeNotifier {
  final _syncService = SyncService();

  bool _isSyncing = false;
  bool _hasConnection = false;
  int _pendingSales = 0;
  SyncResult? _lastResult;
  String? _error;
  bool _sessionExpired = false;

  bool get isSyncing => _isSyncing;
  bool get hasConnection => _hasConnection;
  int get pendingSales => _pendingSales;
  SyncResult? get lastResult => _lastResult;
  String? get error => _error;

  /// True when the last server call answered 401. Local sales are untouched;
  /// the UI must offer to log in again.
  bool get sessionExpired => _sessionExpired;

  Future<void> checkStatus() async {
    try {
      final status = await _syncService.getSyncStatus();
      _hasConnection = status['hasConnection'] ?? false;
      _pendingSales = status['pendingSales'] ?? 0;
      _isSyncing = status['isSyncing'] ?? false;
      _error = null;
    } catch (e) {
      _error = e.toString();
    }
    notifyListeners();
  }

  Future<void> checkConnection() async {
    _hasConnection = await _syncService.canConnectToServer();
    notifyListeners();
  }

  /// Reloads and returns the number of unsynced sales (pending + error).
  Future<int> refreshPendingCount() async {
    await _reloadPendingCount();
    notifyListeners();
    return _pendingSales;
  }

  Future<SyncResult?> syncSales() => _run(_syncService.syncSales);

  Future<SyncResult?> fullSync() => _run(_syncService.fullSync);

  Future<int> syncProducts() async {
    _isSyncing = true;
    _error = null;
    notifyListeners();

    try {
      final count = await _syncService.syncProducts();
      _sessionExpired = false;
      return count;
    } catch (e) {
      _handleError(e);
      return 0;
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  Future<SyncResult?> _run(Future<SyncResult> Function() action) async {
    if (_isSyncing) return null;

    _isSyncing = true;
    _error = null;
    notifyListeners();

    try {
      _lastResult = await action();
      _sessionExpired = false;
      return _lastResult;
    } catch (e) {
      _handleError(e);
      return null;
    } finally {
      await _reloadPendingCount();
      _isSyncing = false;
      notifyListeners();
    }
  }

  void _handleError(Object e) {
    _sessionExpired = e is SessionExpiredException;
    _error = ApiService.isUnreachable(e) ? 'Sin conexión con el servidor' : e.toString();
  }

  /// Called after a successful re-login.
  void clearSessionExpired() {
    _sessionExpired = false;
    _error = null;
    notifyListeners();
  }

  /// Reads the real number of unsynced sales (pending + error) from SQLite.
  Future<void> _reloadPendingCount() async {
    try {
      _pendingSales = await _syncService.getPendingSalesCount();
    } catch (_) {
      // Keep the previous count if the local DB cannot be read.
    }
  }

  Future<void> clearSyncedSales() async {
    await _syncService.clearSyncedSales();
    await checkStatus();
  }
}
