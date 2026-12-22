import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pos_offline/database/database_service.dart';
import 'package:pos_offline/models/models.dart';
import 'package:pos_offline/providers/providers.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/caja.dart';

final _db = DatabaseService();

Product _product(String id, String name, double stock) => Product(
      id: id, code: id.toUpperCase(), name: name, price: 10, stock: stock, unidadMedida: 'KG',
      fincaProductoId: 'fp-$id', almacenFincaProductoId: id,
    );

Future<Sale> _sell(String productId, double quantity,
    {DestinoSalida destino = DestinoSalida.poblacion, DateTime? at, bool synced = false}) async {
  final sale = Sale(destino: destino, createdAt: at);
  await _db.insertSales([
    sale.copyWith(items: [
      SaleItem(
          saleId: sale.id, productId: productId, productCode: productId.toUpperCase(),
          productName: 'Producto $productId', quantity: quantity, price: 10),
    ]),
  ]);
  if (synced) await _db.updateSaleStatus(sale.id, SyncStatus.synced);
  return sale;
}

/// (initial, sold, adjustment, current) by product id.
Future<Map<String, (double, double, double, double)>> _inventory(String sessionId) async => {
      for (final line in (await _db.getSessionInventory(sessionId))!)
        line.productId: (line.initial, line.sold, line.adjustment, line.current),
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  setUp(() => _db.openForTesting(databaseFactoryFfi, inMemoryDatabasePath));

  group('selling needs an open caja', () {
    test('insertSales refuses every destino without a session and changes nothing', () async {
      await _db.replaceCatalog([_product('a', 'Arroz', 5)], []);
      for (final destino in DestinoSalida.values) {
        await expectLater(_sell('a', 1, destino: destino), throwsA(isA<CashSessionException>()));
      }
      expect(await _db.getAllSales(), isEmpty);
      expect((await _db.getProducts()).single.stock, 5);
    });

    test('a sale paid after midnight goes to the session that is still open', () async {
      await _db.replaceCatalog([_product('a', 'Arroz', 5)], []);
      final session = await openTestCaja(at: DateTime(2026, 12, 21, 20));
      await _sell('a', 1, at: DateTime(2026, 12, 22, 0, 1));
      expect((await _inventory(session.id))['a'], (5.0, 1.0, 0.0, 4.0));
    });

    test('the cart refuses products while selling is blocked and keeps what it has', () {
      var canSell = true;
      final cart = CartProvider(canSell: () => canSell);
      final product = _product('a', 'Arroz', 5);
      expect(cart.addProduct(product), isTrue);
      canSell = false;
      expect(cart.addProduct(product), isFalse);
      expect(cart.addProductWithWorker(product, trabajadorId: 'w1'), isFalse);
      expect(cart.totalQuantity, 1);
    });
  });

  group('inventory of the session', () {
    Future<InventoryStatus> status() async => (await _db.getOpenCashSession())!.inventoryStatus;

    test('without a catalog it stays pending until the first download', () async {
      final session = await openTestCaja();
      expect(await status(), InventoryStatus.pending);
      expect(await _db.getSessionInventory(session.id), isNull);

      await _db.replaceCatalog([_product('a', 'Arroz', 10)], []);
      expect(await status(), InventoryStatus.recorded);
      expect(await _inventory(session.id), {'a': (10.0, 0.0, 0.0, 10.0)});

      // Later downloads never overwrite it.
      await _sell('a', 1);
      await _db.replaceCatalog([_product('a', 'Arroz', 15), _product('b', 'Boniato', 2)], []);
      expect(await _inventory(session.id), {'a': (10.0, 1.0, 5.0, 14.0), 'b': (0.0, 0.0, 2.0, 2.0)});
    });

    test('a pending snapshot is what the device holds after its unsynced sales', () async {
      await _db.replaceCatalog([_product('a', 'Arroz', 10)], []);
      final first = await openTestCaja();
      await _sell('a', 3);
      await closeTestCaja(first.id);
      await _db.clearCatalog();
      final second = await openTestCaja();
      await _db.replaceCatalog([_product('a', 'Arroz', 10)], []);
      expect(await _inventory(second.id), {'a': (7.0, 0.0, 0.0, 7.0)});
    });

    test('an empty catalog that was downloaded is an inventory without products', () async {
      final session = await openTestCaja();
      await _db.replaceCatalog([], []);
      expect(await status(), InventoryStatus.recorded);
      expect(await _db.getSessionInventory(session.id), isEmpty);
      await _db.replaceCatalog([_product('a', 'Arroz', 4)], []);
      expect(await _inventory(session.id), {'a': (0.0, 0.0, 4.0, 4.0)});
    });

    test('a failed catalog replacement leaves the snapshot pending', () async {
      final session = await openTestCaja();
      final db = await _db.database;
      await db.execute("CREATE TRIGGER fail_inventory BEFORE INSERT ON cash_session_inventory "
          "BEGIN SELECT RAISE(ABORT, 'boom'); END");
      await expectLater(_db.replaceCatalog([_product('a', 'Arroz', 4)], []), throwsA(anything));
      expect(await status(), InventoryStatus.pending);
      expect(await _db.getProducts(), isEmpty);
      expect(await _db.getSessionInventory(session.id), isNull);
    });

    test('closed while pending: it stays without inventory for good', () async {
      final session = await openTestCaja();
      final closed = await closeTestCaja(session.id);
      expect(closed.inventoryStatus, InventoryStatus.pending);
      await _db.replaceCatalog([_product('a', 'Arroz', 4)], []);
      expect((await _db.getClosedCashSessions()).single.inventoryStatus, InventoryStatus.pending);
      expect(await _db.getSessionInventory(session.id), isNull);
    });

    test('opening stores the snapshot sorted by name', () async {
      await _db.replaceCatalog([_product('b', 'Yuca', 0), _product('a', 'arroz', 5.5)], []);
      final session = await openTestCaja();
      final lines = (await _db.getSessionInventory(session.id))!;
      expect(lines.map((l) => l.name), ['arroz', 'Yuca']);
      expect(lines.first.code, 'A');
      expect(lines.first.unidadMedida, 'KG');
      expect(await _inventory(session.id), {'a': (5.5, 0.0, 0.0, 5.5), 'b': (0.0, 0.0, 0.0, 0.0)});
    });

    test('separates sold from entries, for all destinos', () async {
      await _db.replaceCatalog([_product('a', 'Arroz', 10)], []);
      final session = await openTestCaja();
      await _sell('a', 2, synced: true);
      await _sell('a', 1, destino: DestinoSalida.comedor);
      // The server already discounted the synced sale and received 5 more.
      await _db.replaceCatalog([_product('a', 'Arroz', 13)], []);
      expect((await _inventory(session.id))['a'], (10.0, 3.0, 5.0, 12.0));
    });

    test('includes products that appear or disappear during the day', () async {
      await _db.replaceCatalog([_product('a', 'Arroz', 4), _product('b', 'Boniato', 3)], []);
      final session = await openTestCaja();
      await _sell('a', 1, synced: true);
      await _db.replaceCatalog([_product('b', 'Boniato', 3), _product('c', 'Calabaza', 7)], []);
      expect(await _inventory(session.id), {
        'a': (4.0, 1.0, -3.0, 0.0),
        'b': (3.0, 0.0, 0.0, 3.0),
        'c': (0.0, 0.0, 7.0, 7.0),
      });
    });

    test('decimal quantities leave no floating point noise', () async {
      await _db.replaceCatalog([_product('a', 'Arroz', 1)], []);
      final session = await openTestCaja();
      for (var i = 0; i < 3; i++) {
        await _sell('a', 0.1);
      }
      expect((await _inventory(session.id))['a']!.$3, 0);
    });

    test('sales of another session are not counted', () async {
      await _db.replaceCatalog([_product('a', 'Arroz', 10)], []);
      final first = await openTestCaja();
      await _sell('a', 2);
      await closeTestCaja(first.id);
      final second = await openTestCaja();
      await _sell('a', 1);
      expect((await _inventory(first.id))['a'], (10.0, 2.0, 0.0, 8.0));
      expect((await _inventory(second.id))['a'], (8.0, 1.0, 0.0, 7.0));
    });

    test('clearing synced sales keeps what the open session sold', () async {
      await _db.replaceCatalog([_product('a', 'Arroz', 10)], []);
      final session = await openTestCaja();
      await _sell('a', 2, synced: true);
      await _db.clearSyncedSales();
      expect((await _inventory(session.id))['a'], (10.0, 2.0, 0.0, 8.0));
    });

    test('a closed session never changes', () async {
      await _db.replaceCatalog([_product('a', 'Arroz', 10)], []);
      final session = await openTestCaja();
      await _sell('a', 2, synced: true);
      await closeTestCaja(session.id);
      await _db.clearSyncedSales();
      expect(await _db.getAllSales(), isEmpty);
      await _db.replaceCatalog([_product('a', 'Otro nombre', 99), _product('z', 'Zanahoria', 1)], []);
      expect(await _inventory(session.id), {'a': (10.0, 2.0, 0.0, 8.0)});
      expect((await _db.getSessionInventory(session.id))!.single.name, 'Arroz');
    });

    group('almacén', () {
      final almacen = Almacen(id: 'alm-1', nombre: 'Central');
      setUp(() => FlutterSecureStorage.setMockInitialValues({}));

      test('it is applied without a caja and refused with one, even before any download', () async {
        final auth = AuthProvider();
        await auth.setAlmacen(almacen); // first selection of a new device
        expect(auth.almacenId, 'alm-1');

        final session = await openTestCaja();
        await expectLater(auth.setAlmacen(Almacen(id: 'alm-2', nombre: 'Otro')),
            throwsA(isA<CashSessionException>()));
        expect(auth.almacenId, 'alm-1');

        await closeTestCaja(session.id);
        await auth.setAlmacen(Almacen(id: 'alm-2', nombre: 'Otro'));
        expect(auth.almacenId, 'alm-2');
      });
    });

    test('the catalog cannot be cleared while the caja is open', () async {
      await _db.replaceCatalog([_product('a', 'Arroz', 10)], []);
      final session = await openTestCaja();
      await expectLater(_db.clearCatalog(), throwsA(isA<CashSessionException>()));
      expect(await _db.getProducts(), hasLength(1));
      await closeTestCaja(session.id);
      await _db.clearCatalog();
      expect(await _db.getProducts(), isEmpty);
    });
  });

  test('migration from v6: links paid sales, and an open session has no inventory', () async {
    final dir = await Directory.systemTemp.createTemp('pos_caja_v6');
    final path = p.join(dir.path, 'pos.db');
    try {
      final v6 = await databaseFactoryFfi.openDatabase(path,
          options: OpenDatabaseOptions(
            version: 6,
            onCreate: (db, _) async {
              await db.execute('CREATE TABLE products (id TEXT PRIMARY KEY, code TEXT, name TEXT, price REAL, '
                  'price_trabajador REAL, price_comedor REAL, unidad_medida TEXT, tipo_producto TEXT, stock REAL, '
                  'finca_producto_id TEXT, almacen_finca_producto_id TEXT, updated_at TEXT, precio_costo REAL)');
              await db.execute('CREATE TABLE trabajadores (id TEXT PRIMARY KEY, nombre TEXT NOT NULL, ci TEXT, '
                  'cargo TEXT, grupo TEXT)');
              await db.execute('CREATE TABLE sales (id TEXT PRIMARY KEY, destino TEXT NOT NULL, '
                  'finca_producto_id TEXT, almacen_finca_producto_id TEXT, observaciones TEXT, '
                  'created_at TEXT NOT NULL, sync_status TEXT, sync_error TEXT, cobro_id TEXT)');
              await db.execute('CREATE TABLE sale_items (id TEXT PRIMARY KEY, sale_id TEXT, product_id TEXT, '
                  'finca_producto_id TEXT, almacen_finca_producto_id TEXT, product_code TEXT, product_name TEXT, '
                  'unidad_medida TEXT, quantity REAL, price REAL, trabajador_id TEXT, pagado INTEGER, cost REAL)');
              await db.execute('CREATE TABLE cobros (id TEXT PRIMARY KEY, forma_pago TEXT, referencia TEXT, '
                  'total REAL, recibido REAL, cambio REAL, desglose TEXT, desglose_vuelto TEXT, created_at TEXT, '
                  'caja_id TEXT)');
              await db.execute('CREATE TABLE cash_sessions (id TEXT PRIMARY KEY, status TEXT NOT NULL, '
                  'opened_at TEXT, opened_by TEXT, opening_bills TEXT, opening_coins REAL, opening_total REAL, '
                  'closed_at TEXT, closed_by TEXT, counted_bills TEXT, counted_coins REAL, expected_bills TEXT, '
                  'expected_coins REAL, expected_total REAL, difference REAL, cash_sales REAL, transfer_sales REAL, '
                  'sales_count INTEGER, notes TEXT)');
            },
          ));
      final now = DateTime.now().toIso8601String();
      await v6.insert('products', {'id': 'a', 'code': 'A', 'name': 'Arroz', 'price': 10.0, 'stock': 8.0});
      await v6.insert('cash_sessions',
          CashSession(id: 'cs', openedAt: DateTime.now(), openedBy: 'ana').toDbMap()
            ..removeWhere((key, _) => key == 'inventory_status' || key.startsWith('handover_')));
      await v6.insert('cobros', {
        'id': 'c1', 'forma_pago': 'EFECTIVO', 'total': 20.0, 'recibido': 20.0, 'cambio': 0.0,
        'desglose': '{"20":1}', 'created_at': now, 'caja_id': 'cs',
      });
      await v6.insert('sales', {'id': 's1', 'destino': 'POBLACION', 'created_at': now, 'cobro_id': 'c1'});
      await v6.insert('sales', {'id': 's2', 'destino': 'COMEDOR', 'created_at': now});
      await v6.close();

      await _db.openForTesting(databaseFactoryFfi, path);

      final db = await _db.database;
      expect(await db.getVersion(), DatabaseService.schemaVersion);
      final sales = {for (final s in await db.query('sales')) s['id']: s['caja_id']};
      expect(sales, {'s1': 'cs', 's2': null});
      expect((await _db.getOpenCashSession())!.inventoryStatus, InventoryStatus.unsupported);
      expect(await _db.getSessionInventory('cs'), isNull);
      await _db.replaceCatalog([_product('a', 'Arroz', 8)], []);
      expect(await _db.getSessionInventory('cs'), isNull, reason: 'a download is not its opening');
      await _sell('a', 1);
      await closeTestCaja('cs');
      expect(await _db.getSessionInventory('cs'), isNull, reason: 'zeros would be wrong');
      expect((await _db.getClosedCashSessions()).single.inventoryStatus, InventoryStatus.unsupported);

      final next = await openTestCaja();
      expect((await _inventory(next.id))['a'], (7.0, 0.0, 0.0, 7.0));
    } finally {
      await _db.openForTesting(databaseFactoryFfi, inMemoryDatabasePath);
      await dir.delete(recursive: true);
    }
  });
}
