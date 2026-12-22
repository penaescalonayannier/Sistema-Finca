package com.kynsoft.report.infrastructure.services;

import com.kynsoft.report.applications.command.possync.PosSyncRequest;
import com.kynsoft.report.applications.command.possync.PosSyncResponse;
import com.kynsoft.report.applications.command.possync.PosSyncSale;
import com.kynsoft.report.applications.command.possync.PosSyncSaleItem;
import com.kynsoft.report.applications.command.possync.SyncPosSalesCommand;
import com.kynsoft.report.applications.command.possync.SyncPosSalesCommandHandler;
import com.kynsoft.report.applications.command.salida.create.CreateSalidaCommand;
import com.kynsoft.report.applications.command.salida.create.CreateSalidaCommandHandler;
import com.kynsoft.report.domain.dto.DestinoSalida;
import com.kynsoft.report.domain.dto.ItemSalidaDto;
import com.kynsoft.report.domain.dto.Rol;
import com.kynsoft.report.domain.services.IDeudaTrabajadorDetalleService;
import com.kynsoft.report.domain.services.IPosCobroService;
import com.kynsoft.report.domain.services.IDeudaTrabajadorService;
import com.kynsoft.report.domain.services.IMovimientoStockService;
import com.kynsoft.report.domain.services.INumeracionService;
import com.kynsoft.report.domain.services.IRegistroFormasNumeradasService;
import com.kynsoft.report.domain.services.ITrabajadorService;
import com.kynsoft.report.infrastructure.entity.Almacen;
import com.kynsoft.report.infrastructure.entity.AlmacenFincaProducto;
import com.kynsoft.report.infrastructure.entity.Finca;
import com.kynsoft.report.infrastructure.entity.FincaProducto;
import com.kynsoft.report.infrastructure.entity.ItemSalida;
import com.kynsoft.report.infrastructure.entity.Producto;
import com.kynsoft.report.infrastructure.repository.command.AlmacenFincaProductoWriteDataJPARepository;
import com.kynsoft.report.infrastructure.repository.command.FincaProductoWriteDataJPARepository;
import com.kynsoft.report.infrastructure.repository.command.ItemSalidaWriteDataJPARepository;
import com.kynsoft.report.infrastructure.repository.command.SalidaWriteDataJPARepository;
import com.kynsoft.report.infrastructure.repository.query.AlmacenFincaProductoReadDataJPARepository;
import com.kynsoft.report.infrastructure.repository.query.FincaProductoReadDataJPARepository;
import com.kynsoft.report.infrastructure.repository.query.ItemSalidaReadDataJPARepository;
import com.kynsoft.report.infrastructure.repository.query.LaborReadDataJPARepository;
import com.kynsoft.report.infrastructure.repository.query.SalidaReadDataJPARepository;
import com.kynsoft.report.infrastructure.security.TenantContext;
import com.kynsoft.report.infrastructure.security.TenantInfo;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;

import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.RETURNS_DEEP_STUBS;
import static org.mockito.Mockito.atLeastOnce;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/** The unit cost of each sale line is a server-side snapshot of the product's cost price. */
class SalidaServiceImplCostoTest {

    private final ItemSalidaWriteDataJPARepository itemWrite = mock(ItemSalidaWriteDataJPARepository.class);
    private final FincaProductoReadDataJPARepository fincaProductoRead = mock(FincaProductoReadDataJPARepository.class);
    private final AlmacenFincaProductoReadDataJPARepository afpRead = mock(AlmacenFincaProductoReadDataJPARepository.class);
    private final SalidaReadDataJPARepository salidaRead = mock(SalidaReadDataJPARepository.class);
    private final SalidaWriteDataJPARepository salidaWrite = mock(SalidaWriteDataJPARepository.class);
    private SalidaServiceImpl service;
    private FincaProducto fincaProducto;
    private AlmacenFincaProducto afp;

    @BeforeEach
    void setUp() {
        TenantContext.set(TenantInfo.builder().rol(Rol.ADMIN).build());
        service = new SalidaServiceImpl(
                salidaWrite, salidaRead, itemWrite, mock(ItemSalidaReadDataJPARepository.class),
                fincaProductoRead, mock(FincaProductoWriteDataJPARepository.class),
                afpRead, mock(AlmacenFincaProductoWriteDataJPARepository.class),
                mock(IDeudaTrabajadorService.class), mock(IDeudaTrabajadorDetalleService.class),
                mock(IMovimientoStockService.class), mock(INumeracionService.class),
                mock(ITrabajadorService.class), mock(IRegistroFormasNumeradasService.class, RETURNS_DEEP_STUBS),
                mock(LaborReadDataJPARepository.class));

        Finca finca = new Finca();
        finca.setId(UUID.randomUUID());
        Producto producto = new Producto();
        producto.setId(UUID.randomUUID());
        producto.setCode("ARROZ1");
        producto.setName("Arroz");
        producto.setPrice(10.0);
        producto.setPriceTrabajador(8.0);
        producto.setPriceComedor(7.0);
        fincaProducto = new FincaProducto();
        fincaProducto.setId(UUID.randomUUID());
        fincaProducto.setFinca(finca);
        fincaProducto.setProducto(producto);
        fincaProducto.setStock(100.0);
        Almacen almacen = new Almacen();
        almacen.setId(UUID.randomUUID());
        almacen.setFinca(finca);
        afp = new AlmacenFincaProducto();
        afp.setId(UUID.randomUUID());
        afp.setAlmacen(almacen);
        afp.setFincaProducto(fincaProducto);
        afp.setStock(100.0);
        afp.setActivo(true);
        when(fincaProductoRead.findByIdWithDetails(fincaProducto.getId())).thenReturn(Optional.of(fincaProducto));
        when(afpRead.findById(afp.getId())).thenReturn(Optional.of(afp));
    }

    @AfterEach
    void clearTenant() {
        TenantContext.clear();
    }

    private List<ItemSalida> savedItems() {
        ArgumentCaptor<ItemSalida> captor = ArgumentCaptor.forClass(ItemSalida.class);
        verify(itemWrite, atLeastOnce()).save(captor.capture());
        return captor.getAllValues();
    }

    private List<ItemSalidaDto> items(Double clientCost) {
        List<ItemSalidaDto> items = new ArrayList<>();
        items.add(ItemSalidaDto.builder().cantidad(2.0).costo(clientCost).build());
        items.add(ItemSalidaDto.builder().cantidad(3.0).costo(clientCost).build());
        return items;
    }

    private void createSalida(Double clientCost) {
        CreateSalidaCommand command = new CreateSalidaCommand(DestinoSalida.POBLACION,
                fincaProducto.getId(), afp.getId(), null, items(clientCost));
        new CreateSalidaCommandHandler(service).handle(command);
    }

    @Test
    void createStoresProductCostOnEveryItem() {
        fincaProducto.getProducto().setPrecioCosto(6.5);

        createSalida(null);

        List<ItemSalida> saved = savedItems();
        assertEquals(2, saved.size());
        saved.forEach(item -> {
            assertEquals(6.5, item.getCosto());
            assertEquals(10.0, item.getPrecio());
        });
    }

    @Test
    void createIgnoresCostSentByTheClient() {
        fincaProducto.getProducto().setPrecioCosto(6.5);

        createSalida(0.01);

        savedItems().forEach(item -> assertEquals(6.5, item.getCosto()));
    }

    @Test
    void createSucceedsWithNullCostWhenProductHasNoCost() {
        fincaProducto.getProducto().setPrecioCosto(null);

        createSalida(99.0);

        List<ItemSalida> saved = savedItems();
        assertEquals(2, saved.size());
        saved.forEach(item -> {
            assertNull(item.getCosto());
            assertEquals(10.0, item.getPrecio());
        });
    }

    @Test
    void itemDtoExposesCost() {
        ItemSalida item = new ItemSalida(ItemSalidaDto.builder().id(UUID.randomUUID()).cantidad(1.0)
                .precio(10.0).costo(6.0).build());

        assertEquals(6.0, item.toAggregate().getCosto());
    }

    @Test
    void posSyncSucceedsWithNullCostWhenProductHasNoCost() {
        fincaProducto.getProducto().setPrecioCosto(null);
        when(salidaWrite.findIdByPosId("pos-1")).thenReturn(Optional.empty());
        PosSyncSaleItem item = new PosSyncSaleItem();
        item.setFincaProductoId(fincaProducto.getId().toString());
        item.setAlmacenFincaProductoId(afp.getId().toString());
        item.setQuantity(2.0);
        item.setPrice(10.0);
        PosSyncSale sale = new PosSyncSale();
        sale.setId("pos-1");
        sale.setDestino("POBLACION");
        sale.setFincaProductoId(fincaProducto.getId().toString());
        sale.setAlmacenFincaProductoId(afp.getId().toString());
        sale.setItems(List.of(item));
        SyncPosSalesCommand command = new SyncPosSalesCommand(new PosSyncRequest(List.of(sale)));

        new SyncPosSalesCommandHandler(service, new CreateSalidaCommandHandler(service), mock(IPosCobroService.class)).handle(command);

        PosSyncResponse response = command.getMessage().getResponse();
        assertEquals(1, response.getSynced());
        assertEquals(0, response.getFailed());
        List<ItemSalida> saved = savedItems();
        assertEquals(1, saved.size());
        assertNull(saved.get(0).getCosto());
    }

    @Test
    void posSyncStoresProductCost() {
        fincaProducto.getProducto().setPrecioCosto(4.0);
        when(salidaWrite.findIdByPosId(any())).thenReturn(Optional.empty());
        PosSyncSaleItem item = new PosSyncSaleItem();
        item.setFincaProductoId(fincaProducto.getId().toString());
        item.setAlmacenFincaProductoId(afp.getId().toString());
        item.setQuantity(1.0);
        PosSyncSale sale = new PosSyncSale();
        sale.setId("pos-2");
        sale.setDestino("POBLACION");
        sale.setFincaProductoId(fincaProducto.getId().toString());
        sale.setAlmacenFincaProductoId(afp.getId().toString());
        sale.setItems(List.of(item));
        SyncPosSalesCommand command = new SyncPosSalesCommand(new PosSyncRequest(List.of(sale)));

        new SyncPosSalesCommandHandler(service, new CreateSalidaCommandHandler(service), mock(IPosCobroService.class)).handle(command);

        assertEquals(1, command.getMessage().getResponse().getSynced());
        assertEquals(4.0, savedItems().get(0).getCosto());
    }
}
