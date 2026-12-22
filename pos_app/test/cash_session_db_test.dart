import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pos_offline/database/database_service.dart';
import 'package:pos_offline/models/models.dart';
import 'package:pos_offline/providers/cash_session_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/caja.dart';

final _db = DatabaseService();
final _morning = DateTime(2026, 12, 22, 8);
final _evening = DateTime(2026, 12, 22, 18);

CashSession _session({Map<int, int> bills = const {50: 2}, double coins = 0}) =>
    CashSession(openedAt: _morning, openedBy: 'ana', openingBills: bills, openingCoins: coins);

Future<Sale> _sell(Cobro cobro, {SyncStatus status = SyncStatus.pending}) async {
  final sale = Sale(destino: DestinoSalida.poblacion, createdAt: _morning, cobroId: cobro.id);
  await _db.insertSales([
    sale.copyWith(items: [
      SaleItem(
          saleId: sale.id, productId: 'p1', productCode: 'P1', productName: 'P1', quantity: 1, price: cobro.total),
    ]),
  ], cobro: cobro);
  if (status != SyncStatus.pending) await _db.updateSaleStatus(sale.id, status);
  return sale;
}

Cobro _cash50() =>
    Cobro.cash(total: 50, cash: const CashCount({100: 1}), vuelto: const CashCount({50: 1}));

Future<CashSession> _close(String id, {Map<int, int> bills = const {}, double coins = 0, String? notes}) =>
    _db.closeCashSession(
        id: id, countedBills: bills, countedCoins: coins, closedAt: _evening, closedBy: 'luis', notes: notes);

/// Reduced old schemas: only the tables the migrations touch.
Future<void> _createOldSchema(Database db, int version) async {
  await db.execute('CREATE TABLE products (id TEXT PRIMARY KEY, code TEXT, name TEXT, price REAL, stock REAL, '
      'price_trabajador REAL, price_comedor REAL, unidad_medida TEXT, tipo_producto TEXT, '
      'finca_producto_id TEXT, almacen_finca_producto_id TEXT, updated_at TEXT${version >= 3 ? ', precio_costo REAL' : ''})');
  await db.execute('CREATE TABLE sales (id TEXT PRIMARY KEY, destino TEXT NOT NULL, finca_producto_id TEXT, '
      'almacen_finca_producto_id TEXT, observaciones TEXT, created_at TEXT NOT NULL, '
      "sync_status TEXT DEFAULT 'pending', sync_error TEXT${version >= 4 ? ', cobro_id TEXT' : ''})");
  await db.execute('CREATE TABLE sale_items (id TEXT PRIMARY KEY, sale_id TEXT NOT NULL, product_id TEXT NOT NULL, '
      'finca_producto_id TEXT, almacen_finca_producto_id TEXT, product_code TEXT NOT NULL, '
      'product_name TEXT NOT NULL, unidad_medida TEXT, quantity REAL NOT NULL, price REAL NOT NULL, '
      'trabajador_id TEXT, pagado INTEGER DEFAULT 0${version >= 3 ? ', cost REAL' : ''})');
  if (version >= 2) {
    await db.execute('CREATE TABLE trabajadores (id TEXT PRIMARY KEY, nombre TEXT NOT NULL, ci TEXT, cargo TEXT, grupo TEXT)');
  }
  if (version >= 4) {
    await db.execute('CREATE TABLE cobros (id TEXT PRIMARY KEY, forma_pago TEXT NOT NULL, referencia TEXT, '
        'total REAL NOT NULL, recibido REAL, cambio REAL, desglose TEXT, '
        '${version >= 5 ? 'desglose_vuelto TEXT, ' : ''}created_at TEXT NOT NULL)');
    await db.insert('cobros', {
      'id': 'old', 'forma_pago': 'EFECTIVO', 'total': 30.0, 'recibido': 50.0, 'cambio': 20.0,
      'desglose': '{"50":1}', 'created_at': _morning.toIso8601String(),
    });
  }
  await db.insert('sales', {
    'id': 's-old', 'destino': 'POBLACION', 'created_at': _morning.toIso8601String(),
    if (version >= 4) 'cobro_id': 'old',
  });
}

void main() {
  sqfliteFfiInit();
  setUp(() async {
    await _db.openForTesting(databaseFactoryFfi, inMemoryDatabasePath);
    await _db.replaceCatalog([Product(id: 'p1', code: 'P1', name: 'P1', price: 10, stock: 100)], []);
  });

  test('only one session can be open, also at database level', () async {
    await _db.openCashSession(_session());
    await expectLater(_db.openCashSession(_session()), throwsA(isA<CashSessionException>()));
    final db = await _db.database;
    await expectLater(db.insert('cash_sessions', _session().toDbMap()), throwsA(isA<DatabaseException>()));
    expect(await db.query('cash_sessions'), hasLength(1));
  });

  test('payments are linked to their own session only', () async {
    final earlier = await openTestCaja();
    await _sell(Cobro.cash(total: 20, cash: const CashCount({20: 1})));
    await closeTestCaja(earlier.id);
    final session = _session();
    await _db.openCashSession(session);
    await _sell(_cash50());
    await _sell(Cobro.transfer(total: 70, referencia: 'REF-1'));

    final e = await _db.getCashExpectation(session);
    expect(e.salesCount, 2);
    expect(e.cashSales, 50);
    expect(e.transferSales, 70);
    expect(e.total, 150);
    expect(e.bills, {50: 1, 100: 1});
  });

  test('closing stores the snapshot and cannot be repeated', () async {
    final session = _session(coins: 2.5);
    await _db.openCashSession(session);
    await _sell(_cash50());

    await _close(session.id, bills: {50: 3}, coins: 2.5);

    expect(await _db.getOpenCashSession(), isNull);
    final closed = (await _db.getClosedCashSessions()).single;
    expect(closed.expectedBills, {50: 1, 100: 1});
    expect(closed.countedBills, {50: 3});
    expect(closed.expectedTotal, 152.5);
    expect(closed.countedTotal, 152.5);
    expect(closed.expectedCoins, 2.5);
    expect(closed.difference, 0);
    expect(closed.cashSales, 50);
    expect(closed.transferSales, 0);
    expect(closed.salesCount, 1);
    expect(closed.closedBy, 'luis');
    expect(closed.closedAt, _evening);
    expect(closed.notes, isNull);

    await expectLater(_close(session.id, bills: {50: 3}, coins: 2.5), throwsA(isA<CashSessionException>()));
    await _db.openCashSession(_session()); // a new one may be opened
  });

  test('a difference requires an observation', () async {
    final session = _session();
    await _db.openCashSession(session);
    await expectLater(_close(session.id, bills: {50: 1}, notes: '  '), throwsA(isA<CashSessionException>()));
    expect(await _db.getOpenCashSession(), isNotNull);

    final closed = await _close(session.id, bills: {50: 1}, notes: ' Faltó un billete ');
    expect(closed.difference, -50);
    expect(closed.notes, 'Faltó un billete');
  });

  test('clearSyncedSales keeps the sales and payments of the open session until it closes', () async {
    final earlier = await openTestCaja();
    await _sell(Cobro.cash(total: 20, cash: const CashCount({20: 1})), status: SyncStatus.synced);
    await closeTestCaja(earlier.id);
    final session = _session();
    await _db.openCashSession(session);
    await _sell(_cash50(), status: SyncStatus.synced);

    await _db.clearSyncedSales();

    final db = await _db.database;
    expect(await db.query('sales'), hasLength(1));
    expect(await db.query('cobros'), hasLength(1));
    expect((await _db.getCashExpectation(session)).total, 150);

    await _close(session.id, bills: {50: 1, 100: 1});
    await _db.clearSyncedSales();
    expect(await db.query('sales'), isEmpty);
    expect(await db.query('cobros'), isEmpty);
    expect((await _db.getClosedCashSessions()).firstWhere((s) => s.id == session.id).expectedTotal, 150);
  });

  test('an open session blocks deleting its sales and clearing all data', () async {
    final earlier = await openTestCaja();
    final before = await _sell(Cobro.cash(total: 20, cash: const CashCount({20: 1})));
    await closeTestCaja(earlier.id);
    final session = _session();
    await _db.openCashSession(session);
    final sale = await _sell(_cash50());

    await expectLater(_db.deleteSale(sale.id), throwsA(isA<CashSessionException>()));
    await expectLater(_db.clearAllData(), throwsA(isA<CashSessionException>()));
    await _db.deleteSale(before.id);
    expect((await _db.getAllSales()).single.id, sale.id);

    await _close(session.id, bills: {50: 1, 100: 1});
    await _db.clearAllData();
    expect(await _db.getClosedCashSessions(), isEmpty);
  });

  group('CashSessionProvider', () {
    test('tells today, stale and closed apart', () async {
      var now = _morning;
      final caja = CashSessionProvider(now: () => now);
      await caja.refresh();
      expect((caja.isOpen, caja.isOpenToday, caja.isStale), (false, false, false));

      await caja.open(bills: const CashCount({50: 2}), coins: 1, user: 'ana');
      expect((caja.isOpen, caja.isOpenToday, caja.isStale), (true, true, false));
      expect(caja.expectation!.total, 101);

      now = DateTime(2026, 12, 23, 0, 0, 1);
      expect((caja.isOpen, caja.isOpenToday, caja.isStale), (true, false, true));
      await expectLater(caja.open(bills: const CashCount(), coins: 0, user: 'ana'),
          throwsA(isA<CashSessionException>()));

      final closed = await caja.close(bills: const CashCount({50: 2}), coins: 1, user: 'ana');
      expect(closed.difference, 0);
      expect(caja.isOpen, isFalse);
      await caja.open(bills: const CashCount(), coins: 0, user: 'ana');
      expect(caja.isOpenToday, isTrue);
    });
  });

  for (final version in [1, 2, 3, 4, 5]) {
    test('migration from v$version adds the caja and keeps existing data', () async {
      final dir = await Directory.systemTemp.createTemp('pos_caja_v$version');
      final path = p.join(dir.path, 'pos.db');
      try {
        final old = await databaseFactoryFfi.openDatabase(path,
            options: OpenDatabaseOptions(version: version, onCreate: _createOldSchema));
        await old.close();

        await _db.openForTesting(databaseFactoryFfi, path);

        final db = await _db.database;
        expect(await db.getVersion(), DatabaseService.schemaVersion);
        expect(await db.query('sales'), hasLength(1));
        if (version >= 4) {
          final cobro = (await db.query('cobros')).single;
          expect(cobro['desglose'], '{"50":1}');
          expect(cobro['caja_id'], isNull);
        }
        await _db.replaceCatalog([Product(id: 'p1', code: 'P1', name: 'P1', price: 10, stock: 100)], []);
        final session = _session();
        await _db.openCashSession(session);
        await expectLater(db.insert('cash_sessions', _session().toDbMap()), throwsA(isA<DatabaseException>()));
        await _sell(_cash50());
        expect((await _db.getCashExpectation(session)).total, 150);
      } finally {
        await _db.openForTesting(databaseFactoryFfi, inMemoryDatabasePath);
        await dir.delete(recursive: true);
      }
    });
  }
}
