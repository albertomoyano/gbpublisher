#!/bin/bash
# Salida Thoth del libro — gbpublisher
# ============================================================================
# Vive en /usr/share/gbpublisher/engine/ y viaja en el .deb. Es
# infraestructura: no se personaliza y no se copia a ~/.gbpublisher (SC-11).
#
# Decisiones de Alberto del 12/12/2026 (las siete de la salida Thoth):
#   - este script escribe un JSON con la forma de json::thoth (la obra
#     serializada del exportador de Thoth) y no llama a la API. Thoth no
#     hará importador (Toby, 13/12/2026): el JSON validado lo envía
#     engine/enviar_thoth.py desde Validar, siempre en FORTHCOMING (SC-124);
#   - el molde de Crossref (SC-108): EL CONTENIDO SALE DEL CANÓNICO
#     ENSAMBLADO, que este script ensambla (ensamblar_libro.sh, anidado), y
#     la misma hoja tiene la plantilla «verificar», que frena o avisa antes
#     de escribir. No hay volcado: este script no guarda nada en la base
#     (los ID de Thoth los anota el envío en thoth_registro, esquema 2.13.0);
#   - frenan: un ISBN-13 sin dígito de control válido, un DOI, ORCID o ROR
#     sin la forma que acepta Thoth, el dígito de control del ORCID, el
#     resumen corto de más de 350 caracteres, un libro publicado sin fecha y
#     el DOI de una pieza con otro prefijo que el del libro. Avisan: sin
#     códigos de materia, el autor corporativo, una pieza sin páginas;
#   - EL JSON SE RELEE con json-doc() de Saxon (plantilla «comprobar») y se
#     contrasta con el canónico.
#
# USO
#   generar_thoth_libro.sh <ruta_proyecto> <nombre_base> <lugar_bibliografia> <biblio_rel|->
#
#   Los cuatro argumentos son los de ensamblar_libro.sh, que este script
#   invoca.
#
# LA FRONTERA CON GAMBAS (SC-13): Gambas regenera antes los canónicos de las
# piezas y escribe el info y el manifiesto del libro. Este script no toca la
# base ni sube nada: deja el archivo para entregarlo a Thoth.
# ============================================================================
# QUÉ HACE
#
#   1. Ensambla el canónico del libro (ensamblar_libro.sh, anidado).
#   2. Lee del canónico lo que frena o avisa (libro-a-thoth.xsl, plantilla
#      «verificar»).
#   3. libro-a-thoth.xsl escribe el JSON en un temporal; python3 lo indenta
#      (y falla si no es JSON) y se renombra con mv a
#      salidas/thoth/thoth-l-{base}.json.
#   4. Lo relee con json-doc() (plantilla «comprobar»): un JSON que no
#      coincide con el canónico se conserva para revisarlo, y llega a Gambas
#      como código 3.
#
# LAS REFERENCIAS (15/12/2026): el texto de cada una es el que imprimió
# biblatex en la pasada de pantalla (citas.html, SC-57), la del EPUB
# (tmp/bib/epub-libro) o la del HTML (tmp/bib/html-libro-{base}): se usa la
# más reciente. Frena si el .bib de esa pasada no es el del proyecto hoy; si
# las citas del canónico no son las entradas de citas.html, frena la hoja.
#
# CÓDIGOS DE SALIDA (comun.sh): 0 generado y comprobado; 3 con avisos; 1 no
# ============================================================================

set -uo pipefail

# --- 1. FUNCIONES COMPARTIDAS ---
DIR_ENGINE="$(dirname "$(readlink -f "$0")")"
if ! source "$DIR_ENGINE/comun.sh"; then
    echo "No se pudo cargar $DIR_ENGINE/comun.sh" >&2
    exit 1
fi

# --- 2. CONFIGURACIÓN ---
TIEMPO_SAXON=120

# ============================================================================
# ORQUESTACIÓN
# ============================================================================

encabezado "SALIDA THOTH DEL LIBRO"

# --- 3. ARGUMENTOS ---
if (( $# < 4 )); then
    morir "Uso: $(basename "$0") <ruta_proyecto> <nombre_base> <lugar_bibliografia> <biblio_rel|->"
fi
DIR_PROYECTO="${1%/}"
NOMBRE_BASE="$2"
LUGAR_BIB="$3"
BIBLIO_ARG="$4"
# EL NOMBRE VA A RUTAS
[[ "$NOMBRE_BASE" =~ ^[A-Za-z0-9._-]+$ ]] || morir "Nombre de libro no válido: «$NOMBRE_BASE»"

CANONICO="$DIR_PROYECTO/jats/c-libro-$NOMBRE_BASE.xml"
MANIFIESTO="$DIR_PROYECTO/tmp/manifiesto-libro-$NOMBRE_BASE.xml"
DIR_SALIDA="$DIR_PROYECTO/salidas/thoth"
SALIDA="$DIR_SALIDA/thoth-l-$NOMBRE_BASE.json"
XSL="$DIR_RECURSOS/xslt/libro-a-thoth.xsl"

# --- 4. ENTORNO ---
paso "verificando el entorno"
[[ -d "$DIR_PROYECTO" ]] || morir "No existe el proyecto: $DIR_PROYECTO"
requerir_comandos java python3
[[ -f "$RUTA_SAXON" ]] || morir "Saxon-HE no está en $RUTA_SAXON"
[[ -f "$XSL" ]]        || morir "Falta la hoja $XSL: reinstalá gbpublisher"
ok "herramientas y hoja de Thoth"

printf '\n  %-14s %s\n' "Proyecto:" "$DIR_PROYECTO"
printf '  %-14s %s\n'   "Salida:"   "salidas/thoth/thoth-l-$NOMBRE_BASE.json"

# --- 5. CANÓNICO DEL LIBRO ---
# CÓDIGO 3 DEL ENSAMBLADOR: EL CANÓNICO EXISTE Y ESTÁ BIEN FORMADO, PERO CON
# AVISOS. SE SIGUE, Y EL AVISO SE HEREDA. CUALQUIER OTRO CÓDIGO DISTINTO DE
# 0: NO HAY CANÓNICO NUEVO Y NO SE GENERA NADA SOBRE EL VIEJO
GBP_ANIDADO=1 bash "$DIR_ENGINE/ensamblar_libro.sh" \
    "$DIR_PROYECTO" "$NOMBRE_BASE" "$LUGAR_BIB" "$BIBLIO_ARG"
codigo=$?
if (( codigo == SALIDA_AVISOS )); then
    aviso "el canónico del libro tiene avisos: la salida se genera igual"
elif (( codigo != SALIDA_OK )); then
    morir "No se pudo ensamblar el canónico del libro: la salida Thoth no se genera"
fi
[[ -f "$CANONICO" ]]   || morir "No está el canónico del libro: jats/c-libro-$NOMBRE_BASE.xml"
[[ -f "$MANIFIESTO" ]] || morir "No está el manifiesto del libro: tmp/manifiesto-libro-$NOMBRE_BASE.xml"

# --- 6. LA BIBLIOGRAFÍA DE PANTALLA, SI EL LIBRO TIENE CITAS ---
# SIN PASADA NO SE MUERE ACÁ: «verificar» FRENA Y DICE QUÉ PIEZAS LAS TIENEN
PARAM_CITAS=()
if grep -q '<biblioref' "$CANONICO"; then
    paso "buscando la bibliografía de pantalla"
    DIR_CITAS=""
    for d in "$DIR_PROYECTO/tmp/bib/epub-libro" "$DIR_PROYECTO/tmp/bib/html-libro-$NOMBRE_BASE"; do
        [[ -f "$d/citas.html" ]] || continue
        # LA MÁS RECIENTE DE LAS DOS PASADAS
        if [[ -z "$DIR_CITAS" || "$d/citas.html" -nt "$DIR_CITAS/citas.html" ]]; then
            DIR_CITAS="$d"
        fi
    done
    if [[ -n "$DIR_CITAS" ]]; then
        # EL ESTILO Y EL .bib, COMO LOS DEJÓ preparar_citas_libro.sh EN LA PASADA
        ESTILO="$(sed -n 's/^\\def\\estandar{\([^}]*\)}.*/\1/p' "$DIR_CITAS/citas-proyecto.tex" 2>/dev/null | head -n 1)"
        BIB_PASADA="$(sed -n 's/^\\addbibresource{\([^}]*\)}.*/\1/p' "$DIR_CITAS/citas.tex" 2>/dev/null | head -n 1)"
        BIB_PROYECTO="$(sed -n 's/^\\def\\gbarchivobib{\([^}]*\)}.*/\1/p' "$DIR_CITAS/citas-proyecto.tex" 2>/dev/null | head -n 1)"
        [[ -n "$ESTILO" && -n "$BIB_PASADA" && -n "$BIB_PROYECTO" ]] \
            || morir "La pasada de citas de ${DIR_CITAS#$DIR_PROYECTO/} está incompleta: genere de nuevo el EPUB o el HTML del libro"
        # LA COPIA DEL .bib DE LA PASADA TIENE QUE SER EL .bib DE HOY: SI NO,
        # EL TEXTO DE LAS REFERENCIAS SERÍA EL DE ANTES DEL CAMBIO
        if ! cmp -s "$DIR_CITAS/$BIB_PASADA" "$DIR_PROYECTO/${BIB_PROYECTO#./}"; then
            morir "La bibliografía (${BIB_PROYECTO#./}) cambió después de la pasada de citas de ${DIR_CITAS#$DIR_PROYECTO/}: genere de nuevo el EPUB o el HTML del libro"
        fi
        PARAM_CITAS=(bib_dir="$DIR_CITAS" estilo_cita="$ESTILO")
        ok "referencias de ${DIR_CITAS#$DIR_PROYECTO/}/citas.html (estilo $ESTILO)"
    fi
fi

# --- 6b. LO QUE FRENA Y LO QUE AVISA ---
paso "verificando el libro y sus piezas"
# LOS MENSAJES DE java VAN APARTE: EN LOS DATOS SOLO LO QUE ESCRIBE LA HOJA
errores_saxon="$DIR_PROYECTO/tmp/thoth-libro-verificar.err"
datos=$(timeout "$TIEMPO_SAXON" java -jar "$RUTA_SAXON" -s:"$CANONICO" -xsl:"$XSL" -it:verificar \
          manifiesto="file://$MANIFIESTO" "${PARAM_CITAS[@]}" 2>"$errores_saxon")
if (( $? != 0 )); then
    mostrar_cola "$(cat "$errores_saxon")"
    rm -f "$errores_saxon"
    morir "No se pudo leer el canónico del libro con libro-a-thoth.xsl"
fi
rm -f "$errores_saxon"
# SAXON ANTEPONE LA DECLARACIÓN XML DEL DOCUMENTO PRINCIPAL. EL MENSAJE ES
# EL ÚLTIMO CAMPO: SE LEE ENTERO AUNQUE TRAIGA ESPACIOS
datos="$(sed 's/^<?xml[^>]*?>//' <<< "$datos")"

frenos=()
while IFS=$'\t' read -r clase mensaje; do
    case "$clase" in
        freno) frenos+=("$mensaje") ;;
        aviso) aviso "$mensaje" ;;
    esac
done <<< "$datos"
IFS=$'\t' read -r _ TITULO PIEZAS CONTRIBUCIONES < <(grep $'^libro\t' <<< "$datos")

if (( ${#frenos[@]} > 0 )); then
    printf '%s\n' "${frenos[@]}" | sed 's/^/     /'
    morir "${#frenos[@]} problema(s): corregí los metadatos del libro o de esas piezas"
fi
ok "«$TITULO»: ${PIEZAS:-0} pieza(s), ${CONTRIBUCIONES:-0} contribución(es)"

# --- 7. EL JSON ---
paso "escribiendo el JSON para Thoth"
mkdir -p "$DIR_SALIDA" || morir "No se pudo crear $DIR_SALIDA"
crudo="$DIR_SALIDA/.thoth-l-$NOMBRE_BASE.json.crudo"
temporal="$DIR_SALIDA/.thoth-l-$NOMBRE_BASE.json.tmp"
# jsonGeneratedAt: LA HORA DE LA CORRIDA EN UTC, COMO EL EXPORTADOR DE THOTH
generado="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
salida=$(timeout "$TIEMPO_SAXON" java -jar "$RUTA_SAXON" \
            -s:"$CANONICO" -xsl:"$XSL" -o:"$crudo" \
            manifiesto="file://$MANIFIESTO" generado="$generado" "${PARAM_CITAS[@]}" 2>&1)
if (( $? != 0 )) || [[ ! -s "$crudo" ]]; then
    rm -f "$crudo"
    mostrar_cola "$salida"
    morir "La transformación libro-a-thoth.xsl falló: la salida no se genera"
fi
# xml-to-json() CONSERVA EL ORDEN DE LAS CLAVES PERO INDENTA A SU MODO Y
# ESCAPA LA BARRA (\/). python3 LO REESCRIBE LEGIBLE, CON EL MISMO ORDEN Y
# SIN ESCAPAR LO QUE NO ES ASCII; SI NO ES JSON, FALLA ACÁ
if ! salida=$(python3 -m json.tool --indent 2 --no-ensure-ascii "$crudo" "$temporal" 2>&1); then
    rm -f "$temporal"
    mostrar_cola "$salida"
    morir "La hoja escribió algo que no es JSON: queda en salidas/thoth/$(basename "$crudo") para revisarlo"
fi
rm -f "$crudo"
mv -f "$temporal" "$SALIDA" || morir "No se pudo escribir $SALIDA"
ok "salidas/thoth/thoth-l-$NOMBRE_BASE.json ($(du -h "$SALIDA" | cut -f1)), generado $generado"

# --- 8. LA RELECTURA ---
paso "releyendo el JSON con json-doc()"
# LOS MENSAJES DE java VAN APARTE, COMO EN «verificar»: EN LOS DATOS SOLO LO
# QUE ESCRIBE LA HOJA
errores_saxon="$DIR_PROYECTO/tmp/thoth-libro-comprobar.err"
diferencias=$(timeout "$TIEMPO_SAXON" java -jar "$RUTA_SAXON" -s:"$CANONICO" -xsl:"$XSL" -it:comprobar \
                manifiesto="file://$MANIFIESTO" json="file://$SALIDA" "${PARAM_CITAS[@]}" 2>"$errores_saxon")
if (( $? != 0 )); then
    mostrar_cola "$(cat "$errores_saxon")"
    rm -f "$errores_saxon"
    aviso "Saxon no pudo releer el JSON: revisalo antes de entregarlo"
else
    rm -f "$errores_saxon"
    diferencias="$(sed 's/^<?xml[^>]*?>//' <<< "$diferencias" | sed '/^$/d')"
    if [[ -z "$diferencias" ]]; then
        ok "el JSON coincide con el canónico"
    else
        cut -f2- <<< "$diferencias" | sed 's/^/     /'
        aviso "el JSON no coincide con el canónico: revisalo antes de entregarlo"
    fi
fi

terminar
