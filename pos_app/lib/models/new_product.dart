/// A product to create on the server (POST /api/producto). Mirrors
/// CreateProductoRequest; tipoProducto is omitted (the backend defaults it).
class NewProduct {
  final String code;
  final String name;
  final String unidadMedida;
  final double price;
  final double priceTrabajador;
  final double priceComedor;

  /// Optional cost price; never sent when null.
  final double? precioCosto;

  const NewProduct({
    required this.code,
    required this.name,
    required this.unidadMedida,
    required this.price,
    required this.priceTrabajador,
    required this.priceComedor,
    this.precioCosto,
  });

  Map<String, dynamic> toJson() {
    return {
      'code': code.trim(),
      'name': name.trim(),
      'unidadMedida': unidadMedida,
      'price': price,
      'priceTrabajador': priceTrabajador,
      'priceComedor': priceComedor,
      // The backend requires a stock; the initial quantity goes through the
      // almacen stock entry instead.
      'stock': 0,
      'active': true,
      if (precioCosto != null) 'precioCosto': precioCosto,
    };
  }
}

/// Units accepted by the backend UnidadMedida enum, as shown by the web form.
const List<(String, String)> unidadesMedida = [
  ('KG', 'Kilogramo'),
  ('G', 'Gramo'),
  ('LB', 'Libra'),
  ('QQ', 'Quintal'),
  ('L', 'Litro'),
  ('ML', 'Mililitro'),
  ('GAL', 'Galón'),
  ('UND', 'Unidad'),
  ('DOC', 'Docena'),
  ('SACO', 'Saco'),
  ('CAJA', 'Caja'),
  ('M', 'Metro'),
  ('CM', 'Centímetro'),
];
