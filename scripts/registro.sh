#!/bin/bash
# ==============================================================================
# registro.sh — el registro de la cadena, para estadísticas.
#
# Biblioteca: se carga con `source`. La usan recibe.sh, procesar_pasada.sh y
# procesar_metop.sh.
#
# Por qué existe (decidido el 2026-12-15, estado "2026-12-15"): las estadísticas
# —pasadas por satélite, cuántas completas, tiempo por etapa, espera del GFS—
# salían de leer el texto de los logs, que cambia cuando cambia un mensaje y que
# vive en /, un disco chico y sin rotación. Aquí cada script escribe en el
# momento, con los datos que ya tiene en memoria, una línea por evento en una
# tabla TSV diaria. Es lo mismo que hacen los agregados de los logs de Apache de
# GOES (LANOT_procesamiento_goes/logs_web/), pero sin pasar por el log.
#
# Las tablas, en REGISTRO_DIR (def. /data/registro/polares), un archivo por día
# UTC del momento en que se registra: <tabla>_AAAAMMDD.tsv, con encabezado.
# Columnas en REGISTRO_COLUMNAS, abajo; la primera, "registrado", la pone
# registrar().
#
# Por día y no por mes por el archivo: archivar.sh guarda cada archivo una vez,
# cuando su día UTC ya cerró, y nunca lo reescribe. Un TSV mensual sigue
# cambiando y la copia del último día del mes saldría incompleta; uno diario deja
# de cambiar al terminar su día.
#
#   recepcion   un crudo que llegó, y a dónde se mandó        (recibe.sh)
#   pasadas     una corrida de una pasada, con su resultado   (procesar_*.sh)
#   etapas      cada etapa de esa corrida                     (procesar_*.sh)
#
# Una pasada que el barrido retoma aparece otra vez en pasadas y etapas, con su
# hora: es otra corrida. Para contar pasadas distintas, agrupar por clave.
#
# Fechas en ISO 8601 y UTC (2026-12-15T19:30:21Z); duraciones en segundos;
# "-" donde no hay dato. Ninguna celda lleva tabuladores ni saltos de línea.
#
# El registro NUNCA tumba a quien lo llama: si no puede escribir, avisa por
# stderr y devuelve 0. Perder una línea de estadística es preferible a perder
# una pasada.
#
# Va en /data y no en / ni en /tmp, y fuera del alcance de limpiar.sh (ver su
# ruta_permitida()). Lo archiva archivar.sh (serie "registro" de
# config/archivo.tsv). Si se agrega una columna, va AL FINAL: los archivos de
# días anteriores conservan su encabezado, y quien los lea debe ir por nombre
# de columna y no por posición.
# ==============================================================================

REGISTRO_DIR="${REGISTRO_DIR:-/data/registro/polares}"

declare -gA REGISTRO_COLUMNAS=(
    [recepcion]="registrado crudo bytes mtime_crudo cadena satelite rama destino"
    [pasadas]="registrado rama clave satelite entrada inicio_obs fin_obs llegada_crudo inicio fin duracion_s etapas ok fallos pospuestas sin_datos ya_estaban resultado log"
    [etapas]="registrado rama clave satelite etapa estado codigo inicio fin duracion_s productos log"
)

# registro_fecha <epoch>  →  2026-12-15T19:30:21Z ("-" si está vacío o es 0)
registro_fecha() {
    if [ -z "${1:-}" ] || [ "${1:-0}" = 0 ] || [ "${1:-}" = - ]; then
        echo -
    else
        date -u -d "@$1" '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || echo -
    fi
}

# registro_fecha_compacta AAAAMMDDHHMMSS (UTC, como VENTANA_INI) → ISO
registro_fecha_compacta() {
    local v="${1:-}"
    if [[ "$v" =~ ^[0-9]{14} ]]; then
        echo "${v:0:4}-${v:4:2}-${v:6:2}T${v:8:2}:${v:10:2}:${v:12:2}Z"
    else
        echo -
    fi
}

# registro_satelite <código>  →  nombre del satélite
# Los códigos de los nombres de archivo (j01, j02, npp; M01, M03 en AAPP) a los
# nombres que usa config/cadenas.tsv. Lo que no conoce lo deja igual.
registro_satelite() {
    case "${1:-}" in
        j01|J01|noaa20) echo NOAA-20 ;;
        j02|J02|noaa21) echo NOAA-21 ;;
        npp|NPP)        echo NPP     ;;
        M01|m01|ma1)    echo METOP-B ;;
        M03|m03|ma3)    echo METOP-C ;;
        "")             echo -       ;;
        *)              echo "$1"    ;;
    esac
}

# registrar <tabla> <campo>...
#
# Agrega una línea a la tabla del día UTC en curso. Los campos van en el orden de
# REGISTRO_COLUMNAS, sin "registrado", que se pone aquí. Un campo vacío se
# escribe como "-"; tabuladores y saltos de línea, como espacios.
registrar() {
    local tabla="${1:-}"; shift || true
    local cols="${REGISTRO_COLUMNAS[$tabla]:-}"
    local -a nombres
    local archivo linea campo esperados

    if [ -z "$cols" ]; then
        echo "registro: tabla desconocida: '$tabla'" >&2
        return 0
    fi
    read -r -a nombres <<< "$cols"
    esperados=$(( ${#nombres[@]} - 1 ))
    if [ "$#" -ne "$esperados" ]; then
        echo "registro: '$tabla' espera $esperados campos y llegaron $#; no se registra" >&2
        return 0
    fi

    local ahora; ahora=$(date -u +%s)
    linea="$(date -u -d "@$ahora" '+%Y-%m-%dT%H:%M:%SZ')"
    for campo in "$@"; do
        campo="${campo//$'\t'/ }"
        campo="${campo//$'\n'/ }"
        campo="${campo//$'\r'/ }"
        linea="$linea"$'\t'"${campo:--}"
    done

    if ! mkdir -p "$REGISTRO_DIR" 2>/dev/null; then
        echo "registro: no se pudo crear $REGISTRO_DIR; no se registra" >&2
        return 0
    fi
    # El día del archivo, del mismo instante que la columna "registrado"
    archivo="$REGISTRO_DIR/${tabla}_$(date -u -d "@$ahora" '+%Y%m%d').tsv"

    # Con candado: procesar_pasada.sh, procesar_metop.sh y el barrido pueden
    # escribir a la vez. El encabezado se decide dentro del candado, o dos
    # escritores que estrenan el día lo pondrían dos veces.
    if ! : >> "$archivo" 2>/dev/null; then
        echo "registro: no se pudo escribir en $archivo; no se registra" >&2
        return 0
    fi
    (
        flock -w 30 8 || { echo "registro: candado de $archivo ocupado; no se registra" >&2; exit 0; }
        [ -s "$archivo" ] || printf '%s\n' "${cols// /$'\t'}" >&8
        printf '%s\n' "$linea" >&8
    ) 8>>"$archivo"
    return 0
}
