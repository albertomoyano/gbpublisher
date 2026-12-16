#!/usr/bin/env bash
#
# ============================================
# Script    : actualizar-esquema-2.14.0.sh
# Propósito : Actualización 2.14.0 de la base de gbpublisher. EL ISBN PROPIO
#             DEL PDF, OPCIONAL (decisión de Alberto del 16/12/2026, tras la
#             respuesta de Thoth: cada publicación es un producto ONIX y dos
#             con el mismo ISBN pueden marcarse como duplicadas):
#               libros_md.isbn_pdf → NUEVA, AL FINAL (SC-22). NULL = EL PDF
#                 COMPARTE EL ISBN DEL IMPRESO, COMO HASTA LA 2.13.0 (LA
#                 REGLA DE LA CÁMARA DEL LIBRO, 2.11.0)
#             ADITIVA: no cambia ningún dato ni ninguna otra columna.
# Uso       : sudo bash actualizar-esquema-2.14.0.sh
# Reglas    : BBDD_LEEME.md §5 y SC-22. IDEMPOTENTE (DECIDE POR
#             information_schema); respaldo verificado; verificación
#             posterior; sin efecto si ya está aplicado. Exige la 2.13.0.
# Orden     : JUNTO CON LA APLICACIÓN NUEVA, EN TODOS LOS PUESTOS. La
#             validación de arranque (m_ConexionBD.ValidarEsquemaBD) exige la
#             cantidad exacta de columnas: libros_md pasa de 84 a 85.
# Volver    : ALTER TABLE ... DROP COLUMN isbn_pdf; el script muestra el
#             comando. Los ISBN de PDF cargados después se pierden.
# ============================================

set -euo pipefail

# --- 0. CONFIGURACIÓN ---
DB="gbpublisher"
PARCHE="actualizacion-2.14.0"
PREVIO="actualizacion-2.13.0"
DESCRIPCION="libros_md.isbn_pdf: el ISBN propio del PDF, opcional (SC-126)"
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

# LA DEFINICIÓN: COMO isbn_impreso E isbn_epub (VARCHAR(17), SIN CHECK: EL
# DÍGITO DE CONTROL LO MIRAN LA FICHA Y LAS SALIDAS)
DEF_PDF="VARCHAR(17) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT 'ISBN propio del PDF; NULL = comparte isbn_impreso (2.14.0)'"
ANTES=84
DESPUES=85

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

columnas() {
  valor "SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME='$1';"
}

existe_columna() {
  valor "SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME='libros_md' AND COLUMN_NAME='$1';"
}

# --- 1. BIENVENIDA ---
echo
echo "${NEGRITA}Actualización del esquema de gbpublisher a 2.14.0${RESET}"
echo "---------------------------------------------------"
echo "Suma libros_md.isbn_pdf, el ISBN propio del PDF (opcional)."
echo "No cambia ningún dato: sin cargarlo, el PDF sigue con el ISBN del impreso."
echo "${AMBAR}Se aplica junto con la aplicación nueva, en todos los puestos.${RESET}"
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
  error "Falta la 2.13.0. Aplique primero actualizar-esquema-2.13.0.sh."
  exit 1
fi

# --- 3. ESTADO REAL: QUÉ FALTA ---
# DECIDE POR information_schema, NO POR esquema_version (SC-22)
CREADA=0
if [ "$(existe_columna isbn_pdf)" = "1" ]; then
  ok "libros_md.isbn_pdf ya existe."
else
  if [ "$(columnas libros_md)" != "$ANTES" ]; then
    error "libros_md tiene $(columnas libros_md) columnas y se esperaban ${ANTES}. No se modificó nada."
    exit 1
  fi
  info "Se va a sumar libros_md.isbn_pdf, al final."

  # --- 4. CONFIRMACIÓN ---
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

  # --- 5. RESPALDO PREVIO VERIFICADO ---
  mkdir -p "$DIR_RESPALDO"
  RESPALDO="${DIR_RESPALDO}/gbpublisher-antes-2.14.0-$(date '+%Y%m%d-%H%M%S').sql"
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

  # --- 6. LA COLUMNA, AL FINAL (SC-22) ---
  mysql_adm "$DB" -e "ALTER TABLE libros_md ADD COLUMN isbn_pdf ${DEF_PDF};"
  CREADA=1
  ok "Sumada libros_md.isbn_pdf."
fi

# --- 7. VERIFICACIÓN POSTERIOR ---
if [ "$(existe_columna isbn_pdf)" != "1" ] || [ "$(columnas libros_md)" != "$DESPUES" ]; then
  error "libros_md no quedó como se esperaba (${DESPUES} columnas con isbn_pdf). NO se registra la actualización."
  exit 1
fi
POSICION="$(valor "SELECT ORDINAL_POSITION FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME='libros_md' AND COLUMN_NAME='isbn_pdf';")"
if [ "$POSICION" != "$DESPUES" ]; then
  error "libros_md.isbn_pdf está en la posición ${POSICION} y debía ser la última (${DESPUES}). NO se registra la actualización."
  exit 1
fi
ok "Verificación correcta: libros_md con ${DESPUES} columnas, isbn_pdf al final."

# --- 8. REGISTRO ---
if [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.esquema_version WHERE parche='${PARCHE}';")" = "0" ]; then
  mysql_adm "$DB" -e "INSERT INTO esquema_version (parche, descripcion) VALUES ('${PARCHE}', '${DESCRIPCION}');"
  ok "Registrado en esquema_version como ${PARCHE}."
fi

# --- 9. CÓMO VOLVER ATRÁS ---
if [ "$CREADA" = "1" ]; then
  echo
  info "Para volver atrás (los ISBN de PDF cargados después se pierden; la aplicación anterior vuelve a abrir):"
  echo "  sudo mysql ${DB} -e \"ALTER TABLE libros_md DROP COLUMN isbn_pdf; DELETE FROM esquema_version WHERE parche='${PARCHE}';\""
fi

echo
ok "${NEGRITA}Actualización 2.14.0 lista.${RESET}"
