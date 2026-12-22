package com.kynsoft.report.applications.command.possync;

import com.kynsoft.report.domain.dto.FormaPago;
import com.kynsoft.report.domain.dto.PosCobroDto;
import org.junit.jupiter.api.Test;

import java.util.LinkedHashMap;
import java.util.Map;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;

class PosCobroValidatorTest {

    private static final String ID = "3f2b8c1e-8d7a-4f61-9a55-0c1d2e3f4a5b";

    private static PosSyncCobro transfer(String referencia) {
        PosSyncCobro cobro = new PosSyncCobro();
        cobro.setId(ID);
        cobro.setFormaPago("TRANSFERENCIA");
        cobro.setReferencia(referencia);
        cobro.setTotal(150.0);
        return cobro;
    }

    private static PosSyncCobro cash(double total, Double recibido, Map<String, Integer> desglose) {
        PosSyncCobro cobro = new PosSyncCobro();
        cobro.setId(ID);
        cobro.setFormaPago("EFECTIVO");
        cobro.setTotal(total);
        cobro.setRecibido(recibido);
        cobro.setCambio(999.0); // ignored: the server computes the change
        cobro.setDesglose(desglose);
        return cobro;
    }

    private static String error(PosSyncCobro cobro) {
        return assertThrows(PosCobroValidator.InvalidCobroException.class,
                () -> PosCobroValidator.validate(cobro)).getMessage();
    }

    @Test
    void validTransferKeepsTheTrimmedReference() {
        PosCobroDto dto = PosCobroValidator.validate(transfer("  AB-1234 "));

        assertEquals(UUID.fromString(ID), dto.getId());
        assertEquals(FormaPago.TRANSFERENCIA, dto.getFormaPago());
        assertEquals("AB-1234", dto.getReferencia());
        assertEquals(150.0, dto.getTotal());
        assertNull(dto.getRecibido());
        assertNull(dto.getCambio());
        assertNull(dto.getDesglose());
    }

    @Test
    void transferRequiresAReference() {
        assertEquals("La transferencia requiere el código de referencia bancaria.", error(transfer("   ")));
        assertEquals("La transferencia requiere el código de referencia bancaria.", error(transfer(null)));
    }

    @Test
    void transferAmountEqualToTheTotalIsStoredWithoutChange() {
        PosSyncCobro cobro = transfer("REF-1");
        cobro.setTotal(133.33);
        cobro.setRecibido(133.330000001);

        PosCobroDto dto = PosCobroValidator.validate(cobro);

        assertEquals(133.33, dto.getRecibido());
        assertEquals(0.0, dto.getCambio());
    }

    @Test
    void transferAmountDifferentFromTheTotalIsRejected() {
        PosSyncCobro greater = transfer("REF-1");
        greater.setRecibido(150.01);
        PosSyncCobro smaller = transfer("REF-1");
        smaller.setRecibido(149.99);

        assertEquals("El importe de la transferencia debe ser igual al total a cobrar.", error(greater));
        assertEquals("El importe de la transferencia debe ser igual al total a cobrar.", error(smaller));
    }

    @Test
    void transferWithoutAmountIsStillAccepted() {
        PosCobroDto dto = PosCobroValidator.validate(transfer("REF-1"));

        assertNull(dto.getRecibido());
        assertNull(dto.getCambio());
    }

    private static final String VUELTO_ERROR = "El vuelto entregado no coincide con el cambio.";

    private static PosSyncCobro cashWithChange(double total, double recibido, Map<String, Integer> desglose,
                                               Map<String, Integer> vuelto) {
        PosSyncCobro cobro = cash(total, recibido, desglose);
        cobro.setDesgloseVuelto(vuelto);
        return cobro;
    }

    @Test
    void cashChangeBreakdownMatchingTheChangeIsStored() {
        PosCobroDto dto = PosCobroValidator.validate(
                cashWithChange(30.0, 50.0, Map.of("50", 1), Map.of("10", 1, "5", 2, "20", 0)));

        assertEquals(Map.of(5, 2, 10, 1), dto.getDesgloseVuelto());
    }

    @Test
    void cashChangeCentsAreLeftToCoins() {
        // cambio 6.67: the bills must cover 5 (rounded down to the smallest bill), 1.67 goes in coins.
        PosCobroDto dto = PosCobroValidator.validate(
                cashWithChange(133.33, 140.0, Map.of("100", 1, "20", 2), Map.of("5", 1)));
        assertEquals(Map.of(5, 1), dto.getDesgloseVuelto());

        PosCobroDto coinsOnly = PosCobroValidator.validate(
                cashWithChange(136.5, 140.0, Map.of("100", 1, "20", 2), Map.of()));
        assertEquals(Map.of(), coinsOnly.getDesgloseVuelto());
    }

    @Test
    void cashChangeBreakdownThatDoesNotMatchIsRejected() {
        assertEquals(VUELTO_ERROR, error(cashWithChange(30.0, 50.0, Map.of("50", 1), Map.of("10", 1))));
        assertEquals(VUELTO_ERROR, error(cashWithChange(30.0, 50.0, Map.of("50", 1), Map.of("50", 1))));
        assertEquals(VUELTO_ERROR, error(cashWithChange(133.33, 140.0, Map.of("100", 1, "20", 2), Map.of("10", 1))));
    }

    @Test
    void cashChangeBreakdownOnlyAcceptsListedBills() {
        assertEquals("Denominación de billete no permitida: 7.",
                error(cashWithChange(30.0, 50.0, Map.of("50", 1), Map.of("7", 1))));
        Map<String, Integer> negative = new LinkedHashMap<>();
        negative.put("20", 2);
        negative.put("10", -2);
        assertEquals("La cantidad de billetes no puede ser negativa.",
                error(cashWithChange(30.0, 50.0, Map.of("50", 1), negative)));
    }

    @Test
    void cashWithoutChangeBreakdownIsStillAccepted() {
        PosCobroDto dto = PosCobroValidator.validate(cash(30.0, 50.0, Map.of("50", 1)));

        assertEquals(20.0, dto.getCambio());
        assertNull(dto.getDesgloseVuelto());
    }

    @Test
    void validCashComputesTheChange() {
        Map<String, Integer> desglose = new LinkedHashMap<>();
        desglose.put("100", 1);
        desglose.put("50", 1);
        desglose.put("20", 0);

        PosCobroDto dto = PosCobroValidator.validate(cash(130.0, 150.0, desglose));

        assertEquals(FormaPago.EFECTIVO, dto.getFormaPago());
        assertEquals(150.0, dto.getRecibido());
        assertEquals(20.0, dto.getCambio());
        assertEquals(Map.of(50, 1, 100, 1), dto.getDesglose());
        assertNull(dto.getReferencia());
    }

    @Test
    void cashMustCoverTheTotal() {
        assertEquals("El efectivo recibido es menor que el total a cobrar.",
                error(cash(130.0, 100.0, Map.of("100", 1))));
        assertEquals("El efectivo recibido es menor que el total a cobrar.", error(cash(130.0, null, Map.of())));
    }

    @Test
    void cashBreakdownMustAddUpToTheAmountReceived() {
        assertEquals("El desglose de billetes no coincide con el efectivo recibido.",
                error(cash(100.0, 200.0, Map.of("100", 1))));
        assertEquals("El desglose de billetes no coincide con el efectivo recibido.",
                error(cash(100.0, 100.0, null)));
    }

    @Test
    void onlyListedDenominationsAndNonNegativeCounts() {
        assertEquals("Denominación de billete no permitida: 3.", error(cash(3.0, 3.0, Map.of("3", 1))));
        assertEquals("Denominación de billete no permitida: abc.", error(cash(3.0, 3.0, Map.of("abc", 1))));
        Map<String, Integer> negative = new LinkedHashMap<>();
        negative.put("100", 2);
        negative.put("50", -2);
        assertEquals("La cantidad de billetes no puede ser negativa.", error(cash(100.0, 100.0, negative)));
    }

    @Test
    void rejectsUnknownMethodBadIdAndBadTotal() {
        PosSyncCobro cheque = transfer("REF1");
        cheque.setFormaPago("CHEQUE");
        assertEquals("Forma de pago no válida: CHEQUE.", error(cheque));

        PosSyncCobro badId = transfer("REF1");
        badId.setId("x");
        assertEquals("El cobro no tiene un identificador válido.", error(badId));

        PosSyncCobro badTotal = transfer("REF1");
        badTotal.setTotal(-1.0);
        assertEquals("El total del cobro no es válido.", error(badTotal));
    }

    @Test
    void methodIsCaseInsensitive() {
        PosSyncCobro cobro = transfer("REF1");
        cobro.setFormaPago("transferencia");

        assertEquals(FormaPago.TRANSFERENCIA, PosCobroValidator.validate(cobro).getFormaPago());
    }
}
