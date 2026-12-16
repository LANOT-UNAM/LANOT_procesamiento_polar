#!/bin/bash
# ==============================================================================
# procesar_metop.sh — una pasada de METOP-B/C, del crudo a lo que se publica.
#
# Es el procesar_pasada.sh de la rama METOP, y mucho más corto:
#
#   1. run_metop_l1.sh          crudo → Level 1 (AMSU-A, MHS, AVHRR, IASI)
#   2. run_polar2grid_avhrr.sh  AVHRR → GeoTIFF y vistas
#   3. run_heap_metop.sh        IASI + AMSU-A + MHS → sondeos NUCAPS
#      y run_polar2grid_heap_metop.sh, sus mapas, vistas y Skew-T
#   4. run_mirs_metop.sh        AMSU-A + MHS → MiRS (lluvia, agua precipitable…)
#      y run_polar2grid_mirs_metop.sh, su GeoTIFF y vistas
#
# Del 2 al 4 corren solo si el 1 dejó marcador, y sobre los archivos que dice
# su manifiesto (<crudo>.l1), no sobre "el más reciente": con dos pasadas
# seguidas, la autoselección podría tomar los de la otra. Van en serie aunque no
# dependan uno del otro: el AVHRR tarda ~20 s, HEAP ~2 min y MiRS ~1 min. El
# render de MiRS toma el IMG que diga el marcador de run_mirs_metop.sh.
#
# Lo invocan recibe.sh (rama metop de config/cadenas.tsv) y barrer_pendientes.sh.
#
# Código de salida: el de run_metop_l1.sh, que es lo que el barrido necesita
# para contar intentos (75 = candado de AAPP tomado, no cuenta). Un fallo del
# render se informa y no cambia el código: el Level 1 ya está y su marcador
# también, como en procesar_pasada.sh una etapa de nivel 2 no deshace el SDR.
#
# Uso:
#   ./procesar_metop.sh <crudo>
#
# Variables de entorno: las de run_metop_l1.sh (METOP_*) y las de
# run_polar2grid_avhrr.sh (AVHRR_*) se heredan tal cual.
# ==============================================================================

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
RUN_L1="${SCRIPT_RUN_METOP_L1:-$SCRIPT_DIR/run_metop_l1.sh}"
RUN_AVHRR="${SCRIPT_RUN_AVHRR:-$SCRIPT_DIR/run_polar2grid_avhrr.sh}"
RUN_HEAP="${SCRIPT_RUN_HEAP_METOP:-$SCRIPT_DIR/run_heap_metop.sh}"
RUN_P2G_HEAP="${SCRIPT_RUN_P2G_HEAP_METOP:-$SCRIPT_DIR/run_polar2grid_heap_metop.sh}"
RUN_MIRS="${SCRIPT_RUN_MIRS_METOP:-$SCRIPT_DIR/run_mirs_metop.sh}"
RUN_P2G_MIRS="${SCRIPT_RUN_P2G_MIRS_METOP:-$SCRIPT_DIR/run_polar2grid_mirs_metop.sh}"
STATE_MIRS="${MIRS_METOP_STATE:-/data/output/metop/state/cspp-mirs}"
DIR_MIRS="${MIRS_METOP_OUT:-/data/output/metop/level2/mirs}"
STATE_L1="${METOP_STATE_DIR:-/data/output/metop/state/aapp}"
DIR_L1="${METOP_OUTPUT_DIR:-/data/output/metop/level1}"

if [ -z "${1:-}" ] || [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
    sed -n '3,/^# ===/{/^# ===/!p}' "$0" | sed 's/^# \{0,1\}//'
    [ -n "${1:-}" ] && exit 0 || exit 1
fi
CRUDO="$(realpath -m -- "$1")"

# A la raíz: apptainer no arranca si quien corre no puede entrar al directorio
# actual, y "sudo -u lanotadm" desde el clon hereda un home ajeno ("can't change
# directory to /home/…: permission denied", 2026-11-18). Lo mismo que hacen
# procesar_pasada.sh y recibe.sh; va después de resolver las rutas de los
# argumentos, que pueden ser relativas.
cd / || exit 1
BASE="$(basename "$CRUDO")"

marca() { date '+%Y-%m-%d %H:%M:%S'; }
inicio=$(date +%s)

# ------------------------------------------------------------------ registro
# Lo mismo que procesar_pasada.sh (estado, "2026-12-15"): una línea por etapa y
# una por corrida en /data/registro/polares. La clave de la pasada es el nombre
# del crudo, que es lo que identifica a una de METOP en toda la rama.
source "$SCRIPT_DIR/registro.sh"
LOG_CORRIDA="$(readlink -f /proc/$$/fd/1 2>/dev/null || echo -)"
REG_ETAPA=(); REG_ESTADO=(); REG_CODIGO=(); REG_INI=(); REG_FIN=()

# etapa <nombre> <orden...>: corre la orden, toma el tiempo y anota el
# desenlace. Devuelve el código de la orden.
etapa() {
    local nombre="$1"; shift
    local ini fin c=0
    ini=$(date +%s)
    "$@" || c=$?
    fin=$(date +%s)
    anotar "$nombre" "$c" "$ini" "$fin"
    return "$c"
}
anotar() {   # nombre código [ini fin]; código "-" = no corrió
    local estado
    case "$2" in
        -)  estado=sin_datos ;;
        0)  estado=ok ;;
        75) estado=pospuesto ;;
        *)  estado=fallo ;;
    esac
    REG_ETAPA+=("$1"); REG_ESTADO+=("$estado"); REG_CODIGO+=("$2")
    REG_INI+=("${3:-0}"); REG_FIN+=("${4:-0}")
}

registrar_corrida() {
    local i dur sat="METOP" ini_obs=- fin_c ok=0 fa=0 po=0 sd=0 resultado
    fin_c=$(date +%s)
    # El satélite y la hora de la observación, del nombre del AVHRR
    # (hrpt_M03_20261215_1643_42062.l1b), si el Level 1 lo dejó
    if [[ "${HRPT:-}" =~ hrpt_(M0[13])_([0-9]{8})_([0-9]{4}) ]]; then
        sat="$(registro_satelite "${BASH_REMATCH[1]}")"
        ini_obs="$(registro_fecha_compacta "${BASH_REMATCH[2]}${BASH_REMATCH[3]}00")"
    fi
    for i in "${!REG_ETAPA[@]}"; do
        case "${REG_ESTADO[$i]}" in
            ok) ok=$((ok + 1)) ;; fallo) fa=$((fa + 1)) ;;
            pospuesto) po=$((po + 1)) ;; sin_datos) sd=$((sd + 1)) ;;
        esac
        dur=-
        [ "${REG_INI[$i]}" -gt 0 ] && dur=$(( REG_FIN[i] - REG_INI[i] ))
        registrar etapas metop "$BASE" "$sat" "${REG_ETAPA[$i]}" "${REG_ESTADO[$i]}" \
                  "${REG_CODIGO[$i]}" "$(registro_fecha "${REG_INI[$i]}")" \
                  "$(registro_fecha "${REG_FIN[$i]}")" "$dur" - "$LOG_CORRIDA"
    done
    if   [ "$fa" -eq 0 ] && [ "$po" -eq 0 ]; then resultado=completa
    elif [ "$fa" -eq 0 ];                     then resultado=pospuesta
    elif [ "$ok" -gt 0 ];                     then resultado=parcial
    else                                           resultado=fallida
    fi
    registrar pasadas metop "$BASE" "$sat" "$BASE" "$ini_obs" - \
              "$(registro_fecha "$(stat -c %Y "$CRUDO" 2>/dev/null)")" \
              "$(registro_fecha "$inicio")" "$(registro_fecha "$fin_c")" "$((fin_c - inicio))" \
              "${#REG_ETAPA[@]}" "$ok" "$fa" "$po" "$sd" 0 "$resultado" "$LOG_CORRIDA"
}
trap registrar_corrida EXIT

echo "[$(marca)] === procesar_metop.sh: $BASE ==="

# --- 1. Level 1 ---------------------------------------------------------------
CODIGO_L1=0
etapa l1 "$RUN_L1" "$CRUDO" || CODIGO_L1=$?

MARKER="$STATE_L1/$BASE.done"
MANIFIESTO="$STATE_L1/$BASE.l1"

if [ "$CODIGO_L1" -ne 0 ] || [ ! -f "$MARKER" ]; then
    echo "[$(marca)] Level 1 sin marcador (código $CODIGO_L1): no se sigue."
    exit "$CODIGO_L1"
fi

# --- 2. AVHRR -----------------------------------------------------------------
HRPT=""
[ -f "$MANIFIESTO" ] && HRPT="$(grep -m1 -E '^avhrr/hrpt_M0[13]_.*\.l1b$' "$MANIFIESTO" || true)"

ESTADO_AVHRR="no corrió"
if [ -z "$HRPT" ]; then
    echo "[$(marca)] ⚠ el manifiesto $MANIFIESTO no trae un hrpt: no hay AVHRR que renderizar"
    ESTADO_AVHRR="sin hrpt en el manifiesto"
    anotar avhrr -
else
    c=0
    etapa avhrr "$RUN_AVHRR" "$DIR_L1/$HRPT" || c=$?
    if [ "$c" -eq 0 ]; then ESTADO_AVHRR="ok"; else ESTADO_AVHRR="FALLÓ (código $c)"; fi
fi

# --- 3. Sondeos ----------------------------------------------------------------
c=0
etapa heap "$RUN_HEAP" "$BASE" || c=$?
case $c in
    0)  ESTADO_HEAP="ok" ;;
    75) ESTADO_HEAP="pospuesto (candado de HEAP tomado)" ;;
    *)  ESTADO_HEAP="FALLÓ (código $c)" ;;
esac
# El render, solo si hay sondeo: run_heap_metop.sh también sale en 0 cuando ya
# estaba hecho, y entonces el render dirá "ya fue renderizado" o lo hará si
# faltaba (pasadas de antes del 2026-11-27).
if [ "$c" -eq 0 ]; then
    c=0
    etapa p2g_heap "$RUN_P2G_HEAP" "$BASE" || c=$?
    [ "$c" -eq 0 ] || ESTADO_HEAP="ok, render FALLÓ (código $c)"
fi

# --- 4. MiRS --------------------------------------------------------------------
c=0
etapa mirs "$RUN_MIRS" "$BASE" || c=$?
if [ "$c" -ne 0 ]; then
    ESTADO_MIRS="FALLÓ (código $c)"
else
    IMG="$(sed -n 's/^img: *//p' "$STATE_MIRS/$BASE.done" 2>/dev/null | head -1)"
    if [ -z "$IMG" ] || [ ! -f "$DIR_MIRS/$IMG" ]; then
        ESTADO_MIRS="ok, pero sin IMG en su marcador: no se renderizó"
        anotar p2g_mirs -
    else
        c=0
        etapa p2g_mirs "$RUN_P2G_MIRS" "$DIR_MIRS/$IMG" || c=$?
        if [ "$c" -eq 0 ]; then ESTADO_MIRS="ok"; else ESTADO_MIRS="ok, render FALLÓ (código $c)"; fi
    fi
fi

echo ""
echo "[$(marca)] === $BASE: Level 1 ok · AVHRR $ESTADO_AVHRR · sondeos $ESTADO_HEAP · MiRS $ESTADO_MIRS · $(( $(date +%s) - inicio )) s ==="
exit 0
