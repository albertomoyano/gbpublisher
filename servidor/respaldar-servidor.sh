#!/usr/bin/env bash
#
# ============================================
# Script    : respaldar-servidor.sh
# Propósito : La copia nocturna de la base del servidor: un volcado completo
#             (con disparadores), verificado y comprimido, por noche. Cada
#             archivo se restaura solo, con cargar-base.sh.
#             Es parte de la capa del servidor, aparte del instalador: el
#             respaldo diario de una base local (SC-123) no cambia.
# Uso       : (EN EL SERVIDOR, COMO root)
#             bash respaldar-servidor.sh instalar '<clave pública>' <rango>
#                deja la copia programada y habilita a un equipo a llevarse
#                las copias. Se puede repetir, por ejemplo con otro equipo
#             bash respaldar-servidor.sh copiar     hace una copia ahora
#             bash respaldar-servidor.sh ver        qué copias hay
# Parámetros: <clave pública>  la que muestra «traer-respaldos.sh preparar»
#             <rango>          desde dónde se acepta esa clave: 10.86.47.0/24
# Archivos  : /var/backups/gbpublisher/gbpublisher_AAMMDD-HHMM.sql.xz
#             /var/backups/gbpublisher/estado.txt  cómo salió la última
# Acceso    : la clave entra con el usuario gbrespaldo y solo puede leer esa
#             carpeta (rrsync -ro): no abre una consola ni puede borrar nada
# Salida    : 0 en regla; 1 falló (el mensaje dice por qué)
# ============================================

set -uo pipefail

# --- 0. CONFIGURACIÓN ---
DB="gbpublisher"
DIR_COPIAS="${GBP_DIR_COPIAS:-/var/backups/gbpublisher}"
ESTADO="${DIR_COPIAS}/estado.txt"
USUARIO="gbrespaldo"
HOGAR="/var/lib/gbrespaldo"
PROGRAMA="/usr/local/sbin/gbpublisher-respaldo"
UNIDAD="gbpublisher-respaldo"
HORA="02:00"
# DÍAS QUE SE CONSERVAN, Y CUÁNTAS COPIAS QUEDAN SIEMPRE AUNQUE SEAN MÁS VIEJAS:
# SI LAS COPIAS DEJARAN DE HACERSE, LA LIMPIEZA NO PUEDE LLEVARSE LAS ÚLTIMAS
DIAS=92
MINIMO=7
# ESPACIO LIBRE QUE TIENE QUE QUEDAR, EN MB: SIN DISCO, MySQL SE DETIENE
LIBRE_MINIMO=1024
PATRON='^gbpublisher_([0-9]{6})-[0-9]{4}\.sql\.xz$'

ok()    { echo "✔ $*"; }
info()  { echo "➜ $*"; }
morir() { echo "✖ $*" >&2; exit 1; }

# ============================================
# Función   : fallar
# Propósito : Termina la copia con un error y lo deja escrito en estado.txt,
#             que es lo que el escritorio muestra cuando las copias se atrasan
# Parámetros: $* — el motivo, en una línea
# Retorna   : no vuelve
# ============================================
fallar() {
  printf 'FALLA\t%s\t%s\n' "$(date '+%Y-%m-%d %H:%M')" "$*" > "$ESTADO" 2>/dev/null
  chmod 640 "$ESTADO" 2>/dev/null; chgrp "$USUARIO" "$ESTADO" 2>/dev/null
  morir "$*"
}

# ============================================
# Función   : listar
# Propósito : Los nombres de las copias, de la más vieja a la más nueva. El
#             nombre lleva la fecha: ordenado por nombre queda por fecha
# Retorna   : un nombre por línea
# ============================================
listar() {
  find "$DIR_COPIAS" -maxdepth 1 -type f -printf '%f\n' 2>/dev/null | grep -E "$PATRON" | sort
}

# ============================================
# Función   : limpiar
# Propósito : Borra las copias de más de DIAS días y conserva siempre las
#             MINIMO más nuevas. Solo toca archivos con el nombre exacto
# Retorna   : nada
# ============================================
limpiar() {
  local limite nombre
  limite="$(date -d "-${DIAS} days" +%y%m%d)"
  listar | head -n "-${MINIMO}" | while read -r nombre; do
    [[ "$nombre" =~ $PATRON ]] || continue
    [[ "${BASH_REMATCH[1]}" < "$limite" ]] && rm -f -- "${DIR_COPIAS:?}/${nombre:?}"
  done
  return 0
}

# ============================================
# Función   : hacer_lugar
# Propósito : Si el disco no alcanza, borra las copias más viejas hasta que
#             alcance, y conserva siempre las MINIMO más nuevas. Las borradas
#             siguen en el escritorio. Si ni así alcanza, no borra ninguna
# Parámetros: $1 — MB libres que hacen falta
# Retorna   : 0 hay lugar; 1 no hay
# ============================================
hacer_lugar() {
  local falta suma=0 nombre
  local -a sobran=()
  falta=$(( $1 - $(df -Pm "$DIR_COPIAS" | awk 'NR==2 {print $4}') ))
  (( falta <= 0 )) && return 0
  while read -r nombre; do
    (( suma > falta )) && break
    sobran+=("$nombre")
    suma=$(( suma + $(stat -c %s -- "${DIR_COPIAS}/${nombre}") / 1048576 ))
  done < <(listar | head -n "-${MINIMO}")
  (( suma > falta )) || return 1
  for nombre in "${sobran[@]}"; do rm -f -- "${DIR_COPIAS:?}/${nombre:?}"; done
  info "Se borraron ${#sobran[@]} copias viejas para hacer lugar."
  return 0
}

# ============================================
# Función   : copiar
# Propósito : Una copia completa: volcado, control, compresión y limpieza. El
#             archivo aparece con su nombre recién cuando está entero
# Retorna   : 0 hecha; si no, termina con fallar
# ============================================
copiar() {
  local nombre volcado tamano
  mkdir -p "$DIR_COPIAS" || morir "No se puede crear ${DIR_COPIAS}."
  exec 9>"${DIR_COPIAS}/.copia.lock"
  flock -n 9 || morir "Ya hay una copia en curso."
  # RESTOS DE UNA COPIA QUE UN CORTE DEJÓ A MEDIAS
  rm -f -- "${DIR_COPIAS:?}"/.parcial-*

  nombre="gbpublisher_$(date +%y%m%d-%H%M).sql.xz"
  volcado="${DIR_COPIAS}/.parcial-${nombre%.xz}"

  # EL VOLCADO SIN COMPRIMIR OCUPA, COMO MUCHO, ALGO MÁS QUE LA BASE
  tamano="$(mysql -N -B -e "SELECT CEIL(COALESCE(SUM(DATA_LENGTH),0)*2/1048576) FROM information_schema.TABLES WHERE TABLE_SCHEMA='${DB}';" 2>/dev/null)" \
    || fallar "MySQL no responde en el servidor."
  [ -n "$(mysql -N -B -e "SHOW DATABASES LIKE '${DB}';")" ] || fallar "En el servidor no está la base ${DB}."
  hacer_lugar $(( tamano + LIBRE_MINIMO )) || fallar "Queda poco disco en el servidor: $(df -Pm "$DIR_COPIAS" | awk 'NR==2 {print $4}') MB libres."

  # SALIDA 0 NO ALCANZA: HACE FALTA LA MARCA FINAL (GV-214). LAS ENTREGAS DEL
  # TRABAJO COMPARTIDO LLEGAN A 60 MB POR FILA: DE AHÍ --max-allowed-packet, Y
  # NADA DE --hex-blob, QUE LAS DUPLICARÍA. cargar-base.sh LAS ADMITE AL VOLVER
  (umask 077; mysqldump --single-transaction --triggers --routines --events \
      --max-allowed-packet=1G --no-tablespaces --default-character-set=utf8mb4 --result-file="$volcado" "$DB" 2>"${DIR_COPIAS}/.motivo")
  if [ $? -ne 0 ] || ! tail -c 200 "$volcado" 2>/dev/null | grep -q 'Dump completed'; then
    rm -f -- "$volcado"
    fallar "El volcado no se completó: $(tr '\n\t' '  ' < "${DIR_COPIAS}/.motivo" | head -c 300)"
  fi
  grep -qE '^/\*!50003 CREATE\*/.*TRIGGER' "$volcado" || { rm -f -- "$volcado"; fallar "El volcado no trae los disparadores."; }

  # xz -6 Y NO -9: EL SERVIDOR TIENE 2 GB Y -9 PIDE 674 MB PARA COMPRIMIR
  xz -6 -T1 "$volcado" && xz -t "${volcado}.xz" || { rm -f -- "$volcado" "${volcado}.xz"; fallar "No se pudo comprimir la copia."; }
  chgrp "$USUARIO" "${volcado}.xz" 2>/dev/null
  chmod 640 "${volcado}.xz"
  mv -f -- "${volcado}.xz" "${DIR_COPIAS}/${nombre}" || fallar "No se pudo guardar la copia."
  rm -f -- "${DIR_COPIAS}/.motivo"

  limpiar
  printf 'BIEN\t%s\t%s\n' "$(date '+%Y-%m-%d %H:%M')" "$nombre" > "$ESTADO"
  chgrp "$USUARIO" "$ESTADO" 2>/dev/null; chmod 640 "$ESTADO"
  ok "${nombre} ($(du -h "${DIR_COPIAS}/${nombre}" | cut -f1)). Copias guardadas: $(listar | wc -l)."
}

# ============================================
# Función   : instalar
# Propósito : Deja la copia programada todas las noches y habilita la clave de
#             un equipo para llevarse las copias. Repetirla no duplica nada
# Parámetros: $1 — la clave pública, en una línea; $2 — el rango de la VPN
# Retorna   : 0 en regla
# ============================================
instalar() {
  local clave="$1" rango="$2" cuerpo linea archivo

  # --- 1. VALIDACIÓN ---
  # UNA SOLA LÍNEA «ssh-ed25519 CUERPO COMENTARIO»: VA A authorized_keys
  [[ "$clave" =~ ^ssh-ed25519\ ([A-Za-z0-9+/=]+)(\ [A-Za-z0-9@._-]*)?$ ]] \
    || morir "La clave pública no tiene la forma esperada. Copie la línea entera que muestra «traer-respaldos.sh preparar», entre comillas."
  cuerpo="${BASH_REMATCH[1]}"
  [[ "$rango" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}/[0-9]{1,2}$ ]] && [ "${rango#*/}" -ge 8 ] \
    || morir "El rango tiene que ser el de la VPN, por ejemplo 10.86.47.0/24."
  command -v rrsync >/dev/null || morir "Falta rsync: apt -y install rsync"
  command -v xz >/dev/null || morir "Falta xz: apt -y install xz-utils"

  # --- 2. EL USUARIO QUE SOLO LEE LAS COPIAS ---
  if ! id "$USUARIO" >/dev/null 2>&1; then
    useradd --system --home-dir "$HOGAR" --create-home --shell /bin/sh "$USUARIO" || morir "No se pudo crear el usuario ${USUARIO}."
  fi
  # «*» Y NO «!»: SIN CONTRASEÑA POSIBLE, PERO SIN LA CUENTA BLOQUEADA, QUE
  # HARÍA QUE SSH RECHACE TAMBIÉN LA CLAVE
  usermod -p '*' "$USUARIO" || morir "No se pudo preparar el usuario ${USUARIO}."
  mkdir -p "$DIR_COPIAS" && chown root:"$USUARIO" "$DIR_COPIAS" && chmod 750 "$DIR_COPIAS" || morir "No se pudo preparar ${DIR_COPIAS}."

  # --- 3. LA CLAVE, ATADA A LEER ESA CARPETA ---
  # EL ARCHIVO ES DE root: LA CUENTA NO PUEDE CAMBIAR SU PROPIO PERMISO
  archivo="${HOGAR}/.ssh/authorized_keys"
  mkdir -p "${HOGAR}/.ssh" && touch "$archivo" || morir "No se pudo preparar ${archivo}."
  linea="command=\"$(command -v rrsync) -ro ${DIR_COPIAS}\",restrict,from=\"${rango}\" ${clave}"
  grep -vF -- "$cuerpo" "$archivo" > "${archivo}.nuevo"
  printf '%s\n' "$linea" >> "${archivo}.nuevo"
  chown root:"$USUARIO" "${HOGAR}" "${HOGAR}/.ssh" "${archivo}.nuevo"
  chmod 750 "${HOGAR}" "${HOGAR}/.ssh"; chmod 640 "${archivo}.nuevo"
  mv -f -- "${archivo}.nuevo" "$archivo" || morir "No se pudo escribir ${archivo}."
  ok "La clave puede leer ${DIR_COPIAS} desde ${rango}, y nada más."

  # --- 4. LA COPIA PROGRAMADA ---
  [ "$(realpath "$0")" = "$PROGRAMA" ] || install -m 755 "$0" "$PROGRAMA" || morir "No se pudo instalar ${PROGRAMA}."
  cat > "/etc/systemd/system/${UNIDAD}.service" <<FIN
[Unit]
Description=Copia nocturna de la base de gbpublisher
Wants=mysql.service
After=mysql.service

[Service]
Type=oneshot
ExecStart=${PROGRAMA} copiar
Nice=10
IOSchedulingClass=idle
FIN
  # Persistent: SI EL SERVIDOR ESTABA APAGADO A ESA HORA, LA HACE AL ENCENDER
  cat > "/etc/systemd/system/${UNIDAD}.timer" <<FIN
[Unit]
Description=Copia nocturna de la base de gbpublisher

[Timer]
OnCalendar=*-*-* ${HORA}:00
Persistent=true

[Install]
WantedBy=timers.target
FIN
  chmod 644 "/etc/systemd/system/${UNIDAD}.service" "/etc/systemd/system/${UNIDAD}.timer"
  systemctl daemon-reload && systemctl enable --now "${UNIDAD}.timer" >/dev/null 2>&1 || morir "No se pudo programar la copia nocturna."
  ok "Copia programada todas las noches a las ${HORA}, hora del servidor ($(date +%Z))."

  # --- 5. LA PRIMERA, AHORA ---
  copiar
}

# --- PRINCIPAL ---
[ "$(id -u)" -eq 0 ] || morir "Este script se corre como root, en el servidor."
case "${1:-}" in
  copiar)   copiar ;;
  instalar) [ $# -eq 3 ] || morir "Uso: bash respaldar-servidor.sh instalar '<clave pública>' <rango>"; instalar "$2" "$3" ;;
  ver)
    listar | while read -r n; do printf '%6s  %s\n' "$(du -h "${DIR_COPIAS}/${n}" | cut -f1)" "$n"; done
    [ -r "$ESTADO" ] && { echo; echo "Última: $(tr '\t' ' ' < "$ESTADO")"; } ;;
  *) morir "Uso: bash respaldar-servidor.sh instalar '<clave pública>' <rango> | copiar | ver" ;;
esac
exit 0
