import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_offline/database/database_service.dart';
import 'package:pos_offline/models/models.dart';
import 'package:pos_offline/screens/screens.dart';
import 'package:pos_offline/widgets/product_grid.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/caja.dart';
import 'support/screens.dart';

final _db = DatabaseService();
final _product = Product(
    id: 'p1', code: 'P1', name: 'Arroz', price: 40, stock: 10, fincaProductoId: 'fp1', almacenFincaProductoId: 'p1');

Future<void> _menu(WidgetTester tester, String option) async {
  await tester.tap(find.byType(PopupMenuButton<String>));
  await settle(tester);
  await tester.tap(find.text(option));
  await settle(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  setUp(() async {
    // No network in tests.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity'), (_) async => 'none');
    await _db.openForTesting(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    await _db.replaceCatalog([_product], []);
  });

  testWidgets('without caja nothing can be sold; opening it shows the products', (tester) async {
    await pumpWithProviders(tester, const HomeScreen());
    expect(find.text('Abra la caja para comenzar a vender'), findsOneWidget);
    expect(find.byType(ProductCard), findsNothing);
    // The rest of the POS stays usable.
    expect(find.byIcon(Icons.cloud_download), findsOneWidget);
    expect(find.byIcon(Icons.sync), findsOneWidget);
    await tester.tap(find.byType(PopupMenuButton<String>));
    await settle(tester);
    for (final option in ['Caja', 'Reporte de ventas', 'Cambiar almacén', 'Cerrar sesión']) {
      expect(find.text(option), findsOneWidget);
    }
    await tester.tapAt(const Offset(5, 700));
    await settle(tester);

    await tapKey(tester, 'caja-blocked-go');
    await tapKey(tester, 'caja-open-confirm');
    await tapKey(tester, 'caja-open-accept');
    await tester.tap(find.byType(BackButton));
    await settle(tester);
    expect(find.byType(ProductCard), findsOneWidget);
    expect(find.byKey(const Key('caja-blocked-go')), findsNothing);
  });

  testWidgets('a caja from another day must be closed first', (tester) async {
    await tester.runAsync(() => openTestCaja(at: DateTime.now().subtract(const Duration(days: 1))));
    await pumpWithProviders(tester, const HomeScreen());
    expect(find.text('Cierre la caja anterior para comenzar a vender'), findsOneWidget);
    expect(find.byType(ProductCard), findsNothing);
  });

  testWidgets('when the day changes, adding is refused and the cart is kept', (tester) async {
    var now = DateTime.now();
    await tester.runAsync(() => openTestCaja(at: now));
    final cart = await pumpWithProviders(tester, const HomeScreen(), now: () => now);
    expect(cart.addProduct(_product), isTrue);
    await settle(tester);

    now = now.add(const Duration(days: 1));
    await tester.tap(find.byType(ProductCard));
    await settle(tester);
    expect(find.text('AGREGAR'), findsNothing);
    expect(find.text('Cierre la caja anterior para comenzar a vender'), findsOneWidget);
    expect(cart.itemCount, 1);
  });

  testWidgets('the day change is noticed when the app resumes', (tester) async {
    var now = DateTime.now();
    await tester.runAsync(() => openTestCaja(at: now));
    await pumpWithProviders(tester, const HomeScreen(), now: () => now);
    expect(find.byType(ProductCard), findsOneWidget);

    now = now.add(const Duration(days: 1));
    for (final state in [
      AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused,
      AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await settle(tester);
    expect(find.byType(ProductCard), findsNothing);
  });

  testWidgets('the almacén cannot be changed with the caja open', (tester) async {
    await tester.runAsync(openTestCaja);
    await pumpWithProviders(tester, const HomeScreen());
    await _menu(tester, 'Cambiar almacén');
    expect(find.text('Cierre la caja antes de cambiar el almacén.'), findsOneWidget);
    expect(find.text('CONTINUAR'), findsNothing);
  });

  testWidgets('without a catalog the caja comes first, then the download is offered', (tester) async {
    await tester.runAsync(_db.clearCatalog);
    await pumpWithProviders(tester, const HomeScreen());
    expect(find.text('Abra la caja para comenzar a vender'), findsOneWidget);
    await tapKey(tester, 'caja-blocked-go');
    await tapKey(tester, 'caja-open-confirm');
    await tapKey(tester, 'caja-open-accept');
    await tester.tap(find.byType(BackButton));
    await settle(tester);
    expect(find.text('DESCARGAR PRODUCTOS'), findsOneWidget);
  });
}
