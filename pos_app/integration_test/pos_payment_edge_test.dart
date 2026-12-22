// Edge cases of the Población payment step: exact transfer amount, change (vuelto)
// dialog, coins remainder, small change, bill count dialog, Limpiar, and backward
// compatibility of /api/pos/sync with the 1.3.0 app payload. Requires the backend on
// localhost:9908 and the disposable QA Postgres (docker container `posqa-pg`).
//
// Run (on the real display):
//   cd pos_app && DISPLAY=:0 ~/flutter/bin/flutter test integration_test/pos_payment_edge_test.dart -d linux
//
// Optional env: QA_LOG, QA_PAUSE_MS, QA_SHOTS.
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
import 'package:uuid/uuid.dart';

import 'package:pos_offline/database/database_service.dart';
import 'package:pos_offline/main.dart' as app;
import 'package:pos_offline/widgets/product_grid.dart';

import 'support/caja_helper.dart';

const serverUrl = 'http://localhost:9908/api';
const almacenCentralId = '08432dcd-fe94-49d2-b171-3905e7ca6144';
final scratch = '${Directory.systemTemp.path}/pos-qa';
const harina = 'Harina de Maiz'; // $25.00
const vinagre = 'Vinagre'; // $133.33

final logPath = Platform.environment['QA_LOG'] ?? '$scratch/qa-payment-edge.log';
final shotsDir = Platform.environment['QA_SHOTS'] ?? '$scratch/shots-payment-edge';
final pauseMs = int.tryParse(Platform.environment['QA_PAUSE_MS'] ?? '') ?? 1000;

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

/// JSON POST to the backend; returns (status, decoded body).
Future<(int, dynamic)> postJson(String path, Object body, {String? token}) async {
  final client = HttpClient();
  try {
    final req = await client.postUrl(Uri.parse('$serverUrl$path'));
    req.headers.contentType = ContentType.json;
    if (token != null) req.headers.set('Authorization', 'Bearer $token');
    req.write(jsonEncode(body));
    final res = await req.close();
    final text = await res.transform(utf8.decoder).join();
    return (res.statusCode, text.isEmpty ? null : jsonDecode(text));
  } finally {
    client.close();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('POS payment edge cases', (tester) async {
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
        final texts = find.byType(Text).evaluate().map((e) => (e.widget as Text).data ?? '').where((t) => t.isNotEmpty);
        log('INFO texts on screen: ${texts.take(60).join(' | ')}');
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

    /// Text of a keyed widget ('<absent>' when not shown).
    String keyed(String key) {
      final f = find.byKey(Key(key));
      if (f.evaluate().isEmpty) return '<absent>';
      final w = f.evaluate().first.widget;
      if (w is Text) return w.data ?? '';
      return find
          .descendant(of: f.first, matching: find.byType(Text))
          .evaluate()
          .map((e) => (e.widget as Text).data ?? '')
          .join(',');
    }

    String fieldError(String key) {
      final f = find.byKey(Key(key));
      final tf = tester.widget<TextField>(f);
      return tf.decoration?.errorText ?? '';
    }

    Future<void> addToCart(String name, String qty) async {
      await tester.enterText(searchField, name.substring(0, 5));
      await tester.pump(const Duration(milliseconds: 300));
      await tap(card(name), 'card $name');
      await mustSee(find.byType(AlertDialog), 'add dialog');
      await tester.enterText(inDialog(find.widgetWithText(TextField, 'Cantidad')), qty);
      await pause(300);
      await tap(inDialog(find.text('AGREGAR')), 'AGREGAR');
      await pumpUntil(find.text('VER CARRITO'), seconds: 5);
      await tester.enterText(searchField, '');
      await pause(300);
    }

    Future<void> toPayment() async {
      await tap(find.text('VER CARRITO'), 'VER CARRITO');
      await pause(500);
      await tap(find.text('COMPLETAR VENTA'), 'COMPLETAR VENTA');
      await mustSee(find.text('CONFIRMAR SALIDA'), 'checkout');
      // The previous sale's snackbar sits over the bottom button: dismiss it first.
      ScaffoldMessenger.of(tester.element(find.text('CONFIRMAR SALIDA'))).clearSnackBars();
      await pause(500);
      await tap(find.text('CONFIRMAR SALIDA'), 'CONFIRMAR SALIDA');
      await mustSee(confirmBtn, 'payment screen');
      await pause(500);
    }

    final db = await () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      await databaseFactory.deleteDatabase(
          p.join(await databaseFactory.getDatabasesPath(), 'pos_offline.db'));
      return DatabaseService().database;
    }();

    Future<String> lastCobroId() async {
      final rows = await db.rawQuery('select id from cobros order by created_at desc limit 1');
      return rows.first['id'] as String;
    }

    /// No change due: CONFIRMAR COBRO saves directly (no dialog).
    Future<String> confirmAndGetCobroId() async {
      await tap(confirmBtn, 'CONFIRMAR COBRO');
      await mustSee(find.textContaining('Salida registrada correctamente'), 'sale saved');
      await pause();
      return lastCobroId();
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

    /// CONFIRMAR COBRO with change due: returns (amount, all dialog texts).
    Future<(String, String)> openChangeDialog() async {
      await tap(confirmBtn, 'CONFIRMAR COBRO');
      await mustSee(changeDialog, 'change dialog');
      await pause(400);
      return (keyed('change-dialog-amount'), 'bills=${suggestedBills()} coins=${suggestedCoins()}');
    }

    /// VOLVER: back on the payment screen with nothing saved. Returns evidence.
    Future<(bool, String)> volver() async {
      final before = (await db.query('sales')).length;
      await tap(inDialog(find.text('VOLVER')), 'VOLVER');
      await pause(500);
      final after = (await db.query('sales')).length;
      final ok = !sees(changeDialog) && sees(confirmBtn) && confirmEnabled() && after == before;
      return (ok, 'dialog closed=${!sees(changeDialog)}, payment screen=${sees(confirmBtn)}, local sales $before->$after');
    }

    Future<String> changeDeliveredAndGetCobroId() async {
      await tap(find.byKey(const Key('change-delivered')), 'VUELTO ENTREGADO');
      await mustSee(find.textContaining('Salida registrada correctamente'), 'sale saved');
      await pause();
      return lastCobroId();
    }

    Future<void> grid(String prefix, int bill, String action, [int times = 1]) async {
      for (var i = 0; i < times; i++) {
        await tap(find.byKey(Key('$prefix-$bill-$action')), '$prefix $bill $action');
      }
      await pause(300);
    }

    // ---------------- clean state ----------------
    Directory(shotsDir).createSync(recursive: true);
    for (final f in Directory(shotsDir).listSync()) {
      f.deleteSync();
    }
    File(logPath).writeAsStringSync('');
    log('=== Payment edge run start ===');
    await const FlutterSecureStorage().deleteAll();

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
    final cobros = <String, String>{};

    // ---------------- a. transfer amount ----------------
    log('STEP a. Transferencia amount for \$133.33');
    await addToCart(vinagre, '1');
    await toPayment();
    await tap(find.text('Transferencia'), 'Transferencia');
    await tester.enterText(find.byKey(const Key('payment-reference')), 'EDGE-A1');
    await mustSee(find.byKey(const Key('payment-amount')), 'amount field');
    await tester.enterText(find.byKey(const Key('payment-amount')), '133.34');
    await pause(400);
    final errGreater = fieldError('payment-amount');
    check('a. total+0.01 (133.34): "El importe excede el total a cobrar", confirm disabled',
        errGreater == 'El importe excede el total a cobrar' && !confirmEnabled(), errGreater);
    await shot('a1-transfer-excede');
    await tester.enterText(find.byKey(const Key('payment-amount')), '133.32');
    await pause(400);
    final errSmaller = fieldError('payment-amount');
    check('a. total-0.01 (133.32): "El importe es menor…", confirm disabled',
        errSmaller.startsWith('El importe es menor') && !confirmEnabled(), errSmaller);
    await shot('a2-transfer-menor');
    await tester.enterText(find.byKey(const Key('payment-amount')), '133.33');
    await pause(400);
    check('a. Exact 133.33: no error, confirm enabled',
        fieldError('payment-amount').isEmpty && confirmEnabled(), fieldError('payment-amount'));
    await tester.enterText(find.byKey(const Key('payment-amount')), '133,33');
    await pause(400);
    check('a. Comma decimal "133,33" accepted', fieldError('payment-amount').isEmpty && confirmEnabled(),
        fieldError('payment-amount'));
    await shot('a3-transfer-coma-ok');
    cobros['a'] = await confirmAndGetCobroId();

    // ---------------- b. change dialog ----------------
    log('STEP b. Efectivo \$50 paid with 1 x 100: change dialog');
    await addToCart(harina, '2');
    await toPayment();
    await grid('bill', 100, 'plus');
    check('b. 1x100 for \$50: Cambio \$50.00, no vuelto grid, confirm enabled right away',
        keyed('payment-change') == '\$50.00' && !sees(find.text('Vuelto entregado')) &&
            !sees(find.byKey(const Key('change-50-plus'))) && confirmEnabled(),
        'cambio=${keyed('payment-change')} footer "Vuelto a entregar"=${keyed('change-required')}');
    await shot('b1-cambio-50');
    final (amountB, textB) = await openChangeDialog();
    check('b. Dialog "Entregue el vuelto" \$50.00, suggested 50×1, no coins row',
        amountB == '\$50.00' && textB == 'bills=50×1 coins=<absent>', textB);
    await shot('b2-dialogo-vuelto');
    final (volverB, volverEvB) = await volver();
    check('b. VOLVER keeps the payment screen open and saves nothing', volverB, volverEvB);
    await openChangeDialog();
    cobros['b'] = await changeDeliveredAndGetCobroId();
    check('b. VUELTO ENTREGADO saves the sale', cobros['b'] != null);

    // ---------------- c. coins remainder ----------------
    log('STEP c. Efectivo \$133.33 paid with 140');
    await addToCart(vinagre, '1');
    await toPayment();
    await grid('bill', 100, 'plus');
    await grid('bill', 20, 'plus', 2);
    check('c. Cambio \$6.67, confirm enabled', keyed('payment-change') == '\$6.67' && confirmEnabled(),
        'cambio=${keyed('payment-change')} footer required=${keyed('change-required')} remainder=${keyed('change-remainder')}');
    final (amountC, textC) = await openChangeDialog();
    check('c. Dialog \$6.67, suggested 5×1, coins \$1.67',
        amountC == '\$6.67' && textC == 'bills=5×1 coins=\$1.67', textC);
    await shot('c1-dialogo-vuelto-monedas');
    cobros['c'] = await changeDeliveredAndGetCobroId();

    // ---------------- d1. change of exactly \$5 ----------------
    log('STEP d1. Efectivo \$25 paid with 20 + 10 (cambio 5)');
    await addToCart(harina, '1');
    await toPayment();
    await grid('bill', 20, 'plus');
    await grid('bill', 10, 'plus');
    final (amountD1, textD1) = await openChangeDialog();
    check('d1. Dialog \$5.00, suggested 5×1, no coins row',
        amountD1 == '\$5.00' && textD1 == 'bills=5×1 coins=<absent>', textD1);
    await shot('d1-dialogo-vuelto-un-billete');
    cobros['d1'] = await changeDeliveredAndGetCobroId();

    // ---------------- d3. no change ----------------
    log('STEP d3. Efectivo \$25 paid exactly with 20 + 5: no dialog');
    await addToCart(harina, '1');
    await toPayment();
    await grid('bill', 20, 'plus');
    await grid('bill', 5, 'plus');
    await tap(confirmBtn, 'CONFIRMAR COBRO');
    final savedD3 = await pumpUntil(find.textContaining('Salida registrada correctamente'), seconds: 10);
    check('d3. Exact payment confirms directly, no change dialog', savedD3 && !sees(changeDialog));
    await pause();
    cobros['d3'] = await lastCobroId();

    // ---------------- d2 + e + f on one payment screen ----------------
    log('STEP e. Count dialog (Vinagre \$133.33)');
    await addToCart(vinagre, '1');
    await toPayment();
    await tap(find.byKey(const Key('bill-10-count')), 'count \$10');
    await mustSee(find.byKey(const Key('bill-count-input')), 'count dialog');
    final c0 = tester.widget<TextField>(find.byKey(const Key('bill-count-input'))).controller!;
    check('e. Count dialog opens empty for 0', c0.text.isEmpty, '"${c0.text}"');
    await tester.enterText(find.byKey(const Key('bill-count-input')), '3');
    await tap(inDialog(find.text('Aceptar')), 'Aceptar');
    await pause(400);
    check('e. Typing "3" gives count 3 (\$30.00)',
        keyed('bill-10-count') == '3' && keyed('bill-10-subtotal') == '\$30.00',
        'count=${keyed('bill-10-count')} subtotal=${keyed('bill-10-subtotal')}');
    await tap(find.byKey(const Key('bill-10-count')), 'count \$10 again');
    await mustSee(find.byKey(const Key('bill-count-input')), 'count dialog');
    final c1 = tester.widget<TextField>(find.byKey(const Key('bill-count-input'))).controller!;
    final sel = c1.selection;
    check('e. Reopening shows "3" with the whole text selected',
        c1.text == '3' && sel.start == 0 && sel.end == 1, 'text="${c1.text}" selection=${sel.start}..${sel.end}');
    await shot('e1-dialogo-3-seleccionado');
    // Typing over a full selection replaces it; enterText sets the resulting value.
    await tester.enterText(find.byKey(const Key('bill-count-input')), '1');
    await tap(inDialog(find.text('Aceptar')), 'Aceptar');
    await pause(400);
    check('e. Typing "1" replaces it: count 1', keyed('bill-10-count') == '1', keyed('bill-10-count'));

    log('STEP f. Multi-bill suggestion, then Limpiar');
    await grid('bill', 200, 'plus'); // 210 received, cambio 76.67
    final (amountF, textF) = await openChangeDialog();
    check('f. Cambio \$76.67: suggested 50×1 + 20×1 + 5×1, coins \$1.67',
        amountF == '\$76.67' && textF == 'bills=50×1 + 20×1 + 5×1 coins=\$1.67', textF);
    await shot('f1-dialogo-vuelto-varios-billetes');
    final (volverF, volverEvF) = await volver();
    check('f. VOLVER keeps the payment screen open and saves nothing', volverF, volverEvF);
    final beforeClear = 'recibido=${keyed('payment-received')} bill-10=${keyed('bill-10-count')} bill-200=${keyed('bill-200-count')}';
    await tap(find.text('Limpiar'), 'Limpiar');
    await pause(400);
    check('f. Limpiar clears the received bills',
        keyed('payment-received') == '\$0.00' && keyed('bill-10-count') == '0' && keyed('bill-200-count') == '0' &&
            keyed('payment-missing') == '\$133.33' && !confirmEnabled(),
        'before: $beforeClear; after: recibido=${keyed('payment-received')} falta=${keyed('payment-missing')}');

    log('STEP d2. Cambio below \$5: 133.33 paid with 100+20+10+5 = 135');
    await grid('bill', 100, 'plus');
    await grid('bill', 20, 'plus');
    await grid('bill', 10, 'plus');
    await grid('bill', 5, 'plus');
    check('d2. Cambio \$1.67: no vuelto grid, confirm enabled right away',
        keyed('payment-change') == '\$1.67' && !sees(find.byKey(const Key('change-5-plus'))) && confirmEnabled(),
        'cambio=${keyed('payment-change')}');
    final (amountD2, textD2) = await openChangeDialog();
    check('d2. Dialog \$1.67, no bill rows, coins \$1.67',
        amountD2 == '\$1.67' && textD2 == 'bills= coins=\$1.67', textD2);
    await shot('d2-dialogo-solo-monedas');
    cobros['d2'] = await changeDeliveredAndGetCobroId();

    // ---------------- sync + DB ----------------
    log('STEP sync');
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
    final synced = await pumpUntil(find.textContaining('6 ventas sincronizadas'), seconds: 30);
    check('Sync uploads the 6 sales', synced,
        find.textContaining('sincroniz').evaluate().map((e) => (e.widget as Text).data).join(' / '));
    await pause();
    await tap(find.byType(BackButton), 'back');

    Future<String> cobro(String key) async {
      final rows = await pg("select forma_pago, total, coalesce(recibido::text,'NULL'), coalesce(cambio::text,'NULL'), "
          "coalesce(desglose,'NULL'), coalesce(desglose_vuelto,'NULL') from pos_cobro where id = '${cobros[key]}'");
      return rows.join('; ');
    }

    final ra = await cobro('a');
    check('a. DB: TRANSFERENCIA total 133.33, recibido 133.33, cambio 0', ra == 'TRANSFERENCIA|133.33|133.33|0|NULL|NULL', ra);
    final rb = await cobro('b');
    check('b. DB: desglose {"100":1}, cambio 50, desglose_vuelto {"50":1}', rb == 'EFECTIVO|50|100|50|{"100":1}|{"50":1}', rb);
    final rc = await cobro('c');
    check('c. DB: cambio 6.67, desglose_vuelto {"5":1}', rc == 'EFECTIVO|133.33|140|6.67|{"20":2,"100":1}|{"5":1}', rc);
    final rd1 = await cobro('d1');
    check('d1. DB: cambio 5, desglose_vuelto {"5":1}', rd1 == 'EFECTIVO|25|30|5|{"10":1,"20":1}|{"5":1}', rd1);
    final rd3 = await cobro('d3');
    check('d3. DB: exact payment, cambio 0, desglose_vuelto NULL', rd3 == 'EFECTIVO|25|25|0|{"5":1,"20":1}|NULL', rd3);
    final rd2 = await cobro('d2');
    check('d2. DB: cambio 1.67, desglose_vuelto NULL',
        rd2 == 'EFECTIVO|133.33|135|1.67|{"5":1,"10":1,"20":1,"100":1}|NULL', rd2);

    // ---------------- g. back-compat of /api/pos/sync ----------------
    log('STEP g. Direct /api/pos/sync with 1.3.0-shaped payloads');
    final (loginStatus, loginBody) =
        (await tester.runAsync(() => postJson('/auth/login', {'username': 'admin', 'password': 'admin123'})))!;
    final token = (loginBody as Map)['token'] as String;
    log('INFO login status=$loginStatus');
    final ids = (await pg('''
      select afp.id, fp.id, pr.id, pr.code from almacen_finca_producto afp
      join finca_producto fp on fp.id = afp.finca_producto_id
      join productos pr on pr.id = fp.producto_id
      where afp.almacen_id = '$almacenCentralId' and pr.name = '$harina' ''')).first.split('|');
    final (afpId, fpId, prodId, code) = (ids[0], ids[1], ids[2], ids[3]);
    Map<String, dynamic> sale(String id, {Map<String, dynamic>? cobro}) => {
          'id': id,
          'destino': 'POBLACION',
          'fincaProductoId': fpId,
          'almacenFincaProductoId': afpId,
          'observaciones': 'QA back-compat ${id.substring(0, 8)}',
          'createdAt': DateTime.now().toIso8601String(),
          'items': [
            {
              'productId': prodId,
              'fincaProductoId': fpId,
              'almacenFincaProductoId': afpId,
              'productCode': code,
              'productName': harina,
              'unidadMedida': 'LB',
              'quantity': 1.0,
              'price': 25.0,
              'trabajadorId': null,
              'pagado': false,
            }
          ],
          if (cobro != null) 'cobro': cobro,
        };
    const uuid = Uuid();
    final idA = uuid.v4(), idB = uuid.v4(), idC = uuid.v4(), idD = uuid.v4();
    final cobroA = uuid.v4(), cobroC = uuid.v4();
    final (s1, body1) = (await tester.runAsync(() => postJson('/pos/sync', {
      'sales': [
        sale(idA, cobro: {'id': cobroA, 'formaPago': 'TRANSFERENCIA', 'referencia': 'OLD-130', 'total': 25.0}),
        sale(idB),
      ]
    }, token: token)))!;
    log('INFO batch 1: HTTP $s1 ${jsonEncode(body1)}');
    final results1 = {for (final r in (body1 as Map)['results'] as List) r['posId']: r};
    final dbA = await pg("select s.forma_pago, s.referencia_pago, c.total, coalesce(c.recibido::text,'NULL'), "
        "coalesce(c.cambio::text,'NULL'), coalesce(c.desglose_vuelto,'NULL') "
        "from salida s join pos_cobro c on c.id = s.pos_cobro_id where s.pos_id = '$idA'");
    check('g. 1.3.0 transfer without recibido/desgloseVuelto succeeds',
        s1 == 200 && results1[idA]?['error'] == null && dbA.length == 1 &&
            dbA.first == 'TRANSFERENCIA|OLD-130|25|NULL|NULL|NULL',
        'result=${jsonEncode(results1[idA])}; DB=${dbA.join('; ')}');
    final dbB = await pg("select coalesce(forma_pago,'NULL'), coalesce(pos_cobro_id::text,'NULL') from salida where pos_id = '$idB'");
    check('g. Sale with no cobro succeeds', results1[idB]?['error'] == null && dbB.length == 1 && dbB.first == 'NULL|NULL',
        'result=${jsonEncode(results1[idB])}; DB=${dbB.join('; ')}');

    final (s2, body2) = (await tester.runAsync(() => postJson('/pos/sync', {
      'sales': [
        sale(idC, cobro: {
          'id': cobroC,
          'formaPago': 'TRANSFERENCIA',
          'referencia': 'BAD-AMOUNT',
          'total': 25.0,
          'recibido': 30.0,
        }),
        sale(idD),
      ]
    }, token: token)))!;
    log('INFO batch 2: HTTP $s2 ${jsonEncode(body2)}');
    final results2 = {for (final r in (body2 as Map)['results'] as List) r['posId']: r};
    final dbC = await pg("select count(*) from salida where pos_id = '$idC'");
    final dbCobroC = await pg("select count(*) from pos_cobro where id = '$cobroC'");
    final dbD = await pg("select count(*) from salida where pos_id = '$idD'");
    check('g. Wrong transfer recibido fails only that sale with the exact message',
        results2[idC]?['error'] == 'El importe de la transferencia debe ser igual al total a cobrar.' &&
            dbC.first == '0' && dbCobroC.first == '0',
        'result=${jsonEncode(results2[idC])}; salidas=${dbC.first}; cobros=${dbCobroC.first}');
    check('g. The other sale of the same batch succeeds', results2[idD]?['error'] == null && dbD.first == '1',
        'result=${jsonEncode(results2[idD])}; salidas=${dbD.first}');

    // ---------------- h. multi-bill change dialog layout ----------------
    log('STEP h. Change dialog with many bills: \$133.33 paid with 200 + 100 + 20 = 320');
    await addToCart(vinagre, '1');
    await toPayment();
    await grid('bill', 200, 'plus');
    await grid('bill', 100, 'plus');
    await grid('bill', 20, 'plus');
    final (amountH, textH) = await openChangeDialog();
    check('h. Dialog \$186.67: "Entregue así", suggested 100×1 + 50×1 + 20×1 + 10×1 + 5×1, coins \$1.67',
        amountH == '\$186.67' && sees(find.text('Entregue así')) &&
            textH == 'bills=100×1 + 50×1 + 20×1 + 10×1 + 5×1 coins=\$1.67',
        textH);
    // Rows stacked one under another (same left edge, increasing top), inside the dialog.
    final dialogRect = tester.getRect(find.byType(AlertDialog));
    final rowKeys = ['change-suggest-100', 'change-suggest-50', 'change-suggest-20', 'change-suggest-10',
        'change-suggest-5', 'change-suggest-coins'];
    final rects = [for (final k in rowKeys) tester.getRect(find.byKey(Key(k)))];
    var stacked = true;
    for (var i = 1; i < rects.length; i++) {
      if (rects[i].top < rects[i - 1].bottom - 0.5 || (rects[i].left - rects[0].left).abs() > 0.5) stacked = false;
    }
    final inside = rects.every((r) => dialogRect.contains(r.topLeft) && dialogRect.contains(r.bottomRight - const Offset(0.1, 0.1)));
    check('h. Suggestion rows stacked vertically, aligned and inside the dialog', stacked && inside,
        rects.map((r) => '${r.left.toStringAsFixed(0)},${r.top.toStringAsFixed(0)}-${r.bottom.toStringAsFixed(0)}').join(' / '));
    final screen = tester.getRect(find.byType(MaterialApp));
    final volverRect = tester.getRect(inDialog(find.text('VOLVER')));
    final deliveredRect = tester.getRect(find.byKey(const Key('change-delivered')));
    check('h. VOLVER and VUELTO ENTREGADO fit inside the dialog and the screen',
        [volverRect, deliveredRect].every((r) =>
            dialogRect.contains(r.topLeft) && dialogRect.contains(r.bottomRight - const Offset(0.1, 0.1)) &&
            screen.contains(r.bottomRight - const Offset(0.1, 0.1))),
        'dialog=$dialogRect volver=$volverRect delivered=$deliveredRect screen=$screen');
    await shot('h1-dialogo-vuelto-varios-billetes');
    final (volverH, volverEvH) = await volver();
    check('h. VOLVER keeps the payment screen and saves nothing', volverH, volverEvH);
    await tap(find.byType(BackButton), 'back to checkout');
    await pause(400);
    await tap(find.byType(BackButton), 'back to home');
    await pause(400);

    log('=== DONE: ${failures.isEmpty ? 'ALL PASS' : 'FAILURES: ${failures.join(', ')}'} ===');
    expect(failures, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 15)));
}
