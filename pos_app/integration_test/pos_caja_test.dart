// Daily caja on the real app: selling blocked, opening without a catalog and
// downloading it later, cash and transfer sales, inventory and closing. Requires the backend on localhost:9908 with the
// disposable QA Postgres (docker container `posqa-pg`); never a real PC.
//
//   flutter test integration_test/pos_caja_test.dart -d linux
//
// Optional env: QA_SHOTS (directory for PNG screenshots).
// It deletes the local POS database and stored session of this machine.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:pos_offline/database/database_service.dart';
import 'package:pos_offline/main.dart' as app;
import 'package:pos_offline/widgets/product_grid.dart';

import 'support/caja_helper.dart';

const serverUrl = 'http://localhost:9908/api';
const harina = 'Harina de Maiz'; // $25.00

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Daily caja: gate, opening, sales and closing', (tester) async {
    Future<void> pause([int ms = 600]) async {
      final end = DateTime.now().add(Duration(milliseconds: ms));
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> mustSee(Finder finder) async {
      final end = DateTime.now().add(const Duration(seconds: 30));
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 100));
        if (finder.evaluate().isNotEmpty) return;
      }
      throw TestFailure('Not found: $finder');
    }

    Future<void> tap(Finder finder) async {
      await mustSee(finder);
      await tester.ensureVisible(finder.first);
      await tester.pump();
      await tester.tap(finder.first);
      await pause();
    }

    Future<void> shot(String name) async {
      final dir = Platform.environment['QA_SHOTS'];
      if (dir == null) return;
      await pause();
      final view = tester.binding.renderViews.first;
      final layer = view.debugLayer! as OffsetLayer;
      final bytes = await tester.runAsync(() async {
        final image = await layer.toImage(view.paintBounds);
        return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      });
      File(p.join(dir, '$name.png')).writeAsBytesSync(bytes!);
    }

    String text(String key) => tester.widget<Text>(find.byKey(Key(key))).data!;

    Future<void> addHarina(String quantity) async {
      await tap(find.ancestor(of: find.text(harina), matching: find.byType(ProductCard)));
      await tester.enterText(find.widgetWithText(TextField, 'Cantidad'), quantity);
      await tap(find.text('AGREGAR'));
    }

    Future<void> toCheckout() async {
      await tap(find.text('VER CARRITO'));
      await tap(find.text('COMPLETAR VENTA'));
      await mustSee(find.text('CONFIRMAR SALIDA'));
      ScaffoldMessenger.of(tester.element(find.text('CONFIRMAR SALIDA'))).clearSnackBars();
      await pause();
      await tap(find.text('CONFIRMAR SALIDA'));
    }

    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.deleteDatabase(p.join(await databaseFactory.getDatabasesPath(), 'pos_offline.db'));
    await const FlutterSecureStorage().deleteAll();

    app.main();
    await mustSee(find.text('INGRESAR'));
    await tester.enterText(find.widgetWithText(TextFormField, 'Usuario'), 'admin');
    await tester.enterText(find.widgetWithText(TextFormField, 'Contraseña'), 'admin123');
    await tap(find.text('Configurar servidor'));
    await tester.enterText(find.widgetWithText(TextFormField, 'URL del servidor'), serverUrl);
    await tap(find.text('INGRESAR'));
    await tap(find.text('ALMACEN CENTRAL'));
    await mustSee(find.text('Abra la caja para comenzar a vender'));
    expect(find.byType(ProductCard), findsNothing);
    await shot('1-bloqueado');

    // Opened without a catalog (as when the first download failed).
    await DatabaseService().clearCatalog();
    await tapKey(tester, 'caja-blocked-go');
    await mustSee(find.byKey(const Key('inventory-not-downloaded')));
    await countBills(tester, 'open', {20: 5, 50: 1});
    await shot('2-apertura');
    await tapKey(tester, 'caja-open-confirm');
    await tapKey(tester, 'caja-open-accept');
    await mustSee(find.byKey(const Key('inventory-pending')));
    await tapKey(tester, 'inventory-download');
    final harinaId = await () async {
      final end = DateTime.now().add(const Duration(seconds: 30));
      while (DateTime.now().isBefore(end)) {
        await pause();
        final found = (await DatabaseService().getProducts()).where((p) => p.name == harina);
        if (found.isNotEmpty) return found.first.id;
      }
      throw TestFailure('Catalog not downloaded');
    }();
    await mustSee(find.byKey(Key('inventory-$harinaId-initial')));
    final initial = double.parse(text('inventory-$harinaId-initial'));
    await tap(find.byType(BackButton));
    await mustSee(find.byType(ProductCard));

    // The almacén cannot change now.
    await tap(find.byType(PopupMenuButton<String>));
    await tap(find.text('Cambiar almacén'));
    await mustSee(find.text('Cierre la caja antes de cambiar el almacén.'));
    await tap(find.text('CANCELAR'));

    // Cash sale of $50.
    await tester.enterText(find.widgetWithText(TextField, 'Buscar producto...'), 'Harina');
    await pause();
    await addHarina('2');
    await toCheckout();
    await tapKey(tester, 'bill-100-plus');
    await tapKey(tester, 'payment-confirm');
    expect(text('change-suggest-50-count'), '× 1');
    await shot('3-vuelto');
    await tapKey(tester, 'change-delivered');
    await mustSee(find.textContaining('Caja abierta'));

    // Transfer of $25: not in the drawer.
    await addHarina('1');
    await toCheckout();
    await tap(find.text('Transferencia'));
    await tester.enterText(find.byKey(const Key('payment-reference')), 'CAJA-0001');
    await tester.enterText(find.byKey(const Key('payment-amount')), '25');
    await pause();
    await tapKey(tester, 'payment-confirm');
    await mustSee(find.textContaining('Caja abierta'));

    // Opening 150 + 50 in cash.
    await tapKey(tester, 'caja-status');
    await mustSee(find.byKey(const Key('caja-close-start')));
    expect(text('caja-opening-total'), '\$150.00');
    expect(text('caja-cash-sales'), '\$50.00');
    expect(text('caja-transfer-sales'), '\$25.00');
    expect(text('caja-expected-total'), '\$200.00');
    expect(text('caja-row-100-expected'), '1');
    expect(text('caja-row-20-expected'), '5');
    expect(text('inventory-$harinaId-sold'), '3');
    expect(text('inventory-$harinaId-adjustment'), '0');
    expect(double.parse(text('inventory-$harinaId-current')), initial - 3);

    await shot('4-caja-abierta');
    await tapKey(tester, 'caja-close-start');
    await countBills(tester, 'close', {20: 5});
    expect(text('caja-result'), 'Faltante \$100.00');
    await shot('5-faltante');
    await countBills(tester, 'close', {100: 1});
    expect(text('caja-result'), 'Cuadra');
    await shot('6-cuadra');
    await tapKey(tester, 'caja-close-confirm');
    await tapKey(tester, 'caja-close-accept');
    await mustSee(find.text('Detalle del cierre'));
    await shot('7-detalle');

    final closed = (await DatabaseService().getClosedCashSessions()).single;
    expect(closed.difference, 0);
    expect(closed.salesCount, 2);
    final line = (await DatabaseService().getSessionInventory(closed.id))!
        .singleWhere((l) => l.productId == harinaId);
    expect((line.initial, line.sold, line.adjustment, line.current), (initial, 3.0, 0.0, initial - 3));
    expect(await DatabaseService().getOpenCashSession(), isNull);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
