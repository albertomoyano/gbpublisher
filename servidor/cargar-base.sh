#!/usr/bin/env bash
#
# ============================================
# Script    : cargar-base.sh
# Propósito : Carga en el servidor un volcado completo de la base gbpublisher
#             (con disparadores), en lugar de la que haya. Sirve para la
#             copia de prueba, para pasar la base real y para rearmar un
#             servidor perdido.
#             Es parte de la capa del servidor, aparte del instalador.
# Uso       : bash cargar-base.sh <volcado.sql>      (EN EL SERVIDOR, COMO root)
#             bash cargar-base.sh <copia.sql.xz>     una copia nocturna
# Qué hace  : 1. Controla que el volcado esté completo, que sea de esta base
#                y que traiga los disparadores.
#             2. Corta si hay alguien conectado a la base. Si todas las
#                conexiones llevan más de 10 minutos quietas, pueden ser
#                restos de un corte de red: las muestra y ofrece cerrarlas.
#             3. Si ya hay una base, la muestra, pide escribir SI y la
#                respalda completa en /root/gbpublisher/respaldos/.
#             4. La borra, la crea, carga el volcado y verifica la cantidad de
#                tablas, de vistas y de disparadores.
#             5. Libera las sesiones y los proyectos que el volcado traía
#                ocupados: en este servidor todavía no entró nadie, y con
#                en_linea = 1 el usuario no podría iniciar sesión.
#             Si la carga falla, vuelve al respaldo del paso 3.
# Salida    : 0 cargada; 1 no se cargó (el mensaje dice cómo quedó la base).
# ============================================

set -uo pipefail

# --- 0. CONFIGURACIÓN ---
DB="gbpublisher"
DIR_RESPALDOS="${GBP_DIR_SERVIDOR:-/root/gbpublisher}/respaldos"
VOLCADO="${1:-}"
PREVIO=""
TEMPORAL=""
# SEGUNDOS SIN ACTIVIDAD PARA OFRECER CERRAR UNA CONEXIÓN
QUIETA=600
# UNA COPIA COMPRIMIDA SE ABRE EN UN TEMPORAL QUE SE BORRA SIEMPRE AL SALIR
TOPE=""
trap al_salir EXIT

ok()    { echo "✔ $*"; }
info()  { echo "➜ $*"; }
morir() { echo "✖ $*" >&2; exit 1; }
valor() { mysql -N -B -r -e "$1"; }

# ============================================
# Función   : completo
# Propósito : Si un volcado de mysqldump terminó bien: la salida 0 no alcanza
#             (GV-214), hace falta la marca final
# Parámetros: $1 — archivo
# Retorna   : 0 completo
# ============================================
completo() {
  tail -c 200 "$1" 2>/dev/null | grep -q 'Dump completed'
}

# ============================================
# Función   : al_salir
# Propósito : Deja todo como estaba, termine como termine: borra el temporal y
#             repone el tope de paquete del servidor
# Retorna   : nada
# ============================================
al_salir() {
  [ -z "$TEMPORAL" ] || rm -f -- "$TEMPORAL"
  [ -z "$TOPE" ] || mysql -e "SET GLOBAL max_allowed_packet=${TOPE};"
}

# ============================================
# Función   : cargar
# Propósito : Borra la base, la crea de nuevo y carga un volcado. EL JUEGO DE
#             CARACTERES ES EL DEL PROYECTO, NO EL DEFECTO DE MySQL 8
# Parámetros: $1 — archivo
# Retorna   : 0 cargado
# ============================================
cargar() {
  mysql -e "SET SESSION lock_wait_timeout=30; DROP DATABASE IF EXISTS \`${DB}\`; CREATE DATABASE \`${DB}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;" || return 1
  mysql --default-character-set=utf8mb4 --max-allowed-packet=1G "$DB" < "$1"
}

# ============================================
# Función   : contar
# Propósito : Tablas, vistas y disparadores de la base, en una línea
# Retorna   : «tablas vistas disparadores» por la salida estándar
# ============================================
contar() {
  valor "SELECT CONCAT((SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA='${DB}' AND TABLE_TYPE='BASE TABLE'),' ',(SELECT COUNT(*) FROM information_schema.VIEWS WHERE TABLE_SCHEMA='${DB}'),' ',(SELECT COUNT(*) FROM information_schema.TRIGGERS WHERE TRIGGER_SCHEMA='${DB}'));"
}

# ============================================
# Función   : conexiones
# Propósito : Las conexiones abiertas a la base, sin contar la de este script
# Retorna   : una por línea: número, usuario, origen, estado y segundos quieta
# ============================================
conexiones() {
  valor "SELECT ID, USER, HOST, COMMAND, TIME FROM information_schema.PROCESSLIST WHERE DB='${DB}' AND ID <> CONNECTION_ID() ORDER BY ID;"
}

# --- 1. VALIDACIÓN DEL VOLCADO ---
[ "$(id -u)" -eq 0 ] || morir "Este script se corre como root, en el servidor."
[ -r "$VOLCADO" ] || morir "Uso: bash cargar-base.sh <volcado.sql | copia.sql.xz>"
ORIGEN="$VOLCADO"
if [[ "$VOLCADO" == *.xz ]]; then
  TEMPORAL="$(umask 077; mktemp /var/tmp/gbpublisher-carga.XXXXXX)" || morir "No se pudo crear un archivo temporal."
  xz -dc -- "$VOLCADO" > "$TEMPORAL" || morir "La copia está dañada o no hay lugar para abrirla. No se tocó nada."
  VOLCADO="$TEMPORAL"
fi
completo "$VOLCADO" || morir "El volcado está incompleto: falta la marca final «Dump completed». No se tocó nada."
grep -q 'CREATE TABLE `esquema_version`' "$VOLCADO" || morir "El archivo no es un volcado de la base de gbpublisher. No se tocó nada."
# UN VOLCADO CON --databases TRAE USE Y CARGARÍA EN OTRO LADO
! grep -qE '^(USE |CREATE DATABASE)' "$VOLCADO" || morir "El volcado se hizo con --databases: hágalo de nuevo con el comando de la guía. No se tocó nada."
# LO QUE EL VOLCADO DICE TRAER, PARA COMPARAR DESPUÉS. LAS VISTAS APARECEN
# DOS VECES (LA PROVISORIA Y LA FINAL): SE CUENTA LA FINAL
TABLAS="$(grep -c '^CREATE TABLE ' "$VOLCADO")"
VISTAS="$(grep -c '^/\*!50001 VIEW ' "$VOLCADO")"
DISPARADORES="$(grep -cE '^/\*!50003 CREATE\*/.*TRIGGER' "$VOLCADO")"
[ "$DISPARADORES" -gt 0 ] || morir "El volcado no trae los disparadores: es un respaldo diario, no un volcado completo. No se tocó nada."
valor "SELECT 1;" >/dev/null 2>&1 || morir "MySQL no responde: systemctl status mysql"

# --- 2. NADIE CONECTADO ---
CONECTADOS="$(conexiones)"
if [ -n "$CONECTADOS" ]; then
  echo "Hay conexiones abiertas a la base:"
  while IFS=$'\t' read -r _ QUIEN ORIGEN_CONEXION ESTADO SEGUNDOS; do
    if [ "$ESTADO" = "Sleep" ]; then
      echo "  ${QUIEN} desde ${ORIGEN_CONEXION%:*}, sin actividad hace $((SEGUNDOS / 60)) min $((SEGUNDOS % 60)) s"
    else
      echo "  ${QUIEN} desde ${ORIGEN_CONEXION%:*}, trabajando ahora"
    fi
  done <<<"$CONECTADOS"
  # gbpublisher USA SU CONEXIÓN CADA 15 s. UNA QUIETA HACE RATO PUEDE SER UN
  # RESTO DE UN CORTE, PERO TAMBIÉN LA ADMINISTRACIÓN ABIERTA O UN EQUIPO
  # SUSPENDIDO: POR ESO SE PREGUNTA Y NO SE CIERRAN SOLAS
  if awk -F'\t' -v q="$QUIETA" '$4 != "Sleep" || $5 < q {exit 1}' <<<"$CONECTADOS"; then
    echo "Pueden ser restos de un corte de red o de un cierre forzado."
    echo "Antes de cerrarlas, compruebe que gbpublisher esté cerrado en todos los puestos."
    RESPUESTA=""
    read -r -p "Escriba CERRAR para cerrarlas y seguir: " RESPUESTA
    [ "$RESPUESTA" = "CERRAR" ] || morir "Cancelado. No se tocó nada."
    while IFS=$'\t' read -r ID QUIEN ORIGEN_CONEXION ESTADO SEGUNDOS; do
      # SOLO SI SIGUE SIENDO LA MISMA Y SIGUE QUIETA: PUDO CAMBIAR MIENTRAS SE
      # CONTESTABA
      if [ -n "$(valor "SELECT ID FROM information_schema.PROCESSLIST WHERE ID=${ID} AND HOST='${ORIGEN_CONEXION}' AND COMMAND='Sleep' AND TIME >= ${QUIETA};")" ]; then
        mysql -e "KILL ${ID};" 2>/dev/null
      fi
    done <<<"$CONECTADOS"
    sleep 1
    [ -z "$(conexiones)" ] || morir "Quedan conexiones en uso: hay alguien trabajando. No se tocó la base."
    ok "Conexiones cerradas."
  else
    morir "Cierre gbpublisher en todos los puestos y repita. No se tocó nada."
  fi
fi

# --- 3. LA BASE QUE YA ESTÉ: CONFIRMAR Y RESPALDAR ---
if [ -n "$(valor "SHOW DATABASES LIKE '${DB}';")" ] && [ "$(contar)" != "0 0 0" ]; then
  echo "El servidor ya tiene una base ${DB}. Se va a REEMPLAZAR por ${ORIGEN}."
  echo "  Proyectos que tiene hoy: $(valor "SELECT COUNT(*) FROM \`${DB}\`.proyectos;" 2>/dev/null || echo '?')"
  read -r -p "Escriba SI para seguir: " RESPUESTA
  [ "$RESPUESTA" = "SI" ] || morir "Cancelado. No se tocó nada."
  mkdir -p "$DIR_RESPALDOS" && chmod 700 "${DIR_RESPALDOS%/*}" "$DIR_RESPALDOS"
  PREVIO="${DIR_RESPALDOS}/gbpublisher-antes-de-cargar-$(date +%Y%m%d-%H%M%S).sql"
  (umask 077; mysqldump --single-transaction --max-allowed-packet=1G --triggers --routines --events --no-tablespaces --default-character-set=utf8mb4 --result-file="$PREVIO" "$DB") \
    && completo "$PREVIO" || morir "No se pudo respaldar la base actual. No se tocó nada."
  ok "Respaldo de la base actual: ${PREVIO}"
fi

# --- 4. CARGA ---
info "Cargando…"
# UNA ENTREGA DEL TRABAJO COMPARTIDO OCUPA EN EL VOLCADO UN 20 % MÁS QUE EN LA
# BASE: UNA DE 58 MB PASA LOS 64 MB QUE EL SERVIDOR ACEPTA. EL TOPE SE SUBE SOLO
# DURANTE LA CARGA Y LO REPONE al_salir
TOPE_ACTUAL="$(valor "SELECT @@GLOBAL.max_allowed_packet;")"
if [[ "$TOPE_ACTUAL" =~ ^[0-9]+$ ]] && [ "$TOPE_ACTUAL" -lt 268435456 ]; then
  mysql -e "SET GLOBAL max_allowed_packet=268435456;" || morir "No se pudo preparar el servidor para la carga. No se tocó nada."
  TOPE="$TOPE_ACTUAL"
fi
MOTIVO=""
if ! cargar "$VOLCADO"; then
  MOTIVO="La carga falló."
elif [ "$(contar)" != "${TABLAS} ${VISTAS} ${DISPARADORES}" ]; then
  MOTIVO="La base cargada no coincide con el volcado (tablas, vistas y disparadores: hay $(contar), se esperaban ${TABLAS} ${VISTAS} ${DISPARADORES})."
fi
if [ -n "$MOTIVO" ]; then
  if [ -z "$PREVIO" ]; then
    morir "${MOTIVO} No había una base anterior: la que quedó está a medias."
  elif cargar "$PREVIO"; then
    morir "${MOTIVO} Se volvió a la base anterior."
  fi
  morir "${MOTIVO} Y NO SE PUDO VOLVER a la anterior: está en ${PREVIO}."
fi

# --- 5. SESIONES Y PROYECTOS QUE EL VOLCADO TRAÍA OCUPADOS ---
mysql "$DB" -e "UPDATE usuarios SET en_linea = 0, id_proyecto_actual = NULL; UPDATE proyectos SET usuario_propietario = NULL, ocupado = 0 WHERE ocupado = 1;" \
  || morir "La base se cargó, pero no se pudieron liberar las sesiones: puede que un usuario figure en línea."

# --- 6. RESULTADO ---
ok "Base cargada: ${TABLAS} tablas, ${VISTAS} vistas y ${DISPARADORES} disparadores."
info "Esquema: $(valor "SELECT SUBSTRING_INDEX(parche,'-',-1) FROM \`${DB}\`.esquema_version ORDER BY INET_ATON(SUBSTRING_INDEX(parche,'-',-1)) DESC LIMIT 1;")"
info "Proyectos: $(valor "SELECT COUNT(*) FROM \`${DB}\`.proyectos;")"
exit 0
