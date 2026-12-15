#!/usr/bin/env bash
#
# ============================================
# Script    : actualizar-esquema-2.13.0.sh
# Propósito : Actualización 2.13.0 de la base de gbpublisher. CREA
#             thoth_registro, lo que gbpublisher envió a Thoth por la API
#             (SC-124): por instancia (prueba o produccion), el ID que Thoth
#             le dio a cada cosa que se creó o se eligió desde acá:
#               sello          el sello de Thoth de una editorial
#                              (clave editorial:<id_editorial>)
#               coleccion      una colección creada o encontrada
#               contribuyente  una persona sin ORCID creada desde acá
#                              (clave nombre:<nombre completo>)
#               institucion    una institución creada desde acá
#               obra           el libro (libro:<id_libro>) y cada pieza
#                              (libro:<id_libro>/cap-<id_capitulo>)
#               envio          el envío del libro terminó completo
#             Los IDs de Thoth son distintos en cada instancia: por eso la
#             instancia es parte de la clave. Sin claves foráneas: lo que
#             está en Thoth sigue estando aunque se borre el libro de acá.
#             ADITIVA: no toca ninguna tabla existente.
# Uso       : sudo bash actualizar-esquema-2.13.0.sh
# Reglas    : BBDD_LEEME.md §5 y SC-22. IDEMPOTENTE; respaldo verificado;
#             verificación posterior; sin efecto si ya está aplicado. Exige
#             la 2.12.0.
# Orden     : ANTES DE LA APLICACIÓN NUEVA, EN TODOS LOS PUESTOS. La
#             validación de arranque (m_ConexionBD.ValidarEsquemaBD) ignora
#             una tabla que sobra, así que la aplicación anterior sigue
#             abriendo; la nueva rechaza una base sin esta tabla.
# Volver    : DROP de la tabla; el script muestra el comando. OJO: lo que
#             ya se envió a Thoth sigue allá, y sin el registro un envío
#             nuevo no lo reconoce.
# ============================================

set -euo pipefail

# --- 0. CONFIGURACIÓN ---
DB="gbpublisher"
PARCHE="actualizacion-2.13.0"
PREVIO="actualizacion-2.12.0"
DESCRIPCION="Salida Thoth por la API (SC-124): thoth_registro"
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

TABLAS=(thoth_registro)
# COLUMNAS ESPERADAS: LAS MISMAS QUE hEsquema EN m_ConexionBD
declare -A COLUMNAS_ESPERADAS=([thoth_registro]=6)

declare -A DDL
# clave HASTA 300 CARACTERES: EL NOMBRE DE UNA PERSONA O INSTITUCIÓN VA
# ENTERO. EL ÍNDICE ÚNICO (2 + 1 + 1200 BYTES EN utf8mb4) ENTRA EN EL LÍMITE
# DE 3072 DE InnoDB
DDL[thoth_registro]="CREATE TABLE thoth_registro (
  id_registro INT NOT NULL AUTO_INCREMENT,
  instancia ENUM('prueba','produccion') NOT NULL COMMENT 'Instancia de Thoth: los IDs no valen en la otra',
  tipo ENUM('sello','coleccion','contribuyente','institucion','obra','envio') NOT NULL,
  clave VARCHAR(300) NOT NULL COMMENT 'Qué es, del lado de gbpublisher (ver actualizar-esquema-2.13.0.sh)',
  thoth_id CHAR(36) NOT NULL COMMENT 'El UUID que devolvió Thoth',
  fecha DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id_registro),
  UNIQUE KEY uq_thoth_registro (instancia, tipo, clave),
  CONSTRAINT chk_thoth_registro_clave CHECK (clave <> ''),
  CONSTRAINT chk_thoth_registro_uuid CHECK (REGEXP_LIKE(thoth_id, '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', 'c'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='Lo enviado a Thoth por la API, por instancia (SC-124)'"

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
echo "${NEGRITA}Actualización del esquema de gbpublisher a 2.13.0${RESET}"
echo "---------------------------------------------------"
echo "Crea thoth_registro, el registro de lo enviado a Thoth por la API."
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
  error "Falta la 2.12.0. Aplique primero actualizar-esquema-2.12.0.sh."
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
  RESPALDO="${DIR_RESPALDO}/gbpublisher-antes-2.13.0-$(date '+%Y%m%d-%H%M%S').sql"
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
# EL ÚNICO Y LOS DOS CHECK: SIN ELLOS UN ENVÍO PODRÍA ANOTAR DOS VECES LA
# MISMA OBRA O UN ID QUE NO ES DE THOTH
UNICO="$(valor "SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
  WHERE CONSTRAINT_SCHEMA='${DB}' AND TABLE_NAME='thoth_registro'
    AND ((CONSTRAINT_TYPE='UNIQUE' AND CONSTRAINT_NAME='uq_thoth_registro')
      OR (CONSTRAINT_TYPE='CHECK' AND CONSTRAINT_NAME IN ('chk_thoth_registro_clave','chk_thoth_registro_uuid')));")"
if [ "$UNICO" != "3" ]; then
  error "Se esperaban el índice único y los dos CHECK de thoth_registro y hay ${UNICO}. NO se registra la actualización."
  exit 1
fi
ok "Verificación correcta: thoth_registro con sus 6 columnas, el índice único y los dos CHECK."

# --- 8. REGISTRO ---
if [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.esquema_version WHERE parche='${PARCHE}';")" = "0" ]; then
  mysql_adm "$DB" -e "INSERT INTO esquema_version (parche, descripcion) VALUES ('${PARCHE}', '${DESCRIPCION}');"
  ok "Registrado en esquema_version como ${PARCHE}."
fi

# --- 9. CÓMO VOLVER ATRÁS ---
if [ "${#CREADAS[@]}" -gt 0 ]; then
  echo
  info "Para volver atrás (lo enviado a Thoth sigue allá: sin el registro, un envío nuevo no lo reconoce):"
  echo "  sudo mysql ${DB} -e \"DROP TABLE thoth_registro; DELETE FROM esquema_version WHERE parche='${PARCHE}';\""
fi

echo
ok "${NEGRITA}Actualización 2.13.0 lista.${RESET}"
