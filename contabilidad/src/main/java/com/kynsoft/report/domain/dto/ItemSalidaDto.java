package com.kynsoft.report.domain.dto;

import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Getter;
import lombok.NoArgsConstructor;
import lombok.Setter;

import java.util.UUID;

@Getter
@Setter
@Builder
@NoArgsConstructor
@AllArgsConstructor
public class ItemSalidaDto {
    private UUID id;
    private UUID salidaId;
    private UUID fincaProductoId;
    private UUID almacenFincaProductoId;
    private String productoCode;
    private String productoName;
    private String unidadMedida;
    private UUID trabajadorId;
    private String trabajadorNombre;
    private UUID laborId;
    private String laborCode;
    private String laborName;
    private Double cantidadActividad;
    private Double indiceConsumoCalculado;
    private Double indiceConsumoPermisible;
    private Double cantidad;
    private Double precio;
    private Double costo;
    private Boolean pagado;

    public static class ItemSalidaDtoBuilder {
        public ItemSalidaDtoBuilder cantidad(Number cantidad) {
            this.cantidad = cantidad != null ? cantidad.doubleValue() : null;
            return this;
        }
    }
}
