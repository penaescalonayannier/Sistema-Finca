import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../models/models.dart';
import 'auth_service.dart';

/// The server rejected the session token (HTTP 401). Local data is untouched;
/// the user has to log in again.
class SessionExpiredException implements Exception {
  @override
  String toString() => 'Sesión vencida, vuelva a iniciar sesión';
}

class ApiService implements AuthApi {
  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;
  ApiService._internal() {
    _initDio();
  }

  /// Fallback only: the server URL is configured on the login screen and
  /// persisted by AuthService (secure storage), which calls [configure] at startup.
  static const String defaultBaseUrl = 'http://192.168.1.50:9908/api';

  /// Upper bound for the login request and for connecting to the server.
  static const Duration loginTimeout = Duration(seconds: 7);

  late Dio _dio;
  String? _token;
  String? _fincaId;
  String _baseUrl = defaultBaseUrl;

  @override
  void configure({required String baseUrl}) {
    _baseUrl = baseUrl;
    _initDio();
  }

  void _initDio() {
    _dio = Dio(BaseOptions(
      baseUrl: _baseUrl,
      // Short connect timeout: the POS is often offline and must fail fast
      // (offline login, almacen setup). Reading a response may take longer.
      connectTimeout: loginTimeout,
      receiveTimeout: const Duration(seconds: 30),
      headers: {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
    ));

    // Add interceptor for logging and auth
    _dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        if (_token != null) {
          options.headers['Authorization'] = 'Bearer $_token';
        }
        if (_fincaId != null) {
          options.headers['X-Finca-Id'] = _fincaId;
        }
        if (kDebugMode) {
          debugPrint('REQUEST: ${options.method} ${options.path}');
        }
        return handler.next(options);
      },
      onResponse: (response, handler) {
        if (kDebugMode) {
          debugPrint('RESPONSE: ${response.statusCode} ${response.requestOptions.path}');
        }
        return handler.next(response);
      },
      onError: (error, handler) {
        if (kDebugMode) {
          debugPrint('ERROR: ${error.message} ${error.requestOptions.path}');
        }
        return handler.next(error);
      },
    ));
  }

  String get baseUrl => _baseUrl;

  /// Replaces the HTTP transport (tests only). Reset by [configure].
  @visibleForTesting
  set httpClientAdapter(HttpClientAdapter adapter) => _dio.httpClientAdapter = adapter;

  @override
  void setToken(String? token) {
    _token = token;
  }

  @override
  void setFincaId(String? fincaId) {
    _fincaId = fincaId;
  }

  @override
  void clearAuth() {
    _token = null;
    _fincaId = null;
  }

  // ============ AUTH ============

  @override
  Future<User> login(String username, String password) async {
    final response = await _dio.post(
      '/auth/login',
      data: {
        'username': username,
        'password': password,
      },
      // Fail fast so the offline fallback does not keep the user waiting.
      options: Options(sendTimeout: loginTimeout, receiveTimeout: loginTimeout),
    );

    final user = User.fromJson(response.data);
    setToken(user.token);
    setFincaId(user.fincaId);
    return user;
  }

  @override
  Future<bool> validateToken() async {
    if (_token == null) return false;
    try {
      await _dio.get('/auth/validate');
      return true;
    } catch (e) {
      return false;
    }
  }

  // ============ PRODUCTS ============

  /// Returns true when [error] is an HTTP 401 from the server.
  static bool isUnauthorized(Object error) {
    return error is DioException && error.response?.statusCode == 401;
  }

  /// Returns true when the server could not be reached at all (no network,
  /// refused connection, DNS failure or timeout). HTTP error responses are
  /// not "unreachable": the server answered.
  static bool isUnreachable(Object error) {
    if (error is! DioException) return false;
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.connectionError:
        return true;
      case DioExceptionType.unknown:
        return error.response == null;
      default:
        return false;
    }
  }

  /// True when the request may have reached the server but its response was
  /// lost (send/receive timeout): the operation may or may not be applied.
  static bool isResponseLost(Object error) {
    return error is DioException &&
        (error.type == DioExceptionType.sendTimeout ||
            error.type == DioExceptionType.receiveTimeout);
  }

  /// Business message of a backend error response
  /// ({"error": {"errorMessage", "errors": [{"field", "message"}]}}), if any.
  static String? serverMessage(Object error) {
    if (error is! DioException) return null;
    final data = error.response?.data;
    if (data is! Map) return null;
    final apiError = data['error'];
    if (apiError is Map) {
      final fields = apiError['errors'];
      if (fields is List) {
        final messages = fields
            .whereType<Map>()
            .map((f) => f['message'])
            .whereType<String>()
            .where((m) => m.trim().isNotEmpty)
            .toList();
        if (messages.isNotEmpty) return messages.join('. ');
      }
      final message = apiError['errorMessage'];
      if (message is String && message.trim().isNotEmpty) return message;
    }
    final message = data['message'];
    return message is String && message.trim().isNotEmpty ? message : null;
  }

  /// Field of the first backend error, e.g. 'code'.
  static String? serverErrorField(Object error) {
    if (error is! DioException) return null;
    final data = error.response?.data;
    if (data is! Map || data['error'] is! Map) return null;
    final fields = (data['error'] as Map)['errors'];
    if (fields is List && fields.isNotEmpty && fields.first is Map) {
      return (fields.first as Map)['field'] as String?;
    }
    return null;
  }

  // ============ INVENTORY (online only) ============

  /// Movement description of a POS stock entry. The ENTRADA_AJUSTE movement
  /// has no cost column, so the optional unit cost is kept in the text.
  static String stockEntryDescription({String? observation, double? unitCost}) {
    final buffer = StringBuffer('Entrada de inventario desde POS');
    final note = observation?.trim();
    if (note != null && note.isNotEmpty) buffer.write(': $note');
    if (unitCost != null) buffer.write(' · Costo unitario: ${unitCost.toStringAsFixed(2)}');
    return buffer.toString();
  }

  /// Raises the stock of an almacen product and records one ENTRADA_AJUSTE
  /// movement (the almacen and finca stock both increase). Returns the new
  /// almacen stock. Backend: POST /api/almacen/{almacenId}/entrada.
  Future<double?> registerStockEntry({
    required String almacenId,
    required String almacenFincaProductoId,
    required double quantity,
    double? unitCost,
    String? observation,
  }) async {
    final response = await _dio.post('/almacen/$almacenId/entrada', data: {
      'almacenFincaProductoId': almacenFincaProductoId,
      'cantidad': quantity,
      'tipo': 'ENTRADA_AJUSTE',
      'descripcion': stockEntryDescription(observation: observation, unitCost: unitCost),
      if (unitCost != null) 'costoUnitario': unitCost,
    });
    final data = response.data;
    return data is Map && data['stockNuevo'] is num ? (data['stockNuevo'] as num).toDouble() : null;
  }

  /// Creates the product. Backend: POST /api/producto -> {id}.
  Future<String> createProduct(NewProduct product) async {
    final response = await _dio.post('/producto', data: product.toJson());
    return _id(response);
  }

  /// Assigns a product to a finca with stock 0, as the web does.
  /// Backend: POST /api/finca-producto/asignar -> {id} (FincaProducto).
  Future<String> assignProductToFinca({required String fincaId, required String productoId}) async {
    final response = await _dio.post('/finca-producto/asignar', data: {
      'fincaId': fincaId,
      'productoId': productoId,
      'stock': 0,
      'stockMinimo': 0,
    });
    return _id(response);
  }

  /// Makes a finca product available in the almacen with stock 0.
  /// Backend: POST /api/almacen/{almacenId}/asignar-producto -> {id} (AlmacenFincaProducto).
  Future<String> assignProductToAlmacen({required String almacenId, required String fincaProductoId}) async {
    final response = await _dio.post('/almacen/$almacenId/asignar-producto', data: {
      'fincaProductoId': fincaProductoId,
      'stockInicial': 0,
    });
    return _id(response);
  }

  static String _id(Response<dynamic> response) {
    final data = response.data;
    final id = data is Map ? data['id'] : null;
    if (id is! String || id.isEmpty) {
      throw StateError('Respuesta del servidor sin identificador.');
    }
    return id;
  }

  // ============ ALMACENES ============

  /// Active almacenes of a finca. Backend: GET /api/almacen/por-finca/{fincaId}.
  Future<List<Almacen>> fetchAlmacenes(String fincaId) async {
    final response = await _dio.get(
      '/almacen/por-finca/$fincaId',
      queryParameters: {'page': 0, 'pageSize': 200},
    );
    final List<dynamic> items = response.data['data'] ?? [];
    return items
        .map((json) => Almacen.fromJson(json as Map<String, dynamic>))
        .toList();
  }

  /// The only product catalog source: the active products of the device's
  /// almacen with their almacen stock. Every entry carries fincaProductoId and
  /// its own id (the almacenFincaProductoId), both required by the backend to
  /// create a salida.
  /// Backend: GET /api/almacen/{almacenId}/stock -> List<AlmacenFincaProductoResponse>.
  Future<List<Product>> fetchProductsFromAlmacen(String almacenId) async {
    final response = await _dio.get('/almacen/$almacenId/stock');
    final List<dynamic> items = response.data as List<dynamic>? ?? [];
    return items
        .map((json) => Product.fromAlmacenJson(json as Map<String, dynamic>))
        .toList();
  }

  // ============ WORKERS ============

  Future<List<Trabajador>> fetchTrabajadores() async {
    final filter = <Map<String, dynamic>>[];
    if (_fincaId != null) {
      filter.add({
        'key': 'finca.id',
        'operator': 'EQUALS',
        'value': _fincaId,
      });
    }

    final response = await _dio.post('/trabajadores/search', data: {
      'filter': filter,
      'query': '',
      'pageSize': 500,
      'page': 0,
      'sortBy': 'nombre',
      'sortType': 'ASC',
    });

    final List<dynamic> items = response.data['data'] ?? [];
    return items.map((json) => Trabajador.fromJson(json)).toList();
  }

  // ============ SALES ============

  /// Batch sync sales using the POS sync endpoint.
  ///
  /// Throws on transport/HTTP failure: callers must leave every sale untouched
  /// (still pending) in that case. The backend is idempotent per sale id, so a
  /// retry never duplicates salidas.
  Future<Map<String, dynamic>> syncSales(List<Sale> sales) async {
    if (sales.isEmpty) {
      return {
        'synced': 0,
        'failed': 0,
        'results': <Map<String, dynamic>>[],
      };
    }

    final posSales = sales.map(_saleToPosSyncFormat).toList();
    final response = await _dio.post('/pos/sync', data: {'sales': posSales});

    return {
      'synced': response.data['synced'] as int? ?? 0,
      'failed': response.data['failed'] as int? ?? 0,
      'results': response.data['results'] as List<dynamic>? ?? [],
    };
  }

  /// Convert a Sale to POS sync request format
  Map<String, dynamic> _saleToPosSyncFormat(Sale sale) {
    return {
      'id': sale.id,
      'destino': sale.destino.apiValue,
      'fincaProductoId': sale.fincaProductoId ?? sale.items.first.fincaProductoId,
      'almacenFincaProductoId': sale.almacenFincaProductoId,
      'observaciones': sale.observaciones ?? 'POS Offline - ${sale.id.substring(0, 8)}',
      'createdAt': sale.createdAt.toIso8601String(),
      'items': sale.items.map((item) => {
        'productId': item.productId,
        'fincaProductoId': item.fincaProductoId ?? item.productId,
        'almacenFincaProductoId': item.almacenFincaProductoId,
        'productCode': item.productCode,
        'productName': item.productName,
        'unidadMedida': item.unidadMedida,
        'quantity': item.quantity,
        'price': item.price,
        'trabajadorId': item.trabajadorId,
        'pagado': item.pagado,
      }).toList(),
      // Optional: older backends ignore it; sales without payment omit it.
      if (sale.cobro != null) 'cobro': sale.cobro!.toApiJson(),
    };
  }

  // ============ CONNECTIVITY ============

  /// Reachability check only: true when the server answers at all (any status
  /// below 500, including 401). It does NOT validate the session token; use
  /// [validateToken] for that.
  Future<bool> isServerReachable() async {
    try {
      final response = await _dio.get('/auth/validate',
          options: Options(
            receiveTimeout: loginTimeout,
            validateStatus: (status) => status != null && status < 500,
          ));
      return response.statusCode != null;
    } catch (e) {
      return false;
    }
  }
}
