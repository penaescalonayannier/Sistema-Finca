package com.kynsoft.report.applications.command.producto;

import com.kynsoft.report.applications.command.producto.create.CreateProductoCommand;
import com.kynsoft.report.applications.command.producto.create.CreateProductoCommandHandler;
import com.kynsoft.report.applications.command.producto.create.CreateProductoRequest;
import com.kynsoft.report.applications.command.producto.update.UpdateProductoCommand;
import com.kynsoft.report.applications.command.producto.update.UpdateProductoCommandHandler;
import com.kynsoft.report.applications.command.producto.update.UpdateProductoRequest;
import com.kynsoft.report.applications.query.responseObject.ProductoResponse;
import com.kynsoft.report.domain.dto.ProductoDto;
import com.kynsoft.report.domain.dto.TipoProducto;
import com.kynsoft.report.domain.dto.UnidadMedida;
import com.kynsoft.report.domain.services.IProductoService;
import com.kynsoft.report.infrastructure.entity.Producto;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;

import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class ProductoPrecioCostoCommandHandlerTest {

    private CreateProductoRequest createRequest(Double precioCosto) {
        CreateProductoRequest request = new CreateProductoRequest();
        request.setCode("ARROZ1");
        request.setName("Arroz");
        request.setPrice(10.0);
        request.setPriceTrabajador(8.0);
        request.setPriceComedor(7.0);
        request.setPrecioCosto(precioCosto);
        request.setStock(0);
        return request;
    }

    private ProductoDto existing(Double precioCosto) {
        return ProductoDto.builder()
                .id(UUID.randomUUID()).code("ARROZ1").name("Arroz")
                .price(10.0).priceTrabajador(8.0).priceComedor(7.0)
                .precioCosto(precioCosto).stock(5).active(true)
                .unidadMedida(UnidadMedida.UND).tipoProducto(TipoProducto.OTROS)
                .build();
    }

    @Test
    void createPersistsPrecioCosto() {
        IProductoService service = mock(IProductoService.class);
        new CreateProductoCommandHandler(service).handle(CreateProductoCommand.fromRequest(createRequest(6.5)));

        ArgumentCaptor<ProductoDto> saved = ArgumentCaptor.forClass(ProductoDto.class);
        verify(service).create(saved.capture());
        assertEquals(6.5, saved.getValue().getPrecioCosto());
    }

    @Test
    void createAllowsMissingPrecioCosto() {
        IProductoService service = mock(IProductoService.class);
        new CreateProductoCommandHandler(service).handle(CreateProductoCommand.fromRequest(createRequest(null)));

        ArgumentCaptor<ProductoDto> saved = ArgumentCaptor.forClass(ProductoDto.class);
        verify(service).create(saved.capture());
        assertNull(saved.getValue().getPrecioCosto());
    }

    @Test
    void updatePersistsNewPrecioCosto() {
        IProductoService service = mock(IProductoService.class);
        ProductoDto current = existing(4.0);
        when(service.findById(current.getId())).thenReturn(current);
        UpdateProductoRequest request = new UpdateProductoRequest();
        request.setPrecioCosto(6.25);

        new UpdateProductoCommandHandler(service).handle(UpdateProductoCommand.fromRequest(request, current.getId()));

        ArgumentCaptor<ProductoDto> saved = ArgumentCaptor.forClass(ProductoDto.class);
        verify(service).update(saved.capture());
        assertEquals(6.25, saved.getValue().getPrecioCosto());
    }

    @Test
    void updateKeepsPrecioCostoWhenNotSent() {
        IProductoService service = mock(IProductoService.class);
        ProductoDto current = existing(4.0);
        when(service.findById(current.getId())).thenReturn(current);

        new UpdateProductoCommandHandler(service).handle(
                UpdateProductoCommand.fromRequest(new UpdateProductoRequest(), current.getId()));

        ArgumentCaptor<ProductoDto> saved = ArgumentCaptor.forClass(ProductoDto.class);
        verify(service).update(saved.capture());
        assertEquals(4.0, saved.getValue().getPrecioCosto());
    }

    @Test
    void updateProductWithoutCostWorksAndKeepsNull() {
        IProductoService service = mock(IProductoService.class);
        ProductoDto current = existing(null);
        when(service.findById(current.getId())).thenReturn(current);
        UpdateProductoRequest request = new UpdateProductoRequest();
        request.setName("Arroz blanco");

        new UpdateProductoCommandHandler(service).handle(UpdateProductoCommand.fromRequest(request, current.getId()));

        ArgumentCaptor<ProductoDto> saved = ArgumentCaptor.forClass(ProductoDto.class);
        verify(service).update(saved.capture());
        assertNull(saved.getValue().getPrecioCosto());
        assertEquals("Arroz blanco", saved.getValue().getName());
    }

    @Test
    void entityAndResponseCarryPrecioCosto() {
        ProductoDto dto = existing(3.75);

        Producto entity = new Producto(dto);

        assertEquals(3.75, entity.getPrecioCosto());
        assertEquals(3.75, entity.toAggregate().getPrecioCosto());
        assertEquals(3.75, new ProductoResponse(dto).getPrecioCosto());
    }
}
