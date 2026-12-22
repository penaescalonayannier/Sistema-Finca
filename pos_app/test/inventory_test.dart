import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_offline/database/database_service.dart';
import 'package:pos_offline/models/models.dart';
import 'package:pos_offline/services/api_service.dart';
import 'package:pos_offline/services/inventory_service.dart';
import 'package:pos_offline/services/permissions.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_http_adapter.dart';
import 'support/caja.dart';

const _almacenId = 'alm-1';
const _fincaId = 'finca-1';

Product _catalogProduct({String id = 'afp-1', double stock = 10}) => Product(
      id: id,
      code: 'ARZ',
      name: 'Arroz',
      price: 10,
      stock: stock,
      fincaProductoId: 'fp-1',
      almacenFincaProductoId: id,
    );

Map<String, dynamic> _stockRow({String id = 'afp-1', double stock = 10, String name = 'Arroz'}) => {
      'id': id,
      'productoCode': 'ARZ',
      'productoName': name,
      'productoPrice': 10,
      'stock': stock,
      'fincaProductoId': 'fp-1',
    };

Map<String, dynamic> _serverError(String field, String message) => {
      'data': null,
      'error': {
        'status': 400,
        'errorMessage': 'Negocio no encontrado.',
        'errors': [
          {'field': field, 'message': message},
        ],
      },
    };

User _user(String rol) => User(token: 't', usuarioId: 'u1', username: 'ana', rol: rol, fincaId: _fincaId);

NewProduct _draft({double? precioCosto}) => NewProduct(
      code: 'FRJ01',
      name: 'Frijol',
      unidadMedida: 'KG',
      price: 12,
      priceTrabajador: 10,
      priceComedor: 9,
      precioCosto: precioCosto,
    );

late FakeHttpAdapter _adapter;

void _serve(FakeReply Function(RecordedRequest request) handler) {
  _adapter = FakeHttpAdapter(handler);
  ApiService().httpClientAdapter = _adapter;
}

List<String> get _calls => _adapter.requests.map((r) => '${r.method} ${r.path}').toList();

void main() {
  sqfliteFfiInit();
  final api = ApiService();
  final db = DatabaseService();
  final service = InventoryService();

  setUp(() async {
    api.configure(baseUrl: 'http://pos.test/api');
    api.setToken('t');
    api.setFincaId(_fincaId);
    await db.openForTesting(databaseFactoryFfi, inMemoryDatabasePath);
  });

  group('role gating (mirrors the web and backend: any authenticated role)', () {
    test('ADMIN, USER and RESPONSABLE can manage inventory', () {
      for (final rol in ['ADMIN', 'USER', 'RESPONSABLE']) {
        expect(PosPermissions.canManageInventory(_user(rol)), isTrue, reason: rol);
      }
    });

    test('no session or an unknown role cannot', () {
      expect(PosPermissions.canManageInventory(null), isFalse);
      expect(PosPermissions.canManageInventory(_user('INVITADO')), isFalse);
      expect(PosPermissions.canManageInventory(_user('')), isFalse);
    });
  });

  group('api payloads', () {
    test('stock entry posts an ENTRADA_AJUSTE for the almacen row', () async {
      _serve((_) => const FakeReply.ok({'almacenFincaProductoId': 'afp-1', 'cantidad': 5, 'stockNuevo': 15}));

      final stock = await api.registerStockEntry(
        almacenId: _almacenId,
        almacenFincaProductoId: 'afp-1',
        quantity: 5,
        unitCost: 6.5,
        observation: 'Compra al proveedor',
      );

      expect(stock, 15);
      final request = _adapter.requests.single;
      expect(request.method, 'POST');
      expect(request.path, '/almacen/alm-1/entrada');
      expect(request.headers['Authorization'], 'Bearer t');
      expect(request.json, {
        'almacenFincaProductoId': 'afp-1',
        'cantidad': 5.0,
        'tipo': 'ENTRADA_AJUSTE',
        'descripcion': 'Entrada de inventario desde POS: Compra al proveedor · Costo unitario: 6.50',
        'costoUnitario': 6.5,
      });
    });

    test('stock entry without cost or observation sends no cost', () async {
      _serve((_) => const FakeReply.ok({'stockNuevo': 3}));

      await api.registerStockEntry(almacenId: _almacenId, almacenFincaProductoId: 'afp-1', quantity: 3);

      expect(_adapter.requests.single.json, {
        'almacenFincaProductoId': 'afp-1',
        'cantidad': 3.0,
        'tipo': 'ENTRADA_AJUSTE',
        'descripcion': 'Entrada de inventario desde POS',
      });
    });

    test('product creation payloads follow the web flow', () async {
      _serve((request) => switch (request.path) {
            '/producto' => const FakeReply.ok({'id': 'prod-1', 'command': 'CREATE_PRODUCTO'}),
            '/finca-producto/asignar' => const FakeReply.ok({'id': 'fp-9'}, status: 201),
            _ => const FakeReply.ok({'id': 'afp-9'}),
          });

      expect(await api.createProduct(_draft(precioCosto: 7.25)), 'prod-1');
      expect(await api.assignProductToFinca(fincaId: _fincaId, productoId: 'prod-1'), 'fp-9');
      expect(await api.assignProductToAlmacen(almacenId: _almacenId, fincaProductoId: 'fp-9'), 'afp-9');

      expect(_calls, [
        'POST /producto',
        'POST /finca-producto/asignar',
        'POST /almacen/alm-1/asignar-producto',
      ]);
      expect(_adapter.requests[0].json, {
        'code': 'FRJ01',
        'name': 'Frijol',
        'unidadMedida': 'KG',
        'price': 12.0,
        'priceTrabajador': 10.0,
        'priceComedor': 9.0,
        'stock': 0,
        'active': true,
        'precioCosto': 7.25,
      });
      expect(_adapter.requests[1].json, {'fincaId': _fincaId, 'productoId': 'prod-1', 'stock': 0, 'stockMinimo': 0});
      expect(_adapter.requests[2].json, {'fincaProductoId': 'fp-9', 'stockInicial': 0});
    });

    test('a product without cost does not send precioCosto', () async {
      _serve((_) => const FakeReply.ok({'id': 'prod-1'}));

      await api.createProduct(_draft());

      expect(_adapter.requests.single.json.containsKey('precioCosto'), isFalse);
    });
  });

  group('stock entry', () {
    test('rejects a quantity that is not greater than zero without calling the server', () async {
      _serve((_) => const FakeReply.ok({}));

      for (final quantity in [0.0, -1.0, double.nan]) {
        await expectLater(
          service.registerStockEntry(almacenId: _almacenId, product: _catalogProduct(), quantity: quantity),
          throwsA(isA<InventoryException>()
              .having((e) => e.message, 'message', 'La cantidad debe ser mayor que cero.')),
        );
      }
      expect(_adapter.requests, isEmpty);
    });

    test('server unreachable: clear offline message', () async {
      _serve((_) => const FakeReply.error(DioExceptionType.connectionError));

      await expectLater(
        service.registerStockEntry(almacenId: _almacenId, product: _catalogProduct(), quantity: 1),
        throwsA(isA<InventoryException>()
            .having((e) => e.message, 'message', 'Esta operación requiere conexión con el servidor')),
      );
    });

    test('connection timeout is also reported as offline', () async {
      _serve((_) => const FakeReply.error(DioExceptionType.connectionTimeout));

      await expectLater(
        service.registerStockEntry(almacenId: _almacenId, product: _catalogProduct(), quantity: 1),
        throwsA(isA<InventoryException>().having((e) => e.offline, 'offline', isTrue)),
      );
    });

    test('a lost response warns to check the stock instead of retrying blindly', () async {
      _serve((_) => const FakeReply.error(DioExceptionType.receiveTimeout));

      await expectLater(
        service.registerStockEntry(almacenId: _almacenId, product: _catalogProduct(), quantity: 1),
        throwsA(isA<InventoryException>()
            .having((e) => e.offline, 'offline', isFalse)
            .having((e) => e.message, 'message', contains('Verifique el stock'))),
      );
    });

    test('HTTP 401 becomes SessionExpiredException', () async {
      _serve((_) => const FakeReply.status(401, {}));

      await expectLater(
        service.registerStockEntry(almacenId: _almacenId, product: _catalogProduct(), quantity: 1),
        throwsA(isA<SessionExpiredException>()),
      );
    });

    test('shows the server business message', () async {
      _serve((_) => FakeReply.status(400,
          _serverError('almacenFincaProductoId', 'El producto no pertenece al almacén indicado en la operación.')));

      await expectLater(
        service.registerStockEntry(almacenId: _almacenId, product: _catalogProduct(), quantity: 1),
        throwsA(isA<InventoryException>().having(
            (e) => e.message, 'message', 'El producto no pertenece al almacén indicado en la operación.')),
      );
    });

    test('refreshes the catalog and keeps subtracting unsynced local sales', () async {
      await db.replaceCatalog([_catalogProduct(stock: 10)], []);
      // Unsynced local sale of 2 (pending) and a synced one of 4 (already in the server stock).
      Sale sale(double qty) {
        final s = Sale(destino: DestinoSalida.poblacion);
        return s.copyWith(items: [
          SaleItem(
            saleId: s.id,
            productId: 'afp-1',
            fincaProductoId: 'fp-1',
            almacenFincaProductoId: 'afp-1',
            productCode: 'ARZ',
            productName: 'Arroz',
            quantity: qty,
            price: 10,
          ),
        ]);
      }

      final pending = sale(2);
      final synced = sale(4);
      await openTestCaja();
      await db.insertSales([pending, synced]);
      await db.updateSaleStatus(synced.id, SyncStatus.synced);

      // Server stock after the entry of 5: 10 - 4 (synced sale) + 5 = 11.
      _serve((request) => switch (request.path) {
            '/almacen/alm-1/entrada' => const FakeReply.ok({'stockNuevo': 11}),
            '/almacen/alm-1/stock' => FakeReply.ok([_stockRow(stock: 11)]),
            '/trabajadores/search' => const FakeReply.ok({'data': []}),
            _ => const FakeReply.status(404, {}),
          });

      final result = await service.registerStockEntry(
          almacenId: _almacenId, product: _catalogProduct(), quantity: 5);

      expect(result.newStock, 11);
      expect(result.catalogRefreshed, isTrue);
      expect(_calls, ['POST /almacen/alm-1/entrada', 'GET /almacen/alm-1/stock', 'POST /trabajadores/search']);
      final local = (await db.getProducts()).single;
      // Only the pending sale is subtracted again.
      expect(local.stock, 9);
      expect(await db.getPendingSalesCount(), 1);
    });

    test('a failed catalog refresh does not turn a registered entry into an error', () async {
      _serve((request) => request.path.endsWith('/entrada')
          ? const FakeReply.ok({'stockNuevo': 6})
          : const FakeReply.error(DioExceptionType.connectionError));

      final result = await service.registerStockEntry(
          almacenId: _almacenId, product: _catalogProduct(), quantity: 1);

      expect(result.newStock, 6);
      expect(result.catalogRefreshed, isFalse);
    });
  });

  group('new product', () {
    FakeReply happyPath(RecordedRequest request) => switch (request.path) {
          '/producto' => const FakeReply.ok({'id': 'prod-1'}),
          '/finca-producto/asignar' => const FakeReply.ok({'id': 'fp-9'}, status: 201),
          '/almacen/alm-1/asignar-producto' => const FakeReply.ok({'id': 'afp-9'}),
          '/almacen/alm-1/entrada' => const FakeReply.ok({'stockNuevo': 4}),
          '/almacen/alm-1/stock' => FakeReply.ok([_stockRow(id: 'afp-9', stock: 4, name: 'Frijol')]),
          '/trabajadores/search' => const FakeReply.ok({'data': []}),
          _ => const FakeReply.status(404, {}),
        };

    test('creates, assigns to finca and almacen, then refreshes the catalog', () async {
      _serve(happyPath);
      final progress = NewProductProgress();

      final result = await service.createProduct(
          almacenId: _almacenId, fincaId: _fincaId, draft: _draft(), progress: progress);

      expect(result.almacenFincaProductoId, 'afp-9');
      expect(result.catalogRefreshed, isTrue);
      expect(_calls, [
        'POST /producto',
        'POST /finca-producto/asignar',
        'POST /almacen/alm-1/asignar-producto',
        'GET /almacen/alm-1/stock',
        'POST /trabajadores/search',
      ]);
      expect((await db.getProducts()).single.name, 'Frijol');
    });

    test('the initial quantity goes through the stock entry path', () async {
      _serve(happyPath);

      await service.createProduct(
          almacenId: _almacenId,
          fincaId: _fincaId,
          draft: _draft(precioCosto: 5),
          progress: NewProductProgress(),
          initialQuantity: 4);

      final entry = _adapter.requests.firstWhere((r) => r.path == '/almacen/alm-1/entrada');
      expect(entry.json['almacenFincaProductoId'], 'afp-9');
      expect(entry.json['cantidad'], 4.0);
      expect(entry.json['tipo'], 'ENTRADA_AJUSTE');
      expect(entry.json['descripcion'], 'Entrada de inventario desde POS: Stock inicial del producto nuevo · Costo unitario: 5.00');
    });

    test('a retry after a failed step continues without creating the product twice', () async {
      var assignFails = true;
      _serve((request) {
        if (request.path == '/finca-producto/asignar' && assignFails) {
          return const FakeReply.error(DioExceptionType.connectionError);
        }
        return happyPath(request);
      });
      final progress = NewProductProgress();

      await expectLater(
        service.createProduct(almacenId: _almacenId, fincaId: _fincaId, draft: _draft(), progress: progress),
        throwsA(isA<InventoryException>().having((e) => e.offline, 'offline', isTrue)),
      );
      expect(progress.productoId, 'prod-1');
      expect(progress.isComplete, isFalse);

      assignFails = false;
      await service.createProduct(almacenId: _almacenId, fincaId: _fincaId, draft: _draft(), progress: progress);

      expect(_calls.where((c) => c == 'POST /producto'), hasLength(1));
      expect(progress.almacenFincaProductoId, 'afp-9');
      expect(progress.isComplete, isTrue);
    });

    test('duplicate code: Spanish message from the server error', () async {
      _serve((_) => FakeReply.status(400, _serverError('code', 'Product with code FRJ01 already exists.')));

      await expectLater(
        service.createProduct(
            almacenId: _almacenId, fincaId: _fincaId, draft: _draft(), progress: NewProductProgress()),
        throwsA(isA<InventoryException>()
            .having((e) => e.message, 'message', 'Ya existe un producto con el código FRJ01.')),
      );
    });

    test('duplicate name in the almacen catalog is rejected before calling the server', () async {
      await db.replaceCatalog([_catalogProduct()], []);
      _serve(happyPath);
      const draft = NewProduct(
          code: 'ARZ02', name: '  arroz ', unidadMedida: 'KG', price: 1, priceTrabajador: 1, priceComedor: 1);

      await expectLater(
        service.createProduct(almacenId: _almacenId, fincaId: _fincaId, draft: draft, progress: NewProductProgress()),
        throwsA(isA<InventoryException>()
            .having((e) => e.message, 'message', 'Ya existe un producto con el nombre "Arroz" en este almacén.')),
      );
      expect(_adapter.requests, isEmpty);
    });

    test('validates required fields like the backend', () async {
      _serve(happyPath);
      NewProduct draft({String code = 'A1', String name = 'X', double price = 1, double trab = 1, double com = 1,
              double? costo}) =>
          NewProduct(
              code: code, name: name, unidadMedida: 'UND', price: price, priceTrabajador: trab,
              priceComedor: com, precioCosto: costo);

      final invalid = {
        'El código es obligatorio.': draft(code: ' '),
        'El código solo puede contener letras y números.': draft(code: 'A-1'),
        'El nombre es obligatorio.': draft(name: ''),
        'El precio de venta debe ser mayor que cero.': draft(price: 0),
        'El precio trabajador debe ser mayor que cero.': draft(trab: 0),
        'El precio comedor debe ser mayor que cero.': draft(com: -1),
        'El precio de costo no puede ser negativo.': draft(costo: -1),
      };
      for (final entry in invalid.entries) {
        await expectLater(
          service.createProduct(
              almacenId: _almacenId, fincaId: _fincaId, draft: entry.value, progress: NewProductProgress()),
          throwsA(isA<InventoryException>().having((e) => e.message, 'message', entry.key)),
        );
      }
      expect(_adapter.requests, isEmpty);
    });

    test('HTTP 401 becomes SessionExpiredException', () async {
      _serve((_) => const FakeReply.status(401, {}));

      await expectLater(
        service.createProduct(
            almacenId: _almacenId, fincaId: _fincaId, draft: _draft(), progress: NewProductProgress()),
        throwsA(isA<SessionExpiredException>()),
      );
    });
  });
}
