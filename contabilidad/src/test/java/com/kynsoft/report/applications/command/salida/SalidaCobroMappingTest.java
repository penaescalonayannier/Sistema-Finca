package com.kynsoft.report.applications.command.salida;

import com.kynsoft.report.applications.command.salida.create.CreateSalidaCommand;
import com.kynsoft.report.applications.command.salida.create.CreateSalidaCommandHandler;
import com.kynsoft.report.applications.query.responseObject.SalidaResponse;
import com.kynsoft.report.applications.query.salida.getbyid.FindSalidaByIdQuery;
import com.kynsoft.report.applications.query.salida.getbyid.FindSalidaByIdQueryHandler;
import com.kynsoft.report.domain.dto.DestinoSalida;
import com.kynsoft.report.domain.dto.FormaPago;
import com.kynsoft.report.domain.dto.ItemSalidaDto;
import com.kynsoft.report.domain.dto.PosCobroDto;
import com.kynsoft.report.domain.dto.SalidaDto;
import com.kynsoft.report.domain.services.ISalidaService;
import com.kynsoft.report.infrastructure.entity.Salida;
import com.kynsoft.report.infrastructure.repository.command.PosCobroWriteDataJPARepository;
import com.kynsoft.report.infrastructure.services.PosCobroServiceImpl;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;

import java.util.List;
import java.util.Map;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyDouble;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class SalidaCobroMappingTest {

    private final UUID cobroId = UUID.randomUUID();

    @Test
    void createSalidaPassesThePaymentToTheService() {
        ISalidaService service = mock(ISalidaService.class);
        CreateSalidaCommand command = new CreateSalidaCommand(DestinoSalida.POBLACION, UUID.randomUUID(),
                UUID.randomUUID(), null, List.of(ItemSalidaDto.builder().cantidad(1.0).build()));
        command.setPosCobroId(cobroId);
        command.setFormaPago(FormaPago.TRANSFERENCIA);
        command.setReferenciaPago("REF-001");

        new CreateSalidaCommandHandler(service).handle(command);

        ArgumentCaptor<SalidaDto> dto = ArgumentCaptor.forClass(SalidaDto.class);
        verify(service).create(dto.capture(), any());
        assertEquals(cobroId, dto.getValue().getPosCobroId());
        assertEquals(FormaPago.TRANSFERENCIA, dto.getValue().getFormaPago());
        assertEquals("REF-001", dto.getValue().getReferenciaPago());
    }

    @Test
    void salidaEntityKeepsThePayment() {
        SalidaDto dto = SalidaDto.builder().id(UUID.randomUUID()).destino(DestinoSalida.POBLACION)
                .posCobroId(cobroId).formaPago(FormaPago.EFECTIVO).build();

        SalidaDto back = new Salida(dto).toAggregate();

        assertEquals(cobroId, back.getPosCobroId());
        assertEquals(FormaPago.EFECTIVO, back.getFormaPago());
        assertNull(back.getReferenciaPago());
    }

    @Test
    void salidaWithoutPaymentStaysWithoutPayment() {
        SalidaDto back = new Salida(SalidaDto.builder().id(UUID.randomUUID()).build()).toAggregate();

        assertNull(back.getPosCobroId());
        assertNull(back.getFormaPago());
        assertNull(back.getReferenciaPago());
    }

    @Test
    void salidaDetailExposesThePayment() {
        ISalidaService service = mock(ISalidaService.class);
        UUID id = UUID.randomUUID();
        when(service.findById(id)).thenReturn(SalidaDto.builder().id(id).destino(DestinoSalida.POBLACION)
                .formaPago(FormaPago.TRANSFERENCIA).referenciaPago("REF-001").posCobroId(cobroId).build());

        SalidaResponse response = new FindSalidaByIdQueryHandler(service).handle(new FindSalidaByIdQuery(id));

        assertEquals(FormaPago.TRANSFERENCIA, response.getFormaPago());
        assertEquals("REF-001", response.getReferenciaPago());
        assertEquals(cobroId, response.getPosCobroId());
    }

    @Test
    void cobroIsInsertedOnlyIfAbsent() {
        PosCobroWriteDataJPARepository repository = mock(PosCobroWriteDataJPARepository.class);
        when(repository.insertIfAbsent(eq(cobroId), anyString(), any(), anyDouble(), any(), any(), any(), any()))
                .thenReturn(1, 0);
        PosCobroServiceImpl service = new PosCobroServiceImpl(repository);
        PosCobroDto cash = PosCobroDto.builder().id(cobroId).formaPago(FormaPago.EFECTIVO).total(30.0)
                .recibido(50.0).cambio(20.0).desglose(Map.of(50, 1)).desgloseVuelto(Map.of(10, 1, 5, 2)).build();

        assertTrue(service.registrar(cash));
        assertFalse(service.registrar(cash));

        verify(repository, org.mockito.Mockito.times(2))
                .insertIfAbsent(cobroId, "EFECTIVO", null, 30.0, 50.0, 20.0, "{\"50\":1}", "{\"5\":2,\"10\":1}");
    }

    @Test
    void transferCobroHasNoBreakdown() {
        PosCobroWriteDataJPARepository repository = mock(PosCobroWriteDataJPARepository.class);
        when(repository.insertIfAbsent(any(), anyString(), any(), anyDouble(), any(), any(), any(), any())).thenReturn(1);

        new PosCobroServiceImpl(repository).registrar(PosCobroDto.builder().id(cobroId)
                .formaPago(FormaPago.TRANSFERENCIA).referencia("REF-001").total(30.0).build());

        verify(repository).insertIfAbsent(eq(cobroId), eq("TRANSFERENCIA"), eq("REF-001"), eq(30.0),
                isNull(), isNull(), isNull(), isNull());
    }
}
