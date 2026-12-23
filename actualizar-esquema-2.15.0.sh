#!/usr/bin/env bash
#
# ============================================
# Script    : actualizar-esquema-2.15.0.sh
# Propósito : Actualización 2.15.0 de la base de gbpublisher. CREA
#             proyecto_equipo: qué hizo cada usuario con cada proyecto en
#             cada computadora suya. Una fila por proyecto, usuario y equipo:
#               ultimo_acceso       cuándo lo abrió ahí por última vez. De acá
#                                   salen los 10 últimos de FAbrirProyecto,
#                                   iguales en todos los equipos
#               commit_empujado     el último commit que ese equipo dejó en el
#                                   repositorio remoto
#               sin_empujar         1 si al cerrar quedó trabajo sin empujar
#               sin_empujar_desde   desde cuándo
#             NO guarda la carpeta: la identidad de un proyecto es el nombre
#             de su .md, y ninguna tabla guarda rutas (SC-82).
#             ADITIVA: no toca ninguna tabla existente.
# Uso       : sudo bash actualizar-esquema-2.15.0.sh
# Reglas    : BBDD_LEEME.md §5 y SC-22. IDEMPOTENTE; respaldo verificado;
#             verificación posterior; sin efecto si ya está aplicado. Exige
#             la 2.14.0.
# Orden     : ANTES DE LA APLICACIÓN NUEVA, EN TODOS LOS PUESTOS. La
#             validación de arranque (m_ConexionBD.ValidarEsquemaBD) ignora
#             una tabla que sobra, así que la aplicación anterior sigue
#             abriendo; la nueva rechaza una base sin esta tabla.
# Volver    : DROP de la tabla; el script muestra el comando. Se pierden las
#             fechas de último acceso y los avisos de trabajo sin empujar;
#             los proyectos no se tocan.
# ============================================

set -euo pipefail

# --- 0. CONFIGURACIÓN ---
DB="gbpublisher"
PARCHE="actualizacion-2.15.0"
PREVIO="actualizacion-2.14.0"
DESCRIPCION="Un usuario en varios equipos: proyecto_equipo"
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

TABLAS=(proyecto_equipo)
# COLUMNAS ESPERADAS: LAS MISMAS QUE hEsquema EN m_ConexionBD
declare -A COLUMNAS_ESPERADAS=([proyecto_equipo]=7)

declare -A DDL
# equipo ES EL NOMBRE QUE EL USUARIO REGISTRA EN CADA COMPUTADORA
# (gbpublisher.conf), NO EL DE LA RED: DOS DISCOS DE LA MISMA PC PUEDEN TENER EL
# MISMO NOMBRE DE RED
DDL[proyecto_equipo]="CREATE TABLE proyecto_equipo (
  id_proyecto INT NOT NULL,
  id_usuario INT NOT NULL,
  equipo VARCHAR(64) NOT NULL COMMENT 'Nombre registrado en gbpublisher.conf de esa computadora',
  ultimo_acceso DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  commit_empujado CHAR(40) DEFAULT NULL COMMENT 'Último commit que este equipo dejó en el remoto',
  sin_empujar TINYINT(1) NOT NULL DEFAULT 0 COMMENT '1 = al cerrar quedó trabajo sin empujar',
  sin_empujar_desde DATETIME DEFAULT NULL,
  PRIMARY KEY (id_proyecto, id_usuario, equipo),
  KEY ix_proyecto_equipo_recientes (id_usuario, ultimo_acceso),
  CONSTRAINT fk_proyecto_equipo_proyecto FOREIGN KEY (id_proyecto) REFERENCES proyectos (id) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT fk_proyecto_equipo_usuario FOREIGN KEY (id_usuario) REFERENCES usuarios (id) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT chk_proyecto_equipo_nombre CHECK (equipo <> ''),
  CONSTRAINT chk_proyecto_equipo_pendiente CHECK ((sin_empujar = 1) = (sin_empujar_desde IS NOT NULL))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='Cada proyecto en cada equipo de cada usuario'"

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
echo "${NEGRITA}Actualización del esquema de gbpublisher a 2.15.0${RESET}"
echo "---------------------------------------------------"
echo "Crea proyecto_equipo: último acceso y trabajo sin empujar, por equipo."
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
  error "Falta la 2.14.0. Aplique primero actualizar-esquema-2.14.0.sh."
  exit 1
fi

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
  RESPALDO="${DIR_RESPALDO}/gbpublisher-antes-2.15.0-$(date '+%Y%m%d-%H%M%S').sql"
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
done
# LAS DOS CLAVES FORÁNEAS Y LOS DOS CHECK: SIN ELLOS QUEDARÍAN FILAS DE
# PROYECTOS BORRADOS O UN AVISO SIN FECHA
REGLAS="$(valor "SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
  WHERE CONSTRAINT_SCHEMA='${DB}' AND TABLE_NAME='proyecto_equipo'
    AND CONSTRAINT_TYPE IN ('FOREIGN KEY','CHECK');")"
if [ "$REGLAS" != "4" ]; then
  error "Se esperaban dos claves foráneas y dos CHECK en proyecto_equipo y hay ${REGLAS}. NO se registra la actualización."
  exit 1
fi
ok "Verificación correcta: proyecto_equipo con sus 7 columnas, las dos claves foráneas y los dos CHECK."

# --- 8. REGISTRO ---
if [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.esquema_version WHERE parche='${PARCHE}';")" = "0" ]; then
  mysql_adm "$DB" -e "INSERT INTO esquema_version (parche, descripcion) VALUES ('${PARCHE}', '${DESCRIPCION}');"
  ok "Registrado en esquema_version como ${PARCHE}."
fi

# --- 9. CÓMO VOLVER ATRÁS ---
if [ "${#CREADAS[@]}" -gt 0 ]; then
  echo
  info "Para volver atrás (se pierden las fechas de último acceso y los avisos; los proyectos no se tocan):"
  echo "  sudo mysql ${DB} -e \"DROP TABLE proyecto_equipo; DELETE FROM esquema_version WHERE parche='${PARCHE}';\""
fi

echo
ok "${NEGRITA}Actualización 2.15.0 lista.${RESET}"
