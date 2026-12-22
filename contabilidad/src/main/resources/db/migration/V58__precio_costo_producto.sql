-- Precio de costo opcional del producto, para comparar costo contra venta.
-- Es nullable y sin valor por defecto: los productos existentes quedan sin costo definido.
ALTER TABLE productos ADD COLUMN IF NOT EXISTS precio_costo DOUBLE PRECISION;

-- Costo unitario congelado en cada línea de salida al momento de la venta.
-- NULL cuando el producto no tenía precio de costo definido.
ALTER TABLE item_salida ADD COLUMN IF NOT EXISTS costo_unitario DOUBLE PRECISION;
