#!/usr/bin/env bash
#
# ============================================
# Script    : actualizar-servidor.sh
# Propósito : Lleva la base del servidor al esquema de esta carpeta, con los
#             mismos actualizar-esquema-*.sh que usa el instalador en una base
#             local. Hace antes una copia completa y, si algo falla, vuelve a
#             ella solo.
#             Es parte de la capa del servidor, aparte del instalador.
# Uso       : (EN EL ESCRITORIO, SIN sudo, CON LA VPN ACTIVA)
#             bash servidor/actualizar-servidor.sh [<dirección> <puerto SSH>]
#             La dirección y el puerto hacen falta la primera vez: después
#             los recuerda. Entra como root con la clave SSH del usuario
# Cuándo    : AL PUBLICAR UNA VERSIÓN, y ese mismo día se instala en todos los
#             puestos. Un puesto con otra versión puede quedar sin entrar
#             (m_ConexionBD.RevisarEsquema)
# Qué hace  : 1. Compara el esquema del servidor con los scripts de la carpeta
#                y muestra qué falta y quién está conectado.
#             2. Pide escribir SI, una sola vez.
#             3. En el servidor: copia completa (respaldar-servidor.sh), los
#                scripts que falten, en orden, y el control final. Sigue aunque
#                se corte la VPN: al volver a correrlo muestra cómo terminó.
#             4. Si un paso falla, restaura la copia (cargar-base.sh).
# Registro  : en el servidor, /root/gbpublisher/actualizar/<fecha>/: registro.txt
#             y detalle.txt, con lo que dijo cada script
# Límite    : bases desde la 2.0.0, igual que el instalador
# Salida    : 0 en regla o nada que hacer; 1 no se actualizó (el mensaje dice
#             en qué estado quedó la base)
# ============================================

set -uo pipefail

# --- 0. CONFIGURACIÓN ---
DB="gbpublisher"
BASELINE_MINIMO="2.0.0"
# EN EL SERVIDOR
DIR_TRABAJO="${GBP_DIR_SERVIDOR:-/root/gbpublisher}/actualizar"
# EN EL ESCRITORIO
DIR_CONF="${HOME}/.gbpublisher/servidor"
CONF="${DIR_CONF}/actualizar-servidor.conf"

ok()    { echo "✔ $*"; }
info()  { echo "➜ $*"; }
morir() { echo "✖ $*" >&2; exit 1; }

# ============================================
# Función   : version_de
# Propósito : El X.Y.Z del nombre de un script de actualización
# Parámetros: $1 — el nombre del archivo
# Retorna   : la versión por la salida estándar
# ============================================
version_de() {
  local v="${1##*/actualizar-esquema-}"
  printf '%s' "${v%.sh}"
}

# ============================================
# Función   : mayor
# Propósito : Si la primera versión es mayor que la segunda, por partes
#             numéricas: 2.10.0 es mayor que 2.9.0
# Parámetros: $1 y $2 — versiones
# Retorna   : 0 si es mayor
# ============================================
mayor() {
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n 1)" = "$1" ]
}

# ============================================
# EN EL SERVIDOR
# ============================================

valor() { mysql -N -B -r -e "$1"; }

# ============================================
# Función   : nivel
# Propósito : El esquema de la base: la versión más alta de esquema_version
# Retorna   : X.Y.Z por la salida estándar; vacío si no se pudo leer
# ============================================
nivel() {
  valor "SELECT parche FROM \`${DB}\`.esquema_version;" 2>/dev/null \
    | sed -nE 's/^(baseline|actualizacion)-([0-9]+(\.[0-9]+)*)$/\2/p' | sort -V | tail -n 1
}

# ============================================
# Función   : faltan
# Propósito : Los scripts de la carpeta que la base no tiene aplicados, en
#             orden. Es la misma regla del instalador (root_paso_base)
# Parámetros: $1 — carpeta con los scripts
# Retorna   : una ruta por línea
# ============================================
faltan() {
  local script v aplicados
  aplicados="$(valor "SELECT parche FROM \`${DB}\`.esquema_version;")" || return 1
  find "$1" -maxdepth 1 -name 'actualizar-esquema-*.sh' | sort -V | while read -r script; do
    v="$(version_de "$script")"
    mayor "$v" "$BASELINE_MINIMO" || continue
    grep -qxF "actualizacion-${v}" <<<"$aplicados" || echo "$script"
  done
}

# ============================================
# Función   : conectados
# Propósito : Desde dónde hay conexiones abiertas a la base
# Retorna   : una línea por origen; vacío si no hay
# ============================================
conectados() {
  valor "SELECT DISTINCT CONCAT(USER,' desde ',SUBSTRING_INDEX(HOST,':',1)) FROM information_schema.PROCESSLIST WHERE DB='${DB}' AND ID <> CONNECTION_ID();"
}

# ============================================
# Función   : consultar
# Propósito : Lo que el escritorio muestra antes de preguntar. No cambia nada
# Parámetros: $1 — carpeta con los scripts
# Retorna   : 0 hay algo que aplicar; 3 no falta nada; 1 no se puede
# ============================================
consultar() {
  local actual ultimo script lista abiertas
  [ "$(id -u)" -eq 0 ] || morir "En el servidor hay que entrar como root."
  valor "SELECT 1;" >/dev/null 2>&1 || morir "MySQL no responde en el servidor."
  actual="$(nivel)"
  [ -n "$actual" ] || morir "En el servidor no está la base ${DB}, o no tiene registrado su esquema."
  mayor "$BASELINE_MINIMO" "$actual" && morir "La base del servidor está en el esquema ${actual}, anterior a la ${BASELINE_MINIMO}: se actualiza a mano (BBDD_LEEME.md, sección 3.3)."
  ultimo="$(version_de "$(find "$1" -maxdepth 1 -name 'actualizar-esquema-*.sh' | sort -V | tail -n 1)")"
  echo "Esquema del servidor: ${actual}"
  echo "Esquema de esta carpeta: ${ultimo}"
  mayor "$actual" "$ultimo" && morir "El servidor está más adelantado que esta carpeta. Actualice primero la carpeta del proyecto."
  lista="$(faltan "$1")" || morir "No se pudo leer el esquema de la base."
  [ -n "$lista" ] || return 3
  echo
  echo "Se van a aplicar, en orden:"
  while read -r script; do
    echo "  $(version_de "$script")  $(sed -n 's/^DESCRIPCION="\(.*\)"$/\1/p' "$script" | head -n 1)"
  done <<<"$lista"
  abiertas="$(conectados)"
  if [ -n "$abiertas" ]; then
    echo
    echo "Hay conexiones abiertas a la base:"
    sed 's/^/  /' <<<"$abiertas"
    morir "Cierre gbpublisher en todos los puestos y repita. Si ya están cerrados, son restos de un corte: el servidor los suelta solo en unos 12 minutos."
  fi
  return 0
}

# ============================================
# Función   : terminar
# Propósito : Anota cómo terminó, para que el escritorio lo sepa aunque se
#             haya cortado la VPN en el medio
# Parámetros: $1 — carpeta de trabajo; $2 — 0 bien, 1 mal; $3 — el mensaje
# Retorna   : no vuelve
# ============================================
terminar() {
  if [ "$2" -eq 0 ]; then ok "$3"; else echo "✖ $3"; fi
  printf '%s\n' "$2" > "$1/resultado"
  exit "$2"
}

# ============================================
# Función   : aplicar
# Propósito : La actualización entera: copia, scripts en orden y control. Va
#             sin terminal y separada de la conexión SSH (lanzar)
# Parámetros: $1 — carpeta de trabajo, con los scripts
# Retorna   : no vuelve: termina con terminar
# ============================================
aplicar() {
  local dir="$1" copias="${GBP_DIR_COPIAS:-/var/backups/gbpublisher}" lista script copia antes destino motivo=""

  # --- 1. UNA SOLA A LA VEZ, Y NADIE CONECTADO ---
  exec 8>"${DIR_TRABAJO}/.lock"
  flock -n 8 || terminar "$dir" 1 "Ya hay una actualización en curso en el servidor. No se tocó nada."
  antes="$(nivel)"
  lista="$(faltan "$dir")"
  [ -n "$antes" ] && [ -n "$lista" ] || terminar "$dir" 1 "No se pudo leer el esquema de la base. No se tocó nada."
  destino="$(version_de "$(tail -n 1 <<<"$lista")")"

  # --- 2. LA COPIA: LA MISMA DE CADA NOCHE, QUE TAMBIÉN VIAJA AL ESCRITORIO ---
  info "Copia completa antes de empezar"
  bash "${dir}/respaldar-servidor.sh" copiar || terminar "$dir" 1 "No se pudo hacer la copia previa. No se tocó nada."
  copia="$(awk -F'\t' '$1 == "BIEN" {print $3}' "${copias}/estado.txt")"
  [ -n "$copia" ] && [ -s "${copias}/${copia}" ] || terminar "$dir" 1 "No se encontró la copia previa. No se tocó nada."
  # APARTE, PARA QUE LA LIMPIEZA DE LAS COPIAS NO LA PUEDA BORRAR EN EL MEDIO
  ln "${copias}/${copia}" "${dir}/previa.sql.xz" 2>/dev/null || cp "${copias}/${copia}" "${dir}/previa.sql.xz" \
    || terminar "$dir" 1 "No se pudo apartar la copia previa. No se tocó nada."
  # MIENTRAS SE COPIABA PUDO ENTRAR ALGUIEN
  [ -z "$(conectados)" ] || { rm -f -- "${dir}/previa.sql.xz"; false; } || terminar "$dir" 1 "Alguien entró a gbpublisher mientras se hacía la copia. No se tocó nada: cierre y repita."

  # --- 3. LOS SCRIPTS QUE FALTAN, EN ORDEN ---
  while read -r script; do
    # EN LA PANTALLA, UNA LÍNEA POR PASO; LO QUE DICE CADA SCRIPT VA A detalle.txt
    info "Se aplica la $(version_de "$script")"
    if ! GBP_SIN_PREGUNTAS=1 GBP_DIR_RESPALDOS="${dir}/pasos" bash "$script" </dev/null >>"${dir}/detalle.txt" 2>&1; then
      echo "Lo último que dijo:"
      grep -v '^$' "${dir}/detalle.txt" | tail -n 5 | sed 's/^/  /'
      motivo="Falló la actualización $(version_de "$script")."
      break
    fi
    # CADA SCRIPT HACE SU PROPIO RESPALDO SIN COMPRIMIR. YA ESTÁ LA COPIA PREVIA:
    # NO SE ACUMULAN EN UN DISCO DE 14 GB
    rm -rf -- "${dir:?}/pasos"
  done <<<"$lista"

  # --- 4. EL ESQUEMA QUEDÓ DONDE DEBE ---
  if [ -z "$motivo" ] && [ "$(nivel)" != "$destino" ]; then
    motivo="La base quedó en el esquema $(nivel) y tenía que quedar en ${destino}."
  fi
  if [ -z "$motivo" ]; then
    rm -f -- "${dir}/previa.sql.xz"
    terminar "$dir" 0 "Base actualizada: del esquema ${antes} al ${destino}. La copia previa es ${copia}."
  fi

  # --- 5. VOLVER A LA COPIA ---
  rm -rf -- "${dir:?}/pasos"
  echo "✖ ${motivo}"
  info "Se vuelve a la copia previa"
  if echo SI | bash "${dir}/cargar-base.sh" "${dir}/previa.sql.xz" && [ "$(nivel)" = "$antes" ]; then
    rm -f -- "${dir}/previa.sql.xz"
    terminar "$dir" 1 "${motivo} La base volvió a como estaba, en el esquema ${antes}."
  fi
  terminar "$dir" 1 "${motivo} Y NO SE PUDO VOLVER a la copia previa. Que nadie use la base. En el servidor: bash ${dir}/cargar-base.sh ${dir}/previa.sql.xz"
}

# ============================================
# Función   : lanzar
# Propósito : Pone a correr aplicar separada de la conexión SSH: si la VPN se
#             corta a la mitad, la actualización termina igual
# Parámetros: $1 — carpeta de trabajo
# Retorna   : 0 lanzada
# ============================================
lanzar() {
  local dir="$1"
  # nohup NO ALCANZA: setsid LA SACA DE LA SESIÓN QUE SSH CIERRA
  setsid nohup bash "${dir}/actualizar-servidor.sh" --aplicar "$dir" >"${dir}/registro.txt" 2>&1 </dev/null &
  echo "$!" > "${dir}/proceso"
}

# ============================================
# Función   : seguir
# Propósito : Muestra el registro mientras avanza y sale cuando termina, con
#             el resultado que quedó anotado
# Parámetros: $1 — carpeta de trabajo
# Retorna   : 0 bien; 1 mal
# ============================================
seguir() {
  local dir="$1" proceso
  proceso="$(cat "${dir}/proceso")"
  tail -n +1 --pid="$proceso" -s 0.5 -f "${dir}/registro.txt"
  [ -r "${dir}/resultado" ] || { echo "✖ La actualización se interrumpió en el servidor. Vea ${dir}/registro.txt. La copia previa está en ${dir}/previa.sql.xz"; return 1; }
  return "$(cat "${dir}/resultado")"
}

# ============================================
# Función   : pendiente
# Propósito : La última actualización que el escritorio no llegó a ver
#             terminar: la VPN se cortó. Marca que ya se mostró
# Retorna   : 0 no hay nada pendiente o ya terminó bien; 1 terminó mal
# ============================================
pendiente() {
  local dir codigo
  dir="$(find "$DIR_TRABAJO" -mindepth 2 -maxdepth 2 -name proceso -printf '%h\n' 2>/dev/null | sort | tail -n 1)"
  [ -n "$dir" ] && [ ! -e "${dir}/vista" ] || return 0
  echo "La actualización anterior siguió en el servidor cuando se cortó la conexión:"
  echo
  seguir "$dir"; codigo=$?
  touch "${dir}/vista"
  echo
  return "$codigo"
}

# ============================================
# EN EL ESCRITORIO
# ============================================

# ============================================
# Función   : leer_destino
# Propósito : La dirección y el puerto: los que se escribieron, los de la
#             última vez, o los de traer-respaldos.sh
# Parámetros: los del script
# Retorna   : nada; deja DIRECCION y PUERTO
# ============================================
leer_destino() {
  local archivo
  DIRECCION=""; PUERTO=""
  if [ $# -eq 2 ]; then
    DIRECCION="$1"; PUERTO="$2"
  else
    for archivo in "$CONF" "${DIR_CONF}/traer-respaldos.conf"; do
      [ -r "$archivo" ] || continue
      DIRECCION="$(sed -n 's/^direccion=//p' "$archivo")"
      PUERTO="$(sed -n 's/^puerto=//p' "$archivo")"
      break
    done
  fi
  [[ "$DIRECCION" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] && [[ "$PUERTO" =~ ^[0-9]{1,5}$ ]] \
    || morir "Uso: bash servidor/actualizar-servidor.sh <dirección> <puerto SSH>   (por ejemplo: 10.86.47.1 22)"
}

# ============================================
# Función   : en_servidor
# Propósito : Corre una orden en el servidor, siempre por la misma conexión:
#             si la clave SSH tiene frase, se pide una sola vez
# Parámetros: $1 — la orden
# Retorna   : la de la orden; 255 si falló la conexión
# ============================================
en_servidor() {
  ssh -p "$PUERTO" -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=3 \
    -o ControlMaster=auto -o "ControlPath=${CANAL}/c" -o ControlPersist=120 "root@${DIRECCION}" "$1"
}

# ============================================
# Función   : ordenar
# Propósito : en_servidor sin entrada: ssh SE LLEVARÍA LO QUE LA PERSONA
#             ESCRIBE, Y LA PREGUNTA QUEDARÍA SIN RESPUESTA
# Parámetros: $1 — la orden
# Retorna   : la de la orden; 255 si falló la conexión
# ============================================
ordenar() {
  en_servidor "$1" </dev/null
}

# ============================================
# Función   : cortada
# Propósito : El mensaje cuando la conexión se cae con la actualización ya
#             lanzada: sigue en el servidor
# Retorna   : no vuelve
# ============================================
cortada() {
  morir "Se cortó la conexión, pero la actualización sigue en el servidor. No abra gbpublisher todavía: repita este comando y va a mostrar cómo terminó."
}

# ============================================
# Función   : principal
# Propósito : El recorrido completo desde el escritorio
# Parámetros: los del script
# Retorna   : 0 en regla
# ============================================
principal() {
  local aca repo dir codigo respuesta=""
  local -a scripts

  # --- 1. LA CARPETA Y EL SERVIDOR ---
  [ "$(id -u)" -ne 0 ] || morir "Este comando se corre sin sudo, con su usuario del escritorio."
  leer_destino "$@"
  aca="$(dirname "$(realpath "$0")")"
  repo="$(dirname "$aca")"
  compgen -G "${repo}/actualizar-esquema-*.sh" >/dev/null || morir "No se encontraron los actualizar-esquema-*.sh en ${repo}."
  CANAL="$(mktemp -d /tmp/gbp-ssh.XXXXXX)" || morir "No se pudo crear una carpeta temporal."
  trap 'ssh -o "ControlPath=${CANAL}/c" -O exit x 2>/dev/null; rm -rf -- "${CANAL:?}"' EXIT

  # --- 2. LOS SCRIPTS VIAJAN CADA VEZ: EL SERVIDOR NO GUARDA UNA COPIA VIEJA ---
  info "Conectando con ${DIRECCION}"
  mapfile -t scripts < <(cd "$repo" && ls actualizar-esquema-*.sh)
  dir="$(tar -C "$repo" -cf - --transform='s|.*/||' "${scripts[@]}" \
      servidor/actualizar-servidor.sh servidor/respaldar-servidor.sh servidor/cargar-base.sh \
    | en_servidor "umask 077; mkdir -p '${DIR_TRABAJO}' && d=\$(mktemp -d '${DIR_TRABAJO}'/\$(date +%Y%m%d-%H%M%S).XXXX) && tar -xf - -C \"\$d\" && echo \"\$d\"")" \
    || morir "No se pudo entrar al servidor ${DIRECCION}. ¿Está encendida la VPN?"
  [[ "$dir" == "${DIR_TRABAJO}"/* ]] || morir "El servidor contestó algo inesperado: ${dir}"

  # --- 3. ¿QUEDÓ UNA SIN VER? ---
  ordenar "bash '${dir}/actualizar-servidor.sh' --pendiente"; codigo=$?
  if [ "$codigo" -ne 0 ]; then
    ordenar "rm -rf -- '${dir}'"
    exit 1
  fi

  # --- 4. QUÉ FALTA ---
  ordenar "bash '${dir}/actualizar-servidor.sh' --consultar '${dir}'"; codigo=$?
  if [ "$codigo" -ne 0 ]; then
    ordenar "rm -rf -- '${dir}'"
    [ "$codigo" -eq 3 ] || exit 1
    recordar
    ok "El servidor está al día: no hay nada que aplicar."
    return 0
  fi

  # --- 5. LA ÚNICA PREGUNTA ---
  echo
  echo "Antes se hace una copia completa. Si algo falla, la base vuelve sola a esa copia."
  echo "Después, los puestos con una versión anterior de gbpublisher pueden quedar sin entrar"
  echo "al servidor hasta instalar la nueva. Hágalo solo al publicar una versión."
  read -r -p "Escriba SI para actualizar el servidor: " respuesta
  if [ "$respuesta" != "SI" ]; then
    ordenar "rm -rf -- '${dir}'"
    morir "Cancelado. No se tocó nada."
  fi

  # --- 6. APLICAR Y MIRAR ---
  echo
  ordenar "bash '${dir}/actualizar-servidor.sh' --lanzar '${dir}'" || morir "No se pudo empezar. Repita el comando: si llegó a empezar, va a mostrar cómo terminó."
  ordenar "bash '${dir}/actualizar-servidor.sh' --seguir '${dir}'"; codigo=$?
  # 0 Y 1 LOS DA EL SERVIDOR; OTRO CÓDIGO ES LA CONEXIÓN, QUE SE CAYÓ
  [ "$codigo" -le 1 ] || cortada
  ordenar "touch '${dir}/vista'"
  [ "$codigo" -eq 0 ] || exit 1
  recordar
  info "Ahora instale la versión nueva de gbpublisher en todos los puestos."
}

# ============================================
# Función   : recordar
# Propósito : Guarda la dirección y el puerto que funcionaron
# Retorna   : nada
# ============================================
recordar() {
  mkdir -p "$DIR_CONF" && chmod 700 "$DIR_CONF" && printf 'direccion=%s\npuerto=%s\n' "$DIRECCION" "$PUERTO" > "$CONF"
}

# --- PRINCIPAL ---
case "${1:-}" in
  --consultar) consultar "$2" ;;
  --lanzar)    lanzar "$2" ;;
  --aplicar)   aplicar "$2" ;;
  --seguir)    seguir "$2" ;;
  --pendiente) pendiente ;;
  *)           principal "$@" ;;
esac
