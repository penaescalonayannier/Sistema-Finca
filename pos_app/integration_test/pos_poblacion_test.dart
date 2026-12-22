// Focused end-to-end QA: a sale to Población (unknown buyer) from the POS UI to the
// backend's pending cash liquidations. Requires the backend on localhost:9908 and the
// disposable QA Postgres (docker container `posqa-pg`).
//
// Run (on the real display):
//   cd pos_app && DISPLAY=:0 ~/flutter/bin/flutter test integration_test/pos_poblacion_test.dart -d linux
//
// Optional env: QA_LOG (progress log path), QA_PAUSE_MS (pause between UI steps),
// QA_SHOTS (directory for PNG screenshots of each key screen).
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
const products = {'Harina de Maiz': '2', 'Vinagre': '1'};

final logPath = Platform.environment['QA_LOG'] ??
    '${Directory.systemTemp.path}/pos-qa/qa-poblacion.log';
final shotsDir = Platform.environment['QA_SHOTS'] ??
    '${Directory.systemTemp.path}/pos-qa/shots';
final pauseMs = int.tryParse(Platform.environment['QA_PAUSE_MS'] ?? '') ?? 2500;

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

Future<List<String>> pg(String sql) async {
  final r = await Process.run('docker',
      ['exec', 'posqa-pg', 'psql', '-U', 'postgres', '-d', 'store', '-tAc', sql]);
  if (r.exitCode != 0) throw Exception('psql failed: ${r.stderr}');
  return (r.stdout as String).trim().split('\n').where((l) => l.isNotEmpty).toList();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('POS sale to Población without a known buyer', (tester) async {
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

    final workerDropdown = find.byType(DropdownButtonFormField<Trabajador>);
    final workerLabel = find.textContaining('Trabajador');
    final searchField = find.byWidgetPredicate((w) =>
        w is TextField && w.decoration?.hintText == 'Buscar producto...');
    Finder inDialog(Finder f) => find.descendant(of: find.byType(AlertDialog), matching: f);
    Finder card(String name) => find.ancestor(of: find.text(name), matching: find.byType(ProductCard));

    // ---------------- clean state ----------------
    Directory(shotsDir).createSync(recursive: true);
    for (final f in Directory(shotsDir).listSync()) {
      f.deleteSync();
    }
    File(logPath).writeAsStringSync('');
    log('=== Población-only run start ===');
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), 'pos_offline.db'));
    await const FlutterSecureStorage().deleteAll();
    final salidasBefore = int.parse((await pg('select count(*) from salida')).first);
    final deudasBefore = int.parse((await pg('select count(*) from deuda_trabajador_detalle')).first);
    log('SNAPSHOT salidas=$salidasBefore, worker debt rows=$deudasBefore');

    app.main();
    await pause(1500);

    // ---------------- login + almacen ----------------
    await mustSee(find.text('INGRESAR'), 'login screen');
    log('STEP 1. Login');
    await tester.enterText(find.widgetWithText(TextFormField, 'Usuario'), 'admin');
    await tester.enterText(find.widgetWithText(TextFormField, 'Contraseña'), 'admin123');
    await tap(find.text('Configurar servidor'), 'Configurar servidor');
    await tester.enterText(find.widgetWithText(TextFormField, 'URL del servidor'), serverUrl);
    await pause();
    await tap(find.text('INGRESAR'), 'INGRESAR');
    await mustSee(find.text('ALMACEN CENTRAL'), 'almacen screen');
    log('STEP 2. Picking ALMACEN CENTRAL');
    await pause();
    await tap(find.text('ALMACEN CENTRAL'), 'ALMACEN CENTRAL');
    await openCaja(tester);
    await mustSee(find.byType(ProductCard), 'product cards');
    await pause();

    // ---------------- destino is Población ----------------
    final destinoPoblacion =
        find.descendant(of: find.byType(AppBar), matching: find.text('Población')).evaluate().isNotEmpty;
    check('3. Home shows destino Población (default, untouched)', destinoPoblacion);
    await shot('01-home-destino-poblacion');

    // ---------------- add products: no worker asked ----------------
    for (final entry in products.entries) {
      log('STEP 4. Adding ${entry.value} x ${entry.key}');
      await tester.enterText(searchField, entry.key.substring(0, 5));
      await tester.pump(const Duration(milliseconds: 300));
      await tap(card(entry.key), 'card ${entry.key}');
      await mustSee(find.byType(AlertDialog), 'add dialog');
      await pause();
      final noWorker = inDialog(workerDropdown).evaluate().isEmpty &&
          inDialog(workerLabel).evaluate().isEmpty;
      check('4. Add dialog for ${entry.key} asks only quantity (no worker field)', noWorker);
      await shot('02-dialog-${entry.key.split(' ').first.toLowerCase()}');
      await tester.enterText(inDialog(find.widgetWithText(TextField, 'Cantidad')), entry.value);
      await pause(800);
      await tap(inDialog(find.text('AGREGAR')), 'AGREGAR');
      await pumpUntil(find.text('VER CARRITO'), seconds: 5);
      await pause();
    }
    await tester.enterText(searchField, '');

    // ---------------- cart + checkout: no worker asked ----------------
    log('STEP 5. Opening cart');
    await tap(find.text('VER CARRITO'), 'VER CARRITO');
    await pause();
    await shot('03-carrito');
    await tap(find.text('COMPLETAR VENTA'), 'COMPLETAR VENTA');
    await mustSee(find.text('CONFIRMAR SALIDA'), 'checkout screen');
    await pause();
    final checkoutNoWorker = workerDropdown.evaluate().isEmpty &&
        find.byIcon(Icons.group_add).evaluate().isEmpty;
    check('5. Checkout shows no worker selector', checkoutNoWorker);
    await shot('04-checkout');
    log('STEP 6. Confirming sale');
    await tap(find.text('CONFIRMAR SALIDA'), 'CONFIRMAR SALIDA');
    // Población checkouts are paid on the payment screen (cobro).
    await mustSee(find.byKey(const Key('payment-confirm')), 'payment screen');
    await tap(find.text('Transferencia'), 'Transferencia');
    await tester.enterText(find.byKey(const Key('payment-reference')), 'POB-0001');
    await tester.enterText(find.byKey(const Key('payment-amount')),
        tester.widget<PaymentScreen>(find.byType(PaymentScreen)).total.toStringAsFixed(2));
    await pause(800);
    await shot('04b-cobro');
    await tap(find.byKey(const Key('payment-confirm')), 'CONFIRMAR COBRO');
    await mustSee(find.textContaining('Salida registrada correctamente'), 'sale saved');
    await pause();

    final db = await DatabaseService().database;
    final localItems = await db.rawQuery(
        'select s.id, s.destino, si.product_name, si.quantity, si.price, si.trabajador_id '
        'from sales s join sale_items si on si.sale_id = s.id');
    check('6. Local sales are POBLACION with no worker',
        localItems.isNotEmpty &&
            localItems.every((r) => r['destino'] == 'POBLACION' && r['trabajador_id'] == null),
        localItems.map((r) => '${r['product_name']} x${r['quantity']} @${r['price']} trabajador=${r['trabajador_id']}').join('; '));

    // ---------------- sync ----------------
    log('STEP 7. Syncing');
    await tap(find.descendant(of: find.byType(AppBar), matching: find.byIcon(Icons.sync)), 'sync');
    await mustSee(find.text('Subir ventas'), 'sync screen');
    await pause();
    final upload = find.ancestor(
        of: find.text('Subir ventas'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));
    final end = DateTime.now().add(const Duration(seconds: 15));
    while (DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 100));
      if (tester.widget<ButtonStyleButton>(upload.first).onPressed != null) break;
    }
    await tap(upload, 'Subir ventas');
    await pause();
    await shot('05-sync');

    // ---------------- backend checks ----------------
    final ids = localItems.map((r) => "'${r['id']}'").toSet().join(',');
    final rows = await pg('''
      select s.numero, s.tipo, s.destino, coalesce(i.trabajador_id::text,'-'), i.cantidad, i.precio,
             (select count(*) from deuda_trabajador_detalle d where d.salida_id = s.id)
      from salida s join item_salida i on i.salida_id = s.id
      where s.pos_id in ($ids) order by s.numero''');
    check('8. Backend salidas are FACTURA/POBLACION, no worker, no debt',
        rows.isNotEmpty &&
            rows.every((r) {
              final c = r.split('|');
              return c[1] == 'FACTURA' && c[2] == 'POBLACION' && c[3] == '-' && c[6] == '0';
            }),
        rows.join('; '));
    final deudasAfter = int.parse((await pg('select count(*) from deuda_trabajador_detalle')).first);
    check('8. No worker debt created', deudasAfter == deudasBefore, 'debt rows $deudasBefore->$deudasAfter');
    final salidasAfter = int.parse((await pg('select count(*) from salida')).first);
    log('INFO salidas $salidasBefore->$salidasAfter');

    log('=== DONE: ${failures.isEmpty ? 'ALL PASS' : 'FAILURES: ${failures.join(', ')}'} ===');
    expect(failures, isEmpty);
  });
}
