// End-to-end QA of the POS app against a real backend and the disposable
// QA Postgres (docker container `posqa-pg`). Drives the real UI from main.dart.
//
// Run (on the real display):
//   cd pos_app && DISPLAY=:0 ~/flutter/bin/flutter test integration_test/pos_e2e_test.dart -d linux
//
// Optional env: QA_LOG (progress log path), QA_PAUSE_MS (pause between UI steps).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:pos_offline/database/database_service.dart';
import 'package:pos_offline/main.dart' as app;
import 'package:pos_offline/models/models.dart';
import 'package:pos_offline/screens/payment_screen.dart';
import 'package:pos_offline/services/services.dart';
import 'package:pos_offline/widgets/product_grid.dart';

import 'support/caja_helper.dart';

const serverUrl = 'http://localhost:9908/api';
const unreachableUrl = 'http://localhost:9/api';
const almacenId = '08432dcd-fe94-49d2-b171-3905e7ca6144';
const fincaId = '1311c645-2da5-4a49-9937-1d7157a0aef4';
const productPob = 'Harina de Maiz';
const productTrab = 'Vinagre';

final logPath = Platform.environment['QA_LOG'] ??
    '${Directory.systemTemp.path}/pos-qa/qa-progress.log';
final pauseMs = int.tryParse(Platform.environment['QA_PAUSE_MS'] ?? '') ?? 1200;

final results = <String, String>{};
final failures = <String>[];

String _ts() {
  final n = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(n.hour)}:${two(n.minute)}:${two(n.second)}';
}

void log(String msg) {
  final line = '${_ts()} $msg';
  // ignore: avoid_print
  print('QA| $line');
  File(logPath).writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
}

void record(String scenario, bool pass, String evidence) {
  final verdict = pass ? 'PASS' : 'FAIL';
  results[scenario] = '$verdict - $evidence';
  if (!pass) failures.add(scenario);
  log('RESULT $scenario: $verdict | $evidence');
}

/// psql query against the QA database; returns rows of '|' separated values.
Future<List<String>> pg(String sql) async {
  final r = await Process.run('docker',
      ['exec', 'posqa-pg', 'psql', '-U', 'postgres', '-d', 'store', '-tAc', sql]);
  if (r.exitCode != 0) throw Exception('psql failed: ${r.stderr}');
  return (r.stdout as String).trim().split('\n').where((l) => l.isNotEmpty).toList();
}

Future<int> pgInt(String sql) async => int.parse((await pg(sql)).first);
Future<double> pgDouble(String sql) async => double.parse((await pg(sql)).first);

Future<double> afpStock(String name) => pgDouble('''
  select afp.stock from almacen_finca_producto afp
  join finca_producto fp on fp.id = afp.finca_producto_id
  join productos pr on pr.id = fp.producto_id
  where afp.almacen_id = '$almacenId' and pr.name = '$name' ''');

Future<int> salidaCount() => pgInt('select count(*) from salida');

Future<List<Map<String, Object?>>> localSales() async {
  final db = await DatabaseService().database;
  return db.query('sales', orderBy: 'created_at ASC');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('POS end-to-end against real backend', (tester) async {
    // ---------------- helpers bound to tester ----------------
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

    Future<void> step(String what) async {
      log('STEP $what');
      await pause();
    }

    Future<void> tap(Finder f, String what) async {
      await mustSee(f, what);
      await tester.ensureVisible(f.first);
      await tester.pump();
      await tester.tap(f.first);
      await tester.pump(const Duration(milliseconds: 300));
    }

    void clearSnacks() {
      final scaffolds = find.byType(Scaffold);
      if (scaffolds.evaluate().isNotEmpty) {
        ScaffoldMessenger.of(tester.element(scaffolds.first)).clearSnackBars();
      }
    }

    Finder card(String name) =>
        find.ancestor(of: find.text(name), matching: find.byType(ProductCard));
    final searchField = find.byWidgetPredicate((w) =>
        w is TextField && w.decoration?.hintText == 'Buscar producto...');
    Finder inDialog(Finder f) =>
        find.descendant(of: find.byType(AlertDialog), matching: f);

    Future<void> search(String q) async {
      await mustSee(searchField, 'search field');
      await tester.enterText(searchField, q);
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> openProductDialog(String name) async {
      await search(name.substring(0, 5));
      await tap(card(name), 'product card $name');
      await mustSee(find.byType(AlertDialog), 'add dialog for $name');
    }

    /// Opens the destino selector and taps [label]: true when the option is shown
    /// as "No disponible", tapping it keeps the dialog open and the destino stays
    /// Población. Closes the dialog.
    Future<bool> setDestinoDisabled(String label) async {
      final appBarBtn = find.descendant(
          of: find.byType(AppBar), matching: find.byIcon(Icons.local_shipping));
      await tap(appBarBtn, 'destino button');
      await mustSee(find.text('Seleccione destino'), 'destino dialog');
      final tile = find.ancestor(of: inDialog(find.text(label)), matching: find.byType(ListTile));
      final disabled = tester.widget<ListTile>(tile.first).enabled == false &&
          find.descendant(of: tile.first, matching: find.text('No disponible')).evaluate().isNotEmpty;
      await tester.tap(inDialog(find.text(label)), warnIfMissed: false);
      await pause(600);
      final stillOpen = find.text('Seleccione destino').evaluate().isNotEmpty;
      await tester.tapAt(const Offset(5, 700)); // barrier: dismiss
      await pause(600);
      final pob = find.descendant(of: find.byType(AppBar), matching: find.text('Población')).evaluate().isNotEmpty &&
          find.descendant(of: find.byType(AppBar), matching: find.text(label)).evaluate().isEmpty;
      log('4. $label: disabled+"No disponible"=$disabled, dialog kept open on tap=$stillOpen, destino still Población=$pob');
      return disabled && stillOpen && pob;
    }

    Future<void> addToCart(String name, String qty, {String? worker}) async {
      await openProductDialog(name);
      await tester.enterText(inDialog(find.widgetWithText(TextField, 'Cantidad')), qty);
      await pause(400);
      if (worker != null) {
        await tap(find.byType(DropdownButtonFormField<Trabajador>), 'worker dropdown');
        await pause(500);
        await tap(find.text(worker).last, 'worker $worker');
        await pause(400);
      }
      await tap(inDialog(find.text('AGREGAR')), 'AGREGAR');
      await pumpUntil(find.byType(AlertDialog), seconds: 1);
      await pumpUntil(find.text('VER CARRITO'), seconds: 5);
    }

    var paymentRef = 0;
    var paymentScreensOpened = 0;
    Future<void> checkout({bool doubleTap = false}) async {
      await tap(find.text('VER CARRITO'), 'VER CARRITO');
      await pause(600);
      await tap(find.text('COMPLETAR VENTA'), 'COMPLETAR VENTA');
      await mustSee(find.text('CONFIRMAR SALIDA'), 'checkout screen');
      await pause();
      final btn = find.text('CONFIRMAR SALIDA');
      if (doubleTap) {
        // Two taps dispatched in the same frame, before any rebuild.
        await tester.tap(btn);
        await tester.tap(btn, warnIfMissed: false);
      } else {
        await tester.tap(btn);
      }
      // Población checkouts are paid on the payment screen (cobro).
      await mustSee(find.byKey(const Key('payment-confirm')), 'payment screen');
      await pause(600);
      paymentScreensOpened = find.byType(PaymentScreen, skipOffstage: false).evaluate().length;
      if (doubleTap) log('INFO payment screens open after the double tap: $paymentScreensOpened');
      await tap(find.text('Transferencia'), 'Transferencia');
      await tester.enterText(find.byKey(const Key('payment-reference')), 'E2E-${++paymentRef}');
      await tester.enterText(find.byKey(const Key('payment-amount')),
          tester.widget<PaymentScreen>(find.byType(PaymentScreen)).total.toStringAsFixed(2));
      await pause(400);
      await tap(find.byKey(const Key('payment-confirm')), 'CONFIRMAR COBRO');
      await mustSee(find.textContaining('Salida registrada correctamente'), 'sale saved snackbar');
      await pause();
      final leftover = find.byType(PaymentScreen, skipOffstage: false).evaluate().length;
      if (leftover > 0) log('INFO payment screens still open after the sale: $leftover');
    }

    Future<void> openSync() async {
      clearSnacks();
      final syncBtn = find.descendant(of: find.byType(AppBar), matching: find.byIcon(Icons.sync));
      await tap(syncBtn, 'sync button');
      await mustSee(find.text('Subir ventas'), 'sync screen');
      await pause();
    }

    Future<void> goBack() async {
      clearSnacks();
      await tap(find.byType(BackButton), 'back button');
      await pause(600);
    }

    Future<void> uploadSales(Finder expectSnack) async {
      clearSnacks();
      // Wait until the button is enabled (connection checked).
      // OutlinedButton.icon builds a private subclass: match by predicate.
      final btn = find.ancestor(
          of: find.text('Subir ventas'),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));
      final end = DateTime.now().add(const Duration(seconds: 15));
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 100));
        final w = tester.widget<ButtonStyleButton>(btn.first);
        if (w.onPressed != null) break;
      }
      await tap(btn, 'Subir ventas');
      await mustSee(expectSnack, 'sync result snackbar');
      await pause();
    }

    // ---------------- clean state ----------------
    File(logPath).parent.createSync(recursive: true);
    log('=== POS E2E run start ===');
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dbFile = p.join(await databaseFactory.getDatabasesPath(), 'pos_offline.db');
    await databaseFactory.deleteDatabase(dbFile);
    log('SETUP deleted local SQLite $dbFile (exists now: ${File(dbFile).existsSync()})');
    try {
      await const FlutterSecureStorage().deleteAll();
      log('SETUP flutter_secure_storage.deleteAll OK (libsecret keyring reachable)');
    } catch (e) {
      log('ENV FINDING flutter_secure_storage failed on Linux: $e');
      rethrow;
    }

    final salidasStart = await salidaCount();
    final harinaStart = await afpStock(productPob);
    final vinagreStart = await afpStock(productTrab);
    log('SNAPSHOT salida=$salidasStart, stock $productPob=$harinaStart, $productTrab=$vinagreStart');

    app.main();
    await pause(1500);

    // ---------------- 1. Login ----------------
    try {
      await mustSee(find.text('INGRESAR'), 'login screen');
      await step('1. Login screen visible; entering credentials and server URL');
      await tester.enterText(find.widgetWithText(TextFormField, 'Usuario'), 'admin');
      await tester.enterText(find.widgetWithText(TextFormField, 'Contraseña'), 'admin123');
      await tap(find.text('Configurar servidor'), 'Configurar servidor');
      await tester.enterText(find.widgetWithText(TextFormField, 'URL del servidor'), serverUrl);
      await pause();
      await tap(find.text('INGRESAR'), 'INGRESAR');
      final ok = await pumpUntil(find.text('Almacén del dispositivo'));
      final saved = await AuthService().getBaseUrl();
      record('1 Login', ok && saved == serverUrl && ApiService().baseUrl == serverUrl,
          'navigated to almacen screen=$ok, stored base_url=$saved');
    } catch (e) {
      record('1 Login', false, 'exception: $e');
      rethrow;
    }

    // ---------------- 2. Almacen + catalog ----------------
    String? workerName; // evidence only: destino Trabajadores is disabled
    try {
      await step('2. Almacen selection shown; picking ALMACEN CENTRAL');
      await tap(find.text('ALMACEN CENTRAL'), 'ALMACEN CENTRAL tile');
      // Products are shown only with today's caja open.
      await openCaja(tester);
      await mustSee(searchField, 'home screen');
      await mustSee(find.byType(ProductCard), 'product cards', seconds: 30);
      await pause();

      final db = await DatabaseService().database;
      final local = await db.query('products');
      final server = await pg('''
        select afp.id, afp.stock from almacen_finca_producto afp
        where afp.almacen_id = '$almacenId' and afp.activo order by afp.id''');
      final serverMap = {for (final r in server) r.split('|')[0]: double.parse(r.split('|')[1])};
      final mismatches = <String>[];
      for (final row in local) {
        final s = serverMap[row['id']];
        if (s == null || (s - (row['stock'] as num).toDouble()).abs() > 1e-9) {
          mismatches.add('${row['name']} local=${row['stock']} server=$s');
        }
      }
      // UI check: each product with stock shows its stock on its card.
      final uiChecks = <String>[];
      final withStock = local.where((r) => (r['stock'] as num) > 0).toList();
      for (final row in withStock) {
        final name = row['name'] as String;
        final stock = (row['stock'] as num).toDouble();
        await search(name.substring(0, 5));
        await pumpUntil(card(name), seconds: 5);
        // Fractional stock must be shown exactly (e.g. 9.5 -> "9.50"), never rounded.
        final qty = stock == stock.roundToDouble() ? stock.toStringAsFixed(0) : stock.toStringAsFixed(2);
        final shown = '$qty ${row['unidad_medida'] ?? 'UN'}';
        final ok = find.descendant(of: card(name), matching: find.text(shown)).evaluate().isNotEmpty;
        uiChecks.add('$name=$shown${ok ? '' : '(MISSING)'}');
        if (!ok) mismatches.add('UI card $name does not show $shown');
        await pause(500);
      }
      await search('');
      final localWorkers = await DatabaseService().getTrabajadores();
      final serverWorkers = await pgInt("select count(*) from trabajador where finca_id = '$fincaId'");
      workerName = localWorkers.isNotEmpty ? localWorkers.first.nombre : null;
      log('2. first cached worker: $workerName');
      final pass = mismatches.isEmpty &&
          local.length == serverMap.length &&
          localWorkers.length == serverWorkers;
      record('2 Almacen+catalog', pass,
          'products local=${local.length} server=${serverMap.length}; UI ${uiChecks.join(', ')}; '
          'workers local=${localWorkers.length} server=$serverWorkers; mismatches=$mismatches');
    } catch (e) {
      record('2 Almacen+catalog', false, 'exception: $e');
      rethrow;
    }

    // ---------------- 3. Población + stock limit ----------------
    final harinaLocal = await (await DatabaseService().database)
        .query('products', where: 'name = ?', whereArgs: [productPob]);
    final harinaLocalStock = (harinaLocal.first['stock'] as num).toDouble();
    try {
      await step('3. Destino Población: add 2 x $productPob');
      await addToCart(productPob, '2');
      final inCart = find.text('1 productos').evaluate().isNotEmpty;
      await step('3. Trying ${(harinaLocalStock - 2 + 1).toStringAsFixed(0)} x $productPob (above available incl. cart)');
      await openProductDialog(productPob);
      final avail = harinaLocalStock - 2;
      final helperOk = find.textContaining('Disponible: ${avail.toStringAsFixed(0)}').evaluate().isNotEmpty;
      await tester.enterText(inDialog(find.widgetWithText(TextField, 'Cantidad')),
          (avail + 1).toStringAsFixed(0));
      await pause(500);
      await tap(inDialog(find.text('AGREGAR')), 'AGREGAR');
      await pause();
      final rejected = find.textContaining('Máximo disponible: ${avail.toStringAsFixed(0)}').evaluate().isNotEmpty &&
          find.byType(AlertDialog).evaluate().isNotEmpty;
      await tap(inDialog(find.text('CANCELAR')), 'CANCELAR');
      await pause(500);
      final stillOne = find.text('1 productos').evaluate().isNotEmpty;
      record('3 Poblacion+limit', inCart && helperOk && rejected && stillOne,
          'added 2 (cart line=$inCart); dialog shows Disponible ${avail.toStringAsFixed(0)}=$helperOk; '
          '${(avail + 1).toStringAsFixed(0)} rejected with "Máximo disponible"=$rejected; cart unchanged=$stillOne');
      await step('3. Completing Población sale');
      await checkout();
    } catch (e) {
      record('3 Poblacion+limit', false, 'exception: $e');
      rethrow;
    }

    // ---------------- 4. Trabajadores disabled + double tap ----------------
    try {
      await step('4. Trabajadores must be disabled in the destino selector');
      final trabajadoresDisabled = await setDestinoDisabled('Trabajadores');
      await step('4. Adding 3 x $productTrab (Población, no worker)');
      await addToCart(productTrab, '3');
      final before = (await localSales()).length;
      await step('4. Double tap on CONFIRMAR SALIDA');
      await checkout(doubleTap: true);
      await pause();
      final after = await localSales();
      final pob = after.skip(before).where((s) => s['destino'] == 'POBLACION').length;
      final db = await DatabaseService().database;
      final items = await db.rawQuery(
          "select si.trabajador_id, si.quantity, s.cobro_id from sale_items si join sales s on s.id=si.sale_id "
          "where si.product_name = '$productTrab'");
      record('4 Trabajadores disabled+doubletap',
          trabajadoresDisabled && after.length - before == 1 && pob == 1 &&
              items.length == 1 && items.first['trabajador_id'] == null && items.first['cobro_id'] != null &&
              paymentScreensOpened == 1,
          'Trabajadores disabled and not selectable=$trabajadoresDisabled; local sales before=$before after=${after.length}; '
          'new POBLACION sales=$pob; payment screens opened by double tap=$paymentScreensOpened; items=$items');
    } catch (e) {
      record('4 Trabajadores disabled+doubletap', false, 'exception: $e');
      rethrow;
    }

    // ---------------- 5. Sync ----------------
    final syncedIds = <String>[];
    try {
      final pending = await localSales();
      log('5. waiting 4s so that sync time clearly differs from sale creation time');
      await pause(4000);
      await step('5. Opening sync screen and uploading ${pending.length} pending sales');
      await openSync();
      final syncStart = DateTime.now();
      await uploadSales(find.textContaining('ventas sincronizadas'));
      final after = await localSales();
      final allSynced = after.every((s) => s['sync_status'] == 'synced');
      final ev = <String>[];
      var ok = allSynced;
      for (final s in after) {
        final id = s['id'] as String;
        syncedIds.add(id);
        final rows = await pg(
            "select id, to_char(fecha,'YYYY-MM-DD\"T\"HH24:MI:SS.US'), destino from salida where pos_id = '$id'");
        if (rows.length != 1) {
          ok = false;
          ev.add('pos_id $id rows=${rows.length}');
          continue;
        }
        final parts = rows.first.split('|');
        final created = DateTime.parse(s['created_at'] as String);
        final fecha = DateTime.parse(parts[1]);
        final diffMs = fecha.difference(created).inMilliseconds.abs();
        final fromSync = syncStart.difference(fecha).inSeconds;
        if (diffMs > 1 || fromSync < 3) ok = false;
        ev.add('${parts[2]} salida=${parts[0]} pos_id=$id fecha=${parts[1]} created_at=${s['created_at']} (|diff|=${diffMs}ms, ${fromSync}s before sync)');
        if (parts[2] != 'POBLACION') ok = false;
        final pay = await pg(
            "select s.forma_pago, s.referencia_pago, c.id is not null from salida s left join pos_cobro c on c.id = s.pos_cobro_id where s.id = '${parts[0]}'");
        ev.add('cobro=$pay');
        if (pay.isEmpty || !pay.first.startsWith('TRANSFERENCIA|E2E-') || !pay.first.endsWith('|t')) ok = false;
      }
      final harina = await afpStock(productPob);
      final vinagre = await afpStock(productTrab);
      final salidas = await salidaCount();
      ok = ok && harina == harinaStart - 2 && vinagre == vinagreStart - 3 && salidas == salidasStart + 2;
      record('5 Sync', ok,
          'all local synced=$allSynced; salida $salidasStart->$salidas; $productPob $harinaStart->$harina; '
          '$productTrab $vinagreStart->$vinagre; ${ev.join('; ')}');
    } catch (e) {
      record('5 Sync', false, 'exception: $e');
      rethrow;
    }

    // ---------------- 6. Idempotency ----------------
    try {
      await step('6. Resetting synced sales to pending in local SQLite (simulated lost response)');
      final db = await DatabaseService().database;
      final n = await db.rawUpdate("update sales set sync_status='pending'");
      final salidasBefore = await salidaCount();
      final h0 = await afpStock(productPob), v0 = await afpStock(productTrab);
      final debtBefore = await pgInt('select count(*) from pos_cobro');
      await tap(find.descendant(of: find.byType(AppBar), matching: find.byIcon(Icons.refresh)), 'refresh');
      await pause();
      await uploadSales(find.textContaining('ventas sincronizadas'));
      final after = await localSales();
      final salidasAfter = await salidaCount();
      final h1 = await afpStock(productPob), v1 = await afpStock(productTrab);
      final debtAfter = await pgInt('select count(*) from pos_cobro');
      final allSynced = after.every((s) => s['sync_status'] == 'synced');
      record('6 Idempotency', n == 2 && allSynced && salidasAfter == salidasBefore && h0 == h1 && v0 == v1 && debtAfter == debtBefore,
          'reset $n sales; salida $salidasBefore->$salidasAfter; stock $productPob $h0->$h1, $productTrab $v0->$v1; '
          'pos_cobro rows $debtBefore->$debtAfter; all synced=$allSynced');
      await goBack();
    } catch (e) {
      record('6 Idempotency', false, 'exception: $e');
      rethrow;
    }

    // ---------------- 7. Expired session ----------------
    try {
      await step('7. Creating a new Población sale (1 x $productTrab) then invalidating token');
      await addToCart(productTrab, '1');
      await checkout();
      ApiService().setToken('invalid');
      log('7. ApiService().setToken("invalid") applied');
      final salidasBefore = await salidaCount();
      await openSync();
      await uploadSales(find.textContaining('Sesión vencida'));
      final pendingAfter = (await localSales()).where((s) => s['sync_status'] == 'pending').length;
      final salidasMid = await salidaCount();
      await step('7. Tapping INICIAR SESIÓN and logging in again');
      await tap(find.text('INICIAR SESIÓN'), 'INICIAR SESIÓN action');
      await mustSee(find.text('INGRESAR'), 'login screen');
      await tester.enterText(find.widgetWithText(TextFormField, 'Usuario'), 'admin');
      await tester.enterText(find.widgetWithText(TextFormField, 'Contraseña'), 'admin123');
      await pause();
      await tap(find.text('INGRESAR'), 'INGRESAR');
      await mustSee(searchField, 'home after re-login');
      await pause();
      await openSync();
      await uploadSales(find.textContaining('ventas sincronizadas'));
      final sales = await localSales();
      final allSynced = sales.every((s) => s['sync_status'] == 'synced');
      final salidasAfter = await salidaCount();
      record('7 Expired session', pendingAfter == 1 && salidasMid == salidasBefore && allSynced && salidasAfter == salidasBefore + 1,
          '"Sesión vencida" snackbar shown; pending after 401=$pendingAfter; salida $salidasBefore->$salidasMid (during 401)->$salidasAfter (after re-login); all synced=$allSynced');
      await goBack();
    } catch (e) {
      record('7 Expired session', false, 'exception: $e');
      rethrow;
    }

    // ---------------- 9 (offline) + 8 (almacen blocked) ----------------
    try {
      await step('9. Pointing app to unreachable server $unreachableUrl (offline)');
      ApiService().configure(baseUrl: unreachableUrl);
      clearSnacks();
      final before = (await localSales()).length;
      await addToCart(productTrab, '2');
      await checkout();
      final sales = await localSales();
      final newSale = sales.where((s) => s['sync_status'] == 'pending').toList();
      final offlineOk = sales.length == before + 1 && newSale.length == 1 && newSale.first['destino'] == 'POBLACION';
      log('9. offline sale created=$offlineOk (local sales $before->${sales.length})');

      // 8. Changing almacen blocked.
      await step('8. Trying "Cambiar almacén" with 1 unsynced sale');
      await tap(find.byType(PopupMenuButton<String>), 'menu');
      await tap(find.text('Cambiar almacén'), 'Cambiar almacén');
      final blocked = await pumpUntil(find.text('No se puede cambiar el almacén'), seconds: 10);
      await pause();
      if (blocked) await tap(find.text('CERRAR'), 'CERRAR');
      final stillHome = searchField.evaluate().isNotEmpty;
      record('8 Almacen change blocked', blocked && stillHome,
          'dialog "No se puede cambiar el almacén" shown=$blocked; stayed on home=$stillHome');

      await step('9. Sync screen while offline');
      await openSync();
      await tap(find.descendant(of: find.byType(Card), matching: find.byIcon(Icons.refresh)), 'connection refresh');
      final offlineShown = await pumpUntil(find.text('Sin conexión al servidor'), seconds: 40);
      await pause();
      await step('9. Restoring server URL and syncing');
      ApiService().configure(baseUrl: serverUrl);
      final salidasBefore = await salidaCount();
      final v0 = await afpStock(productTrab);
      await tap(find.descendant(of: find.byType(Card), matching: find.byIcon(Icons.refresh)), 'connection refresh');
      await pumpUntil(find.text('Conectado al servidor'), seconds: 15);
      await uploadSales(find.textContaining('ventas sincronizadas'));
      final after = await localSales();
      final allSynced = after.every((s) => s['sync_status'] == 'synced');
      final salidasAfter = await salidaCount();
      final v1 = await afpStock(productTrab);
      final id = newSale.isNotEmpty ? newSale.first['id'] : '';
      final debt = await pg(
          "select s.forma_pago, s.referencia_pago, c.total from salida s join pos_cobro c on c.id = s.pos_cobro_id where s.pos_id='$id'");
      record('9 Offline', offlineOk && offlineShown && allSynced && salidasAfter == salidasBefore + 1 && v1 == v0 - 2 && debt.length == 1,
          'offline Población sale created=$offlineOk; "Sin conexión" shown=$offlineShown; after restore salida $salidasBefore->$salidasAfter, '
          '$productTrab $v0->$v1, cobro=$debt, all synced=$allSynced');
      await goBack();

      // 8b. After syncing, the open caja still blocks changing the almacen.
      await tap(find.byType(PopupMenuButton<String>), 'menu');
      await tap(find.text('Cambiar almacén'), 'Cambiar almacén');
      final cajaFirst = await pumpUntil(
          find.text('Cierre la caja antes de cambiar el almacén.'), seconds: 10);
      await pause();
      if (cajaFirst) await tap(find.text('CANCELAR'), 'CANCELAR');
      record('8b Almacen with the caja open', cajaFirst, 'asked to close the caja first=$cajaFirst');
    } catch (e) {
      record('9 Offline', false, 'exception: $e');
      rethrow;
    }

    log('=== SUMMARY ===');
    results.forEach((k, v) => log('$k: $v'));
    log('10 Server restart: not performed (by design)');
    expect(failures, isEmpty, reason: 'Failed scenarios: $failures');
  }, timeout: const Timeout(Duration(minutes: 15)));
}
