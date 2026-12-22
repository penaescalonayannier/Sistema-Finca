package com.kynsoft.report.applications.command.possync;

import lombok.AllArgsConstructor;
import lombok.Getter;
import lombok.NoArgsConstructor;
import lombok.Setter;

/**
 * An item within a POS sale.
 */
@Getter
@Setter
@NoArgsConstructor
@AllArgsConstructor
public class PosSyncSaleItem {
    /** Product ID */
    private String productId;

    /** FincaProducto ID */
    private String fincaProductoId;

    /** AlmacenFincaProducto ID (optional) */
    private String almacenFincaProductoId;

    /** Product code */
    private String productCode;

    /** Product name */
    private String productName;

    /** Unit of measure */
    private String unidadMedida;

    /** Quantity */
    private Double quantity;

    /** Price per unit */
    private Double price;

    /** Worker ID (optional, for TRABAJADORES destino) */
    private String trabajadorId;

    /** Whether this item is paid */
    private Boolean pagado;
}
