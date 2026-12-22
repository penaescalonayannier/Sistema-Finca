// End-to-end QA of the Población payment step (cobro): destino selector, transfer,
// cash calculator, cancel, sales report and offline sync. Requires the backend on
// localhost:9908 and the disposable QA Postgres (docker container `posqa-pg`).
//
// Scenario f stops the backend (pkill) and restarts it with the same mvnw command.
//
// Run (on the real display):
//   cd pos_app && DISPLAY=:0 ~/flutter/bin/flutter test integration_test/pos_payment_test.dart -d linux
//
// Optional env: QA_LOG, QA_PAUSE_MS, QA_SHOTS, QA_BACKEND_LOG.
import 'dart:convert';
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
final scratch = '${Directory.systemTemp.path}/pos-qa';
final backendDir = Platform.environment['QA_BACKEND_DIR'] ?? '../contabilidad';
const harina = 'Harina de Maiz'; // $25.00
const vinagre = 'Vinagre'; // $133.33

final logPath = Platform.environment['QA_LOG'] ?? '$scratch/qa-payment.log';
final shotsDir = Platform.environment['QA_SHOTS'] ?? '$scratch/shots-payment';
final backendLog = Platform.environment['QA_BACKEND_LOG'] ?? '$scratch/backend-restart-payment.log';
final pauseMs = int.tryParse(Platform.environment['QA_PAUSE_MS'] ?? '') ?? 1200;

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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('POS payment (cobro) for Población', (tester) async {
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
    final confirmBtn = find.byKey(const Key('payment-confirm'));
    bool confirmEnabled() => tester.widget<ButtonStyleButton>(confirmBtn).onPressed != null;
    final appBarDestino = find.descendant(of: find.byType(AppBar), matching: find.byIcon(Icons.local_shipping));

    /// Amount shown next to a footer label of the payment screen ("Falta", "Cambio"...).
    String footer(String label) {
      final row = find.ancestor(of: find.text(label), matching: find.byType(Row));
      if (row.evaluate().isEmpty) return '<none>';
      return find
          .descendant(of: row.first, matching: find.byType(Text))
          .evaluate()
          .map((e) => (e.widget as Text).data ?? '')
          .where((t) => t != label)
          .join(',');
    }

    Future<void> addToCart(String name, String qty) async {
      await tester.enterText(searchField, name.substring(0, 5));
      await tester.pump(const Duration(milliseconds: 300));
      await tap(card(name), 'card $name');
      await mustSee(find.byType(AlertDialog), 'add dialog');
      await tester.enterText(inDialog(find.widgetWithText(TextField, 'Cantidad')), qty);
      await pause(400);
      await tap(inDialog(find.text('AGREGAR')), 'AGREGAR');
      await pumpUntil(find.text('VER CARRITO'), seconds: 5);
      await tester.enterText(searchField, '');
      await pause(400);
    }

    /// Cart -> checkout -> CONFIRMAR SALIDA, stopping on the payment screen.
    Future<void> toPayment() async {
      await tap(find.text('VER CARRITO'), 'VER CARRITO');
      await pause(600);
      await tap(find.text('COMPLETAR VENTA'), 'COMPLETAR VENTA');
      await mustSee(find.text('CONFIRMAR SALIDA'), 'checkout');
      await pause(600);
      await tap(find.text('CONFIRMAR SALIDA'), 'CONFIRMAR SALIDA');
      await mustSee(confirmBtn, 'payment screen');
      await pause(600);
    }

    Future<void> confirmPayment() async {
      await tap(confirmBtn, 'CONFIRMAR COBRO');
      await mustSee(find.textContaining('Salida registrada correctamente'), 'sale saved');
      await pause();
    }

    Future<void> plus(int bill, [int times = 1]) async {
      for (var i = 0; i < times; i++) {
        await tap(find.byKey(Key('bill-$bill-plus')), '+\$$bill');
      }
      await pause(300);
    }

    /// enterText, retried until the field reads back [text] (on the real display a
    /// second enterText on a focused field was observed to be dropped).
    Future<void> typeInto(String key, String text) async {
      for (var i = 0; i < 3; i++) {
        await tester.enterText(find.byKey(Key(key)), text);
        await pause(300);
        if (tester.widget<TextField>(find.byKey(Key(key))).controller?.text == text) return;
        log('INFO retyping "$text" into $key (attempt ${i + 2})');
      }
    }

    /// Suggested bills of the change dialog, largest first, e.g. "50×1 + 20×1 + 5×1"
    /// (rows `change-suggest-<bill>`, count text `change-suggest-<bill>-count` = "× N").
    String suggestedBills() {
      final parts = <String>[];
      for (final bill in const [20000, 10000, 5000, 2000, 1000, 500, 200, 100, 50, 20, 10, 5]) {
        final count = find.byKey(Key('change-suggest-$bill-count'));
        if (count.evaluate().isEmpty) continue;
        final text = (count.evaluate().first.widget as Text).data ?? '';
        parts.add('$bill${text.replaceAll(' ', '')}');
      }
      return parts.join(' + ');
    }

    /// Coins row of the change dialog ('<absent>' when there are no coins).
    String suggestedCoins() {
      final f = find.byKey(const Key('change-suggest-coins-amount'));
      return f.evaluate().isEmpty ? '<absent>' : (f.evaluate().first.widget as Text).data ?? '';
    }

    final changeDialog = find.text('Entregue el vuelto');

    /// CONFIRMAR COBRO with change due: the "Entregue el vuelto" dialog opens.
    Future<String> openChangeDialog() async {
      await tap(confirmBtn, 'CONFIRMAR COBRO');
      await mustSee(changeDialog, 'change dialog');
      await pause(500);
      return tester.widget<Text>(find.byKey(const Key('change-dialog-amount'))).data ?? '';
    }

    Future<void> changeDelivered() async {
      await tap(find.byKey(const Key('change-delivered')), 'VUELTO ENTREGADO');
      await mustSee(find.textContaining('Salida registrada correctamente'), 'sale saved');
      await pause();
    }

    Future<String> uploadSales() async {
      final msg = find.byWidgetPredicate((w) =>
          w is Text &&
          (w.data ?? '').contains(RegExp(r'ventas sincronizadas|Sesión vencida|No se pudo sincronizar|No hay ventas')));
      ScaffoldMessenger.of(tester.element(find.byType(Scaffold).first)).clearSnackBars();
      await tap(find.descendant(of: find.byType(AppBar), matching: find.byIcon(Icons.sync)), 'sync');
      await mustSee(find.text('Subir ventas'), 'sync screen');
      final upload = find.ancestor(
          of: find.text('Subir ventas'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));
      final end = DateTime.now().add(const Duration(seconds: 20));
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 100));
        if (tester.widget<ButtonStyleButton>(upload.first).onPressed != null) break;
      }
      await tap(upload, 'Subir ventas');
      await pumpUntil(msg, seconds: 30);
      final seen = msg.evaluate().map((e) => (e.widget as Text).data).join(' / ');
      log('INFO sync result: $seen');
      await pause();
      return seen;
    }

    Future<void> back() async {
      await tap(find.byType(BackButton), 'back');
      await pause(600);
    }

    // ---------------- clean state ----------------
    Directory(shotsDir).createSync(recursive: true);
    for (final f in Directory(shotsDir).listSync()) {
      f.deleteSync();
    }
    File(logPath).writeAsStringSync('');
    log('=== Payment run start ===');
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), 'pos_offline.db'));
    await const FlutterSecureStorage().deleteAll();
    final cobrosStart = int.parse((await pg('select count(*) from pos_cobro')).first);
    log('SNAPSHOT pos_cobro rows=$cobrosStart; backend ${await health()}');

    app.main();
    await pause(1500);

    log('STEP 0. Login and ALMACEN CENTRAL');
    await mustSee(find.text('INGRESAR'), 'login');
    await tester.enterText(find.widgetWithText(TextFormField, 'Usuario'), 'admin');
    await tester.enterText(find.widgetWithText(TextFormField, 'Contraseña'), 'admin123');
    await tap(find.text('Configurar servidor'), 'Configurar servidor');
    await tester.enterText(find.widgetWithText(TextFormField, 'URL del servidor'), serverUrl);
    await tap(find.text('INGRESAR'), 'INGRESAR');
    await tap(find.text('ALMACEN CENTRAL'), 'ALMACEN CENTRAL');
    await openCaja(tester);
    await mustSee(find.byType(ProductCard), 'product cards');
    await pause();
    final db = await DatabaseService().database;

    // ---------------- a. destino selector ----------------
    log('STEP a. Destino selector');
    check('a. Default destino is Población',
        sees(find.descendant(of: find.byType(AppBar), matching: find.text('Población'))));
    await tap(appBarDestino, 'destino button');
    await mustSee(find.text('Seleccione destino'), 'destino dialog');
    await pause(600);
    await shot('a1-selector-destino');
    final noDisp = inDialog(find.text('No disponible')).evaluate().length;
    ListTile tile(String label) => tester.widget<ListTile>(
        find.ancestor(of: inDialog(find.text(label)), matching: find.byType(ListTile)).first);
    // Every destino except Población (Trabajadores, Comedor, Venta Estado, Insumo, Otros)
    // is listed as disabled.
    final options = inDialog(find.byType(ListTile)).evaluate().length;
    check('a. Trabajadores and Comedor show "No disponible" and are disabled (only Población enabled)',
        noDisp == options - 1 && tile('Trabajadores').enabled == false && tile('Comedor').enabled == false &&
            tile('Población').enabled != false,
        'options=$options, "No disponible" x$noDisp');
    for (final label in ['Trabajadores', 'Comedor']) {
      await tester.tap(inDialog(find.text(label)), warnIfMissed: false);
      await pause(500);
      check('a. Tapping $label keeps the dialog open (no selection)', sees(find.text('Seleccione destino')));
    }
    await tester.tapAt(const Offset(5, 700)); // barrier: dismiss
    await pause(600);
    check('a. Destino still Población after tapping disabled options',
        !sees(find.text('Seleccione destino')) &&
            sees(find.descendant(of: find.byType(AppBar), matching: find.text('Población'))));
    await shot('a2-destino-sigue-poblacion');

    // ---------------- b. transfer, 2 products ----------------
    log('STEP b. Transferencia with $harina + $vinagre');
    await addToCart(harina, '1');
    await addToCart(vinagre, '1');
    await toPayment();
    check('b. Payment screen total \$158.33', footer('Total a cobrar') == '\$158.33', footer('Total a cobrar'));
    await tap(find.text('Transferencia'), 'Transferencia segment');
    await mustSee(find.byKey(const Key('payment-reference')), 'reference field');
    check('b. Confirm disabled with empty reference', !confirmEnabled());
    await tester.enterText(find.byKey(const Key('payment-reference')), 'AB1');
    await pause(500);
    final invalidShown = sees(find.text('Referencia no válida'));
    check('b. Confirm disabled with a 3-char reference ("AB1")', !confirmEnabled(),
        'error "Referencia no válida" shown=$invalidShown');
    await shot('b1-transferencia-referencia-corta');
    await typeInto('payment-reference', 'REF-12345');
    await pause(500);
    check('b. Confirm still disabled with "REF-12345" and no amount', !confirmEnabled());
    final transferTotal = tester.widget<PaymentScreen>(find.byType(PaymentScreen)).total;
    await typeInto('payment-amount', (transferTotal + 1).toStringAsFixed(2));
    await pause(500);
    check('b. Amount above the total is rejected',
        !confirmEnabled() && sees(find.text('El importe excede el total a cobrar')));
    await typeInto('payment-amount', (transferTotal - 1).toStringAsFixed(2));
    await pause(500);
    check('b. Amount below the total is rejected',
        !confirmEnabled() && sees(find.text('El importe es menor que el total a cobrar')));
    await typeInto('payment-amount', transferTotal.toStringAsFixed(2));
    await pause(500);
    check('b. Confirm enabled with "REF-12345" and the exact amount', confirmEnabled());
    await shot('b2-transferencia');
    await confirmPayment();
    final transferSales = await db.rawQuery(
        "select s.id, s.cobro_id from sales s join cobros c on c.id = s.cobro_id where c.forma_pago = 'TRANSFERENCIA'");
    final transferCobroId = transferSales.isEmpty ? '' : transferSales.first['cobro_id'] as String;
    check('b. Local: 2 sales sharing one cobro',
        transferSales.length == 2 && transferSales.every((s) => s['cobro_id'] == transferCobroId),
        transferSales.toString());
    final syncB = await uploadSales();
    check('b. Sync OK', syncB.contains('ventas sincronizadas'), syncB);
    await back();
    final cobroB = await pg(
        "select forma_pago, referencia, total, coalesce(recibido::text,'NULL'), coalesce(cambio::text,'NULL') "
        "from pos_cobro where id = '$transferCobroId'");
    check('b. DB pos_cobro: 1 row TRANSFERENCIA REF-12345 total 158.33',
        cobroB.length == 1 && cobroB.first.startsWith('TRANSFERENCIA|REF-12345|158.33|'), cobroB.join('; '));
    final salidasB = await pg(
        "select numero, pos_cobro_id, forma_pago, referencia_pago from salida where pos_id in "
        "(${transferSales.map((s) => "'${s['id']}'").join(',')}) order by numero");
    check('b. DB both salidas share pos_cobro_id, forma_pago, referencia_pago',
        salidasB.length == 2 &&
            salidasB.every((r) => r.endsWith('|$transferCobroId|TRANSFERENCIA|REF-12345')),
        salidasB.join('; '));

    // ---------------- c. cash, non-round total ----------------
    log('STEP c. Efectivo for 1 x $vinagre (\$133.33)');
    await addToCart(vinagre, '1');
    await toPayment();
    check('c. Efectivo is the default method', sees(find.byKey(const Key('bill-100-plus'))));
    await plus(100);
    final falta1 = footer('Falta');
    check('c. +\$100 -> Falta \$33.33, confirm disabled', falta1 == '\$33.33' && !confirmEnabled(), 'Falta=$falta1');
    await shot('c1-efectivo-falta');
    await tap(find.text('Limpiar'), 'Limpiar');
    await pause(400);
    final falta2 = footer('Falta'), recibido2 = footer('Recibido');
    check('c. Limpiar resets: Recibido \$0.00, Falta \$133.33',
        recibido2 == '\$0.00' && falta2 == '\$133.33', 'Recibido=$recibido2 Falta=$falta2');
    await tap(find.byKey(const Key('bill-50-count')), 'count of \$50');
    await mustSee(find.byKey(const Key('bill-count-input')), 'count dialog');
    await tester.enterText(find.byKey(const Key('bill-count-input')), '2');
    await pause(400);
    await shot('c2-efectivo-cantidad-tecleada');
    await tap(inDialog(find.text('Aceptar')), 'Aceptar');
    await pause(400);
    final sub50 = tester.widget<Text>(find.byKey(const Key('bill-50-subtotal'))).data;
    final falta3 = footer('Falta');
    check('c. Typed 2 x \$50: subtotal \$100.00, Falta \$33.33', sub50 == '\$100.00' && falta3 == '\$33.33',
        'subtotal=$sub50 Falta=$falta3');
    await plus(20, 2);
    final recibido4 = footer('Recibido'), cambio4 = footer('Cambio');
    check('c. +2 x \$20 -> Recibido \$140.00, Cambio \$6.67',
        recibido4 == '\$140.00' && cambio4 == '\$6.67' && !sees(find.text('Falta')),
        'Recibido=$recibido4 Cambio=$cambio4');
    check('c. Change due: no bill grid for the vuelto, confirm enabled as soon as recibido >= total',
        !sees(find.text('Vuelto entregado')) && !sees(find.byKey(const Key('change-5-plus'))) && confirmEnabled());
    await shot('c3-efectivo-cambio');
    final salesBeforeDialog = (await db.query('sales')).length;
    final amountC = await openChangeDialog();
    final billsC = suggestedBills(), coinsC = suggestedCoins();
    check('c. Dialog "Entregue el vuelto": \$6.67, suggested 5×1, coins \$1.67',
        amountC == '\$6.67' && billsC == '5×1' && coinsC == '\$1.67', 'bills=$billsC coins=$coinsC');
    await shot('c4-dialogo-vuelto-monedas');
    await tap(inDialog(find.text('VOLVER')), 'VOLVER');
    await pause(600);
    final salesAfterVolver = (await db.query('sales')).length;
    check('c. VOLVER keeps the payment screen open and saves nothing',
        !sees(changeDialog) && sees(confirmBtn) && salesAfterVolver == salesBeforeDialog,
        'local sales $salesBeforeDialog->$salesAfterVolver');
    await openChangeDialog();
    await changeDelivered();
    final cashLocal = await db.rawQuery(
        "select s.id, s.cobro_id from sales s join cobros c on c.id = s.cobro_id where c.forma_pago = 'EFECTIVO'");
    final cashCobroId = cashLocal.isEmpty ? '' : cashLocal.first['cobro_id'] as String;
    final syncC = await uploadSales();
    check('c. Sync OK', syncC.contains('ventas sincronizadas'), syncC);
    await back();
    final cobroC = await pg(
        "select forma_pago, total, recibido, cambio, desglose, coalesce(desglose_vuelto,'NULL') from pos_cobro where id = '$cashCobroId'");
    var desgloseOk = false;
    if (cobroC.length == 1) {
      final c = cobroC.first.split('|');
      final desglose = jsonDecode(c[4]) as Map<String, dynamic>;
      desgloseOk = c[0] == 'EFECTIVO' &&
          double.parse(c[1]) == 133.33 &&
          double.parse(c[2]) == 140 &&
          (double.parse(c[3]) - 6.67).abs() < 1e-9 &&
          desglose.length == 2 &&
          desglose['20'] == 2 &&
          desglose['50'] == 2 &&
          c[5] == '{"5":1}';
    }
    check('c. DB pos_cobro EFECTIVO total 133.33 recibido 140 cambio 6.67 desglose {20:2, 50:2}, desglose_vuelto {5:1}',
        desgloseOk, cobroC.join('; '));
    final salidaC = await pg(
        "select numero, forma_pago, coalesce(referencia_pago,'NULL'), pos_cobro_id from salida where pos_id = '${cashLocal.isEmpty ? '' : cashLocal.first['id']}'");
    check('c. DB salida EFECTIVO linked to the cobro, no reference',
        salidaC.length == 1 && salidaC.first.endsWith('|EFECTIVO|NULL|$cashCobroId'), salidaC.join('; '));

    // ---------------- d. back out of payment ----------------
    log('STEP d. Back out of the payment screen');
    await addToCart(harina, '1');
    final salesBefore = (await db.query('sales')).length;
    final cobrosBefore = (await db.query('cobros')).length;
    await toPayment();
    await back();
    final onCheckout = sees(find.text('CONFIRMAR SALIDA'));
    await shot('d1-volver-del-cobro');
    final salesAfter = (await db.query('sales')).length;
    final cobrosAfter = (await db.query('cobros')).length;
    await back(); // checkout -> home
    final cartIntact = sees(find.text('VER CARRITO')) && sees(find.text('1 productos'));
    check('d. Backing out saves no sale and keeps the cart',
        onCheckout && salesAfter == salesBefore && cobrosAfter == cobrosBefore && cartIntact,
        'back on checkout=$onCheckout; local sales $salesBefore->$salesAfter; cobros $cobrosBefore->$cobrosAfter; cart intact=$cartIntact');
    await shot('d2-carrito-intacto');

    // ---------------- e. report ----------------
    log('STEP e. Reporte de ventas');
    await tap(find.descendant(of: find.byType(AppBar), matching: find.byType(PopupMenuButton<String>)), 'menu');
    await pause(500);
    await tap(find.text('Reporte de ventas'), 'Reporte de ventas');
    await mustSee(find.text('Por forma de pago'), 'Por forma de pago');
    await pause();
    String payRow(String key) {
      final f = find.byKey(Key('payment-total-$key'));
      if (f.evaluate().isEmpty) return '<missing>';
      return find
          .descendant(of: f, matching: find.byType(Text))
          .evaluate()
          .map((e) => (e.widget as Text).data ?? '')
          .join(',');
    }

    await tester.ensureVisible(find.text('Por forma de pago'));
    await pause(600);
    final efe = payRow('efectivo'), tra = payRow('transferencia');
    check('e. Por forma de pago: Efectivo 1 venta(s) \$133.33', efe == 'Efectivo,1 venta(s),\$133.33', efe);
    check('e. Por forma de pago: Transferencia 2 venta(s) \$158.33', tra == 'Transferencia,2 venta(s),\$158.33', tra);
    await shot('e1-por-forma-de-pago');
    final lines = <String>{};
    for (var i = 0; i < 6; i++) {
      lines.addAll(find
          .textContaining(RegExp(r'^(Transferencia|Efectivo) · '))
          .evaluate()
          .map((e) => (e.widget as Text).data ?? ''));
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -400));
      await pause(400);
    }
    await shot('e2-detalle-forma-de-pago');
    log('INFO detail payment lines: ${lines.join(' | ')}');
    check('e. Detail shows "Transferencia · Ref. REF-12345"',
        lines.any((l) => l.startsWith('Transferencia · Ref. REF-12345')));
    // The suggested bills come from the caja and are recorded as handed back.
    check('e. Detail shows "Efectivo · Recibido \$140.00 · Cambio \$6.67 (1×5)"',
        lines.contains('Efectivo · Recibido \$140.00 · Cambio \$6.67 (1×5)'));
    await back();

    // ---------------- f. offline cash sale ----------------
    log('STEP f. Offline Efectivo sale (cart from d: 1 x $harina)');
    final k1 = await Process.run('pkill', ['-f', 'spring-boot:run.*55432']);
    final k2 = await Process.run('pkill', ['-f', 'com.kynsoft.report.ReportsApplication']);
    var down = false;
    for (var i = 0; i < 30 && !down; i++) {
      await pause(1000);
      down = (await health()).isEmpty;
    }
    log('INFO backend stopped (pkill exits ${k1.exitCode}/${k2.exitCode}), down=$down');
    await toPayment();
    await plus(20);
    await plus(10);
    final cambioF = footer('Cambio');
    check('f. \$20 + \$10 for \$25.00 -> Cambio \$5.00', cambioF == '\$5.00', cambioF);
    final amountF = await openChangeDialog();
    final billsF = suggestedBills(), coinsF = suggestedCoins();
    check('f. Dialog \$5.00, suggested 5×1, no coins row',
        amountF == '\$5.00' && billsF == '5×1' && coinsF == '<absent>', 'bills=$billsF coins=$coinsF');
    await changeDelivered();
    final offline = await db.rawQuery(
        "select s.id, s.sync_status, s.cobro_id from sales s where s.sync_status <> 'synced'");
    check('f. Offline sale stays pending', offline.length == 1 && offline.first['sync_status'] == 'pending',
        offline.toString());
    await shot('f1-venta-offline-pendiente');
    final offlineCobro = offline.isEmpty ? '' : offline.first['cobro_id'] as String;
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
    final syncF = await uploadSales();
    check('f. Sync after restart uploads the pending sale', syncF.contains('1 ventas sincronizadas'), syncF);
    await shot('f2-sync-tras-reconexion');
    final rowsF1 = await pg(
        "select forma_pago, total, recibido, cambio, desglose, coalesce(desglose_vuelto,'NULL') from pos_cobro where id = '$offlineCobro'");
    check('f. DB pos_cobro created once (EFECTIVO 25 / 30 / 5, desglose_vuelto {5:1})',
        rowsF1.length == 1 && rowsF1.first.startsWith('EFECTIVO|25|30|5|') && rowsF1.first.endsWith('|{"5":1}'),
        rowsF1.join('; '));
    // Second sync: nothing pending, then force a re-send (simulated lost response).
    await back();
    final syncF2 = await uploadSales();
    await back();
    final reset = await db.rawUpdate("update sales set sync_status = 'pending' where id = ?", [offline.first['id']]);
    final syncF3 = await uploadSales();
    await back();
    final countF = await pg("select count(*) from pos_cobro where id = '$offlineCobro'");
    final salidasF = await pg("select count(*) from salida where pos_cobro_id = '$offlineCobro'");
    final totalCobros = int.parse((await pg('select count(*) from pos_cobro')).first);
    check('f. Re-sync creates no duplicate cobro or salida',
        countF.first == '1' && salidasF.first == '1' && totalCobros == cobrosStart + 3,
        'second sync="$syncF2"; forced re-send (reset $reset) ="$syncF3"; pos_cobro rows for id=${countF.first}, '
        'salidas with it=${salidasF.first}, pos_cobro total $cobrosStart->$totalCobros');

    log('=== DONE: ${failures.isEmpty ? 'ALL PASS' : 'FAILURES: ${failures.join(', ')}'} ===');
    expect(failures, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 15)));
}
