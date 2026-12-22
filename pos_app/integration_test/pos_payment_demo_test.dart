// Slow, narrated walkthrough of where the payment method (Efectivo / Transferencia)
// is chosen during a sale. Meant to be watched on the real display.
//
//   cd pos_app && DISPLAY=:0 ~/flutter/bin/flutter test integration_test/pos_payment_demo_test.dart -d linux
//
// Optional env: QA_PAUSE_MS (default 3500), QA_SHOTS, QA_LOG.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:pos_offline/main.dart' as app;
import 'package:pos_offline/screens/payment_screen.dart';
import 'package:pos_offline/widgets/product_grid.dart';

import 'support/caja_helper.dart';

const serverUrl = 'http://localhost:9908/api';
final scratch = '${Directory.systemTemp.path}/pos-qa';
final shotsDir = Platform.environment['QA_SHOTS'] ?? '$scratch/shots-demo';
final logPath = Platform.environment['QA_LOG'] ?? '$scratch/qa-demo.log';
final pauseMs = int.tryParse(Platform.environment['QA_PAUSE_MS'] ?? '') ?? 3500;

void log(String msg) {
  final n = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final line = '${two(n.hour)}:${two(n.minute)}:${two(n.second)} $msg';
  // ignore: avoid_print
  print('QA| $line');
  File(logPath).writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Demo: where the payment method is chosen', (tester) async {
    Future<void> pause([int? ms]) async {
      final end = DateTime.now().add(Duration(milliseconds: ms ?? pauseMs));
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> mustSee(Finder f, String what) async {
      final end = DateTime.now().add(const Duration(seconds: 30));
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 100));
        if (f.evaluate().isNotEmpty) return;
      }
      log('BLOCKER could not find: $what');
      throw TestFailure('Not found: $what');
    }

    Future<void> tap(Finder f, String what) async {
      await mustSee(f, what);
      await tester.ensureVisible(f.first);
      await tester.pump();
      await tester.tap(f.first);
      await tester.pump(const Duration(milliseconds: 300));
    }

    var shotN = 0;
    Future<void> shot(String name) async {
      await tester.pump(const Duration(milliseconds: 200));
      final view = tester.binding.renderViews.first;
      final layer = view.debugLayer! as OffsetLayer;
      final bytes = await tester.runAsync(() async {
        final image = await layer.toImage(view.paintBounds);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return data!.buffer.asUint8List();
      });
      shotN++;
      final file = File(p.join(shotsDir, '${shotN.toString().padLeft(2, '0')}-$name.png'));
      file.writeAsBytesSync(bytes!);
      log('SHOT ${file.path}');
    }

    final searchField = find.byWidgetPredicate((w) =>
        w is TextField && w.decoration?.hintText == 'Buscar producto...');
    Finder inDialog(Finder f) => find.descendant(of: find.byType(AlertDialog), matching: f);
    Finder card(String name) => find.ancestor(of: find.text(name), matching: find.byType(ProductCard));

    Future<void> addToCart(String name, String qty) async {
      await tester.enterText(searchField, name.substring(0, 5));
      await pause(1200);
      await tap(card(name), 'card $name');
      await mustSee(find.byType(AlertDialog), 'add dialog');
      await tester.enterText(inDialog(find.widgetWithText(TextField, 'Cantidad')), qty);
      await pause(1500);
      await tap(inDialog(find.text('AGREGAR')), 'AGREGAR');
      await mustSee(find.text('VER CARRITO'), 'VER CARRITO');
      await tester.enterText(searchField, '');
      await pause();
    }

    Future<void> goToPayment(String tag) async {
      log('Abro el carrito (VER CARRITO)');
      await tap(find.text('VER CARRITO'), 'VER CARRITO');
      await pause();
      await shot('$tag-carrito');
      log('Toco COMPLETAR VENTA');
      await tap(find.text('COMPLETAR VENTA'), 'COMPLETAR VENTA');
      await mustSee(find.text('CONFIRMAR SALIDA'), 'checkout');
      await pause();
      await shot('$tag-confirmar-salida');
      log('Toco CONFIRMAR SALIDA -> se abre la pantalla "Cobro"');
      await tap(find.text('CONFIRMAR SALIDA'), 'CONFIRMAR SALIDA');
      await mustSee(find.byKey(const Key('payment-confirm')), 'payment screen');
      await pause();
    }

    // ---------------- clean state ----------------
    Directory(shotsDir).createSync(recursive: true);
    for (final f in Directory(shotsDir).listSync()) {
      f.deleteSync();
    }
    File(logPath).writeAsStringSync('');
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), 'pos_offline.db'));
    await const FlutterSecureStorage().deleteAll();

    app.main();
    await pause(1500);

    log('PASO 1. Login y almacén');
    await mustSee(find.text('INGRESAR'), 'login');
    await tester.enterText(find.widgetWithText(TextFormField, 'Usuario'), 'admin');
    await tester.enterText(find.widgetWithText(TextFormField, 'Contraseña'), 'admin123');
    await tap(find.text('Configurar servidor'), 'Configurar servidor');
    await tester.enterText(find.widgetWithText(TextFormField, 'URL del servidor'), serverUrl);
    await pause(1500);
    await tap(find.text('INGRESAR'), 'INGRESAR');
    await tap(find.text('ALMACEN CENTRAL'), 'ALMACEN CENTRAL');
    await openCaja(tester);
    await mustSee(find.byType(ProductCard), 'catalog');
    await pause();
    await shot('inicio-destino-poblacion');

    // ---------------- sale 1: cash ----------------
    log('PASO 2. Venta 1: 2 Harina de Maiz (\$50) pagada en EFECTIVO');
    await addToCart('Harina de Maiz', '2');
    await goToPayment('v1');
    await shot('v1-pantalla-cobro-efectivo');
    log('La pantalla "Cobro" tiene arriba dos opciones: Efectivo | Transferencia');
    log('Efectivo: cargo 1 billete de \$20 -> muestra Falta');
    await tap(find.byKey(const Key('bill-20-plus')), '+20');
    await pause();
    await shot('v1-efectivo-falta');
    log('Cargo 1 billete de \$50 -> recibido \$70, muestra Cambio \$20');
    await tap(find.byKey(const Key('bill-50-plus')), '+50');
    await pause();
    await shot('v1-efectivo-cambio');
    log('Toco CONFIRMAR COBRO: aparece "Entregue el vuelto" con \$20.00 y la sugerencia 1×20');
    await tap(find.byKey(const Key('payment-confirm')), 'CONFIRMAR COBRO');
    await mustSee(find.text('Entregue el vuelto'), 'change dialog');
    await pause();
    await shot('v1-efectivo-vuelto');
    log('Entrego el vuelto y toco VUELTO ENTREGADO');
    await tap(find.byKey(const Key('change-delivered')), 'VUELTO ENTREGADO');
    await mustSee(find.textContaining('Salida registrada correctamente'), 'sale saved');
    await pause();
    await shot('v1-venta-registrada');

    // ---------------- sale 2: transfer ----------------
    log('PASO 3. Venta 2: 1 Vinagre pagado por TRANSFERENCIA');
    await addToCart('Vinagre', '1');
    await goToPayment('v2');
    log('Toco la opción Transferencia');
    await tap(find.text('Transferencia'), 'Transferencia');
    await pause();
    await shot('v2-transferencia-sin-referencia');
    log('Escribo la referencia bancaria TRF-2026-001 y el importe transferido (igual al total)');
    await tester.enterText(find.byKey(const Key('payment-reference')), 'TRF-2026-001');
    await tester.enterText(find.byKey(const Key('payment-amount')),
        tester.widget<PaymentScreen>(find.byType(PaymentScreen)).total.toStringAsFixed(2));
    await pause();
    await shot('v2-transferencia-con-referencia');
    await tap(find.byKey(const Key('payment-confirm')), 'CONFIRMAR COBRO');
    await mustSee(find.textContaining('Salida registrada correctamente'), 'sale saved');
    await pause();

    // ---------------- report ----------------
    log('PASO 4. Reporte de ventas: Por forma de pago');
    await tap(find.descendant(
        of: find.byType(AppBar), matching: find.byType(PopupMenuButton<String>)), 'menu');
    await pause(1000);
    await tap(find.text('Reporte de ventas'), 'Reporte de ventas');
    await pause();
    await tester.scrollUntilVisible(find.text('Por forma de pago'), 300,
        scrollable: find.byType(Scrollable).first);
    await pause();
    await shot('reporte-por-forma-de-pago');
    log('=== DEMO TERMINADA ===');
  });
}
