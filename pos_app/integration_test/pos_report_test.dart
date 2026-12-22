// End-to-end QA of the sales report screen against the real backend and the disposable
// QA Postgres (docker container `posqa-pg`).
//
// Run (on the real display):
//   cd pos_app && DISPLAY=:0 ~/flutter/bin/flutter test integration_test/pos_report_test.dart -d linux
//
// Optional env: QA_LOG, QA_PAUSE_MS, QA_SHOTS (see pos_poblacion_test.dart).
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
import 'package:pos_offline/screens/payment_screen.dart';
import 'package:pos_offline/models/models.dart';
import 'package:pos_offline/widgets/product_grid.dart';

import 'support/caja_helper.dart';

const serverUrl = 'http://localhost:9908/api';

final logPath = Platform.environment['QA_LOG'] ??
    '${Directory.systemTemp.path}/pos-qa/qa-report.log';
final shotsDir = Platform.environment['QA_SHOTS'] ??
    '${Directory.systemTemp.path}/pos-qa/shots-report';
final pauseMs = int.tryParse(Platform.environment['QA_PAUSE_MS'] ?? '') ?? 2000;

final failures = <String>[];

void log(String msg) {
  final n = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final line = '${two(n.hour)}:${two(n.minute)}:${two(n.second)} $msg';
  // ignore: avoid_print
  print('QA| $line');
  File(logPath).writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
}

void check(String what, bool ok, [String evidence = '']) {
  if (!ok) failures.add(what);
  log('${ok ? 'PASS' : 'FAIL'} $what${evidence.isEmpty ? '' : ' | $evidence'}');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('POS sales report with date range', (tester) async {
    Future<void> pause([int? ms]) async {
      final end = DateTime.now().add(Duration(milliseconds: ms ?? pauseMs));
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<bool> pumpUntil(Finder f, {int seconds = 30}) async {
      final end = DateTime.now().add(Duration(seconds: seconds));
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 100));
        if (f.evaluate().isNotEmpty) return true;
      }
      return false;
    }

    Future<void> mustSee(Finder f, String what, {int seconds = 30}) async {
      if (!await pumpUntil(f, seconds: seconds)) {
        log('BLOCKER could not find: $what');
        throw TestFailure('Not found: $what');
      }
    }

    Future<void> tap(Finder f, String what) async {
      await mustSee(f, what);
      await tester.ensureVisible(f.first);
      await tester.pump();
      await tester.tap(f.first);
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> shot(String name) async {
      await tester.pump(const Duration(milliseconds: 200));
      final view = tester.binding.renderViews.first;
      final layer = view.debugLayer! as OffsetLayer;
      final bytes = await tester.runAsync(() async {
        final image = await layer.toImage(view.paintBounds);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return data!.buffer.asUint8List();
      });
      final file = File(p.join(shotsDir, '$name.png'));
      file.writeAsBytesSync(bytes!);
      log('SHOT ${file.path}');
    }

    final searchField = find.byWidgetPredicate((w) =>
        w is TextField && w.decoration?.hintText == 'Buscar producto...');
    Finder inDialog(Finder f) => find.descendant(of: find.byType(AlertDialog), matching: f);
    Finder card(String name) => find.ancestor(of: find.text(name), matching: find.byType(ProductCard));
    bool sees(Finder f) => f.evaluate().isNotEmpty;

    Future<void> addToCart(String name, String qty, {String? worker}) async {
      await tester.enterText(searchField, name.substring(0, 5));
      await tester.pump(const Duration(milliseconds: 300));
      await tap(card(name), 'card $name');
      await mustSee(find.byType(AlertDialog), 'add dialog');
      await tester.enterText(inDialog(find.widgetWithText(TextField, 'Cantidad')), qty);
      if (worker != null) {
        await tap(find.byType(DropdownButtonFormField<Trabajador>), 'worker dropdown');
        await pause(600);
        await tap(find.text(worker).last, 'worker $worker');
      }
      await pause(600);
      await tap(inDialog(find.text('AGREGAR')), 'AGREGAR');
      await pumpUntil(find.text('VER CARRITO'), seconds: 5);
      await tester.enterText(searchField, '');
    }

    Future<void> checkout(String reference) async {
      await tap(find.text('VER CARRITO'), 'VER CARRITO');
      await pause(600);
      await tap(find.text('COMPLETAR VENTA'), 'COMPLETAR VENTA');
      await mustSee(find.text('CONFIRMAR SALIDA'), 'checkout');
      await pause(600);
      await tap(find.text('CONFIRMAR SALIDA'), 'CONFIRMAR SALIDA');
      // Población checkouts are paid on the payment screen (cobro).
      await mustSee(find.byKey(const Key('payment-confirm')), 'payment screen');
      await tap(find.text('Transferencia'), 'Transferencia');
      await tester.enterText(find.byKey(const Key('payment-reference')), reference);
      await tester.enterText(find.byKey(const Key('payment-amount')),
          tester.widget<PaymentScreen>(find.byType(PaymentScreen)).total.toStringAsFixed(2));
      await pause(600);
      await tap(find.byKey(const Key('payment-confirm')), 'CONFIRMAR COBRO');
      await mustSee(find.textContaining('Salida registrada correctamente'), 'sale saved');
      await pause();
    }

    Future<void> openReport() async {
      await tap(find.descendant(
          of: find.byType(AppBar), matching: find.byType(PopupMenuButton<String>)), 'overflow menu');
      await pause(600);
      await tap(find.text('Reporte de ventas'), 'Reporte de ventas');
      await mustSee(find.descendant(of: find.byType(AppBar), matching: find.text('Reporte de ventas')), 'report screen');
      await pause();
    }

    // ---------------- clean state ----------------
    Directory(shotsDir).createSync(recursive: true);
    for (final f in Directory(shotsDir).listSync()) {
      f.deleteSync();
    }
    File(logPath).writeAsStringSync('');
    log('=== Sales report run start ===');
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), 'pos_offline.db'));
    await const FlutterSecureStorage().deleteAll();

    app.main();
    await pause(1500);

    // ---------------- login + almacen ----------------
    log('STEP 1. Login and almacen');
    await mustSee(find.text('INGRESAR'), 'login screen');
    await tester.enterText(find.widgetWithText(TextFormField, 'Usuario'), 'admin');
    await tester.enterText(find.widgetWithText(TextFormField, 'Contraseña'), 'admin123');
    await tap(find.text('Configurar servidor'), 'Configurar servidor');
    await tester.enterText(find.widgetWithText(TextFormField, 'URL del servidor'), serverUrl);
    await tap(find.text('INGRESAR'), 'INGRESAR');
    await tap(find.text('ALMACEN CENTRAL'), 'ALMACEN CENTRAL');
    await openCaja(tester);
    await mustSee(find.byType(ProductCard), 'product cards');
    await pause();

    // ---------------- empty report ----------------
    log('STEP 2. Report with no sales yet');
    await openReport();
    check('2. Report opens on "Hoy" by default', sees(find.text('Hoy')));
    check('2. Empty state shown when there are no sales', sees(find.text('Sin ventas en el período')));
    await shot('01-reporte-vacio');
    await tap(find.byType(BackButton), 'back');
    await pause();

    // ---------------- today's sales ----------------
    // Trabajadores and Comedor are disabled in the POS: both sales are Población,
    // in two checkouts (2 Harina = 50.00, 1 Vinagre = 133.33).
    log('STEP 3. Two Población sales: 2 Harina (REP-0001) and 1 Vinagre (REP-0002)');
    await addToCart('Harina de Maiz', '2');
    await checkout('REP-0001');
    await addToCart('Vinagre', '1');
    await checkout('REP-0002');

    // A sale from yesterday, stored directly: the UI can only create sales "now".
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1, 15, 30);
    final harina = (await DatabaseService().getProducts()).firstWhere((p) => p.name == 'Harina de Maiz');
    final ySale = Sale(destino: DestinoSalida.poblacion, createdAt: yesterday,
        fincaProductoId: harina.fincaProductoId, almacenFincaProductoId: harina.almacenFincaProductoId,
        syncStatus: SyncStatus.synced);
    await DatabaseService().insertSales([
      ySale.copyWith(items: [
        SaleItem(saleId: ySale.id, productId: harina.id, fincaProductoId: harina.fincaProductoId,
            almacenFincaProductoId: harina.almacenFincaProductoId, productCode: harina.code,
            productName: harina.name, unidadMedida: harina.unidadMedida, quantity: 5, price: 25),
      ])
    ]);
    log('INFO inserted a synced sale dated $yesterday (5 x Harina = 125)');

    // ---------------- report: today ----------------
    log('STEP 4. Report for today');
    await openReport();
    check('4. Today: 2 ventas, total 183.33',
        sees(find.textContaining('183.33')) && !sees(find.textContaining('308.33')));
    check('4. Today: per destino shows only Población, 2 venta(s)',
        sees(find.text('Población')) && sees(find.text('2 venta(s)')) && !sees(find.text('Trabajadores')));
    check('4. Today: yesterday\'s sale (125.00) not included', !sees(find.textContaining('125.00')));
    await shot('02-reporte-hoy-arriba');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
    await pause();
    await shot('03-reporte-hoy-detalle');
    check('4. Detail shows both transfer references',
        sees(find.textContaining('Transferencia · Ref. REP-0001')) &&
            sees(find.textContaining('Transferencia · Ref. REP-0002')));
    check('4. Detail shows pending sync status', sees(find.textContaining('Pendiente')));
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 1500));
    await pause(600);

    // ---------------- report: yesterday ----------------
    log('STEP 5. Quick chip "Ayer"');
    await tap(find.widgetWithText(ChoiceChip, 'Ayer'), 'chip Ayer');
    await pause();
    check('5. Ayer: only yesterday\'s sale (125.00)',
        sees(find.textContaining('125.00')) && !sees(find.textContaining('183.33')));
    await shot('04-reporte-ayer');

    // ---------------- report: last 7 days ----------------
    log('STEP 6. Quick chip "Últimos 7 días"');
    await tap(find.widgetWithText(ChoiceChip, 'Últimos 7 días'), 'chip 7 dias');
    await pause();
    check('6. Últimos 7 días: both days, total 308.33', sees(find.textContaining('308.33')));
    await shot('05-reporte-7-dias');

    // ---------------- date range picker ----------------
    log('STEP 7. Date range picker');
    // The report is longer now ("Por forma de pago"): back to the top first.
    for (var i = 0; i < 5 && find.byIcon(Icons.edit_calendar).evaluate().isEmpty; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 800));
      await pause(300);
    }
    await tap(find.byIcon(Icons.edit_calendar), 'range header');
    await pause();
    check('7. Picker is in Spanish', sees(find.text('Seleccione el período')) && sees(find.text('APLICAR')));
    await shot('06-selector-fechas');
    await tester.tap(find.byType(CloseButton).first, warnIfMissed: false);
    await pause();

    // ---------------- sync status reflected ----------------
    log('STEP 8. Sync and reopen today');
    await tap(find.byType(BackButton), 'back');
    await pause();
    await tap(find.descendant(of: find.byType(AppBar), matching: find.byIcon(Icons.sync)), 'sync');
    await mustSee(find.text('Subir ventas'), 'sync screen');
    final upload = find.ancestor(
        of: find.text('Subir ventas'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));
    final end = DateTime.now().add(const Duration(seconds: 15));
    while (DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 100));
      if (tester.widget<ButtonStyleButton>(upload.first).onPressed != null) break;
    }
    await tap(upload, 'Subir ventas');
    await pause();
    await tap(find.byType(BackButton), 'back');
    await pause();
    await openReport();
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
    await pause();
    check('8. After sync the detail shows Sincronizada and no Pendiente',
        sees(find.textContaining('Sincronizada')) && !sees(find.textContaining('Pendiente ')));
    await shot('07-reporte-hoy-sincronizado');

    log('=== DONE: ${failures.isEmpty ? 'ALL PASS' : 'FAILURES: ${failures.join(', ')}'} ===');
    expect(failures, isEmpty);
  });
}
