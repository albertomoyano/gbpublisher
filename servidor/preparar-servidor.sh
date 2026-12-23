#!/usr/bin/env bash
#
# ============================================
# Script    : preparar-servidor.sh
# Propósito : En un servidor MySQL propio, al que se llega por una VPN, deja
#             lista la cuenta con la que gbpublisher se conecta desde los
#             puestos y escribe el archivo de conexión que cada puesto copia.
#             No crea ni toca la base: eso lo hace cargar-base.sh.
#             Es parte de la capa del servidor, aparte del instalador: una
#             instalación local no lo usa.
# Uso       : bash preparar-servidor.sh <dirección> <rango>
#             bash preparar-servidor.sh 10.86.47.1 '10.86.47.%'
#             (EN EL SERVIDOR, COMO root)
#             bash preparar-servidor.sh --clave-nueva <dirección> <rango>
#             cambia la contraseña aunque la actual funcione: hay que volver a
#             copiar el archivo a todos los puestos
# Parámetros: <dirección>  la del servidor en la VPN: la que se elige al
#                          iniciar sesión en gbpublisher
#             <rango>      desde dónde se acepta la cuenta, con la forma de
#                          MySQL. Nunca '%' solo: sería cualquier origen
# Qué hace  : 1. Si el archivo ya existe y abre una sesión, no toca nada.
#             2. Si no: genera una contraseña, crea o corrige la cuenta
#                app_user del rango, con los permisos de SC-101, y escribe
#                /root/gbpublisher/conexion-<dirección>.conf (600).
#             3. En los dos casos: que el servidor suelte en unos 12 minutos
#                las conexiones de un puesto que desapareció (un corte de luz
#                o de red). Con los valores de Linux tarda más de dos horas.
# Contraseña: la misma forma que configurar-conexion.sh (SC-106). No se
#             muestra ni va en una línea de comandos: a MySQL llega por la
#             entrada estándar.
# Salida    : 0 en regla; 1 algo quedó sin resolver.
# ============================================

set -uo pipefail

# --- 0. CONFIGURACIÓN ---
DB="gbpublisher"
DB_USER="app_user"
SUFIJO_CLAVE="Gb7_"
DIR_CONF="${GBP_DIR_SERVIDOR:-/root/gbpublisher}"

ok()    { echo "✔ $*"; }
info()  { echo "➜ $*"; }
morir() { echo "✖ $*" >&2; exit 1; }

# ============================================
# Función   : abre_sesion
# Propósito : Prueba la credencial por la dirección de la VPN, como la va a
#             usar un puesto. No mira la base: puede no estar cargada todavía
# Parámetros: $1 — archivo de conexión
# Retorna   : 0 si abre la sesión
# ============================================
abre_sesion() {
  # information_schema EXPLÍCITA: EL ARCHIVO TRAE database=gbpublisher PARA
  # LOS PUESTOS, Y EN UN SERVIDOR NUEVO ESA BASE TODAVÍA NO EXISTE. SIN ESTO,
  # EL CLIENTE FALLA (1049 O 1044) AUNQUE LA CUENTA FUNCIONE, Y CADA CORRIDA
  # CAMBIARÍA LA CONTRASEÑA
  MOTIVO="$(mysql --defaults-extra-file="$1" --connect-timeout=5 -N -B -e "SELECT 1;" information_schema 2>&1 >/dev/null)"
}

# ============================================
# Función   : generar_clave
# Propósito : 28 letras y cifras al azar, la primera una letra, más el sufijo
#             fijo (SC-106). head LEE UNA CANTIDAD FIJA Y tr LA FILTRA: AL
#             REVÉS, tr MUERE POR SIGPIPE Y pipefail LO TOMA COMO ERROR
# Retorna   : la contraseña por la salida estándar; 1 si no salió de 32
# ============================================
generar_clave() {
  local alea letras clave
  alea="$(head -c 4096 /dev/urandom | tr -dc 'A-Za-z0-9')"
  letras="${alea//[0-9]/}"
  clave="${letras:0:1}${alea:0:27}${SUFIJO_CLAVE}"
  [ "${#clave}" -eq 32 ] || return 1
  printf '%s' "$clave"
}

# ============================================
# Función   : soltar_muertas
# Propósito : El plazo con el que Linux comprueba si del otro lado de una
#             conexión quieta sigue habiendo alguien. MySQL ya pide esa
#             comprobación; el plazo es del sistema: 7200 s, más 9 intentos de
#             75. Un puesto vivo contesta solo y no la pierde
#             (https://docs.kernel.org/networking/ip-sysctl.html)
# Retorna   : 0; si no se pudo, avisa y sigue: no impide trabajar
# ============================================
soltar_muertas() {
  local archivo="/etc/sysctl.d/60-gbpublisher.conf"
  if printf '%s\n' \
      "# gbpublisher (preparar-servidor.sh): conexiones de puestos que ya no están" \
      "net.ipv4.tcp_keepalive_time = 600" \
      "net.ipv4.tcp_keepalive_intvl = 30" \
      "net.ipv4.tcp_keepalive_probes = 5" > "$archivo" \
      && chmod 644 "$archivo" && sysctl -q -p "$archivo"; then
    ok "Las conexiones que deje un corte se sueltan solas en unos 12 minutos."
  else
    info "No se pudo cambiar el plazo de las conexiones caídas: seguirán más de dos horas."
  fi
}

# --- 1. VALIDACIÓN ---
FORZAR=0
if [ "${1:-}" = "--clave-nueva" ]; then FORZAR=1; shift; fi
DIRECCION="${1:-}"
RANGO="${2:-}"
[ "$(id -u)" -eq 0 ] || morir "Este script se corre como root, en el servidor."
[[ "$DIRECCION" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || morir "Uso: bash preparar-servidor.sh <dirección> <rango>   (por ejemplo: 10.86.47.1 '10.86.47.%')"
# AL MENOS DOS NÚMEROS ANTES DEL %: UN RANGO MÁS ANCHO NO ES UNA RED PROPIA
[[ "$RANGO" =~ ^[0-9]{1,3}\.[0-9]{1,3}\.([0-9]{1,3}\.)?([0-9]{1,3}|%)$ ]] || morir "El rango tiene que ser el de la VPN, como '10.86.47.%'."
VERSION="$(mysql -N -B -e "SELECT VERSION();" 2>/dev/null)" || morir "MySQL no responde: systemctl status mysql"
case "$VERSION" in *[Mm]aria*) morir "Este servidor tiene MariaDB. gbpublisher trabaja solo con MySQL." ;; esac

CONF="${DIR_CONF}/conexion-${DIRECCION}.conf"

# --- 2. SI YA ESTÁ EN REGLA, NO SE TOCA ---
if [ "$FORZAR" -eq 0 ] && [ -f "$CONF" ] && abre_sesion "$CONF"; then
  ok "La cuenta y el archivo de conexión ya funcionan: la contraseña no cambia."
  soltar_muertas
  info "Archivo para los puestos: ${CONF}"
  exit 0
fi

# --- 3. LA CUENTA ---
# CREATE CON IF NOT EXISTS Y DESPUÉS ALTER: SIRVE SI LA CUENTA FALTA Y SI
# QUEDÓ CON OTRA CONTRASEÑA. LOS PERMISOS SON LOS DE LA CUENTA LOCAL
# (SC-101): SIN CAMBIAR ESTRUCTURAS NI DISPARADORES
CLAVE="$(generar_clave)" || morir "No se pudo generar la contraseña."
if ! printf "CREATE USER IF NOT EXISTS '%s'@'%s' IDENTIFIED BY '%s';\nALTER USER '%s'@'%s' IDENTIFIED BY '%s';\nGRANT SELECT, INSERT, UPDATE, DELETE, SHOW VIEW ON \`%s\`.* TO '%s'@'%s';\n" \
     "$DB_USER" "$RANGO" "$CLAVE" "$DB_USER" "$RANGO" "$CLAVE" "$DB" "$DB_USER" "$RANGO" | mysql; then
  morir "No se pudo crear la cuenta ${DB_USER}@${RANGO}."
fi
ok "Cuenta ${DB_USER}@${RANGO} lista."

# --- 4. EL ARCHIVO, ENTERO Y DESPUÉS A SU LUGAR ---
mkdir -p "$DIR_CONF" && chmod 700 "$DIR_CONF"
NUEVO="$(umask 077 && mktemp "${DIR_CONF}/conexion.XXXXXX")" || morir "No se pudo escribir en ${DIR_CONF}."
{
  echo "# gbpublisher: credencial del servidor ${DIRECCION} (preparar-servidor.sh)."
  echo "# Va en ~/.gbpublisher/ de cada puesto. No lo comparta: tiene la contraseña."
  echo "[client]"
  echo "user=${DB_USER}"
  echo "password=${CLAVE}"
  # CON COMILLAS: SIN ELLAS, gb.settings TOMA LA IP POR UN NÚMERO Y LA
  # APLICACIÓN NO PUEDE LEER EL ARCHIVO («Incorrect number»). MySQL LAS ACEPTA
  echo "host=\"${DIRECCION}\""
  echo
  echo "[mysql]"
  echo "database=${DB}"
} > "$NUEVO"
mv -f "$NUEVO" "$CONF"

# --- 5. VERIFICACIÓN ---
abre_sesion "$CONF" || morir "El archivo quedó escrito, pero no abre una sesión por ${DIRECCION}. Revise bind-address y el rango. MySQL dice: ${MOTIVO}"
ok "La conexión por ${DIRECCION} funciona."
soltar_muertas
info "Archivo para los puestos: ${CONF}"
exit 0
