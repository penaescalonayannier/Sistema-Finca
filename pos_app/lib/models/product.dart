import 'sale.dart';

/// Product model - mirrors backend ProductoDto
class Product {
  final String id;
  final String code;
  final String name;
  final double price;
  final double priceTrabajador;
  final double priceComedor;
  final String? unidadMedida;
  final String? tipoProducto;
  final double stock;
  final String? fincaProductoId;
  final String? almacenFincaProductoId;

  /// Optional unit cost price (read-only from the server); null when undefined.
  final double? precioCosto;

  Product({
    required this.id,
    required this.code,
    required this.name,
    required this.price,
    this.priceTrabajador = 0,
    this.priceComedor = 0,
    this.unidadMedida,
    this.tipoProducto,
    this.stock = 0,
    this.fincaProductoId,
    this.almacenFincaProductoId,
    this.precioCosto,
  });

  factory Product.fromJson(Map<String, dynamic> json) {
    return Product(
      id: json['id'] ?? json['productoId'] ?? '',
      code: json['code'] ?? json['productoCode'] ?? '',
      name: json['name'] ?? json['productoName'] ?? '',
      price: (json['price'] ?? json['productoPrice'] ?? 0).toDouble(),
      priceTrabajador: (json['priceTrabajador'] ?? 0).toDouble(),
      priceComedor: (json['priceComedor'] ?? 0).toDouble(),
      unidadMedida: json['unidadMedida'],
      tipoProducto: json['tipoProducto'],
      stock: (json['stock'] ?? 0).toDouble(),
      fincaProductoId: json['fincaProductoId'] ?? json['id'],
      almacenFincaProductoId: json['almacenFincaProductoId'],
      precioCosto: _optionalDouble(json['precioCosto'] ?? json['productoPrecioCosto']),
    );
  }

  /// Maps a backend AlmacenFincaProductoResponse. The almacen row id is used as
  /// the local product id (unique per almacen) and as almacenFincaProductoId.
  /// Price tiers are not part of that response; the backend applies the price.
  factory Product.fromAlmacenJson(Map<String, dynamic> json) {
    return Product(
      id: json['id'] ?? '',
      code: json['productoCode'] ?? '',
      name: json['productoName'] ?? '',
      price: (json['productoPrice'] ?? 0).toDouble(),
      unidadMedida: json['unidadMedida'],
      stock: (json['stock'] ?? 0).toDouble(),
      fincaProductoId: json['fincaProductoId'],
      almacenFincaProductoId: json['id'],
      precioCosto: _optionalDouble(json['productoPrecioCosto']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'code': code,
      'name': name,
      'price': price,
      'priceTrabajador': priceTrabajador,
      'priceComedor': priceComedor,
      'unidadMedida': unidadMedida,
      'tipoProducto': tipoProducto,
      'stock': stock,
      'fincaProductoId': fincaProductoId,
      'almacenFincaProductoId': almacenFincaProductoId,
      'precioCosto': precioCosto,
    };
  }

  /// Get price based on destination
  double getPriceForDestino(DestinoSalida destino) {
    switch (destino) {
      case DestinoSalida.trabajadores:
        return priceTrabajador > 0 ? priceTrabajador : price;
      case DestinoSalida.comedor:
        return priceComedor > 0 ? priceComedor : price;
      default:
        return price;
    }
  }

  Map<String, dynamic> toDbMap() {
    return {
      'id': id,
      'code': code,
      'name': name,
      'price': price,
      'price_trabajador': priceTrabajador,
      'price_comedor': priceComedor,
      'unidad_medida': unidadMedida,
      'tipo_producto': tipoProducto,
      'stock': stock,
      'finca_producto_id': fincaProductoId,
      'almacen_finca_producto_id': almacenFincaProductoId,
      'precio_costo': precioCosto,
    };
  }

  factory Product.fromDbMap(Map<String, dynamic> map) {
    return Product(
      id: map['id'],
      code: map['code'],
      name: map['name'],
      price: map['price'],
      priceTrabajador: map['price_trabajador'] ?? 0,
      priceComedor: map['price_comedor'] ?? 0,
      unidadMedida: map['unidad_medida'],
      tipoProducto: map['tipo_producto'],
      stock: map['stock'] ?? 0,
      fincaProductoId: map['finca_producto_id'],
      almacenFincaProductoId: map['almacen_finca_producto_id'],
      precioCosto: _optionalDouble(map['precio_costo']),
    );
  }
}

/// Null stays null: a missing cost is never treated as 0.
double? _optionalDouble(Object? value) => value is num ? value.toDouble() : null;
