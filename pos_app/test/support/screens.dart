import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_offline/providers/providers.dart';
import 'package:pos_offline/screens/screens.dart';
import 'package:provider/provider.dart';

/// Database calls run on real async time, so let them finish between frames.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 400));
  }
}

Future<void> tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await settle(tester);
}

Future<void> typeKey(WidgetTester tester, String key, String text) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.enterText(find.byKey(Key(key)), text);
  await tester.pump();
}

String textOf(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(Key(key))).data!;

bool isEnabled(WidgetTester tester, String key) =>
    tester.widget<ElevatedButton>(find.byKey(Key(key))).onPressed != null;

/// Pumps [home] with the providers of the app. [now] is the clock of the caja.
/// The view is wider than a phone because the test font is much wider than
/// the real one.
Future<CartProvider> pumpWithProviders(
  WidgetTester tester,
  Widget home, {
  CartProvider? cart,
  DateTime Function() now = DateTime.now,
}) async {
  tester.view.physicalSize = const Size(1800, 2280);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final caja = CashSessionProvider(now: now);
  final theCart = cart ?? CartProvider(canSell: () => caja.isOpenToday);
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider(create: (_) => AuthProvider()),
      ChangeNotifierProvider.value(value: caja),
      ChangeNotifierProvider.value(value: theCart),
      ChangeNotifierProvider(create: (_) => ProductsProvider()),
      ChangeNotifierProvider(create: (_) => SyncProvider()),
    ],
    child: MaterialApp(home: home, routes: {
      '/caja': (_) => const CashSessionScreen(),
      '/almacen': (_) => const AlmacenScreen(),
    }),
  ));
  await settle(tester);
  return theCart;
}
