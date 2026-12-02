#!/bin/bash
#
# Copia un crudo polar de TeraScan a procesamiento y avisa que ya llegó.
#
#   copypolar.sh <archivo>      lo llama watchpolar.sh con cada CLOSE_WRITE
#   copypolar.sh --conciliar    cron: envía lo que se haya quedado sin enviar
#
#   */10 * * * * /home/teradm/watchpolar/copypolar.sh --conciliar
#
# El aviso solo sale si la copia llegó completa. Se copia con un nombre
# temporal, se compara el tamaño y al final se renombra.
#
# La conciliación existe porque inotify no repite eventos: lo que se reciba con
# el monitor caído, o con el servidor apagado más de lo que duran los reintentos,
# no se volvería a enviar. Revisa el passdisk contra enviados.txt. No reenvía:
#   - lo ya enviado. Se reconoce por nombre, tamaño y hora, porque TeraScan
#     recicla los nombres cada 10 pasadas. La copia y el aviso se anotan aparte:
#     si solo faltó el aviso, no se vuelve a copiar;
#   - lo anterior a la primera vez que se usó ese destino (desde.<destino>), para
#     que instalar esto, o activar la copia directa, no reenvíe pasadas viejas;
#   - lo que tenga más de HORAS o menos de QUIETO minutos sin cambios.
#
# Para reenviar a mano una pasada ya enviada: FORZAR=1 copypolar.sh <archivo>

if [ -z "$1" ]; then
    echo "Usanza:  $0 <archivo polar raw> | --conciliar"
    exit 1
fi

base=${BASE:-/home/teradm/watchpolar}
logfile=${LOGFILE:-$base/watchlog.txt}
watchdir=${WATCHDIR:-/nexus/data1/passdisk}
enviados=$base/enviados.txt
candados=$base/candados

# stratus: hoy por la red de TeraScan. Con polaracq en la 172: 172.16.0.1
stratus=${STRATUS-192.168.124.211}

# Copia directa a la cadena nueva (tahan). Vacío = desactivada.
# NO activarla mientras el recibe.sh de stratus siga reenviando los crudos a
# tahan: cada pasada se procesaría dos veces.
directo=${DIRECTO-}

intentos=${INTENTOS:-5}
espera=${ESPERA:-30}        # segundos entre intentos
horas=${HORAS:-24}
quieto=${QUIETO:-10}        # minutos
opciones=(-o BatchMode=yes -o ConnectTimeout=20 -o ServerAliveInterval=15 -o ServerAliveCountMax=4)

log() { echo "$(date -u +%Y%m%d-%H:%M:%S) $*" >> "$logfile"; }

mkdir -p "$candados" || exit 1
touch "$enviados" || exit 1

# Desde cuándo se usa cada destino. Al desactivarlo se olvida.
for d in "stratus:$stratus" "directo:$directo"; do
    marca=$base/desde.${d%%:*}
    if [ -z "${d#*:}" ]; then
        rm -f "$marca"
    elif [ ! -e "$marca" ]; then
        touch "$marca"
    fi
done

# anotado <copiado|avisado> <destino> <archivo> <"tamaño hora">
anotado() { grep -qF " $1 $2 $3 $4" "$enviados"; }
anotar()  { echo "$(date -u +%Y%m%d-%H:%M:%S) $1 $2 $3 $4" >> "$enviados"; }

# ---------------------------------------------------------------------------
if [ "$1" = --conciliar ]; then
    exec 8> "$candados/conciliar"
    flock -n 8 || exit 0
    find "$watchdir" -maxdepth 1 -type f -name 'chain[0-9]*-*' -size +0 \
         -mmin "+$quieto" -mmin "-$((horas * 60))" -printf '%T@ %f\n' | sort -n |
    while read -r _ f; do
        id=$(stat -c '%s %Y' "$watchdir/$f") || continue
        falta=
        for d in "stratus:$stratus" "directo:$directo"; do
            rol=${d%%:*}
            [ -n "${d#*:}" ] && [ "$watchdir/$f" -nt "$base/desde.$rol" ] &&
                ! anotado avisado "$rol" "$f" "$id" && falta="$falta $rol"
        done
        [ -z "$falta" ] && continue
        log "CONCILIA $f: falta$falta"
        # Un intento por vuelta: el cron es el que insiste
        CONCILIAR=1 FORZAR= INTENTOS=1 "$0" "$f" < /dev/null 8>&-
    done
    exit 0
fi

# ---------------------------------------------------------------------------
file=$1
origen=$watchdir/$file

# copiar <rol> <servidor> <dir. temporal> <dir. final>
# Deja en $id y $final lo que copió: si el archivo cambia después, ya no coincide
copiar() {
    local destino=lanotadm@$2 parcial="$3/.$file.parcial"
    id=$(stat -c '%s %Y' "$origen") || return 1
    nombre_final "$1"
    scp -q "${opciones[@]}" "$origen" "$destino:$parcial" 2>> "$logfile" &&
    ssh -n "${opciones[@]}" "$destino" \
        "[ \"\$(stat -c %s '$parcial')\" = ${id% *} ] && mv -f '$parcial' '$4/$final'" 2>> "$logfile"
}

# En el buzón de tahan los nombres no se repiten. El sello es la hora del crudo y
# no la de la copia, para que un reenvío caiga en el mismo archivo.
nombre_final() {
    final=$file
    [ "$1" = directo ] && final="${file}_$(date -u -d "@${id#* }" +%Y%m%dT%H%M%S)"
}

# enviar <rol> <servidor> <dir. temporal> <dir. final> <recibe.sh>
enviar() {
    local i codigo id final
    id=$(stat -c '%s %Y' "$origen") || return 1
    nombre_final "$1"

    if [ -n "$CONCILIAR" ] && [ ! "$origen" -nt "$base/desde.$1" ]; then
        return 0
    fi
    if [ -z "$FORZAR" ] && anotado avisado "$1" "$file" "$id"; then
        return 0
    fi

    if [ -n "$FORZAR" ] || ! anotado copiado "$1" "$file" "$id"; then
        for ((i = 1; i <= intentos; i++)); do
            copiar "$1" "$2" "$3" "$4" && break
            log "ERROR copiando $file a $2 (intento $i de $intentos)"
            if ((i == intentos)); then
                log "ERROR $file NO se envió a $2"
                ssh -n "${opciones[@]}" "lanotadm@$2" "rm -f '$3/.$file.parcial'" 2>> "$logfile"
                return 1
            fi
            sleep "$espera"
        done
        anotar copiado "$1" "$file" "$id"
        log "Copiado $final a $2"
    fi

    # recibe.sh deja el proceso en segundo plano y regresa enseguida. Aquí solo se
    # reintenta si falló la conexión (255); si falló recibe.sh, lo hará el cron.
    for ((i = 1; i <= intentos; i++)); do
        ssh -n "${opciones[@]}" "lanotadm@$2" "$5 '$final'" >> "$logfile" 2>&1
        codigo=$?
        ((codigo == 255)) || break
        log "ERROR avisando a $2 de $final (intento $i de $intentos)"
        ((i < intentos)) && sleep "$espera"
    done
    if ((codigo == 0)); then
        anotar avisado "$1" "$file" "$id"
        log "Avisado $2 de $final"
    else
        log "ERROR recibe.sh de $2 con $final: código $codigo"
        return 1
    fi
}

# Cada pasada dispara primero un cierre con cero bytes
if [ ! -s "$origen" ]; then
    echo "Invalid file $origen" >> "$logfile"
    exit 0
fi

# Un envío a la vez por archivo: el monitor y el cron no se enciman
exec 9> "$candados/$file"
if ! flock -n 9; then
    log "$file ya se está enviando"
    exit 0
fi
echo "Enviando $origen to processing" >> "$logfile"

if [ -n "$directo" ]; then
    enviar directo "$directo" /datawork/input/polar/tmp /datawork/input/polar/raw \
        /opt/lanot/polares/scripts/recibe.sh &
    pid=$!
fi
estado=0
if [ -n "$stratus" ]; then
    enviar stratus "$stratus" /data/input/polar/raw /data/input/polar/raw \
        /home/lanotadm/bin/recibe.sh || estado=1
fi
if [ -n "$directo" ]; then
    wait "$pid" || estado=1
fi
exit $estado
