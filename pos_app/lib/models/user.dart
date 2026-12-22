/// User model - mirrors backend LoginResponse
class User {
  final String token;
  final String type;
  final String usuarioId;
  final String username;
  final String rol;
  final String? trabajadorId;
  final String? trabajadorNombre;
  final String? fincaId;
  final String? fincaName;
  final int expiresIn;

  User({
    required this.token,
    this.type = 'Bearer',
    required this.usuarioId,
    required this.username,
    required this.rol,
    this.trabajadorId,
    this.trabajadorNombre,
    this.fincaId,
    this.fincaName,
    this.expiresIn = 86400000,
  });

  factory User.fromJson(Map<String, dynamic> json) {
    return User(
      token: json['token'],
      type: json['type'] ?? 'Bearer',
      usuarioId: json['usuarioId'],
      username: json['username'],
      rol: json['rol'],
      trabajadorId: json['trabajadorId'],
      trabajadorNombre: json['trabajadorNombre'],
      fincaId: json['fincaId'],
      fincaName: json['fincaName'],
      expiresIn: json['expiresIn'] ?? 86400000,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'token': token,
      'type': type,
      'usuarioId': usuarioId,
      'username': username,
      'rol': rol,
      'trabajadorId': trabajadorId,
      'trabajadorNombre': trabajadorNombre,
      'fincaId': fincaId,
      'fincaName': fincaName,
      'expiresIn': expiresIn,
    };
  }

  bool get isAdmin => rol == 'ADMIN';
  bool get isResponsable => rol == 'RESPONSABLE' || isAdmin;

  String get authHeader => '$type $token';
}
