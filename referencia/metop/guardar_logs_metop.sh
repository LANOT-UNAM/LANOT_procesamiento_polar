#!/bin/bash
# ==============================================================================
# guardar_logs_metop.sh — conserva los logs de la cadena METOP vieja
# ==============================================================================
#
# Corre en stratus, como lanotadm, mientras se decide el apagado de la rama vieja
# (docs/plan_metop.md). Se quita del cron al apagarla.
#
# metop2.sh escribe en ~/log/chain6-N_pass5N.log, que se sobrescribe cada 10
# pasadas (2.5 días), y el HEAP de tsom03 deja su log en ~/log2/metop{1,3}_.log,
# que se sobrescribe en CADA pasada del satélite. Aquí se copian con la hora de su
# última escritura (UTC) en el nombre, y los lee scripts/comparar_metop.py.
#
# Solo copia logs que lleven 5 min quietos, para no guardar uno a medias, y los
# deja primero con otro nombre en el destino: un corte no pasa por copia buena.
#
#   */10 * * * * /home/lanotadm/bin/guardar_logs_metop.sh
#
# Variable: LOGS_METOP_DEST (def. /datawork/tmp/logs_metop_vieja)
# ==============================================================================

set -u
DEST="${LOGS_METOP_DEST:-/datawork/tmp/logs_metop_vieja}"
mkdir -p "$DEST" || exit 1

# En log2 hay también chain6-*.log, pero son de septiembre, del esquema anterior
{
    find "$HOME/log"  -maxdepth 1 -type f -mmin +5 -name 'chain6-*.log' -print0
    find "$HOME/log2" -maxdepth 1 -type f -mmin +5 -name 'metop[13]_.log' -print0
} |
while IFS= read -r -d '' f; do
    base=$(basename "$f" .log)
    copia="$DEST/${base%_}_$(date -u -r "$f" +%Y%m%dT%H%M%S).log"
    [ -e "$copia" ] && continue
    if cp -p "$f" "$copia.parcial"; then
        mv "$copia.parcial" "$copia"
    else
        echo "ERROR copiando $f a $DEST" >&2
        rm -f "$copia.parcial"
    fi
done
