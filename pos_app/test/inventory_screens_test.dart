import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_offline/database/database_service.dart';
import 'package:pos_offline/models/models.dart';
import 'package:pos_offline/providers/providers.dart';
import 'package:pos_offline/screens/new_product_screen.dart';
import 'package:pos_offline/screens/stock_entry_screen.dart';
import 'package:pos_offline/services/api_service.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_http_adapter.dart';

late FakeHttpAdapter _adapter;

void _serve(FakeReply Function(RecordedRequest request) handler) {
  _adapter = FakeHttpAdapter(handler);
  ApiService().httpClientAdapter = _adapter;
}

Future<void> _pump(WidgetTester tester, Widget screen) async {
  await tester.runAsync(() async {
    final products = ProductsProvider();
    await products.loadProducts();
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: products,
      child: MaterialApp(home: screen),
    ));
  });
  await tester.pumpAndSettle();
}

/// Taps [finder] twice in a row and lets the requests finish.
Future<void> _doubleTap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  // Taps run in the real async zone so the HTTP fake and sqflite FFI complete.
  await tester.runAsync(() async {
    await tester.tap(finder);
    await tester.tap(finder, warnIfMissed: false);
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pump();
    }
  });
  await tester.pump();
}

void main() {
  sqfliteFfiInit();

  setUp(() async {
    ApiService().configure(baseUrl: 'http://pos.test/api');
    ApiService().setToken('t');
    await DatabaseService().openForTesting(databaseFactoryFfi, inMemoryDatabasePath);
    await DatabaseService().replaceCatalog([
      Product(id: 'afp-1', code: 'ARZ', name: 'Arroz', price: 10, stock: 3, fincaProductoId: 'fp-1',
          almacenFincaProductoId: 'afp-1'),
    ], []);
  });

  group('Entrada de inventario', () {
    Future<void> fill(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('entry-product')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Arroz (ARZ)').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('entry-quantity')), '5');
      await tester.enterText(find.byKey(const Key('entry-cost')), '6,5');
      await tester.enterText(find.byKey(const Key('entry-observation')), 'Compra');
    }

    testWidgets('offline: shows the message and keeps the form data', (tester) async {
      _serve((_) => const FakeReply.error(DioExceptionType.connectionError));
      await _pump(tester, const StockEntryScreen(almacenId: 'alm-1'));
      await fill(tester);

      await _doubleTap(tester, find.byKey(const Key('entry-submit')));

      expect(find.text('Esta operación requiere conexión con el servidor'), findsOneWidget);
      expect(_adapter.requests, hasLength(1));
      expect(find.text('5'), findsOneWidget);
      expect(find.text('6,5'), findsOneWidget);
      expect(find.text('Compra'), findsOneWidget);
    });

    testWidgets('a double tap registers the entry once', (tester) async {
      _serve((request) => switch (request.path) {
            '/almacen/alm-1/entrada' => const FakeReply.ok({'stockNuevo': 8}),
            '/almacen/alm-1/stock' => const FakeReply.ok([]),
            _ => const FakeReply.ok({'data': []}),
          });
      await _pump(tester, const StockEntryScreen(almacenId: 'alm-1'));
      await fill(tester);

      await _doubleTap(tester, find.byKey(const Key('entry-submit')));

      final entries = _adapter.requests.where((r) => r.path == '/almacen/alm-1/entrada').toList();
      expect(entries, hasLength(1));
      expect(entries.single.json['cantidad'], 5.0);
      expect(entries.single.json['costoUnitario'], 6.5);
    });

    testWidgets('quantity must be greater than zero', (tester) async {
      _serve((_) => const FakeReply.ok({}));
      await _pump(tester, const StockEntryScreen(almacenId: 'alm-1'));
      await fill(tester);
      await tester.enterText(find.byKey(const Key('entry-quantity')), '0');

      await _doubleTap(tester, find.byKey(const Key('entry-submit')));

      expect(find.text('La cantidad debe ser mayor que cero.'), findsOneWidget);
      expect(_adapter.requests, isEmpty);
    });
  });

  group('Nuevo producto', () {
    Future<void> fill(WidgetTester tester) async {
      await tester.enterText(find.byKey(const Key('product-code')), 'FRJ01');
      await tester.enterText(find.byKey(const Key('product-name')), 'Frijol');
      await tester.enterText(find.byKey(const Key('product-price')), '12');
      await tester.enterText(find.byKey(const Key('product-price-trabajador')), '10');
      await tester.enterText(find.byKey(const Key('product-price-comedor')), '9');
    }

    testWidgets('offline: shows the message and keeps the form data', (tester) async {
      _serve((_) => const FakeReply.error(DioExceptionType.connectionError));
      await _pump(tester, const NewProductScreen(almacenId: 'alm-1', fincaId: 'finca-1'));
      await fill(tester);

      await _doubleTap(tester, find.byKey(const Key('product-submit')));

      expect(find.text('Esta operación requiere conexión con el servidor'), findsOneWidget);
      expect(_adapter.requests, hasLength(1));
      expect(find.text('FRJ01'), findsOneWidget);
      expect(find.text('Frijol'), findsOneWidget);
    });

    testWidgets('a double tap creates the product once, without cost', (tester) async {
      _serve((request) => switch (request.path) {
            '/producto' => const FakeReply.ok({'id': 'prod-1'}),
            '/finca-producto/asignar' => const FakeReply.ok({'id': 'fp-9'}, status: 201),
            '/almacen/alm-1/asignar-producto' => const FakeReply.ok({'id': 'afp-9'}),
            '/almacen/alm-1/stock' => const FakeReply.ok([]),
            _ => const FakeReply.ok({'data': []}),
          });
      await _pump(tester, const NewProductScreen(almacenId: 'alm-1', fincaId: 'finca-1'));
      await fill(tester);

      await _doubleTap(tester, find.byKey(const Key('product-submit')));

      final creates = _adapter.requests.where((r) => r.path == '/producto').toList();
      expect(creates, hasLength(1));
      expect(creates.single.json.containsKey('precioCosto'), isFalse);
      expect(_adapter.requests.where((r) => r.path.endsWith('/entrada')), isEmpty);
    });
  });
}
