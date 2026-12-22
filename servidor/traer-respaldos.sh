#!/usr/bin/env bash
#
# ============================================
# Script    : traer-respaldos.sh
# Propósito : Trae al escritorio, por la VPN, las copias que hace el servidor
#             (respaldar-servidor.sh). Es la copia que queda fuera del
#             proveedor. Las que ya están acá no se vuelven a tocar: si las
#             del servidor se dañan o se borran, estas quedan.
# Uso       : (EN EL ESCRITORIO, SIN sudo)
#             bash traer-respaldos.sh preparar <dirección> <puerto SSH>
#                crea la clave y muestra la parte pública, que se registra en
#                el servidor con «respaldar-servidor.sh instalar»
#             bash traer-respaldos.sh activar   prueba, trae y deja programado
#             bash traer-respaldos.sh traer     trae ahora lo que falte
#             bash traer-respaldos.sh ver       qué copias hay acá
#             bash traer-respaldos.sh desactivar  deja de traer; no borra nada
# Cada cuánto: a los 5 minutos de iniciar la sesión y después cada hora. Si no
#             falta nada, termina al instante
# Aviso     : si la copia más nueva tiene más de 2 días, una notificación por
#             día con el motivo
# Archivos  : ~/gbpublisher-respaldos/servidor-<dirección>/  las copias
#             ~/.gbpublisher/servidor/                       la configuración
#             ~/.gbpublisher/claves/respaldo-servidor        la clave
# Salida    : 0 en regla; 1 falló (el mensaje dice por qué)
# ============================================

set -uo pipefail

# --- 0. CONFIGURACIÓN ---
DIR_CONF="${HOME}/.gbpublisher/servidor"
CONF="${DIR_CONF}/traer-respaldos.conf"
CLAVE="${HOME}/.gbpublisher/claves/respaldo-servidor"
CONOCIDOS="${DIR_CONF}/known_hosts"
AVISADO="${DIR_CONF}/ultimo-aviso"
PROGRAMA="${DIR_CONF}/traer-respaldos.sh"
UNIDAD="gbpublisher-traer-respaldos"
DIR_UNIDADES="${XDG_CONFIG_HOME:-${HOME}/.config}/systemd/user"
USUARIO="gbrespaldo"
DIAS_AVISO=2
ANIOS=3
MINIMO=30
PATRON='^gbpublisher_([0-9]{6})-([0-9]{4})\.sql\.xz$'
MOTIVO=""
# «activar» LO DICE EN LA TERMINAL: NO GASTA LA NOTIFICACIÓN DEL DÍA
NOTIFICAR=1

ok()    { echo "✔ $*"; }
info()  { echo "➜ $*"; }
morir() { echo "✖ $*" >&2; exit 1; }

# ============================================
# Función   : leer_conf
# Propósito : La dirección y el puerto guardados por «preparar». No se ejecuta
#             el archivo: se leen dos valores y se controlan
# Retorna   : nada; deja DIRECCION, PUERTO y DESTINO
# ============================================
leer_conf() {
  [ -r "$CONF" ] || morir "Falta preparar este equipo: bash traer-respaldos.sh preparar <dirección> <puerto SSH>"
  DIRECCION="$(sed -n 's/^direccion=//p' "$CONF")"
  PUERTO="$(sed -n 's/^puerto=//p' "$CONF")"
  validar "$DIRECCION" "$PUERTO"
  DESTINO="${HOME}/gbpublisher-respaldos/servidor-${DIRECCION}"
}

# ============================================
# Función   : validar
# Propósito : Que la dirección y el puerto tengan forma de tales
# Parámetros: $1 — dirección; $2 — puerto
# Retorna   : 0; si no, termina
# ============================================
validar() {
  [[ "$1" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || morir "La dirección tiene que ser la del servidor en la VPN, por ejemplo 10.86.47.1."
  [[ "$2" =~ ^[0-9]{1,5}$ ]] || morir "El puerto tiene que ser el de SSH, un número."
}

# ============================================
# Función   : listar
# Propósito : Las copias que hay en este equipo, de la más vieja a la más nueva
# Retorna   : un nombre por línea
# ============================================
listar() {
  find "$DESTINO" -maxdepth 1 -type f -printf '%f\n' 2>/dev/null | grep -E "$PATRON" | sort
}

# ============================================
# Función   : bajar
# Propósito : Trae las copias que faltan y verifica cada una. La red va con
#             plazos: con la VPN cortada termina en segundos
# Retorna   : 0 bien; 1 no se pudo, con el motivo en MOTIVO
# ============================================
bajar() {
  local antes nombre malas=0 salida
  mkdir -p "$DESTINO" && chmod 700 "$DESTINO" || { MOTIVO="No se puede escribir en ${DESTINO}."; return 1; }
  antes="$(listar)"

  # -F /dev/null E IdentitiesOnly: SOLO ESTA CLAVE, SIN LA CONFIGURACIÓN NI EL
  # AGENTE DEL USUARIO (GV-250). SIN --delete Y CON --ignore-existing: LO QUE YA
  # SE TRAJO NO LO CAMBIA NI LO BORRA NADIE DESDE EL SERVIDOR
  local -a por_ssh=(ssh -F /dev/null -i "$CLAVE" -p "$PUERTO" -o IdentitiesOnly=yes -o BatchMode=yes
    -o StrictHostKeyChecking=accept-new -o "UserKnownHostsFile=${CONOCIDOS}"
    -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=3)
  export RSYNC_RSH
  # LA CARPETA DEL USUARIO PODRÍA TENER ESPACIOS: rsync PARTE ESTA ORDEN POR
  # ESPACIOS Y RESPETA LAS COMILLAS SIMPLES
  RSYNC_RSH="$(printf "'%s' " "${por_ssh[@]}")"

  if ! salida="$(rsync -t --ignore-existing --chmod=F600 --timeout=60 --include='gbpublisher_*.sql.xz' --exclude='*' \
      -r "${USUARIO}@${DIRECCION}:/" "${DESTINO}/" 2>&1)"; then
    case "$salida" in
      *"Permission denied"*) MOTIVO="El servidor no acepta la clave de este equipo." ;;
      *"HOST IDENTIFICATION HAS CHANGED"*|*"Host key verification failed"*) MOTIVO="El servidor no es el mismo de siempre: cambió su identidad SSH." ;;
      *"timed out"*|*"No route"*|*"refused"*|*"unreachable"*) MOTIVO="No se llega al servidor ${DIRECCION}. ¿Está encendida la VPN?" ;;
      *) MOTIVO="No se pudieron traer las copias: $(printf '%s' "$salida" | grep -v '^$' | tail -n 1 | head -c 200)" ;;
    esac
    return 1
  fi
  # EL ESTADO SÍ SE PISA: DICE CÓMO SALIÓ LA ÚLTIMA COPIA EN EL SERVIDOR
  rsync -t --timeout=60 "${USUARIO}@${DIRECCION}:/estado.txt" "${DIR_CONF}/estado-servidor.txt" >/dev/null 2>&1

  # CADA COPIA NUEVA SE ABRE ENTERA. LA QUE NO SIRVE SE QUITA: ASÍ SE VUELVE A
  # TRAER LA PRÓXIMA VEZ, PORQUE --ignore-existing NO LA REEMPLAZARÍA
  while read -r nombre; do
    [ -n "$nombre" ] || continue
    if xz -dc -- "${DESTINO}/${nombre}" 2>/dev/null | tail -c 200 | grep -q 'Dump completed'; then
      info "Traída: ${nombre}"
    else
      rm -f -- "${DESTINO:?}/${nombre:?}"; malas=$((malas + 1))
    fi
  done < <(comm -13 <(printf '%s\n' "$antes") <(listar))
  [ "$malas" -eq 0 ] || { MOTIVO="Llegaron ${malas} copias dañadas. Se descartaron y se van a pedir de nuevo."; return 1; }
  return 0
}

# ============================================
# Función   : limpiar
# Propósito : Borra las copias de más de ANIOS años y conserva siempre las
#             MINIMO más nuevas
# Retorna   : nada
# ============================================
limpiar() {
  local limite nombre
  limite="$(date -d "-${ANIOS} years" +%y%m%d)"
  listar | head -n "-${MINIMO}" | while read -r nombre; do
    [[ "$nombre" =~ $PATRON ]] || continue
    [[ "${BASH_REMATCH[1]}" < "$limite" ]] && rm -f -- "${DESTINO:?}/${nombre:?}"
  done
  return 0
}

# ============================================
# Función   : avisar_atraso
# Propósito : Si la copia más nueva tiene más de DIAS_AVISO días, una
#             notificación por día con el motivo: la red, o lo que el servidor
#             anotó en su estado
# Retorna   : nada
# ============================================
avisar_atraso() {
  local ultima fecha segundos dias texto estado hoy
  [ "$NOTIFICAR" -eq 1 ] || return 0
  hoy="$(date +%Y-%m-%d)"
  ultima="$(listar | tail -n 1)"
  if [[ "$ultima" =~ $PATRON ]]; then
    fecha="20${BASH_REMATCH[1]:0:2}-${BASH_REMATCH[1]:2:2}-${BASH_REMATCH[1]:4:2} ${BASH_REMATCH[2]:0:2}:${BASH_REMATCH[2]:2:2}"
    segundos="$(date -d "$fecha" +%s 2>/dev/null || echo 0)"
    dias=$(( ($(date +%s) - segundos) / 86400 ))
    [ "$dias" -ge "$DIAS_AVISO" ] || return 0
    texto="La última copia de la base del servidor es del $(date -d "$fecha" +%d/%m/%Y)."
  else
    texto="Todavía no hay ninguna copia de la base del servidor en este equipo."
  fi
  [ "$(cat "$AVISADO" 2>/dev/null)" != "$hoy" ] || return 0

  if [ -z "$MOTIVO" ]; then
    estado="$(cat "${DIR_CONF}/estado-servidor.txt" 2>/dev/null)"
    if [[ "$estado" == FALLA* ]]; then
      MOTIVO="En el servidor falló: $(cut -f3 <<<"$estado")"
    else
      MOTIVO="El servidor responde, pero no está haciendo copias nuevas."
    fi
  fi
  notify-send -a gbpublisher -u critical -i dialog-warning "Respaldo del servidor atrasado" "${texto} ${MOTIVO}" 2>/dev/null \
    && echo "$hoy" > "$AVISADO"
  return 0
}

# ============================================
# Función   : traer
# Propósito : Una vuelta completa: bajar, limpiar y avisar si hay atraso
# Retorna   : 0 bien; 1 no se pudo
# ============================================
traer() {
  leer_conf
  # DOS VUELTAS A LA VEZ BAJARÍAN LO MISMO
  exec 9>"${DIR_CONF}/.traer.lock"
  flock -n 9 || { info "Ya se están trayendo las copias."; return 0; }
  if bajar; then
    limpiar
    avisar_atraso
    ok "Copias en este equipo: $(listar | wc -l). La más nueva: $(listar | tail -n 1)"
    return 0
  fi
  avisar_atraso
  echo "✖ ${MOTIVO}" >&2
  return 1
}

# ============================================
# Función   : preparar
# Propósito : Guarda la dirección y el puerto, crea la clave si falta y muestra
#             la orden que hay que correr en el servidor
# Parámetros: $1 — dirección; $2 — puerto
# Retorna   : 0 en regla
# ============================================
preparar() {
  validar "$1" "$2"
  command -v rsync >/dev/null || morir "Falta rsync: sudo apt install rsync"
  mkdir -p "$DIR_CONF" "${CLAVE%/*}" && chmod 700 "$DIR_CONF" "${CLAVE%/*}" || morir "No se pudo crear ${DIR_CONF}."
  printf 'direccion=%s\npuerto=%s\n' "$1" "$2" > "$CONF" || morir "No se pudo escribir ${CONF}."
  # SIN FRASE: LA USA UN PROGRAMA, SIN NADIE DELANTE. SOLO SIRVE PARA LEER LAS
  # COPIAS, Y SOLO DESDE LA VPN
  [ -r "$CLAVE" ] || ssh-keygen -q -t ed25519 -N "" -C "respaldo@$(hostname -s)" -f "$CLAVE" || morir "No se pudo crear la clave."
  ok "Este equipo está preparado. En el servidor, como root, corra:"
  echo
  echo "bash respaldar-servidor.sh instalar '$(cat "${CLAVE}.pub")' ${1%.*}.0/24"
  echo
  info "Después, en este equipo: bash traer-respaldos.sh activar"
}

# ============================================
# Función   : activar
# Propósito : Trae por primera vez y, si anduvo, lo deja programado en la
#             sesión del usuario (systemd de usuario, sin sudo)
# Retorna   : 0 en regla
# ============================================
activar() {
  NOTIFICAR=0
  traer || morir "No se programó nada: primero tiene que andar esta prueba."
  [ "$(realpath "$0")" = "$PROGRAMA" ] || install -m 700 "$0" "$PROGRAMA" || morir "No se pudo copiar el programa a ${DIR_CONF}."
  mkdir -p "$DIR_UNIDADES" || morir "No se pudo crear ${DIR_UNIDADES}."
  cat > "${DIR_UNIDADES}/${UNIDAD}.service" <<FIN
[Unit]
Description=Traer las copias de la base del servidor de gbpublisher

[Service]
Type=oneshot
ExecStart=/usr/bin/bash "%h/.gbpublisher/servidor/traer-respaldos.sh" traer
FIN
  cat > "${DIR_UNIDADES}/${UNIDAD}.timer" <<FIN
[Unit]
Description=Traer las copias de la base del servidor de gbpublisher

[Timer]
OnStartupSec=5min
OnUnitActiveSec=1h

[Install]
WantedBy=timers.target
FIN
  systemctl --user daemon-reload && systemctl --user enable --now "${UNIDAD}.timer" >/dev/null 2>&1 || morir "No se pudo programar. Pruebe desde una terminal de su sesión, sin sudo."
  ok "Programado: a los 5 minutos de iniciar la sesión y después cada hora."
  info "Las copias quedan en ${DESTINO}"
}

# --- PRINCIPAL ---
[ "$(id -u)" -ne 0 ] || morir "Este script se corre sin sudo, con su usuario del escritorio."
umask 077
case "${1:-}" in
  preparar)   [ $# -eq 3 ] || morir "Uso: bash traer-respaldos.sh preparar <dirección> <puerto SSH>"; preparar "$2" "$3" ;;
  activar)    activar ;;
  traer)      traer || exit 1 ;;
  ver)
    leer_conf
    listar | while read -r n; do printf '%6s  %s\n' "$(du -h "${DESTINO}/${n}" | cut -f1)" "$n"; done ;;
  desactivar)
    systemctl --user disable --now "${UNIDAD}.timer" >/dev/null 2>&1
    ok "Ya no se traen copias. Las que hay quedan donde están." ;;
  *) morir "Uso: bash traer-respaldos.sh preparar <dirección> <puerto SSH> | activar | traer | ver | desactivar" ;;
esac
exit 0
