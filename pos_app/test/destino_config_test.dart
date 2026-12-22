import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_offline/config/destinos_config.dart';
import 'package:pos_offline/models/models.dart';
import 'package:pos_offline/providers/cart_provider.dart';
import 'package:pos_offline/widgets/destino_selector_dialog.dart';

final Set<DestinoSalida> _all = DestinoSalida.values.toSet();

Product _product() => Product(
      id: 'a1',
      code: 'A1',
      name: 'Arroz',
      price: 10,
      priceTrabajador: 6,
      priceComedor: 8,
      stock: 100,
      fincaProductoId: 'fp-1',
      almacenFincaProductoId: 'a1',
    );

Future<DestinoSalida?> _pick(WidgetTester tester, Set<DestinoSalida> enabled, String label) async {
  DestinoSalida? picked;
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: ElevatedButton(
          onPressed: () async => picked = await showDialog<DestinoSalida>(
            context: context,
            builder: (_) => DestinoSelectorDialog(
              current: DestinoSalida.poblacion,
              isEnabled: enabled.contains,
            ),
          ),
          child: const Text('abrir'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('abrir'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label), warnIfMissed: false);
  await tester.pumpAndSettle();
  return picked;
}

void main() {
  test('only Población is enabled and it is the default', () {
    expect(enabledDestinos, {DestinoSalida.poblacion});
    expect(defaultDestino, DestinoSalida.poblacion);
    expect(CartProvider().destino, DestinoSalida.poblacion);
  });

  test('a disabled destino cannot be selected', () {
    final cart = CartProvider()..addProduct(_product());

    expect(cart.isDestinoEnabled(DestinoSalida.trabajadores), isFalse);
    expect(cart.setDestino(DestinoSalida.trabajadores), isFalse);
    expect(cart.setDestino(DestinoSalida.comedor), isFalse);
    expect(cart.destino, DestinoSalida.poblacion);
    expect(cart.items.single.price, 10);
  });

  test('a persisted disabled destino falls back to Población', () {
    expect(resolveDestino(DestinoSalida.trabajadores), DestinoSalida.poblacion);
    expect(resolveDestino(null), DestinoSalida.poblacion);
    expect(CartProvider(initialDestino: DestinoSalida.comedor).destino, DestinoSalida.poblacion);
  });

  test('with every destino enabled the old behaviour still works', () {
    final cart = CartProvider(enabledDestinos: _all, initialDestino: DestinoSalida.comedor);
    expect(cart.destino, DestinoSalida.comedor);
    expect(resolveDestino(DestinoSalida.trabajadores, enabled: _all), DestinoSalida.trabajadores);

    cart.addProduct(_product());
    expect(cart.items.single.price, 8);
    expect(cart.setDestino(DestinoSalida.trabajadores), isTrue);
    expect(cart.destino, DestinoSalida.trabajadores);
    expect(cart.items.single.price, 6);
  });

  testWidgets('selector shows disabled destinos as "No disponible" and ignores taps', (tester) async {
    final picked = await _pick(tester, enabledDestinos, 'Trabajadores');

    expect(picked, isNull);
    expect(find.text('Trabajadores'), findsOneWidget); // dialog still open
    expect(find.text('No disponible'), findsNWidgets(DestinoSalida.values.length - 1));
    final tile = tester.widget<ListTile>(find.widgetWithText(ListTile, 'Comedor'));
    expect(tile.enabled, isFalse);
  });

  testWidgets('selector picks an enabled destino', (tester) async {
    expect(await _pick(tester, enabledDestinos, 'Población'), DestinoSalida.poblacion);
  });

  testWidgets('selector with every destino enabled allows Trabajadores', (tester) async {
    expect(await _pick(tester, _all, 'Trabajadores'), DestinoSalida.trabajadores);
    expect(find.text('No disponible'), findsNothing);
  });
}
