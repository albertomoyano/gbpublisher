#!/usr/bin/env bash
#
# ============================================
# Script    : actualizar-esquema-2.16.0.sh
# Propósito : Actualización 2.16.0 de la base de gbpublisher: el control de
#             modelos, gasto y prompts de la IA (SC-129, paso 2, decidido por
#             Alberto el 27/12/2026). CREA cinco tablas:
#               llm_modelos       los modelos habilitados por la editorial,
#                                 con sus cuatro precios en USD por millón
#                                 de tokens y la fecha en que se verificaron
#               llm_consumo       una fila por consulta: quién, en qué
#                                 proyecto, con qué modelo, los tokens y el
#                                 costo FIJADO en ese momento
#               llm_presupuesto   una sola fila: el presupuesto mensual en
#                                 USD y el porcentaje del aviso (80)
#               llm_prompts       el prompt de cada tarea, uno para toda la
#                                 editorial; el original queda en el paquete
#               api_facturacion   la declaración de que una clave remota
#                                 tiene facturación activa y tope de gasto
#                                 en el proveedor: quién y cuándo
#             ADITIVA: no toca ninguna tabla existente. La declaración va en
#             una tabla aparte justamente para no cambiar api_credenciales.
# Uso       : sudo bash actualizar-esquema-2.16.0.sh
# Reglas    : BBDD_LEEME.md §5 y SC-22. IDEMPOTENTE; respaldo verificado;
#             verificación posterior; sin efecto si ya está aplicado. Exige
#             la 2.15.0.
# Orden     : ANTES DE LA APLICACIÓN NUEVA, EN TODOS LOS PUESTOS. La
#             validación de arranque ignora una tabla que sobra, así que la
#             aplicación anterior sigue abriendo; la nueva rechaza una base
#             sin estas tablas.
# Volver    : DROP de las cinco tablas; el script muestra el comando. Se
#             pierden los modelos cargados, el registro del gasto, el
#             presupuesto, los prompts editados y las declaraciones de
#             facturación. Las claves no se tocan.
# ============================================

set -euo pipefail

# --- 0. CONFIGURACIÓN ---
DB="gbpublisher"
PARCHE="actualizacion-2.16.0"
PREVIO="actualizacion-2.15.0"
DESCRIPCION="IA: modelos, consumo, presupuesto, prompts y facturacion declarada"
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


# EN ORDEN DE CREACIÓN: api_facturacion DEPENDE DE api_credenciales, QUE YA EXISTE
TABLAS=(llm_modelos llm_consumo llm_presupuesto llm_prompts api_facturacion)
# COLUMNAS ESPERADAS: LAS MISMAS QUE hEsquema EN m_ConexionBD
declare -A COLUMNAS_ESPERADAS=([llm_modelos]=12 [llm_consumo]=13 [llm_presupuesto]=5 [llm_prompts]=4 [api_facturacion]=3)
# CLAVES FORÁNEAS + CHECK QUE TIENE QUE TENER CADA TABLA AL TERMINAR
declare -A REGLAS_ESPERADAS=([llm_modelos]=3 [llm_consumo]=3 [llm_presupuesto]=3 [llm_prompts]=1 [api_facturacion]=1)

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

columnas() {
  valor "SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME='$1';"
}


# --- 1. BIENVENIDA ---
echo
echo "${NEGRITA}Actualización del esquema de gbpublisher a 2.16.0${RESET}"
echo "---------------------------------------------------"
echo "Crea las tablas del control de la IA: modelos, consumo, presupuesto,"
echo "prompts y declaración de facturación. No toca ninguna tabla existente."
echo "${AMBAR}Se aplica antes de instalar la aplicación nueva, en todos los puestos.${RESET}"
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
  error "Falta la 2.15.0. Aplique primero actualizar-esquema-2.15.0.sh."
  exit 1
fi

# LAS CLAVES FORÁNEAS EXIGEN EL MISMO TIPO EXACTO QUE LA COLUMNA REFERIDA: SE
# LEE DE LA BASE EN LUGAR DE SUPONERLO (INT O INT UNSIGNED SEGÚN LA HISTORIA)
tipo_id() {
  valor "SELECT COLUMN_TYPE FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='${DB}' AND TABLE_NAME='$1' AND COLUMN_NAME='id';"
}
for t in api_credenciales usuarios proyectos; do
  if [ -z "$(tipo_id "$t")" ]; then
    error "No se encontró la columna id de ${t}. No se modificó nada."
    exit 1
  fi
done
TIPO_CREDENCIAL="$(tipo_id api_credenciales)"
TIPO_USUARIO="$(tipo_id usuarios)"
TIPO_PROYECTO="$(tipo_id proyectos)"

declare -A DDL
# proveedor ES EL NOMBRE DEL .conf DEL PAQUETE (openai, gemini, ollama): LA URL
# Y EL PROTOCOLO SON DEL PAQUETE; EL MODELO Y LOS PRECIOS, DE LA EDITORIAL
# (SC-129). UN MODELO REMOTO NO SE GUARDA SIN SUS PRECIOS DE ENTRADA Y SALIDA
# NI SIN LA FECHA EN QUE SE VERIFICARON; LOS DE CACHÉ VACÍOS USAN EL DE ENTRADA
DDL[llm_modelos]="CREATE TABLE llm_modelos (
  id INT NOT NULL AUTO_INCREMENT,
  proveedor VARCHAR(32) NOT NULL COMMENT 'Nombre del .conf del paquete, sin extensión',
  modelo VARCHAR(100) NOT NULL COMMENT 'Identificador del modelo según el proveedor',
  nombre VARCHAR(100) NOT NULL COMMENT 'Nombre que ve el usuario en el combo',
  es_local TINYINT(1) NOT NULL DEFAULT 0,
  precio_entrada DECIMAL(10,4) DEFAULT NULL COMMENT 'USD por millón de tokens',
  precio_cache_lectura DECIMAL(10,4) DEFAULT NULL COMMENT 'USD por millón; NULL = el de entrada',
  precio_cache_escritura DECIMAL(10,4) DEFAULT NULL COMMENT 'USD por millón; NULL = el de entrada',
  precio_salida DECIMAL(10,4) DEFAULT NULL COMMENT 'USD por millón de tokens',
  precio_verificado DATE DEFAULT NULL COMMENT 'Cuándo se comprobaron los precios en la página del proveedor',
  activo TINYINT(1) NOT NULL DEFAULT 1,
  orden SMALLINT NOT NULL DEFAULT 0,
  PRIMARY KEY (id),
  UNIQUE KEY uq_llm_modelos (proveedor, modelo),
  CONSTRAINT chk_llm_modelos_nombre CHECK (proveedor <> '' AND modelo <> '' AND nombre <> ''),
  CONSTRAINT chk_llm_modelos_precios CHECK (es_local = 1 OR (precio_entrada IS NOT NULL AND precio_salida IS NOT NULL AND precio_verificado IS NOT NULL)),
  CONSTRAINT chk_llm_modelos_positivos CHECK (COALESCE(precio_entrada, 0) >= 0 AND COALESCE(precio_cache_lectura, 0) >= 0 AND COALESCE(precio_cache_escritura, 0) >= 0 AND COALESCE(precio_salida, 0) >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='Modelos de IA habilitados por la editorial (SC-129)'"

# proveedor Y modelo SE COPIAN COMO TEXTO, SIN CLAVE FORÁNEA A llm_modelos: EL
# REGISTRO DEL GASTO SOBREVIVE A UN MODELO DADO DE BAJA. costo_usd SE CALCULA
# AL REGISTRAR Y NO SE RECALCULA: UN PRECIO NUEVO NO REESCRIBE EL PASADO.
# tokens_razonamiento ES INFORMATIVO: YA ESTÁ DENTRO DE tokens_salida
DDL[llm_consumo]="CREATE TABLE llm_consumo (
  id BIGINT NOT NULL AUTO_INCREMENT,
  fecha DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  id_usuario ${TIPO_USUARIO} DEFAULT NULL,
  id_proyecto ${TIPO_PROYECTO} DEFAULT NULL,
  proveedor VARCHAR(32) NOT NULL,
  modelo VARCHAR(100) NOT NULL,
  tarea VARCHAR(40) NOT NULL COMMENT 'Tarea de la consulta: referencia, siglas...',
  tokens_entrada INT UNSIGNED NOT NULL DEFAULT 0 COMMENT 'Total de entrada, caché incluida',
  tokens_cache_lectura INT UNSIGNED NOT NULL DEFAULT 0,
  tokens_cache_escritura INT UNSIGNED NOT NULL DEFAULT 0,
  tokens_salida INT UNSIGNED NOT NULL DEFAULT 0 COMMENT 'Total de salida, razonamiento incluido',
  tokens_razonamiento INT UNSIGNED NOT NULL DEFAULT 0,
  costo_usd DECIMAL(12,6) NOT NULL DEFAULT 0,
  PRIMARY KEY (id),
  KEY ix_llm_consumo_fecha (fecha),
  KEY ix_llm_consumo_proyecto (id_proyecto, fecha),
  CONSTRAINT fk_llm_consumo_usuario FOREIGN KEY (id_usuario) REFERENCES usuarios (id) ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT fk_llm_consumo_proyecto FOREIGN KEY (id_proyecto) REFERENCES proyectos (id) ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT chk_llm_consumo_costo CHECK (costo_usd >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='Una fila por consulta a un modelo de IA (SC-129)'"

# UNA SOLA FILA (id = 1). monto_usd NULL = SIN PRESUPUESTO CARGADO
DDL[llm_presupuesto]="CREATE TABLE llm_presupuesto (
  id TINYINT NOT NULL,
  monto_usd DECIMAL(10,2) DEFAULT NULL COMMENT 'Presupuesto mensual; NULL = sin cargar',
  aviso_porcentaje TINYINT UNSIGNED NOT NULL DEFAULT 80,
  modificado_por VARCHAR(64) DEFAULT NULL,
  modificado_el DATETIME DEFAULT NULL,
  PRIMARY KEY (id),
  CONSTRAINT chk_llm_presupuesto_unica CHECK (id = 1),
  CONSTRAINT chk_llm_presupuesto_monto CHECK (monto_usd IS NULL OR monto_usd >= 0),
  CONSTRAINT chk_llm_presupuesto_aviso CHECK (aviso_porcentaje BETWEEN 1 AND 99)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='Presupuesto mensual de la IA, una sola fila (SC-129)'"

# UNA FILA POR TAREA. SIN FILA, LA APLICACIÓN USA EL ORIGINAL DEL PAQUETE
DDL[llm_prompts]="CREATE TABLE llm_prompts (
  tarea VARCHAR(40) NOT NULL,
  texto MEDIUMTEXT NOT NULL,
  modificado_por VARCHAR(64) DEFAULT NULL,
  modificado_el DATETIME DEFAULT NULL,
  PRIMARY KEY (tarea),
  CONSTRAINT chk_llm_prompts_tarea CHECK (tarea <> '')
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='Prompt de cada tarea de la IA, para toda la editorial (SC-129)'"

# NINGÚN PROVEEDOR DEJA COMPROBAR LA FACTURACIÓN POR API: ES UNA DECLARACIÓN
# DE QUIEN CARGA LA CLAVE. BORRAR LA CLAVE BORRA LA DECLARACIÓN
DDL[api_facturacion]="CREATE TABLE api_facturacion (
  id_credencial ${TIPO_CREDENCIAL} NOT NULL,
  declarado_por VARCHAR(64) NOT NULL,
  declarado_el DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id_credencial),
  CONSTRAINT fk_api_facturacion_credencial FOREIGN KEY (id_credencial) REFERENCES api_credenciales (id) ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='Clave remota declarada con facturación activa y tope de gasto (SC-129)'"

# --- 3. ESTADO REAL: QUÉ FALTA ---
# DECIDE POR information_schema, NO POR esquema_version (SC-22): UNA CORRIDA
# CORTADA SE RETOMA CREANDO SOLO LO QUE FALTA
PENDIENTES=()
for t in "${TABLAS[@]}"; do
  if [ "$(existe_tabla "$t")" = "1" ]; then
    if [ "$(columnas "$t")" != "${COLUMNAS_ESPERADAS[$t]}" ]; then
      error "La tabla ${t} existe con $(columnas "$t") columnas (se esperaban ${COLUMNAS_ESPERADAS[$t]}). No se modificó nada."
      exit 1
    fi
    ok "${t} ya existe."
  else
    PENDIENTES+=("$t")
  fi
done

CREADAS=()
if [ "${#PENDIENTES[@]}" -gt 0 ]; then
  info "Se van a crear: ${PENDIENTES[*]}"

  # --- 4. CONFIRMACIÓN ---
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

  # --- 5. RESPALDO PREVIO VERIFICADO ---
  mkdir -p "$DIR_RESPALDO"
  RESPALDO="${DIR_RESPALDO}/gbpublisher-antes-2.16.0-$(date '+%Y%m%d-%H%M%S').sql"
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
  if ! grep -q "CREATE TABLE \`libros_md\`" "$RESPALDO"; then
    error "El respaldo no contiene la tabla libros_md. No se modificó nada."
    exit 1
  fi
  ok "Respaldo verificado ($(du -h "$RESPALDO" | cut -f1))."

  # --- 6. CREAR LAS TABLAS QUE FALTAN, EN ORDEN ---
  for t in "${PENDIENTES[@]}"; do
    mysql_adm "$DB" -e "${DDL[$t]};"
    CREADAS+=("$t")
    ok "Creada ${t}."
  done
fi

# --- 6.5 LA FILA ÚNICA DEL PRESUPUESTO, SIN MONTO ---
# INSERT IGNORE: UNA SEGUNDA CORRIDA NO PISA EL MONTO QUE YA SE CARGÓ
mysql_adm "$DB" -e "INSERT IGNORE INTO llm_presupuesto (id, monto_usd, aviso_porcentaje) VALUES (1, NULL, 80);"

# --- 7. VERIFICACIÓN POSTERIOR ---
for t in "${TABLAS[@]}"; do
  if [ "$(existe_tabla "$t")" != "1" ] || [ "$(columnas "$t")" != "${COLUMNAS_ESPERADAS[$t]}" ]; then
    error "La tabla ${t} no quedó como se esperaba. NO se registra la actualización."
    exit 1
  fi
  REGLAS="$(valor "SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
    WHERE CONSTRAINT_SCHEMA='${DB}' AND TABLE_NAME='${t}'
      AND CONSTRAINT_TYPE IN ('FOREIGN KEY','CHECK');")"
  if [ "$REGLAS" != "${REGLAS_ESPERADAS[$t]}" ]; then
    error "Se esperaban ${REGLAS_ESPERADAS[$t]} claves foráneas y CHECK en ${t} y hay ${REGLAS}. NO se registra la actualización."
    exit 1
  fi
done
if [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.llm_presupuesto WHERE id = 1;")" != "1" ]; then
  error "Falta la fila única de llm_presupuesto. NO se registra la actualización."
  exit 1
fi
ok "Verificación correcta: las cinco tablas con sus columnas, claves foráneas y CHECK, y la fila del presupuesto."

# --- 8. REGISTRO ---
if [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.esquema_version WHERE parche='${PARCHE}';")" = "0" ]; then
  mysql_adm "$DB" -e "INSERT INTO esquema_version (parche, descripcion) VALUES ('${PARCHE}', '${DESCRIPCION}');"
  ok "Registrado en esquema_version como ${PARCHE}."
fi

# --- 9. CÓMO VOLVER ATRÁS ---
if [ "${#CREADAS[@]}" -gt 0 ]; then
  echo
  info "Para volver atrás (se pierden modelos, gasto registrado, presupuesto, prompts editados y declaraciones; las claves no se tocan):"
  echo "  sudo mysql ${DB} -e \"DROP TABLE api_facturacion, llm_prompts, llm_presupuesto, llm_consumo, llm_modelos; DELETE FROM esquema_version WHERE parche='${PARCHE}';\""
fi

echo
ok "${NEGRITA}Actualización 2.16.0 lista.${RESET}"
