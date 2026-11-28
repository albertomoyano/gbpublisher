#!/usr/bin/env bash
#
# ============================================
# Script    : actualizar-esquema-2.6.0.sh
# Propósito : Actualización 2.6.0 de la base de gbpublisher. BORRA las tablas
#             consultas y consultas_eliminadas, las del gestor de consultas
#             SQL (FEstadisticas). Lo reemplaza «Informes de la base de
#             datos» (FInformesBase): un catálogo cerrado de informes que
#             viaja como archivos en el paquete (/usr/share/gbpublisher/
#             informes) y que el usuario no edita. Un informe nuevo se pide
#             por issue (decisión de Alberto del 28/11/2026). La aplicación
#             nueva ya no lee las tablas ni las exige.
#             Antes de borrarlas, deja un volcado SOLO de esas dos tablas
#             junto al respaldo completo: si alguien había guardado una
#             consulta propia, su texto queda a mano para pedirla como
#             informe, y con ese archivo las tablas se reponen solas, sin
#             restaurar toda la base.
# Uso       : sudo bash actualizar-esquema-2.6.0.sh
# Reglas    : BBDD_LEEME.md §5 y SC-22. IDEMPOTENTE; respaldo verificado;
#             verificación posterior; sin efecto si ya está aplicado. Exige
#             la 2.5.0.
# Frenos    : una VIEW, una rutina o un disparador que nombre alguna de las
#             dos tablas (se romperían); una clave foránea de otra tabla que
#             apunte a ellas.
# Informa   : las consultas guardadas por usuarios (consulta_sistema = 0),
#             que quedan en el volcado.
# Orden     : se aplica DESPUÉS de instalar la aplicación nueva, en todos los
#             puestos (SC-22, punto 5). La validación de arranque ignora una
#             tabla que sobra pero rechaza una esperada que falta: la versión
#             anterior de la aplicación no abre sin estas tablas.
# Volver    : sudo mysql gbpublisher < <volcado de las tablas>; el script
#             muestra el comando con el nombre del archivo.
# ============================================

set -euo pipefail

# --- 0. CONFIGURACIÓN ---
DB="gbpublisher"
PARCHE="actualizacion-2.6.0"
PREVIO="actualizacion-2.5.0"
DESCRIPCION="Borra consultas y consultas_eliminadas: los informes viajan en el paquete"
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
# LAS DOS TABLAS QUE SE BORRAN. consultas_eliminadas NO TIENE CLAVE FORÁNEA
# HACIA consultas (GUARDA UNA COPIA, NO UNA REFERENCIA): EL ORDEN DA IGUAL
TABLAS=(consultas consultas_eliminadas)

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

cantidad_tablas() {
  valor "SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA='${DB}' AND TABLE_TYPE='BASE TABLE';"
}

# UNA LISTA VACÍA DE GROUP_CONCAT LLEGA COMO NULL
lista() {
  local v
  v="$(valor "$1")"
  [ "$v" = "NULL" ] && v=""
  printf '%s' "$v"
}

# --- 1. BIENVENIDA ---
echo
echo "${NEGRITA}Actualización del esquema de gbpublisher a 2.6.0${RESET}"
echo "--------------------------------------------------"
echo "Borra las tablas del gestor de consultas SQL (consultas y"
echo "consultas_eliminadas): los informes de la base vienen ahora con la"
echo "aplicación y se abren desde Herramientas → Informes de la base de datos."
echo
warn "Aplíquela DESPUÉS de instalar la versión nueva de gbpublisher en todos"
warn "los puestos: la versión anterior no abre sin estas tablas."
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
  error "Falta la 2.5.0. Aplique primero actualizar-esquema-2.5.0.sh."
  exit 1
fi

# --- 3. ESTADO REAL: QUÉ TABLAS QUEDAN POR BORRAR ---
# UNA CORRIDA CORTADA ENTRE LOS DOS DROP SE COMPLETA EN LA SIGUIENTE
PENDIENTES=()
for t in "${TABLAS[@]}"; do
  if [ "$(existe_tabla "$t")" = "1" ]; then
    PENDIENTES+=("$t")
  fi
done

if [ "${#PENDIENTES[@]}" -eq 0 ]; then
  ok "Las tablas ${TABLAS[*]} ya no están."
else
  for t in "${PENDIENTES[@]}"; do
    info "La tabla ${t} tiene $(valor "SELECT COUNT(*) FROM \`${DB}\`.\`${t}\`;") filas. Se borra entera."
  done

  # --- 4. FRENOS ---
  # LO QUE NOMBRA UNA TABLA QUEDARÍA ROTO: UNA VIEW (ERROR 1356 AL LEERLA), UNA
  # RUTINA O UN DISPARADOR DE OTRA TABLA (FALLAN AL EJECUTARSE). LOS DE LAS
  # DOS TABLAS QUE SE BORRAN SE VAN CON ELLAS
  FRENO=0
  for t in "${PENDIENTES[@]}"; do
    VISTAS="$(lista "SELECT GROUP_CONCAT(TABLE_NAME) FROM information_schema.VIEWS
      WHERE TABLE_SCHEMA='${DB}' AND VIEW_DEFINITION LIKE '%\`${t}\`%';")"
    if [ -n "$VISTAS" ]; then
      error "La tabla ${t} la usa la vista: ${VISTAS}"
      FRENO=1
    fi
    # REGEXP CON LÍMITES DE PALABRA: consultas NO DEBE COINCIDIR CON
    # consultas_eliminadas NI CON UN TEXTO QUE SOLO LA CONTENGA
    RUTINAS="$(lista "SELECT GROUP_CONCAT(ROUTINE_NAME) FROM information_schema.ROUTINES
      WHERE ROUTINE_SCHEMA='${DB}' AND ROUTINE_DEFINITION REGEXP '\\\\b${t}\\\\b';")"
    if [ -n "$RUTINAS" ]; then
      error "La tabla ${t} la usa la rutina: ${RUTINAS}"
      FRENO=1
    fi
    DISPARADORES="$(lista "SELECT GROUP_CONCAT(TRIGGER_NAME) FROM information_schema.TRIGGERS
      WHERE TRIGGER_SCHEMA='${DB}' AND EVENT_OBJECT_TABLE NOT IN ('consultas', 'consultas_eliminadas')
        AND ACTION_STATEMENT REGEXP '\\\\b${t}\\\\b';")"
    if [ -n "$DISPARADORES" ]; then
      error "La tabla ${t} la usa el disparador: ${DISPARADORES}"
      FRENO=1
    fi
    # UNA CLAVE FORÁNEA DE OTRA TABLA HACIA ESTA HACE FALLAR EL DROP (ERROR 3730)
    CLAVES="$(lista "SELECT GROUP_CONCAT(CONCAT(TABLE_NAME, '.', CONSTRAINT_NAME))
      FROM information_schema.KEY_COLUMN_USAGE
      WHERE TABLE_SCHEMA='${DB}' AND REFERENCED_TABLE_NAME='${t}'
        AND TABLE_NAME NOT IN ('consultas', 'consultas_eliminadas');")"
    if [ -n "$CLAVES" ]; then
      error "Apuntan a la tabla ${t} las claves foráneas: ${CLAVES}"
      FRENO=1
    fi
  done
  if [ "$FRENO" = "1" ]; then
    error "No se modificó nada."
    exit 1
  fi
  ok "Ninguna vista, rutina, disparador ni clave foránea usa las tablas."

  # --- 5. INFORME: LAS CONSULTAS PROPIAS DE LOS USUARIOS ---
  # NO SE PIERDEN: QUEDAN EN EL VOLCADO. SE LISTAN PARA PEDIRLAS COMO INFORME
  if [ "$(existe_tabla consultas)" = "1" ]; then
    N_PROPIAS="$(valor "SELECT COUNT(*) FROM \`${DB}\`.consultas WHERE consulta_sistema = 0 OR consulta_sistema IS NULL;")"
    if [ "$N_PROPIAS" != "0" ]; then
      warn "${N_PROPIAS} consulta(s) guardada(s) por usuarios. Quedan en el volcado de las tablas;"
      warn "si alguna hace falta, pídala como informe en un issue:"
      mysql_adm -t "$DB" -e "SELECT id, nombre, usuario_creador FROM consultas WHERE consulta_sistema = 0 OR consulta_sistema IS NULL ORDER BY nombre;"
    else
      ok "No hay consultas guardadas por usuarios: solo las del sistema, que se reemplazan."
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
  SELLO="$(date '+%Y%m%d-%H%M%S')"
  RESPALDO="${DIR_RESPALDO}/gbpublisher-antes-2.6.0-${SELLO}.sql"
  VOLCADO_TABLAS="${DIR_RESPALDO}/gbpublisher-consultas-2.6.0-${SELLO}.sql"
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
  for t in "${PENDIENTES[@]}"; do
    if ! grep -q "CREATE TABLE \`${t}\`" "$RESPALDO"; then
      error "El respaldo no contiene la tabla ${t}. No se modificó nada."
      exit 1
    fi
  done
  ok "Respaldo verificado ($(du -h "$RESPALDO" | cut -f1))."

  # --- 8. VOLCADO DE LAS TABLAS SOLAS ---
  # CON ÉL LAS TABLAS SE REPONEN SIN RESTAURAR TODA LA BASE, Y LAS CONSULTAS
  # PROPIAS QUEDAN A MANO PARA PEDIRLAS COMO INFORME
  info "Volcado de las tablas en ${VOLCADO_TABLAS}"
  $SUDO mysqldump --single-transaction --default-character-set=utf8mb4 \
    "$DB" "${PENDIENTES[@]}" > "$VOLCADO_TABLAS"

  if [ ! -s "$VOLCADO_TABLAS" ] || ! tail -n 1 "$VOLCADO_TABLAS" | grep -q "Dump completed"; then
    error "El volcado de las tablas no quedó completo. No se modificó nada."
    exit 1
  fi
  for t in "${PENDIENTES[@]}"; do
    if ! grep -q "CREATE TABLE \`${t}\`" "$VOLCADO_TABLAS"; then
      error "El volcado no trae la tabla ${t}. No se modificó nada."
      exit 1
    fi
    if [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.\`${t}\`;")" != "0" ] \
       && ! grep -q "INSERT INTO \`${t}\`" "$VOLCADO_TABLAS"; then
      error "El volcado no trae las filas de ${t}. No se modificó nada."
      exit 1
    fi
  done
  ok "Volcado de las tablas verificado ($(du -h "$VOLCADO_TABLAS" | cut -f1))."

  TABLAS_ANTES="$(cantidad_tablas)"

  # --- 9. BORRAR LAS TABLAS ---
  # UN SOLO DROP: SON DOS TABLAS SIN RELACIÓN ENTRE SÍ NI CON EL RESTO
  LISTA_DROP=""
  for t in "${PENDIENTES[@]}"; do
    LISTA_DROP="${LISTA_DROP:+${LISTA_DROP}, }\`${t}\`"
  done
  mysql_adm "$DB" -e "DROP TABLE ${LISTA_DROP};"

  # --- 10. VERIFICACIÓN POSTERIOR ---
  for t in "${TABLAS[@]}"; do
    if [ "$(existe_tabla "$t")" != "0" ]; then
      error "La tabla ${t} sigue. NO se registra la actualización."
      echo "  Para volver: sudo mysql ${DB} < ${RESPALDO}"
      exit 1
    fi
  done
  if [ "$(cantidad_tablas)" != "$((TABLAS_ANTES - ${#PENDIENTES[@]}))" ]; then
    error "La cuenta de tablas no da. NO se registra la actualización."
    echo "  Para volver: sudo mysql ${DB} < ${RESPALDO}"
    exit 1
  fi
  # LAS VIEW SIGUEN LEYÉNDOSE
  for v in $(valor "SELECT TABLE_NAME FROM information_schema.VIEWS WHERE TABLE_SCHEMA='${DB}';"); do
    if ! mysql_adm "$DB" -e "SELECT 1 FROM \`${v}\` LIMIT 1;" >/dev/null 2>&1; then
      error "La vista ${v} quedó rota. NO se registra la actualización."
      echo "  Para volver: sudo mysql ${DB} < ${VOLCADO_TABLAS}"
      exit 1
    fi
  done
  ok "Verificación correcta: tablas borradas; quedan $(cantidad_tablas) tablas y las vistas se leen."
  echo
  info "Para volver atrás (repone solo las dos tablas):"
  echo "  sudo mysql ${DB} < ${VOLCADO_TABLAS}"
fi

# --- 11. REGISTRO ---
if [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.esquema_version WHERE parche='${PARCHE}';")" = "0" ]; then
  mysql_adm "$DB" -e "INSERT INTO esquema_version (parche, descripcion) VALUES ('${PARCHE}', '${DESCRIPCION}');"
  ok "Registrado en esquema_version como ${PARCHE}."
fi

echo
ok "${NEGRITA}Actualización 2.6.0 lista.${RESET}"
