#!/usr/bin/env bash
#
# ============================================
# Script    : actualizar-esquema-2.11.0.sh
# Propósito : Actualización 2.11.0 de la base de gbpublisher. UN ISBN POR
#             FORMATO (decisión de Alberto del 13/12/2026, la regla de la
#             Cámara del Libro): el impreso y el PDF comparten un ISBN y el
#             EPUB lleva el suyo.
#               libros_md.isbn_electronico → isbn_epub (MISMA POSICIÓN: EL
#                 NÚMERO YA ERA EL IDENTIFICADOR DEL EPUB, urn:isbn)
#               libros_md.isbn_impreso     → QUEDA; SU COMENTARIO DICE QUE ES
#                 EL DEL IMPRESO Y EL PDF
#               libros_md.encuadernacion   → NUEVA, AL FINAL (SC-22):
#                 rustica | tapa_dura; NULL = SIN CARGAR
#               v_web_libro                → SE RECREA CON
#                 l.isbn_epub AS isbn_electronico: EL CONTRATO CON gbWeb NO
#                 CAMBIA DE NOMBRE NI DE CANTIDAD DE COLUMNAS
# Uso       : sudo bash actualizar-esquema-2.11.0.sh
# Reglas    : BBDD_LEEME.md §5 y SC-22. IDEMPOTENTE (DECIDE POR
#             information_schema); respaldo verificado; verificación
#             posterior; sin efecto si ya está aplicado. Exige la 2.10.0.
# Frenos    : otra VIEW que use libros_md.isbn_electronico (quedaría rota,
#             GV-169), o una v_web_libro que no nombre la columna como la
#             dejó la 1.22.0 (la recreación no sabría qué cambiar).
# Avisos    : libros con el mismo ISBN en impreso y electrónico (el EPUB
#             necesita el suyo) y libros con ISBN electrónico sin impreso (el
#             PDF queda sin ISBN): no se toca el dato, se lista.
# Orden     : JUNTO CON LA APLICACIÓN NUEVA, EN TODOS LOS PUESTOS. La
#             validación de arranque (m_ConexionBD.ValidarEsquemaBD) exige la
#             cantidad exacta de columnas: libros_md pasa de 83 a 84.
# Volver    : el script escribe junto al respaldo un
#             gbpublisher-volver-2.11.0-*.sql que deshace el cambio sin
#             tocar el resto (la encuadernación cargada después se pierde).
#             El respaldo completo queda por las dudas.
# ============================================

set -euo pipefail

# --- 0. CONFIGURACIÓN ---
DB="gbpublisher"
PARCHE="actualizacion-2.11.0"
PREVIO="actualizacion-2.10.0"
DESCRIPCION="libros_md.isbn_epub (antes isbn_electronico), libros_md.encuadernacion; v_web_libro con isbn_epub AS isbn_electronico"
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

# LAS DEFINICIONES: EL ISBN COMO HOY (varchar(17), SIN CHECK), CON COMENTARIO
DEF_EPUB="VARCHAR(17) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT 'ISBN de la edición EPUB (2.11.0; antes isbn_electronico)'"
DEF_IMPRESO="VARCHAR(17) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT 'ISBN del impreso, que comparte el PDF (2.11.0)'"
DEF_ENCUADERNACION="ENUM('rustica','tapa_dura') CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT 'Encuadernación del impreso; NULL = sin cargar (2.11.0)'"
# LA VUELTA ATRÁS REPONE LAS DEFINICIONES DEL BASELINE 2.0.0
DEF_VIEJA="VARCHAR(17) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL"
# EL FRAGMENTO DE v_web_libro QUE CAMBIA, COMO LO GUARDA MySQL EN
# information_schema.VIEWS (MEDIDO EN 8.0.46). EL NOMBRE DE LA COLUMNA DE LA
# VISTA NO CAMBIA: gbWeb SIGUE LEYENDO isbn_electronico
FRAG_VIEJO='`l`.`isbn_electronico` AS `isbn_electronico`'
FRAG_NUEVO='`l`.`isbn_epub` AS `isbn_electronico`'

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

definicion_vista() {
  valor "SELECT VIEW_DEFINITION FROM information_schema.VIEWS WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME='$1';"
}

# --- 1. BIENVENIDA ---
echo
echo "${NEGRITA}Actualización del esquema de gbpublisher a 2.11.0${RESET}"
echo "---------------------------------------------------"
echo "Un ISBN por formato: el impreso y el PDF comparten uno, el EPUB lleva el suyo."
echo "El ISBN electrónico pasa a ser el del EPUB y se suma la encuadernación del impreso."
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
  error "Falta la 2.10.0. Aplique primero actualizar-esquema-2.10.0.sh."
  exit 1
fi

if [ "$(existe_tabla libros_md)" != "1" ]; then
  error "No existe la tabla libros_md. No se modificó nada."
  exit 1
fi

# --- 3. ESTADO REAL (information_schema, NO esquema_version) ---
# CADA CAMBIO SE DECIDE POR SÍ MISMO: UNA CORRIDA INTERRUMPIDA SE RETOMA
HAY_VIEJO="$(existe_columna libros_md isbn_electronico)"
HAY_ENC="$(existe_columna libros_md encuadernacion)"
HAY_VISTA="$(existe_tabla v_web_libro)"
DEF_VISTA=""
if [ "$HAY_VISTA" = "1" ]; then
  DEF_VISTA="$(definicion_vista v_web_libro)"
fi
# LA VISTA SE RECREA SI TODAVÍA NOMBRA LA COLUMNA VIEJA (TAMBIÉN EN UNA
# CORRIDA INTERRUMPIDA DESPUÉS DEL ALTER, CUANDO QUEDÓ ROTA)
VISTA_VIEJA=0
case "$DEF_VISTA" in
  *"$FRAG_VIEJO"*) VISTA_VIEJA=1 ;;
esac

CAMBIOS=""
if [ "$HAY_VIEJO" = "1" ]; then
  CAMBIOS="CHANGE COLUMN isbn_electronico isbn_epub ${DEF_EPUB}, MODIFY COLUMN isbn_impreso ${DEF_IMPRESO}"
fi
if [ "$HAY_ENC" = "0" ]; then
  # SIN AFTER: VA AL FINAL (SC-22)
  CAMBIOS="${CAMBIOS:+${CAMBIOS}, }ADD COLUMN encuadernacion ${DEF_ENCUADERNACION}"
fi

if [ -z "$CAMBIOS" ] && [ "$VISTA_VIEJA" = "0" ]; then
  ok "El ISBN del EPUB, la encuadernación y la vista de gbWeb ya están."
else
  [ "$HAY_VIEJO" = "0" ] || info "libros_md: isbn_electronico pasa a llamarse isbn_epub, en su lugar."
  [ "$HAY_ENC" = "1" ] || info "libros_md: agrega encuadernacion al final."
  [ "$VISTA_VIEJA" = "0" ] || info "v_web_libro: lee isbn_epub y lo sigue entregando como isbn_electronico."

  # --- 4. FRENOS ---
  FRENO=0
  # OTRA VIEW CON LA COLUMNA VIEJA QUEDARÍA ROTA (GV-169): SOLO SE SABE
  # RECREAR v_web_libro
  OTRAS="$(valor "SELECT GROUP_CONCAT(TABLE_NAME) FROM information_schema.VIEWS
    WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME <> 'v_web_libro'
      AND VIEW_DEFINITION LIKE '%\`isbn_electronico\`%';")"
  if [ -n "$OTRAS" ] && [ "$OTRAS" != "NULL" ]; then
    error "La columna libros_md.isbn_electronico la usa: ${OTRAS}"
    FRENO=1
  fi
  # v_web_libro NOMBRA LA COLUMNA DE OTRA FORMA: NO SE ADIVINA EL REEMPLAZO
  if [ "$HAY_VIEJO" = "1" ] && [ "$HAY_VISTA" = "1" ] && [ "$VISTA_VIEJA" = "0" ]; then
    case "$DEF_VISTA" in
      *isbn_electronico*)
        error "v_web_libro usa isbn_electronico de una forma que este script no reconoce."
        FRENO=1 ;;
    esac
  fi
  if [ "$FRENO" = "1" ]; then
    error "No se modificó nada."
    exit 1
  fi

  # --- 5. INFORME: LOS DATOS QUE EL EDITOR TIENE QUE MIRAR ---
  # NO SE TOCAN: CON LA REGLA NUEVA CADA CASO PIDE UNA DECISIÓN DEL EDITOR
  if [ "$HAY_VIEJO" = "1" ]; then
    N_IGUALES="$(valor "SELECT COUNT(*) FROM \`${DB}\`.libros_md
      WHERE NULLIF(TRIM(isbn_electronico), '') IS NOT NULL AND TRIM(isbn_electronico) = TRIM(isbn_impreso);")"
    if [ "$N_IGUALES" != "0" ]; then
      warn "${N_IGUALES} libro(s) con el mismo ISBN en impreso y electrónico: el EPUB necesita el suyo."
      mysql_adm -t "$DB" -e "SELECT id_libro, LEFT(titulo_libro, 50) AS titulo, isbn_impreso
        FROM libros_md WHERE NULLIF(TRIM(isbn_electronico), '') IS NOT NULL
          AND TRIM(isbn_electronico) = TRIM(isbn_impreso) ORDER BY id_libro;"
    fi
    N_SOLO_E="$(valor "SELECT COUNT(*) FROM \`${DB}\`.libros_md
      WHERE NULLIF(TRIM(isbn_electronico), '') IS NOT NULL AND NULLIF(TRIM(isbn_impreso), '') IS NULL;")"
    if [ "$N_SOLO_E" != "0" ]; then
      warn "${N_SOLO_E} libro(s) con ISBN electrónico y sin impreso: el número queda en el EPUB y el PDF sin ISBN."
      echo "  Si ese número era el del PDF, en la ficha páselo a «ISBN impreso / PDF»."
      mysql_adm -t "$DB" -e "SELECT id_libro, LEFT(titulo_libro, 50) AS titulo, isbn_electronico
        FROM libros_md WHERE NULLIF(TRIM(isbn_electronico), '') IS NOT NULL
          AND NULLIF(TRIM(isbn_impreso), '') IS NULL ORDER BY id_libro;"
    fi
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
  RESPALDO="${DIR_RESPALDO}/gbpublisher-antes-2.11.0-${MARCA}.sql"
  VOLVER_SQL="${DIR_RESPALDO}/gbpublisher-volver-2.11.0-${MARCA}.sql"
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
  if ! grep -q "CREATE TABLE \`libros_md\`" "$RESPALDO"; then
    error "El respaldo no contiene la tabla libros_md. No se modificó nada."
    exit 1
  fi
  ok "Respaldo verificado ($(du -h "$RESPALDO" | cut -f1))."

  # --- 8. LA VUELTA ATRÁS, ANTES DE TOCAR NADA ---
  # DESHACE SOLO ESTE CAMBIO: LA COLUMNA VUELVE A isbn_electronico EN SU
  # LUGAR, SE BORRA LA ENCUADERNACIÓN Y LA VISTA VUELVE A LEER LA COLUMNA
  # VIEJA (DESPUÉS DEL ALTER: ANTES NO EXISTE)
  DEF_VISTA_VOLVER="${DEF_VISTA}"
  case "$DEF_VISTA_VOLVER" in
    *"$FRAG_NUEVO"*) DEF_VISTA_VOLVER="${DEF_VISTA_VOLVER/"$FRAG_NUEVO"/"$FRAG_VIEJO"}" ;;
  esac
  {
    echo "-- VUELTA ATRÁS DE LA ACTUALIZACIÓN 2.11.0 (generado el ${MARCA})"
    echo "-- sudo mysql ${DB} < $(basename "$VOLVER_SQL")"
    echo "ALTER TABLE libros_md"
    echo "  CHANGE COLUMN isbn_epub isbn_electronico ${DEF_VIEJA},"
    echo "  MODIFY COLUMN isbn_impreso ${DEF_VIEJA},"
    echo "  DROP COLUMN encuadernacion;"
    if [ -n "$DEF_VISTA_VOLVER" ]; then
      echo "CREATE OR REPLACE SQL SECURITY DEFINER VIEW v_web_libro AS ${DEF_VISTA_VOLVER};"
    fi
    echo "DELETE FROM esquema_version WHERE parche = '${PARCHE}';"
  } > "$VOLVER_SQL"
  ok "Vuelta atrás escrita en ${VOLVER_SQL}"

  FILAS_LIB="$(valor "SELECT COUNT(*) FROM \`${DB}\`.libros_md;")"
  N_ISBN_ANTES="$(valor "SELECT COUNT(*) FROM \`${DB}\`.libros_md WHERE NULLIF(TRIM($( [ "$HAY_VIEJO" = "1" ] && echo isbn_electronico || echo isbn_epub )), '') IS NOT NULL;")"
  COLS_LIB="$(columnas libros_md)"

  # --- 9. LOS CAMBIOS ---
  # UN SOLO ALTER: EN MySQL 8 EL DDL ES ATÓMICO. LA VISTA SE RECREA DESPUÉS:
  # ENTRE LAS DOS SENTENCIAS gbWeb PUEDE VER UN ERROR 1356 POR UN INSTANTE
  if [ -n "$CAMBIOS" ]; then
    mysql_adm "$DB" -e "ALTER TABLE libros_md ${CAMBIOS};"
    ok "libros_md actualizada."
  fi
  if [ "$VISTA_VIEJA" = "1" ]; then
    DEF_NUEVA="${DEF_VISTA/"$FRAG_VIEJO"/"$FRAG_NUEVO"}"
    mysql_adm "$DB" -e "CREATE OR REPLACE SQL SECURITY DEFINER VIEW v_web_libro AS ${DEF_NUEVA};"
    ok "v_web_libro recreada."
  fi

  # --- 10. VERIFICACIÓN POSTERIOR ---
  FALLA=""
  [ "$(existe_columna libros_md isbn_epub)" = "1" ] || FALLA="falta libros_md.isbn_epub"
  [ "$(existe_columna libros_md isbn_electronico)" = "0" ] || FALLA="sigue libros_md.isbn_electronico"
  [ "$(ultima_columna libros_md)" = "encuadernacion" ] || FALLA="libros_md.encuadernacion no quedó al final"
  [ "$(columnas libros_md)" = "84" ] || FALLA="libros_md quedó con $(columnas libros_md) columnas y se esperaban 84"
  [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.libros_md;")" = "$FILAS_LIB" ] || FALLA="libros_md cambió de cantidad de filas"
  N_ISBN_DESPUES="$(valor "SELECT COUNT(*) FROM \`${DB}\`.libros_md WHERE NULLIF(TRIM(isbn_epub), '') IS NOT NULL;")"
  [ "$N_ISBN_DESPUES" = "$N_ISBN_ANTES" ] || FALLA="${N_ISBN_ANTES} ISBN electrónicos antes y ${N_ISBN_DESPUES} del EPUB después"
  if [ "$HAY_VISTA" = "1" ]; then
    case "$(definicion_vista v_web_libro)" in
      *"$FRAG_NUEVO"*) ;;
      *) FALLA="v_web_libro no lee isbn_epub" ;;
    esac
  fi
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
  ok "Verificación correcta: libros_md ${COLS_LIB} → $(columnas libros_md) columnas; filas, ISBN y vistas intactos."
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
ok "${NEGRITA}Actualización 2.11.0 lista.${RESET}"
