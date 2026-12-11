#!/bin/bash
# ==============================================================================
# prueba_archivar.sh — archivar.sh y restaurar.sh, de punta a punta, en un
# directorio temporal. No toca /depot ni /data.
#
# Arma crudos, vistas y logs falsos en dos días, uno antes y otro después del
# corte de la carpeta de semana, y comprueba:
#   - antes del corte todo va en tar con semana, como hasta ahora;
#   - después, los crudos sueltos y comprimidos, las vistas sueltas y los logs
#     en tar sin semana;
#   - una segunda corrida no vuelve a guardar nada, y un archivo tardío entra
#     solo él;
#   - restaurar.sh saca de las tres formas archivos idénticos a los originales.
#
#   ./scripts/prueba_archivar.sh
#   RESTAURAR=~/lanot/LANOT_cluster/depot/restaurar.sh ./scripts/prueba_archivar.sh
#
# RESTAURAR: def. /opt/lanot/depot/restaurar.sh, o el del clon de LANOT_cluster
# al lado de este repositorio si aquel no existe. Sale en 0 si todo pasa.
# ==============================================================================

set -uo pipefail
export TZ=UTC LC_ALL=C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ARCHIVAR="$SCRIPT_DIR/archivar.sh"
if [ -z "${RESTAURAR:-}" ]; then
    RESTAURAR=/opt/lanot/depot/restaurar.sh
    [ -x "$RESTAURAR" ] || RESTAURAR="$SCRIPT_DIR/../../../LANOT_cluster/depot/restaurar.sh"
fi
[ -f "$RESTAURAR" ] || { echo "No encuentro restaurar.sh (RESTAURAR=$RESTAURAR)"; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/prueba_archivar.XXXXXX")
trap 'rm -rf "$T"' EXIT
FALLAS=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FALLA $1"; FALLAS=$((FALLAS + 1)); fi; }

ANTES=2026-11-20      # día 324, semana 47 (jjj/7+1)
DESPUES=2026-12-05    # día 339
CORTE=2026-12-01

hacer() {   # hacer <archivo> <día>: contenido aleatorio, mtime al mediodía de ese día
    mkdir -p "$(dirname "$1")"
    head -c $((RANDOM * 7 + 100)) /dev/urandom > "$1"
    touch -d "$2 12:00" "$1"
}
for d in $ANTES $DESPUES; do
    hacer "$T/raw/chain1-1_pass1_${d//-/}T0700" "$d"
    hacer "$T/raw/chain1-2_pass2_${d//-/}T1900" "$d"
    hacer "$T/vistas/rgb/npp_rgb_${d//-/}.jpg" "$d"
    hacer "$T/vistas/fire/npp_fire_${d//-/}.jpg" "$d"
    hacer "$T/logs/${d//-/}_070000_sdr.log" "$d"
done
mkdir -p "$T/depot" "$T/orig" && cp -a "$T/raw" "$T/vistas" "$T/logs" "$T/orig/"

printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    crudos suelto "$T/raw" raw - - zst \
    vistas suelto_subdirs "$T/vistas" jpss/vistas - - - \
    logs dia "$T/logs" logs - - zst > "$T/archivo.tsv"

correr() {
    ARCHIVO_TSV="$T/archivo.tsv" ARCHIVO_RAIZ="$T/depot" ARCHIVO_MONTAJE=/ \
    ARCHIVO_RESERVA_GB=0 ARCHIVO_LOCK="$T/lock" ARCHIVO_SIN_SEMANA_DESDE=$CORTE \
    _ARCHIVAR_IONICE=1 "$ARCHIVAR" --desde $ANTES --hasta $DESPUES > "$T/log.$1" 2>&1
}

echo "== archivar.sh"
correr 1; check "primera corrida sin errores" '[ $? -eq 0 ]'
D="$T/depot"
check "antes del corte: crudos en tar con semana"   '[ -f $D/raw/2026/47/raw-2026324.tar.zst ] && [ -f $D/raw/2026/47/raw-2026324.idx ]'
check "antes del corte: vistas en tar con semana"   '[ -f $D/jpss/vistas/rgb/2026/47/jpss.vistas.rgb-2026324.tar ]'
check "después: crudos sueltos y comprimidos"       '[ -f $D/raw/2026/339/chain1-1_pass1_20261205T0700.zst ] && [ -f $D/raw/2026/339/chain1-2_pass2_20261205T1900.zst ]'
check "después: vistas sueltas, sin comprimir"      '[ -f $D/jpss/vistas/rgb/2026/339/npp_rgb_20261205.jpg ] && [ -f $D/jpss/vistas/fire/2026/339/npp_fire_20261205.jpg ]'
check "después: logs en tar sin semana"             '[ -f $D/logs/2026/logs-2026339.tar.zst ] && [ -f $D/logs/2026/logs-2026339.idx ]'
check "después: ningún tar de crudos"               '! ls $D/raw/2026/*.tar* $D/raw/2026/339/*.tar* >/dev/null 2>&1'
check "después: el mtime se conserva"               '[ "$(stat -c %Y $D/jpss/vistas/rgb/2026/339/npp_rgb_20261205.jpg)" = "$(stat -c %Y $T/vistas/rgb/npp_rgb_20261205.jpg)" ]'
check "sin temporales"                              '[ -z "$(find $D -name ".*tmp*")" ]'

find "$D" -type f | sort > "$T/antes2"
correr 2; check "segunda corrida sin errores" '[ $? -eq 0 ]'
find "$D" -type f | sort > "$T/despues2"
check "segunda corrida: no escribe nada"            'cmp -s $T/antes2 $T/despues2'

hacer "$T/raw/chain1-3_pass3_20261205T2100" $DESPUES
hacer "$T/logs/20261205_210000_sdr.log" $DESPUES
cp -a "$T/raw/chain1-3_pass3_20261205T2100" "$T/orig/raw/"
correr 3; check "tercera corrida sin errores" '[ $? -eq 0 ]'
find "$D" -type f | sort | comm -13 "$T/despues2" - > "$T/nuevos3"
check "lo tardío entra solo: 1 crudo y una parte .2 de logs" \
    '[ "$(wc -l < $T/nuevos3)" = 3 ] && grep -q "raw/2026/339/chain1-3_pass3_20261205T2100.zst$" $T/nuevos3 && grep -q "logs-2026339.2.tar.zst$" $T/nuevos3'

echo "== restaurar.sh ($RESTAURAR)"
r() { ARCHIVO_RAIZ="$D" bash "$RESTAURAR" "$@" > "$T/rest.log" 2>&1; }
r -s raw -d $ANTES -a $DESPUES -o "$T/sal/raw"
check "crudos de los dos días"     '[ $? -eq 0 ] && diff -r $T/orig/raw $T/sal/raw >/dev/null'
r -s raw -d $DESPUES -p '^chain1-2_' -o "$T/sal/uno"
check "un crudo suelto por patrón" '[ "$(ls $T/sal/uno)" = "chain1-2_pass2_20261205T1900" ] && cmp -s $T/sal/uno/chain1-2_pass2_20261205T1900 $T/orig/raw/chain1-2_pass2_20261205T1900'
check "mtime del restaurado"       '[ "$(stat -c %Y $T/sal/uno/chain1-2_pass2_20261205T1900)" = "$(stat -c %Y $T/orig/raw/chain1-2_pass2_20261205T1900)" ]'
r -s jpss/vistas/rgb -d $ANTES -a $DESPUES -o "$T/sal/rgb"
check "vistas con y sin semana"    'diff -r $T/orig/vistas/rgb $T/sal/rgb >/dev/null'
r -s logs -d $DESPUES -o "$T/sal/logs"
check "logs de las dos partes"     '[ "$(ls $T/sal/logs | wc -l)" = 2 ]'
r -s raw -d 2026-12-06 -o "$T/sal/nada"
check "día vacío: sale en 3"       '[ $? -eq 3 ]'

echo
if [ "$FALLAS" -eq 0 ]; then echo "0 fallas"; exit 0; fi
echo "$FALLAS fallas. Logs de archivar.sh:"; tail -n 15 "$T"/log.*
exit 1
