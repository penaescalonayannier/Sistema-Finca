import '../database/database_service.dart';
import '../models/models.dart';
import 'api_service.dart';
import 'sync_service.dart';

/// Online inventory operation rejected, with a message ready to show.
class InventoryException implements Exception {
  final String message;

  /// True when the server could not be reached: nothing was applied and the
  /// same request can be retried as is.
  final bool offline;

  const InventoryException(this.message, {this.offline = false});

  static const offlineMessage = 'Esta operación requiere conexión con el servidor';

  @override
  String toString() => message;
}

class StockEntryResult {
  /// New almacen stock reported by the server.
  final double? newStock;

  /// False when the entry was registered but the local catalog could not be
  /// downloaded afterwards (it is refreshed on the next sync).
  final bool catalogRefreshed;

  const StockEntryResult({required this.newStock, required this.catalogRefreshed});
}

/// Server ids obtained so far while creating a product. Kept by the screen
/// across retries so a failed step is resumed instead of creating the product
/// twice (the backend rejects a duplicated code).
class NewProductProgress {
  String? productoId;
  String? fincaProductoId;
  String? almacenFincaProductoId;
  bool initialStockRegistered = false;

  bool get productCreated => productoId != null;
  bool get isComplete => almacenFincaProductoId != null;
}

class NewProductResult {
  final String almacenFincaProductoId;
  final bool catalogRefreshed;

  const NewProductResult({required this.almacenFincaProductoId, required this.catalogRefreshed});
}

/// Online-only stock entry and product creation for the device's almacen.
/// Reuses the web endpoints; the backend validates everything again.
class InventoryService {
  InventoryService({ApiService? api, SyncService? sync, DatabaseService? db})
      : _api = api ?? ApiService(),
        _sync = sync ?? SyncService(),
        _db = db ?? DatabaseService();

  final ApiService _api;
  final SyncService _sync;
  final DatabaseService _db;

  static final RegExp _codePattern = RegExp(r'^[a-zA-Z0-9]+$');

  Future<StockEntryResult> registerStockEntry({
    required String almacenId,
    required Product product,
    required double quantity,
    double? unitCost,
    String? observation,
  }) async {
    _validateEntry(quantity, unitCost);
    final newStock = await _call(() => _api.registerStockEntry(
          almacenId: almacenId,
          almacenFincaProductoId: product.almacenFincaProductoId ?? product.id,
          quantity: quantity,
          unitCost: unitCost,
          observation: observation,
        ));
    return StockEntryResult(newStock: newStock, catalogRefreshed: await _refreshCatalog(almacenId));
  }

  /// Creates the product and makes it sellable in the almacen, as the web does:
  /// product -> FincaProducto (stock 0) -> AlmacenFincaProducto (stock 0), then
  /// the optional [initialQuantity] through the stock entry. Steps already done
  /// in [progress] are skipped.
  Future<NewProductResult> createProduct({
    required String almacenId,
    required String fincaId,
    required NewProduct draft,
    required NewProductProgress progress,
    double? initialQuantity,
  }) async {
    if (!progress.productCreated) {
      _validateDraft(draft);
      await _rejectDuplicatedName(draft.name);
    }
    if (initialQuantity != null && !progress.initialStockRegistered) {
      _validateEntry(initialQuantity, draft.precioCosto);
    }

    progress.productoId ??= await _call(() => _api.createProduct(draft), code: draft.code.trim());
    progress.fincaProductoId ??= await _call(
        () => _api.assignProductToFinca(fincaId: fincaId, productoId: progress.productoId!));
    progress.almacenFincaProductoId ??= await _call(() =>
        _api.assignProductToAlmacen(almacenId: almacenId, fincaProductoId: progress.fincaProductoId!));

    if (initialQuantity != null && !progress.initialStockRegistered) {
      await _call(() => _api.registerStockEntry(
            almacenId: almacenId,
            almacenFincaProductoId: progress.almacenFincaProductoId!,
            quantity: initialQuantity,
            unitCost: draft.precioCosto,
            observation: 'Stock inicial del producto nuevo',
          ));
      progress.initialStockRegistered = true;
    }

    return NewProductResult(
      almacenFincaProductoId: progress.almacenFincaProductoId!,
      catalogRefreshed: await _refreshCatalog(almacenId),
    );
  }

  void _validateEntry(double quantity, double? unitCost) {
    if (!quantity.isFinite || quantity <= 0) {
      throw const InventoryException('La cantidad debe ser mayor que cero.');
    }
    if (unitCost != null && (!unitCost.isFinite || unitCost < 0)) {
      throw const InventoryException('El costo unitario no puede ser negativo.');
    }
  }

  /// Same rules as CreateProductoCommandHandler (code alphanumeric, the three
  /// sale prices > 0); the name is required by the database. The cost is optional.
  void _validateDraft(NewProduct draft) {
    final code = draft.code.trim();
    if (code.isEmpty) throw const InventoryException('El código es obligatorio.');
    if (!_codePattern.hasMatch(code)) {
      throw const InventoryException('El código solo puede contener letras y números.');
    }
    if (draft.name.trim().isEmpty) throw const InventoryException('El nombre es obligatorio.');
    if (!(draft.price > 0)) throw const InventoryException('El precio de venta debe ser mayor que cero.');
    if (!(draft.priceTrabajador > 0)) {
      throw const InventoryException('El precio trabajador debe ser mayor que cero.');
    }
    if (!(draft.priceComedor > 0)) {
      throw const InventoryException('El precio comedor debe ser mayor que cero.');
    }
    final cost = draft.precioCosto;
    if (cost != null && (!cost.isFinite || cost < 0)) {
      throw const InventoryException('El precio de costo no puede ser negativo.');
    }
  }

  /// The backend does not reject repeated names; the local almacen catalog is
  /// checked to avoid two products with the same name in the device.
  Future<void> _rejectDuplicatedName(String name) async {
    final normalized = name.trim().toLowerCase();
    for (final product in await _db.getProducts()) {
      if (product.name.trim().toLowerCase() == normalized) {
        throw InventoryException('Ya existe un producto con el nombre "${product.name}" en este almacén.');
      }
    }
  }

  /// Maps transport and HTTP errors to user messages. 401 becomes
  /// [SessionExpiredException] (existing re-login flow).
  Future<T> _call<T>(Future<T> Function() request, {String? code}) async {
    try {
      return await request();
    } catch (e) {
      if (ApiService.isUnauthorized(e)) throw SessionExpiredException();
      if (ApiService.isResponseLost(e)) {
        throw const InventoryException(
          'No se recibió respuesta del servidor. Verifique el stock en el catálogo antes de reintentar.',
        );
      }
      if (ApiService.isUnreachable(e)) {
        throw const InventoryException(InventoryException.offlineMessage, offline: true);
      }
      final message = ApiService.serverMessage(e);
      if (message != null) {
        if (code != null && ApiService.serverErrorField(e) == 'code' && message.contains('already exists')) {
          throw InventoryException('Ya existe un producto con el código $code.');
        }
        throw InventoryException(message);
      }
      rethrow;
    }
  }

  Future<bool> _refreshCatalog(String almacenId) async {
    try {
      await _sync.syncProductsForAlmacen(almacenId);
      return true;
    } catch (_) {
      return false;
    }
  }
}
