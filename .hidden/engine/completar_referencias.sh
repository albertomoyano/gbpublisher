#!/bin/bash
# Busca en catálogos públicos los datos que les faltan a las referencias — gbpublisher
# ============================================================================
# Vive en /usr/share/gbpublisher/engine/ y viaja en el .deb. Es
# infraestructura: no se personaliza y no se copia a ~/.gbpublisher (SC-11).
#
# USO
#   completar_referencias.sh <entrada.tsv> <salida.tsv> <guardado.json>
#
# Lo lanza la tarea «Completar referencias» de «Asistente»
# (m_CompletarReferencias, SC-129). El trabajo lo hace
# completar_referencias.py, que explica el formato de los tres archivos, los
# catálogos y las reglas. Este script lo presenta en la terminal y devuelve
# los códigos de comun.sh.
#
# CÓDIGOS: los de comun.sh
#   0    terminó y la salida está escrita
#   3    terminó, pero algún catálogo no respondió a todo
#   130  se interrumpió: lo ya consultado quedó guardado y no se vuelve a pedir
#   1    no se pudo
# ============================================================================

set -uo pipefail

DIR_ENGINE="$(dirname "$(readlink -f "$0")")"
if ! source "$DIR_ENGINE/comun.sh"; then
    echo "No se pudo cargar $DIR_ENGINE/comun.sh" >&2
    exit 1
fi

# --- 1. CONTROLES ---
if (( $# != 3 )); then
    morir "Uso: completar_referencias.sh <entrada.tsv> <salida.tsv> <guardado.json>"
fi
requerir_comandos python3
[[ -r "$1" ]] || morir "No se puede leer $1"
# LO QUE SE LEA DESPUÉS TIENE QUE SER DE ESTA CORRIDA
rm -f -- "$2"
mkdir -p -- "$(dirname "$3")" || morir "No se pudo crear la carpeta $(dirname "$3")"

# --- 2. BÚSQUEDA ---
encabezado "Completar referencias con catálogos de la red"
tenue "Crossref y OpenAlex. Salen el autor, el título, el año y el DOI de cada obra"
tenue "Ctrl+C corta: lo ya consultado queda guardado"
paso "Buscando"
# -B: LA CARPETA DEL PAQUETE NO ES ESCRIBIBLE, NI HACE FALTA UN __pycache__
python3 -B "$DIR_ENGINE/completar_referencias.py" "$1" "$2" "$3"
codigo=$?

# --- 3. CÓMO TERMINÓ ---
case $codigo in
    0) paso "Listo" ;;
    3) paso "Listo, con avisos"
       while IFS=$'\t' read -r _ servicio motivo; do
           aviso "$servicio $motivo. Lo que faltó se vuelve a pedir con otro «Buscar»"
       done < <(grep -P '^S\t' "$2") ;;
    130) paso "Interrumpido"; exit 130 ;;
    *) morir "La búsqueda no terminó (código $codigo)" ;;
esac
terminar
