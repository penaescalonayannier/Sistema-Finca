import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_offline/models/models.dart';
import 'package:pos_offline/screens/payment_screen.dart';

/// Opens the payment screen from a button and records what it returns.
Future<List<Cobro?>> _open(WidgetTester tester, double total, {bool recordChangeBills = false, CashCount? drawer}) async {
  final results = <Cobro?>[];
  tester.view.physicalSize = const Size(1080, 2280); // phone, 3x
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: ElevatedButton(
          onPressed: () async => results.add(await Navigator.of(context)
              .push<Cobro>(MaterialPageRoute(
                  builder: (_) => PaymentScreen(total: total, recordChangeBills: recordChangeBills, drawer: drawer)))),
          child: const Text('abrir'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('abrir'));
  await tester.pumpAndSettle();
  return results;
}

String _value(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(Key(key))).data!;

Future<void> _tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.tap(find.byKey(Key(key)));
  await tester.pump();
}

bool _confirmEnabled(WidgetTester tester) =>
    tester.widget<ElevatedButton>(find.byKey(const Key('payment-confirm'))).onPressed != null;

void main() {
  testWidgets('cash with change: no grid, the cashier confirms the change was handed back',
      (tester) async {
    final results = await _open(tester, 130);

    await _tapKey(tester, 'bill-100-plus');
    await _tapKey(tester, 'bill-50-plus');
    expect(_value(tester, 'payment-change'), '\$20.00');
    expect(find.text('Vuelto entregado'), findsNothing);
    expect(find.byKey(const Key('change-20-plus')), findsNothing);
    expect(_value(tester, 'change-required'), '\$20.00');
    expect(_confirmEnabled(tester), isTrue);

    await tester.tap(find.byKey(const Key('payment-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('Entregue el vuelto'), findsOneWidget);
    expect(find.byKey(const Key('change-dialog-amount')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('change-dialog-amount'))).data, '\$20.00');
    expect(find.byKey(const Key('change-suggest-20')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('change-suggest-20-count'))).data, '× 1');
    expect(find.byKey(const Key('change-suggest-coins')), findsNothing);

    // Going back keeps the payment screen open and nothing is returned.
    await tester.tap(find.text('VOLVER'));
    await tester.pumpAndSettle();
    expect(results, isEmpty);
    expect(find.byKey(const Key('payment-confirm')), findsOneWidget);

    await tester.tap(find.byKey(const Key('payment-confirm')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('change-delivered')));
    await tester.pumpAndSettle();

    final cobro = results.single!;
    expect(cobro.recibido, 150);
    expect(cobro.cambio, 20);
    expect(cobro.desglose, {100: 1, 50: 1});
    expect(cobro.desgloseVuelto, isNull);
  });

  testWidgets('change dialog lists the bills one per row, largest first, then the coins',
      (tester) async {
    await _open(tester, 14.67);

    await _tapKey(tester, 'bill-200-plus');
    await tester.tap(find.byKey(const Key('payment-confirm')));
    await tester.pumpAndSettle();

    expect(tester.widget<Text>(find.byKey(const Key('change-dialog-amount'))).data, '\$185.33');
    const expected = {100: '× 1', 50: '× 1', 20: '× 1', 10: '× 1', 5: '× 1'};
    var lastTop = -1.0;
    for (final entry in expected.entries) {
      final row = find.byKey(Key('change-suggest-${entry.key}'));
      expect(row, findsOneWidget);
      expect(tester.widget<Text>(find.byKey(Key('change-suggest-${entry.key}-count'))).data, entry.value);
      final top = tester.getTopLeft(row).dy;
      expect(top, greaterThan(lastTop), reason: 'rows are stacked, largest bill first');
      lastTop = top;
    }
    final coins = find.byKey(const Key('change-suggest-coins'));
    expect(tester.getTopLeft(coins).dy, greaterThan(lastTop));
    expect(tester.widget<Text>(find.byKey(const Key('change-suggest-coins-amount'))).data, '\$0.33');
  });

  testWidgets('cash with exact amount confirms without asking about change', (tester) async {
    final results = await _open(tester, 50);

    await _tapKey(tester, 'bill-50-plus');
    await tester.tap(find.byKey(const Key('payment-confirm')));
    await tester.pumpAndSettle();

    expect(find.text('Entregue el vuelto'), findsNothing);
    expect(results.single!.cambio, 0);
  });

  testWidgets('cash with coins-only change still asks to hand it back', (tester) async {
    final results = await _open(tester, 133.33);

    await _tapKey(tester, 'bill-100-plus');
    await _tapKey(tester, 'bill-20-plus');
    await _tapKey(tester, 'bill-10-plus');
    await _tapKey(tester, 'bill-5-plus');
    await tester.tap(find.byKey(const Key('payment-confirm')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('change-dialog-amount'))).data, '\$1.67');
    expect(find.byKey(const Key('change-suggest-5')), findsNothing);
    expect(tester.widget<Text>(find.byKey(const Key('change-suggest-coins-amount'))).data, '\$1.67');

    await tester.tap(find.byKey(const Key('change-delivered')));
    await tester.pumpAndSettle();
    expect(results.single!.cambio, closeTo(1.67, 1e-9));
  });

  testWidgets('transfer: confirm disabled until the reference is valid', (tester) async {
    final results = await _open(tester, 120);
    await tester.tap(find.text('Transferencia'));
    await tester.pumpAndSettle();

    expect(find.text('Código de referencia bancaria'), findsOneWidget);
    expect(_confirmEnabled(tester), isFalse);

    await tester.enterText(find.byKey(const Key('payment-reference')), 'AB1');
    await tester.pump();
    expect(_confirmEnabled(tester), isFalse);

    await tester.enterText(find.byKey(const Key('payment-reference')), ' AB-1234 ');
    await tester.pump();
    expect(_confirmEnabled(tester), isFalse); // amount still missing

    await tester.enterText(find.byKey(const Key('payment-amount')), '120,01');
    await tester.pump();
    expect(find.text('El importe excede el total a cobrar'), findsOneWidget);
    expect(_confirmEnabled(tester), isFalse);

    await tester.enterText(find.byKey(const Key('payment-amount')), '119.99');
    await tester.pump();
    expect(find.text('El importe es menor que el total a cobrar'), findsOneWidget);
    expect(_confirmEnabled(tester), isFalse);

    await tester.enterText(find.byKey(const Key('payment-amount')), '120');
    await tester.pump();
    expect(find.text('El importe excede el total a cobrar'), findsNothing);
    expect(find.text('El importe es menor que el total a cobrar'), findsNothing);
    expect(_confirmEnabled(tester), isTrue);

    await tester.enterText(find.byKey(const Key('payment-reference')), 'AB');
    await tester.pump();
    expect(_confirmEnabled(tester), isFalse); // amount valid, reference not

    await tester.enterText(find.byKey(const Key('payment-reference')), 'AB-1234');
    await tester.pump();
    expect(_confirmEnabled(tester), isTrue);

    await tester.tap(find.byKey(const Key('payment-confirm')));
    await tester.pumpAndSettle();

    final cobro = results.single!;
    expect(cobro.formaPago, FormaPago.transferencia);
    expect(cobro.referencia, 'AB-1234');
    expect(cobro.total, 120);
    expect(cobro.recibido, 120);
    expect(cobro.cambio, 0);
  });

  testWidgets('cash: shows Falta, then Cambio, and returns the breakdown', (tester) async {
    final results = await _open(tester, 130, recordChangeBills: true);

    expect(find.text('Total a cobrar'), findsOneWidget);
    expect(find.text('Falta'), findsOneWidget);
    expect(find.text('\$130.00'), findsWidgets);
    expect(_confirmEnabled(tester), isFalse);

    await tester.tap(find.byKey(const Key('bill-100-plus')));
    await tester.pump();
    expect(find.text('Falta'), findsOneWidget);
    expect(find.text('\$30.00'), findsOneWidget);
    expect(find.byKey(const Key('bill-100-subtotal')), findsOneWidget);
    expect(_confirmEnabled(tester), isFalse);

    expect(find.text('Vuelto entregado'), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('bill-50-plus')));
    await tester.tap(find.byKey(const Key('bill-50-plus')));
    await tester.pump();
    expect(find.text('Cambio'), findsOneWidget);
    expect(find.text('Falta'), findsNothing);
    expect(_value(tester, 'payment-change'), '\$20.00');
    expect(_value(tester, 'payment-received'), '\$150.00');

    // Change of 20 must be handed back before confirming.
    expect(find.text('Vuelto entregado'), findsOneWidget);
    expect(_value(tester, 'change-required'), '\$20.00');
    expect(_value(tester, 'change-registered'), '\$0.00');
    expect(find.text('Falta entregar'), findsOneWidget);
    expect(_confirmEnabled(tester), isFalse);

    await _tapKey(tester, 'change-50-plus');
    expect(find.text('Vuelto excede en'), findsOneWidget);
    expect(_value(tester, 'change-difference'), '\$30.00');
    expect(_confirmEnabled(tester), isFalse);

    await _tapKey(tester, 'change-50-minus');
    await _tapKey(tester, 'change-10-plus');
    await _tapKey(tester, 'change-10-plus');
    expect(_value(tester, 'change-registered'), '\$20.00');
    expect(find.text('Falta entregar'), findsNothing);
    expect(find.text('Vuelto excede en'), findsNothing);
    expect(_confirmEnabled(tester), isTrue);

    await tester.tap(find.byKey(const Key('payment-confirm')));
    await tester.pumpAndSettle();

    final cobro = results.single!;
    expect(cobro.formaPago, FormaPago.efectivo);
    expect(cobro.recibido, 150);
    expect(cobro.cambio, 20);
    expect(cobro.desglose, {50: 1, 100: 1});
    expect(cobro.desgloseVuelto, {10: 2});
  });

  testWidgets('cash: the change section hides and clears when there is no change', (tester) async {
    await _open(tester, 50, recordChangeBills: true);

    await _tapKey(tester, 'bill-100-plus');
    expect(find.text('Vuelto entregado'), findsOneWidget);
    await _tapKey(tester, 'change-50-plus');
    expect(_confirmEnabled(tester), isTrue);

    // Different bills received: change counts are kept and re-validated.
    await _tapKey(tester, 'bill-20-plus');
    expect(_value(tester, 'change-required'), '\$70.00');
    expect(_value(tester, 'change-registered'), '\$50.00');
    expect(_confirmEnabled(tester), isFalse);

    await _tapKey(tester, 'bill-100-minus');
    await _tapKey(tester, 'bill-20-minus');
    await _tapKey(tester, 'bill-50-plus');
    expect(find.text('Vuelto entregado'), findsNothing);
    expect(_confirmEnabled(tester), isTrue);

    await _tapKey(tester, 'bill-50-plus');
    expect(_value(tester, 'change-registered'), '\$0.00'); // cleared when hidden
  });

  testWidgets('cash: cents of the change are shown as coins', (tester) async {
    await _open(tester, 133.33, recordChangeBills: true);

    await _tapKey(tester, 'bill-100-plus');
    await _tapKey(tester, 'bill-20-plus');
    await _tapKey(tester, 'bill-20-plus');
    expect(_value(tester, 'payment-change'), '\$6.67');
    expect(_value(tester, 'change-required'), '\$5.00');
    expect(_value(tester, 'change-remainder'), '\$1.67');
    expect(find.text('Resto en monedas/no entregable'), findsOneWidget);
    expect(_confirmEnabled(tester), isFalse);

    await _tapKey(tester, 'change-5-plus');
    expect(_confirmEnabled(tester), isTrue);
  });

  testWidgets('cash: change below the smallest bill hides the change grid', (tester) async {
    await _open(tester, 133.33, recordChangeBills: true);

    await _tapKey(tester, 'bill-100-plus');
    await _tapKey(tester, 'bill-20-plus');
    await _tapKey(tester, 'bill-10-plus');
    await _tapKey(tester, 'bill-5-plus');
    expect(_value(tester, 'payment-change'), '\$1.67');
    expect(_value(tester, 'change-remainder'), '\$1.67');
    expect(find.text('Vuelto entregado'), findsNothing);
    expect(find.byKey(const Key('change-5-plus')), findsNothing);
    expect(_confirmEnabled(tester), isTrue);
  });

  testWidgets('cash: the change count dialog behaves like the bills one', (tester) async {
    await _open(tester, 30, recordChangeBills: true);
    await _tapKey(tester, 'bill-50-plus');

    await tester.ensureVisible(find.byKey(const Key('change-20-count')));
    await tester.tap(find.byKey(const Key('change-20-count')));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byKey(const Key('bill-count-input')));
    expect(field.controller!.text, isEmpty);
    expect(field.autofocus, isTrue);
    await tester.enterText(find.byKey(const Key('bill-count-input')), '1');
    await tester.tap(find.text('Aceptar'));
    await tester.pumpAndSettle();

    expect(_value(tester, 'change-registered'), '\$20.00');
    expect(find.byKey(const Key('change-20-subtotal')), findsOneWidget);
    expect(_confirmEnabled(tester), isTrue);
  });

  testWidgets('cash: a count can be typed and Limpiar resets it', (tester) async {
    await _open(tester, 50, recordChangeBills: true);

    await tester.ensureVisible(find.byKey(const Key('bill-20-count')));
    await tester.tap(find.byKey(const Key('bill-20-count')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('bill-count-input')), '3');
    await tester.tap(find.text('Aceptar'));
    await tester.pumpAndSettle();

    expect(find.text('Cambio'), findsOneWidget);
    expect(_value(tester, 'payment-change'), '\$10.00');
    expect(_confirmEnabled(tester), isFalse); // change not handed back yet

    await _tapKey(tester, 'change-10-plus');
    expect(_confirmEnabled(tester), isTrue);

    await tester.ensureVisible(find.text('Limpiar'));
    await tester.tap(find.text('Limpiar'));
    await tester.pump();
    expect(find.text('Falta'), findsOneWidget);
    expect(find.text('Vuelto entregado'), findsNothing);
    expect(_confirmEnabled(tester), isFalse);

    // Both grids were cleared: the same bills again show no change registered.
    await _tapKey(tester, 'bill-20-plus');
    await _tapKey(tester, 'bill-20-plus');
    await _tapKey(tester, 'bill-20-plus');
    expect(_value(tester, 'change-registered'), '\$0.00');
  });

  testWidgets('cancel returns no cobro', (tester) async {
    final results = await _open(tester, 10);

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(results.single, isNull);
  });

  testWidgets('count dialog opens empty for 0 and focused, so typing starts right away', (tester) async {
    await _open(tester, 50);

    await tester.ensureVisible(find.byKey(const Key('bill-20-count')));
    await tester.tap(find.byKey(const Key('bill-20-count')));
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(find.byKey(const Key('bill-count-input')));
    expect(field.controller!.text, isEmpty);
    expect(field.autofocus, isTrue);
    expect(field.focusNode?.hasFocus ?? tester.testTextInput.hasAnyClients, isTrue);

    // Empty input on confirm means 0.
    await tester.tap(find.text('Aceptar'));
    await tester.pumpAndSettle();
    expect(find.text('Falta'), findsOneWidget);
  });

  testWidgets('count dialog preselects a count above 0 so typing replaces it', (tester) async {
    await _open(tester, 50);
    await tester.ensureVisible(find.byKey(const Key('bill-20-plus')));
    await tester.tap(find.byKey(const Key('bill-20-plus')));
    await tester.tap(find.byKey(const Key('bill-20-plus')));
    await tester.pump();

    await tester.tap(find.byKey(const Key('bill-20-count')));
    await tester.pumpAndSettle();

    final controller = tester.widget<TextField>(find.byKey(const Key('bill-count-input'))).controller!;
    expect(controller.text, '2');
    expect(controller.selection, const TextSelection(baseOffset: 0, extentOffset: 1));

    await tester.enterText(find.byKey(const Key('bill-count-input')), '');
    await tester.tap(find.text('Aceptar'));
    await tester.pumpAndSettle();
    expect(find.text('Falta'), findsOneWidget);
    expect(find.text('\$50.00'), findsWidgets);
  });

  group('with the drawer', () {
    testWidgets('suggests available bills and records them as handed back', (tester) async {
      final results = await _open(tester, 40, drawer: const CashCount({50: 1, 20: 3}));
      await _tapKey(tester, 'bill-100-plus');
      await tester.tap(find.byKey(const Key('payment-confirm')));
      await tester.pumpAndSettle();
      expect(_value(tester, 'change-suggest-20-count'), '× 3');
      expect(find.byKey(const Key('change-not-enough-bills')), findsNothing);
      await tester.tap(find.byKey(const Key('change-delivered')));
      await tester.pumpAndSettle();
      expect(results.single!.desgloseVuelto, {20: 3});
    });

    testWidgets('the bills just received can be used as change', (tester) async {
      final results = await _open(tester, 40, drawer: const CashCount());
      await _tapKey(tester, 'bill-50-plus');
      await _tapKey(tester, 'bill-10-plus');
      await tester.tap(find.byKey(const Key('payment-confirm')));
      await tester.pumpAndSettle();
      // 20 of change: the drawer only has 50 + 10.
      expect(find.byKey(const Key('change-not-enough-bills')), findsOneWidget);
      await tester.tap(find.text('VOLVER'));
      await tester.pumpAndSettle();
      await _tapKey(tester, 'bill-10-plus');
      await _tapKey(tester, 'bill-10-plus');
      await tester.tap(find.byKey(const Key('payment-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('change-not-enough-bills')), findsOneWidget); // 40 of change
      await tester.tap(find.text('VOLVER'));
      await tester.pumpAndSettle();
      await _tapKey(tester, 'bill-10-plus');
      await tester.tap(find.byKey(const Key('payment-confirm')));
      await tester.pumpAndSettle();
      expect(_value(tester, 'change-suggest-50-count'), '× 1');
      await tester.tap(find.byKey(const Key('change-delivered')));
      await tester.pumpAndSettle();
      expect(results.single!.desgloseVuelto, {50: 1});
    });

    testWidgets('impossible change warns, shows the usual breakdown and records nothing', (tester) async {
      final results = await _open(tester, 50, drawer: const CashCount());
      await _tapKey(tester, 'bill-100-plus');
      await tester.tap(find.byKey(const Key('payment-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('change-not-enough-bills')), findsOneWidget);
      expect(_value(tester, 'change-suggest-50-count'), '× 1');
      await tester.tap(find.byKey(const Key('change-delivered')));
      await tester.pumpAndSettle();
      expect(results.single!.cambio, 50);
      expect(results.single!.desgloseVuelto, isNull);
    });

    testWidgets('change in coins only records no bills and gives no warning', (tester) async {
      final results = await _open(tester, 18.5, drawer: const CashCount());
      await _tapKey(tester, 'bill-20-plus');
      await tester.tap(find.byKey(const Key('payment-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('change-not-enough-bills')), findsNothing);
      await tester.tap(find.byKey(const Key('change-delivered')));
      await tester.pumpAndSettle();
      expect(results.single!.desgloseVuelto, isNull);
    });
  });
}
