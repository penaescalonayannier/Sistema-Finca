import 'package:uuid/uuid.dart';

import 'payment.dart';

/// Destination types - mirrors backend DestinoSalida enum
enum DestinoSalida {
  trabajadores,
  comedor,
  ventaEstado,
  poblacion,
  insumo,
  otros;

  String get apiValue {
    switch (this) {
      case DestinoSalida.trabajadores:
        return 'TRABAJADORES';
      case DestinoSalida.comedor:
        return 'COMEDOR';
      case DestinoSalida.ventaEstado:
        return 'VENTA_ESTADO';
      case DestinoSalida.poblacion:
        return 'POBLACION';
      case DestinoSalida.insumo:
        return 'INSUMO';
      case DestinoSalida.otros:
        return 'OTROS';
    }
  }

  String get label {
    switch (this) {
      case DestinoSalida.trabajadores:
        return 'Trabajadores';
      case DestinoSalida.comedor:
        return 'Comedor';
      case DestinoSalida.ventaEstado:
        return 'Venta Estado';
      case DestinoSalida.poblacion:
        return 'Población';
      case DestinoSalida.insumo:
        return 'Insumo';
      case DestinoSalida.otros:
        return 'Otros';
    }
  }

  static DestinoSalida fromString(String value) {
    return DestinoSalida.values.firstWhere(
      (e) => e.apiValue == value || e.name == value.toLowerCase(),
      orElse: () => DestinoSalida.poblacion,
    );
  }
}

/// Sync status for offline sales
enum SyncStatus {
  pending,
  synced,
  error;

  String get dbValue => name;

  static SyncStatus fromString(String value) {
    return SyncStatus.values.firstWhere(
      (e) => e.name == value,
      orElse: () => SyncStatus.pending,
    );
  }
}

/// Sale item - mirrors backend ItemSalidaDto
class SaleItem {
  final String id;
  final String saleId;
  final String productId;
  final String? fincaProductoId;
  final String? almacenFincaProductoId;
  final String productCode;
  final String productName;
  final String? unidadMedida;
  final double quantity;
  final double price;
  final String? trabajadorId;
  final bool pagado;

  /// Unit cost snapshot taken at checkout; null when the product had no cost.
  /// Local only: it is never sent to the server, which takes its own snapshot.
  final double? cost;

  SaleItem({
    String? id,
    required this.saleId,
    required this.productId,
    this.fincaProductoId,
    this.almacenFincaProductoId,
    required this.productCode,
    required this.productName,
    this.unidadMedida,
    required this.quantity,
    required this.price,
    this.trabajadorId,
    this.pagado = false,
    this.cost,
  }) : id = id ?? const Uuid().v4();

  double get total => quantity * price;

  Map<String, dynamic> toApiJson() {
    return {
      'fincaProductoId': fincaProductoId ?? productId,
      'almacenFincaProductoId': almacenFincaProductoId,
      'cantidad': quantity,
      'precio': price,
      'trabajadorId': trabajadorId,
      'pagado': pagado,
    };
  }

  Map<String, dynamic> toDbMap() {
    return {
      'id': id,
      'sale_id': saleId,
      'product_id': productId,
      'finca_producto_id': fincaProductoId,
      'almacen_finca_producto_id': almacenFincaProductoId,
      'product_code': productCode,
      'product_name': productName,
      'unidad_medida': unidadMedida,
      'quantity': quantity,
      'price': price,
      'trabajador_id': trabajadorId,
      'pagado': pagado ? 1 : 0,
      'cost': cost,
    };
  }

  factory SaleItem.fromDbMap(Map<String, dynamic> map) {
    return SaleItem(
      id: map['id'],
      saleId: map['sale_id'],
      productId: map['product_id'],
      fincaProductoId: map['finca_producto_id'],
      almacenFincaProductoId: map['almacen_finca_producto_id'],
      productCode: map['product_code'],
      productName: map['product_name'],
      unidadMedida: map['unidad_medida'],
      quantity: map['quantity'],
      price: map['price'],
      trabajadorId: map['trabajador_id'],
      pagado: map['pagado'] == 1,
      cost: map['cost'] is num ? (map['cost'] as num).toDouble() : null,
    );
  }
}

/// Sale - mirrors backend SalidaDto / CreateSalidaRequest
class Sale {
  final String id;
  final DestinoSalida destino;
  final String? fincaProductoId;
  final String? almacenFincaProductoId;
  final String? observaciones;
  final DateTime createdAt;
  final SyncStatus syncStatus;
  final String? syncError;
  final List<SaleItem> items;

  /// Payment (cobro) of the checkout this sale belongs to; null for sales
  /// without payment (non-Población destinos and sales from older versions).
  final String? cobroId;

  /// The cobro row, when loaded together with the sale.
  final Cobro? cobro;

  Sale({
    String? id,
    required this.destino,
    this.fincaProductoId,
    this.almacenFincaProductoId,
    this.observaciones,
    DateTime? createdAt,
    this.syncStatus = SyncStatus.pending,
    this.syncError,
    this.items = const [],
    this.cobroId,
    this.cobro,
  })  : id = id ?? const Uuid().v4(),
        createdAt = createdAt ?? DateTime.now();

  double get total => items.fold(0, (sum, item) => sum + item.total);

  int get itemCount => items.length;

  double get totalQuantity => items.fold(0, (sum, item) => sum + item.quantity);

  Sale copyWith({
    String? id,
    DestinoSalida? destino,
    String? fincaProductoId,
    String? almacenFincaProductoId,
    String? observaciones,
    DateTime? createdAt,
    SyncStatus? syncStatus,
    String? syncError,
    List<SaleItem>? items,
    String? cobroId,
    Cobro? cobro,
  }) {
    return Sale(
      id: id ?? this.id,
      destino: destino ?? this.destino,
      fincaProductoId: fincaProductoId ?? this.fincaProductoId,
      almacenFincaProductoId:
          almacenFincaProductoId ?? this.almacenFincaProductoId,
      observaciones: observaciones ?? this.observaciones,
      createdAt: createdAt ?? this.createdAt,
      syncStatus: syncStatus ?? this.syncStatus,
      syncError: syncError ?? this.syncError,
      items: items ?? this.items,
      cobroId: cobroId ?? this.cobroId,
      cobro: cobro ?? this.cobro,
    );
  }

  /// Convert to API request format
  Map<String, dynamic> toApiJson() {
    return {
      'destino': destino.apiValue,
      'fincaProductoId': fincaProductoId ?? items.first.fincaProductoId,
      'almacenFincaProductoId': almacenFincaProductoId,
      'observaciones': observaciones ?? 'Venta POS Offline - ${id.substring(0, 8)}',
      'items': items.map((item) => item.toApiJson()).toList(),
    };
  }

  Map<String, dynamic> toDbMap() {
    return {
      'id': id,
      'destino': destino.apiValue,
      'finca_producto_id': fincaProductoId,
      'almacen_finca_producto_id': almacenFincaProductoId,
      'observaciones': observaciones,
      'created_at': createdAt.toIso8601String(),
      'sync_status': syncStatus.dbValue,
      'sync_error': syncError,
      'cobro_id': cobroId,
    };
  }

  factory Sale.fromDbMap(Map<String, dynamic> map, {List<SaleItem>? items, Cobro? cobro}) {
    return Sale(
      id: map['id'],
      destino: DestinoSalida.fromString(map['destino']),
      fincaProductoId: map['finca_producto_id'],
      almacenFincaProductoId: map['almacen_finca_producto_id'],
      observaciones: map['observaciones'],
      createdAt: DateTime.parse(map['created_at']),
      syncStatus: SyncStatus.fromString(map['sync_status']),
      syncError: map['sync_error'],
      items: items ?? [],
      cobroId: map['cobro_id'] as String?,
      cobro: cobro,
    );
  }
}
