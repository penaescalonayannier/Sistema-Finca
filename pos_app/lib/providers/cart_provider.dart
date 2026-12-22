import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../models/models.dart';
import '../config/destinos_config.dart' as config;
import '../database/database_service.dart';

class CartItem {
  /// Unique per cart line (the same product can appear once per worker).
  final String id;
  final Product product;
  double quantity;
  double price;
  String? trabajadorId;
  bool pagado;

  CartItem({
    String? id,
    required this.product,
    this.quantity = 1,
    required this.price,
    this.trabajadorId,
    this.pagado = false,
  }) : id = id ?? const Uuid().v4();

  double get total => quantity * price;

  CartItem copyWith({
    Product? product,
    double? quantity,
    double? price,
    String? trabajadorId,
    bool? pagado,
  }) {
    return CartItem(
      id: id,
      product: product ?? this.product,
      quantity: quantity ?? this.quantity,
      price: price ?? this.price,
      trabajadorId: trabajadorId ?? this.trabajadorId,
      pagado: pagado ?? this.pagado,
    );
  }
}

class CartProvider extends ChangeNotifier {
  final _db = DatabaseService();

  /// Destinos that may be selected; see config/destinos_config.dart.
  final Set<DestinoSalida> enabledDestinos;

  /// Whether selling is allowed now; the app requires today's caja open.
  final bool Function() canSell;

  static bool _always() => true;

  /// [initialDestino] (e.g. a persisted one) falls back to the default
  /// destino when it is not enabled.
  CartProvider({
    this.enabledDestinos = config.enabledDestinos,
    DestinoSalida? initialDestino,
    this.canSell = _always,
  }) : _destino = config.resolveDestino(initialDestino, enabled: enabledDestinos);

  final List<CartItem> _items = [];
  DestinoSalida _destino;
  String? _observaciones;

  List<CartItem> get items => List.unmodifiable(_items);
  DestinoSalida get destino => _destino;
  String? get observaciones => _observaciones;

  int get itemCount => _items.length;
  double get totalQuantity =>
      _items.fold(0, (sum, item) => sum + item.quantity);
  double get total => _items.fold(0, (sum, item) => sum + item.total);

  bool get isEmpty => _items.isEmpty;
  bool get isNotEmpty => _items.isNotEmpty;

  bool isDestinoEnabled(DestinoSalida destino) => enabledDestinos.contains(destino);

  /// Changes the destino and reprices the cart. A destino that is not enabled
  /// is ignored and false is returned.
  bool setDestino(DestinoSalida destino) {
    if (!isDestinoEnabled(destino)) return false;
    _destino = destino;
    // Update prices based on destino
    for (final item in _items) {
      item.price = item.product.getPriceForDestino(destino);
    }
    notifyListeners();
    return true;
  }

  void setObservaciones(String? obs) {
    _observaciones = obs;
    notifyListeners();
  }

  static const double _epsilon = 1e-9;

  /// Quantity of [productId] already in the cart, optionally ignoring the
  /// line at [excludeIndex] (the one being edited).
  double quantityInCart(String productId, {int? excludeIndex}) {
    double total = 0;
    for (var i = 0; i < _items.length; i++) {
      if (i == excludeIndex) continue;
      if (_items[i].product.id == productId) total += _items[i].quantity;
    }
    return total;
  }

  /// Stock still available for [product] once the cart is taken into account.
  double availableFor(Product product, {int? excludeIndex}) {
    final available = product.stock - quantityInCart(product.id, excludeIndex: excludeIndex);
    return available < 0 ? 0 : available;
  }

  bool _fits(Product product, double quantity, {int? excludeIndex}) {
    return quantity <= availableFor(product, excludeIndex: excludeIndex) + _epsilon;
  }

  /// Adds [quantity] of [product]. Returns false (cart unchanged) when it
  /// exceeds the available stock or selling is not allowed ([canSell]).
  bool addProduct(Product product, {double quantity = 1}) {
    if (!canSell() || quantity <= 0 || !_fits(product, quantity)) return false;

    final existingIndex = _items.indexWhere(
      (i) => i.product.id == product.id && i.trabajadorId == null,
    );

    if (existingIndex >= 0) {
      _items[existingIndex].quantity += quantity;
    } else {
      _items.add(CartItem(
        product: product,
        quantity: quantity,
        price: product.getPriceForDestino(_destino),
      ));
    }
    notifyListeners();
    return true;
  }

  /// Like [addProduct], merging with the line of the same product and worker.
  bool addProductWithWorker(Product product, {double quantity = 1, String? trabajadorId}) {
    if (trabajadorId == null) {
      return addProduct(product, quantity: quantity);
    }
    if (!canSell() || quantity <= 0 || !_fits(product, quantity)) return false;

    final existingIndex = _items.indexWhere(
      (i) => i.product.id == product.id && i.trabajadorId == trabajadorId,
    );

    if (existingIndex >= 0) {
      _items[existingIndex].quantity += quantity;
    } else {
      _items.add(CartItem(
        product: product,
        quantity: quantity,
        price: product.getPriceForDestino(_destino),
        trabajadorId: trabajadorId,
      ));
    }
    notifyListeners();
    return true;
  }

  /// Sets the quantity of a line; 0 or less removes it. Returns false (cart
  /// unchanged) when the new quantity exceeds the available stock.
  bool updateQuantity(int index, double quantity) {
    if (index < 0 || index >= _items.length) return false;
    if (quantity <= 0) {
      _items.removeAt(index);
      notifyListeners();
      return true;
    }
    if (!_fits(_items[index].product, quantity, excludeIndex: index)) return false;
    _items[index].quantity = quantity;
    notifyListeners();
    return true;
  }

  void updateItemTrabajador(int index, String? trabajadorId) {
    if (index >= 0 && index < _items.length) {
      _items[index].trabajadorId = trabajadorId;
      notifyListeners();
    }
  }

  void updateItemPagado(int index, bool pagado) {
    if (index >= 0 && index < _items.length) {
      _items[index].pagado = pagado;
      notifyListeners();
    }
  }

  void removeItem(int index) {
    if (index >= 0 && index < _items.length) {
      _items.removeAt(index);
      notifyListeners();
    }
  }

  void clear() {
    _items.clear();
    _observaciones = null;
    notifyListeners();
  }

  /// Creates the sales for the current cart and saves them to the database.
  ///
  /// The backend Salida header (fincaProductoId/almacenFincaProductoId) drives
  /// stock deduction and pricing for every item, so the cart is split into one
  /// sale per (fincaProductoId, almacenFincaProductoId) group.
  /// Saves the cart as sales (one per product group). [cobro] is the payment
  /// of the whole cart; every resulting sale references it. Only Población
  /// sales are paid at checkout.
  Future<List<Sale>> checkout({Cobro? cobro}) async {
    if (_items.isEmpty) {
      throw Exception('Cart is empty');
    }
    if (cobro != null && _destino != DestinoSalida.poblacion) {
      throw ArgumentError('Only Población sales are paid at checkout');
    }

    final groups = <String, List<CartItem>>{};
    for (final item in _items) {
      final key = '${item.product.fincaProductoId ?? item.product.id}|'
          '${item.product.almacenFincaProductoId ?? ''}';
      groups.putIfAbsent(key, () => []).add(item);
    }

    final createdAt = DateTime.now();
    final sales = groups.values.map((groupItems) {
      final saleId = const Uuid().v4();
      final saleItems = groupItems.map((item) {
        return SaleItem(
          saleId: saleId,
          productId: item.product.id,
          fincaProductoId: item.product.fincaProductoId,
          almacenFincaProductoId: item.product.almacenFincaProductoId,
          productCode: item.product.code,
          productName: item.product.name,
          unidadMedida: item.product.unidadMedida,
          quantity: item.quantity,
          price: item.price,
          trabajadorId: item.trabajadorId,
          pagado: item.pagado,
          cost: item.product.precioCosto,
        );
      }).toList();

      return Sale(
        id: saleId,
        destino: _destino,
        fincaProductoId: saleItems.first.fincaProductoId,
        almacenFincaProductoId: saleItems.first.almacenFincaProductoId,
        observaciones: _observaciones,
        createdAt: createdAt,
        items: saleItems,
        cobroId: cobro?.id,
      );
    }).toList();

    // Save sales and decrement local stock atomically
    await _db.insertSales(sales, cobro: cobro);

    clear();

    return sales;
  }
}
