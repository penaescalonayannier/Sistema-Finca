import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_offline/database/database_service.dart';
import 'package:pos_offline/models/models.dart';
import 'package:pos_offline/providers/providers.dart';
import 'package:pos_offline/screens/screens.dart';
import 'package:pos_offline/services/services.dart';
import 'package:pos_offline/widgets/cash_status_banner.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/caja.dart';
import 'support/fake_http_adapter.dart';
import 'support/screens.dart';

final _db = DatabaseService();
final _yesterday = DateTime.now().subtract(const Duration(days: 1));

final _product = Product(
    id: 'p1', code: 'P1', name: 'Arroz', price: 40, stock: 10, fincaProductoId: 'fp1', almacenFincaProductoId: 'p1');

Future<void> _openSession(WidgetTester tester, Map<int, int> bills, {DateTime? at}) =>
    tester.runAsync(() => openTestCaja(at: at, bills: bills));

final _soldOut = Product(id: 'p2', code: 'P2', name: 'Yuca', price: 5, unidadMedida: 'LB');

/// A cart prepared before the caja is checked, like one kept from earlier.
CartProvider _cartWithProduct({CartProvider? cart}) => (cart ?? CartProvider())..addProduct(_product);

void _serve(FakeReply Function(RecordedRequest request) handler) =>
    ApiService().httpClientAdapter = FakeHttpAdapter(handler);

FakeReply _catalogReply(RecordedRequest request) => request.path.endsWith('/stock')
    ? const FakeReply.ok([
        {'id': 'afp-1', 'productoCode': 'ARZ', 'productoName': 'Arroz', 'productoPrice': 10, 'stock': 6},
      ])
    : const FakeReply.ok({'data': []});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    ApiService().configure(baseUrl: 'http://pos.test/api');
    await AuthService().saveAlmacen(Almacen(id: 'alm-1', nombre: 'Central'), fincaId: 'f1');
    await _db.openForTesting(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    await _db.replaceCatalog([_product, _soldOut], []);
  });

  testWidgets('opens the caja with counted bills and coins', (tester) async {
    await pumpWithProviders(tester, const CashSessionScreen());
    await tapKey(tester, 'open-50-plus');
    await tapKey(tester, 'open-50-plus');
    await typeKey(tester, 'caja-open-coins', '-1');
    expect(isEnabled(tester, 'caja-open-confirm'), isFalse);
    await typeKey(tester, 'caja-open-coins', '3,50');
    expect(textOf(tester, 'caja-open-total'), '\$103.50');

    await tapKey(tester, 'caja-open-confirm');
    await tapKey(tester, 'caja-open-accept');

    expect(textOf(tester, 'caja-opening-total'), '\$103.50');
    expect(textOf(tester, 'caja-expected-total'), '\$103.50');
    expect(textOf(tester, 'caja-row-50-expected'), '2');
    expect(textOf(tester, 'caja-row-coins-expected'), '\$3.50');
  });

  testWidgets('an opening of 0 needs confirmation', (tester) async {
    await pumpWithProviders(tester, const CashSessionScreen());
    await tapKey(tester, 'caja-open-confirm');
    expect(find.textContaining('sin dinero'), findsOneWidget);
    await tester.tap(find.text('VOLVER'));
    await settle(tester);
    expect(find.byKey(const Key('caja-open-confirm')), findsOneWidget);
    await tapKey(tester, 'caja-open-confirm');
    await tapKey(tester, 'caja-open-accept');
    expect(textOf(tester, 'caja-expected-total'), '\$0.00');
  });

  testWidgets('a difference blocks the closing until it is explained', (tester) async {
    await _openSession(tester, {50: 2});
    await pumpWithProviders(tester, const CashSessionScreen());
    await tapKey(tester, 'caja-close-start');
    await tapKey(tester, 'close-50-plus');

    expect(textOf(tester, 'caja-result'), 'Faltante \$50.00');
    expect(textOf(tester, 'caja-row-50-difference'), '-1');
    expect(isEnabled(tester, 'caja-close-confirm'), isFalse);

    await typeKey(tester, 'caja-close-notes', 'Se perdió un billete');
    expect(isEnabled(tester, 'caja-close-confirm'), isTrue);
    await tapKey(tester, 'caja-close-confirm');
    await tapKey(tester, 'caja-close-accept');

    expect(find.text('Detalle del cierre'), findsOneWidget);
    expect(textOf(tester, 'caja-detail-notes'), 'Se perdió un billete');

    // Back: closed, and the closing is in the history.
    await tester.tap(find.byType(BackButton));
    await settle(tester);
    expect(find.byKey(const Key('caja-open-confirm')), findsOneWidget);
    await tapKey(tester, 'caja-history');
    expect(find.text('Faltante \$50.00'), findsOneWidget);
  });

  testWidgets('other bills with the same total square, and a surplus is shown', (tester) async {
    await _openSession(tester, {50: 2});
    await pumpWithProviders(tester, const CashSessionScreen());
    await tapKey(tester, 'caja-close-start');
    await tapKey(tester, 'close-100-plus');
    expect(textOf(tester, 'caja-result'), 'Cuadra');
    expect(textOf(tester, 'caja-row-50-difference'), '-2');
    expect(textOf(tester, 'caja-row-100-difference'), '+1');
    expect(isEnabled(tester, 'caja-close-confirm'), isTrue);

    await tapKey(tester, 'close-5-plus');
    expect(textOf(tester, 'caja-result'), 'Sobrante \$5.00');
    expect(isEnabled(tester, 'caja-close-confirm'), isFalse);
  });

  testWidgets('home banner shows the state', (tester) async {
    await _openSession(tester, {50: 1}, at: _yesterday);
    await pumpWithProviders(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => Column(children: [
            const CashStatusBanner(),
            TextButton(onPressed: context.read<CashSessionProvider>().refresh, child: const Text('refresh')),
          ]),
        ),
      ),
    );
    expect(find.byKey(const Key('caja-status')), findsNothing);
    await tester.tap(find.text('refresh'));
    await settle(tester);
    expect(find.text('Caja de un día anterior sin cerrar'), findsOneWidget);
    await tapKey(tester, 'caja-status');
    expect(find.byKey(const Key('caja-stale')), findsOneWidget);
  });

  group('checkout gate', () {
    testWidgets('without caja: cancelling keeps the cart, opening goes on to the payment', (tester) async {
      final cart = await pumpWithProviders(tester, const CheckoutScreen(), cart: _cartWithProduct());

      await tester.tap(find.text('CONFIRMAR SALIDA'));
      await settle(tester);
      expect(find.text('Caja cerrada'), findsOneWidget);
      await tester.tap(find.text('CANCELAR'));
      await settle(tester);
      expect(find.byType(PaymentScreen), findsNothing);
      expect(cart.itemCount, 1);

      await tester.tap(find.text('CONFIRMAR SALIDA'));
      await settle(tester);
      await tapKey(tester, 'caja-gate-go');
      await tapKey(tester, 'caja-open-confirm');
      await tapKey(tester, 'caja-open-accept');
      expect(find.byType(PaymentScreen), findsOneWidget);
      expect(cart.itemCount, 1);
    });

    testWidgets('a caja from another day must be closed first', (tester) async {
      await _openSession(tester, {}, at: _yesterday);
      final cart = await pumpWithProviders(tester, const CheckoutScreen(), cart: _cartWithProduct());

      await tester.tap(find.text('CONFIRMAR SALIDA'));
      await settle(tester);
      expect(find.text('Caja sin cerrar'), findsOneWidget);
      await tapKey(tester, 'caja-gate-go');
      expect(find.byKey(const Key('caja-open-confirm')), findsNothing);
      await tapKey(tester, 'caja-close-start');
      await tapKey(tester, 'caja-close-confirm');
      await tapKey(tester, 'caja-close-accept');
      await tester.tap(find.byType(BackButton));
      await settle(tester);
      await tapKey(tester, 'caja-open-confirm');
      await tapKey(tester, 'caja-open-accept');
      expect(find.byType(PaymentScreen), findsOneWidget);
      expect(cart.itemCount, 1);
    });

    testWidgets('a cash sale records its change and reaches the drawer', (tester) async {
      await _openSession(tester, {50: 1, 20: 3});
      final cart = await pumpWithProviders(tester, const CheckoutScreen(), cart: _cartWithProduct());
      // Double tap: a single payment screen.
      await tester.tap(find.text('CONFIRMAR SALIDA'));
      await tester.tap(find.text('CONFIRMAR SALIDA'));
      await settle(tester);
      expect(find.byType(PaymentScreen, skipOffstage: false), findsOneWidget);

      await tapKey(tester, 'bill-100-plus');
      await tapKey(tester, 'payment-confirm');
      expect(textOf(tester, 'change-suggest-20-count'), '× 3');
      await tapKey(tester, 'change-delivered');

      final expectation = await tester.runAsync(() async =>
          _db.getCashExpectation((await _db.getOpenCashSession())!));
      expect(expectation!.total, 150);
      expect(expectation.bills, {50: 1, 100: 1});
      expect(cart.isEmpty, isTrue);
    });

    testWidgets('every destino needs the caja', (tester) async {
      final cart = _cartWithProduct(
          cart: CartProvider(
              enabledDestinos: const {DestinoSalida.comedor}, initialDestino: DestinoSalida.comedor));
      await pumpWithProviders(tester, const Scaffold(body: CheckoutScreen()), cart: cart);
      await tester.tap(find.text('CONFIRMAR SALIDA'));
      await settle(tester);
      expect(find.text('Caja cerrada'), findsOneWidget);
      expect(cart.itemCount, 1);
      await tapKey(tester, 'caja-gate-go');
      await tapKey(tester, 'caja-open-confirm');
      await tapKey(tester, 'caja-open-accept');
      expect(cart.isEmpty, isTrue); // no payment screen for this destino
      expect(await tester.runAsync(_db.getPendingSalesCount), 1);
    });
  });

  group('inventory', () {
    testWidgets('opening shows what is held, with counts and value', (tester) async {
      await pumpWithProviders(tester, const CashSessionScreen());
      expect(textOf(tester, 'inventory-products'), '2 productos');
      expect(textOf(tester, 'inventory-out-of-stock'), '1 agotado');
      expect(textOf(tester, 'inventory-value'), '\$400.00');
      expect(textOf(tester, 'inventory-p1-stock'), '10 UN');
      expect(textOf(tester, 'inventory-p2-stock'), '0 LB');
      expect(textOf(tester, 'inventory-in-stock-title'), 'Con existencias (1)');
      expect(textOf(tester, 'inventory-no-stock-title'), 'Sin existencias (1)');
    });

    testWidgets('without a catalog: a failed download keeps the count and the caja opens', (tester) async {
      await tester.runAsync(_db.clearCatalog);
      _serve((_) => const FakeReply.error(DioExceptionType.connectionError));
      await pumpWithProviders(tester, const CashSessionScreen());
      expect(find.byKey(const Key('inventory-not-downloaded')), findsOneWidget);
      await tapKey(tester, 'open-50-plus');

      await tapKey(tester, 'inventory-download');
      expect(textOf(tester, 'inventory-download-error'),
          'No se pudieron descargar los productos: Sin conexión con el servidor');
      expect(textOf(tester, 'caja-open-total'), '\$50.00');
      expect(isEnabled(tester, 'caja-open-confirm'), isTrue);

      await tapKey(tester, 'caja-open-confirm');
      await tapKey(tester, 'caja-open-accept');
      expect(textOf(tester, 'inventory-pending'), 'Inventario inicial pendiente de descargar');

      // The first download completes it.
      _serve(_catalogReply);
      await tapKey(tester, 'inventory-download');
      expect(find.byKey(const Key('inventory-pending')), findsNothing);
      expect(textOf(tester, 'inventory-afp-1-current'), '6');
    });

    testWidgets('with a catalog it can be refreshed before opening', (tester) async {
      _serve(_catalogReply);
      await pumpWithProviders(tester, const CashSessionScreen());
      expect(textOf(tester, 'inventory-p1-stock'), '10 UN');
      await tapKey(tester, 'open-20-plus');
      await tapKey(tester, 'inventory-download');
      expect(textOf(tester, 'inventory-afp-1-stock'), '6 UN');
      expect(textOf(tester, 'caja-open-total'), '\$20.00');
    });

    testWidgets('closed while pending: history says that no inventory was recorded', (tester) async {
      await tester.runAsync(_db.clearCatalog);
      await _openSession(tester, {});
      await pumpWithProviders(tester, const CashSessionScreen());
      await tapKey(tester, 'caja-close-start');
      expect(find.byKey(const Key('inventory-pending')), findsOneWidget);
      await tapKey(tester, 'caja-close-confirm');
      await tapKey(tester, 'caja-close-accept');
      expect(find.byKey(const Key('inventory-not-recorded')), findsOneWidget);
    });

    testWidgets('an empty catalog that was downloaded is not shown as pending', (tester) async {
      await tester.runAsync(_db.clearCatalog);
      await _openSession(tester, {});
      await tester.runAsync(() => _db.replaceCatalog([], []));
      await pumpWithProviders(tester, const CashSessionScreen());
      expect(find.byKey(const Key('inventory-empty')), findsOneWidget);
      expect(find.byKey(const Key('inventory-pending')), findsNothing);
    });

    testWidgets('open caja, closing and history show the movement', (tester) async {
      await _openSession(tester, {});
      await tester.runAsync(() => _db.replaceCatalog([
            Product(id: 'p1', code: 'P1', name: 'Arroz', price: 40, stock: 12.5),
            _soldOut,
          ], []));
      await pumpWithProviders(tester, const CashSessionScreen());
      void expectMovement() {
        expect(textOf(tester, 'inventory-p1-initial'), '10');
        expect(textOf(tester, 'inventory-p1-sold'), '0');
        expect(textOf(tester, 'inventory-p1-adjustment'), '+2.50');
        expect(textOf(tester, 'inventory-p1-current'), '12.50');
      }

      expectMovement();
      await tapKey(tester, 'caja-close-start');
      expectMovement();
      await tapKey(tester, 'caja-close-confirm');
      await tapKey(tester, 'caja-close-accept');
      expect(find.text('Detalle del cierre'), findsOneWidget);
      expectMovement();
    });

    testWidgets('a session from an older version says that it has no inventory', (tester) async {
      await _openSession(tester, {});
      await tester.runAsync(
          () async => (await _db.database).update('cash_sessions', {'inventory_status': null}));
      await pumpWithProviders(tester, const CashSessionScreen());
      expect(find.byKey(const Key('inventory-unavailable')), findsOneWidget);
      expect(find.byKey(const Key('inventory-p1-initial')), findsNothing);
    });
  });
}
