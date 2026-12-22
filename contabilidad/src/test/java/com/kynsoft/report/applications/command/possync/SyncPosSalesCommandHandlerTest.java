package com.kynsoft.report.applications.command.possync;

import com.kynsoft.report.applications.command.salida.create.CreateSalidaCommand;
import com.kynsoft.report.applications.command.salida.create.CreateSalidaCommandHandler;
import com.kynsoft.report.domain.dto.DestinoSalida;
import com.kynsoft.report.domain.services.IPosCobroService;
import com.kynsoft.report.domain.services.ISalidaService;
import com.kynsoft.share.core.domain.exception.BusinessNotFoundException;
import com.kynsoft.share.core.domain.exception.DomainErrorMessage;
import com.kynsoft.share.core.domain.exception.GlobalBusinessException;
import com.kynsoft.share.core.domain.response.ErrorField;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.dao.DataIntegrityViolationException;

import java.time.LocalDateTime;
import java.time.OffsetDateTime;
import java.time.ZoneId;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.*;

@ExtendWith(MockitoExtension.class)
@DisplayName("SyncPosSalesCommandHandler Unit Tests")
class SyncPosSalesCommandHandlerTest {

    @Mock
    private ISalidaService salidaService;

    @Mock
    private CreateSalidaCommandHandler createSalidaHandler;

    private SyncPosSalesCommandHandler handler() {
        return new SyncPosSalesCommandHandler(salidaService, createSalidaHandler, mock(IPosCobroService.class));
    }

    private static PosSyncSale sale(String posId, String createdAt) {
        PosSyncSaleItem item = new PosSyncSaleItem();
        item.setFincaProductoId(UUID.randomUUID().toString());
        item.setAlmacenFincaProductoId(UUID.randomUUID().toString());
        item.setTrabajadorId(UUID.randomUUID().toString());
        item.setQuantity(2.0);
        item.setPrice(10.0);
        item.setPagado(false);

        PosSyncSale sale = new PosSyncSale();
        sale.setId(posId);
        sale.setDestino("TRABAJADORES");
        sale.setFincaProductoId(item.getFincaProductoId());
        sale.setAlmacenFincaProductoId(item.getAlmacenFincaProductoId());
        sale.setCreatedAt(createdAt);
        sale.setItems(List.of(item));
        return sale;
    }

    private static PosSyncResponse run(SyncPosSalesCommandHandler handler, PosSyncSale... sales) {
        SyncPosSalesCommand command = new SyncPosSalesCommand(new PosSyncRequest(List.of(sales)));
        handler.handle(command);
        return command.getMessage().getResponse();
    }

    @Test
    @DisplayName("Creates a salida carrying the POS id and real sale date")
    void createsSalidaWithPosIdAndDate() {
        when(salidaService.findIdByPosId("pos-1")).thenReturn(Optional.empty());

        PosSyncResponse response = run(handler(), sale("pos-1", "2026-12-20T08:30:15.123456"));

        ArgumentCaptor<CreateSalidaCommand> captor = ArgumentCaptor.forClass(CreateSalidaCommand.class);
        verify(createSalidaHandler).handle(captor.capture());
        CreateSalidaCommand created = captor.getValue();
        assertEquals("pos-1", created.getPosId());
        assertEquals(LocalDateTime.of(2026, 12, 20, 8, 30, 15, 123456000), created.getFecha());
        assertEquals(DestinoSalida.TRABAJADORES, created.getDestino());

        assertEquals(1, response.getSynced());
        assertEquals(0, response.getFailed());
        PosSyncSaleResult result = response.getResults().get(0);
        assertEquals("synced", result.getStatus());
        assertEquals(created.getId().toString(), result.getSalidaId());
    }

    @Test
    @DisplayName("Converts an offset timestamp to the server local time")
    void convertsOffsetTimestamp() {
        when(salidaService.findIdByPosId("pos-1")).thenReturn(Optional.empty());

        run(handler(), sale("pos-1", "2026-12-20T13:30:00Z"));

        ArgumentCaptor<CreateSalidaCommand> captor = ArgumentCaptor.forClass(CreateSalidaCommand.class);
        verify(createSalidaHandler).handle(captor.capture());
        LocalDateTime expected = OffsetDateTime.parse("2026-12-20T13:30:00Z")
                .atZoneSameInstant(ZoneId.systemDefault()).toLocalDateTime();
        assertEquals(expected, captor.getValue().getFecha());
    }

    @Test
    @DisplayName("Uses the current time when createdAt is missing")
    void usesNowWhenCreatedAtMissing() {
        when(salidaService.findIdByPosId("pos-1")).thenReturn(Optional.empty());
        LocalDateTime before = LocalDateTime.now();

        run(handler(), sale("pos-1", null));

        ArgumentCaptor<CreateSalidaCommand> captor = ArgumentCaptor.forClass(CreateSalidaCommand.class);
        verify(createSalidaHandler).handle(captor.capture());
        assertNotNull(captor.getValue().getFecha());
        assertFalse(captor.getValue().getFecha().isBefore(before));
    }

    @Test
    @DisplayName("Returns synced with the existing salida when the POS id was already synced")
    void idempotentWhenPosIdExists() {
        UUID existing = UUID.randomUUID();
        when(salidaService.findIdByPosId("pos-1")).thenReturn(Optional.of(existing));

        PosSyncResponse response = run(handler(), sale("pos-1", "2026-12-20T08:30:00"));

        verify(createSalidaHandler, never()).handle(any());
        assertEquals(1, response.getSynced());
        PosSyncSaleResult result = response.getResults().get(0);
        assertEquals("synced", result.getStatus());
        assertEquals(existing.toString(), result.getSalidaId());
    }

    @Test
    @DisplayName("Resolves a concurrent duplicate insert as synced")
    void resolvesUniqueViolationRace() {
        UUID winner = UUID.randomUUID();
        when(salidaService.findIdByPosId("pos-1"))
                .thenReturn(Optional.empty())
                .thenReturn(Optional.of(winner));
        doThrow(new DataIntegrityViolationException("uq_salida_pos_id"))
                .when(createSalidaHandler).handle(any());

        PosSyncResponse response = run(handler(), sale("pos-1", "2026-12-20T08:30:00"));

        assertEquals(1, response.getSynced());
        assertEquals(0, response.getFailed());
        assertEquals(winner.toString(), response.getResults().get(0).getSalidaId());
    }

    @Test
    @DisplayName("Fails the sale with a clear message when a UUID is invalid")
    void failsOnInvalidUuid() {
        PosSyncSale bad = sale("pos-1", "2026-12-20T08:30:00");
        bad.getItems().get(0).setTrabajadorId("not-a-uuid");
        when(salidaService.findIdByPosId("pos-1")).thenReturn(Optional.empty());

        PosSyncResponse response = run(handler(), bad);

        verify(createSalidaHandler, never()).handle(any());
        assertEquals(0, response.getSynced());
        assertEquals(1, response.getFailed());
        PosSyncSaleResult result = response.getResults().get(0);
        assertEquals("failed", result.getStatus());
        assertTrue(result.getError().contains("trabajadorId"), result.getError());
        assertTrue(result.getError().contains("not-a-uuid"), result.getError());
    }

    @Test
    @DisplayName("Fails the sale when createdAt cannot be parsed")
    void failsOnInvalidDate() {
        when(salidaService.findIdByPosId("pos-1")).thenReturn(Optional.empty());

        PosSyncResponse response = run(handler(), sale("pos-1", "ayer"));

        verify(createSalidaHandler, never()).handle(any());
        assertEquals("failed", response.getResults().get(0).getStatus());
        assertTrue(response.getResults().get(0).getError().contains("ayer"));
    }

    @Test
    @DisplayName("Fails the sale when the POS id is missing")
    void failsWhenPosIdMissing() {
        PosSyncResponse response = run(handler(), sale(null, "2026-12-20T08:30:00"));

        verify(createSalidaHandler, never()).handle(any());
        assertEquals(1, response.getFailed());
    }

    @Test
    @DisplayName("Reports the business error message and keeps processing other sales")
    void reportsBusinessErrorAndContinues() {
        when(salidaService.findIdByPosId(any())).thenReturn(Optional.empty());
        doThrow(new BusinessNotFoundException(new GlobalBusinessException(
                DomainErrorMessage.BUSINESS_NOT_FOUND, new ErrorField("cantidad", "Stock insuficiente."))))
                .doNothing()
                .when(createSalidaHandler).handle(any());

        PosSyncResponse response = run(handler(),
                sale("pos-1", "2026-12-20T08:30:00"), sale("pos-2", "2026-12-20T08:31:00"));

        assertEquals(1, response.getSynced());
        assertEquals(1, response.getFailed());
        assertEquals("Stock insuficiente.", response.getResults().get(0).getError());
        assertEquals("synced", response.getResults().get(1).getStatus());
    }

    @Test
    @DisplayName("Returns an empty response when there are no sales")
    void emptyRequest() {
        SyncPosSalesCommand command = new SyncPosSalesCommand(new PosSyncRequest(null));
        handler().handle(command);

        assertEquals(0, command.getMessage().getResponse().getSynced());
        assertTrue(command.getMessage().getResponse().getResults().isEmpty());
        verifyNoInteractions(createSalidaHandler);
    }
}
