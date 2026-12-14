#!/usr/bin/env bash
#
# ============================================
# Script    : actualizar-esquema-2.12.0.sh
# Propósito : Actualización 2.12.0 de la base de gbpublisher. EL
#             FINANCIAMIENTO ESTRUCTURADO DEL LIBRO Y DE CADA PIEZA (decisión
#             de Alberto del 13/12/2026, salida Thoth, punto C), CON EL MOLDE
#             DE articulo_financiamiento DE LA REVISTA:
#               libro_financiamiento    → TABLA NUEVA: los financiadores del
#                 libro, en orden (nombre, ROR o Funder ID, número de proyecto)
#               capitulo_financiamiento → TABLA NUEVA: los de cada pieza
#               capitulos.financiamiento y capitulos.numero_proyecto → SE
#                 PASAN A capitulo_financiamiento Y SE BORRAN. LA DECLARACIÓN
#                 (funding_statement) QUEDA: ES LA PROSA QUE SE IMPRIME
# Uso       : sudo bash actualizar-esquema-2.12.0.sh
# Reglas    : BBDD_LEEME.md §5 y SC-22. IDEMPOTENTE (DECIDE POR
#             information_schema); respaldo verificado; verificación
#             posterior; sin efecto si ya está aplicado. Exige la 2.11.0.
# Pasaje    : el texto pasa solo si tiene la forma que escribe la ficha: UN
#             financiador, «Nombre» o «Nombre (https://ror.org/0xxxxxxxx)», y
#             un número de proyecto sin «;». Los saltos de línea y espacios de
#             los bordes no cuentan.
# Frenos    : una pieza con otra forma (varios financiadores, otro
#             identificador, número de proyecto sin financiador): se
#             perdería el dato al borrar la columna. Se lista; se resuelve con
#             la aplicación actual (llevar el texto a la forma de arriba, o
#             vaciarlo y cargarlo después en la ficha nueva) y se vuelve a
#             correr. También frena una VIEW que use las columnas que se van.
# Orden     : JUNTO CON LA APLICACIÓN NUEVA, EN TODOS LOS PUESTOS. La
#             validación de arranque (m_ConexionBD.ValidarEsquemaBD) exige la
#             cantidad exacta de columnas: capitulos pasa de 78 a 76.
# Volver    : el script escribe junto al respaldo un
#             gbpublisher-volver-2.12.0-*.sql que repone las dos columnas con
#             el primer financiador de cada pieza y borra las tablas (lo
#             cargado después en el libro se pierde). El respaldo completo
#             queda por las dudas.
# ============================================

set -euo pipefail

# --- 0. CONFIGURACIÓN ---
DB="gbpublisher"
PARCHE="actualizacion-2.12.0"
PREVIO="actualizacion-2.11.0"
DESCRIPCION="Financiamiento estructurado: tablas libro_financiamiento y capitulo_financiamiento; capitulos.financiamiento y numero_proyecto pasan a la tabla"
# EL RESPALDO VA A LA CARPETA DEL USUARIO QUE PIDIÓ EL PERMISO, NO A LA DE
# root: CON sudo, HOME ES /root (GV-235, MEDIDO EN MINT 22). sudo DEJA
# SUDO_USER Y pkexec DEJA PKEXEC_UID. GBP_DIR_RESPALDOS LO FIJA QUIEN LLAMA
USUARIO_RESPALDO="${SUDO_USER:-}"
if [ -z "$USUARIO_RESPALDO" ] && [ -n "${PKEXEC_UID:-}" ]; then
  USUARIO_RESPALDO="$(id -nu "$PKEXEC_UID" 2>/dev/null || true)"
fi
HOME_RESPALDO="$HOME"
if [ -n "$USUARIO_RESPALDO" ]; then
  HOME_RESPALDO="$(getent passwd "$USUARIO_RESPALDO" | cut -d: -f6 || true)"
  [ -n "$HOME_RESPALDO" ] || HOME_RESPALDO="$HOME"
fi
DIR_RESPALDO="${GBP_DIR_RESPALDOS:-${HOME_RESPALDO}/gbpublisher-respaldos}"

# AL SALIR, POR DONDE SEA, LA CARPETA Y LOS RESPALDOS QUEDAN A NOMBRE DE ESE
# USUARIO: SIN ESTO SERÍAN DE root Y NO LOS PODRÍA ABRIR NI BORRAR
entregar_respaldos() {
  if [ -n "$USUARIO_RESPALDO" ] && [ "$(id -u)" -eq 0 ] && [ -d "$DIR_RESPALDO" ]; then
    chown -R "${USUARIO_RESPALDO}:" "$DIR_RESPALDO" 2>/dev/null || true
  fi
}
trap entregar_respaldos EXIT

# LAS TABLAS: EL MOLDE DE articulo_financiamiento (financiador NOT NULL,
# id_financiador Y tipo_id JUNTOS) MÁS orden DESDE 1 Y ÚNICO POR DUEÑO
sql_tabla() {
  local TABLA="$1" DUENO="$2" REF="$3" REFCOL="$4" QUIEN="$5"
  cat <<SQL
CREATE TABLE ${TABLA} (
  id INT NOT NULL AUTO_INCREMENT,
  ${DUENO} INT NOT NULL,
  orden INT NOT NULL COMMENT 'Desde 1, en el orden de la ficha',
  financiador VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL COMMENT 'Nombre de la institución (Crossref funder_name, Thoth institutionName)',
  id_financiador VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT 'ROR como URL completa o Funder ID como DOI sin resolvedor',
  tipo_id ENUM('ror','funder_id') CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL,
  numero_proyecto VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT 'Crossref award_number, Thoth grantNumber',
  PRIMARY KEY (id),
  UNIQUE KEY uk_${TABLA}_orden (${DUENO}, orden),
  CONSTRAINT fk_${TABLA}_${REF} FOREIGN KEY (${DUENO}) REFERENCES ${REF} (${REFCOL}) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT chk_${TABLA}_id CHECK ((id_financiador IS NULL) = (tipo_id IS NULL)),
  CONSTRAINT chk_${TABLA}_orden CHECK (orden >= 1),
  CONSTRAINT chk_${TABLA}_nombre CHECK (financiador <> '')
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci ROW_FORMAT=DYNAMIC COMMENT='Financiamiento estructurado ${QUIEN} (2.12.0)';
SQL
}
SQL_LIBRO="$(sql_tabla libro_financiamiento id_libro libros_md id_libro 'del libro')"
SQL_CAPITULO="$(sql_tabla capitulo_financiamiento id_capitulo capitulos id_capitulo 'de cada pieza')"

# EL TEXTO DE LA PIEZA, SIN ESPACIOS NI SALTOS EN LOS BORDES (TRIM DE MySQL
# SOLO QUITA ESPACIOS). LAS EXPRESIONES VAN EN SQL ENTRE COMILLAS SIMPLES
FIN="REGEXP_REPLACE(COALESCE(c.financiamiento, ''), '^[[:space:]]+|[[:space:]]+\$', '')"
PRO="REGEXP_REPLACE(COALESCE(c.numero_proyecto, ''), '^[[:space:]]+|[[:space:]]+\$', '')"
# LAS DOS FORMAS QUE PASAN: «Nombre» O «Nombre (https://ror.org/0xxxxxxxx)»
FORMA_SOLO="'^[^;()]+\$'"
FORMA_ROR="'^[^;()]+ \\\\(https://ror\\\\.org/0[a-z0-9]{8}\\\\)\$'"
PASA="((${FIN} = '' AND ${PRO} = '')
  OR (${FIN} <> '' AND (REGEXP_LIKE(${FIN}, ${FORMA_SOLO}, 'c') OR REGEXP_LIKE(${FIN}, ${FORMA_ROR}, 'c'))
      AND CHAR_LENGTH(${FIN}) <= 540
      AND (${PRO} = '' OR (CHAR_LENGTH(${PRO}) <= 200 AND ${PRO} NOT LIKE '%;%'))))"

if [ -t 1 ]; then
  ROJO=$'\e[0;31m'; VERDE=$'\e[0;32m'; AMBAR=$'\e[0;33m'
  AZUL=$'\e[0;34m'; NEGRITA=$'\e[1m'; RESET=$'\e[0m'
else
  ROJO=""; VERDE=""; AMBAR=""; AZUL=""; NEGRITA=""; RESET=""
fi

info()  { echo "${AZUL}➜${RESET} $*"; }
ok()    { echo "${VERDE}✔${RESET} $*"; }
warn()  { echo "${AMBAR}⚠${RESET} $*"; }
error() { echo "${ROJO}✖${RESET} $*" >&2; }

if [ "$(id -u)" -eq 0 ]; then SUDO=""; else SUDO="sudo"; fi

mysql_adm() {
  $SUDO mysql --default-character-set=utf8mb4 "$@"
}

# -r (raw): SIN ÉL, EL MODO -B DUPLICA LAS BARRAS DE UN VALOR CON APÓSTROFO
valor() {
  mysql_adm -N -B -r -e "$1"
}

existe_tabla() {
  valor "SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME='$1';"
}

existe_columna() {
  valor "SELECT COUNT(*) FROM information_schema.COLUMNS
    WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME='$1' AND COLUMN_NAME='$2';"
}

columnas() {
  valor "SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME='$1';"
}

ultima_columna() {
  valor "SELECT COLUMN_NAME FROM information_schema.COLUMNS
    WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME='$1' ORDER BY ORDINAL_POSITION DESC LIMIT 1;"
}

# --- 1. BIENVENIDA ---
echo
echo "${NEGRITA}Actualización del esquema de gbpublisher a 2.12.0${RESET}"
echo "---------------------------------------------------"
echo "El libro y cada pieza pasan a tener financiadores estructurados (nombre, ROR o"
echo "Funder ID, número de proyecto), como los artículos de la revista."
echo "${AMBAR}La aplicación nueva y esta actualización van juntas, en todos los puestos.${RESET}"
echo

# --- 2. VERIFICACIONES PREVIAS ---
if ! command -v mysql >/dev/null 2>&1 || ! command -v mysqldump >/dev/null 2>&1; then
  error "Faltan los clientes mysql o mysqldump."
  exit 1
fi

if [ -n "$SUDO" ] && ! sudo -v; then
  error "No se pudieron obtener permisos de administrador (sudo)."
  exit 1
fi

if ! mysql_adm -e "SELECT 1;" >/dev/null 2>&1; then
  error "No se pudo conectar al servidor con la cuenta administrativa."
  exit 1
fi

if [ "$(existe_tabla esquema_version)" != "1" ]; then
  error "La base no tiene la tabla esquema_version: no parece instalada desde un baseline."
  exit 1
fi

if [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.esquema_version WHERE parche='${PREVIO}';")" = "0" ]; then
  error "Falta la 2.11.0. Aplique primero actualizar-esquema-2.11.0.sh."
  exit 1
fi

for t in capitulos libros_md; do
  if [ "$(existe_tabla "$t")" != "1" ]; then
    error "No existe la tabla ${t}. No se modificó nada."
    exit 1
  fi
done

# --- 3. ESTADO REAL (information_schema, NO esquema_version) ---
# CADA CAMBIO SE DECIDE POR SÍ MISMO: UNA CORRIDA INTERRUMPIDA SE RETOMA
HAY_LIBRO="$(existe_tabla libro_financiamiento)"
HAY_CAPITULO="$(existe_tabla capitulo_financiamiento)"
HAY_FIN="$(existe_columna capitulos financiamiento)"
HAY_PRO="$(existe_columna capitulos numero_proyecto)"

if [ "$HAY_LIBRO" = "1" ] && [ "$HAY_CAPITULO" = "1" ] && [ "$HAY_FIN" = "0" ] && [ "$HAY_PRO" = "0" ]; then
  ok "Las tablas de financiamiento ya están y las columnas de texto ya se pasaron."
else
  if [ "$HAY_FIN" != "$HAY_PRO" ]; then
    error "capitulos tiene una sola de financiamiento y numero_proyecto: estado inesperado. No se modificó nada."
    exit 1
  fi
  [ "$HAY_LIBRO" = "1" ] || info "crea la tabla libro_financiamiento."
  [ "$HAY_CAPITULO" = "1" ] || info "crea la tabla capitulo_financiamiento."
  [ "$HAY_FIN" = "0" ] || info "capitulos: financiamiento y numero_proyecto pasan a capitulo_financiamiento y se borran."

  # --- 4. FRENOS ---
  FRENO=0
  if [ "$HAY_FIN" = "1" ]; then
    # UNA PIEZA CON OTRA FORMA PERDERÍA EL DATO AL BORRAR LA COLUMNA
    N_AJENOS="$(valor "SELECT COUNT(*) FROM \`${DB}\`.capitulos c WHERE NOT ${PASA};")"
    if [ "$N_AJENOS" != "0" ]; then
      error "Hay ${N_AJENOS} pieza(s) con un financiamiento que no se puede pasar solo:"
      mysql_adm -t "$DB" -e "SELECT c.id_capitulo, c.nombre_archivo, LEFT(${FIN}, 60) AS financiamiento, LEFT(${PRO}, 30) AS numero_proyecto
        FROM capitulos c WHERE NOT ${PASA} ORDER BY c.id_libro, c.nombre_archivo;"
      echo "  Con la aplicación actual, en cada pieza deje un solo financiador con la forma"
      echo "  «Nombre» o «Nombre (https://ror.org/0xxxxxxxx)» y el número de proyecto sin «;»,"
      echo "  o vacíe los dos campos y cárguelos después en la ficha nueva. Después vuelva a correr este script."
      FRENO=1
    fi
    # UNA VIEW QUE USE UNA COLUMNA QUE SE BORRA QUEDA ROTA (GV-169)
    for c in financiamiento numero_proyecto; do
      VISTAS="$(valor "SELECT GROUP_CONCAT(TABLE_NAME) FROM information_schema.VIEWS
        WHERE TABLE_SCHEMA='${DB}' AND VIEW_DEFINITION LIKE '%\`capitulos\`.\`${c}\`%';")"
      if [ -n "$VISTAS" ] && [ "$VISTAS" != "NULL" ]; then
        error "La columna capitulos.${c} la usa: ${VISTAS}"
        FRENO=1
      fi
    done
  fi
  if [ "$FRENO" = "1" ]; then
    error "No se modificó nada."
    exit 1
  fi

  # --- 5. INFORME: LO QUE PASA ---
  N_PASAN=0
  if [ "$HAY_FIN" = "1" ]; then
    N_PASAN="$(valor "SELECT COUNT(*) FROM \`${DB}\`.capitulos c WHERE ${FIN} <> '';")"
    info "${N_PASAN} pieza(s) con financiamiento pasan a capitulo_financiamiento."
  fi

  # --- 6. CONFIRMACIÓN ---
  echo
  if [ "${GBP_SIN_PREGUNTAS:-0}" = "1" ]; then
    # LO LLAMA EL INSTALADOR, QUE YA PIDIÓ LA CONFIRMACIÓN (SC-107)
    RESPUESTA="SI"
  else
    read -r -p "Para continuar, escriba SI en mayúsculas: " RESPUESTA
  fi
  if [ "$RESPUESTA" != "SI" ]; then
    warn "Cancelado. No se modificó nada."
    exit 0
  fi

  # --- 7. RESPALDO PREVIO VERIFICADO ---
  mkdir -p "$DIR_RESPALDO"
  MARCA="$(date '+%Y%m%d-%H%M%S')"
  RESPALDO="${DIR_RESPALDO}/gbpublisher-antes-2.12.0-${MARCA}.sql"
  VOLVER_SQL="${DIR_RESPALDO}/gbpublisher-volver-2.12.0-${MARCA}.sql"
  info "Respaldo en ${RESPALDO}"

  $SUDO mysqldump --single-transaction --routines --triggers --events \
    --default-character-set=utf8mb4 "$DB" > "$RESPALDO"

  if [ ! -s "$RESPALDO" ]; then
    error "El respaldo quedó vacío. No se modificó nada."
    exit 1
  fi
  if ! tail -n 1 "$RESPALDO" | grep -q "Dump completed"; then
    error "El respaldo no terminó completo (falta la marca final). No se modificó nada."
    exit 1
  fi
  if ! grep -q "CREATE TABLE \`capitulos\`" "$RESPALDO"; then
    error "El respaldo no contiene la tabla capitulos. No se modificó nada."
    exit 1
  fi
  ok "Respaldo verificado ($(du -h "$RESPALDO" | cut -f1))."

  # --- 8. LA VUELTA ATRÁS, ANTES DE TOCAR NADA ---
  # REPONE LAS DOS COLUMNAS EN SU LUGAR CON EL PRIMER FINANCIADOR DE CADA
  # PIEZA, EN LA FORMA DE LA FICHA VIEJA, Y BORRA LAS DOS TABLAS
  cat > "$VOLVER_SQL" <<SQL
-- VUELTA ATRÁS DE LA ACTUALIZACIÓN 2.12.0 (generado el ${MARCA})
-- sudo mysql ${DB} < $(basename "$VOLVER_SQL")
ALTER TABLE capitulos
  ADD COLUMN financiamiento TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL AFTER dataset_asociado,
  ADD COLUMN numero_proyecto TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL AFTER financiamiento;
UPDATE capitulos c JOIN capitulo_financiamiento f ON f.id_capitulo = c.id_capitulo AND f.orden = 1
  SET c.financiamiento = IF(f.tipo_id = 'ror', CONCAT(f.financiador, ' (', f.id_financiador, ')'), f.financiador),
      c.numero_proyecto = f.numero_proyecto;
DROP TABLE IF EXISTS capitulo_financiamiento;
DROP TABLE IF EXISTS libro_financiamiento;
DELETE FROM esquema_version WHERE parche = '${PARCHE}';
SQL
  ok "Vuelta atrás escrita en ${VOLVER_SQL}"

  FILAS_CAP="$(valor "SELECT COUNT(*) FROM \`${DB}\`.capitulos;")"

  # --- 9. LOS CAMBIOS ---
  # LAS TABLAS PRIMERO; EL PASAJE Y EL BORRADO DE LAS COLUMNAS EN UNA
  # TRANSACCIÓN PARA EL INSERT (EL ALTER DE MySQL CONFIRMA SOLO: VA DESPUÉS
  # DE COMPROBAR LO PASADO)
  if [ "$HAY_LIBRO" = "0" ]; then
    mysql_adm "$DB" -e "$SQL_LIBRO"
    ok "Tabla libro_financiamiento creada."
  fi
  if [ "$HAY_CAPITULO" = "0" ]; then
    mysql_adm "$DB" -e "$SQL_CAPITULO"
    ok "Tabla capitulo_financiamiento creada."
  fi
  if [ "$HAY_FIN" = "1" ]; then
    # UNA CORRIDA INTERRUMPIDA DESPUÉS DEL INSERT NO DUPLICA: SE REEMPLAZA LO
    # PASADO DE LAS PIEZAS QUE TODAVÍA TIENEN EL TEXTO
    mysql_adm "$DB" -e "START TRANSACTION;
      DELETE f FROM capitulo_financiamiento f JOIN capitulos c ON c.id_capitulo = f.id_capitulo WHERE ${FIN} <> '';
      INSERT INTO capitulo_financiamiento (id_capitulo, orden, financiador, id_financiador, tipo_id, numero_proyecto)
        SELECT c.id_capitulo, 1,
          REGEXP_REPLACE(${FIN}, ' \\\\(https://ror\\\\.org/0[a-z0-9]{8}\\\\)\$', ''),
          NULLIF(REGEXP_SUBSTR(${FIN}, 'https://ror\\\\.org/0[a-z0-9]{8}'), ''),
          IF(REGEXP_LIKE(${FIN}, ${FORMA_ROR}, 'c'), 'ror', NULL),
          NULLIF(${PRO}, '')
        FROM capitulos c WHERE ${FIN} <> '';
      COMMIT;"
    N_PASADOS="$(valor "SELECT COUNT(*) FROM \`${DB}\`.capitulo_financiamiento f JOIN \`${DB}\`.capitulos c ON c.id_capitulo = f.id_capitulo WHERE ${FIN} <> '';")"
    if [ "$N_PASADOS" != "$N_PASAN" ]; then
      error "Se pasaron ${N_PASADOS} de ${N_PASAN} financiamientos. NO se borraron las columnas."
      exit 1
    fi
    ok "${N_PASADOS} financiamiento(s) pasados."
    mysql_adm "$DB" -e "ALTER TABLE capitulos DROP COLUMN financiamiento, DROP COLUMN numero_proyecto;"
    ok "capitulos: financiamiento y numero_proyecto borradas."
  fi

  # --- 10. VERIFICACIÓN POSTERIOR ---
  FALLA=""
  [ "$(existe_columna capitulos financiamiento)" = "0" ] || FALLA="sigue capitulos.financiamiento"
  [ "$(existe_columna capitulos numero_proyecto)" = "0" ] || FALLA="sigue capitulos.numero_proyecto"
  [ "$(columnas capitulos)" = "76" ] || FALLA="capitulos quedó con $(columnas capitulos) columnas y se esperaban 76"
  [ "$(columnas libro_financiamiento)" = "7" ] || FALLA="libro_financiamiento quedó con $(columnas libro_financiamiento) columnas y se esperaban 7"
  [ "$(columnas capitulo_financiamiento)" = "7" ] || FALLA="capitulo_financiamiento quedó con $(columnas capitulo_financiamiento) columnas y se esperaban 7"
  [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.capitulos;")" = "$FILAS_CAP" ] || FALLA="capitulos cambió de cantidad de filas"
  # LAS VIEW SIGUEN LEYÉNDOSE
  for v in $(valor "SELECT TABLE_NAME FROM information_schema.VIEWS WHERE TABLE_SCHEMA='${DB}';"); do
    if ! mysql_adm "$DB" -e "SELECT 1 FROM \`${v}\` LIMIT 1;" >/dev/null 2>&1; then
      FALLA="la vista ${v} quedó rota"
    fi
  done
  if [ -n "$FALLA" ]; then
    error "Verificación fallida: ${FALLA}. NO se registra la actualización."
    echo "  Para volver: sudo mysql ${DB} < ${RESPALDO}"
    exit 1
  fi
  ok "Verificación correcta: capitulos 76 columnas, tablas de financiamiento creadas, filas y vistas intactas."
  echo
  info "Para volver atrás:"
  echo "  sudo mysql ${DB} < ${VOLVER_SQL}"
  echo "  (o el respaldo completo: sudo mysql ${DB} < ${RESPALDO})"
fi

# --- 11. REGISTRO ---
if [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.esquema_version WHERE parche='${PARCHE}';")" = "0" ]; then
  mysql_adm "$DB" -e "INSERT INTO esquema_version (parche, descripcion) VALUES ('${PARCHE}', '${DESCRIPCION}');"
  ok "Registrado en esquema_version como ${PARCHE}."
fi

echo
ok "${NEGRITA}Actualización 2.12.0 lista.${RESET}"
