#!/usr/bin/env bash
#
# ============================================
# Script    : actualizar-esquema-2.17.0.sh
# Propósito : Actualización 2.17.0 de la base de gbpublisher: el saldo de la
#             IA paga POR PROVEEDOR (SC-129, decidido por Alberto el
#             27/12/2026). El dinero se carga en la cuenta del proveedor y lo
#             comparten todos sus modelos; cada proveedor se contrata a su
#             manera. CREA llm_saldo, una fila por proveedor:
#               prepago   monto cargado, desde cuándo y, si tiene, hasta
#                         cuándo vale (por ejemplo 10 USD por 12 meses). Lo
#                         gastado se cuenta desde la carga. «Ajustar saldo»
#                         copia el saldo real del panel del proveedor como
#                         una carga nueva desde ese momento
#               mensual   un tope que se renueva cada mes calendario
#             REEMPLAZA a llm_presupuesto (2.16.0, un tope mensual único para
#             toda la editorial), que la aplicación nueva ya no usa. Esa tabla
#             NO se borra acá: se borra en una actualización posterior,
#             después de instalar la aplicación nueva en todos los puestos
#             (SC-22, punto 5), porque la anterior no abre sin ella.
#             ADITIVA: no toca ninguna tabla existente.
# Uso       : sudo bash actualizar-esquema-2.17.0.sh
# Reglas    : BBDD_LEEME.md §5 y SC-22. IDEMPOTENTE; respaldo verificado;
#             verificación posterior; sin efecto si ya está aplicado. Exige
#             la 2.16.0.
# Orden     : ANTES DE LA APLICACIÓN NUEVA, EN TODOS LOS PUESTOS. La
#             aplicación anterior ignora una tabla que sobra; la nueva rechaza
#             una base sin llm_saldo.
# Volver    : DROP de la tabla; el script muestra el comando. Se pierden los
#             saldos cargados; el gasto registrado no se toca.
# ============================================

set -euo pipefail

# --- 0. CONFIGURACIÓN ---
DB="gbpublisher"
PARCHE="actualizacion-2.17.0"
PREVIO="actualizacion-2.16.0"
DESCRIPCION="IA: saldo por proveedor, prepago o mensual"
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


TABLAS=(llm_saldo)
# COLUMNAS ESPERADAS: LAS MISMAS QUE hEsquema EN m_ConexionBD
declare -A COLUMNAS_ESPERADAS=([llm_saldo]=8)
# CHECK QUE TIENE QUE TENER AL TERMINAR
declare -A REGLAS_ESPERADAS=([llm_saldo]=4)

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
echo "${NEGRITA}Actualización del esquema de gbpublisher a 2.17.0${RESET}"
echo "---------------------------------------------------"
echo "Crea llm_saldo: el saldo de la IA paga por proveedor, prepago o mensual."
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
  error "Falta la 2.16.0. Aplique primero actualizar-esquema-2.16.0.sh."
  exit 1
fi

declare -A DDL
# proveedor ES EL NOMBRE DEL .conf DEL PAQUETE, EL MISMO QUE llm_modelos Y
# llm_consumo: EL GASTO DE UN SALDO ES LA SUMA DE llm_consumo DE ESE PROVEEDOR
# DESDE desde (PREPAGO) O DESDE EL PRIMER DÍA DEL MES (MENSUAL). desde ES
# DATETIME PORQUE «Ajustar saldo» ARRANCA UNA CARGA NUEVA EN ESE MOMENTO
DDL[llm_saldo]="CREATE TABLE llm_saldo (
  proveedor VARCHAR(32) NOT NULL COMMENT 'Nombre del .conf del paquete, sin extensión',
  tipo ENUM('prepago','mensual') NOT NULL,
  monto_usd DECIMAL(10,2) NOT NULL COMMENT 'Prepago: lo cargado. Mensual: el tope del mes',
  desde DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT 'Prepago: desde cuándo se cuenta el gasto',
  vence DATE DEFAULT NULL COMMENT 'Prepago: último día en que vale; NULL = no vence',
  aviso_porcentaje TINYINT UNSIGNED NOT NULL DEFAULT 80,
  modificado_por VARCHAR(64) DEFAULT NULL,
  modificado_el DATETIME DEFAULT NULL,
  PRIMARY KEY (proveedor),
  CONSTRAINT chk_llm_saldo_proveedor CHECK (proveedor <> ''),
  CONSTRAINT chk_llm_saldo_monto CHECK (monto_usd >= 0),
  CONSTRAINT chk_llm_saldo_aviso CHECK (aviso_porcentaje BETWEEN 1 AND 99),
  CONSTRAINT chk_llm_saldo_vence CHECK (tipo = 'prepago' OR vence IS NULL)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='Saldo de la IA paga por proveedor (SC-129)'"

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
  RESPALDO="${DIR_RESPALDO}/gbpublisher-antes-2.17.0-$(date '+%Y%m%d-%H%M%S').sql"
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
ok "Verificación correcta: llm_saldo con sus 8 columnas y sus 4 CHECK."

# --- 8. REGISTRO ---
if [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.esquema_version WHERE parche='${PARCHE}';")" = "0" ]; then
  mysql_adm "$DB" -e "INSERT INTO esquema_version (parche, descripcion) VALUES ('${PARCHE}', '${DESCRIPCION}');"
  ok "Registrado en esquema_version como ${PARCHE}."
fi

# --- 9. CÓMO VOLVER ATRÁS ---
if [ "${#CREADAS[@]}" -gt 0 ]; then
  echo
  info "Para volver atrás (se pierden los saldos cargados; el gasto registrado no se toca):"
  echo "  sudo mysql ${DB} -e \"DROP TABLE llm_saldo; DELETE FROM esquema_version WHERE parche='${PARCHE}';\""
fi

echo
ok "${NEGRITA}Actualización 2.17.0 lista.${RESET}"
