import '../utils/quantity.dart';
import 'product.dart';

/// Movement of one product while a cash session is open.
class InventoryLine {
  final String productId;
  final String code;
  final String name;
  final String? unidadMedida;

  /// Stock when the caja was opened; 0 for a product added later.
  final double initial;

  /// Quantity sold in this session, for every destino.
  final double sold;

  /// Stock now, or when the caja was closed; 0 if it left the catalog.
  final double current;

  const InventoryLine({
    required this.productId,
    required this.code,
    required this.name,
    this.unidadMedida,
    this.initial = 0,
    this.sold = 0,
    this.current = 0,
  });

  /// Entries and adjustments: whatever the sales do not explain.
  double get adjustment => roundQuantity(current - initial + sold);

  factory InventoryLine.opening(Product product) => InventoryLine(
        productId: product.id,
        code: product.code,
        name: product.name,
        unidadMedida: product.unidadMedida,
        initial: product.stock,
        current: product.stock,
      );

  /// Joins the opening [snapshot], what was [sold] (its lines only carry the
  /// sold quantity) and the current [products]; a product may be in any of
  /// them only.
  static List<InventoryLine> merge({
    required List<InventoryLine> snapshot,
    required List<InventoryLine> sold,
    required List<Product> products,
  }) {
    final byId = <String, InventoryLine>{};
    for (final line in snapshot) {
      byId[line.productId] = line._with(sold: 0, current: 0);
    }
    for (final line in sold) {
      byId[line.productId] = (byId[line.productId] ?? line)._with(sold: line.sold, current: 0);
    }
    for (final product in products) {
      final line = byId[product.id];
      byId[product.id] = line != null
          ? line._with(sold: line.sold, current: product.stock)
          : InventoryLine.opening(product)._with(initial: 0, sold: 0, current: product.stock);
    }
    return sorted(byId.values);
  }

  static List<InventoryLine> sorted(Iterable<InventoryLine> lines) =>
      lines.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  InventoryLine _with({double? initial, required double sold, required double current}) => InventoryLine(
        productId: productId,
        code: code,
        name: name,
        unidadMedida: unidadMedida,
        initial: roundQuantity(initial ?? this.initial),
        sold: roundQuantity(sold),
        current: roundQuantity(current),
      );

  Map<String, Object?> toDbMap(String sessionId) => {
        'session_id': sessionId,
        'product_id': productId,
        'code': code,
        'name': name,
        'unidad_medida': unidadMedida,
        'initial_quantity': initial,
        'sold_quantity': sold,
        'final_quantity': current,
      };

  factory InventoryLine.fromDbMap(Map<String, Object?> map) => InventoryLine(
        productId: map['product_id'] as String,
        code: map['code'] as String,
        name: map['name'] as String,
        unidadMedida: map['unidad_medida'] as String?,
        initial: (map['initial_quantity'] as num).toDouble(),
        sold: (map['sold_quantity'] as num).toDouble(),
        current: (map['final_quantity'] as num).toDouble(),
      );
}
