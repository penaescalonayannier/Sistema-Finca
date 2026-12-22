import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_offline/models/models.dart';
import 'package:pos_offline/widgets/inventory_summary.dart';

final _session = CashSession(
    openedAt: DateTime(2026, 12, 22), openedBy: 'ana', inventoryStatus: InventoryStatus.recorded);

InventoryLine _line(String id, {double initial = 0, double sold = 0, double current = 0}) =>
    InventoryLine(productId: id, code: id, name: id, initial: initial, sold: sold, current: current);

Future<void> _pump(WidgetTester tester, List<InventoryLine> lines) => tester.pumpWidget(MaterialApp(
    home: Scaffold(body: SingleChildScrollView(child: InventoryMovementCard(session: _session, lines: lines)))));

double _top(WidgetTester tester, String key) => tester.getTopLeft(find.byKey(Key(key))).dy;

void main() {
  testWidgets('products are split by their current stock', (tester) async {
    await _pump(tester, [
      _line('agotado', initial: 3, sold: 3),
      _line('arroz', initial: 5, sold: 1, current: 4),
      _line('vacio'),
    ]);

    expect(find.text('Con existencias (1)'), findsOneWidget);
    expect(find.text('Sin existencias (2)'), findsOneWidget);
    final noStock = _top(tester, 'inventory-no-stock-title');
    expect(_top(tester, 'inventory-arroz-current'), lessThan(noStock));
    // Sold out during the day: listed without stock, keeping its movement.
    expect(_top(tester, 'inventory-agotado-sold'), greaterThan(noStock));
    expect(tester.widget<Text>(find.byKey(const Key('inventory-agotado-sold'))).data, '3');
    expect(_top(tester, 'inventory-vacio-current'), greaterThan(noStock));
  });

  testWidgets('a section without products is not shown', (tester) async {
    await _pump(tester, [_line('arroz', current: 4)]);
    expect(find.text('Con existencias (1)'), findsOneWidget);
    expect(find.byKey(const Key('inventory-no-stock-title')), findsNothing);
  });
}
