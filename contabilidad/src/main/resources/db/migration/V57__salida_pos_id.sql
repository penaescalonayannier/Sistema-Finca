-- Identificador local de la venta registrada en el POS offline.
-- Permite que la sincronización sea idempotente: un reintento de la misma
-- venta devuelve la salida ya creada en lugar de duplicar stock y deudas.
ALTER TABLE salida ADD COLUMN IF NOT EXISTS pos_id VARCHAR(64);

CREATE UNIQUE INDEX IF NOT EXISTS uq_salida_pos_id
    ON salida (pos_id)
    WHERE pos_id IS NOT NULL;
