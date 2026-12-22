package com.kynsoft.report.applications.command.possync;

import lombok.AllArgsConstructor;
import lombok.Getter;
import lombok.NoArgsConstructor;
import lombok.Setter;

import java.util.List;

/**
 * A single sale from the POS app to be synced.
 */
@Getter
@Setter
@NoArgsConstructor
@AllArgsConstructor
public class PosSyncSale {
    /** POS local ID for tracking */
    private String id;

    /** Destino: TRABAJADORES, COMEDOR, POBLACION, etc. */
    private String destino;

    /** FincaProducto ID (required) */
    private String fincaProductoId;

    /** AlmacenFincaProducto ID (optional) */
    private String almacenFincaProductoId;

    /** Observations/notes */
    private String observaciones;

    /** Created date from POS (ISO format) */
    private String createdAt;

    /** Sale items */
    private List<PosSyncSaleItem> items;

    /** Optional payment of the whole checkout (absent in older POS versions). */
    private PosSyncCobro cobro;
}
