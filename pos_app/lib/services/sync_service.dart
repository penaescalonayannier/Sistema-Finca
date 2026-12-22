import 'package:connectivity_plus/connectivity_plus.dart';
import '../database/database_service.dart';
import '../models/models.dart';
import 'api_service.dart';
import 'auth_service.dart';

class SyncResult {
  final int totalSales;
  final int syncedSales;
  final int failedSales;
  final int productsUpdated;
  final Map<String, String> errors;
  final DateTime syncDate;

  SyncResult({
    required this.totalSales,
    required this.syncedSales,
    required this.failedSales,
    required this.productsUpdated,
    required this.errors,
    required this.syncDate,
  });

  bool get hasErrors => failedSales > 0;
  bool get isComplete => failedSales == 0 && totalSales > 0;
}

class SyncService {
  static final SyncService _instance = SyncService._internal();
  factory SyncService() => _instance;
  SyncService._internal();

  final _db = DatabaseService();
  final _api = ApiService();

  bool _isSyncing = false;
  bool get isSyncing => _isSyncing;

  Future<bool> hasInternetConnection() async {
    final result = await Connectivity().checkConnectivity();
    return result != ConnectivityResult.none;
  }

  Future<bool> canConnectToServer() async {
    if (!await hasInternetConnection()) return false;
    return await _api.isServerReachable();
  }

  /// Downloads the catalog of the device's almacen (products and workers) and
  /// replaces the local one atomically (unsynced sales are re-applied to the
  /// stock). Throws [SessionExpiredException] on HTTP 401.
  Future<int> syncProducts() async {
    final almacenId = AuthService().almacenId;
    if (almacenId == null) {
      throw Exception('Seleccione el almacén del dispositivo');
    }
    return syncProductsForAlmacen(almacenId);
  }

  /// Same as [syncProducts] for an explicit almacen.
  Future<int> syncProductsForAlmacen(String almacenId) async {
    final products = await _guardSession(() => _api.fetchProductsFromAlmacen(almacenId));
    final trabajadores = await _guardSession(_api.fetchTrabajadores);

    await _db.replaceCatalog(products, trabajadores);
    return products.length;
  }

  /// Maps HTTP 401 to [SessionExpiredException]; other errors pass through.
  Future<T> _guardSession<T>(Future<T> Function() call) async {
    try {
      return await call();
    } catch (e) {
      if (ApiService.isUnauthorized(e)) throw SessionExpiredException();
      rethrow;
    }
  }

  /// Uploads pending sales to the server using batch sync
  Future<SyncResult> syncSales() async {
    return _runExclusive(() async {
      final upload = await _uploadPendingSales();
      return upload.toResult(productsUpdated: 0);
    });
  }

  /// Full sync: upload sales first, then download products.
  /// A failed upload aborts the sync and propagates the error.
  Future<SyncResult> fullSync() async {
    return _runExclusive(() async {
      final upload = await _uploadPendingSales();

      int productsUpdated = 0;
      try {
        productsUpdated = await syncProducts();
      } on SessionExpiredException {
        rethrow;
      } catch (e) {
        // Products sync failure is not critical
        upload.errors['products'] = e.toString();
      }

      return upload.toResult(productsUpdated: productsUpdated);
    });
  }

  Future<SyncResult> _runExclusive(Future<SyncResult> Function() action) async {
    if (_isSyncing) {
      throw Exception('Sync already in progress');
    }
    _isSyncing = true;
    try {
      return await action();
    } finally {
      _isSyncing = false;
    }
  }

  /// Sends pending/error sales in one batch and updates each sale only from
  /// its explicit per-sale result. If the request itself fails, the error is
  /// propagated and every sale stays as it was (retried on the next sync).
  Future<_UploadOutcome> _uploadPendingSales() async {
    await _db.repairLegacySales();
    final pendingSales = await _db.getPendingSales();
    final outcome = _UploadOutcome(total: pendingSales.length);
    if (pendingSales.isEmpty) return outcome;

    final response = await _guardSession(() => _api.syncSales(pendingSales));
    final results = response['results'] as List<dynamic>? ?? [];

    for (final syncResult in results) {
      final posId = syncResult['posId'] as String?;
      final status = syncResult['status'] as String?;
      if (posId == null) continue;

      if (status == 'synced') {
        await _db.updateSaleStatus(posId, SyncStatus.synced);
        outcome.synced++;
      } else if (status == 'failed') {
        final error = syncResult['error'] as String? ?? 'Error desconocido';
        await _db.updateSaleStatus(posId, SyncStatus.error, error: error);
        outcome.errors[posId] = error;
        outcome.failed++;
      }
    }

    await _db.logSync(
      totalSales: outcome.total,
      syncedSales: outcome.synced,
      failedSales: outcome.failed,
      status: outcome.failed == 0 && outcome.synced == outcome.total
          ? 'success'
          : 'partial',
    );
    return outcome;
  }

  /// Number of sales not yet on the server (pending + error).
  Future<int> getPendingSalesCount() => _db.getPendingSalesCount();

  /// Clear synced sales to free up space
  Future<void> clearSyncedSales() async {
    await _db.clearSyncedSales();
  }

  /// Get sync status
  Future<Map<String, dynamic>> getSyncStatus() async {
    final pending = await _db.getPendingSalesCount();
    final stats = await _db.getTodayStats();
    final hasConnection = await canConnectToServer();

    return {
      'pendingSales': pending,
      'todaySales': stats['salesCount'],
      'todayTotal': stats['totalAmount'],
      'hasConnection': hasConnection,
      'isSyncing': _isSyncing,
    };
  }
}

class _UploadOutcome {
  final int total;
  int synced = 0;
  int failed = 0;
  final Map<String, String> errors = {};

  _UploadOutcome({required this.total});

  SyncResult toResult({required int productsUpdated}) {
    return SyncResult(
      totalSales: total,
      syncedSales: synced,
      failedSales: failed,
      productsUpdated: productsUpdated,
      errors: errors,
      syncDate: DateTime.now(),
    );
  }
}
