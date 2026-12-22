import 'package:flutter_test/flutter_test.dart';
import 'package:pos_offline/models/models.dart';

CashCount _bills(Map<int, int> bills) => CashCount(bills);

CashSession _session({Map<int, int> bills = const {}, double coins = 0}) =>
    CashSession(openedAt: DateTime(2026, 12, 22, 8), openedBy: 'ana', openingBills: bills, openingCoins: coins);

void _expectBalanced(CashExpectation e) =>
    expect(toCents(billsAmount(e.bills)) + toCents(e.coins), toCents(e.total));

void main() {
  group('CashExpectation', () {
    test('without sales it is the opening balance', () {
      final e = CashExpectation.of(_session(bills: {100: 2, 5: 1}, coins: 3.5), []);
      expect(e.total, 208.5);
      expect(e.bills, {100: 2, 5: 1});
      expect(e.coins, 3.5);
      expect(e.salesCount, 0);
    });

    test('adds received bills and subtracts the recorded change', () {
      final cobro = Cobro.cash(total: 40, cash: _bills({100: 1}), vuelto: _bills({20: 3}));
      final e = CashExpectation.of(_session(bills: {50: 1, 20: 3}), [cobro]);
      expect(e.cashSales, 40);
      expect(e.total, 150);
      expect(e.bills, {50: 1, 100: 1});
      expect(e.coins, 0);
    });

    test('unrecorded change falls back to the suggestion and coins cover the rest', () {
      final cobro = Cobro.cash(total: 133.33, cash: _bills({100: 1, 20: 2}));
      final e = CashExpectation.of(_session(bills: {5: 2}, coins: 10), [cobro]);
      expect(e.total, 153.33);
      expect(e.bills, {5: 1, 20: 2, 100: 1});
      expect(e.coins, 8.33);
      _expectBalanced(e);
    });

    test('transfers are reported but never enter the drawer', () {
      final e = CashExpectation.of(_session(bills: {10: 1}), [
        Cobro.transfer(total: 500, referencia: 'REF-1', importe: 500),
        Cobro.cash(total: 20, cash: _bills({20: 1})),
      ]);
      expect(e.transferSales, 500);
      expect(e.cashSales, 20);
      expect(e.total, 30);
      expect(e.salesCount, 2);
    });

    test('negative counts are kept and still balance; they are not available', () {
      final e = CashExpectation.of(_session(), [Cobro.cash(total: 50, cash: _bills({100: 1}))]);
      expect(e.bills, {50: -1, 100: 1});
      expect(e.total, 50);
      _expectBalanced(e);
      expect(e.availableBills.breakdown, {100: 1});
    });

    test('many sales with fractions of a cent do not drift', () {
      final cobros = [
        for (var i = 0; i < 300; i++) Cobro.cash(total: 33.333333, cash: _bills({20: 2})),
      ];
      final e = CashExpectation.of(_session(coins: 1000), cobros);
      expect(e.cashSales, 9999);
      _expectBalanced(e);
    });
  });

  test('CashCheck compares in cents', () {
    final e = CashExpectation.of(_session(bills: {10: 1}, coins: 0.3), []);
    expect(CashCheck(expectation: e, bills: const {5: 2}, coins: 0.1 + 0.2).squares, isTrue);
    expect(CashCheck(expectation: e, bills: const {10: 1}, coins: 0).difference, -0.3);
    expect(cashResultLabel(0), 'Cuadra');
    expect(cashResultLabel(5), 'Sobrante');
    expect(cashResultLabel(-5), 'Faltante');
  });

  group('suggestChangeFromDrawer', () {
    test('backtracks when the largest bill leads nowhere', () {
      expect(suggestChangeFromDrawer(60, _bills({50: 1, 20: 3})), {20: 3});
      expect(suggestChangeFromDrawer(110, _bills({50: 2, 20: 3})), {50: 1, 20: 3});
      expect(suggestChangeFromDrawer(600, _bills({500: 1, 200: 3})), {200: 3});
    });

    test('respects the available count and prefers large bills', () {
      expect(suggestChangeFromDrawer(200, _bills({100: 1, 50: 1, 10: 9})), {100: 1, 50: 1, 10: 5});
      expect(suggestChangeFromDrawer(76.67, _bills({50: 2, 20: 2, 5: 2})), {50: 1, 20: 1, 5: 1});
    });

    test('is null when the exact change is impossible and empty for coins only', () {
      expect(suggestChangeFromDrawer(30, _bills({50: 1, 20: 1})), isNull);
      expect(suggestChangeFromDrawer(30, const CashCount()), isNull);
      expect(suggestChangeFromDrawer(1.67, const CashCount()), isEmpty);
    });

    test('matches an exhaustive search on small drawers', () {
      for (var mask = 0; mask < 256; mask++) {
        final drawer = {5: mask & 3, 10: (mask >> 2) & 3, 20: (mask >> 4) & 3, 50: (mask >> 6) & 3};
        final reachable = <int>{0};
        drawer.forEach((bill, count) {
          final before = reachable.toList();
          for (var n = 1; n <= count; n++) {
            reachable.addAll(before.map((amount) => amount + n * bill));
          }
        });
        for (var amount = 5; amount <= 260; amount += 5) {
          final result = suggestChangeFromDrawer(amount.toDouble(), _bills(drawer));
          expect(result != null, reachable.contains(amount), reason: '$amount from $drawer');
          if (result != null) {
            expect(billsAmount(result), amount);
            result.forEach((bill, count) => expect(count, lessThanOrEqualTo(drawer[bill]!)));
          }
        }
      }
    });

    test('stays fast with a full drawer and large amounts', () {
      final watch = Stopwatch()..start();
      final full = {for (final d in denominaciones) d: 5000};
      expect(billsAmount(suggestChangeFromDrawer(9999995, _bills(full))!), 9999995);
      final awkward = _bills({20000: 3, 5000: 7, 2000: 999, 500: 1, 200: 999, 50: 1, 20: 999});
      for (var amount = 900000; amount < 1000000; amount += 5) {
        suggestChangeFromDrawer(amount.toDouble(), awkward);
      }
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });
  });
}
