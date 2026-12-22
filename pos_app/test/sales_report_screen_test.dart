import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_offline/database/database_service.dart';
import 'package:pos_offline/models/models.dart';
import 'package:pos_offline/screens/sales_report_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/caja.dart';

Future<void> _pumpScreen(WidgetTester tester) async {
  await tester.runAsync(() async {
    await tester.pumpWidget(const MaterialApp(
      locale: Locale('es'),
      supportedLocales: [Locale('es')],
      localizationsDelegates: [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: SalesReportScreen(),
    ));
    // Let the sqflite FFI queries (real async I/O) complete.
    await Future<void>.delayed(const Duration(milliseconds: 300));
  });
  await tester.pumpAndSettle();
}

void main() {
  sqfliteFfiInit();

  setUp(() async {
    await DatabaseService().openForTesting(databaseFactoryFfi, inMemoryDatabasePath);
    await openTestCaja();
  });

  testWidgets('defaults to today and shows the empty state', (tester) async {
    await _pumpScreen(tester);

    expect(find.text('Reporte de ventas'), findsOneWidget);
    expect(find.text('Hoy'), findsWidgets);
    expect(find.text('Sin ventas en el período'), findsOneWidget);
  });

  testWidgets('shows summary, worker and sync error of today sales', (tester) async {
    await tester.runAsync(() async {
      await DatabaseService().replaceCatalog([], [Trabajador(id: 'w1', nombre: 'Juan Pérez')]);
      final sale = Sale(destino: DestinoSalida.trabajadores);
      await DatabaseService().insertSales([
        sale.copyWith(items: [
          SaleItem(
            saleId: sale.id,
            productId: 'p1',
            productCode: 'ARZ',
            productName: 'Arroz',
            unidadMedida: 'KG',
            quantity: 2,
            price: 5,
            trabajadorId: 'w1',
          ),
        ]),
      ]);
      await DatabaseService().updateSaleStatus(sale.id, SyncStatus.error, error: 'Stock insuficiente.');
    });

    await _pumpScreen(tester);

    expect(find.text('Resumen'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Stock insuficiente.'), 300);
    expect(find.text('Juan Pérez'), findsOneWidget);
    expect(find.text('Stock insuficiente.'), findsOneWidget);
    expect(find.text('Error'), findsOneWidget);
  });

  testWidgets('shows sale, cost, utility and margin with the uncosted note', (tester) async {
    await tester.runAsync(() async {
      final sale = Sale(destino: DestinoSalida.poblacion);
      await DatabaseService().insertSales([
        sale.copyWith(items: [
          SaleItem(saleId: sale.id, productId: 'p1', productCode: 'ARZ', productName: 'Arroz',
              unidadMedida: 'KG', quantity: 2, price: 10, cost: 6),
          SaleItem(saleId: sale.id, productId: 'p2', productCode: 'FRJ', productName: 'Frijol',
              unidadMedida: 'KG', quantity: 1, price: 5),
        ]),
      ]);
    });

    await _pumpScreen(tester);

    expect(find.text('Venta'), findsOneWidget);
    expect(find.text('\$25.00'), findsWidgets);
    expect(find.text('Costo'), findsOneWidget);
    expect(find.text('\$12.00'), findsWidgets);
    expect(find.text('Utilidad'), findsOneWidget);
    expect(find.text('\$8.00'), findsWidgets);
    expect(find.text('Margen'), findsOneWidget);
    expect(find.text('40.0%'), findsOneWidget);
    expect(find.text('1 producto(s) sin precio de costo'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Productos vendidos'), 300);
    expect(find.textContaining('Costo \$12.00'), findsOneWidget);
    expect(find.textContaining('Utilidad \$8.00'), findsOneWidget);
    expect(find.textContaining('Sin precio de costo'), findsOneWidget);
    expect(find.textContaining('null'), findsNothing);
    expect(find.textContaining('NaN'), findsNothing);
  });

  testWidgets('without any cost the margin shows a dash and never NaN', (tester) async {
    await tester.runAsync(() async {
      final sale = Sale(destino: DestinoSalida.poblacion);
      await DatabaseService().insertSales([
        sale.copyWith(items: [
          SaleItem(saleId: sale.id, productId: 'p1', productCode: 'ARZ', productName: 'Arroz',
              unidadMedida: 'KG', quantity: 2, price: 10),
        ]),
      ]);
    });

    await _pumpScreen(tester);

    expect(find.text('Margen'), findsOneWidget);
    expect(find.text('—'), findsNWidgets(3)); // Costo, Utilidad, Margen
    expect(find.text('1 producto(s) sin precio de costo'), findsOneWidget);
    expect(find.textContaining('NaN'), findsNothing);
    expect(find.textContaining('Infinity'), findsNothing);
    expect(find.textContaining('null'), findsNothing);
  });

  testWidgets('shows totals per payment method and the payment of each sale', (tester) async {
    await tester.runAsync(() async {
      Sale sale(DestinoSalida destino, double price, {Cobro? cobro}) {
        final base = Sale(destino: destino, cobroId: cobro?.id);
        return base.copyWith(items: [
          SaleItem(saleId: base.id, productId: 'p1', productCode: 'ARZ', productName: 'Arroz',
              unidadMedida: 'KG', quantity: 1, price: price),
        ]);
      }

      final cash = Cobro.cash(
        total: 30,
        cash: const CashCount().withCount(50, 1),
        vuelto: const CashCount().withCount(10, 1).withCount(5, 2),
      );
      final transfer = Cobro.transfer(total: 15, referencia: 'REF-77');
      await DatabaseService().insertSales([sale(DestinoSalida.poblacion, 30, cobro: cash)], cobro: cash);
      await DatabaseService()
          .insertSales([sale(DestinoSalida.poblacion, 15, cobro: transfer)], cobro: transfer);
      await DatabaseService().insertSales([sale(DestinoSalida.comedor, 7)]);
    });

    await _pumpScreen(tester);

    await tester.scrollUntilVisible(find.text('Por forma de pago'), 300);
    await tester.scrollUntilVisible(find.byKey(const Key('payment-total-none')), 300);
    expect(find.descendant(of: find.byKey(const Key('payment-total-efectivo')), matching: find.text('\$30.00')),
        findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('payment-total-transferencia')), matching: find.text('1 venta(s)')),
        findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('payment-total-none')), matching: find.text('Sin forma de pago')),
        findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('payment-total-none')), matching: find.text('\$7.00')),
        findsOneWidget);

    await tester.scrollUntilVisible(find.text('Transferencia · Ref. REF-77'), 300);
    expect(find.text('Transferencia · Ref. REF-77'), findsOneWidget);
    const cashLine = 'Efectivo · Recibido \$50.00 · Cambio \$20.00 (1×10, 2×5)';
    await tester.scrollUntilVisible(find.text(cashLine), 300);
    expect(find.text(cashLine), findsOneWidget);
    expect(find.textContaining('null'), findsNothing);
  });
}
