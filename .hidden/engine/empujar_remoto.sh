#!/bin/bash
# Empuje del proyecto al repositorio remoto de GitHub — gbpublisher
# ============================================================================
# Vive en /usr/share/gbpublisher/engine/ y viaja en el .deb. Es
# infraestructura: no se personaliza y no se copia a ~/.gbpublisher (SC-11).
#
# USO
#   empujar_remoto.sh <ruta_proyecto> <url_remoto> <integracion> <mensaje>
#
#   ruta_proyecto  la raíz del proyecto, que es también la raíz del
#                  repositorio (un repo = un proyecto, m_Git)
#   url_remoto     la URL SSH del remoto (git@github.com:usuario/repo.git),
#                  o «-» si Gambas no tiene el usuario. Solo se usa si el
#                  proyecto todavía no tiene «origin»
#   integracion    «si» o «no»: si el proyecto usa la integración con GitHub
#                  Actions. La decide Gambas, que lee la base (SC-13). Desde el
#                  23/12/2026 solo se valida: el apartado 7 mira el remoto en
#                  los dos casos. Se conserva para no cambiar a quien lo llama
#   mensaje        el mensaje del commit
#
# QUÉ HACE
#   Reemplaza a m_GitHub.EmpujarGitHubRemoto, que tipeaba los comandos en la
#   terminal con Input() sin recibir el resultado (deuda de SC-13). El JSON de
#   la integración lo escribe Gambas ANTES de lanzar este script, porque sale
#   de la base. El commit lo hace commit_local.sh, anidado (apartado 8).
#
# NUNCA PISA LO DE OTRO EQUIPO
#   Si el remoto tiene cambios que esta carpeta no tiene, no commitea ni
#   empuja (apartado 7). La excepción es .github-ids.json, que lo escribe el
#   Action.
#
# SOLO SSH (decisión de Alberto, 21/11/2026)
#   Un remoto que no es SSH no se corrige: el script se detiene y muestra el
#   comando para corregirlo a mano.
#
# NADA ESPERA UNA RESPUESTA
#   El script se lanza mientras FFileManager está abierto con ShowModal, y un
#   formulario modal no deja escribir en la terminal de FMain. Por eso ssh y
#   git corren sin preguntas (BatchMode, GIT_TERMINAL_PROMPT=0): si la clave
#   pide una frase de paso que el agente no tiene, falla y lo dice, en lugar
#   de quedarse esperando algo que nadie puede escribir.
#
# CÓDIGOS: los de comun.sh
#   0  se empujó
#   3  se empujó, con avisos (por ejemplo, no había cambios para commitear)
#   1  no se empujó
#   4  no se empujó: GitHub tiene cambios de otro equipo que faltan acá
# ============================================================================

set -uo pipefail

DIR_ENGINE="$(dirname "$(readlink -f "$0")")"
if ! source "$DIR_ENGINE/comun.sh"; then
    echo "No se pudo cargar $DIR_ENGINE/comun.sh" >&2
    exit 1
fi

# --- 1. CONFIGURACIÓN ---
RAMA="main"
# EL MISMO VALOR ESTÁ EN m_Sincronizar.SALIDA_ATRASADO
SALIDA_ATRASADO=4
# SIN PREGUNTAS: VER «NADA ESPERA UNA RESPUESTA» EN LA CABECERA
export GIT_TERMINAL_PROMPT=0
export GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=15"

# ============================================================================
# ORQUESTACIÓN
# ============================================================================

encabezado "EMPUJE AL REPOSITORIO REMOTO"

# --- 2. ARGUMENTOS ---
if (( $# != 4 )); then
    morir "Uso: $(basename "$0") <ruta_proyecto> <url_remoto> <integracion> <mensaje>"
fi

DIR_PROYECTO="${1%/}"
URL_REMOTO="$2"
INTEGRACION="$3"
MENSAJE="$4"

requerir_comandos git ssh

[[ -d "$DIR_PROYECTO" ]] || morir "No existe la carpeta del proyecto: $DIR_PROYECTO"
[[ -n "$MENSAJE" ]] || morir "Falta el mensaje del commit"
case "$INTEGRACION" in
    si|no) ;;
    *) morir "El tercer argumento tiene que ser «si» o «no»: $INTEGRACION" ;;
esac

cd "$DIR_PROYECTO" || morir "No se pudo entrar a la carpeta del proyecto"

# --- 3. CLAVE SSH ---
paso "Acceso a GitHub por SSH"
if [[ ! -f "$HOME/.ssh/id_ed25519.pub" && ! -f "$HOME/.ssh/id_rsa.pub" ]]; then
    morir "No hay ninguna clave SSH en ~/.ssh/. Para generarla: ssh-keygen -t ed25519; después cargá la clave pública en GitHub → Settings → SSH and GPG keys"
fi

# ssh -T CONTRA GitHub SALE CON 1 AUNQUE AUTENTIQUE (NO DA SHELL): EL
# VEREDICTO ES EL TEXTO, COMO EN LA VERSIÓN DE GAMBAS QUE ESTO REEMPLAZA
SALIDA_SSH=$(ssh -o BatchMode=yes -o ConnectTimeout=10 \
    -o StrictHostKeyChecking=accept-new -T git@github.com 2>&1)
if [[ "$SALIDA_SSH" == *"successfully authenticated"* ]]; then
    ok "GitHub acepta la clave"
elif [[ "$SALIDA_SSH" == *"Permission denied"* ]]; then
    morir "La clave SSH existe pero GitHub la rechazó (o pide una frase de paso que el agente no tiene). Verificá que la clave pública esté cargada en GitHub → Settings → SSH and GPG keys"
else
    morir "No se pudo conectar con GitHub. Verificá la conexión a internet. Detalle: $SALIDA_SSH"
fi

# --- 4. REPOSITORIO LOCAL ---
paso "Repositorio local"
if [[ ! -d .git ]]; then
    git init --initial-branch="$RAMA" >/dev/null || morir "No se pudo inicializar el repositorio"
    ok "Repositorio inicializado"
else
    tenue "Ya existía"
fi

# --- 5. REMOTO: SOLO SSH ---
URL_ACTUAL=$(git remote get-url origin 2>/dev/null) || URL_ACTUAL=""
if [[ -z "$URL_ACTUAL" ]]; then
    [[ "$URL_REMOTO" != "-" ]] || morir "El proyecto no tiene remoto configurado y falta el usuario de GitHub. Cerrá el gestor de archivos, escribí el usuario en la barra de FMain y volvé a empujar"
    [[ "$URL_REMOTO" == git@* ]] || morir "La URL del remoto no es SSH: $URL_REMOTO"
    git remote add origin "$URL_REMOTO" || morir "No se pudo configurar el remoto"
    ok "Remoto configurado: $URL_REMOTO"
elif [[ "$URL_ACTUAL" == git@* ]]; then
    ok "Remoto: $URL_ACTUAL"
else
    if [[ "$URL_REMOTO" != "-" ]]; then
        morir "El remoto no usa SSH: $URL_ACTUAL. gbpublisher empuja solo por SSH. Para corregirlo: git -C \"$DIR_PROYECTO\" remote set-url origin $URL_REMOTO"
    fi
    morir "El remoto no usa SSH: $URL_ACTUAL. gbpublisher empuja solo por SSH. Para corregirlo: git -C \"$DIR_PROYECTO\" remote set-url origin git@github.com:<usuario>/<repositorio>.git"
fi

# --- 6. RAMA ---
RAMA_ACTUAL=$(git symbolic-ref --short HEAD 2>/dev/null) || RAMA_ACTUAL=""
if [[ "$RAMA_ACTUAL" != "$RAMA" ]]; then
    git branch -M "$RAMA" || morir "No se pudo renombrar la rama a $RAMA"
    tenue "Rama renombrada a $RAMA"
fi

# --- 7. LO QUE EL REMOTO TIENE Y ESTA CARPETA NO ---
# HASTA EL 23/12/2026, CON INTEGRACIÓN, ACÁ HABÍA UN reset --mixed AL REMOTO SIN
# MIRAR QUÉ TRAÍA: SI OTRO EQUIPO HABÍA EMPUJADO, EL COMMIT SIGUIENTE BORRABA SU
# TRABAJO DEL REMOTO Y EL EMPUJE SALÍA BIEN. TAMBIÉN APLASTABA LOS COMMITS SIN
# EMPUJAR, CON EL AUTOR DE LAS ENTREGAS ACEPTADAS (SC-122). AHORA SE MIRA PRIMERO:
#   solo cambió .github-ids.json   es el Action: se incorpora solo
#   cambió cualquier otra cosa     es trabajo de otro equipo: NO SE EMPUJA
# VALE CON Y SIN INTEGRACIÓN: SIN ELLA, GitHub YA RECHAZABA EL EMPUJE, PERO
# DESPUÉS DE HACER EL COMMIT Y SIN DECIR POR QUÉ
paso "Comparación con el remoto"
git ls-remote --exit-code --heads origin "$RAMA" >/dev/null
CODIGO_REMOTO=$?
# ls-remote --exit-code SALE CON 2 SI EL REMOTO RESPONDE Y NO TIENE LA RAMA
if (( CODIGO_REMOTO == 2 )); then
    tenue "El remoto todavía no tiene la rama $RAMA: primer empuje"
elif (( CODIGO_REMOTO != 0 )); then
    morir "No se pudo leer el repositorio remoto. El motivo está arriba"
else
    git fetch origin || morir "No se pudo descargar el remoto"
    REMOTO="origin/$RAMA"
    git rev-parse -q --verify HEAD >/dev/null \
        || morir "El repositorio remoto ya tiene contenido y esta carpeta no viene de él. No se empujó ni se cambió nada"
    BASE=$(git merge-base HEAD "$REMOTO") \
        || morir "El repositorio remoto y esta carpeta no tienen una historia en común. No se empujó ni se cambió nada"

    if [[ "$BASE" == "$(git rev-parse "$REMOTO")" ]]; then
        ok "Esta carpeta tiene todo lo del remoto"
    else
        # 7.1 LO QUE CAMBIÓ EN EL REMOTO, SIN CONTAR EL ARCHIVO DEL ACTION
        # LA LISTA SALE DE LOS COMMITS Y NO DEL DIFF DE PUNTAS: UN CAMBIO DE
        # OTRO EQUIPO QUE DESPUÉS SE DESHIZO TAMBIÉN ES TRABAJO QUE FALTA VER
        mapfile -t AJENOS < <(git -c core.quotePath=false log -m --format= --name-only "$BASE..$REMOTO" \
            | sed '/^$/d' | sort -u | grep -vxF '.github-ids.json')
        if (( ${#AJENOS[@]} > 0 )); then
            aviso "El remoto tiene cambios que esta carpeta no tiene:"
            for ARCHIVO in "${AJENOS[@]:0:10}"; do tenue "$ARCHIVO"; done
            (( ${#AJENOS[@]} > 10 )) && tenue "… y $(( ${#AJENOS[@]} - 10 )) más"
            # CÓDIGO PROPIO: GAMBAS OFRECE TRAERLOS (FSincronizar) Y EMPUJA DE NUEVO
            printf '\n%s✗ %s%s\n' "$C_ERROR" "Se empujó desde otro equipo y esta carpeta está atrasada. No se empujó ni se cambió nada: primero hay que traer esos cambios" "$C_RESET" >&2
            exit "$SALIDA_ATRASADO"
        fi

        # 7.2 SOLO EL ACTION: SE INCORPORA SIN TOCAR LA CARPETA DE TRABAJO
        if [[ "$BASE" != "$(git rev-parse HEAD)" ]]; then
            # HAY COMMITS SIN EMPUJAR: SE CONSERVAN, CON SU AUTOR. UN COMMIT DE
            # UNIÓN CON EL ÁRBOL DE HEAD Y EL .github-ids.json DEL REMOTO
            INDICE="$(git rev-parse --git-dir)/gbp-indice-empuje"
            rm -f "$INDICE"
            trap 'rm -f "$INDICE"' EXIT
            GIT_INDEX_FILE="$INDICE" git read-tree HEAD || morir "No se pudo preparar la unión con el remoto"
            BLOB=$(git rev-parse -q --verify "$REMOTO:.github-ids.json") || BLOB=""
            if [[ -n "$BLOB" ]]; then
                GIT_INDEX_FILE="$INDICE" git update-index --add --cacheinfo "100644,$BLOB,.github-ids.json" \
                    || morir "No se pudo preparar la unión con el remoto"
            fi
            ARBOL=$(GIT_INDEX_FILE="$INDICE" git write-tree) || morir "No se pudo preparar la unión con el remoto"
            UNION=$(git commit-tree "$ARBOL" -p HEAD -p "$REMOTO" -m "Unión con el seguimiento de GitHub") \
                || morir "No se pudo unir con el remoto"
        else
            UNION="$REMOTO"
        fi
        # --mixed: MUEVE HEAD, NO TOCA NINGÚN ARCHIVO DE LA CARPETA
        git reset -q --mixed "$UNION" || morir "No se pudo sincronizar con $REMOTO"
        ok "Incorporado el seguimiento de GitHub"
    fi
fi

# --- 8. COMMIT ---
# EL COMMIT SE ARMA EN UN SOLO LUGAR: commit_local.sh, EL MISMO DEL BOTÓN DE
# COMMIT LOCAL. ANIDADO (GBP_ANIDADO=1, SC-53) SE PRESENTA COMO UN PASO MÁS.
# SUS AVISOS («NO HABÍA CAMBIOS») LOS IMPRIME ÉL; ACÁ SOLO SE CUENTAN PARA EL
# CÓDIGO FINAL: SIN CAMBIOS, SE EMPUJAN IGUAL LOS COMMITS PENDIENTES
GBP_ANIDADO=1 bash "$DIR_ENGINE/commit_local.sh" "$DIR_PROYECTO" "$MENSAJE"
CODIGO_COMMIT=$?
case "$CODIGO_COMMIT" in
    "$SALIDA_OK") ;;
    "$SALIDA_AVISOS") AVISOS=$((AVISOS + 1)) ;;
    *) morir "No se pudo hacer el commit: no se empuja" ;;
esac

# --- 9. EMPUJE ---
paso "Empuje"
if ! git push --set-upstream origin "$RAMA"; then
    morir "El remoto rechazó el empuje o no se pudo conectar. El motivo está arriba"
fi
ok "Empujado a origin/$RAMA"

terminar
