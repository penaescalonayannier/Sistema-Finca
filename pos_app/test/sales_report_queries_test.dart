import 'package:flutter_test/flutter_test.dart';
import 'package:pos_offline/database/database_service.dart';
import 'package:pos_offline/models/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/caja.dart';

final _db = DatabaseService();

Sale _sale({
  required DateTime at,
  DestinoSalida destino = DestinoSalida.poblacion,
  List<(String product, double qty, double price, String? worker)> items = const [
    ('p1', 1, 10, null),
  ],
}) {
  final sale = Sale(destino: destino, createdAt: at);
  return sale.copyWith(
    items: [
      for (final (product, qty, price, worker) in items)
        SaleItem(
          saleId: sale.id,
          productId: product,
          fincaProductoId: 'fp-$product',
          almacenFincaProductoId: product,
          productCode: product.toUpperCase(),
          productName: 'Producto $product',
          unidadMedida: 'KG',
          quantity: qty,
          price: price,
          trabajadorId: worker,
        ),
    ],
  );
}

void main() {
  sqfliteFfiInit();

  setUp(() async {
    await _db.openForTesting(databaseFactoryFfi, inMemoryDatabasePath);
    await openTestCaja();
  });

  final dec20 = DateTime(2026, 12, 20);
  final dec21 = DateTime(2026, 12, 21);

  group('range boundaries (local time)', () {
    test('includes 23:59:59 of the last day and excludes 00:00 of the next day', () async {
      final lastSecond = _sale(at: DateTime(2026, 12, 21, 23, 59, 59, 999));
      final nextDay = _sale(at: DateTime(2026, 12, 22));
      final firstInstant = _sale(at: DateTime(2026, 12, 21));
      final dayBefore = _sale(at: DateTime(2026, 12, 20, 23, 59, 59));
      await _db.insertSales([lastSecond, nextDay, firstInstant, dayBefore]);

      final report = await _db.getSalesReport(DayRange(dec21, dec21));

      expect(report.map((e) => e.sale.id).toSet(), {lastSecond.id, firstInstant.id});
      // Newest first
      expect(report.first.sale.id, lastSecond.id);
    });

    test('multi-day range includes every day and ignores the time of the bounds', () async {
      await _db.insertSales([
        _sale(at: DateTime(2026, 12, 19, 23, 59, 59)),
        _sale(at: DateTime(2026, 12, 20, 0, 0, 0)),
        _sale(at: DateTime(2026, 12, 20, 12)),
        _sale(at: DateTime(2026, 12, 21, 23, 59, 59)),
        _sale(at: DateTime(2026, 12, 22, 0, 0, 0)),
      ]);

      final summary = await _db.getSalesSummary(
        DayRange(DateTime(2026, 12, 20, 15), DateTime(2026, 12, 21, 1)),
      );

      expect(summary.salesCount, 3);
      expect(summary.totalAmount, 30);
    });
  });

  test('summary counts only pending and error sales of the range as unsynced', () async {
    final synced = _sale(at: dec20.add(const Duration(hours: 8)));
    final pending = _sale(at: dec20.add(const Duration(hours: 9)));
    final failed = _sale(at: dec20.add(const Duration(hours: 10)));
    final outsidePending = _sale(at: DateTime(2026, 12, 25));
    await _db.insertSales([synced, pending, failed, outsidePending]);
    await _db.updateSaleStatus(synced.id, SyncStatus.synced);
    await _db.updateSaleStatus(failed.id, SyncStatus.error, error: 'Stock insuficiente.');

    final summary = await _db.getSalesSummary(DayRange(dec20, dec20));

    expect(summary.salesCount, 3);
    expect(summary.unsyncedCount, 2);
  });

  test('totals per destino', () async {
    await _db.insertSales([
      _sale(at: dec20, destino: DestinoSalida.poblacion, items: [('p1', 2, 10, null)]),
      _sale(at: dec20, destino: DestinoSalida.poblacion, items: [('p2', 1, 5, null)]),
      _sale(at: dec21, destino: DestinoSalida.comedor, items: [('p1', 3, 4, null)]),
    ]);

    final totals = await _db.getDestinoTotals(DayRange(dec20, dec21));
    final byDestino = {for (final t in totals) t.destino: t};

    expect(byDestino[DestinoSalida.poblacion]!.salesCount, 2);
    expect(byDestino[DestinoSalida.poblacion]!.totalAmount, 25);
    expect(byDestino[DestinoSalida.comedor]!.salesCount, 1);
    expect(byDestino[DestinoSalida.comedor]!.totalAmount, 12);
    // Highest amount first
    expect(totals.first.destino, DestinoSalida.poblacion);
  });

  test('products sold aggregate quantity and amount per product', () async {
    await _db.insertSales([
      _sale(at: dec20, items: [('p1', 2, 10, null), ('p2', 1, 5, null)]),
      _sale(at: dec21, items: [('p1', 1.5, 10, null)]),
      _sale(at: DateTime(2026, 12, 22), items: [('p1', 100, 10, null)]),
    ]);

    final products = await _db.getProductSummary(DayRange(dec20, dec21));
    final p1 = products.firstWhere((p) => p['product_id'] == 'p1');
    final p2 = products.firstWhere((p) => p['product_id'] == 'p2');

    expect(products.length, 2);
    expect(p1['total_quantity'], 3.5);
    expect(p1['total_amount'], 35);
    expect(p1['product_name'], 'Producto p1');
    expect(p1['unidad_medida'], 'KG');
    expect(p2['total_quantity'], 1);
    expect(products.first['product_id'], 'p1');
  });

  test('report resolves cached worker names and falls back to the id', () async {
    await _db.replaceCatalog([], [Trabajador(id: 'w1', nombre: 'Juan Pérez')]);
    final sale = _sale(
      at: dec20,
      destino: DestinoSalida.trabajadores,
      items: [('p1', 1, 10, 'w1'), ('p2', 2, 3, 'w-unknown'), ('p3', 1, 1, 'w1')],
    );
    await _db.insertSales([sale]);

    final entry = (await _db.getSalesReport(DayRange(dec20, dec20))).single;

    expect(entry.sale.items, hasLength(3));
    expect(entry.workerNameFor(entry.sale.items.firstWhere((i) => i.productId == 'p1')), 'Juan Pérez');
    expect(entry.workerNameFor(entry.sale.items.firstWhere((i) => i.productId == 'p2')), 'w-unknown');
    expect(entry.workers, ['Juan Pérez', 'w-unknown']);
    expect(entry.sale.total, 17);
  });

  test('report keeps the sync status and error message', () async {
    final failed = _sale(at: dec20);
    await _db.insertSales([failed]);
    await _db.updateSaleStatus(failed.id, SyncStatus.error, error: 'Stock insuficiente.');

    final entry = (await _db.getSalesReport(DayRange(dec20, dec20))).single;

    expect(entry.sale.syncStatus, SyncStatus.error);
    expect(entry.sale.syncError, 'Stock insuficiente.');
  });

  test('today helpers reuse the range queries', () async {
    final now = DateTime.now();
    await _db.insertSales([
      _sale(at: now, items: [('p1', 2, 10, null)]),
      _sale(at: now.subtract(const Duration(days: 2))),
    ]);

    final stats = await _db.getTodayStats();
    final products = await _db.getTodayProductSummary();

    expect(stats['salesCount'], 1);
    expect(stats['totalAmount'], 20);
    expect(stats['pendingSync'], 2);
    expect(products.single['total_quantity'], 2);
  });

  test('DayRange end is the next local midnight', () {
    final range = DayRange(DateTime(2026, 12, 31, 18), DateTime(2026, 12, 31, 7));
    expect(range.start, DateTime(2026, 12, 31));
    expect(range.endExclusive, DateTime(2027, 1, 1));
    expect(range.isSingleDay, isTrue);
  });
}
