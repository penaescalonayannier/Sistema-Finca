-- Billetes entregados como vuelto en un cobro en efectivo del POS
-- (JSON denominación -> cantidad). Opcional: los cobros existentes, las
-- transferencias y los POS anteriores (1.3.0) lo dejan en NULL.
ALTER TABLE pos_cobro ADD COLUMN IF NOT EXISTS desglose_vuelto TEXT;
