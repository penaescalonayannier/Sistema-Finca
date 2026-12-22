// End-to-end QA of the new POS features against the real backend and the disposable
// QA Postgres (docker container `posqa-pg`): Nuevo producto (with and without cost),
// Entrada de inventario, cost frozen on sync, cost/utility in the sales report,
// offline login, offline guards and reconnection.
//
// The test stops the backend (pkill) and restarts it with the same mvnw command.
//
// Run (on the real display):
//   cd pos_app && DISPLAY=:0 ~/flutter/bin/flutter test integration_test/pos_new_features_test.dart -d linux
//
// Optional env: QA_LOG, QA_PAUSE_MS, QA_SHOTS (see pos_poblacion_test.dart),
// QA_BACKEND_LOG (log of the restarted backend).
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
import 'package:pos_offline/widgets/product_grid.dart';

import 'support/caja_helper.dart';

const serverUrl = 'http://localhost:9908/api';
const almacenCentralId = '08432dcd-fe94-49d2-b171-3905e7ca6144';
final scratch = '${Directory.systemTemp.path}/pos-qa';
final backendDir = Platform.environment['QA_BACKEND_DIR'] ?? '../contabilidad';

final logPath = Platform.environment['QA_LOG'] ?? '$scratch/qa-new-features.log';
final shotsDir = Platform.environment['QA_SHOTS'] ?? '$scratch/shots-new-features';
final backendLog = Platform.environment['QA_BACKEND_LOG'] ?? '$scratch/backend-restart.log';
final pauseMs = int.tryParse(Platform.environment['QA_PAUSE_MS'] ?? '') ?? 1500;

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

Future<String> health() async {
  final r = await Process.run('curl', ['-s', '-m', '3', 'http://localhost:9908/actuator/health']);
  return (r.stdout as String).trim();
}

String afpStockSql(String code) => '''
  select afp.stock from almacen_finca_producto afp
  join finca_producto fp on fp.id = afp.finca_producto_id
  join productos p on p.id = fp.producto_id
  where p.code = '$code' and afp.almacen_id = '$almacenCentralId' ''';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('POS new features: products, stock entry, cost report, offline login', (tester) async {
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
    String fieldText(String key) =>
        tester.widget<TextField>(find.byKey(Key(key))).controller?.text ?? '';

    /// Every visible string, to look for NaN / null / Infinity.
    List<String> allTexts() => find
        .byWidgetPredicate((w) => w is Text || w is RichText)
        .evaluate()
        .map((e) {
          final w = e.widget;
          if (w is Text) return w.data ?? w.textSpan?.toPlainText() ?? '';
          return (w as RichText).text.toPlainText();
        })
        .toList();

    Future<void> openMenu(String item) async {
      await tap(find.descendant(
          of: find.byType(AppBar), matching: find.byType(PopupMenuButton<String>)), 'overflow menu');
      await pause(500);
      await tap(find.text(item), 'menu $item');
      await pause(500);
    }

    Future<void> showProduct(String name) async {
      await tester.enterText(searchField, name);
      await tester.pump(const Duration(milliseconds: 300));
      await pumpUntil(card(name), seconds: 5);
    }

    String cardStock(String name) {
      final texts = find.descendant(of: card(name), matching: find.byType(Text));
      return texts.evaluate().map((e) => (e.widget as Text).data ?? '').where((t) => t.endsWith('UND')).join(',');
    }

    Future<void> addToCart(String name, String qty) async {
      await showProduct(name);
      await tap(card(name), 'card $name');
      await mustSee(find.byType(AlertDialog), 'add dialog');
      await tester.enterText(inDialog(find.widgetWithText(TextField, 'Cantidad')), qty);
      await pause(500);
      await tap(inDialog(find.text('AGREGAR')), 'AGREGAR');
      await pumpUntil(find.text('VER CARRITO'), seconds: 5);
      await tester.enterText(searchField, '');
      await pause(500);
    }

    Future<void> checkout() async {
      await tap(find.text('VER CARRITO'), 'VER CARRITO');
      await pause(600);
      await tap(find.text('COMPLETAR VENTA'), 'COMPLETAR VENTA');
      await mustSee(find.text('CONFIRMAR SALIDA'), 'checkout');
      await pause(600);
      await tap(find.text('CONFIRMAR SALIDA'), 'CONFIRMAR SALIDA');
      // Población checkouts are paid on the payment screen (cobro).
      await mustSee(find.byKey(const Key('payment-confirm')), 'payment screen');
      await tap(find.text('Transferencia'), 'Transferencia');
      await tester.enterText(find.byKey(const Key('payment-reference')), 'NF-0001');
      await tester.enterText(find.byKey(const Key('payment-amount')),
          tester.widget<PaymentScreen>(find.byType(PaymentScreen)).total.toStringAsFixed(2));
      await pause(500);
      await tap(find.byKey(const Key('payment-confirm')), 'CONFIRMAR COBRO');
      await mustSee(find.textContaining('Salida registrada correctamente'), 'sale saved');
      await pause();
    }

    /// Opens the sync screen and uploads; returns the snackbar text seen.
    Future<String> uploadSales() async {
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
      final result = find.byWidgetPredicate((w) =>
          w is Text &&
          (w.data ?? '').contains(RegExp(r'ventas sincronizadas|Sesión vencida|No se pudo sincronizar|No hay ventas')));
      await pumpUntil(result, seconds: 30);
      final seen = result.evaluate().map((e) => (e.widget as Text).data).join(' / ');
      log('INFO sync result: $seen');
      return seen;
    }

    Future<void> login(String user, String pass, {bool server = false}) async {
      await mustSee(find.text('INGRESAR'), 'login screen');
      await tester.enterText(find.widgetWithText(TextFormField, 'Usuario'), user);
      await tester.enterText(find.widgetWithText(TextFormField, 'Contraseña'), pass);
      if (server) {
        await tap(find.text('Configurar servidor'), 'Configurar servidor');
        await tester.enterText(find.widgetWithText(TextFormField, 'URL del servidor'), serverUrl);
      }
      await tap(find.text('INGRESAR'), 'INGRESAR');
    }

    Future<void> logout() async {
      await openMenu('Cerrar sesión');
      await tap(find.text('SALIR'), 'SALIR');
      await mustSee(find.text('INGRESAR'), 'login screen after logout');
      await pause(500);
    }

    // ---------------- clean state ----------------
    Directory(shotsDir).createSync(recursive: true);
    for (final f in Directory(shotsDir).listSync()) {
      f.deleteSync();
    }
    File(logPath).writeAsStringSync('');
    log('=== New features run start ===');
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), 'pos_offline.db'));
    await const FlutterSecureStorage().deleteAll();
    log('INFO backend health at start: ${await health()}');

    final stamp = DateTime.now().millisecondsSinceEpoch.toString();
    final code1 = 'QA${stamp.substring(stamp.length - 8)}';
    final code2 = 'QB${stamp.substring(stamp.length - 8)}';
    // The app rejects a repeated name in the almacen, so each run gets its own suffix.
    final run = stamp.substring(stamp.length - 4);
    final name1 = 'Producto QA $run';
    final name2 = 'Producto QA Sin Costo $run';
    log('INFO codes: $code1 (with cost), $code2 (no cost)');

    app.main();
    await pause(1500);

    // ---------------- 1. login + almacen ----------------
    log('STEP 1. Online login and ALMACEN CENTRAL');
    await login('admin', 'admin123', server: true);
    await tap(find.text('ALMACEN CENTRAL'), 'ALMACEN CENTRAL');
    await openCaja(tester);
    await mustSee(find.byType(ProductCard), 'product cards');
    check('1. Online login + almacen ALMACEN CENTRAL shows the catalog', sees(find.byType(ProductCard)));
    await pause();
    await shot('01-home-online');

    // ---------------- 2. Nuevo producto with cost ----------------
    Future<void> createProduct(String code, String name, String? cost, String qty, String shotName) async {
      await openMenu('Nuevo producto');
      await mustSee(find.byKey(const Key('product-code')), 'Nuevo producto form');
      await tester.enterText(find.byKey(const Key('product-code')), code);
      await tester.enterText(find.byKey(const Key('product-name')), name);
      await tester.enterText(find.byKey(const Key('product-price')), '30');
      await tester.enterText(find.byKey(const Key('product-price-trabajador')), '25');
      await tester.enterText(find.byKey(const Key('product-price-comedor')), '20');
      if (cost != null) await tester.enterText(find.byKey(const Key('product-cost')), cost);
      await tester.enterText(find.byKey(const Key('product-initial-quantity')), qty);
      await pause(500);
      await shot('$shotName-form');
      await tap(find.byKey(const Key('product-submit')), 'Crear producto');
      final done = await pumpUntil(find.textContaining('creado y disponible'), seconds: 30);
      if (!done) {
        await shot('$shotName-error');
        log('INFO texts on screen: ${allTexts().where((t) => t.isNotEmpty).join(' | ')}');
      }
      check('Create $name ($code) shows the success message', done);
      await mustSee(searchField, 'home after create');
      await pause();
    }

    log('STEP 2. Nuevo producto with cost 18, initial 10');
    await createProduct(code1, name1, '18', '10', '02-nuevo-producto');
    await showProduct(name1);
    await pause();
    final stock1 = cardStock(name1);
    check('2. $name1 is in the catalog with stock 10', stock1 == '10 UND', 'card stock "$stock1"');
    await shot('03-catalogo-producto-qa');
    final row1 = await pg("select code, price, price_trabajador, price_comedor, coalesce(precio_costo::text,'NULL') from productos where code='$code1'");
    check('2. DB productos.precio_costo = 18', row1.length == 1 && row1.first.endsWith('|18'), row1.join('; '));
    final afp1 = await pg(afpStockSql(code1));
    check('2. DB almacen_finca_producto stock = 10', afp1.length == 1 && double.parse(afp1.first) == 10, afp1.join('; '));
    await tester.enterText(searchField, '');

    // ---------------- 3. Nuevo producto without cost ----------------
    log('STEP 3. Nuevo producto without cost, initial 5');
    await createProduct(code2, name2, null, '5', '04-nuevo-producto-sin-costo');
    await showProduct(name2);
    await pause();
    final stock2 = cardStock(name2);
    check('3. $name2 is in the catalog with stock 5', stock2 == '5 UND', 'card stock "$stock2"');
    await shot('05-catalogo-sin-costo');
    final row2 = await pg("select code, coalesce(precio_costo::text,'NULL') from productos where code='$code2'");
    check('3. DB productos.precio_costo IS NULL', row2.length == 1 && row2.first.endsWith('|NULL'), row2.join('; '));
    final afp2 = await pg(afpStockSql(code2));
    check('3. DB almacen_finca_producto stock = 5', afp2.length == 1 && double.parse(afp2.first) == 5, afp2.join('; '));
    await tester.enterText(searchField, '');

    // ---------------- 4. Entrada de inventario ----------------
    log('STEP 4. Entrada de inventario +4 for $name1');
    Future<void> fillEntry(String qty) async {
      await openMenu('Entrada de inventario');
      await mustSee(find.byKey(const Key('entry-product')), 'Entrada form');
      await tap(find.byKey(const Key('entry-product')), 'product dropdown');
      await pause(600);
      final item = find.text('$name1 ($code1)');
      // The dropdown menu is a lazy list: scroll it until the item is built.
      for (var i = 0; i < 40 && item.evaluate().isEmpty; i++) {
        await tester.drag(find.byType(Scrollable).last, const Offset(0, -250));
        await tester.pump(const Duration(milliseconds: 200));
      }
      if (!await pumpUntil(item, seconds: 5)) {
        await shot('06-entrada-dropdown-error');
        throw TestFailure('Dropdown item $name1 ($code1) not found');
      }
      await tester.tap(item.last);
      await tester.pump(const Duration(milliseconds: 300));
      await pause(500);
      await tester.enterText(find.byKey(const Key('entry-quantity')), qty);
      await tester.enterText(find.byKey(const Key('entry-observation')), 'QA entrada');
      await pause(500);
    }

    await fillEntry('4');
    await shot('06-entrada-form');
    await tap(find.byKey(const Key('entry-submit')), 'Registrar entrada');
    final entryOk = await pumpUntil(find.textContaining('Entrada registrada'), seconds: 30);
    final entryMsg = find.textContaining('Entrada registrada').evaluate().map((e) => (e.widget as Text).data).join();
    check('4. Entry success message', entryOk, entryMsg);
    await mustSee(searchField, 'home after entry');
    await showProduct(name1);
    await pause();
    final stock3 = cardStock(name1);
    check('4. Catalog stock of $name1 is 14', stock3 == '14 UND', 'card stock "$stock3"');
    await shot('07-catalogo-tras-entrada');
    final afp3 = await pg(afpStockSql(code1));
    check('4. DB almacen_finca_producto stock = 14', afp3.length == 1 && double.parse(afp3.first) == 14, afp3.join('; '));
    final movs = await pg('''
      select tipo, cantidad, stock_anterior, stock_nuevo, coalesce(descripcion,''), coalesce(observaciones,'')
      from movimiento_stock where producto_id = (select id from productos where code='$code1') order by fecha''');
    check('4. DB movimiento_stock has the entry (+4, 10 -> 14)',
        movs.any((m) {
          final c = m.split('|');
          return double.parse(c[1]) == 4 && double.parse(c[2]) == 10 && double.parse(c[3]) == 14;
        }),
        movs.join('; '));
    await tester.enterText(searchField, '');

    // ---------------- 5. sale + sync ----------------
    log('STEP 5. Población sale: 2 x $name1 + 1 x $name2, then sync');
    check('5. Destino is Población',
        sees(find.descendant(of: find.byType(AppBar), matching: find.text('Población'))));
    await addToCart(name1, '2');
    await addToCart(name2, '1');
    await checkout();
    final db = await DatabaseService().database;
    final local = await db.rawQuery(
        'select s.id, s.sync_status, si.product_code, si.quantity, si.price, si.cost '
        'from sales s join sale_items si on si.sale_id = s.id');
    log('INFO local sale lines: ${local.map((r) => '${r['product_code']} x${r['quantity']} @${r['price']} cost=${r['cost']} ${r['sync_status']}').join('; ')}');
    final syncMsg = await uploadSales();
    await shot('08-sync-online');
    check('5. Sync succeeds', syncMsg.contains('ventas sincronizadas'), syncMsg);
    final ids = local.map((r) => "'${r['id']}'").toSet().join(',');
    final items = await pg('''
      select p.code, i.cantidad, i.precio, coalesce(i.costo_unitario::text,'NULL')
      from salida s join item_salida i on i.salida_id = s.id
      left join almacen_finca_producto afp on afp.id = i.almacen_finca_producto_id
      left join finca_producto fp on fp.id = coalesce(i.finca_producto_id, afp.finca_producto_id)
      left join productos p on p.id = fp.producto_id
      where s.pos_id in ($ids) order by p.code''');
    bool line(String code, String cost) => items.any((r) {
          final c = r.split('|');
          return c[0] == code && c[3] == cost;
        });
    check('5. DB item_salida.costo_unitario: 18 for $code1, NULL for $code2',
        items.length == 2 && line(code1, '18') && line(code2, 'NULL'), items.join('; '));
    await tap(find.byType(BackButton), 'back');
    await pause();

    // ---------------- 6. sales report ----------------
    log('STEP 6. Reporte de ventas, Hoy');
    await openMenu('Reporte de ventas');
    await mustSee(find.descendant(of: find.byType(AppBar), matching: find.text('Reporte de ventas')), 'report');
    await pause();
    String tile(String label) {
      final col = find.ancestor(of: find.text(label), matching: find.byType(Column));
      if (col.evaluate().isEmpty) return '<missing>';
      return find
          .descendant(of: col.first, matching: find.byType(Text))
          .evaluate()
          .map((e) => (e.widget as Text).data ?? '')
          .where((t) => t != label)
          .join(',');
    }

    final venta = tile('Venta'), costo = tile('Costo'), utilidad = tile('Utilidad'), margen = tile('Margen');
    log('INFO tiles: Venta=$venta Costo=$costo Utilidad=$utilidad Margen=$margen');
    check('6. Report on Hoy', sees(find.text('Hoy')));
    check('6. Venta \$90.00, Costo \$36.00', venta == '\$90.00' && costo == '\$36.00', 'Venta=$venta Costo=$costo');
    check('6. Utilidad \$24.00 and Margen 40.0%', utilidad == '\$24.00' && margen == '40.0%',
        'Utilidad=$utilidad Margen=$margen');
    check('6. Note "1 producto(s) sin precio de costo"', sees(find.text('1 producto(s) sin precio de costo')));
    await shot('09-reporte-hoy-resumen');
    var texts = allTexts();
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
    await pause();
    await shot('10-reporte-hoy-productos');
    texts += allTexts();
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -800));
    await pause();
    await shot('11-reporte-hoy-detalle');
    texts += allTexts();
    final bad = texts.where((t) => RegExp(r'NaN|null|Infinity').hasMatch(t)).toSet();
    check('6. No NaN / null / Infinity on the report', bad.isEmpty, bad.join(' | '));
    log('INFO product lines: ${texts.where((t) => t.contains('Venta \$')).toSet().join(' | ')}');
    await tap(find.byType(BackButton), 'back');
    await pause();

    // ---------------- 7. offline login ----------------
    log('STEP 7. Logout, stop backend, offline login');
    await logout();
    final k1 = await Process.run('pkill', ['-f', 'spring-boot:run.*55432']);
    final k2 = await Process.run('pkill', ['-f', 'com.kynsoft.report.ReportsApplication']);
    log('INFO pkill mvnw exit=${k1.exitCode}, pkill java exit=${k2.exitCode}');
    var down = false;
    for (var i = 0; i < 30 && !down; i++) {
      await pause(1000);
      down = (await health()).isEmpty;
    }
    check('7. Backend is down', down);
    await login('admin', 'admin123');
    final offlineOk = await pumpUntil(find.text('Sesión iniciada sin conexión'), seconds: 30);
    await pause(300);
    await shot('12-login-offline-ok');
    check('7. Offline login admin/admin123 succeeds with "Sesión iniciada sin conexión"',
        offlineOk && sees(searchField));
    await pause();
    await logout();
    await login('admin', 'claveMala');
    final wrong = await pumpUntil(find.text('Usuario o contraseña incorrectos'), seconds: 30);
    await shot('13-login-offline-clave-mala');
    check('7. Offline wrong password rejected', wrong && sees(find.text('INGRESAR')));
    await login('noexiste', 'loquesea');
    final unknown = await pumpUntil(find.textContaining('nunca inició sesión'), seconds: 30);
    await shot('14-login-offline-usuario-desconocido');
    check('7. Never-logged-in user rejected', unknown,
        find.textContaining('nunca').evaluate().map((e) => (e.widget as Text).data).join());

    // ---------------- 8. offline guards ----------------
    log('STEP 8. Offline guards');
    await login('admin', 'admin123');
    await mustSee(find.text('Sesión iniciada sin conexión'), 'offline login again');
    await mustSee(searchField, 'home offline');
    await pause();
    await fillEntry('3');
    await tap(find.byKey(const Key('entry-submit')), 'Registrar entrada (offline)');
    final guard = await pumpUntil(find.text('Esta operación requiere conexión con el servidor'), seconds: 30);
    await pause(300);
    await shot('15-entrada-offline');
    final keptQty = fieldText('entry-quantity');
    final keptObs = fieldText('entry-observation');
    final keptProduct = sees(find.text('$name1 ($code1)'));
    check('8. Offline Entrada shows "Esta operación requiere conexión con el servidor"', guard);
    check('8. Entrada form keeps its data', keptQty == '3' && keptObs == 'QA entrada' && keptProduct,
        'qty="$keptQty" obs="$keptObs" product=$keptProduct');
    await tap(find.byType(BackButton), 'back');
    await pause();
    await addToCart(name1, '1');
    await checkout();
    final pending = await db.rawQuery(
        "select s.id, s.sync_status from sales s join sale_items si on si.sale_id = s.id where s.sync_status <> 'synced'");
    log('INFO unsynced local sales: $pending');
    check('8. Offline sale stays pending', pending.length == 1 && pending.first['sync_status'] == 'pending',
        pending.toString());
    await shot('16-venta-offline-pendiente');
    final offlineSaleId = pending.isEmpty ? '' : pending.first['id'] as String;

    // ---------------- 9. reconnect ----------------
    log('STEP 9. Restart backend and sync');
    await Process.start('bash', [
      '-c',
      'nohup ./mvnw -o -q spring-boot:run -DskipTests '
          '-Dspring-boot.run.arguments="--spring.datasource.url=jdbc:postgresql://localhost:55432/store '
          '--spring.read-datasource.url=jdbc:postgresql://localhost:55432/store" > "$backendLog" 2>&1 &'
    ], workingDirectory: backendDir, mode: ProcessStartMode.detached);
    var up = false;
    for (var i = 0; i < 180 && !up; i++) {
      await pause(1000);
      up = (await health()).contains('UP');
    }
    log('INFO backend restarted: up=$up');
    check('9. Backend back UP', up);
    var reconnect = await uploadSales();
    await shot('17-sync-reconexion');
    String tokenOutcome = 'stored token accepted';
    if (reconnect.contains('Sesión vencida')) {
      tokenOutcome = 'token rejected -> Sesión vencida -> re-login';
      await tap(find.text('INICIAR SESIÓN'), 'INICIAR SESIÓN');
      await login('admin', 'admin123');
      await mustSee(searchField, 'home after re-login');
      reconnect = await uploadSales();
      await shot('18-sync-tras-relogin');
    }
    log('INFO token outcome: $tokenOutcome');
    check('9. Pending sale uploaded after reconnect', reconnect.contains('ventas sincronizadas'), reconnect);
    final up9 = await pg("select numero, tipo, destino from salida where pos_id = '$offlineSaleId'");
    check('9. DB has the offline sale (pos_id $offlineSaleId)', up9.length == 1, up9.join('; '));
    final afp9 = await pg(afpStockSql(code1));
    log('INFO final DB stock $code1: ${afp9.join()} (expected 14 - 2 - 1 = 11)');
    check('9. DB stock of $code1 = 11', afp9.length == 1 && double.parse(afp9.first) == 11, afp9.join());

    log('=== DONE: ${failures.isEmpty ? 'ALL PASS' : 'FAILURES: ${failures.join(', ')}'} ===');
    expect(failures, isEmpty);
  });
}
