#!/bin/bash
# Trabajo compartido de un proyecto: el lado git — gbpublisher
# ============================================================================
# Vive en /usr/share/gbpublisher/engine/ y viaja en el .deb. Es
# infraestructura: no se personaliza y no se copia a ~/.gbpublisher (SC-11).
#
# SC-122. El titular (A) empuja y aprueba por pieza; el colaborador (B) trae
# del repositorio de A con una clave de despliegue de solo lectura y entrega
# un paquete de git (bundle) que viaja por la base. Este script hace TODO lo
# que toca git; Gambas lee y escribe la base, arma las listas de entrada y
# lee la tabla de resultado (SC-13, criterio 2). No toca la base.
#
# LO LANZA FTrabajoCompartido CON Exec EN SEGUNDO PLANO, NO LA LANZADORA:
# el primer clon de B ocurre sin proyecto abierto, y por lo tanto sin la
# terminal del proyecto. Nada espera respuestas: ssh corre con BatchMode y
# git con GIT_TERMINAL_PROMPT=0.
#
# USO
#   trabajo_compartido.sh clave     <archivo_clave>
#   trabajo_compartido.sh clonar    <url> <carpeta> <archivo_clave> <nombre> <email>
#   trabajo_compartido.sh traer     <raiz> <piezas.txt> <modo> <resultado.tsv>
#   trabajo_compartido.sh entregar  <raiz> <piezas.txt> <paquete> <resultado.tsv>
#   trabajo_compartido.sh importar  <raiz> <paquete> <id> <email_autor> <piezas.txt> <resultado.tsv>
#   trabajo_compartido.sh aceptar   <raiz> <id> <autor> <archivos.txt> <nota.txt> <md_principal>
#   trabajo_compartido.sh descartar <raiz> <id>
#   trabajo_compartido.sh diferencias <raiz> <id> <archivos.txt>
#
#   piezas.txt     una ruta por línea, relativa a la raíz (articulos/a-01-X.md):
#                  las piezas asignadas a ESE colaborador (etapa_pieza)
#   modo           revisar | conservar | remoto (ver «traer»)
#   archivos.txt   las rutas aceptadas (o las que se quieren comparar), una
#                  por línea (puede estar vacío)
#   nota.txt       el texto que se agrega al final del .md principal, o «-»
#   autor          «Nombre <email>» del colaborador, para --author
#
# LO QUE ES DE UNA PIEZA
#   La pieza (.md asignado), los cuadros que nombra (::: {.cuadro #tbl-x} →
#   cuadros/tbl-x.md, SC-66), las imágenes que referencia (](media/…), SC-32)
#   y, si una imagen sale de un gráfico, su fuente y su salida HTML
#   (media/fig-x.png → graficos/fig-x.md y media/fig-x.html, SC-69). Nada
#   más viaja: los demás derivados quedan en cada copia.
#
# QUIÉN TOCÓ UNA PIEZA
#   Por el autor de los commits. Una pieza «cambió por otro» si entre la base
#   y la versión nueva hay un commit que la toca con un autor distinto del
#   colaborador. Lo que el titular aceptó de B lleva a B como autor
#   (--author): no cuenta como cambio ajeno ni en un lado ni en el otro.
#
# LO QUE B PISÓ A SABIENDAS («LA MÍA» AL TRAER)
#   Al traer, la base avanza y pasa a incluir el cambio del titular; si B deja
#   su versión, la entrega siguiente lo deshace y mirando desde la base nueva
#   nadie más tocó la pieza. Por eso «traer conservar» anota en
#   .git/gbp-pisados.tsv el archivo y la base ANTERIOR, la entrega lo lleva en
#   el mensaje del commit («Gbp-Pisa: SHA RUTA») e «importar» mira desde ahí.
#
# REFERENCIAS PROPIAS
#   refs/gbp/base             (B) el remoto sobre el que trabaja B: el último
#                             traído. B NUNCA commitea en su rama: HEAD = base
#   refs/gbp/entrega          (B) el commit de la última entrega (fuera de HEAD)
#   refs/gbp/entregas/<id>    (A) una entrega importada, hasta resolverla
#
# CÓDIGOS: los de comun.sh
#   0  hecho
#   3  hecho con avisos, o (traer revisar / entregar) hay algo que decidir:
#      el detalle está en el resultado
#   1  no se pudo
# ============================================================================

set -uo pipefail

DIR_ENGINE="$(dirname "$(readlink -f "$0")")"
if ! source "$DIR_ENGINE/comun.sh"; then
    echo "No se pudo cargar $DIR_ENGINE/comun.sh" >&2
    exit 1
fi

# --- 1. CONFIGURACIÓN ---
export GIT_TERMINAL_PROMPT=0
RAMA="main"
REF_BASE="refs/gbp/base"
REF_ENTREGA="refs/gbp/entrega"
PREFIJO_ENTREGAS="refs/gbp/entregas"
PISADOS=".git/gbp-pisados.tsv"
MARCA_PISA="Gbp-Pisa: "
TAB=$'\t'

# ============================================================================
# FUNCIONES
# ============================================================================

# ----------------------------------------------------------------------------
# leer_lista <archivo>: imprime las líneas no vacías, sin \r, sin «./» inicial
# ----------------------------------------------------------------------------
leer_lista() {
    [[ -f "$1" ]] || return 0
    sed -e 's/\r$//' -e 's#^\./##' -e '/^[[:space:]]*$/d' "$1"
}

# ----------------------------------------------------------------------------
# referencias_de <texto en stdin>: los archivos que una pieza arrastra
# (cuadros, imágenes y fuentes de gráficos), uno por línea, sin repetir.
# $1 = comando para saber si una ruta existe en la versión que se mira
# ----------------------------------------------------------------------------
referencias_de() {
    local existe="$1" texto img nombre
    texto="$(cat)"
    {
        # CUADROS: LA LÍNEA DE APERTURA DEL DIV QUE LO NOMBRA (SC-66)
        printf '%s\n' "$texto" | grep -E '^:::.*\.cuadro' | grep -oE '#tbl-[A-Za-z0-9-]+' \
            | sed -e 's/^#//' -e 's#^#cuadros/#' -e 's/$/.md/'
        # IMÁGENES: EL DESTINO DE UN ![…](media/…) (SC-32). SE CORTA EN «)»,
        # ESPACIO O «"» (UN TÍTULO ENTRE COMILLAS DESPUÉS DE LA RUTA)
        printf '%s\n' "$texto" | grep -oE '\]\(media/[^) "]+' | sed 's/^](//' | while read -r img; do
            echo "$img"
            # UN GRÁFICO (SC-69): media/fig-x.png ARRASTRA SU FUENTE
            # graficos/fig-x.md Y SU OTRA SALIDA media/fig-x.html, QUE ES LA
            # QUE USA EL HTML: SIN ELLA EL TITULAR TENDRÍA EL PNG NUEVO Y EL
            # HTML VIEJO HASTA REGENERAR EL GRÁFICO
            nombre="$(basename "$img")"; nombre="${nombre%.*}"
            if [[ "$nombre" == fig-* ]] && $existe "graficos/$nombre.md"; then
                echo "graficos/$nombre.md"
                $existe "media/$nombre.html" && echo "media/$nombre.html"
            fi
        done
    } | sort -u
}

existe_en_arbol() { [[ -f "$1" ]]; }

# ----------------------------------------------------------------------------
# archivos_propios <piezas.txt>: en la copia de trabajo, las piezas y todo lo
# que arrastran. Solo las que existen
# ----------------------------------------------------------------------------
archivos_propios() {
    local pieza
    {
        while read -r pieza; do
            [[ -f "$pieza" ]] || continue
            echo "$pieza"
            referencias_de existe_en_arbol < "$pieza"
        done < <(leer_lista "$1")
    } | sort -u | while read -r f; do [[ -f "$f" ]] && echo "$f"; done
}

# ----------------------------------------------------------------------------
# cambiados_por_otro <desde> <hasta> <email> <rutas…>: las rutas que algún
# commit de desde..hasta tocó con un autor distinto de <email>
# ----------------------------------------------------------------------------
cambiados_por_otro() {
    local desde="$1" hasta="$2" email="$3" ruta autores
    shift 3
    for ruta in "$@"; do
        autores="$(git log --format='%ae' "$desde..$hasta" -- "$ruta" 2>/dev/null | sort -u)"
        [[ -z "$autores" ]] && continue
        if printf '%s\n' "$autores" | grep -qvxF "$email"; then
            echo "$ruta"
        fi
    done
}

# ----------------------------------------------------------------------------
# base_pisada <ruta>: la base anterior anotada para esa ruta, o nada
# ----------------------------------------------------------------------------
base_pisada() {
    [[ -f "$PISADOS" ]] || return 0
    awk -F'\t' -v r="$1" '$2 == r { print $1; exit }' "$PISADOS"
}

# ----------------------------------------------------------------------------
# olvidar_pisado <ruta>: borra la anotación de esa ruta
# ----------------------------------------------------------------------------
olvidar_pisado() {
    [[ -f "$PISADOS" ]] || return 0
    awk -F'\t' -v r="$1" '$2 != r' "$PISADOS" > "$PISADOS.nuevo" && mv "$PISADOS.nuevo" "$PISADOS" \
        || morir "No se pudo actualizar $PISADOS"
}

# ----------------------------------------------------------------------------
# lo_ultimo_es_de_otro <desde> <hasta> <email> <ruta>: verdadero si el último
# commit de desde..hasta que tocó la ruta no es de <email>. Si es de <email>,
# el titular aceptó su versión después: lo pisado ya está decidido
# ----------------------------------------------------------------------------
lo_ultimo_es_de_otro() {
    local autor
    autor="$(git log -1 --format='%ae' "$1..$2" -- "$4" 2>/dev/null)"
    [[ -n "$autor" && "$autor" != "$3" ]]
}

# ----------------------------------------------------------------------------
# ya_incluye <desde> <entrega> <ruta>: verdadero si la entrega ya contiene
# todo lo que cambió el titular (HEAD) desde <desde>: el mismo archivo, o un
# texto que al juntarlo con el del titular queda igual. Ante la duda (se
# superponen, es una imagen, no se puede leer) responde que no
# ----------------------------------------------------------------------------
ya_incluye() {
    local desde="$1" entrega="$2" ruta="$3" dir rc=1
    git cat-file -e "HEAD:$ruta" 2>/dev/null || return 1
    [[ "$(git rev-parse "HEAD:$ruta")" == "$(git rev-parse "$entrega:$ruta")" ]] && return 0
    git cat-file -e "$desde:$ruta" 2>/dev/null || return 1
    dir="$(mktemp -d)" || return 1
    if git show "$entrega:$ruta" > "$dir/entrega" && git show "$desde:$ruta" > "$dir/desde" \
        && git show "HEAD:$ruta" > "$dir/titular" \
        && git merge-file -p "$dir/entrega" "$dir/desde" "$dir/titular" > "$dir/junto" 2>/dev/null \
        && cmp -s "$dir/junto" "$dir/entrega"; then rc=0; fi
    rm -rf "$dir"
    return "$rc"
}

exigir_repo() {
    [[ -d "$1/.git" ]] || morir "No hay un repositorio git en $1"
    cd "$1" || morir "No se pudo entrar a $1"
}

# ============================================================================
# SUBCOMANDOS
# ============================================================================

# ----------------------------------------------------------------------------
# clave <archivo>: el par de la clave de despliegue de B, sin frase de paso
# (la usa un proceso sin terminal). Si ya existe, no la pisa
# ----------------------------------------------------------------------------
cmd_clave() {
    local clave="$1"
    requerir_comandos ssh-keygen
    if [[ -f "$clave" && -f "$clave.pub" ]]; then
        ok "La clave ya existe: $clave.pub"
        terminar
    fi
    mkdir -p "$(dirname "$clave")" || morir "No se pudo crear $(dirname "$clave")"
    chmod 700 "$(dirname "$clave")" 2>/dev/null || true
    ssh-keygen -q -t ed25519 -N "" -C "gbpublisher-colaborador" -f "$clave" </dev/null \
        || morir "ssh-keygen no pudo generar la clave"
    ok "Clave generada: $clave.pub"
    terminar
}

# ----------------------------------------------------------------------------
# clonar <url> <carpeta> <clave> <nombre> <email>
# core.sshCommand QUEDA EN EL .git/config DEL CLON (medido, GV-250): el fetch
# de «traer» la usa sola, sin variables de entorno y sin tocar ~/.ssh
# accept-new: LA PRIMERA CONEXIÓN DE UN EQUIPO A github.com ACEPTA SU CLAVE DE
# HOST; UNA CLAVE DE HOST DISTINTA DE LA GUARDADA SIGUE SIENDO UN ERROR
# ----------------------------------------------------------------------------
cmd_clonar() {
    local url="$1" carpeta="${2%/}" clave="$3" nombre="$4" email="$5" ssh_cmd
    requerir_comandos git ssh
    [[ -f "$clave" ]] || morir "No está la clave: $clave. Generala primero."
    if [[ -e "$carpeta" ]] && [[ -n "$(ls -A "$carpeta" 2>/dev/null)" ]]; then
        morir "La carpeta ya existe y no está vacía: $carpeta"
    fi
    ssh_cmd="ssh -F /dev/null -i $clave -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=15"
    paso "Clonando $url"
    git clone -q -c core.sshCommand="$ssh_cmd" "$url" "$carpeta" || morir "No se pudo clonar. ¿Está cargada la clave en GitHub (Deploy keys)?"
    cd "$carpeta" || morir "No se pudo entrar a $carpeta"
    # LA IDENTIDAD DEL REPOSITORIO, NO LA GLOBAL (SC-118: SIN ELLA EL COMMIT FALLA)
    git config user.name "$nombre" && git config user.email "$email" || morir "No se pudo configurar la identidad de git"
    git update-ref "$REF_BASE" HEAD || morir "No se pudo marcar la base"
    ok "Clonado en $carpeta ($(git log -1 --format='%h %s'))"
    terminar
}

# ----------------------------------------------------------------------------
# traer <raiz> <piezas.txt> <modo> <resultado.tsv>
#   revisar    baja lo nuevo y, si una pieza de B la tocó otro o una imagen
#              nueva de B choca con una del remoto, lo lista y NO cambia nada
#              (sale con 3). Si no hay nada que decidir, aplica (= conservar)
#   conservar  aplica: lo de B gana en lo que choca
#   remoto     aplica: lo del remoto gana en lo que choca
#   APLICAR = resguardar lo propio, dejar todo igual al remoto (los
#   derivados de B son descartables) y reponer lo resguardado (GV-249)
# RESULTADO (TSV): conflicto_pieza RUTA · choque_imagen RUTA · base SHA ·
#                  sin_novedades
# ----------------------------------------------------------------------------
cmd_traer() {
    local raiz="$1" piezas="$2" modo="$3" resultado="$4" email base nuevo
    local -a propios cambiados seguidos conflictos choques
    local f tmp pisada
    exigir_repo "$raiz"
    : > "$resultado" || morir "No se pudo escribir $resultado"
    case "$modo" in revisar|conservar|remoto) ;; *) morir "Modo desconocido: $modo" ;; esac
    email="$(git config user.email)"; [[ -n "$email" ]] || morir "El repositorio no tiene user.email"
    base="$(git rev-parse -q --verify "$REF_BASE")" || morir "Falta la base ($REF_BASE): ¿se clonó con gbpublisher?"

    paso "Bajando lo nuevo del repositorio del titular"
    git fetch -q origin || morir "No se pudo traer del repositorio remoto"
    nuevo="$(git rev-parse -q --verify "origin/$RAMA")" || morir "El remoto no tiene la rama $RAMA"

    mapfile -t propios < <(archivos_propios "$piezas")
    # LO QUE B CAMBIÓ: MODIFICADO RESPECTO DE LA BASE O NUEVO SIN SEGUIR
    mapfile -t cambiados < <(for f in "${propios[@]}"; do
        if ! git ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then echo "$f"
        elif ! git diff --quiet "$base" -- "$f"; then echo "$f"; fi
    done)

    if [[ "$nuevo" == "$base" ]]; then
        ok "No hay novedades en el remoto"
        printf 'sin_novedades\n' >> "$resultado"
        printf 'base\t%s\n' "$base" >> "$resultado"
        terminar
    fi

    # LO PISADO ANTES QUE YA NO CORRE: LA COPIA DE B ES IGUAL AL REMOTO, O EL
    # TITULAR ACEPTÓ SU VERSIÓN DESPUÉS
    if [[ -f "$PISADOS" ]]; then
        while IFS="$TAB" read -r pisada f; do
            if ! lo_ultimo_es_de_otro "$pisada" "$nuevo" "$email" "$f"; then olvidar_pisado "$f"
            elif [[ -f "$f" ]] && [[ "$(git hash-object -- "$f")" == "$(git rev-parse -q --verify "$nuevo:$f")" ]]; then olvidar_pisado "$f"; fi
        done < <(cat "$PISADOS")
    fi

    # CONFLICTO: UN ARCHIVO QUE B CAMBIÓ Y QUE OTRO TAMBIÉN CAMBIÓ EN EL REMOTO.
    # LO QUE B NO TOCÓ SE TOMA DEL REMOTO SIN PREGUNTAR
    # SI LA COPIA DE B YA ES IGUAL A LA DEL REMOTO (EL TITULAR ACEPTÓ SU
    # ENTREGA), NO HAY NADA QUE DECIDIR
    mapfile -t seguidos < <(for f in "${cambiados[@]}"; do
        git ls-files --error-unmatch -- "$f" >/dev/null 2>&1 || continue
        git cat-file -e "$nuevo:$f" 2>/dev/null \
            && [[ "$(git hash-object -- "$f")" == "$(git rev-parse "$nuevo:$f")" ]] && continue
        echo "$f"; done)
    mapfile -t conflictos < <(cambiados_por_otro "$base" "$nuevo" "$email" "${seguidos[@]}")
    # CHOQUE: UN ARCHIVO NUEVO DE B (SIN SEGUIR) QUE EL REMOTO TAMBIÉN TRAE
    mapfile -t choques < <(for f in "${cambiados[@]}"; do
        git ls-files --error-unmatch -- "$f" >/dev/null 2>&1 && continue
        git cat-file -e "$nuevo:$f" 2>/dev/null || continue
        # MISMOS BYTES NO ES CHOQUE
        [[ "$(git hash-object -- "$f")" == "$(git rev-parse "$nuevo:$f")" ]] && continue
        echo "$f"
    done)

    for f in "${conflictos[@]}"; do printf 'conflicto_pieza\t%s\n' "$f" >> "$resultado"; aviso "Otro cambió tu pieza en el remoto: $f"; done
    for f in "${choques[@]}"; do printf 'choque_imagen\t%s\n' "$f" >> "$resultado"; aviso "Tu archivo nuevo choca con uno del remoto: $f"; done

    if [[ "$modo" == "revisar" ]] && (( ${#conflictos[@]} + ${#choques[@]} > 0 )); then
        tenue "No se cambió nada: hay que decidir qué versión queda."
        exit "$SALIDA_AVISOS"
    fi

    paso "Resguardando tus archivos (${#cambiados[@]})"
    tmp="$(mktemp -d)" || morir "No se pudo crear un temporal"
    trap 'rm -rf "$tmp"' EXIT
    for f in "${cambiados[@]}"; do
        mkdir -p "$tmp/$(dirname "$f")" && cp -p -- "$f" "$tmp/$f" || morir "No se pudo resguardar $f"
    done

    # SE ANOTA ANTES DE MOVER LA BASE: SI ALGO FALLA DESPUÉS, SOBRA UN AVISO Y
    # NO FALTA. SI YA ESTABA ANOTADO QUEDA LA BASE MÁS VIEJA
    for f in "${conflictos[@]}" "${choques[@]}"; do
        if [[ "$modo" == "remoto" ]]; then olvidar_pisado "$f"
        elif [[ -z "$(base_pisada "$f")" ]]; then
            printf '%s\t%s\n' "$base" "$f" >> "$PISADOS" || morir "No se pudo escribir $PISADOS"
        fi
    done

    paso "Dejando todo igual al remoto"
    git reset -q --hard "$nuevo" || morir "No se pudo actualizar la copia (tus archivos están en $tmp)"
    git update-ref "$REF_BASE" "$nuevo" || morir "No se pudo marcar la base nueva"

    paso "Reponiendo tus archivos"
    for f in "${cambiados[@]}"; do
        if [[ "$modo" == "remoto" ]] && printf '%s\n' "${conflictos[@]}" "${choques[@]}" | grep -qxF "$f"; then
            tenue "Queda la del remoto: $f"
            continue
        fi
        mkdir -p "$(dirname "$f")" && cp -p -- "$tmp/$f" "$f" || morir "No se pudo reponer $f (está en $tmp)"
    done
    printf 'base\t%s\n' "$nuevo" >> "$resultado"
    ok "Copia al día con el remoto ($(git log -1 --format='%h %s'))"
    terminar
}

# ----------------------------------------------------------------------------
# entregar <raiz> <piezas.txt> <paquete> <resultado.tsv>
# ARMA UN COMMIT SOBRE LA BASE CON SOLO LO PROPIO QUE CAMBIÓ, CON UN ÍNDICE
# TEMPORAL: NO MUEVE HEAD NI TOCA LA COPIA DE TRABAJO. EL BUNDLE LLEVA ESE
# COMMIT; SU PRERREQUISITO ES LA BASE, QUE EL TITULAR TIENE (LA EMPUJÓ ÉL)
# RESULTADO (TSV): base SHA · archivo RUTA · bytes N
# ----------------------------------------------------------------------------
cmd_entregar() {
    local raiz="$1" piezas="$2" paquete="$3" resultado="$4" base indice arbol commit f pisada mensaje
    local -a cambiados
    exigir_repo "$raiz"
    : > "$resultado" || morir "No se pudo escribir $resultado"
    base="$(git rev-parse -q --verify "$REF_BASE")" || morir "Falta la base ($REF_BASE)"
    [[ -n "$(git config user.email)" ]] || morir "El repositorio no tiene user.email"

    mapfile -t cambiados < <(archivos_propios "$piezas" | while read -r f; do
        if ! git cat-file -e "$base:$f" 2>/dev/null; then echo "$f"
        elif [[ "$(git hash-object -- "$f")" != "$(git rev-parse "$base:$f")" ]]; then echo "$f"; fi
    done)
    if (( ${#cambiados[@]} == 0 )); then
        aviso "No hay nada que entregar: tus piezas están igual que en la base"
        exit "$SALIDA_AVISOS"
    fi

    paso "Armando la entrega (${#cambiados[@]} archivos)"
    indice="$(git rev-parse --git-dir)/gbp-indice-entrega"
    rm -f "$indice"
    trap 'rm -f "$indice"' EXIT
    GIT_INDEX_FILE="$indice" git read-tree "$base" || morir "No se pudo preparar el índice"
    GIT_INDEX_FILE="$indice" git update-index --add -- "${cambiados[@]}" || morir "No se pudieron agregar los archivos"
    arbol="$(GIT_INDEX_FILE="$indice" git write-tree)" || morir "No se pudo escribir el árbol"
    # LO QUE B PISÓ AL TRAER VIAJA EN EL MENSAJE: EL TITULAR LO VE EN AMARILLO
    mensaje="Entrega de $(git config user.name)"$'\n'
    for f in "${cambiados[@]}"; do
        pisada="$(base_pisada "$f")"
        [[ -n "$pisada" ]] && mensaje+=$'\n'"$MARCA_PISA$pisada $f"
    done
    commit="$(git commit-tree "$arbol" -p "$base" -m "$mensaje")" || morir "No se pudo hacer el commit"
    git update-ref "$REF_ENTREGA" "$commit" || morir "No se pudo marcar la entrega"

    git bundle create -q "$paquete" "$REF_ENTREGA" "^$base" 2>/dev/null \
        || git bundle create "$paquete" "$REF_ENTREGA" "^$base" || morir "No se pudo armar el paquete"
    git bundle verify -q "$paquete" >/dev/null 2>&1 || morir "El paquete no pasó la verificación"

    printf 'base\t%s\n' "$base" >> "$resultado"
    for f in "${cambiados[@]}"; do printf 'archivo\t%s\n' "$f" >> "$resultado"; tenue "$f"; done
    printf 'bytes\t%s\n' "$(stat -c %s "$paquete")" >> "$resultado"
    ok "Entrega lista: ${#cambiados[@]} archivos, $(stat -c %s "$paquete") bytes"
    terminar
}

# ----------------------------------------------------------------------------
# importar <raiz> <paquete> <id> <email_autor> <piezas.txt> <resultado.tsv>
# (A) TRAE EL PAQUETE A refs/gbp/entregas/<id>, SIN MEZCLAR NADA, Y CLASIFICA
# CADA ARCHIVO. piezas.txt = LAS ASIGNADAS AL AUTOR DE LA ENTREGA
# RESULTADO (TSV):
#   pieza    RUTA  verde|amarillo
#   adjunto  PIEZA RUTA verde|amarillo     (cuadro, imagen o fuente de gráfico)
#   fuera    RUTA                          (no es de sus piezas: no se acepta)
# amarillo: aceptarlo deshace un cambio de otro (posterior a la base de la
# entrega, o que B pisó al traer), o el titular tiene cambios sin commitear en
# él. Si la entrega ya incluye el cambio ajeno, no hay nada que deshacer
# ----------------------------------------------------------------------------
cmd_importar() {
    local raiz="$1" paquete="$2" id="$3" email="$4" piezas="$5" resultado="$6"
    local ref padre f p estado desde
    local -a archivos asignadas
    exigir_repo "$raiz"
    : > "$resultado" || morir "No se pudo escribir $resultado"
    ref="$PREFIJO_ENTREGAS/$id"

    paso "Verificando el paquete"
    git bundle verify -q "$paquete" >/dev/null 2>&1 || morir "El paquete no se puede usar: le falta la base (¿se empujó?) o está dañado"
    git fetch -q "$paquete" "+$REF_ENTREGA:$ref" || morir "No se pudo importar el paquete"
    padre="$(git rev-parse -q --verify "$ref^")" || morir "La entrega no tiene base"

    mapfile -t archivos < <(git diff --name-only --diff-filter=AM "$padre" "$ref")
    mapfile -t asignadas < <(leer_lista "$piezas")

    # LO QUE ARRASTRA CADA PIEZA, SEGÚN LA VERSIÓN DE LA ENTREGA
    declare -A duenio=()
    existe_en_entrega() { git cat-file -e "$ref:$1" 2>/dev/null; }
    for p in "${asignadas[@]}"; do
        duenio["$p"]="$p"
        git cat-file -e "$ref:$p" 2>/dev/null || continue
        while read -r f; do [[ -n "$f" ]] && [[ -z "${duenio[$f]:-}" ]] && duenio["$f"]="$p"; done \
            < <(git show "$ref:$p" | referencias_de existe_en_entrega)
    done

    # LO QUE EL AUTOR PISÓ AL TRAER: RUTA → BASE ANTERIOR
    declare -A pisada=()
    while read -r desde f; do [[ -n "$f" ]] && pisada["$f"]="$desde"; done \
        < <(git log -1 --format=%B "$ref" | sed -n "s/^$MARCA_PISA//p")

    for f in "${archivos[@]}"; do
        if [[ -z "${duenio[$f]:-}" ]]; then
            printf 'fuera\t%s\n' "$f" >> "$resultado"; aviso "Fuera de su asignación: $f"; continue
        fi
        estado="verde"
        if [[ -n "$(cambiados_por_otro "$padre" HEAD "$email" "$f")" ]] \
            && ! ya_incluye "$padre" "$ref" "$f"; then estado="amarillo"; fi
        desde="${pisada[$f]:-}"
        if [[ -n "$desde" ]]; then
            # UNA BASE QUE ACÁ NO ESTÁ NO SE PUEDE MIRAR: SE AVISA IGUAL
            if ! git cat-file -e "$desde^{commit}" 2>/dev/null; then estado="amarillo"
            elif lo_ultimo_es_de_otro "$desde" HEAD "$email" "$f" && ! ya_incluye "$desde" "$ref" "$f"; then estado="amarillo"; fi
        fi
        if [[ -n "$(git status --porcelain -- "$f")" ]]; then estado="amarillo"; fi
        if [[ "${duenio[$f]}" == "$f" ]]; then
            printf 'pieza\t%s\t%s\n' "$f" "$estado" >> "$resultado"
        else
            printf 'adjunto\t%s\t%s\t%s\n' "${duenio[$f]}" "$f" "$estado" >> "$resultado"
        fi
        tenue "$estado  $f"
    done
    ok "Entrega importada: ${#archivos[@]} archivos"
    terminar
}

# ----------------------------------------------------------------------------
# aceptar <raiz> <id> <autor> <archivos.txt> <nota.txt> <md_principal>
# (A) TOMA LOS ARCHIVOS ACEPTADOS DE LA ENTREGA, AGREGA LA NOTA AL FINAL DEL
# .md PRINCIPAL Y COMMITEA CON B COMO AUTOR, SOLO ESOS ARCHIVOS. FRENA SI EL
# TITULAR TIENE CAMBIOS SIN COMMITEAR EN ALGUNO: SE PERDERÍAN. BORRA LA
# REFERENCIA DE LA ENTREGA AL TERMINAR
# ----------------------------------------------------------------------------
cmd_aceptar() {
    local raiz="$1" id="$2" autor="$3" lista="$4" nota="$5" principal="$6" ref f
    local -a archivos rutas
    exigir_repo "$raiz"
    ref="$PREFIJO_ENTREGAS/$id"
    git rev-parse -q --verify "$ref" >/dev/null || morir "No está importada la entrega $id"
    mapfile -t archivos < <(leer_lista "$lista")

    for f in "${archivos[@]}"; do
        [[ -n "$(git status --porcelain -- "$f")" ]] && morir "Tenés cambios sin commitear en $f: commitealos o descartalos antes de aceptar"
    done

    # LA NOTA VA AL .md PRINCIPAL Y EL COMMIT LO INCLUYE: UN CAMBIO SIN
    # COMMITEAR DEL TITULAR AHÍ SE COMMITEARÍA A NOMBRE DEL COLABORADOR
    if [[ "$nota" != "-" && -s "$nota" ]] && [[ -n "$(git status --porcelain -- "$principal")" ]]; then
        morir "Tenés cambios sin commitear en $principal: commitealos antes de aceptar la nota"
    fi

    rutas=("${archivos[@]}")
    if (( ${#archivos[@]} > 0 )); then
        paso "Tomando ${#archivos[@]} archivos de la entrega"
        git restore --source="$ref" --worktree -- "${archivos[@]}" || morir "No se pudieron tomar los archivos"
    fi
    if [[ "$nota" != "-" && -s "$nota" ]]; then
        [[ -f "$principal" ]] || morir "No está el .md principal: $principal"
        cat -- "$nota" >> "$principal" || morir "No se pudo escribir en $principal"
        rutas+=("$principal")
    fi
    if (( ${#rutas[@]} == 0 )); then
        git update-ref -d "$ref"
        ok "Nada que commitear; entrega descartada"
        terminar
    fi
    git add -- "${rutas[@]}" || morir "No se pudieron agregar los archivos"
    git commit -q --author="$autor" -m "Entrega aceptada: $(basename "$autor" | sed 's/ <.*//')" -- "${rutas[@]}" \
        || morir "No se pudo hacer el commit"
    git update-ref -d "$ref"
    ok "Commit: $(git log -1 --format='%h  autor: %an  commiteó: %cn')"
    terminar
}

cmd_descartar() {
    exigir_repo "$1"
    git update-ref -d "$PREFIJO_ENTREGAS/$2" 2>/dev/null || true
    ok "Entrega $2 descartada"
    terminar
}

# ----------------------------------------------------------------------------
# diferencias <raiz> <id> <archivos.txt>
# (A) LO QUE CAMBIARÍA AL ACEPTAR: DE LO QUE EL TITULAR TIENE HOY EN EL DISCO A
# LO DE LA ENTREGA. NO SE COMPARA CONTRA LA BASE DE B: ASÍ NO SE VERÍA LO DEL
# TITULAR QUE SE PIERDE. -R PORQUE git diff <commit> VA DEL COMMIT AL DISCO
# ----------------------------------------------------------------------------
cmd_diferencias() {
    local raiz="$1" id="$2" lista="$3" ref f hubo=0
    local -a archivos
    exigir_repo "$raiz"
    ref="$PREFIJO_ENTREGAS/$id"
    git rev-parse -q --verify "$ref" >/dev/null || morir "No está importada la entrega $id"
    mapfile -t archivos < <(leer_lista "$lista")
    for f in "${archivos[@]}"; do
        if ! [[ -f "$f" ]]; then hubo=1; tenue "Archivo nuevo: $f"; continue; fi
        [[ "$(git hash-object -- "$f")" == "$(git rev-parse -q --verify "$ref:$f")" ]] && continue
        hubo=1
        if [[ "$(git diff --numstat "$ref" -- "$f")" == -* ]]; then
            tenue "Se reemplaza el archivo que usted tiene: $f"
        else
            git --no-pager diff --no-color -R "$ref" -- "$f"
        fi
    done
    (( hubo )) || tenue "Aceptar no cambia nada: usted ya tiene lo mismo."
    terminar
}

# ============================================================================
# ORQUESTACIÓN
# ============================================================================
(( $# >= 1 )) || morir "Uso: $(basename "$0") <subcomando> …"
SUB="$1"; shift
requerir_comandos git
case "$SUB:$#" in
    clave:1)        cmd_clave "$@" ;;
    clonar:5)       cmd_clonar "$@" ;;
    traer:4)        cmd_traer "$@" ;;
    entregar:4)     cmd_entregar "$@" ;;
    importar:6)     cmd_importar "$@" ;;
    aceptar:6)      cmd_aceptar "$@" ;;
    descartar:2)    cmd_descartar "$@" ;;
    diferencias:3)  cmd_diferencias "$@" ;;
    *)              morir "Subcomando o cantidad de argumentos inválidos: $SUB ($#)" ;;
esac
