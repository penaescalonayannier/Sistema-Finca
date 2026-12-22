import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_offline/models/models.dart';
import 'package:pos_offline/widgets/cash_widgets.dart';
import 'package:pos_offline/widgets/inventory_summary.dart';

import 'support/screens.dart';

Future<void> _pump(WidgetTester tester, Widget child) =>
    tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child))));

Finder _key(String key) => find.byKey(Key(key));

void main() {
  group('bills table', () {
    testWidgets('without a count: quantity and amount are separate, with a total', (tester) async {
      await _pump(tester, const CashBreakdownTable(expectedBills: {100: 3, 20: 2}, expectedCoins: 5));

      expect(find.text('Cantidad'), findsOneWidget);
      expect(find.text('Importe'), findsOneWidget);
      expect(textOf(tester, 'caja-row-100-expected'), '3');
      expect(textOf(tester, 'caja-row-100-amount'), '\$300.00');
      expect(textOf(tester, 'caja-row-coins-expected'), '\$5.00');
      expect(textOf(tester, 'caja-row-total-expected'), '\$345.00');
      // Money lines up with money, never under the quantities.
      expect(tester.getTopRight(_key('caja-row-coins-expected')).dx,
          tester.getTopRight(_key('caja-row-100-amount')).dx);
      expect(_key('caja-negative-note'), findsNothing);
    });

    testWidgets('with a count: bills first, then money with its own header and total', (tester) async {
      await _pump(
          tester,
          const CashBreakdownTable(
              expectedBills: {100: 1, 50: 2}, expectedCoins: 5, countedBills: {100: 2}, countedCoins: 5));

      expect(find.text('Cantidad de billetes'), findsOneWidget);
      expect(find.text('Dinero'), findsOneWidget);
      expect(textOf(tester, 'caja-row-50-difference'), '-2');
      expect(textOf(tester, 'caja-row-bills-expected'), '\$200.00');
      expect(textOf(tester, 'caja-row-bills-counted'), '\$200.00');
      expect(textOf(tester, 'caja-row-total-expected'), '\$205.00');
      expect(textOf(tester, 'caja-row-total-difference'), '\$0.00');
      expect(tester.getTopLeft(_key('caja-row-coins-expected')).dy,
          greaterThan(tester.getTopLeft(find.text('Dinero')).dy));
      // Bills differ while the money squares: say that it is fine.
      expect(_key('caja-bills-differ-note'), findsOneWidget);
    });

    testWidgets('no note when the money does not square or every bill matches', (tester) async {
      await _pump(tester,
          const CashBreakdownTable(expectedBills: {50: 2}, expectedCoins: 0, countedBills: {50: 1}, countedCoins: 0));
      expect(textOf(tester, 'caja-row-total-difference'), '-\$50.00');
      expect(_key('caja-bills-differ-note'), findsNothing);
      await _pump(tester,
          const CashBreakdownTable(expectedBills: {50: 2}, expectedCoins: 0, countedBills: {50: 2}, countedCoins: 0));
      expect(_key('caja-bills-differ-note'), findsNothing);
    });

    testWidgets('a negative quantity is explained', (tester) async {
      await _pump(tester, const CashBreakdownTable(expectedBills: {100: 1, 20: -2}, expectedCoins: 0));
      expect(textOf(tester, 'caja-row-20-expected'), '-2');
      expect(_key('caja-negative-note'), findsOneWidget);
    });
  });

  testWidgets('inventory: every number carries its label, unmoved products are short', (tester) async {
    await _pump(
        tester,
        InventoryMovementCard(
          session: CashSession(
              openedAt: DateTime(2026, 12, 22), openedBy: 'ana', inventoryStatus: InventoryStatus.recorded),
          lines: const [
            InventoryLine(productId: 'a', code: 'A', name: 'Arroz', unidadMedida: 'LB', initial: 5, sold: 1, current: 6),
            InventoryLine(productId: 'b', code: 'B', name: 'Boniato', unidadMedida: 'LB', initial: 8, current: 8),
          ],
        ));

    // Only the product with movement shows the detail.
    expect(find.text('Inicial'), findsOneWidget);
    expect(find.text('Vendido'), findsOneWidget);
    expect(find.text('Entradas/ajustes'), findsOneWidget);
    expect(textOf(tester, 'inventory-a-initial'), '5');
    expect(textOf(tester, 'inventory-a-adjustment'), '+2');
    expect(textOf(tester, 'inventory-a-current'), '6');
    expect(find.text('Sin movimiento'), findsOneWidget);
    expect(textOf(tester, 'inventory-b-current'), '8');
    expect(_key('inventory-b-sold'), findsNothing);
    // The unit is next to the quantity.
    expect(find.text('LB'), findsNWidgets(2));
  });
}
