import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_offline/database/database_service.dart';
import 'package:pos_offline/models/models.dart';
import 'package:pos_offline/screens/screens.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/caja.dart';
import 'support/screens.dart';

final _db = DatabaseService();
final _now = DateTime.now();
final _yesterday = DateTime(_now.year, _now.month, _now.day - 1, 12);

Future<Sale> _sell(double quantity, {DateTime? at, SyncStatus status = SyncStatus.pending}) async {
  final cobro = Cobro.cash(total: 10 * quantity, cash: const CashCount({100: 1}));
  final sale = Sale(destino: DestinoSalida.poblacion, createdAt: at ?? _now, cobroId: cobro.id);
  await _db.insertSales([
    sale.copyWith(items: [
      SaleItem(
          saleId: sale.id, productId: 'p1', productCode: 'P1', productName: 'Arroz', quantity: quantity, price: 10),
    ]),
  ], cobro: cobro);
  if (status != SyncStatus.pending) await _db.updateSaleStatus(sale.id, status);
  return sale;
}

Future<int> _count(String table) async => (await (await _db.database).query(table)).length;

Future<double> _stock() async => (await _db.getProducts()).single.stock;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await _db.openForTesting(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    await _db.replaceCatalog([Product(id: 'p1', code: 'P1', name: 'Arroz', price: 10, stock: 100)], []);
  });

  test('deletes the day and its cajas, gives back unsynced stock and keeps earlier days', () async {
    final old = await openTestCaja(at: _yesterday);
    final oldSale = await _sell(1, at: _yesterday);
    // Closed yesterday.
    await _db.closeCashSession(
        id: old.id, countedBills: const {}, countedCoins: 0, closedAt: _yesterday, closedBy: 'ana', notes: 'x');
    final first = await openTestCaja();
    await _sell(2);
    await _sell(4, status: SyncStatus.synced);
    await _sell(8, status: SyncStatus.error);
    await closeTestCaja(first.id);
    await openTestCaja();
    await _sell(3);
    expect(await _stock(), 82);
    expect(await _db.getTestDayCounts(), (sales: 4, synced: 1, sessions: 2));

    await _db.resetTestDay();

    // 2 + 8 + 3 back; the synced 4 were already deducted by the server.
    expect(await _stock(), 95);
    expect((await _db.getAllSales()).single.id, oldSale.id);
    expect(await _count('sale_items'), 1);
    expect(await _count('cobros'), 1);
    expect(await _db.getOpenCashSession(), isNull);
    expect((await _db.getClosedCashSessions()).single.id, old.id);
    expect(await _db.getSessionInventory(old.id), isNotNull);
    expect(await _count('cash_session_inventory'), 1);
    expect(await _db.getTestDayCounts(), (sales: 0, synced: 0, sessions: 0));
  });

  test('a caja left open from another day goes with its sales', () async {
    await openTestCaja(at: _yesterday);
    await _sell(1, at: _yesterday);
    await _db.resetTestDay();
    expect(await _count('sales'), 0);
    expect(await _count('cash_sessions'), 0);
    expect(await _stock(), 100);
  });

  testWidgets('the button is not in a normal build', (tester) async {
    await pumpWithProviders(tester, const CashSessionScreen());
    expect(find.byKey(const Key('test-reset')), findsNothing);
  });

  testWidgets('the button asks first and leaves the caja ready to open', (tester) async {
    await tester.runAsync(() async {
      await openTestCaja(bills: {50: 1});
      await _sell(2, status: SyncStatus.synced);
    });
    await pumpWithProviders(tester, const CashSessionScreen(showTestTools: true));
    await tapKey(tester, 'test-reset');
    expect(find.textContaining('ya están en el servidor'), findsOneWidget);
    await tester.tap(find.text('CANCELAR'));
    await settle(tester);
    expect(find.byKey(const Key('caja-close-start')), findsOneWidget);

    await tapKey(tester, 'test-reset');
    await tester.tap(find.byKey(const Key('test-reset-accept')));
    // The message is short, so look for it while the work finishes.
    var shown = false;
    for (var i = 0; i < 20 && !shown; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 100));
      shown = find.text('Ventas del día y caja borradas.').evaluate().isNotEmpty;
    }
    expect(shown, isTrue);
    await settle(tester);
    expect(find.byKey(const Key('caja-open-confirm')), findsOneWidget);
    expect(textOf(tester, 'caja-open-total'), '\$0.00');
  });
}
