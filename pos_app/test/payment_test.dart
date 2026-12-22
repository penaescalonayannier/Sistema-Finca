import 'package:flutter_test/flutter_test.dart';
import 'package:pos_offline/models/models.dart';

void main() {
  group('cash calculator', () {
    test('denominations are the listed bills', () {
      expect(denominaciones, [5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000]);
    });

    test('subtotal, received, change and missing', () {
      final cash = const CashCount().withCount(100, 2).withCount(20, 3).withCount(5, 1);

      expect(cash.countOf(100), 2);
      expect(cash.countOf(50), 0);
      expect(cash.subtotal(100), 200);
      expect(cash.subtotal(20), 60);
      expect(cash.received, 265);
      expect(cash.change(250.5), closeTo(14.5, 1e-9));
      expect(cash.missing(250.5), 0);
      expect(cash.missing(300), 35);
      expect(cash.change(300), 0);
    });

    test('can confirm only when received covers the total', () {
      final cash = const CashCount().withCount(100, 1);

      expect(cash.canConfirm(100), isTrue);
      expect(cash.canConfirm(99.99), isTrue);
      expect(cash.canConfirm(100.01), isFalse);
      expect(const CashCount().canConfirm(10), isFalse);
    });

    test('increment, decrement never below zero, clear', () {
      var cash = const CashCount().increment(50).increment(50).decrement(50);
      expect(cash.countOf(50), 1);
      cash = cash.decrement(50).decrement(50);
      expect(cash.countOf(50), 0);
      expect(const CashCount().withCount(10, -4).countOf(10), 0);
      expect(const CashCount().withCount(10, 3).cleared().received, 0);
    });

    test('breakdown keeps only bills with a count', () {
      final cash = const CashCount().withCount(100, 1).withCount(20, 0).withCount(5, 2);
      expect(cash.breakdown, {5: 2, 100: 1});
    });

    test('ignores denominations that are not bills', () {
      expect(() => const CashCount().withCount(3, 1), throwsArgumentError);
    });
  });

  group('transfer reference', () {
    test('trimmed, at least 4 chars of letters, digits or dashes', () {
      for (final valid in ['ABCD', ' 12-34 ', 'ref-2026-0001', 'a1b2']) {
        expect(isValidTransferReference(valid), isTrue, reason: valid);
      }
      for (final invalid in ['', '   ', 'AB1', 'AB 12', 'AB_12', 'Ñ123', 'ab12!']) {
        expect(isValidTransferReference(invalid), isFalse, reason: invalid);
      }
    });
  });

  group('transfer amount', () {
    test('must equal the total at cent precision', () {
      expect(checkTransferAmount(150, 150), TransferAmountCheck.valid);
      expect(checkTransferAmount(133.330000001, 133.33), TransferAmountCheck.valid);
      expect(checkTransferAmount(133.33, 133.330000001), TransferAmountCheck.valid);
      expect(checkTransferAmount(0.1 + 0.2, 0.3), TransferAmountCheck.valid);
      expect(checkTransferAmount(150.01, 150), TransferAmountCheck.greater);
      expect(checkTransferAmount(149.99, 150), TransferAmountCheck.smaller);
      expect(checkTransferAmount(null, 150), TransferAmountCheck.missing);
      expect(checkTransferAmount(double.nan, 150), TransferAmountCheck.invalid);
    });

    test('inline messages', () {
      expect(TransferAmountCheck.greater.message, 'El importe excede el total a cobrar');
      expect(TransferAmountCheck.smaller.message, 'El importe es menor que el total a cobrar');
      expect(TransferAmountCheck.valid.message, isNull);
      expect(TransferAmountCheck.missing.message, isNull);
    });
  });

  group('change (vuelto)', () {
    test('the deliverable change is the cambio rounded down to the smallest bill (5)', () {
      expect(smallestBill, 5);
      expect(deliverableChange(20), 20);
      expect(deliverableChange(6.67), 5);
      expect(deliverableChange(4.99), 0);
      expect(deliverableChange(0), 0);
      expect(deliverableChange(0.1 + 0.2 + 14.7), 15);
      expect(changeRemainder(6.67), closeTo(1.67, 1e-9));
      expect(changeRemainder(20), 0);
    });

    test('exact change is valid', () {
      final check = ChangeCheck(cambio: 20, vuelto: const CashCount().withCount(10, 1).withCount(5, 2));
      expect(check.required, 20);
      expect(check.registered, 20);
      expect(check.missing, 0);
      expect(check.excess, 0);
      expect(check.isValid, isTrue);
    });

    test('short and excess change are invalid', () {
      final short = ChangeCheck(cambio: 20, vuelto: const CashCount().withCount(10, 1));
      expect(short.missing, 10);
      expect(short.isValid, isFalse);
      final excess = ChangeCheck(cambio: 20, vuelto: const CashCount().withCount(50, 1));
      expect(excess.excess, 30);
      expect(excess.isValid, isFalse);
    });

    test('cents of the change are left to coins', () {
      final check = ChangeCheck(cambio: 6.67, vuelto: const CashCount().withCount(5, 1));
      expect(check.required, 5);
      expect(check.remainder, closeTo(1.67, 1e-9));
      expect(check.isValid, isTrue);
      expect(const ChangeCheck(cambio: 3.5, vuelto: CashCount()).isValid, isTrue);
      expect(ChangeCheck(cambio: 3.5, vuelto: const CashCount().withCount(5, 1)).isValid, isFalse);
    });

    test('bills are needed only when the change reaches the smallest bill', () {
      expect(const ChangeCheck(cambio: 3.5, vuelto: CashCount()).needsBills, isFalse);
      expect(const ChangeCheck(cambio: 4.99, vuelto: CashCount()).needsBills, isFalse);
      expect(const ChangeCheck(cambio: 5, vuelto: CashCount()).needsBills, isTrue);
      expect(const ChangeCheck(cambio: 6.67, vuelto: CashCount()).needsBills, isTrue);
      expect(const ChangeCheck(cambio: 0, vuelto: CashCount()).needsBills, isFalse);
    });

    test('suggests the fewest bills for the change, leaving cents to coins', () {
      expect(suggestChangeBills(20), {20: 1});
      expect(suggestChangeBills(185), {100: 1, 50: 1, 20: 1, 10: 1, 5: 1});
      expect(suggestChangeBills(6.67), {5: 1});
      expect(suggestChangeBills(3.5), isEmpty);
      expect(suggestChangeBills(0), isEmpty);
      expect(suggestChangeBills(40000), {20000: 2});
    });

    test('no change needed', () {
      const check = ChangeCheck(cambio: 0, vuelto: CashCount());
      expect(check.needsChange, isFalse);
      expect(check.isValid, isTrue);
      expect(ChangeCheck(cambio: 0, vuelto: const CashCount().withCount(5, 1)).isValid, isFalse);
    });
  });

  group('Cobro', () {
    test('cash cobro with the change given back', () {
      final cobro = Cobro.cash(
        total: 133.33,
        cash: const CashCount().withCount(100, 1).withCount(20, 2),
        vuelto: const CashCount().withCount(5, 1),
      );

      expect(cobro.cambio, closeTo(6.67, 1e-9));
      expect(cobro.desgloseVuelto, {5: 1});
      expect(cobro.toApiJson()['desgloseVuelto'], {'5': 1});
      final back = Cobro.fromDbMap(cobro.toDbMap());
      expect(back.desgloseVuelto, {5: 1});
    });

    test('cash cobro whose change does not match is rejected', () {
      expect(
        () => Cobro.cash(
          total: 30,
          cash: const CashCount().withCount(50, 1),
          vuelto: const CashCount().withCount(10, 1),
        ),
        throwsArgumentError,
      );
    });

    test('cash cobro without change stores no change breakdown', () {
      final cobro = Cobro.cash(total: 50, cash: const CashCount().withCount(50, 1), vuelto: const CashCount());
      expect(cobro.desgloseVuelto, isNull);
      expect(cobro.toApiJson().containsKey('desgloseVuelto'), isFalse);
    });

    test('transfer with amount stores it as received with no change', () {
      final cobro = Cobro.transfer(total: 133.33, referencia: 'AB-1234', importe: 133.330000001);

      expect(cobro.recibido, 133.33);
      expect(cobro.cambio, 0);
      expect(cobro.toApiJson(), {
        'id': cobro.id,
        'formaPago': 'TRANSFERENCIA',
        'referencia': 'AB-1234',
        'total': 133.33,
        'recibido': 133.33,
        'cambio': 0.0,
      });
    });

    test('transfer with a different amount is rejected', () {
      expect(() => Cobro.transfer(total: 100, referencia: 'AB-1234', importe: 100.01), throwsArgumentError);
      expect(() => Cobro.transfer(total: 100, referencia: 'AB-1234', importe: 99.99), throwsArgumentError);
    });

    test('transfer cobro and its sync payload', () {
      final cobro = Cobro.transfer(total: 120.5, referencia: ' AB-1234 ');

      expect(cobro.formaPago, FormaPago.transferencia);
      expect(cobro.referencia, 'AB-1234');
      expect(cobro.toApiJson(), {
        'id': cobro.id,
        'formaPago': 'TRANSFERENCIA',
        'referencia': 'AB-1234',
        'total': 120.5,
      });
    });

    test('cash cobro computes the change and serializes the breakdown', () {
      final cobro = Cobro.cash(total: 130, cash: const CashCount().withCount(100, 1).withCount(50, 1));

      expect(cobro.recibido, 150);
      expect(cobro.cambio, 20);
      expect(cobro.toApiJson(), {
        'id': cobro.id,
        'formaPago': 'EFECTIVO',
        'total': 130.0,
        'recibido': 150.0,
        'cambio': 20.0,
        'desglose': {'50': 1, '100': 1},
      });
    });

    test('a cash cobro that does not cover the total is rejected', () {
      expect(() => Cobro.cash(total: 200, cash: const CashCount().withCount(100, 1)), throwsArgumentError);
    });

    test('an invalid transfer reference is rejected', () {
      expect(() => Cobro.transfer(total: 10, referencia: 'x'), throwsArgumentError);
    });

    test('db round trip', () {
      final cobro = Cobro.cash(total: 30, cash: const CashCount().withCount(20, 2));
      final back = Cobro.fromDbMap(cobro.toDbMap());

      expect(back.id, cobro.id);
      expect(back.formaPago, FormaPago.efectivo);
      expect(back.recibido, 40);
      expect(back.cambio, 10);
      expect(back.desglose, {20: 2});
      expect(back.createdAt, cobro.createdAt);
    });
  });
}
