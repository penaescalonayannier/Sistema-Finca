package com.kynsoft.report.infrastructure.services;

import com.kynsoft.report.applications.query.responseObject.AlmacenFincaProductoResponse;
import com.kynsoft.report.infrastructure.entity.AlmacenFincaProducto;
import com.kynsoft.report.infrastructure.entity.FincaProducto;
import com.kynsoft.report.infrastructure.entity.Producto;
import org.junit.jupiter.api.Test;

import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;

/** GET /api/almacen/{id}/stock feeds the POS catalog and exposes the product cost read-only. */
class AlmacenStockPrecioCostoTest {

    private AlmacenFincaProducto stockLine(Double precioCosto) {
        Producto producto = new Producto();
        producto.setId(UUID.randomUUID());
        producto.setPrice(10.0);
        producto.setPrecioCosto(precioCosto);
        FincaProducto fincaProducto = new FincaProducto();
        fincaProducto.setId(UUID.randomUUID());
        fincaProducto.setProducto(producto);
        AlmacenFincaProducto afp = new AlmacenFincaProducto();
        afp.setId(UUID.randomUUID());
        afp.setFincaProducto(fincaProducto);
        afp.setStock(3.0);
        return afp;
    }

    @Test
    void stockResponseIncludesProductCost() {
        AlmacenFincaProductoResponse response = new AlmacenFincaProductoResponse(stockLine(6.0).toAggregate());

        assertEquals(6.0, response.getProductoPrecioCosto());
        assertEquals(10.0, response.getProductoPrice());
    }

    @Test
    void stockResponseHasNullCostWhenProductHasNone() {
        AlmacenFincaProductoResponse response = new AlmacenFincaProductoResponse(stockLine(null).toAggregate());

        assertNull(response.getProductoPrecioCosto());
        assertEquals(10.0, response.getProductoPrice());
    }
}
