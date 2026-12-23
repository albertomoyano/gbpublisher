#!/bin/bash
# Poner al día la copia de un proyecto con su repositorio de GitHub — gbpublisher
# ============================================================================
# Vive en /usr/share/gbpublisher/engine/ y viaja en el .deb. Es
# infraestructura: no se personaliza y no se copia a ~/.gbpublisher (SC-11).
#
# ES PARA UNA PERSONA CON VARIAS COMPUTADORAS. Lo que entrega un colaborador va
# por trabajo_compartido.sh (SC-122).
#
# USO
#   sincronizar_proyecto.sh revisar   <raiz> <resultado.tsv> <commits | ->
#   sincronizar_proyecto.sh aplicar   <raiz> <resultado.tsv> <decisiones.tsv> <carpeta_resguardo>
#   sincronizar_proyecto.sh comparar  <raiz> <archivo>
#   sincronizar_proyecto.sh pendiente <raiz>
#
# revisar NO CAMBIA NADA DE LA CARPETA. aplicar DEJA LA CARPETA CON LO DE LOS
# DOS EQUIPOS:
#   cambió solo en GitHub           se trae
#   cambió solo acá                 se conserva, commiteado o no
#   cambió en los dos, igual        no hay nada que hacer
#   cambió en los dos, distinto     lo decide la persona, archivo por archivo
#   cambió en los dos y se genera   queda el de GitHub (ver es_generado)
# LO QUE QUEDA DESCARTADO SE COPIA ANTES A LA CARPETA DE RESGUARDO.
#
# LO LANZA FSincronizar CON Exec, SIN TERMINAL: nada espera respuestas.
#
# CÓDIGOS: los de comun.sh
#   0  hecho (en revisar, el estado va en resultado.tsv)
#   3  en aplicar: falta decidir un archivo. No se cambió nada
#   1  no se pudo
# ============================================================================

set -uo pipefail

DIR_ENGINE="$(dirname "$(readlink -f "$0")")"
if ! source "$DIR_ENGINE/comun.sh"; then
    echo "No se pudo cargar $DIR_ENGINE/comun.sh" >&2
    exit 1
fi

RAMA="main"
REMOTO="refs/remotes/origin/$RAMA"

# SIN PREGUNTAS. ServerAlive: SI LA RED SE CORTA, TERMINA CON ERROR EN UN MINUTO
export GIT_TERMINAL_PROMPT=0
export GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new -o ServerAliveInterval=15 -o ServerAliveCountMax=4"
# LOS MENSAJES DE git, EN INGLÉS: ACÁ SE LEEN
export LC_MESSAGES=C
unset LC_ALL

# ----------------------------------------------------------------------------
# es_automatico <ruta>: LO ESCRIBE LA APLICACIÓN SIN QUE NADIE TRABAJE (ABRIR Y
# VALIDAR YA TOCAN tmp/). SOLO, NO ES TRABAJO SIN EMPUJAR
# es_generado <ruta>: LO QUE SALE DE LOS FUENTES. SI CAMBIÓ EN LOS DOS EQUIPOS
# NO SE PREGUNTA: SE VUELVE A GENERAR, Y UN CANÓNICO QUE NO CORRESPONDE A SU .md
# LO DETECTA vigencia_canonico POR LA HUELLA
# ----------------------------------------------------------------------------
es_automatico() {
    case "$1" in tmp/*|log/*|.estado-proyecto.json|.github-ids.json) return 0 ;; esac
    return 1
}
es_generado() {
    es_automatico "$1" && return 0
    case "$1" in jats/*|latex/*|salidas/*|docs/*) return 0 ;; esac
    return 1
}

exigir_repo() {
    cd "$1" 2>/dev/null || morir "No existe la carpeta: $1"
    [[ -d .git ]] || morir "La carpeta no tiene un repositorio: $1"
    DIR_GIT="$(git rev-parse --absolute-git-dir)" || morir "No se pudo leer el repositorio de $1"
}

# ----------------------------------------------------------------------------
# leer_cambios <nombre_del_array> <arbol_a> <arbol_b>
# RUTA → «modo sha» EN B. UN BORRADO ES MODO 000000
# ----------------------------------------------------------------------------
leer_cambios() {
    local -n destino="$1"
    local datos ruta modo_a modo_b sha_a sha_b estado
    while IFS= read -r -d '' datos && IFS= read -r -d '' ruta; do
        read -r modo_a modo_b sha_a sha_b estado <<< "$datos"
        destino["$ruta"]="$modo_b $sha_b"
    done < <(git diff-tree -r -z --no-renames "$2" "$3")
}

# ----------------------------------------------------------------------------
# clasificar: COMPARA LOS TRES LADOS (LA ÚLTIMA VERSIÓN COMÚN, ESTA CARPETA
# TAL COMO ESTÁ EN EL DISCO Y GitHub). LLENA:
#   LOCAL, NUBE   lo que cambió cada uno desde la versión común
#   TOMAR         solo cambió GitHub
#   GENERADOS     cambió en los dos y se genera: queda el de GitHub
#   CONFLICTOS    cambió en los dos, distinto: hay que decidir
# LA FOTO DEL DISCO SE HACE EN UN ÍNDICE APARTE: NO MUEVE EL DE LA PERSONA
# ----------------------------------------------------------------------------
declare -A LOCAL=() NUBE=()
TOMAR=(); GENERADOS=(); CONFLICTOS=()
clasificar() {
    local indice="$DIR_GIT/gbp-indice-foto" foto ruta
    trap 'rm -f "$DIR_GIT"/gbp-indice-*' EXIT
    cp -f "$DIR_GIT/index" "$indice" 2>/dev/null || rm -f "$indice"
    GIT_INDEX_FILE="$indice" git add -A 2>/dev/null || morir "No se pudieron leer los archivos de la carpeta"
    foto="$(GIT_INDEX_FILE="$indice" git write-tree)" || morir "No se pudieron leer los archivos de la carpeta"
    leer_cambios LOCAL "$BASE" "$foto"
    leer_cambios NUBE "$BASE" "$REMOTO"
    while IFS= read -r -d '' ruta; do
        [[ -n "$ruta" ]] || continue
        if [[ -z "${LOCAL[$ruta]:-}" ]]; then TOMAR+=("$ruta")
        elif [[ "${LOCAL[$ruta]}" == "${NUBE[$ruta]}" ]]; then :
        elif es_generado "$ruta"; then GENERADOS+=("$ruta")
        else CONFLICTOS+=("$ruta"); fi
    done < <(printf '%s\0' "${!NUBE[@]}" | sort -z)
}

# SI NO TIENEN UNA VERSIÓN COMÚN NO SE PUEDE COMPARAR
buscar_base() {
    git rev-parse -q --verify HEAD >/dev/null || return 1
    BASE="$(git merge-base HEAD "$REMOTO" 2>/dev/null)"
}

# ----------------------------------------------------------------------------
# revisar <raiz> <resultado.tsv> <commits | ->
# commits = LOS QUE LA BASE SABE QUE EMPUJARON LOS OTROS EQUIPOS, CON COMAS
# RESULTADO (TSV):
#   estado     sin_remoto | sin_conexion | ajeno | trabado | al_dia | atrasado
#   falta      SHA                    uno de esos commits no está acá
#   ultimo     FECHA  ASUNTO          lo último de GitHub
#   cambio     RUTA                   lo que se va a traer, sin los generados
#   generados  N
#   conflicto  RUTA  ACÁ  GITHUB      ACÁ y GITHUB: la fecha, o «borrado»
#   conserva   N                      lo que cambió solo acá
#   detalle    TEXTO                  por qué no se pudo
# ----------------------------------------------------------------------------
cmd_revisar() {
    local raiz="$1" salida="$2" conocidos="$3" sha error ruta n
    local -a ajenos
    exigir_repo "$raiz"
    : > "$salida" || morir "No se pudo escribir $salida"
    anotar() { local IFS=$'\t'; printf '%s\n' "$*" >> "$salida"; }

    # --- 1. LO QUE NO DEPENDE DE LA RED ---
    if ! git config --get remote.origin.url >/dev/null; then anotar estado sin_remoto; terminar; fi
    if [[ -e "$DIR_GIT/MERGE_HEAD" || -d "$DIR_GIT/rebase-merge" || -d "$DIR_GIT/rebase-apply" ]]; then
        anotar estado trabado; terminar
    fi
    if [[ "$conocidos" != "-" ]]; then
        for sha in ${conocidos//,/ }; do
            git merge-base --is-ancestor "$sha" HEAD 2>/dev/null || anotar falta "$sha"
        done
    fi

    # --- 2. GitHub ---
    # insteadOf SOLO PARA ESTA LECTURA: UN REMOTO https PEDIRÍA UNA CONTRASEÑA.
    # NO CORRIGE EL REMOTO: DE ESO AVISA empujar_remoto.sh
    paso "Consultando GitHub"
    if ! error="$(git -c url.git@github.com:.insteadOf=https://github.com/ fetch -q origin 2>&1 </dev/null)"; then
        anotar estado sin_conexion
        case "$error" in
            *"ermission denied"*) anotar detalle "GitHub no reconoce la clave SSH de este equipo." ;;
            *"not found"*) anotar detalle "En GitHub no está el repositorio de este proyecto, o esta cuenta no tiene acceso." ;;
            *) anotar detalle "No hay conexión con GitHub." ;;
        esac
        printf '%s\n' "$error" >&2
        terminar
    fi
    if ! git rev-parse -q --verify "$REMOTO" >/dev/null; then anotar estado al_dia; terminar; fi
    if ! buscar_base; then anotar estado ajeno; terminar; fi

    # --- 3. ¿HAY ALGO NUEVO? ---
    # COMO empujar_remoto.sh: LOS COMMITS DEL ACTION, QUE SOLO TOCAN
    # .github-ids.json, NO CUENTAN
    mapfile -t -d '' ajenos < <(git log -z -m --format= --name-only "$BASE..$REMOTO" | sort -zu)
    n=0
    for ruta in "${ajenos[@]}"; do
        ruta="${ruta#$'\n'}"
        [[ -z "$ruta" || "$ruta" == ".github-ids.json" ]] || n=$((n + 1))
    done
    if (( n == 0 )); then anotar estado al_dia; ok "No hay nada más nuevo en GitHub"; terminar; fi

    # --- 4. QUÉ CAMBIÓ CADA UNO ---
    paso "Comparando"
    clasificar
    anotar estado atrasado
    anotar ultimo "$(git log -1 --format=%cd --date=format:'%d/%m/%Y %H:%M' "$REMOTO")" "$(git log -1 --format=%s "$REMOTO" | tr '\t' ' ')"
    n=${#GENERADOS[@]}
    for ruta in "${TOMAR[@]}"; do
        if es_generado "$ruta"; then n=$((n + 1)); else anotar cambio "$ruta"; fi
    done
    anotar generados "$n"
    for ruta in "${CONFLICTOS[@]}"; do
        anotar conflicto "$ruta" "$(fecha_aca "$ruta")" "$(fecha_github "$ruta")"
    done
    n=0
    for ruta in "${!LOCAL[@]}"; do
        [[ -n "${NUBE[$ruta]:-}" ]] || es_automatico "$ruta" || n=$((n + 1))
    done
    anotar conserva "$n"
    terminar
}

fecha_aca() {
    [[ "${LOCAL[$1]}" == "000000 "* ]] && { echo "borrado"; return; }
    date -r "$1" '+%d/%m/%Y %H:%M'
}
fecha_github() {
    [[ "${NUBE[$1]}" == "000000 "* ]] && { echo "borrado"; return; }
    git log -1 --format=%cd --date=format:'%d/%m/%Y %H:%M' "$REMOTO" -- "$1"
}

# ----------------------------------------------------------------------------
# aplicar <raiz> <resultado.tsv> <decisiones.tsv> <carpeta_resguardo>
# decisiones: UNA LÍNEA POR ARCHIVO EN CONFLICTO, «aca | github» TAB RUTA
# TODO LO QUE PUEDE FALLAR VA ANTES DE TOCAR EL PRIMER ARCHIVO. EL HEAD SE MUEVE
# AL FINAL: SI SE CORTA A LA MITAD, LA PRÓXIMA VEZ LO YA ESCRITO ES IGUAL EN LOS
# DOS LADOS Y SE SIGUE DESDE AHÍ
# RESULTADO (TSV): resguardo N · commit SHA
# ----------------------------------------------------------------------------
cmd_aplicar() {
    local raiz="$1" salida="$2" archivo="$3" resguardo="${4%/}" quien ruta nuevo guardados=0
    local -A decision=()
    local -a tomar borrar=() escribir=()
    exigir_repo "$raiz"
    : > "$salida" || morir "No se pudo escribir $salida"
    git rev-parse -q --verify "$REMOTO" >/dev/null && buscar_base || morir "No hay con qué comparar la carpeta"
    [[ -r "$archivo" ]] || morir "No se pudieron leer las decisiones: $archivo"
    while IFS=$'\t' read -r quien ruta; do
        [[ "$quien" == "aca" || "$quien" == "github" ]] && decision["$ruta"]="$quien"
    done < "$archivo"

    # --- 1. TODO TIENE QUE ESTAR DECIDIDO ---
    # SE COMPARA DE NUEVO: ENTRE LA PREGUNTA Y LA RESPUESTA EL DISCO PUDO CAMBIAR
    paso "Comparando"
    clasificar
    for ruta in "${CONFLICTOS[@]}"; do
        if [[ -z "${decision[$ruta]:-}" ]]; then
            aviso "Falta decidir cuál queda: $ruta"
            exit "$SALIDA_AVISOS"
        fi
    done
    tomar=("${TOMAR[@]}" "${GENERADOS[@]}")
    for ruta in "${CONFLICTOS[@]}"; do [[ "${decision[$ruta]}" == "github" ]] && tomar+=("$ruta"); done

    # --- 2. NINGÚN ARCHIVO DE ACÁ QUEDA DEBAJO DE UNA CARPETA QUE LLEGA, NI AL REVÉS ---
    for ruta in "${tomar[@]}"; do
        if [[ "${NUBE[$ruta]}" == "000000 "* ]]; then borrar+=("$ruta"); continue; fi
        escribir+=("$ruta")
        [[ -d "$ruta" && ! -L "$ruta" ]] && morir "En GitHub «$ruta» es un archivo y acá es una carpeta. No se cambió nada"
        quien="$ruta"
        while [[ "$quien" == */* ]]; do
            quien="${quien%/*}"
            [[ -e "$quien" && ! -d "$quien" ]] && morir "En GitHub «$quien» es una carpeta y acá es un archivo. No se cambió nada"
        done
    done

    # --- 3. EL COMMIT QUE QUEDA ---
    preparar_union
    nuevo="$UNION"

    # --- 4. RESGUARDO DE LO QUE SE DESCARTA ---
    # LOS AUTOMÁTICOS NO: LOS REESCRIBE LA PRÓXIMA APERTURA
    for ruta in "${GENERADOS[@]}" "${CONFLICTOS[@]}"; do
        es_automatico "$ruta" && continue
        if [[ "${decision[$ruta]:-github}" == "aca" ]]; then
            [[ "${NUBE[$ruta]}" == "000000 "* ]] && continue
            mkdir -p "$(dirname "$resguardo/github/$ruta")" \
                && git cat-file blob "${NUBE[$ruta]#* }" > "$resguardo/github/$ruta" \
                || morir "No se pudo resguardar $ruta. No se cambió nada"
        else
            [[ "${LOCAL[$ruta]}" == "000000 "* ]] && continue
            mkdir -p "$(dirname "$resguardo/este-equipo/$ruta")" \
                && cp -Pp -- "$ruta" "$resguardo/este-equipo/$ruta" \
                || morir "No se pudo resguardar $ruta. No se cambió nada"
        fi
        guardados=$((guardados + 1))
    done

    # --- 5. LOS ARCHIVOS ---
    paso "Actualizando los archivos"
    for ruta in "${borrar[@]}"; do
        rm -f -- "$ruta" || morir "No se pudo borrar $ruta"
    done
    if (( ${#escribir[@]} > 0 )); then
        GIT_INDEX_FILE="$DIR_GIT/gbp-indice-nube" git read-tree "$REMOTO" \
            && printf '%s\0' "${escribir[@]}" \
                | GIT_INDEX_FILE="$DIR_GIT/gbp-indice-nube" git checkout-index -f -z --stdin \
            || morir "No se pudieron escribir todos los archivos. Vuelva a abrir el proyecto para terminar"
    fi

    # --- 6. LA HISTORIA ---
    # --mixed: MUEVE HEAD Y EL ÍNDICE, NO TOCA NINGÚN ARCHIVO
    git reset -q --mixed "$nuevo" || morir "No se pudo cerrar la actualización. Vuelva a abrir el proyecto para terminar"
    printf 'resguardo\t%s\ncommit\t%s\n' "$guardados" "$nuevo" >> "$salida"
    ok "Al día con GitHub"
    terminar
}

# ----------------------------------------------------------------------------
# preparar_union: DEJA EN UNION EL COMMIT DESPUÉS DE ACTUALIZAR. SIN COMMITS SIN
# EMPUJAR ES EL DE GitHub. SI LOS HAY SE CONSERVAN, CON SU AUTOR (SC-122): UN
# COMMIT DE DOS PADRES CON LO QUE CORRESPONDE A CADA ARCHIVO. LO QUE NO ESTÁ
# COMMITEADO SIGUE SIN COMMITEAR
# ----------------------------------------------------------------------------
preparar_union() {
    local ruta arbol indice="$DIR_GIT/gbp-indice-union"
    local -A cabeza=()
    if [[ "$BASE" == "$(git rev-parse HEAD)" ]]; then UNION="$(git rev-parse "$REMOTO")"; return; fi
    leer_cambios cabeza "$BASE" HEAD
    GIT_INDEX_FILE="$indice" git read-tree "$REMOTO" || morir "No se pudo preparar la unión"
    for ruta in "${!cabeza[@]}"; do
        if [[ -n "${NUBE[$ruta]:-}" && "${decision[$ruta]:-github}" == "github" ]]; then continue; fi
        printf '%s\t%s\0' "${cabeza[$ruta]}" "$ruta"
    done | GIT_INDEX_FILE="$indice" git update-index -z --replace --index-info || morir "No se pudo preparar la unión"
    arbol="$(GIT_INDEX_FILE="$indice" git write-tree)" || morir "No se pudo preparar la unión"
    UNION="$(git commit-tree "$arbol" -p HEAD -p "$REMOTO" -m "Unión del trabajo de dos equipos")" \
        || morir "No se pudo unir con lo de GitHub. No se cambió nada"
}

# ----------------------------------------------------------------------------
# comparar <raiz> <archivo>: LA DIFERENCIA PALABRA POR PALABRA ENTRE GitHub Y EL
# DISCO, EN LA FORMA porcelain DE git: «-» SOLO EN GitHub, «+» SOLO ACÁ, « » EN
# LOS DOS, «~» FIN DE LÍNEA
# ----------------------------------------------------------------------------
cmd_comparar() {
    exigir_repo "$1"
    git --no-pager diff --no-color --no-ext-diff -U1 --word-diff=porcelain "$REMOTO" -- "$2" | sed '1,/^+++ /d'
    terminar
}

# ----------------------------------------------------------------------------
# pendiente <raiz>: ¿HAY TRABAJO SIN EMPUJAR? NO USA LA RED. IMPRIME UNA LÍNEA:
#   sin_remoto | nada | pendiente
# ----------------------------------------------------------------------------
cmd_pendiente() {
    local linea
    cd "$1" 2>/dev/null || morir "No existe la carpeta: $1"
    if [[ ! -d .git ]] || ! git config --get remote.origin.url >/dev/null; then echo sin_remoto; exit "$SALIDA_OK"; fi
    # COMMITS QUE GitHub NO TIENE. SIN $REMOTO NUNCA SE EMPUJÓ
    if git rev-parse -q --verify HEAD >/dev/null; then
        if ! git rev-parse -q --verify "$REMOTO" >/dev/null \
            || [[ -n "$(git rev-list -1 HEAD --not "$REMOTO")" ]]; then
            echo pendiente; exit "$SALIDA_OK"
        fi
    fi
    while IFS= read -r -d '' linea; do
        es_automatico "${linea:3}" && continue
        echo pendiente; exit "$SALIDA_OK"
    done < <(git status --porcelain -z -uall --no-renames)
    echo nada
    exit "$SALIDA_OK"
}

# ============================================================================
# ORQUESTACIÓN
# ============================================================================
(( $# >= 1 )) || morir "Uso: $(basename "$0") <subcomando> …"
SUB="$1"; shift
requerir_comandos git ssh
case "$SUB:$#" in
    revisar:3)    cmd_revisar "$@" ;;
    aplicar:4)    cmd_aplicar "$@" ;;
    comparar:2)   cmd_comparar "$@" ;;
    pendiente:1)  cmd_pendiente "$@" ;;
    *)            morir "Subcomando o cantidad de argumentos inválidos: $SUB ($#)" ;;
esac
