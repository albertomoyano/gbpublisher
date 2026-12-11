#!/usr/bin/env bash
#
# ============================================
# Script    : actualizar-esquema-2.8.0.sh
# Propósito : Actualización 2.8.0 de la base de gbpublisher. CREA las cuatro
#             tablas del trabajo compartido de un proyecto (SC-122):
#               proyecto_etapa  la etapa de trabajo compartido de un
#                               proyecto: su titular, si está abierta o
#                               cerrada y la dirección del repositorio
#               etapa_miembro   los colaboradores de cada etapa, con la parte
#                               pública de su clave de despliegue
#               etapa_pieza     la asignación de cada pieza (por nombre de
#                               archivo, SC-104) a un miembro
#               etapa_entrega   las entregas de los colaboradores: el paquete
#                               de git (LONGBLOB), la nota y lo resuelto
#             El titular no es proyectos.usuario_propietario: esa columna es
#             el bloqueo de apertura y se vacía cada vez que se libera.
#             ADITIVA: no toca ninguna tabla existente.
# Uso       : sudo bash actualizar-esquema-2.8.0.sh
# Reglas    : BBDD_LEEME.md §5 y SC-22. IDEMPOTENTE; respaldo verificado;
#             verificación posterior; sin efecto si ya está aplicado. Exige
#             la 2.7.0.
# Orden     : ANTES DE LA APLICACIÓN NUEVA, EN TODOS LOS PUESTOS. La
#             validación de arranque (m_ConexionBD.ValidarEsquemaBD) ignora
#             una tabla que sobra, así que la aplicación anterior sigue
#             abriendo; la nueva rechaza una base sin estas tablas.
# Volver    : DROP de las cuatro tablas, en orden inverso; el script muestra
#             el comando. El respaldo queda por las dudas.
# ============================================

set -euo pipefail

# --- 0. CONFIGURACIÓN ---
DB="gbpublisher"
PARCHE="actualizacion-2.8.0"
PREVIO="actualizacion-2.7.0"
DESCRIPCION="Trabajo compartido (SC-122): proyecto_etapa, etapa_miembro, etapa_pieza y etapa_entrega"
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

# EN ORDEN DE CREACIÓN: CADA UNA APUNTA A LAS ANTERIORES. SE BORRAN AL REVÉS
TABLAS=(proyecto_etapa etapa_miembro etapa_pieza etapa_entrega)
# COLUMNAS ESPERADAS: LAS MISMAS QUE hEsquema EN m_ConexionBD
declare -A COLUMNAS_ESPERADAS=([proyecto_etapa]=7 [etapa_miembro]=4 [etapa_pieza]=4 [etapa_entrega]=10)

declare -A DDL
DDL[proyecto_etapa]="CREATE TABLE proyecto_etapa (
  id_etapa INT NOT NULL AUTO_INCREMENT,
  id_proyecto INT NOT NULL,
  id_titular INT NOT NULL COMMENT 'usuarios.id de quien abrió la etapa: el único que empuja y aprueba',
  estado ENUM('abierta','cerrada') NOT NULL DEFAULT 'abierta' COMMENT 'Una sola abierta por proyecto: lo controla la aplicación',
  url_remoto VARCHAR(300) DEFAULT NULL COMMENT 'remote.origin.url del repositorio del titular (SSH)',
  fecha_apertura DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  fecha_cierre DATETIME DEFAULT NULL,
  PRIMARY KEY (id_etapa),
  KEY idx_etapa_proyecto_estado (id_proyecto, estado),
  KEY fk_etapa_titular (id_titular),
  CONSTRAINT fk_etapa_proyecto FOREIGN KEY (id_proyecto) REFERENCES proyectos (id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT fk_etapa_titular FOREIGN KEY (id_titular) REFERENCES usuarios (id) ON DELETE RESTRICT ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='Trabajo compartido de un proyecto (SC-122)'"

DDL[etapa_miembro]="CREATE TABLE etapa_miembro (
  id_etapa INT NOT NULL,
  id_usuario INT NOT NULL,
  clave_publica TEXT COMMENT 'Parte pública de la clave de despliegue del colaborador; NULL hasta que la genera',
  fecha_alta DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id_etapa, id_usuario),
  KEY fk_miembro_usuario (id_usuario),
  CONSTRAINT fk_miembro_etapa FOREIGN KEY (id_etapa) REFERENCES proyecto_etapa (id_etapa) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT fk_miembro_usuario FOREIGN KEY (id_usuario) REFERENCES usuarios (id) ON DELETE RESTRICT ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='Colaboradores de una etapa (SC-122)'"

DDL[etapa_pieza]="CREATE TABLE etapa_pieza (
  id_etapa INT NOT NULL,
  nombre_archivo VARCHAR(300) NOT NULL COMMENT 'Nombre de la pieza, regla única de SC-104',
  id_usuario INT NOT NULL,
  fecha_asignacion DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id_etapa, nombre_archivo),
  KEY fk_pieza_miembro (id_etapa, id_usuario),
  CONSTRAINT fk_pieza_miembro FOREIGN KEY (id_etapa, id_usuario) REFERENCES etapa_miembro (id_etapa, id_usuario) ON DELETE RESTRICT ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='Asignación de piezas a miembros de una etapa (SC-122)'"

DDL[etapa_entrega]="CREATE TABLE etapa_entrega (
  id_entrega INT NOT NULL AUTO_INCREMENT,
  id_etapa INT NOT NULL,
  id_usuario INT NOT NULL,
  fecha DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  nota TEXT COMMENT 'Lo que escribe el colaborador; al aceptar va al final del .md principal',
  base_commit CHAR(40) NOT NULL COMMENT 'Commit del remoto sobre el que trabajó el colaborador',
  paquete LONGBLOB NOT NULL COMMENT 'git bundle de la entrega',
  estado ENUM('pendiente','resuelta') NOT NULL DEFAULT 'pendiente',
  resumen TEXT COMMENT 'Qué piezas se aceptaron y cuáles no',
  fecha_resolucion DATETIME DEFAULT NULL,
  PRIMARY KEY (id_entrega),
  KEY fk_entrega_miembro (id_etapa, id_usuario),
  KEY idx_entrega_estado (id_etapa, estado),
  CONSTRAINT fk_entrega_miembro FOREIGN KEY (id_etapa, id_usuario) REFERENCES etapa_miembro (id_etapa, id_usuario) ON DELETE RESTRICT ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='Entregas de los colaboradores (SC-122)'"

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
echo "${NEGRITA}Actualización del esquema de gbpublisher a 2.8.0${RESET}"
echo "--------------------------------------------------"
echo "Crea las cuatro tablas del trabajo compartido de un proyecto."
echo "No toca ninguna tabla existente."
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
  error "Falta la 2.7.0. Aplique primero actualizar-esquema-2.7.0.sh."
  exit 1
fi

# LAS TABLAS A LAS QUE APUNTAN LAS CLAVES FORÁNEAS
for t in proyectos usuarios; do
  if [ "$(existe_tabla "$t")" != "1" ]; then
    error "No existe la tabla ${t}. No se modificó nada."
    exit 1
  fi
done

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
  RESPALDO="${DIR_RESPALDO}/gbpublisher-antes-2.8.0-$(date '+%Y%m%d-%H%M%S').sql"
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
  if ! grep -q "CREATE TABLE \`proyectos\`" "$RESPALDO"; then
    error "El respaldo no contiene la tabla proyectos. No se modificó nada."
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

# --- 7. VERIFICACIÓN POSTERIOR ---
for t in "${TABLAS[@]}"; do
  if [ "$(existe_tabla "$t")" != "1" ] || [ "$(columnas "$t")" != "${COLUMNAS_ESPERADAS[$t]}" ]; then
    error "La tabla ${t} no quedó como se esperaba. NO se registra la actualización."
    exit 1
  fi
done
FK="$(valor "SELECT COUNT(*) FROM information_schema.REFERENTIAL_CONSTRAINTS
  WHERE CONSTRAINT_SCHEMA='${DB}' AND TABLE_NAME IN ('proyecto_etapa','etapa_miembro','etapa_pieza','etapa_entrega');")"
if [ "$FK" != "6" ]; then
  error "Se esperaban 6 claves foráneas en las tablas nuevas y hay ${FK}. NO se registra la actualización."
  exit 1
fi
ok "Verificación correcta: cuatro tablas con sus columnas y sus 6 claves foráneas."

# --- 8. REGISTRO ---
if [ "$(valor "SELECT COUNT(*) FROM \`${DB}\`.esquema_version WHERE parche='${PARCHE}';")" = "0" ]; then
  mysql_adm "$DB" -e "INSERT INTO esquema_version (parche, descripcion) VALUES ('${PARCHE}', '${DESCRIPCION}');"
  ok "Registrado en esquema_version como ${PARCHE}."
fi

# --- 9. CÓMO VOLVER ATRÁS ---
# EN ORDEN INVERSO: UNA CLAVE FORÁNEA HACIA UNA TABLA IMPIDE BORRARLA ANTES
if [ "${#CREADAS[@]}" -gt 0 ]; then
  echo
  info "Para volver atrás:"
  echo "  sudo mysql ${DB} -e \"DROP TABLE etapa_entrega, etapa_pieza, etapa_miembro, proyecto_etapa; DELETE FROM esquema_version WHERE parche='${PARCHE}';\""
fi

echo
ok "${NEGRITA}Actualización 2.8.0 lista.${RESET}"
