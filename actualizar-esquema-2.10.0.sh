#!/usr/bin/env bash
#
# ============================================
# Script    : actualizar-esquema-2.10.0.sh
# Propósito : Actualización 2.10.0 de la base de gbpublisher. EL TÍTULO
#             ORIGINAL DEL CAPÍTULO, ALINEADO CON EL DEL LIBRO (decisión de
#             Alberto del 13/12/2026):
#               capitulos.titulo_traducido   → titulo_original (MISMA
#                 POSICIÓN; ES EL TÍTULO EN EL IDIOMA DE ORIGEN DE UNA PIEZA
#                 TRADUCIDA, COMO libros_md.titulo_original)
#               capitulos.idioma_titulo_traducido → SE BORRA: EL IDIOMA DEL
#                 TÍTULO ORIGINAL ES idioma_original (2.9.0)
#               capitulos.subtitulo_original → NUEVA, AL FINAL (SC-22)
#               libros_md.subtitulo_original → NUEVA, AL FINAL (SC-22)
#             Y LAS MATERIAS DEL LIBRO (mismo día, misma decisión):
#               thema         → TABLA NUEVA: el catálogo Thema de EDItEUR.
#                 Queda VACÍA: la llena cargar-catalogo-thema.sh con el
#                 archivo que se baja de EDItEUR
#               libro_materia → TABLA NUEVA: los códigos Thema y BISAC de
#                 cada libro, en orden (1 = materia principal). Sin FK al
#                 catálogo: recargarlo en otra versión no rompe las filas;
#                 el control lo hace la aplicación al guardar
#             El campo del capítulo venía de la revista (el trans-title de
#             JATS, título en otro idioma para los indexadores) y en el libro
#             no tenía uso propio: el informe de Thoth del 13/12/2026 (fila
#             11) mostró el título original cargado ahí.
# Uso       : sudo bash actualizar-esquema-2.10.0.sh
# Reglas    : BBDD_LEEME.md §5 y SC-22. IDEMPOTENTE (DECIDE POR
#             information_schema); respaldo verificado; verificación
#             posterior; sin efecto si ya está aplicado. Exige la 2.9.0.
# Frenos    : un capítulo con título traducido que NO es el original (idioma
#             distinto de idioma_original, o sin idioma_original): se
#             perdería el dato. Se resuelve con la aplicación actual (cargar
#             el idioma original o vaciar el título traducido) y se vuelve a
#             correr. También frena una VIEW que use las columnas viejas.
# Orden     : JUNTO CON LA APLICACIÓN NUEVA, EN TODOS LOS PUESTOS. La
#             validación de arranque (m_ConexionBD.ValidarEsquemaBD) exige la
#             cantidad exacta de columnas: libros_md pasa de 82 a 83 (la
#             cuenta de capitulos queda en 78: una sale y otra entra).
# Después   : sudo bash cargar-catalogo-thema.sh <thema-en.json> [<thema-es.json>]
# Volver    : el script escribe junto al respaldo un
#             gbpublisher-volver-2.10.0-*.sql que deshace el cambio sin
#             tocar el resto (los subtítulos originales cargados después se
#             pierden). El respaldo completo queda por las dudas.
# ============================================

set -euo pipefail

# --- 0. CONFIGURACIÓN ---
DB="gbpublisher"
PARCHE="actualizacion-2.10.0"
PREVIO="actualizacion-2.9.0"
DESCRIPCION="capitulos.titulo_original (antes titulo_traducido), subtitulo_original en capitulos y libros_md, tablas thema y libro_materia"
# EL RESPALDO VA A LA CARPETA DEL USUARIO QUE PIDIÓ EL PERMISO, NO A LA DE
# root: CON sudo, HOME ES /root (GV-235, MEDIDO EN MINT 22). sudo DEJA
# SUDO_USER Y pkexec DEJA PKEXEC_UID. GBP_DIR_RESPALDOS LO FIJA QUIEN LLAMA
USUARIO_RESPALDO="${SUDO_USER:-}"
if [ -z "$USUARIO_RESPALDO" ] && [ -n "${PKEXEC_UID:-}" ]; then
  USUARIO_RESPALDO="$(id -nu "$PKEXEC_UID" 2>/dev/null || true)"
fi
HOME_RESPALDO="$HOME"
if [ -n "$USUARIO_RESPALDO" ]; then
  HOME_RESPALDO="$(getent passwd "$USUARIO_RESPALDO" | cut -d: -f6 || true)"
  [ -n "$HOME_RESPALDO" ] || HOME_RESPALDO="$HOME"
fi
DIR_RESPALDO="${GBP_DIR_RESPALDOS:-${HOME_RESPALDO}/gbpublisher-respaldos}"

# AL SALIR, POR DONDE SEA, LA CARPETA Y LOS RESPALDOS QUEDAN A NOMBRE DE ESE
# USUARIO: SIN ESTO SERÍAN DE root Y NO LOS PODRÍA ABRIR NI BORRAR
entregar_respaldos() {
  if [ -n "$USUARIO_RESPALDO" ] && [ "$(id -u)" -eq 0 ] && [ -d "$DIR_RESPALDO" ]; then
    chown -R "${USUARIO_RESPALDO}:" "$DIR_RESPALDO" 2>/dev/null || true
  fi
}
trap entregar_respaldos EXIT

# LAS DEFINICIONES: EL TEXTO COMO EL titulo_traducido DE HOY (TEXT), EL
# SUBTÍTULO COMO EL subtitulo DE LA MISMA TABLA (VARCHAR(500))
DEF_TITULO="TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL COMMENT 'Título en el idioma original si la pieza es una traducción; su idioma es idioma_original (2.10.0)'"
DEF_SUBTITULO_CAP="VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT 'Subtítulo en el idioma original; solo con titulo_original (2.10.0)'"
DEF_SUBTITULO_LIB="VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT 'Subtítulo en el idioma original; solo con titulo_original (2.10.0)'"
# LAS TABLAS NUEVAS. LOS CÓDIGOS EN utf8mb4_bin: «dnt» NO ES «DNT». EL CHECK
# DE libro_materia ES LA FORMA DE CADA ESQUEMA (THEMA: LETRAS, DÍGITOS Y
# GUIONES, COMO LOS 9448 CÓDIGOS DE LA LISTA DE THOTH v1.19.0; BISAC: TRES
# LETRAS Y SEIS DÍGITOS, COMO EL CONTROL DE THOTH)
SQL_THEMA="CREATE TABLE thema (
  codigo VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL COMMENT 'Código Thema (CodeValue)',
  encabezado_en VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL COMMENT 'Encabezado en inglés (CodeDescription)',
  encabezado_es VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT 'Encabezado en español, si se cargó la traducción',
  padre VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin DEFAULT NULL COMMENT 'Código padre (CodeParent); NULL en la raíz',
  version VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL COMMENT 'Versión del catálogo (VersionNumber)',
  PRIMARY KEY (codigo)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='Catálogo Thema de EDItEUR (2.10.0); lo llena cargar-catalogo-thema.sh';"
SQL_LIBRO_MATERIA="CREATE TABLE libro_materia (
  id_libro INT NOT NULL,
  esquema ENUM('thema','bisac') CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL COMMENT 'El orden del ENUM es el del canónico',
  orden SMALLINT NOT NULL COMMENT '1 = materia principal del esquema',
  codigo VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  PRIMARY KEY (id_libro, esquema, orden),
  UNIQUE KEY uk_libro_materia_codigo (id_libro, esquema, codigo),
  CONSTRAINT fk_libro_materia_libro FOREIGN KEY (id_libro) REFERENCES libros_md (id_libro) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT chk_libro_materia_orden CHECK (orden >= 1),
  CONSTRAINT chk_libro_materia_codigo CHECK ((esquema = 'thema' AND regexp_like(codigo, '^[0-9A-Z][0-9A-Z-]*\$', 'c'))
    OR (esquema = 'bisac' AND regexp_like(codigo, '^[A-Z]{3}[0-9]{6}\$', 'c')))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='Códigos Thema y BISAC de cada libro (2.10.0)';"

# LA VUELTA ATRÁS REPONE LAS COLUMNAS VIEJAS CON SU DEFINICIÓN DEL BASELINE 2.0.0
DEF_TITULO_VIEJO="TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL"
DEF_IDIOMA_VIEJO="VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL"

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

# -r (raw): SIN ÉL, EL MODO -B DUPLICA LAS BARRAS DE UN VALOR CON APÓSTROFO
valor() {
  mysql_adm -N -B -r -e "$1"
}

existe_tabla() {
  valor "SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME='$1';"
}

existe_columna() {
  valor "SELECT COUNT(*) FROM information_schema.COLUMNS
    WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME='$1' AND COLUMN_NAME='$2';"
}

columnas() {
  valor "SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME='$1';"
}

ultima_columna() {
  valor "SELECT COLUMN_NAME FROM information_schema.COLUMNS
    WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME='$1' ORDER BY ORDINAL_POSITION DESC LIMIT 1;"
}

# --- 1. BIENVENIDA ---
echo
echo "${NEGRITA}Actualización del esquema de gbpublisher a 2.10.0${RESET}"
echo "---------------------------------------------------"
echo "El título traducido del capítulo pasa a ser su título original (como en el libro)"
echo "y el libro y el capítulo suman el subtítulo original."
echo "${AMBAR}La aplicación nueva y esta actualización van juntas, en todos los puestos.${RESET}"
echo

# --- 2. VERIFICACIONES PREVIAS ---
if ! command -v mysql >/dev/null 2>&1 || ! command -v mysqldump >/dev/null 2>&1; then
  error "Faltan los clientes mysql o mysqldump."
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

if [ "$(existe_tabla esquema_version)" != "1" ]; then
  error "La base no tiene la tabla esquema_version: no parece instalada desde un baseline."
  exit 1
fi

if [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.esquema_version WHERE parche='${PREVIO}';")" = "0" ]; then
  error "Falta la 2.9.0. Aplique primero actualizar-esquema-2.9.0.sh."
  exit 1
fi

for t in capitulos libros_md; do
  if [ "$(existe_tabla "$t")" != "1" ]; then
    error "No existe la tabla ${t}. No se modificó nada."
    exit 1
  fi
done

# --- 3. ESTADO REAL (information_schema, NO esquema_version) ---
# CADA CAMBIO SE DECIDE POR SÍ MISMO: UNA CORRIDA INTERRUMPIDA SE RETOMA
HAY_VIEJO_TITULO="$(existe_columna capitulos titulo_traducido)"
HAY_VIEJO_IDIOMA="$(existe_columna capitulos idioma_titulo_traducido)"
HAY_SUB_CAP="$(existe_columna capitulos subtitulo_original)"
HAY_SUB_LIB="$(existe_columna libros_md subtitulo_original)"

CAMBIOS_CAP=""
if [ "$HAY_VIEJO_TITULO" = "1" ]; then
  CAMBIOS_CAP="CHANGE COLUMN titulo_traducido titulo_original ${DEF_TITULO}"
fi
if [ "$HAY_VIEJO_IDIOMA" = "1" ]; then
  CAMBIOS_CAP="${CAMBIOS_CAP:+${CAMBIOS_CAP}, }DROP COLUMN idioma_titulo_traducido"
fi
if [ "$HAY_SUB_CAP" = "0" ]; then
  # SIN AFTER: VA AL FINAL (SC-22)
  CAMBIOS_CAP="${CAMBIOS_CAP:+${CAMBIOS_CAP}, }ADD COLUMN subtitulo_original ${DEF_SUBTITULO_CAP}"
fi
CAMBIOS_LIB=""
if [ "$HAY_SUB_LIB" = "0" ]; then
  CAMBIOS_LIB="ADD COLUMN subtitulo_original ${DEF_SUBTITULO_LIB}"
fi
HAY_THEMA="$(existe_tabla thema)"
HAY_LIBRO_MATERIA="$(existe_tabla libro_materia)"

if [ -z "$CAMBIOS_CAP" ] && [ -z "$CAMBIOS_LIB" ] && [ "$HAY_THEMA" = "1" ] && [ "$HAY_LIBRO_MATERIA" = "1" ]; then
  ok "El título original, los subtítulos originales y las tablas de materias ya están."
else
  [ "$HAY_VIEJO_TITULO" = "0" ] || info "capitulos: titulo_traducido pasa a llamarse titulo_original, en su lugar."
  [ "$HAY_VIEJO_IDIOMA" = "0" ] || info "capitulos: se borra idioma_titulo_traducido (el idioma es idioma_original)."
  [ "$HAY_SUB_CAP" = "1" ] || info "capitulos: agrega subtitulo_original al final."
  [ "$HAY_SUB_LIB" = "1" ] || info "libros_md: agrega subtitulo_original al final."
  [ "$HAY_THEMA" = "1" ] || info "crea la tabla thema (el catálogo; queda vacía hasta cargarlo)."
  [ "$HAY_LIBRO_MATERIA" = "1" ] || info "crea la tabla libro_materia (los códigos Thema y BISAC de cada libro)."

  # --- 4. FRENOS ---
  FRENO=0
  # UN TÍTULO TRADUCIDO QUE NO ES EL ORIGINAL SE PERDERÍA: SU IDIOMA NO ES EL
  # DE ORIGEN (O LA PIEZA NO DICE SER UNA TRADUCCIÓN). <=> COMPARA CON NULL
  if [ "$HAY_VIEJO_TITULO" = "1" ]; then
    if [ "$HAY_VIEJO_IDIOMA" = "1" ]; then
      COND="NULLIF(TRIM(c.titulo_traducido), '') IS NOT NULL
        AND NOT (c.idioma_original IS NOT NULL AND c.idioma_titulo_traducido <=> c.idioma_original)"
    else
      # CORRIDA INTERRUMPIDA ENTRE EL DROP Y EL CHANGE: NO PASA CON UN SOLO
      # ALTER, PERO SI PASA, EL IDIOMA YA ES idioma_original
      COND="NULLIF(TRIM(c.titulo_traducido), '') IS NOT NULL AND c.idioma_original IS NULL"
    fi
    if ! N_AJENOS="$(valor "SELECT COUNT(*) FROM \`${DB}\`.capitulos c WHERE ${COND};")"; then
      error "No se pudo leer capitulos. No se modificó nada."
      exit 1
    fi
    if [ "$N_AJENOS" != "0" ]; then
      error "Hay ${N_AJENOS} pieza(s) con un título traducido que no es el título original:"
      if [ "$HAY_VIEJO_IDIOMA" = "1" ]; then
        mysql_adm -t "$DB" -e "SELECT c.id_capitulo, c.nombre_archivo, LEFT(c.titulo_traducido, 50) AS titulo_traducido,
          c.idioma_titulo_traducido AS idioma_titulo, c.idioma_original
          FROM capitulos c WHERE ${COND} ORDER BY c.id_libro, c.nombre_archivo;"
      else
        mysql_adm -t "$DB" -e "SELECT c.id_capitulo, c.nombre_archivo, LEFT(c.titulo_traducido, 50) AS titulo_traducido
          FROM capitulos c WHERE ${COND} ORDER BY c.id_libro, c.nombre_archivo;"
      fi
      echo "  Con la aplicación actual, en cada pieza: si es una traducción, elija su idioma original"
      echo "  (el mismo del título); si no lo es, vacíe el título traducido. Después vuelva a correr este script."
      FRENO=1
    fi
  fi
  # UNA VIEW QUE USE UNA COLUMNA QUE CAMBIA QUEDA ROTA (ERROR 1356 AL LEERLA)
  for c in titulo_traducido idioma_titulo_traducido; do
    VISTAS="$(valor "SELECT GROUP_CONCAT(TABLE_NAME) FROM information_schema.VIEWS
      WHERE TABLE_SCHEMA='${DB}' AND VIEW_DEFINITION LIKE '%\`capitulos\`.\`${c}\`%';")"
    if [ -n "$VISTAS" ] && [ "$VISTAS" != "NULL" ]; then
      error "La columna capitulos.${c} la usa: ${VISTAS}"
      FRENO=1
    fi
  done
  if [ "$FRENO" = "1" ]; then
    error "No se modificó nada."
    exit 1
  fi

  # --- 5. INFORME: LO QUE PASA A TÍTULO ORIGINAL Y LO QUE VA A FALLAR ---
  N_PASAN=0
  if [ "$HAY_VIEJO_TITULO" = "1" ]; then
    N_PASAN="$(valor "SELECT COUNT(*) FROM \`${DB}\`.capitulos WHERE NULLIF(TRIM(titulo_traducido), '') IS NOT NULL;")"
    info "${N_PASAN} pieza(s) con título traducido pasan a tener título original (el mismo texto)."
  fi
  # LAS CONSULTAS GUARDADAS DE Estadísticas: SU TEXTO NO SE TOCA, PERO LAS QUE
  # NOMBRAN LA COLUMNA VIEJA VAN A FALLAR (titulo_traducido ES TAMBIÉN DE
  # articulos: LA BÚSQUEDA PUEDE TRAER ALGUNA QUE NO USA capitulos)
  if [ "$(existe_tabla consultas)" = "1" ]; then
    N_CONSULTAS="$(valor "SELECT COUNT(*) FROM \`${DB}\`.consultas WHERE editor_consultas REGEXP 'titulo_traducido';")"
    if [ "$N_CONSULTAS" != "0" ]; then
      warn "${N_CONSULTAS} consulta(s) guardada(s) nombran titulo_traducido. Revíselas en Estadísticas:"
      mysql_adm -t "$DB" -e "SELECT id, nombre FROM consultas WHERE editor_consultas REGEXP 'titulo_traducido';"
    fi
  fi

  # --- 6. CONFIRMACIÓN ---
  echo
  if [ "${GBP_SIN_PREGUNTAS:-0}" = "1" ]; then
    # LO LLAMA EL INSTALADOR, QUE YA PIDIÓ LA CONFIRMACIÓN (SC-107)
    RESPUESTA="SI"
  else
    read -r -p "Para continuar, escriba SI en mayúsculas: " RESPUESTA
  fi
  if [ "$RESPUESTA" != "SI" ]; then
    warn "Cancelado. No se modificó nada."
    exit 0
  fi

  # --- 7. RESPALDO PREVIO VERIFICADO ---
  mkdir -p "$DIR_RESPALDO"
  MARCA="$(date '+%Y%m%d-%H%M%S')"
  RESPALDO="${DIR_RESPALDO}/gbpublisher-antes-2.10.0-${MARCA}.sql"
  VOLVER_SQL="${DIR_RESPALDO}/gbpublisher-volver-2.10.0-${MARCA}.sql"
  info "Respaldo en ${RESPALDO}"

  $SUDO mysqldump --single-transaction --routines --triggers --events \
    --default-character-set=utf8mb4 "$DB" > "$RESPALDO"

  if [ ! -s "$RESPALDO" ]; then
    error "El respaldo quedó vacío. No se modificó nada."
    exit 1
  fi
  if ! tail -n 1 "$RESPALDO" | grep -q "Dump completed"; then
    error "El respaldo no terminó completo (falta la marca final). No se modificó nada."
    exit 1
  fi
  if ! grep -q "CREATE TABLE \`capitulos\`" "$RESPALDO"; then
    error "El respaldo no contiene la tabla capitulos. No se modificó nada."
    exit 1
  fi
  ok "Respaldo verificado ($(du -h "$RESPALDO" | cut -f1))."

  # --- 8. LA VUELTA ATRÁS, ANTES DE TOCAR NADA ---
  # DESHACE SOLO ESTE CAMBIO: EL TÍTULO VUELVE A titulo_traducido EN SU LUGAR,
  # SU IDIOMA SE REPONE DESDE idioma_original Y SE BORRAN LOS SUBTÍTULOS Y
  # LAS DOS TABLAS DE MATERIAS (LOS CÓDIGOS CARGADOS SE PIERDEN)
  cat > "$VOLVER_SQL" <<SQL
-- VUELTA ATRÁS DE LA ACTUALIZACIÓN 2.10.0 (generado el ${MARCA})
-- sudo mysql ${DB} < $(basename "$VOLVER_SQL")
ALTER TABLE capitulos
  CHANGE COLUMN titulo_original titulo_traducido ${DEF_TITULO_VIEJO},
  ADD COLUMN idioma_titulo_traducido ${DEF_IDIOMA_VIEJO} AFTER titulo_traducido,
  DROP COLUMN subtitulo_original;
UPDATE capitulos SET idioma_titulo_traducido = idioma_original
  WHERE NULLIF(TRIM(titulo_traducido), '') IS NOT NULL;
ALTER TABLE libros_md DROP COLUMN subtitulo_original;
DROP TABLE IF EXISTS libro_materia;
DROP TABLE IF EXISTS thema;
DELETE FROM esquema_version WHERE parche = '${PARCHE}';
SQL
  ok "Vuelta atrás escrita en ${VOLVER_SQL}"

  FILAS_CAP="$(valor "SELECT COUNT(*) FROM \`${DB}\`.capitulos;")"
  FILAS_LIB="$(valor "SELECT COUNT(*) FROM \`${DB}\`.libros_md;")"
  COLS_LIB="$(columnas libros_md)"

  # --- 9. LOS CAMBIOS ---
  # UN SOLO ALTER POR TABLA: EN MySQL 8 EL DDL ES ATÓMICO, Y LA TABLA NO QUEDA
  # A MEDIAS ENTRE EL CAMBIO DE NOMBRE Y EL BORRADO DEL IDIOMA
  if [ -n "$CAMBIOS_CAP" ]; then
    mysql_adm "$DB" -e "ALTER TABLE capitulos ${CAMBIOS_CAP};"
    ok "capitulos actualizada."
  fi
  if [ -n "$CAMBIOS_LIB" ]; then
    mysql_adm "$DB" -e "ALTER TABLE libros_md ${CAMBIOS_LIB};"
    ok "libros_md actualizada."
  fi
  if [ "$HAY_THEMA" = "0" ]; then
    mysql_adm "$DB" -e "$SQL_THEMA"
    ok "Tabla thema creada (vacía: cárguela con cargar-catalogo-thema.sh)."
  fi
  if [ "$HAY_LIBRO_MATERIA" = "0" ]; then
    mysql_adm "$DB" -e "$SQL_LIBRO_MATERIA"
    ok "Tabla libro_materia creada."
  fi

  # --- 10. VERIFICACIÓN POSTERIOR ---
  FALLA=""
  [ "$(existe_columna capitulos titulo_original)" = "1" ] || FALLA="falta capitulos.titulo_original"
  [ "$(existe_columna capitulos titulo_traducido)" = "0" ] || FALLA="sigue capitulos.titulo_traducido"
  [ "$(existe_columna capitulos idioma_titulo_traducido)" = "0" ] || FALLA="sigue capitulos.idioma_titulo_traducido"
  [ "$(ultima_columna capitulos)" = "subtitulo_original" ] || FALLA="capitulos.subtitulo_original no quedó al final"
  [ "$(ultima_columna libros_md)" = "subtitulo_original" ] || FALLA="libros_md.subtitulo_original no quedó al final"
  [ "$(columnas capitulos)" = "78" ] || FALLA="capitulos quedó con $(columnas capitulos) columnas y se esperaban 78"
  if [ "$HAY_SUB_LIB" = "0" ] && [ "$(columnas libros_md)" != "$((COLS_LIB + 1))" ]; then
    FALLA="libros_md quedó con $(columnas libros_md) columnas"
  fi
  [ "$(columnas thema)" = "5" ] || FALLA="thema quedó con $(columnas thema) columnas y se esperaban 5"
  [ "$(columnas libro_materia)" = "4" ] || FALLA="libro_materia quedó con $(columnas libro_materia) columnas y se esperaban 4"
  [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.capitulos;")" = "$FILAS_CAP" ] || FALLA="capitulos cambió de cantidad de filas"
  [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.libros_md;")" = "$FILAS_LIB" ] || FALLA="libros_md cambió de cantidad de filas"
  if [ "$HAY_VIEJO_TITULO" = "1" ]; then
    N_DESPUES="$(valor "SELECT COUNT(*) FROM \`${DB}\`.capitulos WHERE NULLIF(TRIM(titulo_original), '') IS NOT NULL;")"
    [ "$N_DESPUES" = "$N_PASAN" ] || FALLA="${N_PASAN} títulos antes y ${N_DESPUES} después"
  fi
  # LAS VIEW SIGUEN LEYÉNDOSE
  for v in $(valor "SELECT TABLE_NAME FROM information_schema.VIEWS WHERE TABLE_SCHEMA='${DB}';"); do
    if ! mysql_adm "$DB" -e "SELECT 1 FROM \`${v}\` LIMIT 1;" >/dev/null 2>&1; then
      FALLA="la vista ${v} quedó rota"
    fi
  done
  if [ -n "$FALLA" ]; then
    error "Verificación fallida: ${FALLA}. NO se registra la actualización."
    echo "  Para volver: sudo mysql ${DB} < ${RESPALDO}"
    exit 1
  fi
  ok "Verificación correcta: capitulos 78 y libros_md $(columnas libros_md) columnas, thema y libro_materia creadas; filas, títulos y vistas intactos."
  echo
  info "Para volver atrás:"
  echo "  sudo mysql ${DB} < ${VOLVER_SQL}"
  echo "  (o el respaldo completo: sudo mysql ${DB} < ${RESPALDO})"
fi

# --- 11. REGISTRO ---
if [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.esquema_version WHERE parche='${PARCHE}';")" = "0" ]; then
  mysql_adm "$DB" -e "INSERT INTO esquema_version (parche, descripcion) VALUES ('${PARCHE}', '${DESCRIPCION}');"
  ok "Registrado en esquema_version como ${PARCHE}."
fi

echo
ok "${NEGRITA}Actualización 2.10.0 lista.${RESET}"
if [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.thema;")" = "0" ]; then
  warn "El catálogo Thema está vacío. Cárguelo con cargar-catalogo-thema.sh y el archivo JSON de EDItEUR."
fi
