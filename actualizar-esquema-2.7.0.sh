#!/usr/bin/env bash
#
# ============================================
# Script    : actualizar-esquema-2.7.0.sh
# Propósito : Actualización 2.7.0 de la base de gbpublisher. AGREGA una sola
#             columna, al final de proyectos (SC-22):
#               dias_plazo SMALLINT UNSIGNED NOT NULL DEFAULT 120
#             Es el plazo de producción del proyecto, en días de 24 horas
#             contados desde proyectos.fecha_creacion. La aplicación muestra
#             en la ventana principal lo que falta (azul) o cuánto se pasó
#             (rojo), y la persona lo cambia en los metadatos del libro o del
#             número (decisión de Alberto del 08/12/2026, m_Plazo).
#             Los proyectos existentes reciben 120 por el DEFAULT. Como se
#             cuentan desde su alta, muchos arrancan vencidos: se acepta.
#             ADITIVA: no se borra nada.
# Uso       : sudo bash actualizar-esquema-2.7.0.sh
# Reglas    : BBDD_LEEME.md §5 y SC-22. IDEMPOTENTE; respaldo verificado;
#             verificación posterior; sin efecto si ya está aplicado. Exige
#             la 2.6.0.
# Orden     : JUNTO CON LA APLICACIÓN NUEVA, EN TODOS LOS PUESTOS. La
#             validación de arranque (m_ConexionBD.ValidarEsquemaBD) exige la
#             cantidad exacta de columnas: la aplicación nueva rechaza una base
#             sin la 2.7.0 (proyectos con 9 columnas) y la anterior rechaza
#             una base con la 2.7.0 (proyectos con 10).
# Volver    : ALTER TABLE proyectos DROP COLUMN dias_plazo; el script muestra
#             el comando. El respaldo queda por las dudas.
# ============================================

set -euo pipefail

# --- 0. CONFIGURACIÓN ---
DB="gbpublisher"
PARCHE="actualizacion-2.7.0"
PREVIO="actualizacion-2.6.0"
DESCRIPCION="proyectos.dias_plazo: plazo de producción en días desde el alta, 120 por defecto"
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
TABLA="proyectos"
COLUMNA="dias_plazo"
DIAS_DEFECTO=120
DEFINICION="SMALLINT UNSIGNED NOT NULL DEFAULT ${DIAS_DEFECTO} COMMENT 'Plazo de producción en días de 24 horas desde fecha_creacion; lo edita la persona en los metadatos del libro o del número'"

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
    WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME='${TABLA}' AND COLUMN_NAME='${COLUMNA}';"
}

columnas() {
  valor "SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME='${TABLA}';"
}

# --- 1. BIENVENIDA ---
echo
echo "${NEGRITA}Actualización del esquema de gbpublisher a 2.7.0${RESET}"
echo "--------------------------------------------------"
echo "Agrega a proyectos el plazo de producción en días (${DIAS_DEFECTO} para todos)."
echo "Se cuenta desde el alta de cada proyecto: los más viejos aparecerán vencidos."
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
  error "Falta la 2.6.0. Aplique primero actualizar-esquema-2.6.0.sh."
  exit 1
fi

if [ "$(existe_tabla "${TABLA}")" != "1" ]; then
  error "No existe la tabla ${TABLA}. No se modificó nada."
  exit 1
fi

# --- 3. ESTADO REAL ---
VOLVER="sudo mysql ${DB} -e \"ALTER TABLE ${TABLA} DROP COLUMN ${COLUMNA};\""
APLICADO_AHORA=0

if [ "$(existe_columna)" = "1" ]; then
  ok "${TABLA}.${COLUMNA} ya existe."
else
  info "${TABLA} tiene $(columnas) columnas; queda con una más, al final."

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
  RESPALDO="${DIR_RESPALDO}/gbpublisher-antes-2.7.0-$(date '+%Y%m%d-%H%M%S').sql"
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
  if ! grep -q "CREATE TABLE \`${TABLA}\`" "$RESPALDO"; then
    error "El respaldo no contiene la tabla ${TABLA}. No se modificó nada."
    exit 1
  fi
  ok "Respaldo verificado ($(du -h "$RESPALDO" | cut -f1))."

  FILAS_ANTES="$(valor "SELECT COUNT(*) FROM \`${DB}\`.${TABLA};")"
  COLUMNAS_ANTES="$(columnas)"

  # --- 6. LA COLUMNA ---
  # SIN AFTER: VA AL FINAL (SC-22)
  mysql_adm "$DB" -e "ALTER TABLE ${TABLA} ADD COLUMN ${COLUMNA} ${DEFINICION};"
  APLICADO_AHORA=1

  # --- 7. VERIFICACIÓN POSTERIOR ---
  ULTIMA="$(valor "SELECT COLUMN_NAME FROM information_schema.COLUMNS
    WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME='${TABLA}' ORDER BY ORDINAL_POSITION DESC LIMIT 1;")"
  FILAS_DESPUES="$(valor "SELECT COUNT(*) FROM \`${DB}\`.${TABLA};")"
  CON_OTRO="$(valor "SELECT COUNT(*) FROM \`${DB}\`.${TABLA} WHERE ${COLUMNA} <> ${DIAS_DEFECTO};")"
  if [ "$ULTIMA" != "$COLUMNA" ] || [ "$(columnas)" != "$((COLUMNAS_ANTES + 1))" ]; then
    error "La columna no quedó al final o la cuenta de columnas no da. NO se registra la actualización."
    exit 1
  fi
  if [ "$FILAS_ANTES" != "$FILAS_DESPUES" ] || [ "$CON_OTRO" != "0" ]; then
    error "${TABLA}: ${FILAS_ANTES} filas antes, ${FILAS_DESPUES} después, ${CON_OTRO} con otro plazo. NO se registra la actualización."
    exit 1
  fi
  ok "Verificación correcta: ${TABLA} con $(columnas) columnas, ${FILAS_DESPUES} proyectos, todos con ${DIAS_DEFECTO} días."
fi

# --- 8. REGISTRO ---
if [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.esquema_version WHERE parche='${PARCHE}';")" = "0" ]; then
  mysql_adm "$DB" -e "INSERT INTO esquema_version (parche, descripcion) VALUES ('${PARCHE}', '${DESCRIPCION}');"
  ok "Registrado en esquema_version como ${PARCHE}."
fi

# --- 9. CÓMO VOLVER ATRÁS ---
if [ "$APLICADO_AHORA" = "1" ]; then
  echo
  info "Para volver atrás:"
  echo "  ${VOLVER}"
fi

echo
ok "${NEGRITA}Actualización 2.7.0 lista.${RESET}"
