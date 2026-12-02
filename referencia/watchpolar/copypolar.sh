#!/bin/bash

if [ ! -z "$1" ]
then
    file=$1
else
    echo "Usanza:  $0 <archivo polar raw>"
    exit 1
fi

logfile=/home/teradm/watchpolar/watchlog.txt
watchdir=/nexus/data1/passdisk
destdir=lanotadm@192.168.124.211:/data/input/polar/raw/

fullfilename=$watchdir/$file
# Verifica que tenga un peso minimo
if [ -s $fullfilename ]; then
    echo "Enviando $fullfilename to processing" >> $logfile
    # Copia el archivo a stratus y arranca un proceso
    scp $fullfilename $destdir
    ssh lanotadm@192.168.124.211 "/home/lanotadm/bin/recibe.sh $file 2>&1 &" >> $logfile
else
    echo "Invalid file $fullfilename" >> $logfile
fi
