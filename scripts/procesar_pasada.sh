#!/bin/bash
# ==============================================================================
# procesar_pasada.sh — encadena los catorce run_*.sh de una pasada.
#
# Hasta ahora el encadenamiento era un humano: ningún run_*.sh invoca a otro y
# las dependencias solo existían como mensajes de error dirigidos al operador.
# Esto es esa pieza.
#
#   ./procesar_pasada.sh <raw>              desde el RAW de la antena
#   ./procesar_pasada.sh --clave <clave>    reprocesa una pasada ya ingerida
#   ./procesar_pasada.sh --dry-run <raw>    imprime el grafo, no ejecuta nada
#
# El grafo, con barreras entre niveles y hasta tres etapas a la vez:
#
#   RT-STPS(raw)
#     └─ nivel 1: SDR de cada RDR que RT-STPS haya producido
#          ├─ nivel 2: ATMOS · ACSPO · FIRE · FLOOD · OMPS · HEAP · MIRS · P2G_L1
#          │     └─ nivel 3: LSR · CRYO · OMPS_TOS (LSR y CRYO comen ATMOS;
#          │          │                              OMPS_TOS, los V8TOZ de OMPS)
#          │          └─ nivel 4: P2G_EDR          (rinde todo lo anterior)
#
# Tres a la vez y no cinco: tahan tiene 64 CPU y los hilos que ya pide cada
# script suman ~48 con tres simultáneas; con cinco pedirían ~72 y pelearían.
#
# UN FALLO NO DETIENE LA CADENA: si ATMOS cae, por ejemplo, las ramas que no
# dependen de él siguen. Cada etapa se invoca con `|| codigo=$?`, que es la
# forma correcta bajo set -e. (Aquí decía que LSR falla en toda pasada
# nocturna. No es así: de noche termina bien y escribe sus .nc sin un solo
# píxel válido, y es vestir() quien los descarta — tahan, 2026-09-22.)
#
# Variables de entorno: las de los run_*.sh se respetan tal cual, y este
# script lee las mismas *_STATE_DIR para poder leer los marcadores.
#   MAX_PARALELO   Etapas simultáneas por nivel (def. 3)
#   LOCK_FILE      Candado global (def. /data/tmp/lanot_polares.lock)
#   CADENA_LOG_BASE Logs (def. /var/log/lanot/polares/cadena)
#   SCRIPTS_DIR    De dónde salen los run_*.sh (def. junto a este script)
# ==============================================================================

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS_DIR="${SCRIPTS_DIR:-$SCRIPT_DIR}"

MAX_PARALELO="${MAX_PARALELO:-3}"
LOCK_FILE="${LOCK_FILE:-/data/tmp/lanot_polares.lock}"
# "cadena" y no "orquestador": este directorio lo comparten los tres scripts
# de coordinación —recibe.sh, este y barrer_pendientes.sh—, y lo que tienen en
# común no es orquestar sino operar sobre la cadena entera. Las carpetas
# hermanas se llaman como el software de su etapa (rt-stps, cspp-sdr,
# polar2grid); ésta, como el nivel al que trabaja.
CADENA_LOG_BASE="${CADENA_LOG_BASE:-/var/log/lanot/polares/cadena}"

ESTADO="${ESTADO_BASE:-/data/output/jpss/state}"
LEVEL0="${RTSTPS_OUTPUT_DIR:-/data/output/jpss/level0}"
LEVEL1_VIIRS="${SDR_LEVEL1_VIIRS:-${SDR_OUTPUT_BASE:-/data/output/jpss/level1}/viirs}"
# Los mismos que leen run_omps_edr.sh y run_heap_edr.sh: de aquí sale qué pasada
# de esos instrumentos corresponde a la de VIIRS (ver pasada_que_traslapa).
LEVEL1_OMPS="${OMPS_SDR_IN:-${SDR_OUTPUT_BASE:-/data/output/jpss/level1}/omps}"
LEVEL1_CRIS="${HEAP_CRIS_IN:-${SDR_OUTPUT_BASE:-/data/output/jpss/level1}/cris}"
LEVEL1_ATMS="${MIRS_SDR_IN:-${SDR_OUTPUT_BASE:-/data/output/jpss/level1}/atms}"

# Marcadores: cada etapa escribe el suyo, y de ahí sale el resumen. Se leen las
# mismas variables que usan los run_*.sh para que un ambiente de prueba que las
# redefina siga siendo coherente.
DIR_RTSTPS="${RTSTPS_STATE_DIR:-$ESTADO/rt-stps}"
DIR_SDR="${SDR_STATE_DIR:-$ESTADO/cspp-sdr}"
DIR_ATMOS="${ATMOS_STATE_DIR:-$ESTADO/cspp-atmos}"
DIR_ACSPO="${ACSPO_STATE_DIR:-$ESTADO/cspp-acspo}"
DIR_FIRE="${FIRE_STATE_DIR:-$ESTADO/cspp-active-fire}"
DIR_FLOOD="${FLOOD_STATE_DIR:-$ESTADO/cspp-flood}"
DIR_OMPS="${OMPS_STATE_DIR:-$ESTADO/cspp-omps}"
DIR_OMPS_TOS="${OMPS_TOS_STATE_DIR:-$ESTADO/cspp-omps-tos}"
DIR_HEAP="${HEAP_STATE_DIR:-$ESTADO/cspp-heap}"
DIR_MIRS="${MIRS_STATE_DIR:-$ESTADO/cspp-mirs}"
DIR_LSR="${LSR_STATE_DIR:-$ESTADO/cspp-lsr}"
DIR_CRYO="${CRYO_STATE_DIR:-$ESTADO/cspp-cryo}"
DIR_P2G_L1="${L1G_STATE_DIR:-$ESTADO/polar2grid_l1}"
DIR_P2G_EDR="${P2G_STATE_DIR:-$ESTADO/polar2grid}"

FORCE=0
DRY_RUN=0
CLAVE_PEDIDA=""
RAW=""

# Resultados, para el resumen final. Índices paralelos.
RES_ETAPA=()
RES_CODIGO=()
RES_MARCADOR=()
RES_INI=()      # epoch de inicio y fin de cada etapa, para el registro
RES_FIN=()

# Etapas que no se lanzan porque su instrumento no dejó datos para esta pasada
# (OMPS de noche, por ejemplo), con el motivo. No son fallos.
declare -A SIN_DATOS=()

# ==============================================================================
# FUNCIONES
# ==============================================================================

uso() {
    cat <<EOF
Uso:
  $0 <raw>                 Cadena completa desde un RAW de la antena
  $0 --clave <clave>       Reprocesa una pasada ya ingerida (desde Level 2)
  $0 --dry-run <raw>       Imprime el grafo y los comandos, sin ejecutar

Opciones:
  -c, --clave <clave>   Pasada concreta: j01_d20260814_t092311, o cualquier trozo
                        que la identifique (también sirven las de antes, con órbita)
  -f, --force           Se propaga a todas las etapas
  -n, --dry-run
  -h, --help

Con --clave se salta RT-STPS y SDR: la pasada ya está en Level 1. Es la forma
de rehacer Level 2 y los renderizados sin volver a decodificar.
EOF
}

ahora() { date '+%Y-%m-%d %H:%M:%S'; }

titulo() {
    echo ""
    echo "=============================================================================="
    echo "  $*"
    echo "=============================================================================="
}

# Qué es una pasada: un grupo de SDR sin huecos largos, identificado por su hora
# de inicio y no por la órbita (ver pasadas.sh). Da resolver_pasada, que fija
# CLAVE, SAT y la ventana VENTANA_INI – VENTANA_FIN, y pasada_que_traslapa, con
# la que se elige la pasada de OMPS y la de CrIS: la órbita tampoco es común
# entre instrumentos (b45236 en VIIRS, b45237 en OMPS), así que se empareja por
# tiempo. Antes se les pasaba la clave truncada (j01_d20260922) y cada run_*.sh
# la resolvía contra su directorio, pero eso aborta en cuanto hay dos pasadas del
# mismo satélite el mismo día y no distingue "no hay OMPS" de "no encontré la
# pasada".
source "$SCRIPT_DIR/pasadas.sh"

# El registro de la cadena (estado, "2026-12-15"): una línea por corrida en la
# tabla de pasadas y una por etapa en la de etapas, en /data/registro/polares.
# Las estadísticas salen de ahí y no de leer este log.
source "$SCRIPT_DIR/registro.sh"

# Igual que detectar_sensor de run_sdr.sh:145-149. Está duplicado a propósito:
# la alternativa es llamar a run_sdr.sh y no poder distinguir "esto no es un RDR
# de ciencia" de "esto falló". RNSCA a secas es el spacecraft diary, no un
# sensor, y aparece en el mismo directorio.
clave_sensor() {
    case "$1" in
        *RVIIRS*|*RVIRS*) echo viirs   ;;
        *RATMS*)          echo atms    ;;
        *RCRIS*)          echo cris    ;;
        *ROTCS*)          echo omps_nm ;;
        *RONPS*)          echo omps_np ;;
        *)                return 1     ;;
    esac
}

# ------------------------------------------------------------------ ejecución
#
# Una tarea es una cadena con campos separados por tabulador:
#   etiqueta <TAB> script <TAB> arg...
# El marcador se mira antes y después para distinguir "corrió y produjo" de "ya
# estaba hecho", que por código de salida son indistinguibles: los doce
# devuelven 0 en los dos casos. NO viaja en la tarea: lo resuelve marcador_de a
# partir de la etiqueta, y por eso las dos tomas de mtime miran forzosamente el
# mismo archivo. Cuando el marcador viajaba en la tarea, el nombre vigilado y el
# que el script escribe podían diferir —con OMPS diferían siempre— y el resumen
# reportaba "ya estaba" para una etapa que acababa de trabajar.

correr_tarea() {
    local tarea="$1" salida="$2"
    local etiqueta marcador script
    local -a campos args

    IFS=$'\t' read -r -a campos <<< "$tarea"
    etiqueta="${campos[0]}"
    script="${campos[1]}"
    args=("${campos[@]:2}")
    marcador="$(marcador_de "$etiqueta")"

    {
        if [ -n "${SIN_DATOS[$etiqueta]:-}" ]; then
            echo "--- $etiqueta: no se lanza, ${SIN_DATOS[$etiqueta]}"
            exit 0
        fi
        echo "--- $etiqueta: $(basename "$script") ${args[*]}"
        if [ "$DRY_RUN" -eq 1 ]; then
            echo "    [dry-run] $script ${args[*]}"
            echo "    [dry-run] marcador: $marcador"
            exit 0
        fi
        date +%s > "$salida.ini"
        local codigo=0
        "$script" "${args[@]}" || codigo=$?
        date +%s > "$salida.fin"
        exit "$codigo"
    } > "$salida" 2>&1
}

# Lanza un nivel entero en tandas de MAX_PARALELO y espera a que termine.
# La salida de cada etapa va a su propio archivo y se imprime junta al final de
# la tanda: intercalada no se podría leer.
ejecutar_nivel() {
    local nombre_nivel="$1"; shift
    local -a tareas=("$@")
    local -a pids=() etiquetas=() salidas=() marcadores=()
    local tarea etiqueta marcador salida pid codigo i

    [ "${#tareas[@]}" -gt 0 ] || return 0

    titulo "$nombre_nivel  (${#tareas[@]} etapa(s), hasta $MAX_PARALELO a la vez)"

    for tarea in "${tareas[@]}"; do
        etiqueta="$(echo "$tarea" | cut -f1)"
        marcador="$(marcador_de "$etiqueta")"
        salida="$TRABAJO/$etiqueta.log"

        # Sello del marcador ANTES, para saber después si esta corrida lo tocó.
        # La misma función que al cosechar: si las dos tomas no resuelven el
        # mismo nombre, la comparación no dice nada.
        if [ -f "$marcador" ]; then
            marcadores+=("$(stat -c %Y "$marcador" 2>/dev/null || echo 0)")
        else
            marcadores+=("0")
        fi

        correr_tarea "$tarea" "$salida" &
        pids+=("$!")
        etiquetas+=("$etiqueta")
        salidas+=("$salida")
        echo "  → lanzada: $etiqueta"

        if [ "${#pids[@]}" -ge "$MAX_PARALELO" ]; then
            cosechar_tanda
        fi
    done

    cosechar_tanda
}

# Espera la tanda en curso, imprime su salida y anota los resultados.
cosechar_tanda() {
    local i pid codigo etiqueta salida marcador sello_antes sello_ahora

    for i in "${!pids[@]}"; do
        pid="${pids[$i]}"
        etiqueta="${etiquetas[$i]}"
        salida="${salidas[$i]}"
        sello_antes="${marcadores[$i]}"

        codigo=0
        wait "$pid" || codigo=$?

        echo ""
        echo "······ $etiqueta (código $codigo) ······"
        [ ! -f "$salida" ] || cat "$salida"

        RES_ETAPA+=("$etiqueta")
        RES_CODIGO+=("$codigo")
        RES_INI+=("$(cat "$salida.ini" 2>/dev/null || echo 0)")
        RES_FIN+=("$(cat "$salida.fin" 2>/dev/null || echo 0)")

        marcador="$(marcador_de "$etiqueta")"
        sello_ahora=0
        [ ! -f "$marcador" ] || sello_ahora="$(stat -c %Y "$marcador" 2>/dev/null || echo 0)"
        if [ -n "${SIN_DATOS[$etiqueta]:-}" ]; then
            RES_MARCADOR+=("sin-datos")
        elif [ "$DRY_RUN" -eq 1 ]; then
            RES_MARCADOR+=("dry-run")
        elif [ "$sello_ahora" -gt "$sello_antes" ]; then
            RES_MARCADOR+=("$marcador")
        else
            RES_MARCADOR+=("sin-cambio")
        fi
    done

    pids=(); etiquetas=(); salidas=(); marcadores=()
}

# El marcador de una etiqueta, para releerlo al cosechar.
marcador_de() {
    case "$1" in
        rt_stps)  echo "$DIR_RTSTPS/$(basename "$RAW").done" ;;
        sdr_*)    echo "$DIR_SDR/${1#sdr_}.done"             ;;
        atmos)    echo "$DIR_ATMOS/$CLAVE.done"              ;;
        acspo)    echo "$DIR_ACSPO/$CLAVE.done"              ;;
        fire)     echo "$DIR_FIRE/$CLAVE.done"               ;;
        flood)    echo "$DIR_FLOOD/$CLAVE.done"              ;;
        omps)     echo "$DIR_OMPS/$CLAVE_OMPS.done"         ;;
        omps_tos) echo "$DIR_OMPS_TOS/$CLAVE_OMPS.done"     ;;
        heap)     echo "$DIR_HEAP/$CLAVE_HEAP.done"         ;;
        mirs)     echo "$DIR_MIRS/$CLAVE_MIRS.done"         ;;
        lsr)      echo "$DIR_LSR/$CLAVE.done"                ;;
        cryo)     echo "$DIR_CRYO/$CLAVE.done"               ;;
        p2g_l1)   echo "$DIR_P2G_L1/$CLAVE.done"             ;;
        p2g_edr)  echo "$DIR_P2G_EDR/$CLAVE.done"            ;;
        *)        echo ""                                    ;;
    esac
}

# Del marcador salen la duración y los conteos, sin tener que tocar los doce
# scripts. Las claves varían entre ellos, así que se toma todo lo que no sea
# metadato: 'atmos: 7  lsr: 3' o 'productos: 110'.
resumen_de_marcador() {
    local m="$1" linea clave valor conteos=""
    [ -f "$m" ] || return 0
    while IFS= read -r linea; do
        clave="${linea%%:*}"
        valor="$(echo "${linea#*:}" | sed 's/^ *//')"
        case "$clave" in
            procesado|renderizado|pasada|salida|log|duracion|satelite|sensor) ;;
            *) conteos="$conteos $clave=$valor" ;;
        esac
    done < "$m"
    echo "${conteos# }"
}

duracion_de_marcador() {
    [ -f "$1" ] || return 0
    grep -m1 '^duracion:' "$1" 2>/dev/null | sed 's/^duracion: *//'
}

# clasificar_etapa <i>: el desenlace de la etapa i de RES_*, para el resumen y
# para el registro. Fija ESTADO_ETAPA (la palabra del registro: ok, fallo,
# pospuesto, sin_datos, ya_estaba, dry-run), TEXTO_ETAPA (la del resumen),
# DUR_ETAPA y PROD_ETAPA.
clasificar_etapa() {
    local i="$1"
    local etapa="${RES_ETAPA[$i]}" codigo="${RES_CODIGO[$i]}" marcador="${RES_MARCADOR[$i]}"
    DUR_ETAPA=""; PROD_ETAPA=""

    # Sin tilde a propósito: printf %-9s cuenta bytes, y una tilde descuadra la
    # columna. Como sustantivo, "fallo" es lo correcto aquí de todos modos.
    if [ "$codigo" -eq "$CODIGO_POSPUESTO" ]; then
        # 75 de una etapa: hoy no se puede (ATMOS sin su GFS). No es un fallo.
        ESTADO_ETAPA="pospuesto"; TEXTO_ETAPA="pospuesto"; PROD_ETAPA="el barrido la retoma"
    elif [ "$codigo" -eq "$CODIGO_PASADA_CORTA" ] && [[ "$etapa" == sdr_* ]]; then
        ESTADO_ETAPA="sin_datos"; TEXTO_ETAPA="sin datos"; PROD_ETAPA="pasada corta para CrIS"
    elif [ "$codigo" -ne 0 ]; then
        ESTADO_ETAPA="fallo"; TEXTO_ETAPA="fallo"; PROD_ETAPA="código $codigo"
    elif [ "$marcador" = "sin-datos" ]; then
        ESTADO_ETAPA="sin_datos"; TEXTO_ETAPA="sin datos"; PROD_ETAPA="${SIN_DATOS[$etapa]}"
    elif [ "$marcador" = "dry-run" ]; then
        ESTADO_ETAPA="dry-run"; TEXTO_ETAPA="dry-run"
    elif [ "$marcador" = "sin-cambio" ]; then
        # Terminó en 0 pero no tocó su marcador: no había nada que hacer.
        ESTADO_ETAPA="ya_estaba"; TEXTO_ETAPA="ya estaba"
    else
        ESTADO_ETAPA="ok"; TEXTO_ETAPA="ok"
        DUR_ETAPA="$(duracion_de_marcador "$marcador")"
        PROD_ETAPA="$(resumen_de_marcador "$marcador")"
    fi
}

# registrar_corrida: la corrida al registro, una sola vez. Va en el trap de
# salida para que quede también la que aborta a medias —RT-STPS sin RDR, SDR de
# VIIRS sin GMTCO—, con las etapas que alcanzaron a correr y resultado
# "abortada". En dry-run no se registra nada.
CORRIDA_REGISTRADA=0
registrar_corrida() {
    [ "$CORRIDA_REGISTRADA" -eq 0 ] && [ "$DRY_RUN" -eq 0 ] || return 0
    CORRIDA_REGISTRADA=1

    local i etapa ini fin dur sat entrada llegada resultado
    local n=0 ok=0 fa=0 po=0 sd=0 ye=0
    local fin_corrida; fin_corrida=$(date +%s)
    sat="$(registro_satelite "${SAT:-}")"

    for i in "${!RES_ETAPA[@]}"; do
        clasificar_etapa "$i"
        n=$((n + 1))
        case "$ESTADO_ETAPA" in
            ok)        ok=$((ok + 1)) ;;
            fallo)     fa=$((fa + 1)) ;;
            pospuesto) po=$((po + 1)) ;;
            sin_datos) sd=$((sd + 1)) ;;
            ya_estaba) ye=$((ye + 1)) ;;
        esac
        # Los SDR, por sensor y no por el nombre del RDR, que no se agrupa
        etapa="${RES_ETAPA[$i]}"
        case "$etapa" in
            sdr_*) etapa="sdr_$(clave_sensor "${etapa#sdr_}" || echo "${etapa#sdr_}")" ;;
        esac
        ini="${RES_INI[$i]:-0}"; fin="${RES_FIN[$i]:-0}"
        dur=-
        [ "$ini" -gt 0 ] && [ "$fin" -ge "$ini" ] && dur=$((fin - ini))
        registrar etapas jpss "${CLAVE:--}" "$sat" "$etapa" "$ESTADO_ETAPA" \
                  "${RES_CODIGO[$i]}" "$(registro_fecha "$ini")" "$(registro_fecha "$fin")" \
                  "$dur" "${PROD_ETAPA:--}" "$LOG"
    done

    if [ "${LLEGO_AL_RESUMEN:-0}" -eq 0 ]; then
        resultado=abortada
    elif [ "$fa" -eq 0 ] && [ "$po" -eq 0 ]; then
        resultado=completa
    elif [ "$fa" -eq 0 ]; then
        resultado=pospuesta
    elif [ "$ok" -gt 0 ] || [ "$ye" -gt 0 ]; then
        resultado=parcial
    else
        resultado=fallida
    fi

    if [ -n "$RAW" ]; then
        entrada="$(basename "$RAW")"
        llegada="$(registro_fecha "$(stat -c %Y "$RAW" 2>/dev/null)")"
    else
        entrada="--clave $CLAVE_PEDIDA"; llegada=-
    fi
    registrar pasadas jpss "${CLAVE:--}" "$sat" "$entrada" \
              "$(registro_fecha_compacta "${VENTANA_INI:-}")" "$(registro_fecha_compacta "${VENTANA_FIN:-}")" \
              "$llegada" "$(registro_fecha "$INICIO")" "$(registro_fecha "$fin_corrida")" \
              "$((fin_corrida - INICIO))" "$n" "$ok" "$fa" "$po" "$sd" "$ye" "$resultado" "$LOG"
}

# ==============================================================================
# ARGUMENTOS
# ==============================================================================

while [ $# -gt 0 ]; do
    case "$1" in
        -f|--force)   FORCE=1 ;;
        -n|--dry-run) DRY_RUN=1 ;;
        -h|--help)    uso; exit 0 ;;
        -c|--clave)
            if [ $# -lt 2 ]; then
                echo "ERROR: --clave necesita un valor" >&2
                exit 1
            fi
            CLAVE_PEDIDA="$2"
            shift
            ;;
        -*)
            echo "ERROR: Opción desconocida: $1" >&2
            uso >&2
            exit 1
            ;;
        *)
            if [ -n "$RAW" ]; then
                echo "ERROR: Solo se acepta un RAW; sobra: $1" >&2
                exit 1
            fi
            RAW="$1"
            ;;
    esac
    shift
done

if [ -z "$RAW" ] && [ -z "$CLAVE_PEDIDA" ]; then
    echo "ERROR: hace falta un RAW o --clave." >&2
    uso >&2
    exit 1
fi
if [ -n "$RAW" ] && [ -n "$CLAVE_PEDIDA" ]; then
    echo "ERROR: --clave y un RAW son excluyentes." >&2
    exit 1
fi

# A la raíz, con las rutas ya absolutas. apptainer entra al directorio actual al
# crear el contenedor, y lanzado con 'sudo -u lanotadm' desde el home de una
# persona muere al arrancar —'can't change directory … permission denied',
# código 255— en todas las etapas a la vez. Así se perdieron dos corridas a mano
# en tahan el 2026-09-22. La recepción por ssh no lo sufre, porque arranca en el
# home de lanotadm.
[ -z "$RAW" ] || RAW="$(realpath -m -- "$RAW")"
SCRIPTS_DIR="$(realpath -m -- "$SCRIPTS_DIR")"
cd / || exit 1

# Arma la cadena de una tarea. --force se añade solo si toca: un
# "${OPT[@]:-}" con el array vacío mete un campo vacío, y ese campo llega al
# run_*.sh como un argumento de más que rechaza por no reconocido.
armar_tarea() {
    local etiqueta="$1" script="$2"; shift 2
    local s
    s="$(printf '%s\t%s' "$etiqueta" "$script")"
    local a
    for a in "$@"; do
        s="$s$(printf '\t%s' "$a")"
    done
    [ "$FORCE" -eq 0 ] || s="$s$(printf '\t--force')"
    printf '%s' "$s"
}

# ==============================================================================
# CANDADO
#
# Una pasada a la vez. Si hay otra corriendo, esta se deja pendiente y el barrido
# la recoge.
#
# Sale con 75 (EX_TEMPFAIL), no con 0. No es un fallo, pero tampoco es éxito, y
# la diferencia importa: barrer_pendientes.sh cuenta intentos y se rinde al
# tercero. Con salida 0 y sin marcador, "había otra pasada en curso" sería
# indistinguible de "falló", y bastarían tres choques de candado para marcar
# .fallido un RAW perfectamente bueno.
# ==============================================================================

CODIGO_OCUPADO=75
# El mismo 75, devuelto por una etapa: no la pudo intentar todavía.
CODIGO_POSPUESTO=75
# El 3 de run_sdr.sh: pasada muy corta para calibrar CrIS. Tampoco es un fallo.
CODIGO_PASADA_CORTA=3

if [ "$DRY_RUN" -eq 0 ]; then
    mkdir -p "$(dirname "$LOCK_FILE")" 2>/dev/null || true
    exec 9>"$LOCK_FILE"
    if ! flock -n 9; then
        echo "ℹ  Hay otra pasada en curso (candado: $LOCK_FILE)."
        echo "   Esta queda pendiente; la recoge barrer_pendientes.sh."
        exit "$CODIGO_OCUPADO"
    fi
fi

# ==============================================================================
# PREPARACIÓN
# ==============================================================================

INICIO=$(date +%s)
SELLO=$(date '+%Y%m%d_%H%M%S')
TRABAJO="$(mktemp -d "${TMPDIR:-/tmp}/cadena_${SELLO}_XXXX")"
trap 'registrar_corrida; rm -rf "$TRABAJO"' EXIT

mkdir -p "$CADENA_LOG_BASE" 2>/dev/null || true
ETIQUETA_LOG="${CLAVE_PEDIDA:-$(basename "${RAW:-sin_raw}")}"
LOG="$CADENA_LOG_BASE/${SELLO}_${ETIQUETA_LOG}.log"

# Todo lo que sigue va al log, y además a la terminal si hay una. Sin terminal
# —lanzado por recibe.sh o por el barrido— va SOLO al log: tee repetiría todo en
# la salida heredada, y recibe.sh la mandaba a un archivo con este mismo nombre
# (mismo sello, mismo crudo), así que dos escritores se pisaban y el log salía
# con bloques repetidos y líneas cortadas (tahan, 2026-09-22). Si el directorio
# de log no se puede escribir se sigue sin log, que es preferible a no procesar.
if : > "$LOG" 2>/dev/null; then
    if [ -t 1 ]; then
        exec > >(tee -a "$LOG") 2>&1
    else
        exec >> "$LOG" 2>&1
    fi
else
    LOG="(sin log: no se pudo escribir en $CADENA_LOG_BASE)"
fi

titulo "CADENA POLAR | $(ahora)"
echo "  Entrada:  ${RAW:-(pasada $CLAVE_PEDIDA)}"
echo "  Scripts:  $SCRIPTS_DIR"
echo "  Log:      $LOG"
[ "$DRY_RUN" -eq 0 ] || echo "  MODO DRY-RUN: no se ejecuta nada"

CLAVE=""
CLAVE_OMPS=""
CLAVE_HEAP=""
CLAVE_MIRS=""

# ==============================================================================
# RT-STPS Y SDR  (solo si se entró por un RAW)
# ==============================================================================

if [ -n "$RAW" ]; then
    ejecutar_nivel "RT-STPS" \
        "$(armar_tarea rt_stps "$SCRIPTS_DIR/run_rt_stps.sh" "$RAW")"

    # Los RDR que acaba de producir, tomados de SU manifiesto. Se nombran
    # explícitamente en vez de dejar que run_sdr.sh autoseleccione: su filtro de
    # edad mínima (1 min) haría que no viera nada recién salido de RT-STPS y
    # saliera en 0 sin hacer nada. Y salen del manifiesto y no de
    # 'find level0 -newer marca', que con otra pasada en curso toma también los
    # RDR ajenos y los calibraría como si fueran de ésta.
    MANIFIESTO_RDR="$DIR_RTSTPS/$(basename "$RAW").rdr"
    TAREAS_SDR=()
    RDR_VIIRS=""
    if [ "$DRY_RUN" -eq 1 ]; then
        echo ""
        echo "  [dry-run] aquí se leerían los RDR de $MANIFIESTO_RDR"
        TAREAS_SDR=("$(armar_tarea sdr_EJEMPLO.h5 \
                                   "$SCRIPTS_DIR/run_sdr.sh" "$LEVEL0/EJEMPLO.h5")")
    elif [ ! -f "$MANIFIESTO_RDR" ]; then
        echo ""
        echo "⚠  No hay manifiesto de RT-STPS para este crudo: $MANIFIESTO_RDR"
        echo "   Lo escribe run_rt_stps.sh al terminar; si la pasada se decodificó"
        echo "   antes del 2026-09-22, no existe. Vuelve a decodificar con --force,"
        echo "   o entra por --clave si ya tienes los SDR."
        exit 1
    else
        while IFS= read -r base; do
            [ -n "$base" ] || continue
            sensor="$(clave_sensor "$base")" || continue
            [ "$sensor" != viirs ] || RDR_VIIRS="$base"
            TAREAS_SDR+=("$(armar_tarea "sdr_$base" \
                                        "$SCRIPTS_DIR/run_sdr.sh" "$LEVEL0/$base")")
        done < "$MANIFIESTO_RDR"
    fi

    if [ "${#TAREAS_SDR[@]}" -eq 0 ]; then
        echo ""
        echo "⚠  RT-STPS no dejó ningún RDR de ciencia nuevo en $LEVEL0."
        echo "   La cadena no puede seguir. Revisa $LOG."
        exit 1
    fi

    ejecutar_nivel "Nivel 1 — SDR" "${TAREAS_SDR[@]}"
fi

# ==============================================================================
# LA CLAVE DE LA PASADA
# ==============================================================================

if [ "$DRY_RUN" -eq 1 ] && [ -z "$CLAVE_PEDIDA" ]; then
    CLAVE="j01_dAAAAMMDD_tHHMMSS"
else
    if [ -n "$CLAVE_PEDIDA" ]; then
        PEDIDO="$CLAVE_PEDIDA"
    else
        # La pasada es la que contiene el GMTCO que dejó en su manifiesto el SDR
        # de VIIRS de ESTA pasada, no el GMTCO más nuevo de level1: con dos
        # pasadas encimadas, el más nuevo puede ser de la otra, y entonces todo
        # el Level 2 correría con la clave ajena y el propio no se haría nunca.
        #
        # Del manifiesto del SDR y no del nombre del RDR: los RDR traen el tiempo
        # y la órbita que les pone RT-STPS (b00001 en NOAA-21, 2026-09-22), y la
        # pasada se agrupa sobre los SDR.
        PEDIDO=""
        MANIFIESTO_SDR="$DIR_SDR/${RDR_VIIRS}.prod"
        if [ -n "$RDR_VIIRS" ] && [ -f "$MANIFIESTO_SDR" ]; then
            PEDIDO="$(grep -m1 '^GMTCO' "$MANIFIESTO_SDR" || true)"
        fi
        if [ -z "$PEDIDO" ]; then
            echo ""
            echo "⚠  El SDR de VIIRS no dejó ningún GMTCO en su manifiesto."
            echo "   Esperado en: ${MANIFIESTO_SDR:-(no hubo RDR de VIIRS en la pasada)}"
            echo "   Sin clave de pasada no se puede seguir a Level 2."
            exit 1
        fi
    fi
    if ! resolver_pasada "$LEVEL1_VIIRS" GMTCO "$PEDIDO" || [ -z "$CLAVE" ]; then
        echo "⚠  No se encontró en $LEVEL1_VIIRS la pasada de: $PEDIDO" >&2
        exit 1
    fi
fi

# OMPS y HEAP, por traslape con la ventana de VIIRS (ver pasada_que_traslapa).
# Sin traslape la etapa no se lanza: no es un fallo sino que no hay datos. OMPS
# de noche es el caso de todos los días —sus sensores nadir miden luz solar
# retrodispersada y el crudo no trae ni un paquete (NOAA-21, 2026-09-22)—; sin
# CrIS, lo más probable es que su SDR no haya corrido.
echo ""
echo "  Pasada:      $CLAVE"
if [ "$DRY_RUN" -eq 1 ] && [ -z "$CLAVE_PEDIDA" ]; then
    CLAVE_OMPS="j01_dAAAAMMDD_tHHMMSS"
    CLAVE_HEAP="j01_dAAAAMMDD_tHHMMSS"
    CLAVE_MIRS="j01_dAAAAMMDD_tHHMMSS"
else
    echo "  Ventana:     $VENTANA_INI – $VENTANA_FIN"
    if CLAVE_OMPS="$(pasada_que_traslapa "$LEVEL1_OMPS" GOTCO "$SAT" "$VENTANA_INI" "$VENTANA_FIN")"; then
        echo "  Clave OMPS:  $CLAVE_OMPS"
    else
        SIN_DATOS[omps]="sin SDR de OMPS en la ventana (de noche no hay: miden luz solar)"
        SIN_DATOS[omps_tos]="${SIN_DATOS[omps]}"
        echo "  Clave OMPS:  —  ${SIN_DATOS[omps]}"
    fi
    if CLAVE_HEAP="$(pasada_que_traslapa "$LEVEL1_CRIS" GCRSO "$SAT" "$VENTANA_INI" "$VENTANA_FIN")"; then
        echo "  Clave HEAP:  $CLAVE_HEAP  (la fija CrIS, no VIIRS)"
    else
        SIN_DATOS[heap]="sin SDR de CrIS en la ventana"
        echo "  Clave HEAP:  —  ${SIN_DATOS[heap]}"
    fi
    if CLAVE_MIRS="$(pasada_que_traslapa "$LEVEL1_ATMS" GATMO "$SAT" "$VENTANA_INI" "$VENTANA_FIN")"; then
        echo "  Clave MIRS:  $CLAVE_MIRS  (la fija ATMS)"
    else
        SIN_DATOS[mirs]="sin SDR de ATMS en la ventana"
        echo "  Clave MIRS:  —  ${SIN_DATOS[mirs]}"
    fi
fi

# ==============================================================================
# NIVELES 2, 3 Y 4
# ==============================================================================

tarea() {
    # etiqueta, script, clave
    armar_tarea "$1" "$SCRIPTS_DIR/$2" -p "$3"
}

ejecutar_nivel "Nivel 2 — Level 2 y renderizado de Level 1" \
    "$(tarea atmos  run_atmos_edr.sh       "$CLAVE")" \
    "$(tarea acspo  run_acspo_edr.sh       "$CLAVE")" \
    "$(tarea fire   run_active_fire_edr.sh "$CLAVE")" \
    "$(tarea flood  run_flood_edr.sh       "$CLAVE")" \
    "$(tarea omps   run_omps_edr.sh        "$CLAVE_OMPS")" \
    "$(tarea heap   run_heap_edr.sh        "$CLAVE_HEAP")" \
    "$(tarea mirs   run_mirs_edr.sh        "$CLAVE_MIRS")" \
    "$(tarea p2g_l1 run_polar2grid_l1.sh   "$CLAVE")"

# HEAP vuelve a la cadena el 2026-08-29. Estuvo fuera doce días porque no
# producía NUCAPS-EDR, y aquello se atribuyó al build de CSPP: era nuestro. El
# bundle iba dentro del .sif y su árbol de instalación tiene que ser escribible
# —airsb103.exe abre 'fort.40' ahí dentro—, así que la recuperación moría y con
# ella los conversores a NetCDF, siempre con código 0. Ahora el bundle se
# despliega en /data/opt (preparar_servidor.sh, fase 7) y se monta.
#
# Probado de punta a punta sobre j01_d20260829_b45492: 14 NUCAPS-EDR en 1m 57s,
# y el renderizado entrega los cuatro sondeos con su vista. Va en el nivel 2
# porque solo necesita SDR; el nivel 4 (p2g_edr) es el que los consume.
#
# MiRS entra el 2026-09-26, en el mismo nivel y por lo mismo: solo come SDR de
# ATMS. A diferencia de HEAP, cubre NPP. Pide 8 procesos y tarda ~1m 45s.

# Sin ATMOS de esta pasada, LSR y CRYO no tienen con qué: no se lanzan. Antes se
# lanzaban, fallaban y cada uno dejaba su directorio de trabajo conservado.
if [ "$DRY_RUN" -eq 0 ] && [ ! -f "$(marcador_de atmos)" ]; then
    SIN_DATOS[lsr]="sin ATMOS de esta pasada (el barrido la retoma)"
    SIN_DATOS[cryo]="${SIN_DATOS[lsr]}"
fi

# V8TOS entra el 2026-11-14: SO2 y ozono corregido por SO2, a partir de los
# V8TOZ de OMPS, no de SDR. Por eso va aquí y no en el nivel 2, aunque no
# necesite ATMOS. Usa la clave de OMPS. Si OMPS salió a medias, V8TOS procesa
# los V8TOZ que haya; si no dejó ninguno, termina en 0 sin marcador.
ejecutar_nivel "Nivel 3 — los que comen Level 2" \
    "$(tarea lsr      run_lsr_edr.sh       "$CLAVE")" \
    "$(tarea cryo     run_cryo_edr.sh      "$CLAVE")" \
    "$(tarea omps_tos run_omps_tos_edr.sh  "$CLAVE_OMPS")"

# El renderizado se rehace si alguna de sus entradas tardías acaba de salir.
# Pasa al retomar una pasada con --clave —el barrido lo hace cuando ATMOS falló
# por un GFS que aún no se publicaba—: p2g_edr ya tiene marcador de la primera
# vuelta, cuando rindió sin ATMOS, y sin esto diría "ya estaba" y las vistas de
# ATMOS, LSR y CRYO no saldrían nunca.
produjo() {
    local i
    for i in "${!RES_ETAPA[@]}"; do
        [ "${RES_ETAPA[$i]}" = "$1" ] || continue
        case "${RES_MARCADOR[$i]}" in
            sin-cambio|sin-datos|dry-run) return 1 ;;
        esac
        [ "${RES_CODIGO[$i]}" -eq 0 ]
        return
    done
    return 1
}

TAREA_P2G_EDR="$(tarea p2g_edr run_polar2grid_edr.sh "$CLAVE")"
if [ "$FORCE" -eq 0 ] && [ -f "$(marcador_de p2g_edr)" ] \
   && { produjo atmos || produjo lsr || produjo cryo; }; then
    echo ""
    echo "  p2g_edr ya tiene marcador, pero ATMOS, LSR o CRYO acaban de producir: se re-renderiza"
    TAREA_P2G_EDR="$TAREA_P2G_EDR$(printf '\t--force')"
fi

ejecutar_nivel "Nivel 4 — renderizado de Level 2" "$TAREA_P2G_EDR"

# ==============================================================================
# RESUMEN
# ==============================================================================

FIN=$(date +%s)
TOTAL=$((FIN - INICIO))
LLEGO_AL_RESUMEN=1

titulo "RESUMEN | pasada $CLAVE | $((TOTAL / 60))m $((TOTAL % 60))s"

printf '  %-22s %-9s %-10s %s\n' ETAPA RESULTADO DURACIÓN PRODUCTOS
printf '  %-22s %-9s %-10s %s\n' "----------------------" "---------" "----------" "----------"

fallos=0
pospuestas=0
for i in "${!RES_ETAPA[@]}"; do
    clasificar_etapa "$i"
    case "$ESTADO_ETAPA" in
        fallo)     fallos=$((fallos + 1)) ;;
        pospuesto) pospuestas=$((pospuestas + 1)) ;;
    esac
    printf '  %-22s %-9s %-10s %s\n' "${RES_ETAPA[$i]}" "$TEXTO_ETAPA" "${DUR_ETAPA:--}" "${PROD_ETAPA:--}"
done

echo ""
if [ "$fallos" -eq 0 ]; then
    echo "  Todas las etapas terminaron bien."
else
    echo "  Etapas con fallo: $fallos  (las demás siguieron; ver arriba)"
fi
[ "$pospuestas" -eq 0 ] || echo "  Etapas pospuestas: $pospuestas  (sin su ancillary todavía; el barrido las retoma)"
echo "  Log de la pasada: $LOG"

exit 0
