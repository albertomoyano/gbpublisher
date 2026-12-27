#!/usr/bin/env bash
#
# ============================================
# Script    : actualizar-esquema-2.18.0.sh
# Propósito : Actualización 2.18.0 de la base de gbpublisher: la marca
#             «admite modelo externo» de cada proyecto (SC-129, decidido por
#             Alberto el 27/12/2026). Dice si el TEXTO DEL LIBRO de ese
#             proyecto puede salir a un modelo pago (Claude, OpenAI, Google).
#             No frena «Dar forma a una referencia»: una referencia es un dato
#             público. CREA proyecto_ia, una fila por proyecto que la tiene:
#             SIN FILA = NO ADMITE. Todos los proyectos arrancan en «no»; la
#             marca la pone el administrador en FSysAdmin, pestaña Proyectos.
#             VA EN UNA TABLA APARTE Y NO EN UNA COLUMNA DE proyectos: la
#             aplicación cuenta las columnas de las tablas que conoce
#             (m_ConexionBD.ValidarEsquemaBD), así que una columna más en
#             proyectos dejaría afuera a los puestos con la versión anterior;
#             una tabla nueva, la anterior ni la mira.
#             ADITIVA: no toca ninguna tabla existente.
# Uso       : sudo bash actualizar-esquema-2.18.0.sh
# Reglas    : BBDD_LEEME.md §5 y SC-22. IDEMPOTENTE; respaldo verificado;
#             verificación posterior; sin efecto si ya está aplicado. Exige
#             la 2.17.0.
# Orden     : ANTES DE LA APLICACIÓN NUEVA, EN TODOS LOS PUESTOS. La
#             aplicación anterior ignora una tabla que sobra; la nueva rechaza
#             una base sin proyecto_ia.
# Volver    : DROP de la tabla; el script muestra el comando. Se pierden las
#             marcas puestas.
# ============================================

set -euo pipefail

# --- 0. CONFIGURACIÓN ---
DB="gbpublisher"
PARCHE="actualizacion-2.18.0"
PREVIO="actualizacion-2.17.0"
DESCRIPCION="IA: marca admite modelo externo por proyecto"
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


TABLAS=(proyecto_ia)
# COLUMNAS ESPERADAS: LAS MISMAS QUE hEsquema EN m_ConexionBD
declare -A COLUMNAS_ESPERADAS=([proyecto_ia]=4)
# CHECK QUE TIENE QUE TENER AL TERMINAR
declare -A REGLAS_ESPERADAS=([proyecto_ia]=1)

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


# --- 1. BIENVENIDA ---
echo
echo "${NEGRITA}Actualización del esquema de gbpublisher a 2.18.0${RESET}"
echo "---------------------------------------------------"
echo "Crea proyecto_ia: la marca «admite modelo externo» de cada proyecto."
echo "Todos los proyectos arrancan en «no»; las referencias no dependen de la marca."
echo "No toca ninguna tabla existente."
echo "${AMBAR}Se aplica antes de instalar la aplicación nueva, en todos los puestos.${RESET}"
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
  error "Falta la 2.17.0. Aplique primero actualizar-esquema-2.17.0.sh."
  exit 1
fi

# LA CLAVE FORÁNEA TIENE QUE SER DEL MISMO TIPO QUE proyectos.id: SE LEE DE
# information_schema EN LUGAR DE SUPONERLO (COMO EN LA 2.16.0)
TIPO_ID_PROYECTO="$(valor "SELECT COLUMN_TYPE FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME='proyectos' AND COLUMN_NAME='id';")"
if [ -z "$TIPO_ID_PROYECTO" ]; then
  error "No se encontró la columna proyectos.id. No se modificó nada."
  exit 1
fi

declare -A DDL
# SIN FILA = NO ADMITE: NO HACE FALTA CARGAR UNA FILA POR CADA PROYECTO QUE
# EXISTE, Y UN PROYECTO NUEVO NACE EN «no» SIN QUE NADIE LO PIENSE (SC-129:
# APAGADO POR DEFECTO). AL BORRAR EL PROYECTO, SU MARCA SE VA CON ÉL
DDL[proyecto_ia]="CREATE TABLE proyecto_ia (
  id_proyecto ${TIPO_ID_PROYECTO} NOT NULL,
  admite_externo TINYINT(1) NOT NULL DEFAULT 0 COMMENT '1 = el texto del libro puede ir a un modelo pago',
  modificado_por VARCHAR(64) DEFAULT NULL,
  modificado_el DATETIME DEFAULT NULL,
  PRIMARY KEY (id_proyecto),
  CONSTRAINT fk_proyecto_ia_proyecto FOREIGN KEY (id_proyecto) REFERENCES proyectos (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='Marca admite modelo externo por proyecto (SC-129)'"

# --- 3. ESTADO REAL: QUÉ FALTA ---
# DECIDE POR information_schema, NO POR esquema_version (SC-22): UNA CORRIDA
# CORTADA SE RETOMA CREANDO SOLO LO QUE FALTA
PENDIENTES=()
for t in "${TABLAS[@]}"; do
  if [ "$(existe_tabla "$t")" = "1" ]; then
    if [ "$(columnas "$t")" != "${COLUMNAS_ESPERADAS[$t]}" ]; then
      error "La tabla ${t} existe con $(columnas "$t") columnas (se esperaban ${COLUMNAS_ESPERADAS[$t]}). No se modificó nada."
      exit 1
    fi
    ok "${t} ya existe."
  else
    PENDIENTES+=("$t")
  fi
done

CREADAS=()
if [ "${#PENDIENTES[@]}" -gt 0 ]; then
  info "Se van a crear: ${PENDIENTES[*]}"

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
  RESPALDO="${DIR_RESPALDO}/gbpublisher-antes-2.18.0-$(date '+%Y%m%d-%H%M%S').sql"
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

  # --- 6. CREAR LAS TABLAS QUE FALTAN, EN ORDEN ---
  for t in "${PENDIENTES[@]}"; do
    mysql_adm "$DB" -e "${DDL[$t]};"
    CREADAS+=("$t")
    ok "Creada ${t}."
  done
fi

# --- 7. VERIFICACIÓN POSTERIOR ---
for t in "${TABLAS[@]}"; do
  if [ "$(existe_tabla "$t")" != "1" ] || [ "$(columnas "$t")" != "${COLUMNAS_ESPERADAS[$t]}" ]; then
    error "La tabla ${t} no quedó como se esperaba. NO se registra la actualización."
    exit 1
  fi
  REGLAS="$(valor "SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
    WHERE CONSTRAINT_SCHEMA='${DB}' AND TABLE_NAME='${t}'
      AND CONSTRAINT_TYPE IN ('FOREIGN KEY','CHECK');")"
  if [ "$REGLAS" != "${REGLAS_ESPERADAS[$t]}" ]; then
    error "Se esperaban ${REGLAS_ESPERADAS[$t]} claves foráneas y CHECK en ${t} y hay ${REGLAS}. NO se registra la actualización."
    exit 1
  fi
done
ok "Verificación correcta: proyecto_ia con sus 4 columnas y su clave foránea."

# --- 8. REGISTRO ---
if [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.esquema_version WHERE parche='${PARCHE}';")" = "0" ]; then
  mysql_adm "$DB" -e "INSERT INTO esquema_version (parche, descripcion) VALUES ('${PARCHE}', '${DESCRIPCION}');"
  ok "Registrado en esquema_version como ${PARCHE}."
fi

# --- 9. CÓMO VOLVER ATRÁS ---
if [ "${#CREADAS[@]}" -gt 0 ]; then
  echo
  info "Para volver atrás (se pierden las marcas puestas):"
  echo "  sudo mysql ${DB} -e \"DROP TABLE proyecto_ia; DELETE FROM esquema_version WHERE parche='${PARCHE}';\""
fi

echo
ok "${NEGRITA}Actualización 2.18.0 lista.${RESET}"
