package com.kynsoft.report.applications.command.possync;

import com.kynsoft.report.domain.dto.FormaPago;
import com.kynsoft.report.domain.dto.PosCobroDto;

import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.UUID;

/** Validates the payment sent by the POS and converts it to a {@link PosCobroDto}. */
public final class PosCobroValidator {

    /** Bills accepted in the cash breakdown. */
    public static final Set<Integer> DENOMINACIONES =
            Set.of(5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000);

    private static final double TOLERANCIA = 0.005;

    /** Smallest bill: the change in bills is the cambio rounded down to a multiple of it. */
    public static final int BILLETE_MINIMO = 5;

    private PosCobroValidator() {
    }

    /** Invalid payment: fails only the sale that carries it. */
    public static class InvalidCobroException extends RuntimeException {
        public InvalidCobroException(String message) {
            super(message);
        }
    }

    public static PosCobroDto validate(PosSyncCobro cobro) {
        UUID id = parseId(cobro.getId());
        FormaPago formaPago = parseFormaPago(cobro.getFormaPago());
        Double total = cobro.getTotal();
        if (total == null || total.isNaN() || total.isInfinite() || total < 0) {
            throw new InvalidCobroException("El total del cobro no es válido.");
        }

        if (formaPago == FormaPago.TRANSFERENCIA) {
            // A transfer gives no change: a change breakdown, if sent, must be empty.
            parseVuelto(cobro.getDesgloseVuelto(), 0);
            String referencia = cobro.getReferencia() == null ? "" : cobro.getReferencia().trim();
            if (referencia.isEmpty()) {
                throw new InvalidCobroException("La transferencia requiere el código de referencia bancaria.");
            }
            Double recibido = cobro.getRecibido();
            if (recibido == null) {
                // Older POS versions (1.3.0) do not send the transferred amount.
                return PosCobroDto.builder().id(id).formaPago(formaPago).referencia(referencia).total(total).build();
            }
            if (recibido.isNaN() || recibido.isInfinite() || cents(recibido) != cents(total)) {
                throw new InvalidCobroException("El importe de la transferencia debe ser igual al total a cobrar.");
            }
            return PosCobroDto.builder().id(id).formaPago(formaPago).referencia(referencia).total(total)
                    .recibido(cents(recibido) / 100.0).cambio(0.0).build();
        }

        Double recibido = cobro.getRecibido();
        if (recibido == null || recibido.isNaN() || recibido + TOLERANCIA < total) {
            throw new InvalidCobroException("El efectivo recibido es menor que el total a cobrar.");
        }
        Map<Integer, Integer> desglose = parseDesglose(cobro.getDesglose());
        double suma = desglose.entrySet().stream().mapToDouble(e -> (double) e.getKey() * e.getValue()).sum();
        if (Math.abs(suma - recibido) > TOLERANCIA) {
            throw new InvalidCobroException("El desglose de billetes no coincide con el efectivo recibido.");
        }
        double cambio = Math.round((recibido - total) * 100) / 100.0;
        return PosCobroDto.builder()
                .id(id)
                .formaPago(formaPago)
                .total(total)
                .recibido(recibido)
                .cambio(cambio)
                .desglose(desglose)
                .desgloseVuelto(parseVuelto(cobro.getDesgloseVuelto(), cambio))
                .build();
    }

    /**
     * Bills handed back as change. Absent is accepted (older POS). When present it must
     * add up exactly to the cambio rounded down to a multiple of the smallest bill; the
     * remaining cents are paid in coins and are not recorded.
     */
    private static Map<Integer, Integer> parseVuelto(Map<String, Integer> raw, double cambio) {
        if (raw == null) {
            return null;
        }
        Map<Integer, Integer> vuelto = parseDesglose(raw);
        long entregado = vuelto.entrySet().stream().mapToLong(e -> 100L * e.getKey() * e.getValue()).sum();
        long billeteMinimo = 100L * BILLETE_MINIMO;
        long requerido = Math.floorDiv(cents(cambio), billeteMinimo) * billeteMinimo;
        if (entregado != requerido) {
            throw new InvalidCobroException("El vuelto entregado no coincide con el cambio.");
        }
        return vuelto;
    }

    /** Money in cents, so amounts are compared without floating-point noise. */
    private static long cents(double value) {
        return Math.round(value * 100);
    }

    private static UUID parseId(String value) {
        try {
            return UUID.fromString(value == null ? "" : value.trim());
        } catch (IllegalArgumentException e) {
            throw new InvalidCobroException("El cobro no tiene un identificador válido.");
        }
    }

    private static FormaPago parseFormaPago(String value) {
        try {
            return FormaPago.valueOf(value == null ? "" : value.trim().toUpperCase());
        } catch (IllegalArgumentException e) {
            throw new InvalidCobroException("Forma de pago no válida: " + value + ".");
        }
    }

    /** Sorted breakdown without zero counts. */
    private static Map<Integer, Integer> parseDesglose(Map<String, Integer> raw) {
        Map<Integer, Integer> desglose = new TreeMap<>();
        if (raw == null) {
            return desglose;
        }
        for (Map.Entry<String, Integer> entry : raw.entrySet()) {
            Integer denominacion = parseDenominacion(entry.getKey());
            Integer cantidad = entry.getValue();
            if (cantidad == null || cantidad < 0) {
                throw new InvalidCobroException("La cantidad de billetes no puede ser negativa.");
            }
            if (cantidad > 0) {
                desglose.merge(denominacion, cantidad, Integer::sum);
            }
        }
        return desglose;
    }

    private static Integer parseDenominacion(String key) {
        try {
            int value = Integer.parseInt(key == null ? "" : key.trim());
            if (DENOMINACIONES.contains(value)) {
                return value;
            }
        } catch (NumberFormatException ignored) {
            // Reported below.
        }
        throw new InvalidCobroException("Denominación de billete no permitida: " + key + ".");
    }
}
