#!/bin/bash
# ==============================================================================
# comparar_p2g.sh — A/B de los renderizadores entre dos imágenes de Polar2Grid
#
# Corre los cinco run_polar2grid_*.sh sobre las MISMAS entradas, una vez con la
# imagen A (por omisión la 3.2 de operación) y otra con la B (la 3.3 recién
# compilada), cada una en su propio árbol bajo /data/tmp, y compara:
#
#   - GeoTIFF píxel por píxel (comparar_geotiff.py, con el Python del bundle B):
#     georreferencia, máscara de válidos y cuánto difieren los valores. Con el
#     salto de Satpy de 3.2 a 3.3 se esperan diferencias: el informe dice dónde
#     mirar, no si está bien.
#   - Vistas (JPG y SVG): cuáles salieron en una y no en la otra. Las que salen
#     en las dos hay que verlas lado a lado: <base>/{a,b}/... con el mismo nombre.
#   - Código de salida y duración de cada renderizador.
#
# No toca producción: entradas de /data/output (solo lectura), salidas, marcadores
# y logs en <base>. Corre desde el clon, como la persona; necesita estar en el
# grupo de lanotadm para leer las entradas y escribir en /data/tmp.
#
# Hora apropiada: fuera de los racimos de JPSS (01–03 y 13–15 en tahan): cada
# renderizador usa hasta 20 hilos.
#
# Uso:
#   comparar_p2g.sh [opciones]
#
# Opciones:
#   -p, --pasada CLAVE  Pasada de JPSS (repetible; la clave o un trozo que la
#                       identifique, como en run_polar2grid_*.sh). Sin -p, la más
#                       reciente que elija run_polar2grid_l1.sh con A. Conviene
#                       una de día (RGB, LSR, ozono) y una de noche (DNB).
#   -a, --avhrr HRPT    Ruta de un hrpt_*.l1b de METOP (def. el más reciente)
#   -i, --mirs IMG      Ruta de un NPR-MIRS-IMG de METOP (def. el más reciente)
#   -s, --sondeo CRUDO  Crudo de METOP con sondeo terminado (def. el más reciente)
#       --sin-jpss      Salta Level 1 y Level 2 de JPSS
#       --sin-metop     Salta AVHRR, MiRS y sondeos de METOP
#   -b, --base DIR      Árbol de la prueba (def. /data/tmp/comparar_p2g_<sello>)
#   -h, --help
#
# Variables de entorno:
#   SIF_A   Imagen A (def. /opt/containers/polar2grid_v3.2-mapdrawer.sif)
#   SIF_B   Imagen B (def. /opt/contenedores/polar2grid_v3.3-mapdrawer.sif)
#   Las de entrada de cada run_polar2grid_*.sh (P2G_SDR_IN, AVHRR_L1_IN, …)
#   pasan tal cual.
#
# El informe queda en <base>/informe.txt y el detalle por archivo en
# <base>/geotiff.tsv.
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SIF_A="${SIF_A:-/opt/containers/polar2grid_v3.2-mapdrawer.sif}"
SIF_B="${SIF_B:-/opt/contenedores/polar2grid_v3.3-mapdrawer.sif}"
BASE="/data/tmp/comparar_p2g_$(date +%Y%m%d_%H%M%S)"

AVHRR_IN="${AVHRR_L1_IN:-/data/output/metop/level1/avhrr}"
MIRS_IN="${MIRS_METOP_IN:-/data/output/metop/level2/mirs}"
HEAP_STATE="${HEAP_METOP_STATE:-/data/output/metop/state/cspp-heap}"
PY_BUNDLE=/opt/polar2grid/libexec/python_runtime/bin/python3

uso() { sed -n '/^# Uso:/,/^# =====/p' "$0" | sed '$d; s/^# \{0,1\}//'; }

PASADAS=(); HRPT=""; IMG=""; CRUDO=""; JPSS=1; METOP=1
while [ $# -gt 0 ]; do
    case "$1" in
        -p|--pasada) PASADAS+=("$2"); shift ;;
        -a|--avhrr)  HRPT="$2"; shift ;;
        -i|--mirs)   IMG="$2"; shift ;;
        -s|--sondeo) CRUDO="$(basename "$2")"; shift ;;
        --sin-jpss)  JPSS=0 ;;
        --sin-metop) METOP=0 ;;
        -b|--base)   BASE="$2"; shift ;;
        -h|--help)   uso; exit 0 ;;
        *) echo "ERROR: opción desconocida: $1" >&2; uso >&2; exit 1 ;;
    esac
    shift
done

for s in "$SIF_A" "$SIF_B"; do
    [ -f "$s" ] || { echo "ERROR: no existe la imagen $s" >&2; exit 1; }
done
if [ -e "$BASE" ]; then
    echo "ERROR: $BASE ya existe; elige otra con -b." >&2
    exit 1
fi
mkdir -p "$BASE"/{a,b}
INFORME="$BASE/informe.txt"
: > "$BASE/corridas.tsv"

# Las entradas de METOP se eligen aquí, una sola vez, para que A y B corran sobre
# lo mismo: el marcador de sondeos lleva la clave del render y no el crudo, así
# que deducirlo después de la corrida A sería frágil.
mas_reciente() { find "$1" -maxdepth 1 -name "$2" -printf '%T@ %f\n' 2>/dev/null | sort -rn | head -1 | cut -d' ' -f2-; }
if [ "$METOP" -eq 1 ]; then
    # AVHRR y MiRS piden la ruta, no el nombre: con el nombre solo salen en 1 con
    # "Archivo no encontrado" (así salió la primera corrida, el 2026-12-14).
    [ -n "$HRPT" ]  || { HRPT="$(mas_reciente "$AVHRR_IN" 'hrpt_*.l1b')"; HRPT="${HRPT:+$AVHRR_IN/$HRPT}"; }
    [ -n "$IMG" ]   || { IMG="$(mas_reciente "$MIRS_IN" 'NPR-MIRS-IMG*.nc')"; IMG="${IMG:+$MIRS_IN/$IMG}"; }
    [ -n "$CRUDO" ] || { CRUDO="$(mas_reciente "$HEAP_STATE" '*.done')"; CRUDO="${CRUDO%.done}"; }
fi

# correr <version> <etiqueta> <orden...>: deja código y duración en corridas.tsv
# y la salida en <base>/<version>/<etiqueta>.out. Un fallo no detiene la prueba.
correr() {
    local v="$1" et="$2"; shift 2
    local t0 rc=0
    t0=$(date +%s)
    echo "  [$v] $et"
    "$@" > "$BASE/$v/$et.out" 2>&1 || rc=$?
    printf '%s\t%s\t%s\t%s\n' "$v" "$et" "$rc" "$(( $(date +%s) - t0 ))" >> "$BASE/corridas.tsv"
    [ "$rc" -eq 0 ] || echo "      salió con $rc (ver $BASE/$v/$et.out)"
}

jpss() {
    # La etiqueta va aparte de la clave: en modo automático A corre sin clave y B
    # con la que eligió A, y las dos tienen que quedar emparejadas en el informe.
    local v="$1" sif="$2" clave="$3" et="$4" D="$BASE/$1"
    correr "$v" "l1_$et" env L1G_CONTAINER="$sif" \
        L1G_GEOTIFF="$D/jpss/geotiff" L1G_VISTAS="$D/jpss/vistas" \
        L1G_STATE_DIR="$D/state/l1" L1G_LOG_BASE="$D/log" \
        "$SCRIPT_DIR/run_polar2grid_l1.sh" ${clave:+-p "$clave"}
    # Sin -p, la pasada es la que haya elegido L1 con A: su marcador lleva la clave.
    if [ -z "$clave" ]; then
        clave="$(find "$D/state/l1" -maxdepth 1 -name '*.done' -printf '%f\n' 2>/dev/null | head -1)"
        clave="${clave%.done}"
        if [ -z "$clave" ]; then
            echo "      L1 no dejó marcador: no sé qué pasada correr en EDR. Usa -p." >&2
            return 1
        fi
        CLAVE_AUTO="$clave"
    fi
    correr "$v" "edr_$et" env P2G_CONTAINER="$sif" \
        P2G_GEOTIFF="$D/jpss/geotiff" P2G_VISTAS="$D/jpss/vistas" \
        P2G_STATE_DIR="$D/state/edr" P2G_LOG_BASE="$D/log" \
        "$SCRIPT_DIR/run_polar2grid_edr.sh" -p "$clave"
}

metop() {
    local v="$1" sif="$2" D="$BASE/$1"
    if [ -n "$HRPT" ]; then
        correr "$v" avhrr env AVHRR_CONTAINER="$sif" \
            AVHRR_GEOTIFF="$D/metop/geotiff/avhrr" AVHRR_VISTAS="$D/metop/vistas/avhrr" \
            AVHRR_STATE_DIR="$D/state/avhrr" AVHRR_LOG_BASE="$D/log" \
            "$SCRIPT_DIR/run_polar2grid_avhrr.sh" "$HRPT"
    fi
    if [ -n "$IMG" ]; then
        correr "$v" mirs env P2G_CONTAINER="$sif" \
            MIRS_METOP_GEOTIFF="$D/metop/geotiff/mirs" MIRS_METOP_VISTAS="$D/metop/vistas/mirs" \
            MIRS_METOP_P2G_STATE="$D/state/mirs" MIRS_METOP_P2G_LOG="$D/log" \
            "$SCRIPT_DIR/run_polar2grid_mirs_metop.sh" "$IMG"
    fi
    if [ -n "$CRUDO" ]; then
        correr "$v" sondeo env P2G_CONTAINER="$sif" \
            HEAP_METOP_GEOTIFF="$D/metop/geotiff/sounder" HEAP_METOP_VISTAS="$D/metop/vistas/sounder" \
            HEAP_METOP_P2G_STATE="$D/state/sondeo" HEAP_METOP_P2G_LOG="$D/log" \
            "$SCRIPT_DIR/run_polar2grid_heap_metop.sh" "$CRUDO"
    fi
}

echo "A: $SIF_A"
echo "B: $SIF_B"
echo "Árbol: $BASE"
T0=$(date +%s)

CLAVE_AUTO=""
for v in a b; do
    sif="$SIF_A"; [ "$v" = b ] && sif="$SIF_B"
    echo "--- $v: $(basename "$sif")"
    if [ "$JPSS" -eq 1 ]; then
        if [ "${#PASADAS[@]}" -eq 0 ]; then
            # B corre sobre la pasada que eligió A, no sobre la que elija ella.
            jpss "$v" "$sif" "$CLAVE_AUTO" auto || true
        else
            for p in "${PASADAS[@]}"; do jpss "$v" "$sif" "$p" "$p" || true; done
        fi
    fi
    [ "$METOP" -eq 0 ] || metop "$v" "$sif"
done

# --- Informe ---
{
    echo "Comparación de Polar2Grid, $(date '+%Y-%m-%d %H:%M')"
    echo "A: $SIF_A"
    echo "B: $SIF_B"
    [ "$JPSS" -eq 0 ]  || echo "JPSS: ${PASADAS[*]:-$CLAVE_AUTO (automática)}"
    [ "$METOP" -eq 0 ] || echo "METOP: avhrr=${HRPT:--} mirs=${IMG:--} sondeo=${CRUDO:--}"
    echo
    echo "Corridas (código, segundos):"
    awk -F'\t' '{ k=$2; c[k]=c[k] sprintf("  %s: %s en %ss", toupper($1), $3, $4) }
                !(k in o) { o[k]=++n; nom[n]=k }
                END { for (i=1;i<=n;i++) printf "  %-28s%s\n", nom[i], c[nom[i]] }' "$BASE/corridas.tsv"
    echo
    apptainer exec --pwd "$BASE" -B "$BASE" -B "$SCRIPT_DIR" "$SIF_B" \
        "$PY_BUNDLE" "$SCRIPT_DIR/comparar_geotiff.py" "$BASE/a" "$BASE/b" \
        --tsv "$BASE/geotiff.tsv" 2>&1 | grep -v 'gdalvrt.xsd' || true
    echo
    echo "Vistas (JPG, SVG):"
    ( cd "$BASE/a" && find . -name '*.jpg' -o -name '*.svg' | sort ) > "$BASE/vistas_a.txt"
    ( cd "$BASE/b" && find . -name '*.jpg' -o -name '*.svg' | sort ) > "$BASE/vistas_b.txt"
    echo "  en A $(wc -l < "$BASE/vistas_a.txt"), en B $(wc -l < "$BASE/vistas_b.txt"), en las dos $(comm -12 "$BASE/vistas_a.txt" "$BASE/vistas_b.txt" | wc -l)"
    comm -23 "$BASE/vistas_a.txt" "$BASE/vistas_b.txt" | sed 's/^/  [solo_A] /'
    comm -13 "$BASE/vistas_a.txt" "$BASE/vistas_b.txt" | sed 's/^/  [solo_B] /'
    echo
    echo "Duración total: $(( ($(date +%s) - T0) / 60 )) min"
} > "$INFORME"

echo
cat "$INFORME"
