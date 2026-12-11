#!/bin/bash
# Respaldo diario de la base local y su rotación — gbpublisher
# ============================================================================
# Vive en /usr/share/gbpublisher/engine/ y viaja en el .deb. Es
# infraestructura: no se personaliza y no se copia a ~/.gbpublisher (SC-11).
#
# SOLO LA BASE LOCAL. La base del servidor de la editorial la respalda el
# área de sistemas (BBDD_LEEME.md §6). Corre como el usuario común, con la
# credencial de app_user de ~/.gbpublisher/conexion.conf (SC-106).
#
# LO LANZA LA APLICACIÓN AL ARRANCAR (m_RespaldoLocal.Respaldar), EN SEGUNDO
# PLANO: Gambas solo mira el código de salida y, si no es 0, muestra lo que
# el script escribió (SC-13, criterio 1). NO HAY cron: la máquina se prende
# y se apaga, y cron no recupera las corridas perdidas; en modo local la base
# solo cambia con la aplicación abierta (decisión de Alberto, 11/12/2026).
#
# QUÉ GUARDA
#   gbpublisher_AAMMDD.sql          un volcado por día, el de la PRIMERA
#                                   apertura del día: la foto del cierre de la
#                                   sesión anterior. Las siguientes aperturas
#                                   del día no lo rehacen
#   gbpublisher_mes_AAMM.tar.xz     los días de un mes cerrado, en un solo xz:
#                                   los volcados de días seguidos son casi
#                                   iguales y xz los comprime juntos (medido
#                                   en Mint: 10 días, 23 MB → 0,67 MB)
#   gbpublisher_anual_AAAA.tar      los meses de un año cerrado, sin volver a
#                                   comprimir: cada mes adentro ya está
#                                   verificado, y recomprimir 365 días tardaría
#                                   minutos para ahorrar pocos MB
#   Se conservan los tres últimos años cerrados; los anteriores se borran.
#
# LA ROTACIÓN SE DECIDE POR LO QUE HAY EN LA CARPETA, NO POR LA FECHA DE LA
# CORRIDA. Si el día 1 nadie abrió la aplicación, el mes se cierra la próxima
# vez que se abra. Correrla dos veces no cambia nada. Un archivo nuevo se
# escribe como .parcial, se verifica (xz -t y la lista del tar contra los
# nombres y tamaños de lo que entró) y recién entonces reemplaza al anterior;
# los originales se borran después. Un corte a mitad de camino deja los
# originales intactos y la próxima corrida retoma.
#
# USO
#   respaldo_local.sh respaldar             volcado del día si falta + rotación
#   respaldo_local.sh rotar                 solo la rotación
#   respaldo_local.sh listar                días sueltos, meses y años (ver listar)
#   respaldo_local.sh dias <archivo> <mes|->
#                                           los días de un mes (ver dias)
#   respaldo_local.sh extraer <archivo> <miembro> <destino>
#                                           saca un día a <destino> (600)
#
#   archivo es siempre un nombre dentro de la carpeta de respaldos, y miembro
#   lo que hay que sacar de él: «-» para un día suelto, el nombre del .sql
#   para un mes, y «mes.tar.xz/día.sql» para un año.
#
# VARIABLES (para las pruebas; la aplicación no las fija)
#   GBP_DIR_RESPALDO   carpeta de respaldos (~/.gbpublisher/respaldo)
#   GBP_CONEXION       archivo de conexión (~/.gbpublisher/conexion.conf)
#   GBP_HOY            AAMMDD de hoy (date +%y%m%d)
#   GBP_ANIOS          años cerrados que se conservan (3)
#
# CÓDIGOS: los de comun.sh
#   0  hecho
#   3  el volcado del día está, pero la rotación dejó algo pendiente
#   1  no se pudo hacer el volcado del día, o falló «extraer»
# ============================================================================

set -uo pipefail

DIR_ENGINE="$(dirname "$(readlink -f "$0")")"
if ! source "$DIR_ENGINE/comun.sh"; then
    echo "No se pudo cargar $DIR_ENGINE/comun.sh" >&2
    exit 1
fi

# TODO LO QUE SE CREA ES SOLO DEL USUARIO: LOS VOLCADOS TIENEN TODA LA BASE,
# CON LAS CLAVES CIFRADAS DE usuarios_sistema (SC-101)
umask 077

# --- 1. CONFIGURACIÓN ---
DIR="${GBP_DIR_RESPALDO:-$HOME/.gbpublisher/respaldo}"
CONEXION="${GBP_CONEXION:-$HOME/.gbpublisher/conexion.conf}"
HOY="${GBP_HOY:-$(date +%y%m%d)}"
ANIOS="${GBP_ANIOS:-3}"
BASE="gbpublisher"

# LOS NOMBRES. UN DÍA CON MES O DÍA IMPOSIBLE NO ES UN RESPALDO: SE IGNORA
RE_DIA='^gbpublisher_([0-9]{2})(0[1-9]|1[0-2])(0[1-9]|[12][0-9]|3[01])\.sql$'
RE_MES='^gbpublisher_mes_([0-9]{2})(0[1-9]|1[0-2])\.tar\.xz$'
RE_ANIO='^gbpublisher_anual_(20[0-9]{2})\.tar$'

# ============================================================================
# FUNCIONES
# ============================================================================

# ============================================================================
# Función   : borrar
# Propósito : Borra archivos de la carpeta de respaldos por nombre. Un nombre
#             vacío o con «/» no se toca: nada fuera de la carpeta.
# Parámetros: $@ nombres
# ============================================================================
borrar() {
    local n
    for n in "$@"; do
        [[ -n "$n" && "$n" != */* ]] || continue
        rm -f -- "${DIR:?}/${n:?}"
    done
}

# ============================================================================
# Función   : borrar_temporal
# Propósito : Borra una carpeta temporal de la rotación (.mes-* o .anio-*)
#             dentro de la carpeta de respaldos, y ninguna otra.
# Parámetros: $1 ruta de la carpeta
# ============================================================================
borrar_temporal() {
    case "${1:-}" in
        "$DIR"/.mes-*|"$DIR"/.anio-*) rm -rf -- "${1:?}" ;;
    esac
}

# ============================================================================
# Función   : es_dia
# Propósito : Si un nombre es el de un respaldo diario con una fecha que
#             existe: gbpublisher_260231.sql cumple la forma pero no es un día
# Parámetros: $1 nombre
# Retorna   : 0 sí; 1 no
# ============================================================================
es_dia() {
    [[ "$1" =~ $RE_DIA ]] || return 1
    [[ "$(date -d "20${1:12:2}-${1:14:2}-${1:16:2}" +%y%m%d 2>/dev/null)" == "${1:12:6}" ]]
}

# ============================================================================
# Función   : volcar_dia
# Propósito : El volcado del día con mysqldump y app_user, con las garantías
#             de SC-101: .parcial, salida 0 y la marca «Dump completed»; si
#             no, se borra el parcial y no queda nada a medias.
# Parámetros: ninguno
# Retorna   : 0 hecho o ya estaba; 1 no se pudo (el motivo en stderr)
# ============================================================================
volcar_dia() {
    local nombre="gbpublisher_$HOY.sql"
    local destino="$DIR/$nombre"
    local parcial="$destino.parcial"
    local registro="$DIR/.mysqldump.log"
    local cola

    # PRIMERA APERTURA DEL DÍA: SI YA ESTÁ, NO SE REHACE
    if [[ -f "$destino" ]]; then
        ok "El respaldo de hoy ya estaba: $nombre"
        return 0
    fi

    if [[ ! -r "$CONEXION" ]]; then
        printf 'Falta el archivo de conexión %s.\n' "$CONEXION" >&2
        return 1
    fi

    # --defaults-extra-file PRIMERO (REGLA DE mysqldump): DE AHÍ SALEN EL
    # USUARIO Y LA CONTRASEÑA, QUE ASÍ NO SE VEN EN LA LISTA DE PROCESOS.
    # --skip-triggers A PROPÓSITO: app_user NO TIENE TRIGGER (SC-101); LOS
    # DISPARADORES LOS REPONE restaurar_respaldo.sh
    if ! mysqldump --defaults-extra-file="$CONEXION" -h localhost \
            --no-tablespaces --skip-lock-tables --single-transaction --skip-triggers \
            --default-character-set=utf8mb4 \
            --result-file="$parcial" --log-error="$registro" "$BASE"; then
        printf 'mysqldump terminó con error:\n%s\n' "$(cat "$registro" 2>/dev/null)" >&2
        borrar "$nombre.parcial" ".mysqldump.log"
        return 1
    fi
    borrar ".mysqldump.log"

    # LA SALIDA 0 NO ALCANZA: SIN LA MARCA FINAL EL ARCHIVO QUEDÓ CORTADO (GV-214)
    cola="$(tail -c 200 "$parcial" 2>/dev/null)"
    if [[ "$cola" != *"Dump completed"* ]]; then
        printf 'El volcado quedó incompleto (falta la marca final «Dump completed»).\n' >&2
        borrar "$nombre.parcial"
        return 1
    fi

    chmod 600 "$parcial"
    if ! mv -f "$parcial" "$destino"; then
        borrar "$nombre.parcial"
        printf 'No se pudo guardar %s.\n' "$destino" >&2
        return 1
    fi
    ok "Respaldo del día: $nombre ($(du -h "$destino" | cut -f1))"
    return 0
}

# ============================================================================
# Función   : lista_esperada
# Propósito : «nombre tamaño» de cada archivo de una carpeta, ordenado: lo que
#             tiene que listar el tar que se armó con ellos.
# Parámetros: $1 carpeta; $2… nombres
# ============================================================================
lista_esperada() {
    local carpeta="$1" n
    shift
    for n in "$@"; do
        printf '%s %s\n' "$n" "$(stat -c %s "$carpeta/$n")"
    done | sort
}

# ============================================================================
# Función   : lista_tar
# Propósito : «nombre tamaño» de cada miembro de un tar, ordenado.
# Parámetros: $1 archivo; $2 opción de compresión de tar (-J o vacío)
# Nota      : LA LÍNEA DE tar -tv ES «permisos dueño tamaño fecha hora
#             nombre»; LOS NOMBRES DE LOS RESPALDOS NO TIENEN ESPACIOS
# ============================================================================
lista_tar() {
    # shellcheck disable=SC2086
    tar $2 -tvf "$1" | awk '{print $6, $3}' | sort
}

# ============================================================================
# Función   : empaquetar
# Propósito : Arma <destino> con <nombres> de <carpeta>, como .parcial; lo
#             verifica y recién entonces lo pone en su lugar.
# Parámetros: $1 nombre del destino (en la carpeta de respaldos); $2 carpeta
#             de origen; $3 «xz» o «tar»; $4… nombres
# Retorna   : 0 hecho y verificado; 1 no (el destino anterior, si había,
#             queda como estaba)
# ============================================================================
empaquetar() {
    local nombre="$1" origen="$2" tipo="$3"
    local destino="$DIR/$1" parcial="$DIR/$1.parcial" opcion=""
    shift 3

    if [[ "$tipo" == "xz" ]]; then
        opcion="-J"
        # xz -9 CON UN SOLO HILO: CON VARIOS PARTE EN BLOQUES INDEPENDIENTES
        # Y PIERDE LO QUE SE REPITE ENTRE DÍAS. nice: CORRE MIENTRAS LA
        # PERSONA TRABAJA
        tar -C "$origen" -cf - "$@" | nice -n 10 xz -9 -T1 -c > "$parcial"
        if (( PIPESTATUS[0] != 0 || PIPESTATUS[1] != 0 )); then
            borrar "$nombre.parcial"; return 1
        fi
        xz -t "$parcial" || { borrar "$nombre.parcial"; return 1; }
    else
        tar -C "$origen" -cf "$parcial" "$@" || { borrar "$nombre.parcial"; return 1; }
    fi

    # CADA ARCHIVO, CON SU NOMBRE Y SU TAMAÑO: ES EL CRITERIO PARA BORRAR LOS ORIGINALES
    if [[ "$(lista_tar "$parcial" "$opcion")" != "$(lista_esperada "$origen" "$@")" ]]; then
        borrar "$nombre.parcial"; return 1
    fi

    chmod 600 "$parcial"
    mv -f "$parcial" "$destino" || { borrar "$nombre.parcial"; return 1; }
    return 0
}

# ============================================================================
# Función   : cerrar_grupo
# Propósito : Junta en un archivo los sueltos de un mes o de un año cerrado y
#             los borra. Si el archivo ya existe (una corrida cortada después
#             de armarlo, o sueltos que aparecieron tarde), lo rearma con lo
#             que tenía más lo suelto: lo suelto gana.
# Parámetros: $1 nombre del destino; $2 «xz» (mes) o «tar» (año); $3…
#             sueltos
# Retorna   : 0 hecho; 1 quedó pendiente (los sueltos siguen ahí)
# ============================================================================
cerrar_grupo() {
    local nombre="$1" tipo="$2" temporal n opcion=""
    local -a nombres
    shift 2
    [[ "$tipo" == "xz" ]] && opcion="-J"

    if [[ ! -f "$DIR/$nombre" ]]; then
        empaquetar "$nombre" "$DIR" "$tipo" "$@" || return 1
    else
        temporal="$(mktemp -d "$DIR/.$([[ $tipo == xz ]] && echo mes || echo anio)-XXXXXX")" || return 1
        # shellcheck disable=SC2086
        if ! tar $opcion -C "$temporal" -xf "$DIR/$nombre"; then
            borrar_temporal "$temporal"; return 1
        fi
        for n in "$@"; do
            cp -p "$DIR/$n" "$temporal/" || { borrar_temporal "$temporal"; return 1; }
        done
        mapfile -t nombres < <(cd "$temporal" && ls -1 | sort)
        if ! empaquetar "$nombre" "$temporal" "$tipo" "${nombres[@]}"; then
            borrar_temporal "$temporal"; return 1
        fi
        borrar_temporal "$temporal"
    fi

    borrar "$@"
    return 0
}

# ============================================================================
# Función   : rotar
# Propósito : Cierra los meses y los años vencidos y borra los años que pasan
#             la retención. Una sola corrida a la vez (flock).
# Parámetros: ninguno
# Retorna   : 0 todo en orden; 1 algo quedó pendiente (dicho con aviso)
# ============================================================================
rotar() {
    local n mes anio pendiente=0
    local mes_actual="${HOY:0:4}"
    local anio_actual=$((2000 + 10#${HOY:0:2}))
    local -A dias_mes=() meses_anio=()

    # OTRA CORRIDA EN CURSO (OTRO ARRANQUE, O LA APLICACIÓN DEL IDE Y LA
    # INSTALADA): NO ES UN ERROR, LA HACE ESA
    exec 9>"$DIR/.rotacion.lock"
    if ! flock -n 9; then
        tenue "Otra rotación está en curso; esta no hace nada."
        return 0
    fi

    # RESTOS DE UNA CORRIDA CORTADA: CON EL LOCK TOMADO, NADIE LOS ESTÁ
    # ESCRIBIENDO. EL .parcial DEL VOLCADO DEL DÍA NO SE TOCA: volcar_dia NO
    # TOMA ESTE LOCK
    for n in $(cd "$DIR" && ls -1A 2>/dev/null); do
        case "$n" in
            gbpublisher_mes_*.parcial|gbpublisher_anual_*.parcial) borrar "$n" ;;
            .mes-*|.anio-*) borrar_temporal "$DIR/$n" ;;
        esac
    done

    # --- MESES CERRADOS: DÍAS SUELTOS DE UN MES ANTERIOR AL ACTUAL ---
    for n in $(cd "$DIR" && ls -1 2>/dev/null); do
        if es_dia "$n"; then
            mes="${n:12:4}"
            # AAMM SE COMPARA COMO TEXTO: LOS DOS TIENEN CUATRO DÍGITOS
            [[ "$mes" < "$mes_actual" ]] && dias_mes[$mes]+="$n "
        fi
    done
    for mes in $(printf '%s\n' "${!dias_mes[@]}" | sort); do
        # UN DÍA DE UN MES QUE YA ESTÁ DENTRO DE UN AÑO CERRADO: EL MES SE SACA
        # DEL AÑO PARA SUMARLE EL DÍA; SI NO, EL MES NUEVO, CON ESE DÍA SOLO,
        # REEMPLAZARÍA AL DE ADENTRO AL CERRAR EL AÑO
        anio=$((2000 + 10#${mes:0:2}))
        if [[ ! -f "$DIR/gbpublisher_mes_$mes.tar.xz" && -f "$DIR/gbpublisher_anual_$anio.tar" ]] \
                && tar -tf "$DIR/gbpublisher_anual_$anio.tar" | grep -qx "gbpublisher_mes_$mes.tar.xz"; then
            if ! tar -C "$DIR" -xf "$DIR/gbpublisher_anual_$anio.tar" "gbpublisher_mes_$mes.tar.xz"; then
                borrar "gbpublisher_mes_$mes.tar.xz"
                aviso "No se pudo sacar el mes $mes del año $anio: sus días siguen sueltos y se reintenta la próxima vez."
                pendiente=1
                continue
            fi
        fi
        # shellcheck disable=SC2086
        if cerrar_grupo "gbpublisher_mes_$mes.tar.xz" xz ${dias_mes[$mes]}; then
            ok "Mes cerrado: gbpublisher_mes_$mes.tar.xz ($(du -h "$DIR/gbpublisher_mes_$mes.tar.xz" | cut -f1))"
        else
            aviso "No se pudo cerrar el mes $mes: sus días siguen sueltos y se reintenta la próxima vez."
            pendiente=1
        fi
    done

    # --- AÑOS CERRADOS: MESES DE UN AÑO ANTERIOR AL ACTUAL ---
    for n in $(cd "$DIR" && ls -1 2>/dev/null); do
        if [[ "$n" =~ $RE_MES ]]; then
            anio=$((2000 + 10#${BASH_REMATCH[1]}))
            (( anio < anio_actual )) && meses_anio[$anio]+="$n "
        fi
    done
    for anio in $(printf '%s\n' "${!meses_anio[@]}" | sort); do
        # shellcheck disable=SC2086
        if cerrar_grupo "gbpublisher_anual_$anio.tar" tar ${meses_anio[$anio]}; then
            ok "Año cerrado: gbpublisher_anual_$anio.tar"
        else
            aviso "No se pudo cerrar el año $anio: sus meses siguen sueltos y se reintenta la próxima vez."
            pendiente=1
        fi
    done

    # --- RETENCIÓN: LOS ÚLTIMOS $ANIOS AÑOS CERRADOS ---
    for n in $(cd "$DIR" && ls -1 2>/dev/null); do
        if [[ "$n" =~ $RE_ANIO ]] && (( BASH_REMATCH[1] < anio_actual - ANIOS )); then
            borrar "$n" && ok "Borrado por antigüedad: $n"
        fi
    done

    return $pendiente
}

# ============================================================================
# Función   : listar
# Propósito : Lo que hay en la carpeta, para el árbol de FSysAdmin, sin
#             descomprimir nada (un mes en xz habría que leerlo entero solo
#             para saber sus días: eso lo hace «dias», a pedido). Una línea
#             por elemento, del más nuevo al más viejo:
#               D <tab> AAMMDD <tab> archivo <tab> -        un día suelto
#               M <tab> AAMM   <tab> archivo <tab> -        un mes suelto
#               M <tab> AAMM   <tab> archivo <tab> mes      un mes dentro de un año
#               A <tab> AAAA   <tab> archivo <tab> -        un año
# ============================================================================
listar() {
    local n m
    for n in $(cd "$DIR" && ls -1 2>/dev/null); do
        if es_dia "$n"; then
            printf 'D\t%s\t%s\t-\n' "${n:12:6}" "$n"
        elif [[ "$n" =~ $RE_MES ]]; then
            printf 'M\t%s\t%s\t-\n' "${n:16:4}" "$n"
        elif [[ "$n" =~ $RE_ANIO ]]; then
            printf 'A\t%s\t%s\t-\n' "${BASH_REMATCH[1]}" "$n"
            # UN tar SIN COMPRIMIR SE LISTA SIN LEERLO ENTERO
            for m in $(tar -tf "$DIR/$n" 2>/dev/null); do
                [[ "$m" =~ $RE_MES ]] && printf 'M\t%s\t%s\t%s\n' "${m:16:4}" "$n" "$m"
            done
        fi
    done | sort -t $'\t' -k2,2r
}

# ============================================================================
# Función   : dias
# Propósito : Los días de un mes, para abrirlo en el árbol. Una línea por día,
#             del más nuevo al más viejo, con lo que hay que pasarle a
#             «extraer»: AAMMDD <tab> archivo <tab> miembro
# Parámetros: $1 archivo (un mes, o un año); $2 «-» para un mes suelto, o el
#             mes dentro del año
# ============================================================================
dias() {
    local nombre="$1" mes="$2" d lista prefijo=""
    [[ -n "$nombre" && -n "$mes" ]] || morir "Uso: dias <archivo> <mes|->"
    [[ "$nombre" != */* ]] || morir "El archivo tiene que ser un nombre de la carpeta de respaldos: $nombre"
    [[ -f "$DIR/$nombre" ]] || morir "No existe $DIR/$nombre"

    if [[ "$mes" == "-" && "$nombre" =~ $RE_MES ]]; then
        lista="$(tar -tJf "$DIR/$nombre")" || morir "No se pudo leer $nombre"
    elif [[ "$nombre" =~ $RE_ANIO && "$mes" =~ $RE_MES ]]; then
        lista="$(tar -xOf "$DIR/$nombre" "$mes" | tar -tJf -; exit $(( PIPESTATUS[0] | PIPESTATUS[1] )))" \
            || morir "No se pudo leer $mes dentro de $nombre"
        prefijo="$mes/"
    else
        morir "No es un mes de respaldos: $nombre $mes"
    fi
    for d in $lista; do
        [[ "$d" =~ $RE_DIA ]] && printf '%s\t%s\t%s\n' "${d:12:6}" "$nombre" "$prefijo$d"
    done | sort -r
    return 0
}

# ============================================================================
# Función   : extraer
# Propósito : Saca un día a <destino>, legible solo por el usuario, y controla
#             que esté completo.
# Parámetros: $1 archivo (nombre en la carpeta); $2 miembro; $3 destino
# Retorna   : 0 hecho; sale con 1 si no
# ============================================================================
extraer() {
    local nombre="$1" miembro="$2" destino="$3" mes dia
    [[ -n "$nombre" && -n "$miembro" && -n "$destino" ]] || morir "Uso: extraer <archivo> <miembro> <destino>"

    # SOLO NOMBRES DE LA CARPETA: NADA DE RUTAS QUE SALGAN DE ELLA
    [[ "$nombre" != */* ]] || morir "El archivo tiene que ser un nombre de la carpeta de respaldos: $nombre"
    [[ -f "$DIR/$nombre" ]] || morir "No existe $DIR/$nombre"

    if [[ "$miembro" == "-" && "$nombre" =~ $RE_DIA ]]; then
        cp "$DIR/$nombre" "$destino" || morir "No se pudo copiar $nombre"
    elif [[ "$nombre" =~ $RE_MES ]]; then
        tar -xJOf "$DIR/$nombre" "$miembro" > "$destino" || morir "No se pudo sacar $miembro de $nombre"
    elif [[ "$nombre" =~ $RE_ANIO ]]; then
        mes="${miembro%%/*}"; dia="${miembro#*/}"
        tar -xOf "$DIR/$nombre" "$mes" | tar -xJOf - "$dia" > "$destino"
        (( PIPESTATUS[0] == 0 && PIPESTATUS[1] == 0 )) || morir "No se pudo sacar $miembro de $nombre"
    else
        morir "No es un archivo de respaldos: $nombre"
    fi

    chmod 600 "$destino"
    [[ "$(tail -c 200 "$destino")" == *"Dump completed"* ]] || morir "El día sacado está incompleto (falta la marca final)."
    return 0
}

# ============================================================================
# PRINCIPAL
# ============================================================================

[[ "$HOY" =~ ^[0-9]{6}$ ]] || morir "Fecha inválida: $HOY"
mkdir -p "$DIR" && chmod 700 "$DIR" || morir "No se pudo crear la carpeta de respaldos $DIR"

case "${1:-}" in
    respaldar)
        requerir_comandos mysqldump tar xz flock
        volcar_dia || morir "No se pudo hacer el respaldo de hoy. El anterior quedó como estaba."
        rotar
        terminar
        ;;
    rotar)
        requerir_comandos tar xz flock
        rotar
        terminar
        ;;
    listar)
        listar
        ;;
    dias)
        dias "${2:-}" "${3:-}"
        ;;
    extraer)
        extraer "${2:-}" "${3:-}" "${4:-}"
        ;;
    *)
        morir "Uso: $(basename "$0") respaldar | rotar | listar | dias <archivo> <mes|-> | extraer <archivo> <miembro> <destino>"
        ;;
esac
