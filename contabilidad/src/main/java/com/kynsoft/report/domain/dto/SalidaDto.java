package com.kynsoft.report.domain.dto;

import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Getter;
import lombok.NoArgsConstructor;
import lombok.Setter;

import java.time.LocalDateTime;
import java.util.List;
import java.util.UUID;

@Getter
@Setter
@Builder
@NoArgsConstructor
@AllArgsConstructor
public class SalidaDto {
    private UUID id;
    private TipoSalida tipo;
    private DestinoSalida destino;
    private String numero;
    private UUID fincaId;
    private UUID fincaProductoId;
    private UUID almacenFincaProductoId; // Optional: when creating from almacen view
    private String fincaCode;
    private String fincaName;
    private String productoCode;
    private String productoName;
    private String unidadMedida;
    private Double stockActual;
    private LocalDateTime fecha;
    private String observaciones;
    private String posId; // Optional: local id of the originating POS sale
    private UUID posCobroId; // Optional: payment of the POS checkout
    private FormaPago formaPago;
    private String referenciaPago;
    private Double cantidadTotal;
    private List<ItemSalidaDto> items;
    private Boolean activo;
}
