# Secuencia de compilación LaTeX de los libros — gbpublisher
# ============================================================================
# SE CARGA CON source DESDE compilar_pdf_libro.sh Y compilar_pdfa_libro.sh,
# DESPUÉS DE comun.sh; NO SE EJECUTA SOLO.
#
# Vive en /usr/share/gbpublisher/engine/ y viaja en el .deb. Es
# infraestructura: no se personaliza y no se copia a ~/.gbpublisher (SC-11).
#
# POR QUÉ UN ARCHIVO APARTE
#   La secuencia —limpieza, cinco pasadas, biber, xindy, convergencia— es la
#   misma para el PDF estándar y para el PDF/A. Lo que cambia es el maestro
#   que se compila y dónde quedan los auxiliares. Con dos copias de la
#   secuencia, la próxima corrección (como la de xindy después de la tercera
#   pasada) llegaría a una y no a la otra.
#
# LO QUE EL LLAMADOR DEFINE ANTES DE USAR LAS FUNCIONES
#   DIR_PROYECTO   raíz del proyecto (el cwd de la compilación)
#   DIR_LATEX      {proyecto}/latex: preámbulos y piezas. Va en TEXINPUTS
#   DIR_AUX        dónde escribe LuaLaTeX: .aux, .log, .bcf, .idx, el PDF
#   BASE           nombre del trabajo (el maestro sin .tex)
#   MAESTRO        ruta del maestro, relativa a DIR_PROYECTO
#   ARCHIVO_LOG, ARCHIVO_PDF   $DIR_AUX/$BASE.log y $DIR_AUX/$BASE.pdf
#   HAY_BIB        1 si existe el .bib (lo deja verificar_bib)
#   ARCHIVO_BIB    ruta del .bib
#
# EL CRITERIO DE ÉXITO DE CADA PASADA ES QUE SE ESCRIBA EL PDF, NO EL CÓDIGO
# DE SALIDA. lualatex DEVUELVE 1 POR AVISOS —CITAS SIN RESOLVER ANTES DE QUE
# CORRA biber, QUE ES LO NORMAL EN LA PRIMERA PASADA— Y COMPONE IGUAL. UN
# COMPILADOR QUE CORTE POR EL CÓDIGO DE SALIDA SE MATA JUSTO ANTES DEL PASO
# QUE IBA A ARREGLAR EL PROBLEMA.
# ============================================================================

# --- 1. CONFIGURACIÓN ---
INTERACTION="nonstopmode"
TIEMPO_LUALATEX=600
TIEMPO_BIBER=180
TIEMPO_XINDY=120
# EL ESPAÑOL SE PIDE POR IDIOMA Y CODIFICACIÓN (-L -C), NO POR RUTA CON -M:
# CON LA RUTA, xindy NO ORDENA EN ESPAÑOL (Ávila ANTES QUE Absalón, LA Ñ EN LA
# A; GV-158). EL ARCHIVO SOLO SE MIRA PARA SABER QUE EL MÓDULO ESTÁ INSTALADO:
# ES EL QUE CARGA -L spanish-modern -C utf8
XINDY_IDIOMA="spanish-modern"
XINDY_CODIFICACION="utf8"
# EL xindy ES EL CONGELADO EN /opt (SC-95, RUTA_XINDY Y DIR_XINDY DE comun.sh)
XINDY_MODULO_ES="$DIR_XINDY/texmf-dist/xindy/modules/lang/spanish/modern-utf8.xdy"
# LOS FORMATOS DE PÁGINA DE gbpublisher (SC-77, GV-160). VIAJA EN engine/
# (DIR_ENGINE LO DEFINE EL LLAMADOR)
XINDY_MODULO_GB="gbindice.xdy"

# EXTENSIONES QUE SE BORRAN ANTES DE COMPILAR. NUNCA .tex NI .pdf.
EXT_AUXILIARES=(aux toc lof lot out bcf run.xml bbl blg idx ind ilg log
                nav snm xdv fls fdb_latexmk synctex.gz)

# PATRONES QUE INDICAN QUE HACE FALTA OTRA PASADA
PATRONES_RERUN=("Temporary extra page added"
                "Rerun to get"
                "Rerun to correct"
                "Please rerun LaTeX"
                "Package rerunfilecheck Warning")
PASADAS_EXTRA_MAX=2

# ============================================================================
# Función   : informar_log
# Propósito : Extrae del .log los bloques de error reales y los imprime con el
#             archivo .tex donde ocurrieron.
# Retorna   : cantidad de bloques por stdout
# Nota      : LA PILA DE ARCHIVOS SE LLEVA HACIA ADELANTE. awk ES ORIENTADO A
#             LÍNEAS Y CON ESTADO, ASÍ QUE CUANDO APARECE UN "!" YA SABE EN QUÉ
#             ARCHIVO ESTÁ.
#             ADVERTENCIA: SI EL ERROR OCURRE EN UN HOOK DIFERIDO —POR EJEMPLO
#             EN \AtEndPreamble— EL ARCHIVO QUE SE REPORTA ES EL ÚLTIMO PAQUETE
#             QUE QUEDÓ EN LA PILA Y NO TIENE NADA QUE VER CON LA CAUSA.
# ============================================================================
informar_log() {
    local etiqueta="$1"
    [[ -f "$ARCHIVO_LOG" ]] || { echo 0; return; }

    local cuenta
    cuenta=$(gawk '/^!/ && !/^!  ==> Fatal error/ {n++} END {print n+0}' "$ARCHIVO_LOG")

    if (( cuenta > 0 )); then
        # LOS BLOQUES VAN A stderr Y SOLO LA CUENTA A stdout: EL LLAMADOR
        # CAPTURA stdout CON $( ) PARA EL (( )), Y SI LOS BLOQUES SALIERAN POR
        # AHÍ LA VARIABLE RECIBIRÍA EL TEXTO ENTERO EN VEZ DEL NÚMERO.
        printf '\n  %s⚠ %d error(es) de TeX en la pasada «%s»%s\n' \
            "$C_AVISO" "$cuenta" "$etiqueta" "$C_RESET" >&2

        gawk -v ce="$C_ERROR" -v ct="$C_TENUE" -v cr="$C_RESET" '
            {
                linea = $0
                while (match(linea, /\((\.\/|\/)[^ ()]*\.tex/)) {
                    archivo = substr(linea, RSTART + 1, RLENGTH - 1)
                    linea = substr(linea, RSTART + RLENGTH)
                }
            }
            /^!/ && !/^!  ==> Fatal error/ {
                bloques++
                if (bloques > 10) { extra++; next }
                printf "  %s── en %s%s\n", ct, (archivo ? archivo : "(desconocido)"), cr
                printf "     %s%s%s\n", ce, $0, cr
                enbloque = 1
                sangria = 0
                next
            }
            enbloque {
                sangria++
                printf "     %s\n", $0
                if ($0 ~ /^l\./ || sangria >= 11) enbloque = 0
            }
            END { if (extra > 0) printf "  %s── (+%d más)%s\n", ct, extra, cr }
        ' "$ARCHIVO_LOG" >&2
    fi

    echo "$cuenta"
}

# ============================================================================
# Función   : volcar_final_log
# Propósito : Imprime las últimas líneas del .log.
# Nota      : HAY FALLOS QUE NO PRODUCEN NINGÚN BLOQUE "!" —UN \input DE
#             ARCHIVO INEXISTENTE, UN PROBLEMA DE PERMISOS EN EL DIRECTORIO DE
#             SALIDA—. SIN ESTE VOLCADO, EL COMPILADOR DIRÍA SOLO «ABORTÓ» Y NO
#             QUEDARÍA NADA QUE MIRAR.
# ============================================================================
volcar_final_log() {
    [[ -f "$ARCHIVO_LOG" ]] || { aviso "No hay .log para revisar"; return; }
    printf '\n  %sÚltimas líneas del registro de compilación%s\n' "$C_TENUE" "$C_RESET"
    tail -25 "$ARCHIVO_LOG" | sed 's/^/     /'
}

# ============================================================================
# Función   : necesita_rerun
# Propósito : Dice si el log pide otra pasada.
# ============================================================================
necesita_rerun() {
    [[ -f "$ARCHIVO_LOG" ]] || return 1
    local p
    for p in "${PATRONES_RERUN[@]}"; do
        grep -qF "$p" "$ARCHIVO_LOG" && return 0
    done
    return 1
}

# ============================================================================
# Función   : correr_lualatex
# Propósito : Una pasada de lualatex sobre MAESTRO, con los auxiliares en
#             DIR_AUX.
# Parámetros: $1 etiqueta de la pasada
# Nota      : SIN -halt-on-error: nonstopmode CONVERGE SOLO.
#             TEXINPUTS SE EXTIENDE CONSERVANDO LAS RUTAS DEL SISTEMA. LOS DOS
#             PUNTOS FINALES SON IMPRESCINDIBLES: SIN ELLOS TeX Live PIERDE SUS
#             PROPIAS RUTAS Y NO ENCUENTRA NINGÚN PAQUETE.
#             DIR_LATEX VA PRIMERO: UN MAESTRO QUE NO ESTÁ EN latex/ (EL DEL
#             PDF/A) ENCUENTRA ASÍ main.tex, LOS PREÁMBULOS Y LAS PIEZAS.
# ============================================================================
correr_lualatex() {
    local etiqueta="$1"
    paso "$etiqueta"

    # SE BORRA EL PDF ANTES DE COMPILAR: SU EXISTENCIA ES EL CRITERIO DE ÉXITO,
    # Y EL DE LA CORRIDA ANTERIOR DARÍA UN FALSO POSITIVO.
    rm -f "$ARCHIVO_PDF"

    local salida codigo
    salida=$(TEXINPUTS="$DIR_LATEX/:$DIR_PROYECTO/:${TEXINPUTS:-}" \
             timeout "$TIEMPO_LUALATEX" lualatex \
                -interaction="$INTERACTION" \
                -output-directory="$DIR_AUX" \
                "$MAESTRO" 2>&1)
    codigo=$?

    local errores
    errores=$(informar_log "$etiqueta")

    if [[ -f "$ARCHIVO_PDF" ]] && (( errores == 0 )); then
        ok "compuesto"
        return 0
    fi

    if (( errores == 0 )); then
        aviso "la compilación no produjo PDF y no dejó errores en el registro"
        volcar_final_log
        if [[ -n "$salida" ]]; then
            printf '\n  %sSalida del compilador%s\n' "$C_TENUE" "$C_RESET"
            printf '%s\n' "$salida" | tail -10 | sed 's/^/     /'
        fi
    fi

    morir "La compilación falló en la $etiqueta"
}

# ============================================================================
# Función   : correr_biber
# Propósito : Resuelve las citas contra el .bib.
# Nota      : biber DEVUELVE 0 AUNQUE DESCARTE ENTRADAS: HAY QUE MIRAR EL .blg.
#             UN «didn't find a database entry» SIGNIFICA QUE EL LIBRO CITA UNA
#             CLAVE QUE NO ESTÁ EN EL .bib, Y ESO SALE EN EL PDF COMO UNA CITA
#             ROTA QUE NADIE VE HASTA LA CORRECCIÓN DE PRUEBAS. EL CASO TÍPICO
#             ES BORRAR Y RECARGAR UNA REFERENCIA EN EL ABM: CAMBIA SU id Y LOS
#             CANÓNICOS QUEDAN APUNTANDO AL VIEJO.
# ============================================================================
correr_biber() {
    paso "resolviendo las citas bibliográficas"

    local salida codigo
    salida=$(BIBINPUTS="$DIR_PROYECTO/:$DIR_PROYECTO/referencias/:${BIBINPUTS:-}" \
             timeout "$TIEMPO_BIBER" biber --output-directory="$DIR_AUX" "$BASE" 2>&1)
    codigo=$?

    if (( codigo != 0 )); then
        printf '%s\n' "$salida" | tail -15 | sed 's/^/     /'
        morir "No se pudieron resolver las citas bibliográficas"
    fi

    local blg="$DIR_AUX/$BASE.blg"
    if [[ -f "$blg" ]]; then
        local rotas
        rotas=$(grep -c "didn't find a database entry" "$blg")
        if (( rotas > 0 )); then
            aviso "$rotas cita(s) sin entrada en el archivo de referencias:"
            grep -oP "didn't find a database entry for '\K[^']+" "$blg" \
                | sort -u | sed 's/^/       /'
            aviso "el PDF va a salir con esas referencias sin resolver"
        fi
    fi

    ok "citas resueltas"
}

# ============================================================================
# Función   : procesar_indices
# Propósito : Corre xindy sobre todos los .idx presentes en DIR_AUX.
# Nota      : POR GLOB Y NO POR LISTA FIJA: ASÍ APARECE CUALQUIER ÍNDICE NUEVO
#             SIN TOCAR EL SCRIPT, Y TAMBIÉN SE HACE VISIBLE UN .idx CON EL
#             NOMBRE MAL ESCRITO.
#             SIN ESTE PASO NO HAY .ind Y \printindex NO IMPRIME NADA SIN DAR
#             ERROR: EL ÍNDICE SIMPLEMENTE NO APARECE EN EL PDF.
#             UN .idx VACÍO NO ES UNA ANOMALÍA: SIGNIFICA QUE NADIE CARGÓ
#             ENTRADAS DE ESE ÍNDICE.
#             LOS .idx TIENEN NOMBRE FIJO (\makeindex[name=…] EN LA ESTÉTICA):
#             POR ESO CADA SALIDA COMPILA EN SU PROPIO DIR_AUX.
#             UNA PÁGINA CON UN FORMATO QUE xindy NO TIENE DECLARADO SE
#             DESCARTA CON UN «unknown attribute» Y NADA MÁS (GV-160): SE
#             AVISA COMO LAS DE NÚMERO NO RECONOCIDO.
# ============================================================================
procesar_indices() {
    paso "componiendo los índices"

    local idx ind hay=0 salida descartadas desconocidos
    for idx in "$DIR_AUX"/*.idx; do
        [[ -f "$idx" ]] || continue
        hay=1

        if [[ ! -s "$idx" ]]; then
            tenue "$(basename "${idx%.idx}") sin entradas"
            continue
        fi

        ind="${idx%.idx}.ind"
        # book-order (MÓDULO DE xindy): LOS ROMANOS DE LOS PRELIMINARES ANTES
        # QUE LOS ARÁBIGOS. SIN ÉL SALÍA «3, XIII» (MEDIDO, 30/10/2026)
        salida=$( cd "$DIR_AUX" && timeout "$TIEMPO_XINDY" "$RUTA_XINDY" \
                -M texindy -M page-ranges -M word-order -M book-order \
                -M "$MODULO_GB" -L "$XINDY_IDIOMA" -C "$XINDY_CODIFICACION" \
                -o "$ind" -I latex "$idx" 2>&1 )

        if [[ -f "$ind" ]]; then
            ok "$(basename "${idx%.idx}")"
            # UNA ENTRADA DESCARTADA NO HACE FALLAR A xindy: SIMPLEMENTE NO
            # APARECE EN EL ÍNDICE. EL CASO QUE LO MOTIVÓ: UN \uppercase SIN
            # EXPANDIR EN EL NÚMERO DE PÁGINA HACÍA QUE xindy IGNORARA TREINTA
            # Y DOS ENTRADAS DE CUARENTA Y UNA, Y EL ÍNDICE SALÍA CORTO SIN
            # QUE NADA LO DIJERA.
            descartadas=$(printf '%s\n' "$salida" |
                          grep -c 'did not match any location-class')
            (( descartadas > 0 )) && aviso \
                "$descartadas entrada(s) descartadas: número de página no reconocido"
            desconocidos=$(printf '%s\n' "$salida" |
                           grep -c 'unknown attribute')
            (( desconocidos > 0 )) && aviso \
                "$desconocidos página(s) descartadas: formato no declarado en $XINDY_MODULO_GB"
        else
            aviso "no se pudo componer el índice $(basename "${idx%.idx}")"
        fi
    done

    (( hay == 1 )) || tenue "el libro no declara índices"
}

# ============================================================================
# Función   : verificar_herramientas_latex
# Propósito : lualatex, biber y xindy, el módulo español de xindy y el de
#             gbpublisher. Deja MODULO_GB con la ruta que se va a usar.
# Nota      : LOS TRES BINARIOS SON OBLIGATORIOS. xindy NO ES OPCIONAL: SIN ÉL
#             LOS ÍNDICES NO SE COMPONEN Y EL PDF SALE INCOMPLETO SIN DECIRLO.
# ============================================================================
verificar_herramientas_latex() {
    requerir_comandos lualatex biber

    # xindy ES EL DE /opt, NO EL DEL SISTEMA (SC-95): texlive-full NO LO
    # INSTALA, Y EL DE apt ES OTRO BUILD, ATADO AL clisp DE LA DISTRIBUCIÓN
    [[ -x "$RUTA_XINDY" ]] ||
        morir "xindy no está en $RUTA_XINDY: sin él no se componen los índices. $COMO_REPARAR"

    # SIN RESPALDO A OTRO .xdy DE LA CARPETA: OTRO MÓDULO ORDENARÍA DISTINTO
    # SIN DECIRLO
    [[ -f "$XINDY_MODULO_ES" ]] ||
        morir "Falta el módulo español de xindy: $XINDY_MODULO_ES. $COMO_REPARAR"

    MODULO_GB="$DIR_ENGINE/$XINDY_MODULO_GB"
    [[ -f "$MODULO_GB" ]] ||
        morir "Falta el módulo de índices de gbpublisher: $MODULO_GB"

    ok "herramientas del sistema"
}

# ============================================================================
# Función   : verificar_bib
# Propósito : Deja HAY_BIB en 1 si existe el .bib; si no, avisa.
# ============================================================================
verificar_bib() {
    if [[ -f "$ARCHIVO_BIB" ]]; then
        ok "archivo de referencias: $(basename "$ARCHIVO_BIB")"
        HAY_BIB=1
    else
        aviso "no existe referencias/$(basename "$ARCHIVO_BIB") — las citas van a salir sin resolver"
        HAY_BIB=0
    fi
}

# ============================================================================
# Función   : limpiar_auxiliares
# Propósito : Borra los auxiliares de DIR_AUX. SIN ESTO EL .aux VIEJO FALSEA
#             LA PAGINACIÓN Y LAS REFERENCIAS CRUZADAS. NUNCA .tex NI .pdf.
# ============================================================================
limpiar_auxiliares() {
    paso "limpiando la compilación anterior"
    local borrados=0 ext f
    for ext in "${EXT_AUXILIARES[@]}"; do
        for f in "$DIR_AUX"/*."$ext"; do
            [[ -f "$f" ]] || continue
            rm -f "$f" && borrados=$((borrados + 1))
        done
    done
    for f in "$DIR_AUX"/*-blx.bib; do
        [[ -f "$f" ]] || continue
        rm -f "$f" && borrados=$((borrados + 1))
    done
    ok "$borrados archivos temporales eliminados"
}

# ============================================================================
# Función   : secuencia_compilacion
# Propósito : Las pasadas, biber, xindy y la convergencia.
# ============================================================================
# SECUENCIA, Y POR QUÉ CADA PASO ESTÁ DONDE ESTÁ
#
#   pasada 1   escribe el .bcf con las claves citadas y los .idx vacíos
#   biber      resuelve las claves contra el .bib y escribe el .bbl con el
#              texto de cada cita y la lista ya compuesta
#   pasada 2   lee el .bbl, compone las citas y LLENA los .idx con páginas
#              ya casi definitivas
#   pasada 3   la paginación de las citas se asienta
#   xindy      convierte cada .idx en .ind, ordenado y agrupado
#   pasada 4   lee los .ind y compone los índices
#   final      insertar los índices corrió las páginas: el sumario y las
#              referencias cruzadas necesitan otra vuelta para converger
# ============================================================================
secuencia_compilacion() {
    cd "$DIR_PROYECTO" || morir "No se pudo entrar a $DIR_PROYECTO"

    correr_lualatex "primera composición"

    if (( HAY_BIB == 1 )); then
        correr_biber
    else
        paso "resolviendo las citas bibliográficas"
        tenue "omitido: no hay archivo de referencias"
    fi

    correr_lualatex "segunda composición"
    correr_lualatex "tercera composición"

    # xindy VA DESPUÉS DE LA TERCERA PASADA Y NO DE LA SEGUNDA.
    #
    # CADA PASADA REESCRIBE EL .idx DESDE CERO. EN LA SEGUNDA LAS CITAS RECIÉN
    # SE RESUELVEN Y LA PAGINACIÓN TODAVÍA SE MUEVE, ASÍ QUE EL .idx QUEDA
    # CORTO: SE VERIFICÓ UN CASO CON 41 ENTRADAS EN EL .idx Y SOLO 9 EN EL
    # .ind, PORQUE EL .ind SE HABÍA CONSTRUIDO UNA PASADA ANTES.
    #
    # LAS PASADAS POSTERIORES NO REHACEN EL .ind: SOLO LO LEEN. ASÍ QUE SI SE
    # COMPONE TEMPRANO, EL ÍNDICE SALE INCOMPLETO Y NADA AVISA.
    procesar_indices

    correr_lualatex "cuarta composición"
    correr_lualatex "composición final"

    # PASADAS EXTRA MIENTRAS EL LOG SIGA PIDIENDO RERUN. TÍPICO CUANDO CAMBIA
    # LA CANTIDAD DE PÁGINAS: LaTeX EMITE UNA «Temporary extra page» HASTA QUE
    # EL .aux CONVERGE.
    local extra=0
    while necesita_rerun && (( extra < PASADAS_EXTRA_MAX )); do
        extra=$((extra + 1))
        tenue "la paginación todavía no converge"
        correr_lualatex "ajuste de paginación $extra"
    done
}

# ============================================================================
# Función   : verificar_referencias_cruzadas
# Propósito : LaTeX NO FRENA POR UNA REFERENCIA ROTA: ESCRIBE «??» EN EL PDF Y
#             DEJA UN AVISO EN EL REGISTRO. DOS CASOS LLEGAN DEL .md: UN @fig-…
#             QUE NO CORRESPONDE A NINGUNA FIGURA, Y DOS FIGURAS CON EL MISMO
#             #id EN EL LIBRO (EL ENLACE IRÍA A UNA SOLA). SE INFORMAN CON LA
#             ETIQUETA PARA BUSCARLA.
# ============================================================================
verificar_referencias_cruzadas() {
    paso "verificando las referencias cruzadas"
    [[ -f "$ARCHIVO_LOG" ]] || return 0

    local -a sin_destino repetidas
    mapfile -t sin_destino < <(grep -oP "Reference \`\K[^']+(?=' on page)" "$ARCHIVO_LOG" | sort -u)
    mapfile -t repetidas < <(grep -oP "Label \`\K[^']+(?=' multiply defined)" "$ARCHIVO_LOG" | sort -u)
    if (( ${#sin_destino[@]} == 0 && ${#repetidas[@]} == 0 )); then
        ok "todas resueltas"
    fi
    if (( ${#sin_destino[@]} > 0 )); then
        aviso "${#sin_destino[@]} referencia(s) sin destino, salen como «??»:"
        printf '      %s\n' "${sin_destino[@]}"
    fi
    if (( ${#repetidas[@]} > 0 )); then
        aviso "${#repetidas[@]} identificador(es) repetido(s) en el libro:"
        printf '      %s\n' "${repetidas[@]}"
    fi
}

# ============================================================================
# Función   : resumen_pdf
# Propósito : El cierre en la terminal: archivo, tamaño, páginas,
#             prestaciones e índices, y los avisos repetidos.
# Parámetros: $1 ruta del PDF entregado
# ============================================================================
resumen_pdf() {
    local pdf="$1" tam_kb paginas prest f
    tam_kb=$(( $(stat -c%s "$pdf") / 1024 ))
    paginas=$(pdfinfo "$pdf" 2>/dev/null | grep -oP 'Pages:\s+\K\d+')

    printf '%s✓ PDF generado%s\n' "$C_OK" "$C_RESET"
    printf '  %-14s %s\n' "Archivo:"  "$pdf"
    printf '  %-14s %s KB\n' "Tamaño:" "$tam_kb"
    [[ -n "$paginas" ]] && printf '  %-14s %s\n' "Páginas:" "$paginas"

    # LAS PRESTACIONES CON LAS QUE SE COMPUSO. CUANDO UN PDF SALE DISTINTO DE
    # LO ESPERADO, ESTA LÍNEA DICE POR QUÉ SIN TENER QUE ABRIR EL PREÁMBULO
    # DERIVADO.
    prest=$(grep -oP '\[gbpublisher\] prestaciones: \K.*' "$ARCHIVO_LOG" 2>/dev/null | head -1)
    [[ -n "$prest" ]] && printf '  %-14s %s\n' "Prestaciones:" "$prest"

    for f in "$DIR_AUX"/*.ind; do
        [[ -f "$f" ]] || continue
        tenue "índice compuesto: $(basename "${f%.ind}")"
    done

    # LOS AVISOS SE REPITEN EN EL RESUMEN: EN UNA COMPILACIÓN LARGA QUEDAN MUY
    # ARRIBA EN LA TERMINAL
    if (( AVISOS > 0 )); then
        printf '  %s⚠ con %d aviso(s): revisar arriba%s\n' "$C_AVISO" "$AVISOS" "$C_RESET"
    fi
}
