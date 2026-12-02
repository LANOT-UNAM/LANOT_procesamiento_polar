#!/bin/bash
#
# Copia un crudo polar de TeraScan a procesamiento y avisa que ya llegó.
# Lo llama watchpolar.sh en polaracq con cada CLOSE_WRITE.
#
# El aviso solo sale si la copia llegó completa. Se copia con un nombre
# temporal, se compara el tamaño y al final se renombra.

if [ -z "$1" ]; then
    echo "Usanza:  $0 <archivo polar raw>"
    exit 1
fi
file=$1

logfile=${LOGFILE:-/home/teradm/watchpolar/watchlog.txt}
watchdir=${WATCHDIR:-/nexus/data1/passdisk}

# stratus: hoy por la red de TeraScan. Con polaracq en la 172: 172.16.0.1
stratus=${STRATUS-192.168.124.211}

# Copia directa a la cadena nueva (tahan). Vacío = desactivada.
# NO activarla mientras el recibe.sh de stratus siga reenviando los crudos a
# tahan: cada pasada se procesaría dos veces.
directo=${DIRECTO-}

intentos=${INTENTOS:-5}
espera=${ESPERA:-30}        # segundos entre intentos
opciones=(-o BatchMode=yes -o ConnectTimeout=20 -o ServerAliveInterval=15 -o ServerAliveCountMax=4)

log() { echo "$(date -u +%Y%m%d-%H:%M:%S) $*" >> "$logfile"; }

# copiar <servidor> <dir. temporal> <dir. final> <nombre final>
copiar() {
    local destino=lanotadm@$1 parcial="$2/.$4.parcial" final="$3/$4" tam
    tam=$(stat -c %s "$origen") || return 1
    scp -q "${opciones[@]}" "$origen" "$destino:$parcial" 2>> "$logfile" &&
    ssh -n "${opciones[@]}" "$destino" \
        "[ \"\$(stat -c %s '$parcial')\" = $tam ] && mv -f '$parcial' '$final'" 2>> "$logfile"
}

# enviar <servidor> <dir. temporal> <dir. final> <nombre final> <recibe.sh>
enviar() {
    local i codigo
    for ((i = 1; i <= intentos; i++)); do
        copiar "$1" "$2" "$3" "$4" && break
        log "ERROR copiando $4 a $1 (intento $i de $intentos)"
        if ((i == intentos)); then
            log "ERROR $4 NO se envió a $1"
            ssh -n "${opciones[@]}" "lanotadm@$1" "rm -f '$2/.$4.parcial'" 2>> "$logfile"
            return 1
        fi
        sleep "$espera"
    done
    log "Copiado $4 a $1"

    # recibe.sh deja el proceso en segundo plano y regresa enseguida. Solo se
    # reintenta si falló la conexión (255), no si falló recibe.sh.
    for ((i = 1; i <= intentos; i++)); do
        ssh -n "${opciones[@]}" "lanotadm@$1" "$5 '$4'" >> "$logfile" 2>&1
        codigo=$?
        ((codigo == 255)) || break
        log "ERROR avisando a $1 de $4 (intento $i de $intentos)"
        ((i < intentos)) && sleep "$espera"
    done
    if ((codigo == 0)); then
        log "Avisado $1 de $4"
    else
        log "ERROR recibe.sh de $1 con $4: código $codigo"
        return 1
    fi
}

origen=$watchdir/$file
# Cada pasada dispara primero un cierre con cero bytes
if [ ! -s "$origen" ]; then
    echo "Invalid file $origen" >> "$logfile"
    exit 0
fi
echo "Enviando $origen to processing" >> "$logfile"

if [ -n "$directo" ]; then
    enviar "$directo" /datawork/input/polar/tmp /datawork/input/polar/raw \
        "${file}_$(date -u +%Y%m%dT%H%M%S)" /opt/lanot/polares/scripts/recibe.sh &
    pid=$!
fi
estado=0
if [ -n "$stratus" ]; then
    enviar "$stratus" /data/input/polar/raw /data/input/polar/raw \
        "$file" /home/lanotadm/bin/recibe.sh || estado=1
fi
if [ -n "$directo" ]; then
    wait "$pid" || estado=1
fi
exit $estado
