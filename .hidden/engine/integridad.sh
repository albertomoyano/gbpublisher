#!/usr/bin/env bash
# ============================================================================
# Script    : integridad.sh
# Propósito : Controla que estén, y FUNCIONEN, las herramientas de producción
#             que gbpublisher congela en /opt, e instala o repara las que
#             fallen. Lo lanza el menú «Acerca de... → Controlar integridad
#             del sistema» con m_Lanzadora.EjecutarScript, en la terminal del
#             proyecto abierto.
#
# UNA SOLA LISTA, QUE VIVE ACÁ
#   Antes había dos (IntegridadSistema en Gambas y el viejo integridad.sh) y
#   ninguna miraba lo que usa la cadena: el control daba OK con Saxon sin su
#   enlace saxon-he.jar y la generación moría. Esta es la única lista.
#
# QUÉ SE CONGELA EN /opt Y QUÉ NO
#   En /opt, con versión y huella fijas, lo que define el contenido de una
#   salida o el veredicto de una validación, cuando una versión nueva no
#   garantiza el mismo resultado y congelarlo es barato (un JAR, un binario):
#   Saxon-HE, pandoc, epubcheck, veraPDF, packtools, vnu, jing, xindy y
#   LanguageTool. Lo demás lo da el
#   sistema por las dependencias del .deb (Java, TeX Live, xmllint, Python
#   con venv...) y no se controla acá. MySQL tampoco: si la aplicación está
#   abierta con un proyecto, ya se conectó a la base.
#
#   UN CASO APARTE: engine/hyperxmp-add-bytecount.pl (SC-115), COPIA PROPIA
#   DEL SCRIPT DE TeX Live QUE CORRIGE prism:byteCount EN EL PDF DEL LIBRO.
#   VIAJA EN EL .deb, ASÍ QUE NO SE BAJA NI SE REPARA DESDE ACÁ: SE CONTROLA
#   POR SU HUELLA Y, SI NO COINCIDE, SE PIDE REINSTALAR EL PAQUETE.
#
# CONTROL POR FUNCIONAMIENTO, NO POR PRESENCIA
#   No alcanza con que exista el archivo. Cada componente se controla por la
#   huella de lo instalado (la versión exacta) y haciéndolo trabajar: Saxon
#   transforma un XML mínimo, pandoc convierte una línea, etc.
#
# CÓMO SE PIDE LA CONTRASEÑA
#   Con pkexec, que abre una ventana gráfica: con sudo, la línea «[sudo]
#   contraseña para...» se pierde entre los mensajes de la terminal. Todo lo
#   que se puede hacer como usuario común se hace antes (control y descargas)
#   y pkexec se llama UNA vez. pkexec limpia el entorno (sin el HOME del
#   usuario): la parte de root no toca ~/.gbpublisher. Verificado en el
#   TerminalView de FMain (Mint 22): la ventana aparece, la salida de root se
#   ve en la terminal, 0 al autenticar y 126 al cerrar la ventana.
#
# USO
#   integridad.sh                        control y reparación (usuario común)
#   integridad.sh --preparar <dir>       para el instalador (SC-107): controla,
#                                        baja a <dir> lo que falte y deja la
#                                        lista en <dir>/componentes, SIN pedir
#                                        contraseña. Como usuario común
#   integridad.sh --instalar <dir> <c>…  parte de root. La llama pkexec desde
#                                        este mismo script, o el instalador en
#                                        su única fase de root. <dir> tiene
#                                        las descargas; <c> son los componentes
#
# QUIÉN LO LLAMA
#   GBP_LLAMADO_POR=instalador cambia lo que se le pide a la persona cuando
#   algo falla: «vuelva a ejecutar el instalador» en lugar del menú de la
#   aplicación, que en una instalación nueva todavía no existe.
#
# SALIDA (comun.sh, SC-53): 0 todo en orden; 1 algo quedó sin resolver.
# ============================================================================

set -uo pipefail

DIR_ENGINE="$(dirname "$(readlink -f "$0")")"
if ! source "$DIR_ENGINE/comun.sh"; then
    echo "No se pudo cargar $DIR_ENGINE/comun.sh" >&2
    exit 1
fi

# --- 1. LO QUE SE CONGELA: ORIGEN Y HUELLAS ---
# CADA HUELLA SE VERIFICÓ EL 18/11/2026 CONTRA LA INSTALACIÓN DE TRABAJO Y,
# DONDE LO HAY, CONTRA UN TERCERO (FLATHUB EN veraPDF). PARA CAMBIAR DE
# VERSIÓN SE CAMBIAN LAS CUATRO COSAS JUNTAS: URL, HUELLA DE LA DESCARGA,
# HUELLA DE LO INSTALADO Y VERSIÓN ESPERADA

# SAXON-HE 12.9 (SC-52). EL ZIP TRAE EL JAR, lib/ (xmlresolver), doc/ Y
# notices/ EN LA RAÍZ. LA CADENA LLAMA A saxon-he.jar (RUTA_SAXON): EL ENLACE
# LO CREA ESTE SCRIPT
SAXON_DIR="/opt/Saxon-HE"
SAXON_JAR="saxon-he-12.9.jar"
SAXON_URL="https://github.com/Saxonica/Saxon-HE/raw/main/12/Java/SaxonHE12-9J.zip"
SAXON_ZIP_SHA="f2895bef3794112c650a158be27c39a86e88c1717ebb8e0e88067d1f07635d12"
SAXON_JAR_SHA="d07312efb12eab7b1d09c50073e28201b5c50054ae162d0e7b41a0d8ec6e6903"

# PANDOC 3.1.3, EL BINARIO OFICIAL. COMPARADO CON EL DE apt DE MINT 22 SOBRE
# LAS 15 PIEZAS DEL LIBRO DE JENSEN: MISMO XML, BYTE A BYTE
PANDOC_DIR="/opt/pandoc"
PANDOC_URL="https://github.com/jgm/pandoc/releases/download/3.1.3/pandoc-3.1.3-linux-amd64.tar.gz"
PANDOC_TGZ_SHA="74bc434908e4d858b3edbfd6271d2e9e499477837e5df1d630df4e62f113803d"
PANDOC_BIN_SHA="5a953bcbcdc7c36fcb0c263fbb09db8c7b84cfa9ca58e48e321d7edf857a7ee7"

# EPUBCHECK 4.2.6. EL ZIP TRAE TODO DENTRO DE epubcheck-4.2.6/
EPUBCHECK_DIR="/opt/epubcheck"
EPUBCHECK_VERSION="EPUBCheck v4.2.6"
EPUBCHECK_URL="https://github.com/w3c/epubcheck/releases/download/v4.2.6/epubcheck-4.2.6.zip"
EPUBCHECK_ZIP_SHA="3f73c1265cc92e3b53ffda6cd5bbeb58505b2b0c43411c26e74d8df1b193b2c0"
EPUBCHECK_JAR_SHA="e1f650010b0db7b053e74e243688bdf900cbb8df56282012cdbd472e7f821c66"

# VERAPDF 1.30.1. SU INSTALADOR ES GRÁFICO; SIN PREGUNTAS SE CORRE CON
# -options Y UN ARCHIVO DE PROPIEDADES CUYA ÚNICA CLAVE ES INSTALL_PATH (LA
# PLANTILLA QUE GENERA -options-template). /opt/verapdf ES EL PRIMER LUGAR
# DONDE LO BUSCAN LAS SALIDAS (verapdf_comun.sh, m_XML.ValidarPDFA)
VERAPDF_DIR="/opt/verapdf"
VERAPDF_VERSION="veraPDF 1.30.1"
VERAPDF_URL="https://software.verapdf.org/releases/1.30/verapdf-greenfield-1.30.1-installer.zip"
VERAPDF_ZIP_SHA="9f03fc5da454348329f4054256351aa6c6a91683329978e8294f21fe8a5d7abc"

# PACKTOOLS 4.18.2: LO INSTALA instalar_packtools.sh, QUE TIENE LA LISTA DE
# VERSIONES DE SUS DEPENDENCIAS
PACKTOOLS_DIR="/opt/packtools"
PACKTOOLS_VERSION="4.18.2"

# VNU (NU HTML CHECKER) 26.7.3. NO HAY UN ARCHIVO POR VERSIÓN EN LAS RELEASES
# DE GITHUB: SE BAJA DEL PAQUETE vnu-jar DE npm, QUE PUBLICA EL PROPIO
# REPOSITORIO validator/validator DESDE GITHUB ACTIONS. NO HACE FALTA npm: ES
# UN .tgz QUE SOLO TRAE package/build/dist/vnu.jar Y SU LICENCIA. LA HUELLA
# DEL JAR ES LA DEL QUE YA ESTABA EN MINT, IDÉNTICO BYTE A BYTE AL DEL PAQUETE
VNU_DIR="/opt/vnu"
VNU_VERSION="26.7.3"
VNU_URL="https://registry.npmjs.org/vnu-jar/-/vnu-jar-26.7.3.tgz"
VNU_TGZ_SHA="075162071097058ddbe9d5b686366c374e8da1122460915c5516352d5ae60269"
VNU_JAR_SHA="2e2067cb9c23705b3f7185d90e715462398f4c1b7c61756c8aab258eedb3bbb5"

# JING 20220510, EL VALIDADOR RELAX NG DE LOS CANÓNICOS DocBook
# (validar_canonicos.sh, SC-53). ES LA VERSIÓN SOBRE LA QUE SE MIDIÓ EL CORPUS
# (GV-XML-02: EL PAQUETE 20220510-3 DE DEBIAN Y MINT). SE BAJA LA RELEASE
# OFICIAL DE relaxng/jing-trang: SU SHA-1 COINCIDE CON EL .sha1 PUBLICADO EN
# LA MISMA RELEASE. COMPARADA CON EL PAQUETE DE DEBIAN CONTRA EL RNG DE
# DocBook 5.2 (VÁLIDO, IDREF SIN ID, label NO NMTOKEN, ELEMENTO NO ADMITIDO Y
# EL LOTE): MISMOS MENSAJES Y MISMOS CÓDIGOS (30/11/2026). EL ZIP TRAE TODO
# DENTRO DE jing-20220510/; jing.jar BUSCA SUS BIBLIOTECAS (xercesImpl,
# xml-apis, saxon9, isorelax) EN SU MISMA CARPETA, POR EL Class-Path DE SU
# MANIFIESTO: bin/ SE INSTALA ENTERA
JING_DIR="/opt/jing"
JING_VERSION="Jing version 20220510"
JING_URL="https://github.com/relaxng/jing-trang/releases/download/V20220510/jing-20220510.zip"
JING_ZIP_SHA="c1887f5ea6bd90067baafb4cd0d215294781f6fd121b7905c89829d43ea9e280"
JING_JAR_SHA="28cbd7d4605d75453632917a9d4ec039041d4048d88827e4824e4b57694c94ce"
# LAS BIBLIOTECAS DE bin/ TAMBIÉN VAN CON HUELLA: SI FALTA xercesImpl.jar,
# jing NO FALLA, USA EL PARSER DEL JDK (MEDIDO EL 30/11/2026), Y ESA YA NO
# ES LA INSTALACIÓN QUE SE MIDIÓ
declare -A JING_LIBS_SHA=(
    [xercesImpl.jar]="6ae540a7c85c814ac64bea48016b3a6f45c95d4765f547fcc0053dc36c94ed5c"
    [xml-apis.jar]="d404aa881eb9c5f7a4fb546e84ea11506cd417a72b5972e88eff17f43f9f8a64"
    [saxon9.jar]="e9de165ca1bb8234a2f9fc364909b113937417a7f1f23bc9d55066465b7c57b3"
    [isorelax.jar]="171034ff98f1c480bc84029f7a0f5fc57a25adeaf691112a5a251345b81fc5ce"
)

# xindy 2.5.1, EL QUE COMPONE LOS ÍNDICES DEL PDF DE LIBROS
# (compilar_latex_comun.sh). texlive-full NO LO INSTALA: SOLO LO SUGIERE. EL
# PAQUETE DE DEBIAN ESTÁ ATADO AL clisp DE LA DISTRIBUCIÓN (DEPENDE DE
# clisp-memfile-hash-…): OTRA BASE DE MINT ES OTRO BUILD. SE USA EL DE TeX
# Live 2023, AUTÓNOMO: xindy.run ES UN clisp PROPIO (SOLO libc, libm,
# libcrypt Y libdl) Y xindy.mem SU IMAGEN. DOS ARCHIVOS DEL ARCHIVO
# HISTÓRICO DE TeX Live 2023 (tlnet-final, NO CAMBIA): EL PROGRAMA Y LOS
# SCRIPTS CON LOS MÓDULOS. SUS HUELLAS SON LAS DEL texlive.tlpdb DE 2023 Y
# COINCIDEN EN DOS ESPEJOS (UTAH Y TU CHEMNITZ). CON EL names.idx DE DUEK DA
# UN .ind IDÉNTICO BYTE A BYTE AL DEL xindy DE APT (GV-238, 01/12/2026).
# SE INSTALA CON LA ESTRUCTURA DE TeX Live: xindy.pl BUSCA LO SUYO POR RUTAS
# RELATIVAS A SÍ MISMO (../../xindy/modules, xindy.run AL LADO) Y NO TOCA LA
# TeX Live DEL SISTEMA. NECESITA perl, QUE ES DEPENDENCIA DEL .deb
XINDY_DIR="/opt/xindy"
XINDY_VERSION="xindy release: 2.5.1"
XINDY_BASE_URL="https://ftp.math.utah.edu/pub/tex/historic/systems/texlive/2023/tlnet-final/archive"
XINDY_BIN_URL="$XINDY_BASE_URL/xindy.x86_64-linux.tar.xz"
XINDY_BIN_SHA="b2ac9f8f0faf26ce470cb3f8874c07c473e2d0f999d6b69884fc9b9ef6f583ec"
XINDY_MOD_URL="$XINDY_BASE_URL/xindy.tar.xz"
XINDY_MOD_SHA="1127c03cc97abebb655ce3a8771016766bcdfcef4382a738d3cf38aa4708776d"
# LO INSTALADO: EL PROGRAMA, SU IMAGEN, EL LECTOR DE .idx Y LOS DOS SCRIPTS
declare -A XINDY_ARCHIVOS_SHA=(
    [bin/x86_64-linux/xindy.run]="aed527fff09c4756f8c564cb22d5cb7163d4da66379f7b646ea8f05b89381ad0"
    [bin/x86_64-linux/xindy.mem]="fc7aa7d9299e4572735dc69a3333660577b29db7e1a08384f89d1ad8b7151f43"
    [bin/x86_64-linux/tex2xindy]="6e21e7c4de540dc28a8cbb9ad7216bf613f70966b8c6d2f4580e856b32fbb388"
    [texmf-dist/scripts/xindy/xindy.pl]="7444f3797838714a79cabd5fb378d7e883c5063d777baf69dc5ca24d6b8b69bf"
    [texmf-dist/scripts/xindy/texindy.pl]="fc90a33a6f220cea2fb60a285c82df5b1bfdf50b7b1ef2a66d1d419b75897876"
)
# Y LOS 438 MÓDULOS, CON UNA SOLA HUELLA: LA DE LA LISTA ORDENADA DE SUS
# HUELLAS (VER huella_arbol). UN MÓDULO CAMBIADO ORDENA DISTINTO SIN AVISAR
XINDY_MODULOS_SHA="cf738f340f4eb65c02e3830c38e5265aee0c1e7e70992b2506b8325b0a169109"

# LANGUAGETOOL 6.8, EL SEGUNDO CORRECTOR DE LA TAREA «Ortografía» (SC-129).
# SON 28 JAR DE MAVEN CENTRAL, CADA UNO CON SU HUELLA EN languagetool-jars.txt
# (AHÍ ESTÁ POR QUÉ ESOS Y NO UN ZIP). SE CONGELA PORQUE SUS REGLAS CAMBIAN
# CON CADA VERSIÓN: LOS AVISOS QUE UN LIBRO YA DESCARTÓ VOLVERÍAN DISTINTOS
LT_DIR="/opt/languagetool"
LT_VERSION="6.8"
LT_LISTA="$DIR_ENGINE/languagetool-jars.txt"
LT_URL_BASE="https://repo1.maven.org/maven2"

COMPONENTES=(saxon pandoc epubcheck verapdf packtools vnu jing xindy languagetool)

# EL CORRECTOR DE prism:byteCount (SC-115): hyperxmp-add-bytecount 1.1
# (2020-11-20), EL MISMO ARCHIVO QUE INSTALA texlive-latex-extra
# 2023.20240207-1 EN texmf-dist/scripts/hyperxmp/ (HUELLA COMPARADA EN MINT EL
# 29/11/2026). NO VA EN COMPONENTES: NO SE BAJA, VIENE EN EL .deb
BYTECOUNT_PL="$DIR_ENGINE/hyperxmp-add-bytecount.pl"
BYTECOUNT_SHA="234ac499ca23e950c5736892e2a62aa2435dae4c4b977024bec1bcb9f465d33d"

# QUÉ HACER PARA REINTENTAR, SEGÚN QUIÉN LLAMÓ (VER «QUIÉN LO LLAMA»)
if [[ "${GBP_LLAMADO_POR:-}" == "instalador" ]]; then
    REINTENTAR="vuelva a ejecutar el instalador"
else
    REINTENTAR="vuelva a usar «Controlar integridad del sistema»"
fi

# --- 2. CÓMO SE NOMBRA CADA UNO ANTE EL USUARIO ---
# EN LENGUAJE DE OFICIO: QUÉ DEJA DE PODER HACERSE, NO QUÉ ARCHIVO FALTA
declare -A NOMBRE=(
    [saxon]="Saxon-HE 12.9"
    [pandoc]="pandoc 3.1.3"
    [epubcheck]="epubcheck 4.2.6"
    [verapdf]="veraPDF 1.30.1"
    [packtools]="packtools 4.18.2"
    [vnu]="vnu 26.7.3 (validador de HTML)"
    [jing]="jing 20220510 (validador de DocBook)"
    [xindy]="xindy 2.5.1 (índices del PDF)"
    [languagetool]="LanguageTool 6.8 (ortografía)"
)
declare -A SIN_ESTO=(
    [saxon]="sin esto no se genera ninguna salida: XML, HTML, PDF ni EPUB"
    [pandoc]="sin esto los .md no se convierten en el XML canónico"
    [epubcheck]="sin esto los EPUB se generan pero no se validan"
    [verapdf]="sin esto no se puede comprobar que los PDF cumplan PDF/A"
    [packtools]="sin esto no se validan los paquetes para SciELO"
    [vnu]="sin esto no se genera el HTML: no se lo podría validar"
    [jing]="sin esto los canónicos de libros se generan pero no se validan contra el esquema DocBook"
    [xindy]="sin esto no se genera el PDF de los libros: no se pueden componer los índices"
    [languagetool]="sin esto no funciona la tarea «Ortografía» de «Asistente»; las salidas se generan igual"
)

# ============================================================================
# Función   : huella
# Propósito : Imprime el sha256 de un archivo, o nada si no se puede leer.
# ============================================================================
huella() {
    sha256sum "$1" 2>/dev/null | cut -d ' ' -f 1
}

# ============================================================================
# Función   : huella_arbol
# Propósito : Una sola huella para todos los archivos de una carpeta: la de
#             la lista de sus huellas, ordenada por ruta relativa. Cambia si
#             cambia, falta o sobra cualquier archivo
# Parámetros: $1 — la carpeta
# Retorna   : la huella por stdout; vacío si la carpeta no existe
# ============================================================================
huella_arbol() {
    [[ -d "$1" ]] || return 0
    # RUTAS RELATIVAS Y ORDEN DE BYTES (LC_ALL=C): LA MISMA HUELLA EN
    # CUALQUIER CARPETA Y CON CUALQUIER IDIOMA DEL SISTEMA
    ( cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum ) |
        sha256sum | cut -d ' ' -f 1
}

# ============================================================================
# Funciones : controlar_<componente>
# Propósito : Responden si el componente está en su versión y funciona.
#             Dejan en MOTIVO, para la terminal, por qué no.
# Retorna   : 0 en orden; 1 no
# Nota      : CORREN COMO USUARIO COMÚN, QUE ES COMO LOS USA LA CADENA: UN
#             ARCHIVO QUE SOLO root PUEDE LEER FALLA ACÁ Y NO EN UNA SALIDA
# ============================================================================
controlar_saxon() {
    local jar salida
    if [[ ! -e "$SAXON_DIR/saxon-he.jar" ]]; then
        MOTIVO="no está $SAXON_DIR/saxon-he.jar"
        return 1
    fi
    # EL ENLACE TIENE QUE LLEVAR A LA VERSIÓN DEL PROYECTO
    jar="$(readlink -f "$SAXON_DIR/saxon-he.jar")"
    if [[ "$(huella "$jar")" != "$SAXON_JAR_SHA" ]]; then
        MOTIVO="saxon-he.jar no es la versión 12.9 (lleva a ${jar##*/})"
        return 1
    fi
    # Y TIENE QUE TRANSFORMAR: ESTO PRUEBA TAMBIÉN JAVA Y lib/
    printf '<a/>' > "$PRUEBAS/t.xml"
    printf '<xsl:stylesheet version="2.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform"><xsl:template match="/">ok</xsl:template></xsl:stylesheet>' > "$PRUEBAS/t.xsl"
    salida="$(timeout 60 java -jar "$SAXON_DIR/saxon-he.jar" -s:"$PRUEBAS/t.xml" -xsl:"$PRUEBAS/t.xsl" 2>&1)"
    if [[ "$salida" != *">ok"* ]]; then
        MOTIVO="Saxon no transformó el XML de prueba"
        return 1
    fi
    return 0
}

controlar_pandoc() {
    local bin="$PANDOC_DIR/bin/pandoc" salida
    if [[ ! -x "$bin" ]]; then
        MOTIVO="no está $bin"
        return 1
    fi
    if [[ "$(huella "$bin")" != "$PANDOC_BIN_SHA" ]]; then
        MOTIVO="$bin no es el binario oficial de la 3.1.3"
        return 1
    fi
    salida="$(printf '*a*\n' | timeout 60 "$bin" -f markdown -t docbook5 2>&1)"
    if [[ "$salida" != *"<emphasis>a</emphasis>"* ]]; then
        MOTIVO="pandoc no convirtió el texto de prueba"
        return 1
    fi
    # colorear_codigo.sh LO USA COMO INTÉRPRETE DE Lua
    if [[ "$(timeout 60 "$bin" lua -e 'print("ok")' 2>&1)" != "ok" ]]; then
        MOTIVO="«pandoc lua» no responde"
        return 1
    fi
    return 0
}

controlar_epubcheck() {
    local jar="$EPUBCHECK_DIR/epubcheck.jar" salida
    if [[ ! -f "$jar" ]]; then
        MOTIVO="no está $jar"
        return 1
    fi
    if [[ "$(huella "$jar")" != "$EPUBCHECK_JAR_SHA" ]]; then
        MOTIVO="$jar no es la versión 4.2.6"
        return 1
    fi
    # SIN ARCHIVO, epubcheck IGUAL CARGA SUS lib/ E IMPRIME LA VERSIÓN
    salida="$(timeout 60 java -jar "$jar" --version 2>&1)"
    if [[ "$salida" != *"$EPUBCHECK_VERSION"* ]]; then
        MOTIVO="epubcheck no arrancó"
        return 1
    fi
    return 0
}

controlar_verapdf() {
    local bin="$VERAPDF_DIR/verapdf" salida
    if [[ ! -x "$bin" ]]; then
        MOTIVO="no está $bin"
        return 1
    fi
    salida="$(timeout 120 "$bin" --version 2>&1)"
    if [[ "$salida" != *"$VERAPDF_VERSION"* ]]; then
        MOTIVO="no responde como $VERAPDF_VERSION"
        return 1
    fi
    return 0
}

controlar_packtools() {
    local py="$PACKTOOLS_DIR/bin/python" salida
    if [[ ! -x "$py" ]]; then
        MOTIVO="no está el entorno $PACKTOOLS_DIR"
        return 1
    fi
    # TRAS UN CAMBIO DEL PYTHON DEL SISTEMA EL ENTORNO QUEDA ROTO: FALLA ACÁ
    # Y SE RECONSTRUYE, QUE ES LO QUE CORRESPONDE
    # stderr AFUERA: UN AVISO DE PYTHON NO TIENE QUE PARECER OTRA VERSIÓN
    salida="$(timeout 120 "$py" -I -c 'import packtools.version as v; from packtools import catalogs, stylechecker; print(v.__version__)' 2>/dev/null)"
    if [[ "$salida" != "$PACKTOOLS_VERSION" ]]; then
        MOTIVO="el entorno no carga packtools $PACKTOOLS_VERSION"
        return 1
    fi
    return 0
}

controlar_vnu() {
    local jar="$VNU_DIR/vnu.jar" salida
    if [[ ! -f "$jar" ]]; then
        MOTIVO="no está $jar"
        return 1
    fi
    if [[ "$(huella "$jar")" != "$VNU_JAR_SHA" ]]; then
        MOTIVO="$jar no es la versión $VNU_VERSION"
        return 1
    fi
    # --version IMPRIME «26.7.3 (ff14d46)»: SE COMPARA EL COMIENZO
    salida="$(timeout 60 java -jar "$jar" --version 2>/dev/null)"
    if [[ "$salida" != "$VNU_VERSION "* ]]; then
        MOTIVO="vnu no arrancó"
        return 1
    fi
    # Y TIENE QUE VALIDAR: UNA PÁGINA HTML5 CORRECTA, CON aside Y details
    # (LO QUE xmllint NO ENTIENDE), DA CÓDIGO 0. SE MIRA SOLO EL CÓDIGO: vnu
    # ESCRIBE SUS MENSAJES EN stderr, DONDE JAVA TAMBIÉN AVISA «Picked up
    # JAVA_TOOL_OPTIONS» SI ESA VARIABLE ESTÁ PUESTA
    printf '<!DOCTYPE html>\n<html lang="es"><head><meta charset="utf-8"><title>t</title></head><body><aside><p>a</p></aside><details><summary>s</summary>d</details></body></html>\n' > "$PRUEBAS/t.html"
    if ! timeout 120 java -jar "$jar" --errors-only "$PRUEBAS/t.html" >/dev/null 2>&1; then
        MOTIVO="vnu no validó la página de prueba"
        return 1
    fi
    return 0
}

controlar_jing() {
    local jar="$JING_DIR/bin/jing.jar" salida lib
    if [[ ! -f "$jar" ]]; then
        MOTIVO="no está $jar"
        return 1
    fi
    if [[ "$(huella "$jar")" != "$JING_JAR_SHA" ]]; then
        MOTIVO="$jar no es la versión 20220510"
        return 1
    fi
    # LAS BIBLIOTECAS QUE CARGA POR SU MANIFIESTO: UNA FALTANTE NO HACE
    # FALLAR A jing, ASÍ QUE SE CONTROLAN UNA POR UNA (VER JING_LIBS_SHA)
    for lib in "${!JING_LIBS_SHA[@]}"; do
        if [[ "$(huella "$JING_DIR/bin/$lib")" != "${JING_LIBS_SHA[$lib]}" ]]; then
            MOTIVO="falta o cambió $JING_DIR/bin/$lib"
            return 1
        fi
    done
    # SIN ARGUMENTOS IMPRIME «Jing version 20220510» Y EL USO, CON CÓDIGO
    # DISTINTO DE 0: SE MIRA SOLO EL TEXTO
    salida="$(timeout 60 java -jar "$jar" 2>&1)"
    if [[ "$salida" != *"$JING_VERSION"* ]]; then
        MOTIVO="jing no arrancó"
        return 1
    fi
    # Y TIENE QUE VALIDAR EN LOS DOS SENTIDOS: UN DOCUMENTO CORRECTO DA 0 Y UNO
    # INCORRECTO DA UN ERROR CON LA RUTA ADELANTE, QUE ES LO QUE LEE
    # validar_canonicos.sh PARA ATRIBUIRLO A CADA ARCHIVO
    printf '<element name="a" xmlns="http://relaxng.org/ns/structure/1.0"><text/></element>\n' > "$PRUEBAS/t.rng"
    printf '<a>x</a>\n' > "$PRUEBAS/t-bien.xml"
    printf '<b/>\n' > "$PRUEBAS/t-mal.xml"
    if ! timeout 60 java -jar "$jar" "$PRUEBAS/t.rng" "$PRUEBAS/t-bien.xml" >/dev/null 2>&1; then
        MOTIVO="jing rechazó el documento de prueba correcto"
        return 1
    fi
    salida="$(timeout 60 java -jar "$jar" "$PRUEBAS/t.rng" "$PRUEBAS/t-mal.xml" 2>&1)"
    if [[ "$salida" != *"t-mal.xml:"*"error:"* ]]; then
        MOTIVO="jing no detectó el error del documento de prueba"
        return 1
    fi
    return 0
}

controlar_xindy() {
    local xindy="$XINDY_DIR/bin/x86_64-linux/xindy" rel salida
    if [[ ! -e "$xindy" ]]; then
        MOTIVO="no está $xindy"
        return 1
    fi
    # EL PROGRAMA, SU IMAGEN Y LOS SCRIPTS, UNO POR UNO
    for rel in "${!XINDY_ARCHIVOS_SHA[@]}"; do
        if [[ "$(huella "$XINDY_DIR/$rel")" != "${XINDY_ARCHIVOS_SHA[$rel]}" ]]; then
            MOTIVO="falta o cambió $XINDY_DIR/$rel"
            return 1
        fi
    done
    if [[ "$(huella_arbol "$XINDY_DIR/texmf-dist/xindy/modules")" != "$XINDY_MODULOS_SHA" ]]; then
        MOTIVO="los módulos de $XINDY_DIR no son los de la versión 2.5.1"
        return 1
    fi
    salida="$(timeout 60 "$xindy" --version 2>&1)"
    if [[ "$salida" != *"$XINDY_VERSION"* ]]; then
        MOTIVO="xindy no arrancó (¿falta perl?)"
        return 1
    fi
    # Y TIENE QUE ORDENAR EN ESPAÑOL CON LA INVOCACIÓN DE LA CADENA
    # (compilar_latex_comun.sh, SIN gbindice.xdy): EL GRUPO «Ñ» SOLO APARECE
    # SI -L spanish-modern -C utf8 CARGÓ EL MÓDULO ESPAÑOL; SIN ÉL, Ñandú
    # QUEDA EN LA N, DESPUÉS DE Nuñez (MEDIDO, 01/12/2026; GV-158)
    printf '%s\n' '\indexentry{Ávila|hyperpage}{3}' '\indexentry{Absalón|hyperpage}{xii}' \
        '\indexentry{Ñandú|hyperpage}{5}' '\indexentry{Nuñez|hyperpage}{4}' > "$PRUEBAS/t.idx"
    rm -f "$PRUEBAS/t.ind"
    ( cd "$PRUEBAS" && timeout 60 "$xindy" -M texindy -M page-ranges -M word-order \
        -M book-order -L spanish-modern -C utf8 -o t.ind -I latex t.idx >/dev/null 2>&1 )
    if [[ ! -f "$PRUEBAS/t.ind" ]] || ! grep -qF '\lettergroup{Ñ}' "$PRUEBAS/t.ind"; then
        MOTIVO="xindy no ordenó en español el índice de prueba"
        return 1
    fi
    return 0
}

# ============================================================================
# Función   : huellas_languagetool
# Propósito : La lista de huellas en el formato de sha256sum -c, con el nombre
#             del JAR sin su ruta de Maven: en /opt están todos juntos
# ============================================================================
huellas_languagetool() {
    sed -n -E 's|^([0-9a-f]{64})  .*/([^/]+)$|\1  \2|p' "$LT_LISTA"
}

controlar_languagetool() {
    local salida esperados presentes
    if [[ ! -r "$LT_LISTA" ]]; then
        MOTIVO="falta $LT_LISTA: reinstale el paquete .deb"
        return 1
    fi
    if [[ ! -d "$LT_DIR" ]]; then
        MOTIVO="no está $LT_DIR"
        return 1
    fi
    if ! ( cd "$LT_DIR" && huellas_languagetool | sha256sum -c --status --strict ) 2>/dev/null; then
        MOTIVO="faltan o cambiaron archivos de $LT_DIR"
        return 1
    fi
    # java CARGA TODOS LOS JAR DE LA CARPETA: UNO DE OTRA VERSIÓN AL LADO
    # CAMBIARÍA LAS REGLAS SIN QUE FALLE NINGUNA HUELLA
    esperados="$(huellas_languagetool | wc -l)"
    presentes="$(find "$LT_DIR" -maxdepth 1 -name '*.jar' | wc -l)"
    if [[ "$presentes" != "$esperados" ]]; then
        MOTIVO="en $LT_DIR hay $presentes archivos .jar y tienen que ser $esperados"
        return 1
    fi
    # Y TIENE QUE CORREGIR: LA ORTOGRAFÍA (prestamo) Y UNA REGLA (mi papa)
    printf 'Mi papa pidió un prestamo ayer.\n' > "$PRUEBAS/t-lt.txt"
    salida="$(timeout 120 java -cp "$LT_DIR/*" org.languagetool.commandline.Main \
        -l es-AR --json -c UTF-8 "$PRUEBAS/t-lt.txt" 2>/dev/null)"
    if [[ "$salida" != *MORFOLOGIK_RULE_ES* || "$salida" != *'"PAPA"'* ]]; then
        MOTIVO="LanguageTool no encontró los errores del texto de prueba"
        return 1
    fi
    return 0
}

# ============================================================================
# Función   : controlar_todo
# Propósito : Controla cada componente e informa una línea por cada uno.
#             Deja en FALTAN los que fallaron.
# ============================================================================
controlar_todo() {
    local c
    FALTAN=()
    for c in "${COMPONENTES[@]}"; do
        MOTIVO=""
        if "controlar_$c"; then
            ok "${NOMBRE[$c]}"
        else
            fallo "${NOMBRE[$c]}: ${SIN_ESTO[$c]}"
            tenue "  ($MOTIVO)"
            FALTAN+=("$c")
        fi
    done
}

# ============================================================================
# Función   : descargar
# Propósito : Baja un archivo y controla su huella antes de aceptarlo.
# Parámetros: $1 URL  $2 destino  $3 sha256 esperado  $4 nombre legible
# ============================================================================
descargar() {
    local url="$1" destino="$2" esperada="$3" nombre="$4"
    local codigo
    tenue "bajando $nombre"
    curl -fL --retry 2 --connect-timeout 20 --max-time 900 --progress-bar -o "$destino" "$url"
    codigo=$?
    # SIN RED, curl DICE «Could not resolve host» Y SALE CON 6, 7 O 28: PARA
    # ESTOS USUARIOS ESO TIENE QUE LEERSE COMO «NO HAY INTERNET»
    case "$codigo" in
        0)         ;;
        6|7|28|35) morir "No hay conexión a internet. Conéctese y $REINTENTAR." ;;
        *)         morir "No se pudo bajar $nombre (curl, código $codigo). Inténtelo más tarde: $REINTENTAR." ;;
    esac
    if [[ "$(huella "$destino")" != "$esperada" ]]; then
        morir "Lo que se bajó de $nombre no es el archivo esperado (la huella no coincide). No se instaló nada."
    fi
    ok "$nombre bajado y verificado"
}

# ============================================================================
# Función   : bajar_si_falta
# Propósito : Para --preparar: baja un archivo salvo que ya esté en la carpeta
#             con su huella. Así el instalador retoma una preparación cortada
# Parámetros: $1 URL  $2 destino  $3 sha256 esperado  $4 nombre legible
# ============================================================================
bajar_si_falta() {
    if [[ "$(huella "$2")" == "$3" ]]; then
        ok "$4 ya estaba bajado y verificado"
    else
        descargar "$@"
    fi
}

# ============================================================================
# Función   : bajar_languagetool
# Propósito : Baja los JAR de la lista a una carpeta. El que ya está con su
#             huella no se repite: una bajada cortada se retoma
# Parámetros: $1 carpeta de destino
# ============================================================================
bajar_languagetool() {
    local destino="$1" huella_jar ruta jar
    mkdir -p "$destino" || morir "No se pudo crear la carpeta $destino"
    while read -r huella_jar ruta; do
        [[ "$huella_jar" =~ ^[0-9a-f]{64}$ ]] || continue
        jar="${ruta##*/}"
        [[ "$(huella "$destino/$jar")" == "$huella_jar" ]] && continue
        descargar "$LT_URL_BASE/$ruta" "$destino/$jar" "$huella_jar" "LanguageTool: $jar"
    done < "$LT_LISTA"
}

# ============================================================================
# Función   : dejar_de_root
# Propósito : Lo que se instala en /opt queda de root y legible por todos: la
#             cadena corre como usuario común y nadie lo cambia sin permiso.
#             Se aplica al terminar CADA componente: si uno posterior falla,
#             los anteriores ya quedaron utilizables.
# Parámetros: $1 carpeta instalada
# ============================================================================
dejar_de_root() {
    chown -R root:root "$1"
    chmod -R a+rX "$1"
}

# ============================================================================
# Funciones : instalar_<componente>
# Propósito : Parte de root. Reemplazan la carpeta del componente por una
#             instalación limpia desde la descarga, que se vuelve a verificar.
# Nota      : SE REEMPLAZA ENTERA Y NO SE PARCHEA: UNA INSTALACIÓN A MANO A
#             MEDIAS (EL JAR SIN SU ENLACE) ES JUSTO LO QUE SE QUIERE QUITAR.
#             SOLO LLEGA ACÁ UN COMPONENTE QUE FALLÓ SU CONTROL.
# ============================================================================
instalar_saxon() {
    rm -rf -- "${SAXON_DIR:?}"
    mkdir -p "$SAXON_DIR"
    unzip -q -o "$DESCARGAS/saxon.zip" -d "$SAXON_DIR" || morir "No se pudo descomprimir Saxon-HE"
    # RELATIVO: SIGUE VALIENDO SI ALGUIEN MUEVE LA CARPETA
    ln -sfn "$SAXON_JAR" "$SAXON_DIR/saxon-he.jar"
    dejar_de_root "$SAXON_DIR"
    ok "Saxon-HE 12.9 en $SAXON_DIR, con el enlace saxon-he.jar"
}

instalar_pandoc() {
    rm -rf -- "${PANDOC_DIR:?}"
    mkdir -p "$PANDOC_DIR"
    # EL TARBALL TRAE TODO DENTRO DE pandoc-3.1.3/: QUEDA /opt/pandoc/bin/pandoc
    tar -xzf "$DESCARGAS/pandoc.tar.gz" -C "$PANDOC_DIR" --strip-components=1 ||
        morir "No se pudo descomprimir pandoc"
    dejar_de_root "$PANDOC_DIR"
    ok "pandoc 3.1.3 en $PANDOC_DIR"
}

instalar_epubcheck() {
    local tmp
    tmp="$(mktemp -d)"
    unzip -q -o "$DESCARGAS/epubcheck.zip" -d "$tmp" || morir "No se pudo descomprimir epubcheck"
    rm -rf -- "${EPUBCHECK_DIR:?}"
    mv "$tmp/epubcheck-4.2.6" "$EPUBCHECK_DIR"
    rm -rf -- "$tmp"
    dejar_de_root "$EPUBCHECK_DIR"
    ok "epubcheck 4.2.6 en $EPUBCHECK_DIR"
}

instalar_verapdf() {
    local tmp salida
    tmp="$(mktemp -d)"
    unzip -q -o "$DESCARGAS/verapdf.zip" -d "$tmp" || morir "No se pudo descomprimir veraPDF"
    printf 'INSTALL_PATH=%s\n' "$VERAPDF_DIR" > "$tmp/vera.properties"
    rm -rf -- "${VERAPDF_DIR:?}"
    tenue "corriendo el instalador de veraPDF"
    # EL INSTALADOR HABLA MUCHO: SOLO SE MUESTRA SI FALLA
    if ! salida="$(cd "$tmp/verapdf-greenfield-1.30.1" && ./verapdf-install -options "$tmp/vera.properties" 2>&1)"; then
        mostrar_cola "$salida"
        rm -rf -- "$tmp"
        morir "El instalador de veraPDF falló"
    fi
    rm -rf -- "$tmp"
    dejar_de_root "$VERAPDF_DIR"
    ok "veraPDF 1.30.1 en $VERAPDF_DIR"
}

instalar_vnu() {
    local tmp
    tmp="$(mktemp -d)"
    tar -xzf "$DESCARGAS/vnu.tgz" -C "$tmp" || morir "No se pudo descomprimir vnu"
    [[ -f "$tmp/package/build/dist/vnu.jar" ]] || morir "El paquete de vnu no trae vnu.jar"
    rm -rf -- "${VNU_DIR:?}"
    mkdir -p "$VNU_DIR"
    # EL JAR Y SU LICENCIA (MIT): EL RESTO DEL PAQUETE ES EL ENVOLTORIO DE npm
    mv "$tmp/package/build/dist/vnu.jar" "$VNU_DIR/vnu.jar"
    mv "$tmp/package/LICENSE" "$VNU_DIR/LICENSE" 2>/dev/null
    rm -rf -- "$tmp"
    dejar_de_root "$VNU_DIR"
    ok "vnu $VNU_VERSION en $VNU_DIR"
}

instalar_jing() {
    local tmp
    tmp="$(mktemp -d)"
    unzip -q -o "$DESCARGAS/jing.zip" -d "$tmp" || morir "No se pudo descomprimir jing"
    [[ -f "$tmp/jing-20220510/bin/jing.jar" ]] || morir "El paquete de jing no trae bin/jing.jar"
    rm -rf -- "${JING_DIR:?}"
    # LA CARPETA ENTERA: bin/ (jing.jar Y SUS BIBLIOTECAS, QUE BUSCA AL LADO)
    # Y LO DEMÁS DE LA RELEASE (doc/, lib/, src.zip, LA LICENCIA)
    mv "$tmp/jing-20220510" "$JING_DIR"
    rm -rf -- "$tmp"
    dejar_de_root "$JING_DIR"
    ok "jing 20220510 en $JING_DIR"
}

instalar_xindy() {
    local tmp
    tmp="$(mktemp -d)"
    # LOS DOS ARCHIVOS SE DESCOMPRIMEN EN LA MISMA CARPETA: JUNTOS ARMAN LA
    # ESTRUCTURA DE TeX Live (bin/x86_64-linux, texmf-dist, tlpkg), QUE ES
    # LA QUE xindy.pl ESPERA ALREDEDOR DE SÍ
    tar -xJf "$DESCARGAS/xindy-programa.tar.xz" -C "$tmp" || morir "No se pudo descomprimir el programa xindy"
    tar -xJf "$DESCARGAS/xindy-modulos.tar.xz" -C "$tmp" || morir "No se pudieron descomprimir los módulos de xindy"
    [[ -f "$tmp/bin/x86_64-linux/xindy.run" && -d "$tmp/texmf-dist/xindy/modules" ]] ||
        morir "Los paquetes de xindy no traen lo esperado"
    rm -rf -- "${XINDY_DIR:?}"
    mv "$tmp" "$XINDY_DIR"
    dejar_de_root "$XINDY_DIR"
    ok "xindy 2.5.1 en $XINDY_DIR"
}

instalar_languagetool() {
    local jar
    rm -rf -- "${LT_DIR:?}"
    mkdir -p "$LT_DIR"
    # SOLO LOS DE LA LISTA: SI EN LA CARPETA DE DESCARGAS QUEDÓ OTRO, NO ENTRA
    while read -r _ jar; do
        cp -- "$DESCARGAS/languagetool/$jar" "$LT_DIR/$jar" || morir "No se pudo copiar $jar"
    done < <(huellas_languagetool)
    dejar_de_root "$LT_DIR"
    ok "LanguageTool $LT_VERSION en $LT_DIR"
}

instalar_packtools() {
    GBP_ANIDADO=1 bash "$DIR_ENGINE/instalar_packtools.sh" ||
        morir "No se pudo instalar packtools"
}

# ============================================================================
# Función   : modo_root
# Propósito : La parte que corre como root, por pkexec. Verifica de nuevo las
#             descargas (entre la bajada y este momento pasó una ventana de
#             contraseña) e instala cada componente pedido.
# Parámetros: $1 carpeta de descargas; $2… componentes
# ============================================================================
modo_root() {
    local c
    (( EUID == 0 )) || morir "La instalación tiene que correr como administrador."
    DESCARGAS="$1"
    shift

    for c in "$@"; do
        case "$c" in
            saxon)     [[ "$(huella "$DESCARGAS/saxon.zip")" == "$SAXON_ZIP_SHA" ]] ;;
            pandoc)    [[ "$(huella "$DESCARGAS/pandoc.tar.gz")" == "$PANDOC_TGZ_SHA" ]] ;;
            epubcheck) [[ "$(huella "$DESCARGAS/epubcheck.zip")" == "$EPUBCHECK_ZIP_SHA" ]] ;;
            verapdf)   [[ "$(huella "$DESCARGAS/verapdf.zip")" == "$VERAPDF_ZIP_SHA" ]] ;;
            vnu)       [[ "$(huella "$DESCARGAS/vnu.tgz")" == "$VNU_TGZ_SHA" ]] ;;
            jing)      [[ "$(huella "$DESCARGAS/jing.zip")" == "$JING_ZIP_SHA" ]] ;;
            xindy)     [[ "$(huella "$DESCARGAS/xindy-programa.tar.xz")" == "$XINDY_BIN_SHA" &&
                          "$(huella "$DESCARGAS/xindy-modulos.tar.xz")" == "$XINDY_MOD_SHA" ]] ;;
            languagetool) ( cd "$DESCARGAS/languagetool" && huellas_languagetool | sha256sum -c --status --strict ) ;;
            packtools) true ;;
            *)         morir "Componente desconocido: $c" ;;
        esac || morir "La descarga de ${NOMBRE[$c]} cambió antes de instalarse. No se instaló nada."
    done

    for c in "$@"; do
        "instalar_$c"
    done

    exit "$SALIDA_OK"
}

# ============================================================================
# EJECUCIÓN
# ============================================================================

# --- 3. LA PARTE DE root ---
if [[ "${1:-}" == "--instalar" ]]; then
    shift
    (( $# >= 2 )) || morir "Uso: $(basename "$0") --instalar <carpeta> <componente>…"
    modo_root "$@"
fi

# --- 3 BIS. LA PREPARACIÓN PARA EL INSTALADOR (SC-107) ---
# CONTROL Y DESCARGAS COMO USUARIO COMÚN, SIN pkexec: EL INSTALADOR PIDE UNA
# SOLA CONTRASEÑA PARA TODO Y LLAMA A --instalar EN SU FASE DE root. EN UNA
# INSTALACIÓN NUEVA ESTE SCRIPT SALE DEL .deb DESCOMPRIMIDO Y TODAVÍA NO HAY
# JAVA NI PYTHON: LOS CONTROLES FALLAN Y SE BAJA TODO, QUE ES LO QUE
# CORRESPONDE. POR ESO ACÁ SOLO SE EXIGE LO QUE USAN LAS DESCARGAS
if [[ "${1:-}" == "--preparar" ]]; then
    [[ -n "${2:-}" ]] || morir "Uso: $(basename "$0") --preparar <carpeta>"
    TRABAJO="$2"
    mkdir -p "$TRABAJO" || morir "No se pudo crear la carpeta $TRABAJO"
    for comando in curl sha256sum timeout; do
        command -v "$comando" >/dev/null 2>&1 || morir "Falta el programa «$comando»."
    done
    # LAS PRUEBAS SE BORRAN AL SALIR; LAS DESCARGAS QUEDAN PARA --instalar.
    # UNA DESCARGA YA HECHA Y CON SU HUELLA NO SE REPITE: SI SE CORTA, LA
    # PRÓXIMA CORRIDA DEL INSTALADOR RETOMA
    PRUEBAS="$(mktemp -d /tmp/gbp-integridad.XXXXXX)" || morir "No se pudo crear una carpeta temporal"
    trap 'rm -rf -- "$PRUEBAS"' EXIT
    encabezado "Integridad del sistema: preparación"
    paso "Herramientas de producción"
    controlar_todo 2>/dev/null
    paso "Descargas"
    : > "$TRABAJO/componentes"
    for c in "${FALTAN[@]}"; do
        # UN COMPONENTE PUEDE TENER MÁS DE UN ARCHIVO (xindy: EL PROGRAMA Y
        # LOS MÓDULOS); CADA UNO CON SU HUELLA
        case "$c" in
            saxon)     bajar_si_falta "$SAXON_URL" "$TRABAJO/saxon.zip" "$SAXON_ZIP_SHA" "Saxon-HE 12.9" ;;
            pandoc)    bajar_si_falta "$PANDOC_URL" "$TRABAJO/pandoc.tar.gz" "$PANDOC_TGZ_SHA" "pandoc 3.1.3" ;;
            epubcheck) bajar_si_falta "$EPUBCHECK_URL" "$TRABAJO/epubcheck.zip" "$EPUBCHECK_ZIP_SHA" "epubcheck 4.2.6" ;;
            verapdf)   bajar_si_falta "$VERAPDF_URL" "$TRABAJO/verapdf.zip" "$VERAPDF_ZIP_SHA" "veraPDF 1.30.1" ;;
            vnu)       bajar_si_falta "$VNU_URL" "$TRABAJO/vnu.tgz" "$VNU_TGZ_SHA" "vnu 26.7.3" ;;
            jing)      bajar_si_falta "$JING_URL" "$TRABAJO/jing.zip" "$JING_ZIP_SHA" "jing 20220510" ;;
            xindy)     bajar_si_falta "$XINDY_BIN_URL" "$TRABAJO/xindy-programa.tar.xz" "$XINDY_BIN_SHA" "xindy 2.5.1 (programa)"
                       bajar_si_falta "$XINDY_MOD_URL" "$TRABAJO/xindy-modulos.tar.xz" "$XINDY_MOD_SHA" "xindy 2.5.1 (módulos)" ;;
            languagetool) bajar_languagetool "$TRABAJO/languagetool" ;;
            packtools) tenue "packtools se baja durante la instalación (GitHub y PyPI)" ;;
        esac
        echo "$c" >> "$TRABAJO/componentes"
    done
    (( ${#FALTAN[@]} == 0 )) && ok "No hay nada que instalar."
    terminar
fi

encabezado "Integridad del sistema"

# --- 4. LO QUE ESTE SCRIPT NECESITA PARA TRABAJAR ---
# TODO ES DEPENDENCIA DEL .deb: SI FALTA, LA INSTALACIÓN DE gbpublisher ESTÁ
# INCOMPLETA Y ESTO NO LO PUEDE ARREGLAR
paso "Herramientas del sistema"
faltan_base=()
for comando in java curl unzip tar sha256sum timeout pkexec python3; do
    command -v "$comando" >/dev/null 2>&1 || faltan_base+=("$comando")
done
if (( ${#faltan_base[@]} > 0 )); then
    morir "Faltan herramientas que instala gbpublisher: ${faltan_base[*]}. Reinstale el paquete .deb de gbpublisher."
fi
ok "Java, curl, unzip y Python presentes"

# EL CORRECTOR DE prism:byteCount VIENE EN EL .deb: SI FALTA O CAMBIÓ, ESTE
# SCRIPT NO LO PUEDE REPONER (VER «QUÉ SE CONGELA EN /opt Y QUÉ NO»)
if [[ "$(huella "$BYTECOUNT_PL")" != "$BYTECOUNT_SHA" ]]; then
    morir "Falta o fue modificado $BYTECOUNT_PL: sin él, el PDF de los libros declara un tamaño falso. Reinstale el paquete .deb de gbpublisher."
fi
ok "Corrector de prism:byteCount (hyperxmp-add-bytecount 1.1)"

# CARPETA DE TRABAJO: PRUEBAS Y DESCARGAS. LA BORRA LA SALIDA DEL SCRIPT,
# TAMBIÉN SI FALLA. LA PARTE DE root SOLO LA LEE
TRABAJO="$(mktemp -d /tmp/gbp-integridad.XXXXXX)" || morir "No se pudo crear una carpeta temporal"
trap 'rm -rf -- "$TRABAJO"' EXIT
PRUEBAS="$TRABAJO/pruebas"
mkdir -p "$PRUEBAS"

# --- 5. CONTROL ---
paso "Herramientas de producción"
controlar_todo

if (( ${#FALTAN[@]} == 0 )); then
    echo
    ok "Todo en orden: no hay nada que instalar."
    terminar
fi

# --- 6. DESCARGAS, COMO USUARIO COMÚN ---
paso "Descargas"
for c in "${FALTAN[@]}"; do
    case "$c" in
        saxon)     descargar "$SAXON_URL" "$TRABAJO/saxon.zip" "$SAXON_ZIP_SHA" "Saxon-HE 12.9" ;;
        pandoc)    descargar "$PANDOC_URL" "$TRABAJO/pandoc.tar.gz" "$PANDOC_TGZ_SHA" "pandoc 3.1.3" ;;
        epubcheck) descargar "$EPUBCHECK_URL" "$TRABAJO/epubcheck.zip" "$EPUBCHECK_ZIP_SHA" "epubcheck 4.2.6" ;;
        verapdf)   descargar "$VERAPDF_URL" "$TRABAJO/verapdf.zip" "$VERAPDF_ZIP_SHA" "veraPDF 1.30.1" ;;
        vnu)       descargar "$VNU_URL" "$TRABAJO/vnu.tgz" "$VNU_TGZ_SHA" "vnu 26.7.3" ;;
        jing)      descargar "$JING_URL" "$TRABAJO/jing.zip" "$JING_ZIP_SHA" "jing 20220510" ;;
        xindy)     descargar "$XINDY_BIN_URL" "$TRABAJO/xindy-programa.tar.xz" "$XINDY_BIN_SHA" "xindy 2.5.1 (programa)"
                   descargar "$XINDY_MOD_URL" "$TRABAJO/xindy-modulos.tar.xz" "$XINDY_MOD_SHA" "xindy 2.5.1 (módulos)" ;;
        languagetool) bajar_languagetool "$TRABAJO/languagetool" ;;
        packtools) tenue "packtools se baja durante la instalación (GitHub y PyPI)" ;;
    esac
done
# --- 7. INSTALACIÓN: UNA SOLA VENTANA DE CONTRASEÑA ---
paso "Instalación"
echo
printf '  %s➜ Se abre una ventana que pide su contraseña. Escríbala y acepte.%s\n' "$C_AVISO" "$C_RESET"
echo
pkexec /bin/bash "$DIR_ENGINE/integridad.sh" --instalar "$TRABAJO" "${FALTAN[@]}"
codigo=$?
case "$codigo" in
    0)   ;;
    126) morir "Se cerró la ventana de la contraseña: no se instaló nada. Cuando quiera, $REINTENTAR." ;;
    127) morir "No se obtuvo permiso de administrador: no se instaló nada. La contraseña tiene que ser la de un usuario administrador de esta computadora." ;;
    *)   morir "La instalación no terminó (código $codigo). El motivo está más arriba." ;;
esac

# --- 8. CONTROL FINAL: LO MISMO QUE AL PRINCIPIO ---
paso "Control final"
controlar_todo
if (( ${#FALTAN[@]} > 0 )); then
    morir "Quedaron herramientas sin resolver. Copie lo que muestra la terminal y envíeselo a quien le da soporte."
fi
echo
ok "Todo en orden: las herramientas de producción quedaron instaladas."
terminar
