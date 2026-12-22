package com.kynsoft.report.applications.command.salida;

import com.kynsoft.report.applications.command.salida.create.CreateSalidaCommand;
import com.kynsoft.report.applications.command.salida.create.CreateSalidaCommandHandler;
import com.kynsoft.report.domain.dto.DestinoSalida;
import com.kynsoft.report.domain.dto.ItemSalidaDto;
import com.kynsoft.report.domain.dto.SalidaDto;
import com.kynsoft.report.domain.services.ISalidaService;
import com.kynsoft.report.infrastructure.entity.Salida;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.time.LocalDateTime;
import java.util.List;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.Mockito.verify;

@ExtendWith(MockitoExtension.class)
@DisplayName("CreateSalidaCommandHandler Unit Tests")
class CreateSalidaCommandHandlerTest {

    @Mock
    private ISalidaService service;

    @InjectMocks
    private CreateSalidaCommandHandler handler;

    @Test
    @DisplayName("Passes the POS id and sale date to the service")
    void passesPosIdAndFecha() {
        LocalDateTime fecha = LocalDateTime.of(2026, 12, 20, 8, 30);
        CreateSalidaCommand command = new CreateSalidaCommand(DestinoSalida.COMEDOR, UUID.randomUUID(),
                UUID.randomUUID(), "obs", List.of(ItemSalidaDto.builder().cantidad(1.0).build()));
        command.setPosId("pos-1");
        command.setFecha(fecha);

        handler.handle(command);

        ArgumentCaptor<SalidaDto> captor = ArgumentCaptor.forClass(SalidaDto.class);
        verify(service).create(captor.capture(), anyList());
        assertEquals("pos-1", captor.getValue().getPosId());
        assertEquals(fecha, captor.getValue().getFecha());
        assertEquals(command.getId(), captor.getValue().getId());
    }

    @Test
    @DisplayName("Salida entity keeps the POS id and the given date")
    void entityMapsPosIdAndFecha() {
        LocalDateTime fecha = LocalDateTime.of(2026, 12, 20, 8, 30);
        Salida salida = new Salida(SalidaDto.builder().id(UUID.randomUUID()).posId("pos-1").fecha(fecha).build());

        assertEquals("pos-1", salida.getPosId());
        assertEquals(fecha, salida.getFecha());
        assertEquals("pos-1", salida.toAggregate().getPosId());
    }
}
