#!/bin/bash
# Validador de la solapa «Validaciones» para los sabores — gbpublisher
# ============================================================================
# Vive en /usr/share/gbpublisher/engine/ y viaja en el .deb. Es
# infraestructura: no se personaliza y no se copia a ~/.gbpublisher (SC-11).
#
# USO
#   validar_sabor.sh <tipo> <ruta_proyecto> <archivo> [<archivo>...]
#
#   tipo            jats4r, doaj, crossref, redalyc, scielo, thoth (pmc llega
#                   con su sabor)
#   ruta_proyecto   raíz del proyecto
#   archivo         ruta absoluta de cada archivo a validar, dentro del
#                   proyecto. Un lote es UNA llamada (SC-53)
#
# LO LLAMA m_Validaciones (Exec con array, SC-05), no la terminal. Por eso la
# salida de lo que corre adentro va a un registro y no a la pantalla: stdout
# es el contrato.
#
# CONTRATO DE SALIDA (stdout, el mismo de validar_pdf.pl)
#   un registro por línea, siete campos separados por NUL:
#     objeto  grupo  comprobacion  estado  encontrado  esperado  detalle
#   objeto  el nombre del archivo, como lo muestra el combo
#   estado  OK | AVISO | ERROR | INFO
#
# TIPO jats4r
#   No valida un sabor: valida el canónico (SC-72). Corre
#   validar_canonicos.sh anidado, en modo completo, sobre la lista, y traduce
#   su informe (tmp/validacion.tsv) y los informes SVRL de JATS4R
#   (tmp/validar-jats-svrl/) al contrato. No repite ninguna validación: una
#   sola regla de qué es válido (SC-75).
#
#   Los niveles del informe pasan así:
#     ok → OK · aviso → AVISO · fallo → ERROR · tenue → INFO
#     no_ejecutado → AVISO (lo que no se comprobó no está bien, GV-23)
#   Y los de JATS4R, por @role (GV-27): error → AVISO; warning e info → INFO.
#   Un hallazgo de JATS4R es informativo, como en el validador.
#
# TIPO doaj
#   El archivo del número (salidas/doaj/doaj-{número}.xml, de
#   generar_doaj_revista.sh). Primero el esquema de DOAJ, sin red
#   (validar_doaj, revista_comun.sh): lo que no valida, DOAJ lo rechaza, y es
#   ERROR. Después, por cada record, lo que el esquema no mira y DOAJ usa:
#   el texto completo y el DOI (identifican el artículo en DOAJ), el idioma
#   (sin código ISO 639-2/B el record sale sin idioma), y cuántos títulos,
#   autores, resúmenes y grupos de palabras clave lleva. El grupo de esas
#   filas es el publisherRecordId: el nombre del artículo.
#
# TIPO crossref
#   El depósito del número (salidas/crossref/crossref-{número}.xml, de
#   generar_crossref_revista.sh) o del libro (crossref-l-{base}.xml, de
#   generar_crossref_libro.sh; el archivo dice cuál es: journal o book). Primero el esquema 5.4.0, sin red
#   (validar_crossref): lo que no valida, Crossref lo rechaza, y es ERROR.
#   Después el encabezado (el correo al que Crossref manda el informe) y,
#   por artículo, lo que el esquema no exige y Crossref usa: la página, los
#   ORCID y los ROR, los resúmenes, el financiamiento, la licencia y las
#   referencias con DOI. El grupo de esas filas es el DOI del artículo.
#   En el libro, el grupo «libro» (su DOI y página, el ISBN, las
#   editoriales, las personas, el resumen, la licencia) y uno por pieza con
#   DOI (página, autores, páginas, referencias). Las referencias van en las
#   piezas, o en el libro si ninguna pieza tiene DOI.
#
# TIPO redalyc
#   El paquete de Marcalyc de un artículo (salidas/redalyc/{archivo}.zip,
#   de generar_redalyc_revista.sh), contra lo que Marcalyc pide (manual de
#   Marcalyc 4.0): un solo index.html en la raíz y en UTF-8 (sin eso
#   Marcalyc lo rechaza: ERROR), el ZIP hasta 4 MB, cada imagen JPG, PNG,
#   GIF o SVG hasta 1 MB (ERROR) y hasta 750 px (AVISO: es recomendación),
#   que estén todas las imágenes que nombra el HTML y el PDF del artículo
#   al lado, hasta 4 MB. Una fila por imagen, en el grupo «imagenes».
#
# TIPO scielo
#   El paquete SciELO PS del número (salidas/scielo/{número SPS}.zip, de
#   generar_scielo_revista.sh). La estructura (una carpeta con el nombre del
#   ZIP) y, por artículo (el grupo es el nombre SPS del XML): packtools
#   4.18.2 con validar_sps.py (la DTD de JATS 1.1 y las reglas sps-1.9, un
#   registro por mensaje distinto: ERROR, porque SciELO lo rechaza), que el
#   archivo se llame como packtools arma el nombre (ERROR), que estén los
#   archivos que nombra el XML (ERROR) y su PDF (ERROR). Sin packtools no se
#   puede validar: código 1.
#
# TIPO thoth
#   La salida Thoth de un libro (salidas/thoth/thoth-l-{base}.json, de
#   generar_thoth_libro.sh). No hay esquema publicado del JSON: lo mira
#   libro-a-thoth.xsl (plantilla «validar», con json-doc) con las reglas de
#   Thoth (thoth-api v1.19.0) y con las mismas funciones que frenan al
#   generar: una sola regla (SC-75). Lo que Thoth rechaza es ERROR (un DOI,
#   ISBN-13, ORCID o ROR mal formado, el resumen corto de más de 350, una
#   obra publicada sin fecha, un capítulo con ISBN, sin título canónico); lo
#   que empobrece el registro, AVISO. El grupo «libro» y uno por capítulo
#   (su número de orden y el comienzo del título).
#
# CÓDIGOS
#   0  hubo registros: los hallazgos van en ellos, no en el código
#   1  no se pudo validar (argumentos, entorno, el validador no dejó informe).
#      El motivo va a stderr y Gambas lo muestra (GV-23)
# ============================================================================

set -uo pipefail

DIR_ENGINE="$(dirname "$(readlink -f "$0")")"
if ! source "$DIR_ENGINE/comun.sh"; then
    echo "No se pudo cargar $DIR_ENGINE/comun.sh" >&2
    exit 1
fi
# LOS ESQUEMAS DE LOS SABORES (esquema_*_presente, validar_doaj,
# validar_crossref)
if ! source "$DIR_ENGINE/revista_comun.sh"; then
    echo "No se pudo cargar $DIR_ENGINE/revista_comun.sh" >&2
    exit 1
fi

# --- 1. CONFIGURACIÓN ---
# CUÁNTAS UBICACIONES DE UN MISMO HALLAZGO VAN AL DETALLE
UBICACIONES_POR_HALLAZGO=5

# ============================================================================
# Función   : registro
# Propósito : Escribe un registro del contrato en stdout.
# Parámetros: $1 objeto  $2 grupo  $3 comprobacion  $4 estado  $5 encontrado
#             $6 esperado  $7 detalle
# Nota      : printf CON %s Y \0: NINGÚN CAMPO SE INTERPRETA. UN SALTO DE
#             LÍNEA DENTRO DE UN CAMPO PARTIRÍA EL REGISTRO: SE CAMBIA POR
#             UN ESPACIO
# ============================================================================
registro() {
    local campo campos=()
    for campo in "$@"; do
        campo="${campo//$'\n'/ }"
        campo="${campo//$'\r'/ }"
        campos+=("$campo")
    done
    printf '%s\0%s\0%s\0%s\0%s\0%s\0%s\n' "${campos[@]}"
}

# ============================================================================
# Función   : estado_de_nivel
# Propósito : El nivel del informe de validar_canonicos.sh, como estado del
#             contrato.
# Parámetros: $1 ok | aviso | tenue | fallo | no_ejecutado
# Retorna   : imprime el estado
# ============================================================================
estado_de_nivel() {
    case "$1" in
        ok)    printf 'OK' ;;
        tenue) printf 'INFO' ;;
        fallo) printf 'ERROR' ;;
        # aviso, no_ejecutado Y CUALQUIER OTRO: UN NIVEL DESCONOCIDO NO PUEDE
        # PASAR POR BUENO
        *)     printf 'AVISO' ;;
    esac
}

# ============================================================================
# Función   : decodificar
# Propósito : Las cinco entidades predefinidas de XML a su carácter (los
#             textos del SVRL llegan serializados por xmllint).
# Parámetros: $1 texto
# Retorna   : imprime el texto
# Nota      : &amp; AL FINAL, COMO EN validar_canonicos.sh
# ============================================================================
decodificar() {
    local t="$1"
    t="${t//&lt;/<}"
    t="${t//&gt;/>}"
    t="${t//&quot;/\"}"
    t="${t//&apos;/\'}"
    t="${t//&amp;/&}"
    printf '%s' "$t"
}

# ============================================================================
# Función   : hallazgos_jats4r
# Propósito : Un registro por mensaje distinto de un informe SVRL de JATS4R,
#             con la cantidad y las primeras ubicaciones.
# Parámetros: $1 objeto  $2 ruta del informe SVRL
# Nota      : xmllint CON XPath 1.0, UN HALLAZGO POR VUELTA: EL SVRL DE UN
#             ARTÍCULO TIENE POCOS, Y ASÍ NO HACE FALTA OTRA JVM. LOS ELEMENTOS
#             SE NOMBRAN POR local-name(): EL SVRL TRAE SU ESPACIO DE NOMBRES
# ============================================================================
hallazgos_jats4r() {
    local objeto="$1" svrl="$2"
    local sel="(//*[local-name()='failed-assert' or local-name()='successful-report'])"
    local total i rol patron ubicacion texto estado
    local -A CANTIDAD=() ESTADO=() PATRON=() UBICACIONES=()
    local -a ORDEN=()

    total=$(xmllint --xpath "count($sel)" "$svrl" 2>/dev/null)
    [[ "$total" =~ ^[0-9]+$ ]] || return 0

    for (( i = 1; i <= total; i++ )); do
        rol=$(xmllint --xpath "string($sel[$i]/@role)" "$svrl" 2>/dev/null)
        ubicacion=$(xmllint --xpath "string($sel[$i]/@location)" "$svrl" 2>/dev/null)
        # EL PATRÓN ES EL active-pattern ANTERIOR MÁS CERCANO: EN EL SVRL, LOS
        # HALLAZGOS VAN DESPUÉS DEL PATRÓN QUE LOS PRODUJO
        patron=$(xmllint --xpath "string($sel[$i]/preceding-sibling::*[local-name()='active-pattern'][1]/@id)" "$svrl" 2>/dev/null)
        texto=$(xmllint --xpath "string($sel[$i]/*[local-name()='text'])" "$svrl" 2>/dev/null |
                tr '\n' ' ' | tr -s ' ' | sed 's/^ //;s/ $//')
        texto="$(decodificar "$texto")"
        [[ -n "$texto" ]] || texto="(sin texto en el informe)"

        # GV-27: error ES AVISO; warning E info, INFO. UN role QUE NO ES
        # NINGUNO DE LOS DOS SEGUNDOS CUENTA COMO error, COMO EN EL VALIDADOR
        if [[ "$rol" == "warning" || "$rol" == "info" ]]; then
            estado="INFO"
        else
            estado="AVISO"
        fi

        if [[ -z "${CANTIDAD[$texto]:-}" ]]; then
            ORDEN+=("$texto")
            CANTIDAD[$texto]=0
            ESTADO[$texto]="$estado"
            PATRON[$texto]="$patron"
            UBICACIONES[$texto]=""
        fi
        CANTIDAD[$texto]=$(( ${CANTIDAD[$texto]} + 1 ))
        # UN MENSAJE CON AVISO Y CON INFO (NO DEBERÍA PASAR) QUEDA EN AVISO
        [[ "$estado" == "AVISO" ]] && ESTADO[$texto]="AVISO"
        if (( ${CANTIDAD[$texto]} <= UBICACIONES_POR_HALLAZGO )); then
            UBICACIONES[$texto]+="${UBICACIONES[$texto]:+ · }$ubicacion"
        fi
    done

    for texto in "${ORDEN[@]}"; do
        local detalle="Patrón de JATS4R: ${PATRON[$texto]:-?}."
        [[ -n "${UBICACIONES[$texto]}" ]] && detalle+=" En: ${UBICACIONES[$texto]}"
        (( ${CANTIDAD[$texto]} > UBICACIONES_POR_HALLAZGO )) &&
            detalle+=" (y $(( ${CANTIDAD[$texto]} - UBICACIONES_POR_HALLAZGO )) más)"
        registro "$objeto" jats4r "$texto" "${ESTADO[$texto]}" \
            "${CANTIDAD[$texto]} ×" "" "$detalle"
    done
}

# ============================================================================
# Función   : validar_jats4r
# Propósito : El tipo jats4r: validar_canonicos.sh anidado y su informe
#             traducido al contrato.
# Parámetros: los archivos (rutas absolutas)
# ============================================================================
validar_jats4r() {
    local abs rel nombre lista registro_log codigo
    local archivo capa nivel mensaje comprobacion grupo estado
    local -a RELATIVOS=()
    local -A OBJETO=()

    # --- A. LA LISTA, RELATIVA AL PROYECTO (EL CONTRATO DEL VALIDADOR) ---
    for abs in "$@"; do
        # LA MISMA FORMA QUE DIR_PROYECTO: UN ENLACE EN LA RUTA NO PUEDE
        # DEJAR UN ARCHIVO «FUERA» DEL PROYECTO
        abs="$(readlink -f "$abs")"
        [[ "$abs" == "$DIR_PROYECTO/"* ]] || morir "El archivo no está dentro del proyecto: $abs"
        rel="${abs#"$DIR_PROYECTO/"}"
        RELATIVOS+=("$rel")
        OBJETO[$rel]="$(basename "$abs")"
    done

    lista="tmp/validar-sabor-lista.txt"
    printf '%s\n' "${RELATIVOS[@]}" > "$DIR_PROYECTO/$lista" ||
        morir "No se pudo escribir la lista: $lista"

    # --- B. EL VALIDADOR, ANIDADO (SC-53) ---
    # SU SALIDA VA A UN REGISTRO: stdout ES EL CONTRATO. 0 Y 3 SON CORRIDAS
    # COMPLETAS; 1 PUEDE SER UN ARCHIVO QUE NO SE PUDO VALIDAR (QUEDA EN EL
    # INFORME) O UN LOTE QUE NO EMPEZÓ (NO HAY INFORME)
    registro_log="$DIR_PROYECTO/tmp/validar-sabor.log"
    : > "$DIR_PROYECTO/tmp/validacion.tsv" 2>/dev/null
    GBP_ANIDADO=1 bash "$DIR_ENGINE/validar_canonicos.sh" "$DIR_PROYECTO" completo "$lista" \
        > "$registro_log" 2>&1
    codigo=$?

    if [[ ! -s "$DIR_PROYECTO/tmp/validacion.tsv" ]]; then
        {
            echo "El validador de canónicos no dejó informe (código $codigo)."
            tail -8 "$registro_log" 2>/dev/null
        } >&2
        exit 1
    fi

    # --- C. EL INFORME, LÍNEA POR LÍNEA ---
    while IFS=$'\t' read -r archivo capa nivel mensaje; do
        estado="$(estado_de_nivel "$nivel")"

        # LO QUE FALTA DEL ENTORNO NO ES DE UN ARCHIVO: VA EN TODOS, PORQUE EN
        # TODOS DEJA ALGO SIN COMPROBAR
        if [[ "$archivo" == "-" ]]; then
            for rel in "${RELATIVOS[@]}"; do
                registro "${OBJETO[$rel]}" entorno "Entorno" "$estado" "$mensaje" "" ""
            done
            continue
        fi

        nombre="${OBJETO[$archivo]:-}"
        [[ -n "$nombre" ]] || continue

        # LA CAPA jats JUNTA LA DTD Y JATS4R: SE SEPARAN POR EL TEXTO, QUE
        # NOMBRA SIEMPRE A UNA DE LAS DOS (validar_canonicos.sh, capa_jats)
        case "$capa" in
            bien_formado) grupo="canonico"; comprobacion="Bien formado" ;;
            vigencia)     grupo="canonico"; comprobacion="Vigencia" ;;
            recursos)     grupo="canonico"; comprobacion="Imágenes" ;;
            docbook)      grupo="canonico"; comprobacion="Raíz" ;;
            jats)
                grupo="jats"
                if [[ "$mensaje" == *JATS4R* ]]; then
                    if [[ "$nivel" == "tenue" ]]; then
                        comprobacion="JATS4R: recomendaciones"
                    else
                        comprobacion="JATS4R"
                    fi
                elif [[ "$mensaje" == *DTD* ]]; then
                    comprobacion="DTD de JATS 1.4"
                else
                    comprobacion="DTD y JATS4R"
                fi
                ;;
            *)            grupo="$capa"; comprobacion="$capa" ;;
        esac
        # EL MENSAJE QUE ANUNCIA UNA LISTA TERMINA EN «:»; LA LISTA ESTÁ EN
        # LOS REGISTROS DE JATS4R
        registro "$nombre" "$grupo" "$comprobacion" "$estado" "${mensaje%:}" "" ""
    done < "$DIR_PROYECTO/tmp/validacion.tsv"

    # --- D. LOS HALLAZGOS DE JATS4R, UNO POR MENSAJE ---
    # LOS INFORMES SE LLAMAN NNN-<nombre>: EL NÚMERO EVITA CHOQUES EN EL LOTE
    # (validar_canonicos.sh, capa_jats). EN jats/ LOS NOMBRES SON ÚNICOS
    shopt -s nullglob
    for svrl in "$DIR_PROYECTO"/tmp/validar-jats-svrl/[0-9][0-9][0-9]-*; do
        nombre="$(basename "$svrl")"
        nombre="${nombre#[0-9][0-9][0-9]-}"
        hallazgos_jats4r "$nombre" "$svrl"
    done
    shopt -u nullglob
}

# ============================================================================
# Función   : valor_xpath
# Propósito : Un valor de un archivo por XPath 1.0.
# Parámetros: $1 archivo  $2 expresión que devuelve una cadena o un número
# Retorna   : imprime el valor; vacío si no hay
# ============================================================================
valor_xpath() {
    xmllint --nonet --xpath "$2" "$1" 2>/dev/null
}

# ============================================================================
# Función   : validar_doaj_archivo
# Propósito : Los registros de un archivo de DOAJ.
# Parámetros: $1 ruta absoluta del archivo
# ============================================================================
validar_doaj_archivo() {
    local abs="$1" objeto errores cantidad total i r id valor n
    objeto="$(basename "$abs")"

    # --- A. BIEN FORMADO: SIN ESO, NADA MÁS SE PUEDE LEER ---
    if ! xmllint --nonet --noout "$abs" 2>/dev/null; then
        registro "$objeto" esquema "Bien formado" ERROR "mal formado" "" \
            "$(xmllint --nonet --noout "$abs" 2>&1 | head -3 | sed "s|^$abs:|línea |" | tr '\n' ' ')"
        return
    fi

    # --- B. EL ESQUEMA DE DOAJ ---
    errores="$(validar_doaj "$abs")"
    if [[ -z "$errores" ]]; then
        registro "$objeto" esquema "doajArticles.xsd" OK "válido" "" ""
    else
        cantidad=$(printf '%s\n' "$errores" | grep -c .)
        registro "$objeto" esquema "doajArticles.xsd" ERROR "$cantidad error(es)" "válido" \
            "$(printf '%s\n' "$errores" | head -5 | tr '\n' ' ')"
    fi

    # --- C. EL ARCHIVO ---
    total=$(valor_xpath "$abs" 'count(/records/record)')
    [[ "$total" =~ ^[0-9]+$ ]] || total=0
    if (( total == 0 )); then
        registro "$objeto" archivo "Records" ERROR "ninguno" "uno por artículo" ""
        return
    fi
    registro "$objeto" archivo "Records" OK "$total" "" ""
    valor="$(valor_xpath "$abs" 'string((/records/record[1]/eissn | /records/record[1]/issn)[1])')"
    if [[ -n "$valor" ]]; then
        registro "$objeto" archivo "ISSN" OK "$valor" "" \
            "DOAJ compara los ISSN con los de la ficha de la revista en DOAJ: tienen que ser los mismos"
    else
        registro "$objeto" archivo "ISSN" ERROR "ninguno" "issn o eissn" \
            "DOAJ exige el ISSN o el eISSN de la revista"
    fi

    # --- D. CADA RECORD ---
    for (( i = 1; i <= total; i++ )); do
        r="/records/record[$i]"
        id="$(valor_xpath "$abs" "normalize-space($r/publisherRecordId)")"
        [[ -n "$id" ]] || id="record $i"

        # EL TEXTO COMPLETO Y EL DOI IDENTIFICAN EL ARTÍCULO EN DOAJ: SI
        # CAMBIAN DESPUÉS DE SUBIRLO, DOAJ LO DUPLICA
        valor="$(valor_xpath "$abs" "normalize-space($r/fullTextUrl)")"
        if [[ "$valor" =~ ^https?:// ]]; then
            registro "$objeto" "$id" "Texto completo" OK "$valor" "" \
                "Con el DOI, identifica el artículo en DOAJ: cambiarlo después de subirlo duplica el registro"
        else
            registro "$objeto" "$id" "Texto completo" ERROR "${valor:-ninguno}" "una URL http(s)" ""
        fi

        valor="$(valor_xpath "$abs" "normalize-space($r/doi)")"
        if [[ -n "$valor" ]]; then
            registro "$objeto" "$id" "DOI" OK "$valor" "" ""
        else
            registro "$objeto" "$id" "DOI" INFO "sin DOI" "" "DOAJ no lo exige"
        fi

        valor="$(valor_xpath "$abs" "normalize-space($r/language)")"
        if [[ -n "$valor" ]]; then
            registro "$objeto" "$id" "Idioma" OK "$valor" "" ""
        else
            registro "$objeto" "$id" "Idioma" AVISO "sin idioma" "un código ISO 639-2/B" \
                "El idioma del artículo no tiene código de dos letras en la lista ISO 639-2 (numero-a-doaj.xsl): el record sale sin idioma"
        fi

        n=$(valor_xpath "$abs" "count($r/title)")
        registro "$objeto" "$id" "Títulos" OK "$n" "" "DOAJ muestra uno solo, el que elige"

        n=$(valor_xpath "$abs" "count($r/authors/author)")
        if [[ "$n" == "0" ]]; then
            registro "$objeto" "$id" "Autores" INFO "ninguno" "" ""
        else
            registro "$objeto" "$id" "Autores" OK "$n" "" \
                "Con ORCID: $(valor_xpath "$abs" "count($r/authors/author[orcid_id])"). Una afiliación por autor: DOAJ ignora las demás"
        fi

        n=$(valor_xpath "$abs" "count($r/abstract)")
        if [[ "$n" == "0" ]]; then
            registro "$objeto" "$id" "Resúmenes" INFO "ninguno" "" ""
        else
            registro "$objeto" "$id" "Resúmenes" OK "$n" "" ""
        fi

        n=$(valor_xpath "$abs" "count($r/keywords)")
        if [[ "$n" == "0" ]]; then
            registro "$objeto" "$id" "Palabras clave" INFO "ninguna" "" ""
        else
            registro "$objeto" "$id" "Palabras clave" OK "$n idioma(s)" "" ""
        fi
    done
}

# ============================================================================
# Función   : validar_doaj_tipo
# Propósito : El tipo doaj: cada archivo de la lista.
# Parámetros: los archivos (rutas absolutas)
# ============================================================================
validar_doaj_tipo() {
    local abs

    # SIN EL ESQUEMA NO HAY VALIDACIÓN: ES UN PROBLEMA DE INSTALACIÓN, Y
    # LLEGA A GAMBAS COMO TAL (GV-23)
    esquema_doaj_presente ||
        morir "No está el esquema de DOAJ del sistema: $XSD_DOAJ (o su catálogo, $CATALOGO_DOAJ)"

    for abs in "$@"; do
        abs="$(readlink -f "$abs")"
        [[ "$abs" == "$DIR_PROYECTO/"* ]] || morir "El archivo no está dentro del proyecto: $abs"
        [[ -f "$abs" ]] || morir "No existe: $abs"
        validar_doaj_archivo "$abs"
    done
}

# ============================================================================
# Función   : validar_crossref_archivo
# Propósito : Los registros de un depósito de Crossref.
# Parámetros: $1 ruta absoluta del archivo
# Nota      : EL DEPÓSITO TIENE ESPACIO DE NOMBRES: EN XPath SE NOMBRA POR
#             local-name() (GV-22)
# ============================================================================
validar_crossref_archivo() {
    local abs="$1" objeto errores cantidad total i a id valor n m
    objeto="$(basename "$abs")"

    # --- A. BIEN FORMADO ---
    if ! xmllint --nonet --noout "$abs" 2>/dev/null; then
        registro "$objeto" esquema "Bien formado" ERROR "mal formado" "" \
            "$(xmllint --nonet --noout "$abs" 2>&1 | head -3 | sed "s|^$abs:|línea |" | tr '\n' ' ')"
        return
    fi

    # --- B. EL ESQUEMA 5.4.0 ---
    errores="$(validar_crossref "$abs")"
    if [[ -z "$errores" ]]; then
        registro "$objeto" esquema "crossref5.4.0.xsd" OK "válido" "" ""
    else
        cantidad=$(printf '%s\n' "$errores" | grep -c .)
        registro "$objeto" esquema "crossref5.4.0.xsd" ERROR "$cantidad error(es)" "válido" \
            "$(printf '%s\n' "$errores" | head -5 | tr '\n' ' ')"
    fi

    # --- C. EL ENCABEZADO Y EL ARCHIVO ---
    valor="$(valor_xpath "$abs" "normalize-space(//*[local-name()='depositor']/*[local-name()='email_address'])")"
    registro "$objeto" archivo "Correo del depositante" "$([[ "$valor" == *@*.* ]] && echo OK || echo ERROR)" \
        "${valor:-ninguno}" "" "Crossref manda ahí el informe del depósito"
    valor="$(valor_xpath "$abs" "normalize-space(//*[local-name()='head']/*[local-name()='timestamp'])")"
    registro "$objeto" archivo "Timestamp" INFO "$valor" "" \
        "Crossref exige que crezca en cada depósito: un archivo viejo, subido después de uno nuevo, se rechaza. Regenerá antes de subir"

    # --- C2. UN LIBRO ---
    # EL MISMO ESQUEMA Y EL MISMO ENCABEZADO; LO DEMÁS ES PROPIO DEL LIBRO
    if [[ "$(valor_xpath "$abs" "count(//*[local-name()='book'])")" != "0" ]]; then
        validar_crossref_libro "$abs" "$objeto"
        return
    fi
    total=$(valor_xpath "$abs" "count(//*[local-name()='journal_article'])")
    [[ "$total" =~ ^[0-9]+$ ]] || total=0
    if (( total == 0 )); then
        registro "$objeto" archivo "Artículos" ERROR "ninguno" "uno por artículo" ""
        return
    fi
    registro "$objeto" archivo "Artículos" OK "$total" "" ""

    # --- D. CADA ARTÍCULO ---
    for (( i = 1; i <= total; i++ )); do
        a="(//*[local-name()='journal_article'])[$i]"
        id="$(valor_xpath "$abs" "normalize-space($a/*[local-name()='doi_data']/*[local-name()='doi'])")"
        [[ -n "$id" ]] || id="artículo $i"

        valor="$(valor_xpath "$abs" "normalize-space($a/*[local-name()='doi_data']/*[local-name()='resource'])")"
        if [[ "$valor" =~ ^https?:// ]]; then
            registro "$objeto" "$id" "Página" OK "$valor" "" "El DOI resuelve a esta URL"
        else
            registro "$objeto" "$id" "Página" ERROR "${valor:-ninguna}" "una URL http(s)" ""
        fi

        n=$(valor_xpath "$abs" "count($a//*[local-name()='person_name'] | $a//*[local-name()='organization'])")
        if [[ "$n" == "0" ]]; then
            registro "$objeto" "$id" "Autores" INFO "ninguno" "" ""
        else
            m=$(valor_xpath "$abs" "count($a//*[local-name()='person_name'][*[local-name()='ORCID']])")
            registro "$objeto" "$id" "Autores" OK "$n" "" "Con ORCID: $m"
        fi

        n=$(valor_xpath "$abs" "count($a//*[local-name()='institution'])")
        if [[ "$n" != "0" ]]; then
            m=$(valor_xpath "$abs" "count($a//*[local-name()='institution'][*[local-name()='institution_id']])")
            registro "$objeto" "$id" "Afiliaciones" "$([[ "$m" == "$n" ]] && echo OK || echo INFO)" \
                "$n" "" "Con ROR: $m. Una afiliación sin ROR va solo con el nombre"
        fi

        n=$(valor_xpath "$abs" "count($a/*[local-name()='abstract'])")
        registro "$objeto" "$id" "Resúmenes" "$([[ "$n" == "0" ]] && echo INFO || echo OK)" "$n" "" ""

        if [[ "$(valor_xpath "$abs" "count($a/*[local-name()='pages'])")" != "0" ]]; then
            registro "$objeto" "$id" "Páginas" OK \
                "$(valor_xpath "$abs" "concat($a/*[local-name()='pages']/*[local-name()='first_page'], '-', $a/*[local-name()='pages']/*[local-name()='last_page'])")" "" ""
        elif [[ "$(valor_xpath "$abs" "count($a/*[local-name()='publisher_item'])")" != "0" ]]; then
            registro "$objeto" "$id" "Páginas" OK \
                "e-id $(valor_xpath "$abs" "normalize-space($a/*[local-name()='publisher_item']/*[local-name()='item_number'])")" "" \
                "Sin páginas: el e-id va como número de artículo (item_number article_number)"
        else
            registro "$objeto" "$id" "Páginas" AVISO "ninguna" "páginas o e-id" ""
        fi

        n=$(valor_xpath "$abs" "count($a/*[local-name()='program'][@name='fundref']/*)")
        registro "$objeto" "$id" "Financiamiento" "$([[ "$n" == "0" ]] && echo INFO || echo OK)" "$n" "" ""

        valor="$(valor_xpath "$abs" "normalize-space($a/*[local-name()='program'][@name='AccessIndicators']/*[local-name()='license_ref'])")"
        if [[ -n "$valor" ]]; then
            registro "$objeto" "$id" "Licencia" OK "$valor" "" ""
        else
            registro "$objeto" "$id" "Licencia" AVISO "ninguna" "la URL de la licencia" \
                "Una revista de acceso abierto declara su licencia"
        fi

        n=$(valor_xpath "$abs" "count($a//*[local-name()='citation'])")
        if [[ "$n" == "0" ]]; then
            registro "$objeto" "$id" "Referencias" INFO "ninguna" "" ""
        else
            m=$(valor_xpath "$abs" "count($a//*[local-name()='citation'][*[local-name()='doi']])")
            registro "$objeto" "$id" "Referencias" OK "$n" "" \
                "Con DOI: $m. Crossref relaciona las citas sobre todo por el DOI"
        fi
    done
}

# ============================================================================
# Función   : validar_crossref_libro
# Propósito : Los registros propios del depósito de un libro
#             (generar_crossref_libro.sh): el libro y cada pieza con DOI.
# Parámetros: $1 ruta absoluta del archivo  $2 objeto (nombre del archivo)
# Nota      : LOS METADATOS DEL LIBRO ESTÁN EN book_metadata O EN
#             book_series_metadata (LIBRO EN UNA SERIE CON ISSN)
# ============================================================================
validar_crossref_libro() {
    local abs="$1" objeto="$2" l c i id valor n m total
    l="(//*[local-name()='book_metadata'] | //*[local-name()='book_series_metadata'])[1]"

    # --- A. EL LIBRO ---
    registro "$objeto" libro "Tipo" INFO \
        "$(valor_xpath "$abs" "string(//*[local-name()='book']/@book_type)")$([[ "$(valor_xpath "$abs" "count(//*[local-name()='book_series_metadata'])")" != "0" ]] && echo ", en serie")" "" \
        "monograph, edited_book o reference, según el tipo de libro. En una serie con ISSN va una sola editorial"

    valor="$(valor_xpath "$abs" "normalize-space($l/*[local-name()='doi_data']/*[local-name()='doi'])")"
    registro "$objeto" libro "DOI" "$([[ -n "$valor" ]] && echo OK || echo ERROR)" "${valor:-ninguno}" "" \
        "Crossref no acepta un libro ni sus capítulos sin el DOI de la obra"
    valor="$(valor_xpath "$abs" "normalize-space($l/*[local-name()='doi_data']/*[local-name()='resource'])")"
    if [[ "$valor" =~ ^https?:// ]]; then
        registro "$objeto" libro "Página" OK "$valor" "" "El DOI del libro resuelve a esta URL"
    else
        registro "$objeto" libro "Página" ERROR "${valor:-ninguna}" "una URL http(s)" ""
    fi

    n=$(valor_xpath "$abs" "count($l/*[local-name()='isbn'])")
    if [[ "$n" == "0" ]]; then
        registro "$objeto" libro "ISBN" AVISO "ninguno (noisbn)" "el ISBN de cada soporte" \
            "Sin ISBN, Crossref lo acepta con noisbn, pero el libro se identifica peor"
    else
        registro "$objeto" libro "ISBN" OK \
            "$(valor_xpath "$abs" "concat($l/*[local-name()='isbn'][1], ' ', $l/*[local-name()='isbn'][1]/@media_type, substring(concat(' · ', $l/*[local-name()='isbn'][2], ' ', $l/*[local-name()='isbn'][2]/@media_type), 1, 200 * number(count($l/*[local-name()='isbn']) > 1)))")" "" ""
    fi

    n=$(valor_xpath "$abs" "count($l/*[local-name()='publisher'])")
    registro "$objeto" libro "Editoriales" "$([[ "$n" == "0" ]] && echo ERROR || echo OK)" "$n" "" \
        "$(valor_xpath "$abs" "normalize-space($l/*[local-name()='publisher'][1]/*[local-name()='publisher_name'])")"

    n=$(valor_xpath "$abs" "count($l/*[local-name()='contributors']/*)")
    if [[ "$n" == "0" ]]; then
        registro "$objeto" libro "Autores y editores" INFO "ninguno" "" ""
    else
        m=$(valor_xpath "$abs" "count($l/*[local-name()='contributors']/*[local-name()='person_name'][*[local-name()='ORCID']])")
        registro "$objeto" libro "Autores y editores" OK "$n" "" "Con ORCID: $m"
    fi

    n=$(valor_xpath "$abs" "count($l/*[local-name()='abstract'])")
    registro "$objeto" libro "Resúmenes" "$([[ "$n" == "0" ]] && echo INFO || echo OK)" "$n" "" ""

    valor="$(valor_xpath "$abs" "normalize-space($l/*[local-name()='program'][@name='AccessIndicators']/*[local-name()='license_ref'])")"
    if [[ -n "$valor" ]]; then
        registro "$objeto" libro "Licencia" OK "$valor" "" ""
    else
        registro "$objeto" libro "Licencia" AVISO "ninguna" "la URL de la licencia" \
            "Un libro de acceso abierto declara su licencia"
    fi

    # LAS REFERENCIAS DEL LIBRO: SOLO SI NINGUNA PIEZA TIENE DOI
    n=$(valor_xpath "$abs" "count($l/*[local-name()='citation_list']/*)")
    if [[ "$n" != "0" ]]; then
        m=$(valor_xpath "$abs" "count($l/*[local-name()='citation_list']/*[*[local-name()='doi']])")
        registro "$objeto" libro "Referencias" OK "$n" "" \
            "Con DOI: $m. Ninguna pieza tiene DOI: las referencias van en el libro"
    fi

    # --- B. LAS PIEZAS CON DOI ---
    total=$(valor_xpath "$abs" "count(//*[local-name()='content_item'])")
    [[ "$total" =~ ^[0-9]+$ ]] || total=0
    registro "$objeto" libro "Piezas con DOI" INFO "$total" "" \
        "Van solo las piezas con DOI. Sin ninguna, el libro se deposita solo"

    for (( i = 1; i <= total; i++ )); do
        c="(//*[local-name()='content_item'])[$i]"
        id="$(valor_xpath "$abs" "normalize-space($c/*[local-name()='doi_data']/*[local-name()='doi'])")"
        [[ -n "$id" ]] || id="pieza $i"

        valor="$(valor_xpath "$abs" "normalize-space($c/*[local-name()='doi_data']/*[local-name()='resource'])")"
        if [[ "$valor" =~ ^https?://.+/h-.+\.html$ ]]; then
            registro "$objeto" "$id" "Página" OK "$valor" "" "El DOI resuelve a esta página del HTML del libro"
        elif [[ "$valor" =~ ^https?:// ]]; then
            registro "$objeto" "$id" "Página" AVISO "$valor" "url-libro + h-{archivo}.html" \
                "No es una página de pieza del HTML del libro"
        else
            registro "$objeto" "$id" "Página" ERROR "${valor:-ninguna}" "una URL http(s)" ""
        fi

        valor="$(valor_xpath "$abs" "normalize-space($c/*[local-name()='titles']/*[local-name()='title'])")"
        registro "$objeto" "$id" "Título" "$([[ -n "$valor" ]] && echo OK || echo AVISO)" "${valor:-ninguno}" "" ""

        n=$(valor_xpath "$abs" "count($c/*[local-name()='contributors']/*)")
        if [[ "$n" == "0" ]]; then
            registro "$objeto" "$id" "Autores" INFO "ninguno" "" "En una monografía la pieza es del autor del libro"
        else
            m=$(valor_xpath "$abs" "count($c/*[local-name()='contributors']/*[local-name()='person_name'][*[local-name()='ORCID']])")
            registro "$objeto" "$id" "Autores" OK "$n" "" "Con ORCID: $m"
        fi

        if [[ "$(valor_xpath "$abs" "count($c/*[local-name()='pages'])")" != "0" ]]; then
            registro "$objeto" "$id" "Páginas" OK \
                "$(valor_xpath "$abs" "concat($c/*[local-name()='pages']/*[local-name()='first_page'], '-', $c/*[local-name()='pages']/*[local-name()='last_page'])")" "" ""
        else
            registro "$objeto" "$id" "Páginas" AVISO "ninguna" "las de la composición" \
                "Componé el PDF del libro y volvé a generar el depósito"
        fi

        n=$(valor_xpath "$abs" "count($c//*[local-name()='citation'])")
        if [[ "$n" == "0" ]]; then
            registro "$objeto" "$id" "Referencias" INFO "ninguna" "" ""
        else
            m=$(valor_xpath "$abs" "count($c//*[local-name()='citation'][*[local-name()='doi']])")
            registro "$objeto" "$id" "Referencias" OK "$n" "" \
                "Con DOI: $m. Crossref relaciona las citas sobre todo por el DOI"
        fi
    done
}

# ============================================================================
# Función   : validar_crossref_tipo
# Propósito : El tipo crossref: cada archivo de la lista.
# Parámetros: los archivos (rutas absolutas)
# ============================================================================
validar_crossref_tipo() {
    local abs

    esquema_crossref_presente ||
        morir "No está el esquema de Crossref del sistema: $XSD_CROSSREF (o su catálogo, $CATALOGO_CROSSREF, o standard-modules/)"

    for abs in "$@"; do
        abs="$(readlink -f "$abs")"
        [[ "$abs" == "$DIR_PROYECTO/"* ]] || morir "El archivo no está dentro del proyecto: $abs"
        [[ -f "$abs" ]] || morir "No existe: $abs"
        validar_crossref_archivo "$abs"
    done
}

# ============================================================================
# Función   : validar_redalyc_archivo
# Propósito : Los registros de un paquete de Marcalyc.
# Parámetros: $1 ruta absoluta del ZIP
# ============================================================================
validar_redalyc_archivo() {
    local abs="$1" objeto dir peso entradas n nombre medidas ancho alto pdf
    local referidas faltan sobran
    objeto="$(basename "$abs")"
    dir="$DIR_PROYECTO/tmp/validar-redalyc/${objeto%.zip}"

    # --- A. EL ZIP: QUE SE PUEDA LEER Y SU PESO ---
    if ! unzip -tq "$abs" > /dev/null 2>&1; then
        registro "$objeto" archivo "ZIP" ERROR "no se puede leer" "" ""
        return
    fi
    peso=$(stat -c %s "$abs")
    registro "$objeto" archivo "Peso del ZIP" "$( (( peso <= MARCALYC_MAX_ZIP )) && echo OK || echo ERROR)" \
        "$(( peso / 1024 )) KB" "hasta $(( MARCALYC_MAX_ZIP / 1024 )) KB" ""

    # --- B. UN SOLO index.html, EN LA RAÍZ ---
    entradas="$(unzip -Z1 "$abs" 2>/dev/null)"
    n=$(printf '%s\n' "$entradas" | grep -c -i '\.html\?$')
    if [[ "$(printf '%s\n' "$entradas" | grep -cx 'index.html')" == "1" && "$n" == "1" ]]; then
        registro "$objeto" archivo "index.html" OK "uno, en la raíz" "" ""
    else
        registro "$objeto" archivo "index.html" ERROR "$n archivo(s) HTML" "uno solo, index.html, en la raíz" \
            "Marcalyc rechaza un ZIP que no contiene un solo index.html"
        return
    fi
    if printf '%s\n' "$entradas" | grep -q '/'; then
        registro "$objeto" archivo "Carpetas" AVISO "tiene carpetas" "todo en la raíz" \
            "Las imágenes van junto a index.html"
    fi

    rm -rf -- "${dir:?}"
    mkdir -p "$dir" && unzip -q -o "$abs" -d "$dir" 2>/dev/null ||
        { registro "$objeto" archivo "ZIP" ERROR "no se pudo extraer" "" ""; return; }

    # --- C. UTF-8 ---
    if iconv -f UTF-8 -t UTF-8 "$dir/index.html" > /dev/null 2>&1; then
        registro "$objeto" archivo "Codificación" OK "UTF-8" "" ""
    else
        registro "$objeto" archivo "Codificación" ERROR "no es UTF-8 válido" "UTF-8" ""
    fi

    # --- D. LAS IMÁGENES QUE NOMBRA EL HTML Y LAS QUE TRAE EL ZIP ---
    referidas="$(grep -oP '<img[^>]*\ssrc="\K[^"]+' "$dir/index.html" | sort -u)"
    faltan="$(comm -23 <(printf '%s\n' "$referidas" | grep .) <(printf '%s\n' "$entradas" | grep -vx index.html | sort -u))"
    sobran="$(comm -13 <(printf '%s\n' "$referidas" | grep .) <(printf '%s\n' "$entradas" | grep -vx index.html | sort -u))"
    if [[ -z "$faltan" ]]; then
        registro "$objeto" archivo "Imágenes del HTML" OK "$(printf '%s\n' "$referidas" | grep -c .)" "" ""
    else
        registro "$objeto" archivo "Imágenes del HTML" ERROR "faltan $(printf '%s\n' "$faltan" | grep -c .)" "todas en el ZIP" \
            "$(printf '%s ' $faltan)"
    fi
    if [[ -n "$sobran" ]]; then
        registro "$objeto" archivo "Archivos sin usar" INFO "$(printf '%s\n' "$sobran" | grep -c .)" "" "$(printf '%s ' $sobran)"
    fi

    # --- E. CADA IMAGEN ---
    while IFS= read -r nombre; do
        [[ -n "$nombre" && -f "$dir/$nombre" ]] || continue
        if ! marcalyc_formato_imagen "$nombre"; then
            registro "$objeto" imagenes "$nombre" ERROR "formato ${nombre##*.}" "JPG, PNG, GIF o SVG" ""
            continue
        fi
        peso=$(stat -c %s "$dir/$nombre")
        medidas="$(identify -format '%w %h' "$dir/$nombre[0]" 2>/dev/null)"
        read -r ancho alto <<< "$medidas"
        if (( peso > MARCALYC_MAX_IMAGEN )); then
            registro "$objeto" imagenes "$nombre" ERROR "$(( peso / 1024 )) KB" "hasta $(( MARCALYC_MAX_IMAGEN / 1024 )) KB" "${ancho:-?}×${alto:-?} px"
        elif [[ "${nombre,,}" != *.svg ]] && (( ${ancho:-0} > MARCALYC_TOPE_PX || ${alto:-0} > MARCALYC_TOPE_PX )); then
            registro "$objeto" imagenes "$nombre" AVISO "${ancho}×${alto} px" "hasta $MARCALYC_TOPE_PX px" \
                "Marcalyc lo recomienda; $(( peso / 1024 )) KB"
        else
            registro "$objeto" imagenes "$nombre" OK "${ancho:-?}×${alto:-?} px, $(( peso / 1024 )) KB" "" ""
        fi
    done < <(printf '%s\n' "$entradas" | grep -vx index.html)

    # --- F. EL PDF AL LADO ---
    pdf="${abs%.zip}.pdf"
    if [[ -f "$pdf" ]]; then
        peso=$(stat -c %s "$pdf")
        registro "$objeto" archivo "PDF del artículo" "$( (( peso <= MARCALYC_MAX_PDF )) && echo OK || echo ERROR)" \
            "$(( peso / 1024 )) KB" "hasta $(( MARCALYC_MAX_PDF / 1024 )) KB" "$(basename "$pdf")"
    else
        registro "$objeto" archivo "PDF del artículo" AVISO "no está" "$(basename "$pdf")" \
            "Marcalyc acepta el PDF de la revista aparte; generá Redalyc de nuevo"
    fi

    rm -rf -- "${dir:?}"
}

# ============================================================================
# Función   : validar_redalyc_tipo
# Propósito : El tipo redalyc: cada paquete de la lista.
# Parámetros: los archivos (rutas absolutas)
# ============================================================================
validar_redalyc_tipo() {
    local abs
    command -v unzip >/dev/null 2>&1 || morir "Falta unzip (paquete unzip)"
    command -v identify >/dev/null 2>&1 || morir "Falta identify (paquete imagemagick)"
    for abs in "$@"; do
        abs="$(readlink -f "$abs")"
        [[ "$abs" == "$DIR_PROYECTO/"* ]] || morir "El archivo no está dentro del proyecto: $abs"
        [[ -f "$abs" ]] || morir "No existe: $abs"
        validar_redalyc_archivo "$abs"
    done
}

# ============================================================================
# Función   : validar_scielo_archivo
# Propósito : Los registros de un paquete SciELO PS del número.
# Parámetros: $1 ruta absoluta del ZIP
# ============================================================================
validar_scielo_archivo() {
    local abs="$1" objeto dir carpeta entradas xml grupo informe
    local archivo tipo linea mensaje clave
    local -A CANTIDAD=() LINEAS=() TIPO=() GRUPO=() MENSAJE=()
    local -a ORDEN=()
    objeto="$(basename "$abs")"
    carpeta="${objeto%.zip}"
    dir="$DIR_PROYECTO/tmp/validar-scielo/$carpeta"

    # --- A. EL ZIP: QUE SE PUEDA LEER ---
    if ! unzip -tq "$abs" > /dev/null 2>&1; then
        registro "$objeto" paquete "ZIP" ERROR "no se puede leer" "" ""
        return
    fi
    rm -rf -- "${dir:?}"
    mkdir -p "$dir" && unzip -q -o "$abs" -d "$dir" 2>/dev/null ||
        { registro "$objeto" paquete "ZIP" ERROR "no se pudo extraer" "" ""; return; }

    # --- B. LA ESTRUCTURA: UNA CARPETA CON EL NOMBRE DEL NÚMERO ---
    entradas="$(unzip -Z1 "$abs" 2>/dev/null)"
    if printf '%s\n' "$entradas" | grep -qv "^$carpeta/"; then
        registro "$objeto" paquete "Estructura" AVISO "archivos fuera de $carpeta/" "todo en $carpeta/" ""
    else
        registro "$objeto" paquete "Estructura" OK "$carpeta/" "" ""
    fi
    shopt -s nullglob
    local -a XMLS=("$dir/$carpeta"/*.xml)
    shopt -u nullglob
    if (( ${#XMLS[@]} == 0 )); then
        registro "$objeto" paquete "Artículos" ERROR "ningún XML" "un XML por artículo" ""
        rm -rf -- "${dir:?}"
        return
    fi
    registro "$objeto" paquete "Artículos" OK "${#XMLS[@]}" "" ""

    # --- C. EL PDF DE CADA ARTÍCULO, CON EL NOMBRE DEL XML ---
    for xml in "${XMLS[@]}"; do
        grupo="$(basename "${xml%.xml}")"
        if [[ -f "${xml%.xml}.pdf" ]]; then
            registro "$objeto" "$grupo" "PDF" OK "$grupo.pdf" "" ""
        else
            registro "$objeto" "$grupo" "PDF" ERROR "no está" "$grupo.pdf" "SciELO publica el PDF junto al XML"
        fi
    done

    # --- D. packtools: UN REGISTRO POR MENSAJE DISTINTO DE CADA ARTÍCULO ---
    informe="$(validar_sps "${XMLS[@]}")"
    while IFS=$'\t' read -r archivo tipo linea mensaje; do
        [[ -n "$archivo" ]] || continue
        grupo="${archivo%.xml}"
        case "$tipo" in
            ok)        registro "$objeto" "$grupo" "packtools" OK "$mensaje" "" "DTD de JATS 1.1 y reglas sps-1.9" ;;
            nombre_ok) registro "$objeto" "$grupo" "Nombre SPS" OK "$grupo" "" "" ;;
            nombre)    registro "$objeto" "$grupo" "Nombre SPS" ERROR "$grupo" "$mensaje" \
                           "El nombre que arma packtools con ISSN, acrónimo, volumen, número y página" ;;
            activo_ok) registro "$objeto" "$grupo" "$mensaje" OK "está" "" "" ;;
            activo)    registro "$objeto" "$grupo" "$mensaje" ERROR "no está" "en el paquete" "El XML lo nombra" ;;
            error)     registro "$objeto" "$grupo" "packtools" ERROR "no se pudo validar" "" "$mensaje" ;;
            dtd|sps)
                # LOS MENSAJES REPETIDOS SE JUNTAN, CON SUS LÍNEAS
                clave="$grupo"$'\t'"$tipo"$'\t'"$mensaje"
                if [[ -z "${CANTIDAD[$clave]:-}" ]]; then
                    ORDEN+=("$clave")
                    CANTIDAD[$clave]=0
                    LINEAS[$clave]=""
                    TIPO[$clave]="$tipo"
                    GRUPO[$clave]="$grupo"
                    MENSAJE[$clave]="$mensaje"
                fi
                CANTIDAD[$clave]=$(( ${CANTIDAD[$clave]} + 1 ))
                if (( ${CANTIDAD[$clave]} <= UBICACIONES_POR_HALLAZGO )); then
                    LINEAS[$clave]+="${LINEAS[$clave]:+, }$linea"
                fi
                ;;
        esac
    done <<< "$informe"

    for clave in "${ORDEN[@]}"; do
        local detalle
        if [[ "${TIPO[$clave]}" == "dtd" ]]; then
            detalle="DTD de JATS 1.1 Publishing."
        else
            detalle="Reglas de SciELO PS 1.9."
        fi
        detalle+=" Línea(s): ${LINEAS[$clave]}"
        (( ${CANTIDAD[$clave]} > UBICACIONES_POR_HALLAZGO )) &&
            detalle+=" (y $(( ${CANTIDAD[$clave]} - UBICACIONES_POR_HALLAZGO )) más)"
        registro "$objeto" "${GRUPO[$clave]}" "${MENSAJE[$clave]}" ERROR "${CANTIDAD[$clave]} ×" "" "$detalle"
    done

    rm -rf -- "${dir:?}"
}

# ============================================================================
# Función   : validar_scielo_tipo
# Propósito : El tipo scielo: cada paquete de la lista.
# Parámetros: los archivos (rutas absolutas)
# ============================================================================
validar_scielo_tipo() {
    local abs motivo
    command -v unzip >/dev/null 2>&1 || morir "Falta unzip (paquete unzip)"
    # SIN packtools NO HAY VALIDACIÓN: NO SE PUEDE DAR NADA POR BUENO (GV-23)
    motivo="$(packtools_presente)" || morir "No se puede validar SciELO: $motivo"
    for abs in "$@"; do
        abs="$(readlink -f "$abs")"
        [[ "$abs" == "$DIR_PROYECTO/"* ]] || morir "El archivo no está dentro del proyecto: $abs"
        [[ -f "$abs" ]] || morir "No existe: $abs"
        validar_scielo_archivo "$abs"
    done
}

# ============================================================================
# Función   : validar_thoth_tipo
# Propósito : Los registros de cada salida Thoth: libro-a-thoth.xsl
#             (-it:validar) los escribe en TSV, seis campos, y acá pasan al
#             contrato con el nombre del archivo como objeto.
# Parámetros: los archivos (rutas absolutas)
# ============================================================================
validar_thoth_tipo() {
    local abs objeto xsl filas errores grupo comprobacion estado encontrado esperado detalle
    xsl="$DIR_RECURSOS/xslt/libro-a-thoth.xsl"
    command -v java >/dev/null 2>&1 || morir "Falta java"
    [[ -f "$RUTA_SAXON" ]] || morir "Saxon-HE no está en $RUTA_SAXON"
    [[ -f "$xsl" ]]        || morir "Falta la hoja $xsl: reinstalá gbpublisher"
    errores="$DIR_PROYECTO/tmp/validar-thoth.err"

    for abs in "$@"; do
        abs="$(readlink -f "$abs")"
        [[ "$abs" == "$DIR_PROYECTO/"* ]] || morir "El archivo no está dentro del proyecto: $abs"
        [[ -f "$abs" ]] || morir "No existe: $abs"
        objeto="$(basename "$abs")"

        # UN JSON QUE NO SE PUEDE LEER ES UN ERROR DEL ARCHIVO, NO DEL VALIDADOR:
        # VA COMO REGISTRO Y SE SIGUE CON EL PRÓXIMO. LOS MENSAJES DE java VAN
        # APARTE: EN LOS DATOS SOLO LO QUE ESCRIBE LA HOJA
        if ! filas=$(timeout 120 java -jar "$RUTA_SAXON" -xsl:"$xsl" -it:validar \
                       json="file://$abs" 2>"$errores"); then
            registro "$objeto" archivo "JSON" ERROR "no se puede leer" "" \
                "$( (grep -m1 -E 'FOJS|Invalid JSON' "$errores" || grep -m1 'Error' "$errores") | sed 's/^ *//')"
            continue
        fi
        registro "$objeto" archivo "JSON" OK "se lee" "" ""
        # SAXON ANTEPONE LA DECLARACIÓN XML; LOS CAMPOS VACÍOS SON PARTE DEL
        # FORMATO: SE PASA EL TABULADOR A US (0x1F), QUE NO ES ESPACIO PARA read
        while IFS=$'\037' read -r grupo comprobacion estado encontrado esperado detalle; do
            [[ -n "$grupo" ]] || continue
            registro "$objeto" "$grupo" "$comprobacion" "$estado" "$encontrado" "$esperado" "$detalle"
        done < <(sed 's/^<?xml[^>]*?>//' <<< "$filas" | tr '\t' '\037')
    done
    rm -f "$errores"
}

# ============================================================================
# ORQUESTACIÓN
# ============================================================================

# --- 2. ARGUMENTOS ---
if (( $# < 3 )); then
    morir "Uso: $(basename "$0") <tipo> <ruta_proyecto> <archivo> [<archivo>...]"
fi

TIPO="$1"
DIR_PROYECTO="$(readlink -f "${2%/}")"
shift 2

[[ -d "$DIR_PROYECTO" ]]     || morir "No existe el proyecto: $DIR_PROYECTO"
[[ -d "$DIR_PROYECTO/tmp" ]] || morir "El proyecto no tiene carpeta tmp/"
command -v xmllint >/dev/null 2>&1 || morir "Falta xmllint (paquete libxml2-utils)"

# --- 3. EL TIPO ---
case "$TIPO" in
    jats4r) validar_jats4r "$@" ;;
    doaj)   validar_doaj_tipo "$@" ;;
    crossref) validar_crossref_tipo "$@" ;;
    redalyc) validar_redalyc_tipo "$@" ;;
    scielo) validar_scielo_tipo "$@" ;;
    thoth)  validar_thoth_tipo "$@" ;;
    *)      morir "Tipo de validación no reconocido: «$TIPO»" ;;
esac

exit 0
