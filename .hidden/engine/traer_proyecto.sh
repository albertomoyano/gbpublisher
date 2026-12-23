#!/bin/bash
# Traer de GitHub un proyecto propio que no está en este equipo — gbpublisher
# ============================================================================
# Vive en /usr/share/gbpublisher/engine/ y viaja en el .deb. Es
# infraestructura: no se personaliza y no se copia a ~/.gbpublisher (SC-11).
#
# ES PARA UNA PERSONA CON VARIAS COMPUTADORAS. El proyecto de otra persona va
# por trabajo_compartido.sh (SC-122).
#
# USO
#   traer_proyecto.sh <l-ALGO.md | r-ALGO.md> <carpeta_de_proyectos> <nombre_git> <correo_git>
#
#   El repositorio se llama como el .md sin la extensión, igual que cuando lo
#   crea m_GitHub, y la carpeta nueva también.
#
# EL DUEÑO
#   No se pregunta ni se supone: GitHub dice a qué cuenta pertenece la clave
#   SSH de este equipo, y el proyecto se pide a ESA cuenta. Así, lo que se trae
#   es siempre de quien está sentado acá.
#
# TODO O NADA
#   Se baja a una carpeta provisoria, oculta, dentro de la de proyectos, y se
#   renombra al final, si está completa y tiene el .md principal. Un corte no
#   deja un proyecto a medias en la lista.
#
# LO LANZA FAbrirProyecto CON Exec, SIN TERMINAL: nada espera respuestas.
#
# CÓDIGOS: los de comun.sh (0 hecho, 1 no se pudo)
# ============================================================================

set -uo pipefail

DIR_ENGINE="$(dirname "$(readlink -f "$0")")"
if ! source "$DIR_ENGINE/comun.sh"; then
    echo "No se pudo cargar $DIR_ENGINE/comun.sh" >&2
    exit 1
fi

# --- 1. ENTRADA ---
[[ $# -eq 4 ]] || morir "Uso: traer_proyecto.sh <archivo.md> <carpeta> <nombre_git> <correo_git>"
ARCHIVO="$1"
CARPETA="${2%/}"
NOMBRE_GIT="$3"
CORREO_GIT="$4"
REPO="${ARCHIVO%.md}"
DESTINO="$CARPETA/$REPO"

[[ "$ARCHIVO" =~ ^[lr]-[A-Z0-9-]+\.md$ ]] || morir "El nombre no es el de un proyecto: $ARCHIVO"
[[ -d "$CARPETA" ]] || morir "No existe la carpeta de proyectos: $CARPETA"
[[ ! -e "$DESTINO" ]] || morir "Ya existe la carpeta $DESTINO"
requerir_comandos git ssh

# --- 2. LA CUENTA DE LA CLAVE DE ESTE EQUIPO ---
# ssh -T CONTRA GitHub SALE CON 1 AUNQUE AUTENTIQUE: EL VEREDICTO ES EL TEXTO
# («Hi CUENTA! You've successfully authenticated…»), COMO EN empujar_remoto.sh.
# ServerAlive: SI LA RED SE CORTA, LA DESCARGA TERMINA CON ERROR EN UN MINUTO EN
# VEZ DE QUEDAR ESPERANDO
export GIT_TERMINAL_PROMPT=0
OPCIONES_SSH=(-o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new
    -o ServerAliveInterval=15 -o ServerAliveCountMax=4)
export GIT_SSH_COMMAND="ssh ${OPCIONES_SSH[*]}"

paso "Acceso a GitHub por SSH"
SALIDA_SSH="$(ssh "${OPCIONES_SSH[@]}" -T git@github.com 2>&1 </dev/null)"
if [[ "$SALIDA_SSH" == *"Permission denied"* ]]; then
    morir "GitHub no reconoce la clave SSH de este equipo. Cada computadora necesita la suya, cargada en GitHub, en Settings, SSH and GPG keys."
fi
if [[ ! "$SALIDA_SSH" =~ Hi\ ([^!]+)!\ .*successfully\ authenticated ]]; then
    morir "No se pudo conectar con GitHub. Revise la conexión a internet. Detalle: $SALIDA_SSH"
fi
CUENTA="${BASH_REMATCH[1]}"
# UNA CLAVE DE DESPLIEGUE SE PRESENTA COMO cuenta/repositorio: NO ES DE UNA
# PERSONA, Y NO PRUEBA QUE EL PROYECTO SEA SUYO
[[ "$CUENTA" != */* ]] || morir "La clave SSH de este equipo es de un solo repositorio ($CUENTA), no de su cuenta de GitHub."
ok "La cuenta es $CUENTA"

# --- 3. LA DESCARGA, EN UNA CARPETA PROVISORIA ---
paso "Trayendo $CUENTA/$REPO"
PROVISORIA="$(mktemp -d "$CARPETA/.trayendo-XXXXXX")" || morir "No se pudo escribir en $CARPETA"
trap 'rm -rf -- "$PROVISORIA"' EXIT
ERRORES="$(git clone -q "git@github.com:$CUENTA/$REPO.git" "$PROVISORIA/$REPO" 2>&1 </dev/null)"
if [[ $? -ne 0 ]]; then
    if [[ "$ERRORES" == *"not found"* ]]; then
        morir "La cuenta $CUENTA no tiene en GitHub un repositorio llamado $REPO. Si el proyecto es suyo, empújelo primero desde la computadora donde está. Si es de otra persona, se baja con Trabajo compartido."
    fi
    morir "GitHub no completó la descarga. Detalle: $ERRORES"
fi

# --- 4. ES UN PROYECTO, Y ESTÁ EL .md PRINCIPAL ---
[[ -f "$PROVISORIA/$REPO/$ARCHIVO" ]] || morir "El repositorio $CUENTA/$REPO no tiene el archivo $ARCHIVO, el principal del proyecto."

# --- 5. LA IDENTIDAD, SI EL EQUIPO NO TIENE UNA ---
# SIN user.email EL PRIMER COMMIT DE UN EQUIPO NUEVO FALLA. SOLO EN ESTE
# REPOSITORIO, Y SIN PISAR LA QUE YA TENGA LA PERSONA
if [[ -z "$(git -C "$PROVISORIA/$REPO" config user.email)" ]]; then
    git -C "$PROVISORIA/$REPO" config user.name "$NOMBRE_GIT" \
        && git -C "$PROVISORIA/$REPO" config user.email "$CORREO_GIT" \
        || morir "No se pudo configurar la identidad de git"
fi

# --- 6. A SU LUGAR ---
mv -n -T -- "$PROVISORIA/$REPO" "$DESTINO" || morir "No se pudo crear $DESTINO"
[[ -f "$DESTINO/$ARCHIVO" ]] || morir "No se pudo crear $DESTINO"
ok "Proyecto en $DESTINO"
terminar
