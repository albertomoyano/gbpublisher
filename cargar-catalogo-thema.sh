#!/usr/bin/env bash
#
# ============================================
# Script    : cargar-catalogo-thema.sh
# Propósito : Carga (o reemplaza) el catálogo Thema de la base de gbpublisher
#             (tabla thema, esquema 2.10.0) desde el archivo JSON que publica
#             EDItEUR. Lo usa la ficha del libro para buscar códigos y para
#             controlar los que se guardan en libro_materia.
#             El catálogo NO viaja con gbpublisher: Thema es gratuito, con la
#             licencia de EDItEUR, y cada instalación lo baja de la fuente
#             (decisión de Alberto, 13/12/2026).
# Uso       : sudo bash cargar-catalogo-thema.sh <thema-en.json> [<thema-es.json>]
#               El primero es la lista en inglés (obligatoria: da los códigos,
#               los padres y la versión). El segundo, opcional, es la misma
#               lista traducida al español: aporta solo los encabezados.
# Formato   : el JSON de EDItEUR: CodeList.ThemaCodes.Code[], cada código con
#             CodeValue, CodeDescription y CodeParent; la versión en
#             CodeList.VersionNumber. Verificado en una muestra del archivo
#             v1.6 publicada en GitHub (petercossey/thema-codes-import) y en
#             el conversor thema2jskos.jq de gbv/jskos-data: fuentes
#             secundarias; editeur.org no es accesible desde el entorno de
#             desarrollo.
# Reglas    : todo o nada: el reemplazo va en una transacción; si algo falla,
#             queda el catálogo anterior. Correrlo dos veces con el mismo
#             archivo deja lo mismo. No toca libro_materia: un código que
#             salga del catálogo nuevo queda en el libro, y la ficha lo marca
#             al guardar. Exige la 2.10.0.
# Cuenta    : la administrativa (sudo mysql), como los scripts de esquema.
# ============================================

set -euo pipefail

# --- 0. CONFIGURACIÓN ---
DB="gbpublisher"
PARCHE="actualizacion-2.10.0"
# LOS CÓDIGOS: LETRAS MAYÚSCULAS, DÍGITOS Y GUIONES (EL CHECK DE libro_materia
# Y LOS 9448 CÓDIGOS DE LA LISTA DE THOTH v1.19.0)
RE_CODIGO='^[0-9A-Z][0-9A-Z-]*$'

if [ -t 1 ]; then
  ROJO=$'\e[0;31m'; VERDE=$'\e[0;32m'; AMBAR=$'\e[0;33m'
  AZUL=$'\e[0;34m'; NEGRITA=$'\e[1m'; RESET=$'\e[0m'
else
  ROJO=""; VERDE=""; AMBAR=""; AZUL=""; NEGRITA=""; RESET=""
fi

info()  { echo "${AZUL}➜${RESET} $*"; }
ok()    { echo "${VERDE}✔${RESET} $*"; }
warn()  { echo "${AMBAR}⚠${RESET} $*"; }
error() { echo "${ROJO}✖${RESET} $*" >&2; }

if [ "$(id -u)" -eq 0 ]; then SUDO=""; else SUDO="sudo"; fi

mysql_adm() {
  $SUDO mysql --default-character-set=utf8mb4 "$@"
}

valor() {
  mysql_adm -N -B -r -e "$1"
}

# EL SQL DEL REEMPLAZO SE ARMA EN UN TEMPORAL QUE SE BORRA AL SALIR
TMP_SQL="$(mktemp --suffix=.sql)"
trap 'rm -f "$TMP_SQL"' EXIT

# --- 1. ARGUMENTOS ---
echo
echo "${NEGRITA}Catálogo Thema de gbpublisher${RESET}"
echo "-----------------------------"
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  echo "Uso: sudo bash $(basename "$0") <thema-en.json> [<thema-es.json>]"
  exit 1
fi
ARCHIVO_EN="$1"
ARCHIVO_ES="${2:-}"
for a in "$ARCHIVO_EN" ${ARCHIVO_ES:+"$ARCHIVO_ES"}; do
  if [ ! -r "$a" ]; then
    error "No se puede leer ${a}."
    exit 1
  fi
done

# --- 2. VERIFICACIONES PREVIAS ---
if ! command -v python3 >/dev/null 2>&1; then
  error "Falta python3: lee el JSON de EDItEUR."
  exit 1
fi
if [ -n "$SUDO" ] && ! sudo -v; then
  error "No se pudieron obtener permisos de administrador (sudo)."
  exit 1
fi
if ! mysql_adm -e "SELECT 1;" >/dev/null 2>&1; then
  error "No se pudo conectar al servidor con la cuenta administrativa."
  exit 1
fi
if [ "$(valor "SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME='thema';")" != "1" ]; then
  error "La base no tiene la tabla thema. Aplique primero actualizar-esquema-2.10.0.sh."
  exit 1
fi
if [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.esquema_version WHERE parche='${PARCHE}';")" = "0" ]; then
  error "Falta la 2.10.0. Aplique primero actualizar-esquema-2.10.0.sh."
  exit 1
fi

# --- 3. LECTURA Y SQL ---
# python3 -I: SIN LOS MÓDULOS DE LA CARPETA ACTUAL. EL RESUMEN VA A stderr
# (CÓDIGOS, VERSIÓN, TRADUCIDOS, DESCARTES) Y EL SQL AL TEMPORAL. LAS
# COMILLAS Y BARRAS SE ESCAPAN COMO LAS LEE MySQL EN UN LITERAL
info "Leyendo ${ARCHIVO_EN}${ARCHIVO_ES:+ y ${ARCHIVO_ES}}…"
if ! RESUMEN="$(python3 -I - "$ARCHIVO_EN" "$ARCHIVO_ES" "$RE_CODIGO" 2>&1 >"$TMP_SQL" <<'PY'
import json, re, sys

def leer(ruta):
    with open(ruta, encoding="utf-8-sig") as f:
        datos = json.load(f)
    lista = datos["CodeList"]
    codigos = lista["ThemaCodes"]["Code"]
    if isinstance(codigos, dict):
        codigos = [codigos]
    version = str(lista.get("VersionNumber") or lista.get("IssueNumber") or "").strip()
    return codigos, version

def literal(texto):
    if texto is None:
        return "NULL"
    t = str(texto)
    t = t.replace("\\", "\\\\").replace("'", "\\'").replace("\n", "\\n").replace("\r", "\\r").replace("\x00", "\\0")
    return "'" + t + "'"

ruta_en, ruta_es, patron = sys.argv[1], sys.argv[2], re.compile(sys.argv[3])
try:
    codigos_en, version = leer(ruta_en)
except (OSError, ValueError, KeyError, TypeError) as e:
    print(f"el archivo en inglés no tiene la forma del JSON de EDItEUR ({type(e).__name__}: {e})", file=sys.stderr)
    sys.exit(2)
if not version:
    print("el archivo en inglés no dice su versión (CodeList.VersionNumber)", file=sys.stderr)
    sys.exit(2)

# LOS ENCABEZADOS EN ESPAÑOL, POR CÓDIGO
es = {}
version_es = ""
if ruta_es:
    try:
        codigos_es, version_es = leer(ruta_es)
    except (OSError, ValueError, KeyError, TypeError) as e:
        print(f"el archivo en español no tiene la forma del JSON de EDItEUR ({type(e).__name__}: {e})", file=sys.stderr)
        sys.exit(2)
    for c in codigos_es:
        v = str(c.get("CodeValue", "")).strip()
        d = str(c.get("CodeDescription", "")).strip()
        if v and d:
            es[v] = d

filas, vistos, malos = [], set(), []
for c in codigos_en:
    v = str(c.get("CodeValue", "")).strip()
    d = str(c.get("CodeDescription", "")).strip()
    p = str(c.get("CodeParent", "") or "").strip()
    # UN CÓDIGO SIN LA FORMA, SIN ENCABEZADO O REPETIDO NO ENTRA
    if not patron.match(v) or len(v) > 20 or not d or v in vistos:
        malos.append(v or "(vacío)")
        continue
    vistos.add(v)
    filas.append("(" + ", ".join([literal(v), literal(d[:500]), literal(es[v][:500]) if v in es else "NULL",
                                  literal(p) if p else "NULL", literal(version)]) + ")")
if not filas:
    print("el archivo en inglés no tiene ningún código válido", file=sys.stderr)
    sys.exit(2)

print("SET NAMES utf8mb4;")
print("START TRANSACTION;")
print("DELETE FROM thema;")
for i in range(0, len(filas), 500):
    print("INSERT INTO thema (codigo, encabezado_en, encabezado_es, padre, version) VALUES")
    print(",\n".join(filas[i:i + 500]) + ";")
print("COMMIT;")

sobran_es = len([v for v in es if v not in vistos])
print(f"{len(filas)}\t{version}\t{sum(1 for v in vistos if v in es)}\t{len(malos)}\t{sobran_es}\t{version_es}\t{' '.join(malos[:5])}", file=sys.stderr)
PY
)"; then
  error "No se pudo leer el catálogo: ${RESUMEN}"
  error "No se modificó nada."
  exit 1
fi

IFS=$'\t' read -r N_CODIGOS VERSION N_ES N_MALOS N_SOBRAN VERSION_ES EJEMPLOS <<< "$RESUMEN"
info "Versión ${VERSION}: ${N_CODIGOS} códigos${ARCHIVO_ES:+, ${N_ES} con encabezado en español}."
if [ "$N_MALOS" != "0" ]; then
  warn "${N_MALOS} código(s) sin la forma esperada, sin encabezado o repetidos no entran (por ejemplo: ${EJEMPLOS})."
fi
if [ -n "$ARCHIVO_ES" ]; then
  if [ "$VERSION_ES" != "$VERSION" ]; then
    warn "El archivo en español es de la versión «${VERSION_ES}» y el inglés de la «${VERSION}»."
  fi
  if [ "$N_SOBRAN" != "0" ]; then
    warn "${N_SOBRAN} código(s) del archivo en español no están en el inglés: se ignoran."
  fi
fi

# --- 4. REEMPLAZO ---
ANTES="$(valor "SELECT COUNT(*) FROM \`${DB}\`.thema;")"
VERSION_ANTES="$(valor "SELECT COALESCE(MAX(version), '') FROM \`${DB}\`.thema;")"
if ! mysql_adm "$DB" < "$TMP_SQL"; then
  error "La carga falló: el catálogo quedó como estaba (${ANTES} códigos${VERSION_ANTES:+, versión ${VERSION_ANTES}})."
  exit 1
fi

# --- 5. VERIFICACIÓN ---
DESPUES="$(valor "SELECT COUNT(*) FROM \`${DB}\`.thema;")"
if [ "$DESPUES" != "$N_CODIGOS" ]; then
  error "Se esperaban ${N_CODIGOS} códigos y la tabla tiene ${DESPUES}."
  exit 1
fi
ok "Catálogo Thema cargado: ${DESPUES} códigos, versión ${VERSION}${VERSION_ANTES:+ (antes: ${ANTES} códigos, versión ${VERSION_ANTES})}."

# --- 6. INFORME: CÓDIGOS DE LOS LIBROS QUE NO ESTÁN EN ESTE CATÁLOGO ---
# SOLO DE LECTURA: NO SE BORRAN. LA FICHA DEL LIBRO LOS MARCA AL GUARDAR
FUERA="$(valor "SELECT COUNT(*) FROM \`${DB}\`.libro_materia lm
  WHERE lm.esquema = 'thema' AND NOT EXISTS (SELECT 1 FROM \`${DB}\`.thema t WHERE t.codigo = lm.codigo);")"
if [ "$FUERA" != "0" ]; then
  warn "${FUERA} código(s) Thema cargados en libros no están en este catálogo:"
  mysql_adm -t "$DB" -e "SELECT lm.id_libro, LEFT(l.titulo_libro, 50) AS libro, lm.codigo
    FROM libro_materia lm JOIN libros_md l ON l.id_libro = lm.id_libro
    WHERE lm.esquema = 'thema' AND NOT EXISTS (SELECT 1 FROM thema t WHERE t.codigo = lm.codigo)
    ORDER BY lm.id_libro, lm.orden;"
fi
echo
