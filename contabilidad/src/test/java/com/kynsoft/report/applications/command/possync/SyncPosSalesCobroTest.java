package com.kynsoft.report.applications.command.possync;

import com.kynsoft.report.applications.command.salida.create.CreateSalidaCommand;
import com.kynsoft.report.applications.command.salida.create.CreateSalidaCommandHandler;
import com.kynsoft.report.domain.dto.FormaPago;
import com.kynsoft.report.domain.dto.PosCobroDto;
import com.kynsoft.report.domain.services.IPosCobroService;
import com.kynsoft.report.domain.services.ISalidaService;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;

import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/** POS sales may carry the payment (cobro) of the whole cart. */
class SyncPosSalesCobroTest {

    private static final String COBRO_ID = "3f2b8c1e-8d7a-4f61-9a55-0c1d2e3f4a5b";

    /** In-memory store with the same insert-if-absent semantics as the database. */
    static class InMemoryCobros implements IPosCobroService {
        final Map<UUID, PosCobroDto> stored = new HashMap<>();
        int calls;

        @Override
        public boolean registrar(PosCobroDto cobro) {
            calls++;
            return stored.putIfAbsent(cobro.getId(), cobro) == null;
        }
    }

    private final ISalidaService salidaService = mock(ISalidaService.class);
    private final CreateSalidaCommandHandler createHandler = mock(CreateSalidaCommandHandler.class);
    private final InMemoryCobros cobros = new InMemoryCobros();

    private static PosSyncSale sale(String posId, PosSyncCobro cobro) {
        PosSyncSaleItem item = new PosSyncSaleItem();
        item.setFincaProductoId(UUID.randomUUID().toString());
        item.setAlmacenFincaProductoId(UUID.randomUUID().toString());
        item.setQuantity(1.0);
        PosSyncSale sale = new PosSyncSale();
        sale.setId(posId);
        sale.setDestino("POBLACION");
        sale.setFincaProductoId(item.getFincaProductoId());
        sale.setAlmacenFincaProductoId(item.getAlmacenFincaProductoId());
        sale.setItems(List.of(item));
        sale.setCobro(cobro);
        return sale;
    }

    private static PosSyncCobro transfer(String referencia) {
        PosSyncCobro cobro = new PosSyncCobro();
        cobro.setId(COBRO_ID);
        cobro.setFormaPago("TRANSFERENCIA");
        cobro.setReferencia(referencia);
        cobro.setTotal(30.0);
        return cobro;
    }

    private PosSyncResponse run(PosSyncSale... sales) {
        when(salidaService.findIdByPosId(anyString())).thenReturn(Optional.empty());
        SyncPosSalesCommand command = new SyncPosSalesCommand(new PosSyncRequest(List.of(sales)));
        new SyncPosSalesCommandHandler(salidaService, createHandler, cobros).handle(command);
        return command.getMessage().getResponse();
    }

    private List<CreateSalidaCommand> createdCommands(int expected) {
        ArgumentCaptor<CreateSalidaCommand> captor = ArgumentCaptor.forClass(CreateSalidaCommand.class);
        verify(createHandler, times(expected)).handle(captor.capture());
        return captor.getAllValues();
    }

    @Test
    void twoSalesOfOneCheckoutShareASingleCobro() {
        PosSyncResponse response = run(sale("pos-1", transfer("REF-001")), sale("pos-2", transfer("REF-001")));

        assertEquals(2, response.getSynced());
        assertEquals(0, response.getFailed());
        assertEquals(1, cobros.stored.size());
        assertEquals(2, cobros.calls);
        assertEquals("REF-001", cobros.stored.get(UUID.fromString(COBRO_ID)).getReferencia());
        for (CreateSalidaCommand command : createdCommands(2)) {
            assertEquals(UUID.fromString(COBRO_ID), command.getPosCobroId());
            assertEquals(FormaPago.TRANSFERENCIA, command.getFormaPago());
            assertEquals("REF-001", command.getReferenciaPago());
        }
    }

    @Test
    void retryingTheSameCobroDoesNotDuplicateIt() {
        run(sale("pos-1", transfer("REF-001")));
        run(sale("pos-2", transfer("REF-001")));

        assertEquals(1, cobros.stored.size());
    }

    @Test
    void saleWithoutCobroWorksAsBefore() {
        PosSyncResponse response = run(sale("pos-1", null));

        assertEquals(1, response.getSynced());
        assertEquals(0, cobros.calls);
        CreateSalidaCommand command = createdCommands(1).get(0);
        assertNull(command.getPosCobroId());
        assertNull(command.getFormaPago());
        assertNull(command.getReferenciaPago());
    }

    @Test
    void invalidCobroFailsOnlyThatSale() {
        PosSyncResponse response = run(sale("pos-bad", transfer(" ")), sale("pos-ok", null));

        assertEquals(1, response.getSynced());
        assertEquals(1, response.getFailed());
        PosSyncSaleResult bad = response.getResults().get(0);
        assertEquals("failed", bad.getStatus());
        assertEquals("La transferencia requiere el código de referencia bancaria.", bad.getError());
        assertEquals("synced", response.getResults().get(1).getStatus());
        assertEquals(0, cobros.calls);
        createdCommands(1);
    }

    @Test
    void cashCobroIsStoredWithServerComputedChange() {
        PosSyncCobro cash = new PosSyncCobro();
        cash.setId(COBRO_ID);
        cash.setFormaPago("EFECTIVO");
        cash.setTotal(30.0);
        cash.setRecibido(50.0);
        cash.setDesglose(Map.of("50", 1));

        PosSyncResponse response = run(sale("pos-1", cash));

        assertEquals(1, response.getSynced());
        PosCobroDto stored = cobros.stored.get(UUID.fromString(COBRO_ID));
        assertEquals(20.0, stored.getCambio());
        assertEquals(FormaPago.EFECTIVO, createdCommands(1).get(0).getFormaPago());
        verify(salidaService, times(1)).findIdByPosId(any());
    }
}
