#!/bin/bash
# Restauración de un respaldo diario en la base local — gbpublisher
# ============================================================================
# Vive en /usr/share/gbpublisher/engine/ y viaja en el .deb. Es
# infraestructura: no se personaliza y no se copia a ~/.gbpublisher (SC-11).
#
# CORRE COMO root. La aplicación lo lanza desde FSysAdmin con
#   pkexec /bin/bash restaurar_respaldo.sh <volcado.sql> [--esquema-anterior]
# (la contraseña la pide la ventana de pkexec, como integridad.sh). También
# se puede correr a mano con sudo. app_user no puede borrar ni crear tablas
# ni disparadores, a propósito (SC-101, SC-106): restaurar necesita la cuenta
# administrativa de MySQL.
#
# <volcado.sql> es un respaldo diario de la aplicación ya extraído a un
# archivo suelto (respaldo_local.sh extraer). Lo que hace, en orden:
#   1. Controla el volcado: completo («Dump completed») y con su nivel de
#      esquema (las filas de esquema_version).
#   2. Compara ese nivel con el de la base actual:
#        igual         sigue
#        anterior      sale con 4 y no toca nada, salvo --esquema-anterior:
#                      la aplicación instalada no abre con una base más vieja
#                      (m_ConexionBD.ValidarEsquemaBD) hasta volver a correr
#                      el instalador, que la actualiza. Solo desde la 2.0.0:
#                      el instalador no actualiza bases 1.x
#        posterior     no restaura: es de una versión más nueva de la
#                      aplicación
#   3. Corta si hay conexiones abiertas a la base: la aplicación cierra las
#      suyas antes de lanzarlo; otra computadora conectada lo impide.
#   4. Respaldo completo del estado actual, con la cuenta administrativa
#      (incluye disparadores), en ~/gbpublisher-respaldos/ de quien pidió el
#      permiso (GV-235), verificado. Si algo falla después, se vuelve a él.
#   5. Guarda aparte los disparadores, rutinas y eventos de la base actual:
#      el respaldo diario no los trae (--skip-triggers, SC-101).
#   6. Borra la base y la crea de nuevo, con su juego de caracteres: cargar
#      encima no borraría lo creado después del volcado (GV-169). Los permisos
#      de app_user y de la cuenta de gbWeb están en mysql.db y no se pierden.
#   7. Carga el volcado y repone lo guardado en el paso 5. Mientras tanto MySQL
#      acepta paquetes más grandes; al salir vuelve a su tope (subir_tope).
#   8. Verifica: el nivel de esquema es el del volcado y los disparadores son
#      los de antes.
#
# CÓDIGOS
#   0  restaurado
#   3  restaurado un volcado de esquema anterior (--esquema-anterior): falta
#      volver a correr el instalador
#   1  no se restauró (la base quedó como estaba, o se volvió al respaldo del
#      paso 4; el mensaje lo dice)
#   4  el volcado es de un esquema anterior: no se tocó nada; se puede repetir
#      con --esquema-anterior
# 126  (lo da pkexec) se cerró la ventana de la contraseña
# ============================================================================

set -uo pipefail

DIR_ENGINE="$(dirname "$(readlink -f "$0")")"
if ! source "$DIR_ENGINE/comun.sh"; then
    echo "No se pudo cargar $DIR_ENGINE/comun.sh" >&2
    exit 1
fi

# EL CÓDIGO PROPIO DE ESTE SCRIPT. EL MISMO VALOR ESTÁ EN m_RespaldoLocal
SALIDA_ESQUEMA_ANTERIOR=4

umask 077

# --- 1. CONFIGURACIÓN ---
BASE="gbpublisher"
VOLCADO="${1:-}"
FORZAR_ANTERIOR=0
[[ "${2:-}" == "--esquema-anterior" ]] && FORZAR_ANTERIOR=1

# EL RESPALDO PREVIO VA A LA CARPETA DEL USUARIO QUE PIDIÓ EL PERMISO, NO A LA
# DE root (GV-235): sudo DEJA SUDO_USER Y pkexec DEJA PKEXEC_UID
USUARIO="${SUDO_USER:-}"
if [[ -z "$USUARIO" && -n "${PKEXEC_UID:-}" ]]; then
    USUARIO="$(id -nu "$PKEXEC_UID" 2>/dev/null || true)"
fi
HOME_USUARIO="$HOME"
if [[ -n "$USUARIO" ]]; then
    HOME_USUARIO="$(getent passwd "$USUARIO" | cut -d: -f6)"
    [[ -n "$HOME_USUARIO" ]] || HOME_USUARIO="$HOME"
fi
DIR_RESPALDOS="${GBP_DIR_RESPALDOS:-$HOME_USUARIO/gbpublisher-respaldos}"
SELLO="$(date '+%Y%m%d-%H%M%S')"
PREVIO="$DIR_RESPALDOS/gbpublisher-antes-de-restaurar-$SELLO.sql"
PROGRAMABLES="$DIR_RESPALDOS/gbpublisher-disparadores-$SELLO.sql"

# EL TOPE DE PAQUETE DEL SERVIDOR ANTES DE SUBIRLO. VACÍO: NO SE CAMBIÓ
TOPE_ANTERIOR=""

# AL SALIR, POR DONDE SEA, LOS RESPALDOS QUEDAN A NOMBRE DE ESE USUARIO Y EL
# TOPE DE PAQUETE VUELVE A SU VALOR
al_salir() {
    if [[ -n "$TOPE_ANTERIOR" ]]; then
        mysql -e "SET GLOBAL max_allowed_packet=$TOPE_ANTERIOR;" || true
    fi
    if [[ -n "$USUARIO" && "$(id -u)" -eq 0 && -d "$DIR_RESPALDOS" ]]; then
        chown -R "$USUARIO:" "$DIR_RESPALDOS" 2>/dev/null || true
    fi
}
trap al_salir EXIT

# ============================================================================
# FUNCIONES
# ============================================================================

# ============================================================================
# Función   : sql
# Propósito : Una consulta con la cuenta administrativa (socket de root), sin
#             encabezados. -r: SIN ÉL, EL MODO -B DUPLICA LAS BARRAS
# Parámetros: $1 la consulta
# ============================================================================
sql() {
    mysql --default-character-set=utf8mb4 -N -B -r -e "$1"
}

# ============================================================================
# Función   : parches_volcado
# Propósito : Las filas de esquema_version de un volcado, una por línea y
#             ordenadas. mysqldump las escribe en un solo INSERT, con cada
#             fila después de «VALUES » o de «),»; el nombre del parche es el
#             primer valor y no lleva comillas
# Parámetros: $1 el volcado
# ============================================================================
parches_volcado() {
    grep -a '^INSERT INTO `esquema_version` VALUES ' "$1" \
        | grep -oE "(VALUES |\),)\('[^']*'" \
        | sed -E "s/^(VALUES |\),)\('//; s/'$//" \
        | sort -u
}

# ============================================================================
# Función   : nivel
# Propósito : La versión más alta de una lista de filas de esquema_version
#             (baseline-2.0.0, actualizacion-2.8.0 → 2.8.0)
# Parámetros: $@ las filas
# ============================================================================
nivel() {
    printf '%s\n' "$@" | sed -nE 's/^(baseline|actualizacion)-([0-9]+(\.[0-9]+)*)$/\2/p' | sort -V | tail -1
}

# ============================================================================
# Función   : programables
# Propósito : «nombre» de cada disparador, rutina y evento de la base, para
#             comparar antes y después
# ============================================================================
programables() {
    sql "SELECT CONCAT('trigger ', TRIGGER_NAME) FROM information_schema.TRIGGERS WHERE TRIGGER_SCHEMA='$BASE'
         UNION ALL SELECT CONCAT('routine ', ROUTINE_NAME) FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA='$BASE'
         UNION ALL SELECT CONCAT('event ', EVENT_NAME) FROM information_schema.EVENTS WHERE EVENT_SCHEMA='$BASE';" | sort
}

# ============================================================================
# Función   : recrear_base
# Propósito : Borra la base y la crea vacía con el juego de caracteres que
#             tenía. lock_wait_timeout: SI ALGUIEN RETIENE UNA TABLA, FALLA EN
#             30 s EN LUGAR DE QUEDAR ESPERANDO (EL VALOR POR DEFECTO ES UN AÑO)
# ============================================================================
recrear_base() {
    mysql --default-character-set=utf8mb4 -e "SET SESSION lock_wait_timeout=30;
        DROP DATABASE IF EXISTS \`$BASE\`;
        CREATE DATABASE \`$BASE\` CHARACTER SET $JUEGO COLLATE $COTEJO;"
}

# ============================================================================
# Función   : cargar
# Propósito : Carga un archivo SQL en la base. --max-allowed-packet: EL TOPE
#             DEL CLIENTE; EL DEL SERVIDOR LO SUBE subir_tope
# Parámetros: $1 el archivo
# ============================================================================
cargar() {
    mysql --default-character-set=utf8mb4 --max-allowed-packet=1G "$BASE" < "$1"
}

# ============================================================================
# Función   : subir_tope
# Propósito : Una entrega del trabajo compartido (hasta 60 MB) ocupa en el
#             volcado un 20 % más que en la base: una de 58 MB pasa los 64 MB
#             que MySQL acepta y la carga falla (medido el 22/12/2026, MySQL
#             8.0.46). Sube el tope a 256 MB hasta que el script termine; lo
#             repone al_salir
# ============================================================================
subir_tope() {
    local actual
    actual="$(sql "SELECT @@GLOBAL.max_allowed_packet;")"
    [[ "$actual" =~ ^[0-9]+$ ]] || return 1
    (( actual < 268435456 )) || return 0
    sql "SET GLOBAL max_allowed_packet=268435456;" || return 1
    TOPE_ANTERIOR="$actual"
}

# ============================================================================
# Función   : volver_al_previo
# Propósito : Después de un fallo con la base ya borrada: la recrea desde el
#             respaldo del paso 4 y muere diciendo qué pasó.
# Parámetros: $1 qué falló
# ============================================================================
volver_al_previo() {
    aviso "$1"
    paso "Volviendo al estado anterior"
    if recrear_base && cargar "$PREVIO"; then
        morir "$1 La base volvió al estado anterior a la restauración ($PREVIO)."
    fi
    morir "$1 Y NO SE PUDO VOLVER al estado anterior. El respaldo completo está en $PREVIO: cárguelo a mano con «sudo mysql $BASE < $PREVIO» (BBDD_LEEME.md §3.5)."
}

# ============================================================================
# PRINCIPAL
# ============================================================================

encabezado "Restauración de un respaldo de la base local"

# --- 2. CONTROLES PREVIOS ---
(( EUID == 0 )) || morir "La restauración tiene que correr como administrador (pkexec o sudo)."
requerir_comandos mysql mysqldump
[[ -n "$VOLCADO" ]] || morir "Uso: $(basename "$0") <volcado.sql> [--esquema-anterior]"
[[ -f "$VOLCADO" && -r "$VOLCADO" ]] || morir "No se puede leer $VOLCADO"
[[ "$(tail -c 200 "$VOLCADO")" == *"Dump completed"* ]] || morir "El volcado está incompleto (falta la marca final «Dump completed»). No se tocó nada."
sql "SELECT 1;" >/dev/null 2>&1 || morir "No se pudo conectar a MySQL con la cuenta administrativa."
[[ "$(sql "SELECT COUNT(*) FROM information_schema.SCHEMATA WHERE SCHEMA_NAME='$BASE';")" == 1 ]] || morir "No existe la base $BASE en este servidor."
ok "Volcado: $(basename "$VOLCADO") ($(du -h "$VOLCADO" | cut -f1))"

# --- 3. NIVEL DE ESQUEMA ---
paso "Nivel de esquema"
mapfile -t EN_VOLCADO < <(parches_volcado "$VOLCADO")
mapfile -t EN_BASE < <(sql "SELECT parche FROM \`$BASE\`.esquema_version;" 2>/dev/null | sort -u)
(( ${#EN_VOLCADO[@]} > 0 )) || morir "El volcado no tiene la tabla esquema_version: no es un respaldo de una base instalada desde un baseline. No se tocó nada."
(( ${#EN_BASE[@]} > 0 )) || morir "La base actual no tiene esquema_version. No se tocó nada."
# EL NIVEL ES LA VERSIÓN MÁS ALTA ENTRE LAS FILAS (baseline-X.Y.Z O
# actualizacion-X.Y.Z), NO EL CONJUNTO: UNA BASE INSTALADA DESDE EL BASELINE
# 2.0.0 NO TIENE LAS FILAS 1.x QUE SÍ TIENE UNA QUE VIENE DE ANTES
NIVEL_VOLCADO="$(nivel "${EN_VOLCADO[@]}")"
NIVEL_BASE="$(nivel "${EN_BASE[@]}")"
ANTERIOR=0
[[ -n "$NIVEL_VOLCADO" && -n "$NIVEL_BASE" ]] || morir "No se pudo leer el nivel de esquema (volcado: ${NIVEL_VOLCADO:-?}; base: ${NIVEL_BASE:-?}). No se tocó nada."

if [[ "$NIVEL_VOLCADO" == "$NIVEL_BASE" ]]; then
    ok "El mismo de la base: $NIVEL_BASE"
elif [[ "$(printf '%s\n%s\n' "$NIVEL_VOLCADO" "$NIVEL_BASE" | sort -V | tail -1)" == "$NIVEL_VOLCADO" ]]; then
    morir "El volcado es de un esquema POSTERIOR al de la base ($NIVEL_VOLCADO; la base está en $NIVEL_BASE): es de una versión más nueva de gbpublisher. No se tocó nada."
elif [[ "$(printf '%s\n2.0.0\n' "$NIVEL_VOLCADO" | sort -V | head -1)" != "2.0.0" ]]; then
    morir "El volcado es de un esquema anterior a la 2.0.0 ($NIVEL_VOLCADO). El instalador no actualiza esas bases: la restauración se hace a mano (BBDD_LEEME.md §3.5). No se tocó nada."
elif (( FORZAR_ANTERIOR == 0 )); then
    printf '\nEl volcado es de un esquema ANTERIOR: %s (la base está en %s).\n' "$NIVEL_VOLCADO" "$NIVEL_BASE"
    printf 'Después de restaurarlo, gbpublisher no abre hasta volver a ejecutar el instalador, que actualiza la base.\n'
    printf 'No se tocó nada.\n'
    exit "$SALIDA_ESQUEMA_ANTERIOR"
else
    ANTERIOR=1
    aviso "Esquema anterior ($NIVEL_VOLCADO; la base está en $NIVEL_BASE): después hay que volver a ejecutar el instalador."
fi

# --- 4. NADIE CONECTADO ---
paso "Conexiones abiertas"
CONECTADOS="$(sql "SELECT CONCAT(USER, '@', SUBSTRING_INDEX(HOST, ':', 1)) FROM information_schema.PROCESSLIST WHERE DB='$BASE' AND ID <> CONNECTION_ID();")"
if [[ -n "$CONECTADOS" ]]; then
    morir "Hay conexiones abiertas a la base: $(echo "$CONECTADOS" | sort | uniq -c | awk '{print $2 " (" $1 ")"}' | tr '\n' ' ')— cierre gbpublisher en todas las computadoras y repita. No se tocó nada."
fi
ok "Ninguna"

# --- 5. RESPALDO COMPLETO DEL ESTADO ACTUAL ---
paso "Respaldo del estado actual"
mkdir -p "$DIR_RESPALDOS" || morir "No se pudo crear $DIR_RESPALDOS. No se tocó nada."
if ! mysqldump --single-transaction --routines --triggers --events \
        --max-allowed-packet=1G --default-character-set=utf8mb4 "$BASE" > "$PREVIO" \
        || [[ "$(tail -c 200 "$PREVIO")" != *"Dump completed"* ]]; then
    morir "El respaldo del estado actual falló o quedó incompleto ($PREVIO). No se tocó nada."
fi
ok "$PREVIO ($(du -h "$PREVIO" | cut -f1))"

# --- 6. DISPARADORES, RUTINAS Y EVENTOS DE LA BASE ACTUAL ---
ANTES="$(programables)"
if ! mysqldump --no-data --no-create-info --skip-opt --triggers --routines --events \
        --default-character-set=utf8mb4 "$BASE" > "$PROGRAMABLES" \
        || [[ "$(tail -c 200 "$PROGRAMABLES")" != *"Dump completed"* ]]; then
    morir "No se pudieron guardar los disparadores ($PROGRAMABLES). No se tocó nada."
fi
ok "Disparadores, rutinas y eventos: $(echo "$ANTES" | grep -c . )"

# --- 7. LA BASE DE NUEVO ---
paso "Restauración"
JUEGO="$(sql "SELECT DEFAULT_CHARACTER_SET_NAME FROM information_schema.SCHEMATA WHERE SCHEMA_NAME='$BASE';")"
COTEJO="$(sql "SELECT DEFAULT_COLLATION_NAME FROM information_schema.SCHEMATA WHERE SCHEMA_NAME='$BASE';")"
subir_tope || morir "No se pudo preparar MySQL para la carga. No se tocó nada."
recrear_base || morir "No se pudo borrar la base (¿alguien la está usando?). La base quedó como estaba."
ok "Base vacía ($JUEGO, $COTEJO)"

cargar "$VOLCADO" || volver_al_previo "La carga del volcado falló."
ok "Volcado cargado"
cargar "$PROGRAMABLES" || volver_al_previo "No se pudieron reponer los disparadores."
ok "Disparadores, rutinas y eventos repuestos"

# --- 8. VERIFICACIÓN ---
paso "Verificación"
mapfile -t DESPUES_PARCHES < <(sql "SELECT parche FROM \`$BASE\`.esquema_version;" | sort -u)
[[ "$(printf '%s\n' "${DESPUES_PARCHES[@]}")" == "$(printf '%s\n' "${EN_VOLCADO[@]}")" ]] \
    || volver_al_previo "Después de cargar, el nivel de esquema no es el del volcado."
ok "Nivel de esquema: $NIVEL_VOLCADO"
[[ "$(programables)" == "$ANTES" ]] || volver_al_previo "Después de cargar, los disparadores no son los de antes."
ok "Disparadores, rutinas y eventos: los de antes"
ok "Tablas: $(sql "SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA='$BASE' AND TABLE_TYPE='BASE TABLE';")"

echo
ok "Restaurado. El estado anterior quedó en $PREVIO"
if (( ANTERIOR == 1 )); then
    aviso "Antes de abrir gbpublisher, vuelva a ejecutar el instalador: actualiza la base al esquema de la versión instalada."
fi
terminar
