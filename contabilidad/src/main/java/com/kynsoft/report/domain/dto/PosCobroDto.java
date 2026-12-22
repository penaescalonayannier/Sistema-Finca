package com.kynsoft.report.domain.dto;

import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Getter;
import lombok.NoArgsConstructor;
import lombok.Setter;

import java.util.Map;
import java.util.UUID;

/**
 * Payment of a whole POS checkout. One checkout may be split into several salidas;
 * all of them reference the same cobro id.
 */
@Getter
@Setter
@Builder
@NoArgsConstructor
@AllArgsConstructor
public class PosCobroDto {
    private UUID id;
    private FormaPago formaPago;
    /** Bank reference; only for TRANSFERENCIA. */
    private String referencia;
    private Double total;
    /** Cash received; only for EFECTIVO. */
    private Double recibido;
    /** Change given (recibido - total); only for EFECTIVO. */
    private Double cambio;
    /** Bills received: denomination -> count; only for EFECTIVO. */
    private Map<Integer, Integer> desglose;
    /** Bills handed back as change: denomination -> count; only for EFECTIVO, optional. */
    private Map<Integer, Integer> desgloseVuelto;
}
