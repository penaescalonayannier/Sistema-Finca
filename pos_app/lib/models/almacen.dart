/// Almacen (warehouse) of a finca - mirrors backend AlmacenResponse
class Almacen {
  final String id;
  final String nombre;
  final String? inventario;
  final bool esPrincipal;

  Almacen({
    required this.id,
    required this.nombre,
    this.inventario,
    this.esPrincipal = false,
  });

  factory Almacen.fromJson(Map<String, dynamic> json) {
    return Almacen(
      id: json['id'] ?? '',
      nombre: json['nombre'] ?? '',
      inventario: json['inventario'],
      esPrincipal: json['esPrincipal'] == true,
    );
  }
}
