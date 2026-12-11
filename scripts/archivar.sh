#!/bin/bash
# ==============================================================================
# archivar.sh — archivo a largo plazo en /depot de lo que la cadena no puede
# regenerar: crudos, ancillary, vistas, logs y el software de cada versión.
#
# Para cron, diario, después de que limpiar.sh haya hecho lo suyo y lejos de las
# tandas de pasadas (07-09 y 19-21 UTC). 05:30 CST son las 11:30 UTC:
#
#   30 5 * * * flock -n /data/tmp/archivar.lock /opt/lanot/polares/scripts/archivar.sh >> /var/log/lanot/polares/cadena/archivar.log 2>&1
#
# Qué se archiva y por qué está en config/archivo.tsv. Aquí solo está cómo.
#
# Sustituye a almacena_polar_raw.sh y almacena_polar.sh, del cron de lanotadm en
# stratus. De almacena_polar.sh 3.4 se conserva lo que estaba bien: tars por día y
# por semana juliana, y "solo cuenta lo que de verdad quedó dentro". Cambia:
#
#   - No borra los originales: de eso se encarga limpiar.sh con su retención.
#   - Nunca reescribe ni anexa a un tar. Lo que llegue tarde va a una parte nueva
#     (<prefijo>-<AAAAJJJ>.2.tar). Un tar que se escribió y se verificó no se
#     vuelve a tocar, y en Lustre anexar obliga a releer el archivo entero.
#   - Cada parte lleva al lado un índice (.idx) con sus miembros. Saber qué falta
#     es leer los índices, no listar tars de decenas de GB; y encontrar un archivo
#     en el archivo es un grep sobre ellos.
#   - Escribe en un temporal, verifica que la lista de miembros sea exactamente la
#     esperada, y solo entonces lo pone en su nombre definitivo.
#   - Antes de escribir comprueba que en /depot quede la reserva
#     (ARCHIVO_RESERVA_GB): estaba al 96 % el 2026-11-21.
#   - El día de un archivo es el de su mtime, en UTC: nunca se escapa uno por un
#     nombre que no se supo leer.
#
# Árbol (decidido el 2026-12-11, igual que GOES en /depot): por día del año y
# sin carpeta de semana, desde ARCHIVO_SIN_SEMANA_DESDE (2027-01-01: 2026 queda
# entero con semana). Lo anterior se queda donde está; restaurar.sh lee las dos.
#
#   modo dia     <destino>/<año>/<prefijo>-<AAAAJJJ>[.N].tar[.zst] + .idx
#   modo suelto  <destino>/<año>/<JJJ>/<ruta relativa>[.zst], sin tar: un
#                archivo se saca sin leer el día entero (petición de Uriel para
#                los crudos de VIIRS). Comprimido archivo por archivo si la tabla
#                lo pide. Antes del corte, el modo suelto escribe como "dia".
#   antes        <destino>/<año>/<semana>/<prefijo>-<AAAAJJJ>[.N].tar[.zst]
#
# Regla para elegir: suelto, salvo que sean muchos archivos chicos (los logs).
#
# Recuperar: /opt/lanot/depot/restaurar.sh (LANOT_cluster/depot), que lee los
# tres árboles de arriba.
#
# Códigos de salida: 0 todo bien, 1 algún error (el resto de las series sigue).
#
# Variables de entorno:
#   ARCHIVO_TSV         Tabla              (def. <scripts>/../config/archivo.tsv)
#   ARCHIVO_RAIZ        Raíz del archivo   (def. /depot/polar)
#   ARCHIVO_MONTAJE     Punto de montaje   (def. /depot) — se exige montado
#   ARCHIVO_DESFASE     Días antes de archivar un día (def. 2)
#   ARCHIVO_VENTANA     Días hacia atrás que se revisan (def. 10)
#   ARCHIVO_RESERVA_GB  Espacio libre mínimo a dejar en el montaje (def. 2000)
#   ARCHIVO_ZSTD        Compresor          (def. "zstd -T4 -3")
#   ARCHIVO_LOCK        Candado propio     (def. /data/tmp/archivar.corrida.lock)
#   ARCHIVO_SIN_SEMANA_DESDE  Primer día sin carpeta de semana (def. 2027-01-01)
# ==============================================================================

set -uo pipefail
export TZ=UTC LC_ALL=C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TSV="${ARCHIVO_TSV:-$SCRIPT_DIR/../config/archivo.tsv}"
RAIZ="${ARCHIVO_RAIZ:-/depot/polar}"
MONTAJE="${ARCHIVO_MONTAJE:-/depot}"
DESFASE="${ARCHIVO_DESFASE:-2}"
VENTANA="${ARCHIVO_VENTANA:-10}"
RESERVA_GB="${ARCHIVO_RESERVA_GB:-2000}"
ZSTD="${ARCHIVO_ZSTD:-zstd -T4 -3}"
LOCK="${ARCHIVO_LOCK:-/data/tmp/archivar.corrida.lock}"
SIN_SEMANA_DESDE="${ARCHIVO_SIN_SEMANA_DESDE:-2027-01-01}"

# Al fondo de la cola de disco y de CPU. Se reejecuta una sola vez.
if [ -z "${_ARCHIVAR_IONICE:-}" ] && command -v ionice >/dev/null; then
    export _ARCHIVAR_IONICE=1
    exec ionice -c3 nice -n 19 "$0" "$@"
fi

DRY_RUN=0
SOLO=""
DESDE=""
HASTA=""

uso() {
    cat <<EOF
Uso:
  $0                     Archiva los días cerrados de la ventana
  $0 --verificar         Solo dice qué archivaría y cuánto pesa

Opciones:
  -n, --verificar, --dry-run
  -s, --solo S1[,S2…]    Solo esas series (columna "serie" de la tabla)
  -d, --desde AAAA-MM-DD Primer día (def. hoy − $VENTANA). Para rellenar hacia atrás
  -a, --hasta AAAA-MM-DD Último día (def. hoy − $DESFASE). Nunca hoy: no está cerrado
  -h, --help

Tabla: $TSV
Raíz:  $RAIZ
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        -n|--verificar|--dry-run) DRY_RUN=1 ;;
        -s|--solo)  SOLO="${2:?falta la serie}"; shift ;;
        -d|--desde) DESDE="${2:?falta la fecha}"; shift ;;
        -a|--hasta) HASTA="${2:?falta la fecha}"; shift ;;
        -h|--help)  uso; exit 0 ;;
        *) echo "Opción desconocida: $1" >&2; uso >&2; exit 1 ;;
    esac
    shift
done

HOY=$(date +%F)
[ -n "$DESDE" ] || DESDE=$(date -d "$HOY -$VENTANA days" +%F)
[ -n "$HASTA" ] || HASTA=$(date -d "$HOY -$DESFASE days" +%F)
for f in "$DESDE" "$HASTA"; do
    date -d "$f" +%F >/dev/null 2>&1 || { echo "❌ Fecha inválida: $f" >&2; exit 1; }
done
if [[ ! "$HASTA" < "$HOY" ]]; then
    echo "❌ --hasta $HASTA: el día de hoy ($HOY) todavía no está cerrado" >&2; exit 1
fi
if [[ "$HASTA" < "$DESDE" ]]; then
    echo "❌ --hasta $HASTA es anterior a --desde $DESDE" >&2; exit 1
fi

[ -f "$TSV" ] || { echo "❌ No existe la tabla $TSV" >&2; exit 1; }

# Candado propio, además del flock del cron: una corrida a mano no debe pisarse
# con la del cron. Tiene que ser OTRO archivo que el del cron (archivar.lock):
# flock(1) lo toma en un descriptor que hereda el script, y al abrir el mismo
# archivo de nuevo el flock de aquí choca con el del padre. El cron del 2026-11-22
# 05:30 salió así en "Otra corrida tiene el candado" sin haber ninguna.
if [ "$DRY_RUN" -eq 0 ]; then
    exec 9>"$LOCK" || { echo "❌ No se pudo abrir el candado $LOCK" >&2; exit 1; }
    flock -n 9 || { echo "⏭  Otra corrida de archivar.sh tiene el candado $LOCK"; exit 0; }
fi

if ! mountpoint -q "$MONTAJE"; then
    echo "❌ $MONTAJE no está montado: no se archiva nada" >&2; exit 1
fi
if [ "$DRY_RUN" -eq 0 ] && [ ! -w "$RAIZ" ]; then
    echo "❌ Sin permiso de escritura en $RAIZ" >&2; exit 1
fi

TMP=$(mktemp -d "${TMPDIR:-/tmp}/archivar.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

INICIO=$(date +%s)
ERRORES=0
TOTAL_PARTES=0
TOTAL_ARCHIVOS=0
TOTAL_BYTES=0

# ------------------------------------------------------------------------------
libre_gb() { df -P --block-size=1G "$MONTAJE" | awk 'NR==2 {print $4}'; }

echo "=============================================================================="
echo "[$(date '+%F %T')] archivar.sh — días $DESDE a $HASTA$( [ "$DRY_RUN" -eq 1 ] && echo ' (verificar: no se escribe nada)')"
echo "  Raíz: $RAIZ · libres en $MONTAJE: $(libre_gb) GB · reserva: $RESERVA_GB GB"
echo "=============================================================================="

gb() { awk -v b="$1" 'BEGIN { printf "%.2f", b / 1e9 }'; }

# ¿Cabe? Deja RESERVA_GB libres después de escribir.
cabe() {
    local bytes="$1" libre
    libre=$(libre_gb)
    awk -v b="$bytes" -v l="$libre" -v r="$RESERVA_GB" 'BEGIN { exit !(l - b / 2^30 >= r) }'
}

semana() { printf "%02d" $(( 10#$(date -d "$1" +%j) / 7 + 1 )); }

# Directorio de los paquetes de un día: con semana antes del corte, sin ella después.
dir_dia() {
    local destino="$1" dia="$2"
    if [[ "$dia" < "$SIN_SEMANA_DESDE" ]]; then
        echo "$RAIZ/$destino/${dia:0:4}/$(semana "$dia")"
    else
        echo "$RAIZ/$destino/${dia:0:4}"
    fi
}

# Lo que ya está archivado de un día, en cualquiera de sus formas: miembros de
# los índices (con y sin semana) y archivos sueltos (sin el .zst). Así ni un
# cambio de corte ni de modo vuelve a guardar lo que ya se guardó.
ya_archivado() {
    local destino="$1" dia="$2" anio jjj base
    anio=${dia:0:4}; jjj=$(date -d "$dia" +%j)
    base="${destino//\//.}-$anio$jjj"
    {
        cat "$RAIZ/$destino/$anio/$base".idx "$RAIZ/$destino/$anio/$base".*.idx \
            "$RAIZ/$destino/$anio/$(semana "$dia")/$base".idx \
            "$RAIZ/$destino/$anio/$(semana "$dia")/$base".*.idx 2>/dev/null | cut -f1
        [ -d "$RAIZ/$destino/$anio/$jjj" ] &&
            (cd "$RAIZ/$destino/$anio/$jjj" && find . -type f ! -name '.*' | sed 's|^\./||; s|\.zst$||')
    } | sort -u
}

# Opciones de tar para (des)comprimir.
tar_comp() { [ "$1" = "zst" ] && printf -- '-I\n%s\n' "$ZSTD"; }
tar_lee()  { [ "$1" = "zst" ] && printf -- '-I\nzstd\n'; }

# ------------------------------------------------------------------------------
# Una parte del modo "dia": los archivos de <lista> (rutas relativas a <origen>)
# que todavía no estén en ningún índice de ese día.
archivar_dia() {
    local serie="$1" origen="$2" destino="$3" dia="$4" lista="$5" comp="$6"
    local anio jjj destdir rel prefijo base ya nuevos bytes n ext nombre tmp
    anio=${dia:0:4}
    jjj=$(date -d "$dia" +%j)
    destdir=$(dir_dia "$destino" "$dia")
    rel=${destdir#"$RAIZ/"}
    prefijo=${destino//\//.}
    base="$prefijo-$anio$jjj"

    ya="$TMP/ya"; nuevos="$TMP/nuevos"
    ya_archivado "$destino" "$dia" > "$ya"
    # Solo lo que sigue existiendo: limpiar.sh pudo llevárselo entre el find y aquí.
    sort -u "$lista" | comm -23 - "$ya" | while IFS= read -r m; do
        [ -f "$origen/$m" ] && printf '%s\n' "$m"
    done > "$nuevos"

    n=$(wc -l < "$nuevos")
    [ "$n" -gt 0 ] || return 0

    bytes=$(cd "$origen" && tr '\n' '\0' < "$nuevos" | xargs -0 stat -c %s | awk '{s += $1} END {print s + 0}')

    # Primera parte sin número; las que lleguen tarde, .2, .3…
    ext=".tar"; [ "$comp" = "zst" ] && ext=".tar.zst"
    if ! ls "$destdir/$base".idx >/dev/null 2>&1; then
        nombre="$base"
    else
        local k=2
        while [ -e "$destdir/$base.$k.idx" ]; do k=$((k + 1)); done
        nombre="$base.$k"
    fi

    if [ "$DRY_RUN" -eq 1 ]; then
        printf "  [verificar] %-52s %6d archivos %9s GB\n" "$rel/$nombre$ext" "$n" "$(gb "$bytes")"
        TOTAL_PARTES=$((TOTAL_PARTES + 1)); TOTAL_ARCHIVOS=$((TOTAL_ARCHIVOS + n)); TOTAL_BYTES=$((TOTAL_BYTES + bytes))
        return 0
    fi

    if ! cabe "$bytes"; then
        echo "  ❌ $serie $dia: $(gb "$bytes") GB no caben dejando $RESERVA_GB GB libres en $MONTAJE ($(libre_gb) GB)"
        ERRORES=$((ERRORES + 1)); return 1
    fi

    mkdir -p "$destdir" || { echo "  ❌ No se pudo crear $destdir"; ERRORES=$((ERRORES + 1)); return 1; }
    tmp="$destdir/.$nombre$ext.tmp.$$"
    local opc=() lee=()
    mapfile -t opc < <(tar_comp "$comp")
    mapfile -t lee < <(tar_lee "$comp")

    printf "  %-52s %6d archivos %9s GB… " "$rel/$nombre$ext" "$n" "$(gb "$bytes")"
    if ! tar "${opc[@]}" -C "$origen" -cf "$tmp" --no-recursion --verbatim-files-from -T "$nuevos" 2> "$TMP/tar.err"; then
        echo "FALLÓ"; sed 's/^/      /' "$TMP/tar.err" | head -5
        rm -f "$tmp"; ERRORES=$((ERRORES + 1)); return 1
    fi
    # Lo que de verdad quedó dentro, contra lo que se pidió.
    if ! tar "${lee[@]}" -tf "$tmp" 2>/dev/null | sort > "$TMP/dentro" \
       || ! cmp -s "$TMP/dentro" "$nuevos"; then
        echo "NO CUADRA: $(wc -l < "$TMP/dentro") miembros de $n; no se guarda"
        rm -f "$tmp"; ERRORES=$((ERRORES + 1)); return 1
    fi
    cp "$nuevos" "$destdir/.$nombre.idx.tmp.$$" \
        && mv "$tmp" "$destdir/$nombre$ext" \
        && mv "$destdir/.$nombre.idx.tmp.$$" "$destdir/$nombre.idx" \
        || { echo "FALLÓ al ponerlo en su lugar"; rm -f "$tmp" "$destdir/.$nombre.idx.tmp.$$"; ERRORES=$((ERRORES + 1)); return 1; }
    echo "ok"
    TOTAL_PARTES=$((TOTAL_PARTES + 1)); TOTAL_ARCHIVOS=$((TOTAL_ARCHIVOS + n)); TOTAL_BYTES=$((TOTAL_BYTES + bytes))
}

# Modo "suelto" (desde el corte): cada archivo de <lista> que no esté ya
# archivado, a <destino>/<año>/<JJJ>/ con su ruta relativa. Se escribe en un
# temporal con punto, se compara contra el original (descomprimido, si va .zst)
# y solo entonces se pone en su nombre. Nunca se reescribe uno que ya esté.
archivar_suelto() {
    local serie="$1" origen="$2" destino="$3" dia="$4" lista="$5" comp="$6"
    local anio jjj destdir ya nuevos bytes n m dst tmp ok=0 mal=0
    anio=${dia:0:4}
    jjj=$(date -d "$dia" +%j)
    destdir="$RAIZ/$destino/$anio/$jjj"

    ya="$TMP/ya"; nuevos="$TMP/nuevos"
    ya_archivado "$destino" "$dia" > "$ya"
    sort -u "$lista" | comm -23 - "$ya" | while IFS= read -r m; do
        [ -f "$origen/$m" ] && printf '%s\n' "$m"
    done > "$nuevos"

    n=$(wc -l < "$nuevos")
    [ "$n" -gt 0 ] || return 0
    bytes=$(cd "$origen" && tr '\n' '\0' < "$nuevos" | xargs -0 stat -c %s | awk '{s += $1} END {print s + 0}')

    if [ "$DRY_RUN" -eq 1 ]; then
        printf "  [verificar] %-52s %6d archivos %9s GB\n" "$destino/$anio/$jjj/" "$n" "$(gb "$bytes")"
        TOTAL_PARTES=$((TOTAL_PARTES + 1)); TOTAL_ARCHIVOS=$((TOTAL_ARCHIVOS + n)); TOTAL_BYTES=$((TOTAL_BYTES + bytes))
        return 0
    fi
    # Sin comprimir es la cota alta de lo que se va a escribir.
    if ! cabe "$bytes"; then
        echo "  ❌ $serie $dia: $(gb "$bytes") GB no caben dejando $RESERVA_GB GB libres en $MONTAJE ($(libre_gb) GB)"
        ERRORES=$((ERRORES + 1)); return 1
    fi

    printf "  %-52s %6d archivos %9s GB… " "$destino/$anio/$jjj/" "$n" "$(gb "$bytes")"
    while IFS= read -r m; do
        dst="$destdir/$m"; [ "$comp" = "zst" ] && dst="$dst.zst"
        tmp="$(dirname "$dst")/.$(basename "$dst").tmp.$$"
        if ! mkdir -p "$(dirname "$dst")"; then mal=$((mal + 1)); continue; fi
        if [ "$comp" = "zst" ]; then
            # shellcheck disable=SC2086
            $ZSTD -q -c "$origen/$m" > "$tmp" 2> "$TMP/zst.err" \
                && zstd -q -dc "$tmp" | cmp -s - "$origen/$m"
        else
            cp "$origen/$m" "$tmp" && cmp -s "$tmp" "$origen/$m"
        fi
        # mv -n: si apareció entre tanto (otra corrida), no se pisa.
        if [ $? -eq 0 ] && touch -r "$origen/$m" "$tmp" && mv -n "$tmp" "$dst" && [ ! -e "$tmp" ]; then
            ok=$((ok + 1))
        else
            echo; echo "    ❌ $m"; rm -f "$tmp"; mal=$((mal + 1))
        fi
    done < "$nuevos"
    if [ "$mal" -eq 0 ]; then echo "ok"; else echo "  $ok bien, $mal con error"; ERRORES=$((ERRORES + 1)); fi
    TOTAL_PARTES=$((TOTAL_PARTES + 1)); TOTAL_ARCHIVOS=$((TOTAL_ARCHIVOS + ok)); TOTAL_BYTES=$((TOTAL_BYTES + bytes))
}

# Modos "dia", "dia_subdirs", "suelto" y "suelto_subdirs": un solo find por
# fila, agrupado por (subdir, día). El suelto antes del corte va como "dia".
serie_dia() {
    local serie="$1" modo="$2" origen="$3" destino="$4" incluir="$5" excluir="$6" comp="$7"
    local filtrado="$TMP/filtrado" clave dia sub
    [ -d "$origen" ] || { echo "  ⚠ $serie: no existe $origen"; return 0; }

    # dia \t subdir \t miembro. ENVIRON y no -v: -v procesaría las '\' de las ERE.
    find "$origen" -type f -printf '%TY-%Tm-%Td\t%P\n' 2>/dev/null |
    INC="$incluir" EXC="$excluir" DESDE="$DESDE" HASTA="$HASTA" MODO="$modo" awk -F'\t' '
        BEGIN { inc = ENVIRON["INC"]; exc = ENVIRON["EXC"] }
        $1 < ENVIRON["DESDE"] || $1 > ENVIRON["HASTA"] { next }
        {
            n = split($2, p, "/"); nombre = p[n]
            if (inc != "-" && nombre !~ inc) next
            if (exc != "-" && $2 ~ exc) next
            if (ENVIRON["MODO"] ~ /_subdirs$/) {
                if (n < 2) next                       # suelto en la raíz: no es de ningún subdir
                sub_ = p[1]; m = substr($2, length(p[1]) + 2)
            } else { sub_ = "."; m = $2 }
            print $1 "\t" sub_ "\t" m
        }' | sort > "$filtrado"

    if [ ! -s "$filtrado" ]; then
        echo "  $serie: nada en la ventana"; return 0
    fi
    # Sustitución de proceso y no tubería: en una tubería el while corre en una
    # subshell y se perderían los contadores y los errores.
    local fn
    while IFS=$'\t' read -r dia sub; do
        awk -F'\t' -v d="$dia" -v s="$sub" '$1 == d && $2 == s { print $3 }' "$filtrado" > "$TMP/lista"
        fn=archivar_dia
        [[ "$modo" == suelto* && ! "$dia" < "$SIN_SEMANA_DESDE" ]] && fn=archivar_suelto
        if [ "$sub" = "." ]; then
            $fn "$serie" "$origen" "$destino" "$dia" "$TMP/lista" "$comp"
        else
            $fn "$serie" "$origen/$sub" "$destino/$sub" "$dia" "$TMP/lista" "$comp"
        fi
    done < <(cut -f1,2 "$filtrado" | sort -u)
}

# Modo "instantanea": cada elemento del primer nivel, entero, una vez por versión.
serie_instantanea() {
    local serie="$1" origen="$2" destino="$3" incluir="$4" excluir="$5" comp="$6"
    local destdir="$RAIZ/$destino" e ruta fecha final tmp bytes nuevas=0
    [ -d "$origen" ] || { echo "  ⚠ $serie: no existe $origen"; return 0; }

    for e in $(ls -A "$origen"); do
        ruta="$origen/$e"
        [ "$incluir" = "-" ] || [[ "$e" =~ $incluir ]] || continue
        [ "$excluir" = "-" ] || ! [[ "$e" =~ $excluir ]] || continue
        [[ "$e" == *.lock ]] && continue

        if [ -d "$ruta" ]; then
            # Solo archivos: el mtime de un directorio cambia con cualquier
            # candado que se cree y se borre dentro, y daría versiones falsas.
            fecha=$(find "$ruta" -type f ! -name '*.lock' -printf '%T@\n' 2>/dev/null | sort -n | tail -1)
            [ -n "$fecha" ] || continue
            fecha=$(date -d "@${fecha%.*}" +%Y%m%d)
            final="$e.$fecha.tar"; [ "$comp" = "zst" ] && final="$final.zst"
            bytes=$(du -sb "$ruta" | cut -f1)
        elif [ -f "$ruta" ]; then
            fecha=$(date -d "@$(stat -c %Y "$ruta")" +%Y%m%d)
            if [[ "$e" == *.* ]]; then final="${e%.*}.$fecha.${e##*.}"; else final="$e.$fecha"; fi
            bytes=$(stat -c %s "$ruta")
        else
            continue
        fi
        [ -e "$destdir/$final" ] && continue
        nuevas=$((nuevas + 1))

        if [ "$DRY_RUN" -eq 1 ]; then
            printf "  [verificar] %-52s %9s GB\n" "$destino/$final" "$(gb "$bytes")"
            TOTAL_PARTES=$((TOTAL_PARTES + 1)); TOTAL_BYTES=$((TOTAL_BYTES + bytes)); continue
        fi
        if ! cabe "$bytes"; then
            echo "  ❌ $serie $e: $(gb "$bytes") GB no caben dejando $RESERVA_GB GB libres"
            ERRORES=$((ERRORES + 1)); continue
        fi
        mkdir -p "$destdir"
        tmp="$destdir/.$final.tmp.$$"
        printf "  %-52s %9s GB… " "$destino/$final" "$(gb "$bytes")"
        if [ -d "$ruta" ]; then
            local opc=() lee=()
            mapfile -t opc < <(tar_comp "$comp")
            mapfile -t lee < <(tar_lee "$comp")
            (cd "$origen" && find "$e" | sort) > "$TMP/esperado"
            if tar "${opc[@]}" -C "$origen" -cf "$tmp" "$e" 2> "$TMP/tar.err" \
               && tar "${lee[@]}" -tf "$tmp" 2>/dev/null | sed 's|/$||' | sort > "$TMP/dentro" \
               && cmp -s "$TMP/dentro" "$TMP/esperado"; then
                cp "$TMP/esperado" "$destdir/.$final.idx.tmp.$$" \
                    && mv "$tmp" "$destdir/$final" \
                    && mv "$destdir/.$final.idx.tmp.$$" "$destdir/${final%.tar*}.idx" \
                    && echo "ok" \
                    || { echo "FALLÓ al ponerlo en su lugar"; rm -f "$tmp"; ERRORES=$((ERRORES + 1)); }
            else
                echo "FALLÓ o NO CUADRA"; sed 's/^/      /' "$TMP/tar.err" | head -5
                rm -f "$tmp"; ERRORES=$((ERRORES + 1)); continue
            fi
        else
            if cp --preserve=timestamps "$ruta" "$tmp" && cmp -s "$ruta" "$tmp" && mv "$tmp" "$destdir/$final"; then
                echo "ok"
            else
                echo "FALLÓ"; rm -f "$tmp"; ERRORES=$((ERRORES + 1)); continue
            fi
        fi
        TOTAL_PARTES=$((TOTAL_PARTES + 1)); TOTAL_BYTES=$((TOTAL_BYTES + bytes))
    done
    [ "$nuevas" -gt 0 ] || echo "  $serie: sin versiones nuevas"
}

# ------------------------------------------------------------------------------
while IFS=$'\t' read -r serie modo origen destino incluir excluir comp; do
    [[ -z "$serie" || "$serie" == \#* ]] && continue
    if [ -n "$SOLO" ] && [[ ",$SOLO," != *",$serie,"* ]]; then continue; fi
    echo "--- $serie ($modo): $origen → $RAIZ/$destino"
    case "$modo" in
        dia|dia_subdirs|suelto|suelto_subdirs) serie_dia "$serie" "$modo" "$origen" "$destino" "$incluir" "$excluir" "$comp" ;;
        instantanea)     serie_instantanea "$serie" "$origen" "$destino" "$incluir" "$excluir" "$comp" ;;
        *) echo "  ❌ modo desconocido: $modo"; ERRORES=$((ERRORES + 1)) ;;
    esac
done < "$TSV"

DUR=$(( $(date +%s) - INICIO ))
echo "------------------------------------------------------------------------------"
printf "[%s] %s: %d partes, %d archivos, %s GB en %dm %02ds · errores: %d · libres en %s: %s GB\n" \
    "$(date '+%F %T')" "$( [ "$DRY_RUN" -eq 1 ] && echo 'Por archivar' || echo 'Archivado')" \
    "$TOTAL_PARTES" "$TOTAL_ARCHIVOS" "$(gb "$TOTAL_BYTES")" $((DUR / 60)) $((DUR % 60)) \
    "$ERRORES" "$MONTAJE" "$(libre_gb)"
[ "$ERRORES" -eq 0 ]
