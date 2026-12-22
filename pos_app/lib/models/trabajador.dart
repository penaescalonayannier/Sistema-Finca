/// Trabajador model - simplified for POS app
class Trabajador {
  final String id;
  final String nombre;
  final String? ci;
  final String? cargo;
  final String? grupo;

  Trabajador({
    required this.id,
    required this.nombre,
    this.ci,
    this.cargo,
    this.grupo,
  });

  factory Trabajador.fromJson(Map<String, dynamic> json) {
    return Trabajador(
      id: json['id'] ?? '',
      nombre: json['nombre'] ?? json['name'] ?? '',
      ci: json['ci'],
      cargo: json['cargoName'] ?? json['cargo'],
      grupo: json['grupoName'] ?? json['grupo'],
    );
  }

  Map<String, dynamic> toDbMap() {
    return {
      'id': id,
      'nombre': nombre,
      'ci': ci,
      'cargo': cargo,
      'grupo': grupo,
    };
  }

  factory Trabajador.fromDbMap(Map<String, dynamic> map) {
    return Trabajador(
      id: map['id'],
      nombre: map['nombre'] ?? '',
      ci: map['ci'],
      cargo: map['cargo'],
      grupo: map['grupo'],
    );
  }

  @override
  String toString() => nombre;
}
