#!/usr/bin/env bash

# Aplica los cambios de esquema que requiere el código distribuido.
# Es idempotente: puede ejecutarse en cada actualización de una PC.
set -Eeuo pipefail

SOURCE_DIR="${1:?Debe indicar el directorio fuente}"
BACKEND_CONFIG="${2:?Debe indicar application-dev.properties}"

read_property() {
    local key="$1"
    [[ -f "$BACKEND_CONFIG" ]] || return 0
    awk -F= -v key="$key" '$1 == key { sub(/^[^=]*=/, ""); print; exit }' "$BACKEND_CONFIG"
}

DB_URL="${SISTEMA_FINCA_DB_URL:-$(read_property spring.datasource.url)}"
DB_USER="${SISTEMA_FINCA_DB_USER:-$(read_property spring.datasource.username)}"
DB_PASSWORD="${SISTEMA_FINCA_DB_PASSWORD:-$(read_property spring.datasource.password)}"

[[ -n "$DB_URL" && -n "$DB_USER" ]] || {
    echo "No se pudo obtener la conexión de PostgreSQL para aplicar migraciones." >&2
    exit 1
}
command -v psql >/dev/null 2>&1 || {
    echo "Falta psql; no se puede actualizar el esquema de base de datos." >&2
    exit 1
}

# psql usa URI PostgreSQL; Spring usa el mismo valor con el prefijo jdbc:.
DB_URL="${DB_URL#jdbc:}"
esquema_existe() {
    local relation="$1"
    PGPASSWORD="$DB_PASSWORD" psql -At "$DB_URL" -U "$DB_USER" \
        -c "SELECT to_regclass('public.${relation}') IS NOT NULL;"
}

columna_existe() {
    local relation="$1"
    local column="$2"
    PGPASSWORD="$DB_PASSWORD" psql -At "$DB_URL" -U "$DB_USER" \
        -c "SELECT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = '${relation}' AND column_name = '${column}');"
}

PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V16__item_salida_producto_multiple.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V17__inventario_con_decimales.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V18__cantidades_decimales_salida.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V19__produccion_terminada_almacen_y_decimales.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V20__liquidacion_salida_y_caja.sql"
if [[ "$(esquema_existe saldo_caja_denominacion)" != "t" ]]; then
    PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
        -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V21__control_caja_denominaciones.sql"
else
    echo "V21 ya está instalada; se omite su recreación para conservar los índices existentes."
fi
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V22__arqueos_sorpresivos_caja.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V23__caja_oficial_control.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V24__control_banco_y_documentos_caja.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V25__documento_caja_movimiento_efectivo.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V26__documento_produccion_snapshot.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V27__salida_finca_consecutivo_unico.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V28__auditoria_movimientos_caja.sql"
if [[ "$(esquema_existe transferencia_almacen)" != "t" ]]; then
    PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
        -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V29__transferencias_almacen_sc209.sql"
else
    echo "V29 ya está instalada; se conserva el expediente de transferencias existente."
fi
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V30__informe_recepcion_sc204.sql"
if [[ "$(esquema_existe conteo_fisico_almacen)" != "t" ]]; then
    PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
        -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V31__conteo_fisico_almacen_sc215_sc216.sql"
else
    echo "V31 ya está instalada; se conservan los expedientes de inventario físico existentes."
fi
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V32__reporte_finca_tenant.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V33__estructura_organizativa_y_plazas.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V34__expediente_disciplina_laboral.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V35__ciclo_formal_evaluacion_desempeno.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V36__historial_salarial_trabajador.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V37__consecutivo_asiento_contable_seguro.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V38__registro_formas_numeradas.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V39__semillas_formas_numeradas.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V40__numeros_documentales_liquidacion_y_entrega_banco.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V41__inicializar_series_formas_desde_consecutivos.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V42__formas_numeradas_caja_banco_control.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V43__unicidad_formas_por_finca.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V44__nivel_cultural_trabajador.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V45__establecer_nivel_cultural_12_grado.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V46__plan_ingreso_venta.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V47__agregar_indicador_cosecha_tipo_cultivo.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V48__datos_cosecha_en_reporte.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V49__plan_mensual_actividades_y_revision.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V50__dotacion_plan_mensual.sql"
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V51__gastos_plan_mensual_por_centro_costo.sql"
if [[ "$(columna_existe labor activo)" != "t" ]]; then
    PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
        -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V52__ampliar_nomenclador_labor_agricola.sql"
fi
if [[ "$(columna_existe item_salida labor_id)" != "t" ]]; then
    PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
        -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V53__actividad_agricola_en_item_salida.sql"
fi
if [[ "$(columna_existe labor indice_consumo)" != "t" ]]; then
    PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
        -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V54__indice_consumo_labor_agricola.sql"
fi
if [[ "$(columna_existe labor nivel_actividad)" != "t" ]]; then
    PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
        -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V55__nivel_actividad_labor_agricola.sql"
fi
if [[ "$(columna_existe item_salida cantidad_actividad)" != "t" ]]; then
    PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
        -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V56__cantidad_actividad_en_item_salida.sql"
fi
# V57 es idempotente (IF NOT EXISTS): habilita la sincronización idempotente del POS offline.
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V57__salida_pos_id.sql"
# V58 es idempotente (IF NOT EXISTS): precio de costo del producto y costo unitario por línea de salida.
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V58__precio_costo_producto.sql"
# V59 es idempotente (IF NOT EXISTS): forma de pago (cobro) de las ventas del POS.
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V59__pos_cobro.sql"
# V60 es idempotente (IF NOT EXISTS): billetes entregados como vuelto en cobros del POS.
PGPASSWORD="$DB_PASSWORD" psql -v ON_ERROR_STOP=1 "$DB_URL" -U "$DB_USER" \
    -f "$SOURCE_DIR/contabilidad/src/main/resources/db/migration/V60__pos_cobro_desglose_vuelto.sql"
