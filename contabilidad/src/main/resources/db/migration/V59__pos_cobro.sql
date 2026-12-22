-- Cobro (forma de pago) de una venta del POS. Un cobro corresponde a todo el
-- carrito; el POS lo divide en varias salidas que comparten el mismo cobro.
-- El id lo genera el POS (UUID), por lo que la sincronización es idempotente.
CREATE TABLE IF NOT EXISTS pos_cobro (
    id          UUID PRIMARY KEY,
    forma_pago  VARCHAR(20)      NOT NULL,
    referencia  VARCHAR(100),
    total       DOUBLE PRECISION NOT NULL,
    recibido    DOUBLE PRECISION,
    cambio      DOUBLE PRECISION,
    desglose    TEXT,
    created_at  TIMESTAMP        NOT NULL DEFAULT now(),
    CONSTRAINT ck_pos_cobro_forma_pago CHECK (forma_pago IN ('EFECTIVO', 'TRANSFERENCIA'))
);

-- Columnas opcionales en salida: las salidas existentes y las de clientes
-- anteriores quedan sin cobro (NULL).
ALTER TABLE salida ADD COLUMN IF NOT EXISTS pos_cobro_id UUID;
ALTER TABLE salida ADD COLUMN IF NOT EXISTS forma_pago VARCHAR(20);
ALTER TABLE salida ADD COLUMN IF NOT EXISTS referencia_pago VARCHAR(100);

CREATE INDEX IF NOT EXISTS idx_salida_pos_cobro_id
    ON salida (pos_cobro_id)
    WHERE pos_cobro_id IS NOT NULL;
