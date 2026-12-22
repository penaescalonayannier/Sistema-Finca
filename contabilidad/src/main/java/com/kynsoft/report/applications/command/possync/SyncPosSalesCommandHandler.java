package com.kynsoft.report.applications.command.possync;

import com.kynsoft.report.applications.command.salida.create.CreateSalidaCommand;
import com.kynsoft.report.applications.command.salida.create.CreateSalidaCommandHandler;
import com.kynsoft.report.domain.dto.DestinoSalida;
import com.kynsoft.report.domain.dto.ItemSalidaDto;
import com.kynsoft.report.domain.dto.PosCobroDto;
import com.kynsoft.report.domain.services.IPosCobroService;
import com.kynsoft.report.domain.services.ISalidaService;
import com.kynsoft.share.core.domain.bus.command.ICommandHandler;
import com.kynsoft.share.core.domain.exception.BusinessNotFoundException;
import com.kynsoft.share.core.domain.exception.BusinessException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;

import java.time.LocalDateTime;
import java.time.OffsetDateTime;
import java.time.ZoneId;
import java.time.format.DateTimeParseException;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

/**
 * Converts each POS sale into a {@link CreateSalidaCommand}.
 *
 * <p>Idempotency: the POS sale id is stored in {@code salida.pos_id}. A sale whose id
 * already exists is reported as synced with the existing salida, so client retries never
 * duplicate stock movements or worker debts. A concurrent duplicate insert (unique
 * violation) is resolved the same way.</p>
 *
 * <p>This handler is intentionally not transactional: every sale is created in its own
 * transaction by the salida service, so one failing sale does not roll back the others.</p>
 */
@Component
public class SyncPosSalesCommandHandler implements ICommandHandler<SyncPosSalesCommand> {

    private static final Logger log = LoggerFactory.getLogger(SyncPosSalesCommandHandler.class);

    static final String STATUS_SYNCED = "synced";
    static final String STATUS_FAILED = "failed";

    private final ISalidaService salidaService;
    private final CreateSalidaCommandHandler createSalidaHandler;
    private final IPosCobroService posCobroService;

    public SyncPosSalesCommandHandler(ISalidaService salidaService, CreateSalidaCommandHandler createSalidaHandler,
                                      IPosCobroService posCobroService) {
        this.salidaService = salidaService;
        this.createSalidaHandler = createSalidaHandler;
        this.posCobroService = posCobroService;
    }

    @Override
    public void handle(SyncPosSalesCommand command) {
        List<PosSyncSale> sales = command.getRequest() != null ? command.getRequest().getSales() : null;
        List<PosSyncSaleResult> results = new ArrayList<>();

        if (sales == null || sales.isEmpty()) {
            command.setResponse(new PosSyncResponse(results, 0, 0, "No sales to sync"));
            return;
        }

        log.info("POS Sync: received {} sales", sales.size());
        int synced = 0;
        int failed = 0;
        for (PosSyncSale sale : sales) {
            PosSyncSaleResult result = syncOne(sale);
            results.add(result);
            if (STATUS_SYNCED.equals(result.getStatus())) {
                synced++;
            } else {
                failed++;
            }
        }

        String message = String.format("Sync completed: %d synced, %d failed", synced, failed);
        log.info("POS Sync: {}", message);
        command.setResponse(new PosSyncResponse(results, synced, failed, message));
    }

    private PosSyncSaleResult syncOne(PosSyncSale sale) {
        String posId = sale.getId();
        if (posId == null || posId.isBlank()) {
            return failed(null, "La venta no tiene identificador del POS.");
        }

        Optional<UUID> existing = salidaService.findIdByPosId(posId);
        if (existing.isPresent()) {
            log.info("POS Sync: sale {} already synced as salida {}", posId, existing.get());
            return synced(posId, existing.get());
        }

        CreateSalidaCommand command;
        PosCobroDto cobro = null;
        try {
            command = toCreateCommand(sale);
            if (sale.getCobro() != null) {
                cobro = PosCobroValidator.validate(sale.getCobro());
                command.setPosCobroId(cobro.getId());
                command.setFormaPago(cobro.getFormaPago());
                command.setReferenciaPago(cobro.getReferencia());
            }
        } catch (InvalidPosSaleException | PosCobroValidator.InvalidCobroException e) {
            log.warn("POS Sync: sale {} rejected: {}", posId, e.getMessage());
            return failed(posId, e.getMessage());
        }

        try {
            if (cobro != null) {
                // Idempotent: the other sales of the same checkout and retries reuse it.
                posCobroService.registrar(cobro);
            }
            createSalidaHandler.handle(command);
            log.info("POS Sync: sale {} synced as salida {}", posId, command.getId());
            return synced(posId, command.getId());
        } catch (RuntimeException e) {
            // A concurrent request may have created the same sale (unique pos_id violation).
            Optional<UUID> raced = salidaService.findIdByPosId(posId);
            if (raced.isPresent()) {
                log.info("POS Sync: sale {} was synced concurrently as salida {}", posId, raced.get());
                return synced(posId, raced.get());
            }
            log.error("POS Sync: failed to sync sale {}", posId, e);
            return failed(posId, errorMessage(e));
        }
    }

    private CreateSalidaCommand toCreateCommand(PosSyncSale sale) {
        if (sale.getItems() == null || sale.getItems().isEmpty()) {
            throw new InvalidPosSaleException("La venta no tiene productos.");
        }
        List<ItemSalidaDto> items = new ArrayList<>();
        for (PosSyncSaleItem item : sale.getItems()) {
            items.add(ItemSalidaDto.builder()
                    .fincaProductoId(parseUuid("fincaProductoId", item.getFincaProductoId()))
                    .almacenFincaProductoId(parseUuid("almacenFincaProductoId", item.getAlmacenFincaProductoId()))
                    .productoCode(item.getProductCode())
                    .productoName(item.getProductName())
                    .unidadMedida(item.getUnidadMedida())
                    .trabajadorId(parseUuid("trabajadorId", item.getTrabajadorId()))
                    .cantidad(item.getQuantity())
                    .precio(item.getPrice())
                    .pagado(Boolean.TRUE.equals(item.getPagado()))
                    .build());
        }

        CreateSalidaCommand command = new CreateSalidaCommand(
                parseDestino(sale.getDestino()),
                parseUuid("fincaProductoId", sale.getFincaProductoId()),
                parseUuid("almacenFincaProductoId", sale.getAlmacenFincaProductoId()),
                sale.getObservaciones(),
                items);
        command.setPosId(sale.getId());
        command.setFecha(parseFecha(sale.getCreatedAt()));
        return command;
    }

    static DestinoSalida parseDestino(String destino) {
        if (destino == null) {
            return DestinoSalida.TRABAJADORES;
        }
        try {
            return DestinoSalida.valueOf(destino.toUpperCase());
        } catch (IllegalArgumentException e) {
            return switch (destino.toLowerCase()) {
                case "trabajador", "trabajadores" -> DestinoSalida.TRABAJADORES;
                case "comedor" -> DestinoSalida.COMEDOR;
                case "venta", "poblacion" -> DestinoSalida.POBLACION;
                default -> DestinoSalida.OTROS;
            };
        }
    }

    /** Blank means "not provided"; any other non-UUID value fails the sale. */
    private static UUID parseUuid(String field, String value) {
        if (value == null || value.isBlank()) {
            return null;
        }
        try {
            return UUID.fromString(value.trim());
        } catch (IllegalArgumentException e) {
            throw new InvalidPosSaleException("Identificador inválido en " + field + ": '" + value + "'.");
        }
    }

    /**
     * Accepts ISO-8601 with offset (converted to server local time) or local date-time
     * without offset (as produced by Dart's {@code DateTime.toIso8601String()} for local times).
     */
    static LocalDateTime parseFecha(String createdAt) {
        if (createdAt == null || createdAt.isBlank()) {
            return LocalDateTime.now();
        }
        String value = createdAt.trim();
        try {
            return OffsetDateTime.parse(value).atZoneSameInstant(ZoneId.systemDefault()).toLocalDateTime();
        } catch (DateTimeParseException ignored) {
            // Fall through to local date-time parsing.
        }
        try {
            return LocalDateTime.parse(value);
        } catch (DateTimeParseException e) {
            throw new InvalidPosSaleException("Fecha de venta inválida: '" + createdAt + "'.");
        }
    }

    /** Extracts the user-facing business message, unwrapping mediator/transaction wrappers. */
    private static String errorMessage(Throwable error) {
        for (Throwable current = error; current != null; current = current.getCause()) {
            if (current instanceof BusinessNotFoundException bnf && bnf.getBrokenRule() != null
                    && bnf.getBrokenRule().getErrorField() != null) {
                return bnf.getBrokenRule().getErrorField().getMessage();
            }
            if (current instanceof BusinessException be) {
                return be.getDetails() != null ? be.getDetails() : be.getMessage();
            }
            if (current.getCause() == null || current.getCause() == current) {
                return current.getMessage() != null ? current.getMessage() : current.getClass().getSimpleName();
            }
        }
        return "Error desconocido al sincronizar la venta.";
    }

    private static PosSyncSaleResult synced(String posId, UUID salidaId) {
        return new PosSyncSaleResult(posId, salidaId.toString(), STATUS_SYNCED, null);
    }

    private static PosSyncSaleResult failed(String posId, String error) {
        return new PosSyncSaleResult(posId, null, STATUS_FAILED, error);
    }

    /** Payload error detected before touching the database. */
    static class InvalidPosSaleException extends RuntimeException {
        InvalidPosSaleException(String message) {
            super(message);
        }
    }
}
