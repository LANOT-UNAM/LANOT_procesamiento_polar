#!/bin/bash
# ==============================================================================
# LANOT - UNAM | Visualización de productos Nivel 2 con Polar2Grid v3.3
# ==============================================================================
#
# Level 2 (ATMOS, LSR, ACSPO, Active Fire, sondeos, ozono, microondas) → GeoTIFF de datos + vistas
#
# Sin argumentos toma la PASADA más reciente que haya en el directorio de SDR y,
# si ya fue renderizada con éxito, avisa y no hace nada. Una pasada se
# identifica por satélite, fecha y hora de inicio (p. ej. j01_d20260811_t194733;
# ver pasadas.sh).
#
# Cada conjunto (ATMOS, LSR, ACSPO, FIRE, SOUNDER, OMPS, MIRS) es independiente: si uno
# falla, se reporta y los otros siguen. Basta con que alguno produzca imágenes
# para dar la pasada por renderizada.
#
# Dos etapas por conjunto, según la regla de la cadena: Polar2Grid remuestrea
# UNA vez (swath → rejilla) y entrega GeoTIFF de datos; lo visual sale de
# LANOT_tools. Aquí los productos llegan sin paleta, así que la vista la hace
# geotiff2view recoloreando con un CPT. El Level 1 (bandas, DNB, RGB) está en
# run_polar2grid_l1.sh.
#
# AQUÍ NO SE HACEN RGB. Se hacían —true_color_surf y false_color_surf, con el
# lector viirs_edr sobre los SurfRefl_* de LSR— pero salían casi idénticos a los
# true_color / false_color que run_polar2grid_l1.sh compone con viirs_sdr sobre
# los SDR, porque TOA con corrección de Rayleigh ≈ reflectancia de superficie. Se
# decidió el 2026-08-14 quedarse con los de Level 1, que están siempre
# disponibles: los de superficie dependen de que corra LSR, y LSR depende de
# ATMOS. Para recuperarlos: polar2grid.sh -r viirs_edr -p true_color_surf
# false_color_surf, sin --dtype float32 (un RGB no se puede guardar así), y
# vestirlos con mapdrawer en vez de recolorearlos — vestir() ya sabe hacerlo.
#
# Los SDR se enlazan con su nombre original: ver la nota del staging sobre el
# sufijo _cspp_dev, que Satpy EXIGE y no estorba.
#
# Uso:
#   ./run_polar2grid_edr.sh            # la pasada más reciente pendiente
#   ./run_polar2grid_edr.sh --force    # re-renderiza aunque ya tenga marcador
#
# Variables de entorno (para pruebas o rutas alternas):
#   P2G_SDR_IN      Entrada Level 1   (def. /data/output/jpss/level1/viirs)
#   P2G_EDR_IN      Entrada ATMOS     (def. /data/output/jpss/level2/atmos)
#   P2G_LSR_IN      Entrada LSR       (def. /data/output/jpss/level2/lsr)
#   P2G_ACSPO_IN    Entrada ACSPO/SST (def. /data/output/jpss/level2/acspo)
#   P2G_FIRE_IN     Entrada incendios (def. /data/output/jpss/level2/fires)
#   P2G_SOUNDER_IN  Entrada sondeos   (def. /data/output/jpss/level2/sounder)
#   P2G_OMPS_IN     Entrada OMPS      (def. /data/output/jpss/level2/omps)
#   P2G_MIRS_IN     Entrada MiRS      (def. /data/output/jpss/level2/mirs)
#   P2G_FLOOD_TIF   GeoTIFF de flood  (def. /data/output/jpss/geotiff/flood)
#   P2G_GEOTIFF     Raíz de GeoTIFF   (def. /data/output/jpss/geotiff)
#   P2G_VISTAS      Raíz de vistas    (def. /data/output/jpss/vistas)
#   P2G_STATE_DIR   Marcadores .done  (def. /data/output/jpss/state/polar2grid)
#   P2G_CONTAINER   Imagen .sif       (def. …/polar2grid_v3.3-mapdrawer.sif)
#   P2G_GRID_CONFIG Rejillas propias  (def. <repo>/config/grid.yaml)
#   P2G_SATPY_LSR   Ajuste al lector  (def. <repo>/config/satpy_viirs_edr.yaml)
#   P2G_GRID        Rejilla a usar    (def. wgs84_geo_750m)
#   P2G_GRID_375    Rejilla incendios (def. wgs84_geo_375m)
#   P2G_GRID_5KM    Rejilla sondeos   (def. wgs84_geo_5km)
#   P2G_SITIOS_SKEWT Sitios de Skew-T (def. <repo>/config/sitios_skewt.tsv)
#   P2G_WORK_BASE   Raíz de staging   (def. /data/tmp)
#   P2G_COLORTABLES Paletas del host  (def. /usr/local/share/lanot/colortables)
#   P2G_LOG_BASE    Raíz de logs      (def. /var/log/lanot/polares)
#
# ==============================================================================

set -euo pipefail

# La imagen tiene que ser la variante -mapdrawer: la simple trae Polar2Grid pero
# no geotiff2view ni mapdrawer, así que no podría decorar nada.
SIF_P2G="${P2G_CONTAINER:-/opt/containers/polar2grid_v3.3-mapdrawer.sif}"

HOST_SDR_IN="${P2G_SDR_IN:-/data/output/jpss/level1/viirs}"
HOST_EDR_IN="${P2G_EDR_IN:-/data/output/jpss/level2/atmos}"
HOST_LSR_IN="${P2G_LSR_IN:-/data/output/jpss/level2/lsr}"
HOST_ACSPO_IN="${P2G_ACSPO_IN:-/data/output/jpss/level2/acspo}"
HOST_FIRE_IN="${P2G_FIRE_IN:-/data/output/jpss/level2/fires}"
# Sondeos NUCAPS de CSPP HEAP (CrIS + ATMS). Es el único conjunto que no viene de
# VIIRS, así que ni comparte rejilla con los demás ni se cruza con ellos por
# órbita: se empareja por la ventana temporal de la pasada, como el resto de
# Level 2. Ver la nota del bloque de renderizado.
HOST_SOUNDER_IN="${P2G_SOUNDER_IN:-/data/output/jpss/level2/sounder}"
# OMPS: ozono total (V8TOZ, de CSPP OMPS EDR) y SO₂ (V8TOS, de CSPP OMPS TOS).
# Tampoco es VIIRS. El GeoTIFF del ozono no sale de Polar2Grid sino de
# omps_a_geotiff.py, que es de antes del lector omps_edr de la 3.3; el del SO₂
# sí sale de ese lector. Ver las notas del bloque de renderizado.
HOST_OMPS_IN="${P2G_OMPS_IN:-/data/output/jpss/level2/omps}"
# Microondas de ATMS, CSPP MiRS. Como los sondeos, no es VIIRS: se empareja por la
# ventana de la pasada y va a la rejilla de 5 km (el pixel de ATMS mide de 16 km en
# nadir a más de 50 en la orilla).
HOST_MIRS_IN="${P2G_MIRS_IN:-/data/output/jpss/level2/mirs}"
# Flood es el caso raro: su GeoTIFF NO lo hace Polar2Grid sino el convertidor
# del propio bundle de CSPP, en run_flood_edr.sh, porque el lector
# viirs_edr_flood es para el formato HDF de la v1.x. Aquí solo se viste.
HOST_FLOOD_TIF_IN="${P2G_FLOOD_TIF:-/data/output/jpss/geotiff/flood}"

# Los datos (GeoTIFF) y las vistas (JPG) van en árboles distintos
GEOTIFF="${P2G_GEOTIFF:-/data/output/jpss/geotiff}"
HOST_TIF_OUT="$GEOTIFF/atmos"
HOST_LSR_TIF_OUT="$GEOTIFF/lsr"
HOST_ACSPO_TIF_OUT="$GEOTIFF/acspo"
HOST_FIRE_TIF_OUT="$GEOTIFF/fire"
HOST_SOUNDER_TIF_OUT="$GEOTIFF/sounder"
HOST_OMPS_TIF_OUT="$GEOTIFF/omps"
HOST_MIRS_TIF_OUT="$GEOTIFF/mirs"

VISTAS="${P2G_VISTAS:-/data/output/jpss/vistas}"
HOST_IMG_OUT="$VISTAS/atmos"
HOST_LSR_IMG_OUT="$VISTAS/lsr"
HOST_ACSPO_IMG_OUT="$VISTAS/acspo"
HOST_FIRE_IMG_OUT="$VISTAS/fire"
HOST_SOUNDER_IMG_OUT="$VISTAS/sounder"
HOST_OMPS_IMG_OUT="$VISTAS/omps"
HOST_MIRS_IMG_OUT="$VISTAS/mirs"
# Los Skew-T son vista de los sondeos, pero no mapa: van en su propia carpeta y
# en SVG, que es lo que produce skewt.
HOST_SKEWT_OUT="$VISTAS/sounder/skewt"
HOST_FLOOD_IMG_OUT="$VISTAS/flood"

# El contenedor trae la rejilla de fábrica, no las nuestras: hay que pasarle
# config/grid.yaml con --grid-configs o remuestrearía a una rejilla dinámica
# distinta en cada pasada.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GRID_CONFIG="${P2G_GRID_CONFIG:-$SCRIPT_DIR/../config/grid.yaml}"
GRID="${P2G_GRID:-wgs84_geo_750m}"
# Los AFIMG de Active Fire son de banda I: van a 375 m, no a los 750 del resto.
GRID_375="${P2G_GRID_375:-wgs84_geo_375m}"
# Los sondeos van al otro extremo: la unidad del dato es el FOR de CrIS, de unos
# 50 km. Sin -g, Polar2Grid eligió 633 m y sacó 44 Mpx —1.7 MB de JPEG— para
# 2 280 puntos de dato, con el logo tan pequeño que no se veía (tahan,
# 2026-08-17). A 5 km son 772 × 797 y 104 KB.
GRID_5KM="${P2G_GRID_5KM:-wgs84_geo_5km}"

# Minutos de tolerancia al emparejar productos con la ventana de la pasada
MARGEN_MIN="${P2G_MARGEN_MIN:-10}"

STATE_DIR="${P2G_STATE_DIR:-/data/output/jpss/state/polar2grid}"
WORK_BASE="${P2G_WORK_BASE:-/data/tmp}"
LOG_DIR="${P2G_LOG_BASE:-/var/log/lanot/polares}/polar2grid"

JOB_ID="${SLURM_JOB_ID:-$$}"

# Paleta por producto para geotiff2view: se toma la primera clave que aparezca
# en el nombre del GeoTIFF. Los CPT se resuelven dentro del contenedor, en
# /usr/local/share/lanot/colortables, así que va el basename a secas.
#
# OJO: estos CPT se hicieron para las variables de CLAVR-x y los JRR-* traen
# otros nombres y rangos, así que el emparejamiento es tentativo. Un producto
# sin paleta no genera vista y no es error — se anota en el log y se sigue.
#
# CloudLayer NO lleva paleta a propósito: es una máscara de bits (una capa de vuelo por bit,
# valid_range 0..62), así que sus valores son combinaciones y no una escala.
PALETAS=(
    "sst:sst.cpt"
    # atmosrainbow.cpt y no cld_temp_acha.cpt: es la paleta que GOES ya usa para
    # la misma magnitud, así que las dos vistas se leen con un solo código de
    # color. Y discrimina ocho veces mejor en 180-260 K, que es donde están las
    # tormentas. cld_temp_acha.cpt se conserva porque la usa la cadena vieja.
    "CldTopTemp:atmosrainbow.cpt"
    "CldTopHght:cld_height_acha.cpt"
    "CldBaseHght:cld_height_acha.cpt"
    "CldTopPres:cld_top_press.cpt"
    "CldEmiss:cld_emiss.cpt"
    "CloudPhase:phase.cpt"
    # cloud_type_jrr.cpt y no cloud_type.cpt: el producto JRR declara
    # valid_range 0-8 y el de CLAVR-x llega a 12, así que la paleta de trece
    # clases anunciaría cuatro categorías que aquí no pueden ocurrir. La de
    # CLAVR-x se conserva intacta porque la usa la cadena vieja.
    "CloudType:cloud_type_jrr.cpt"
    "AOD550:aod550.cpt"
    "Total_Cloud_Fraction:cloud_fraction.cpt"
    "NDVI:ndvi.cpt"
    "EVI:evi.cpt"
    "confidence_cat:viirs_confidence_cat.cpt"
    # Sondeos: un CPT por nivel de presión, y no percentiles. La temperatura a
    # nivel fijo es un campo con rango climatológico estable, así que la paleta
    # fija es lo que hace comparables dos pasadas — el argumento de los
    # percentiles era del DNB, que es radiancia con cola larga. Lo que no se
    # puede es compartir uno solo entre niveles: 497 mb salió entre 257 y 270 K
    # y 850 anda 30 K más arriba (tahan, 2026-08-17).
    #
    # Skin_Temperature va ANTES que los Temperature_*mb solo por claridad; no se
    # pisan, porque ninguno de los dos nombres contiene al otro.
    "Skin_Temperature:nucaps_skin_temp.cpt"
    "Temperature_853mb:nucaps_temp_850.cpt"
    "Temperature_707mb:nucaps_temp_700.cpt"
    "Temperature_497mb:nucaps_temp_500.cpt"
    # Ozono total. Rango fijo por la misma razón que los sondeos: ver el
    # encabezado del CPT.
    "ColumnAmountO3:omps_toz.cpt"
    # SO₂ de OMPS, capa de 5-10 km. Rango fijo de 0 a 20 DU, para que dos días
    # se comparen. "amount" va en minúscula en el nombre de la variable de
    # CSPP, así que este token y el del ozono no se pisan.
    "s_ColumnamountSO2_TRM:so2.cpt"
    # Microondas de MiRS, rango fijo por lo mismo. _tpw_ con guiones bajos para
    # que el token no case dentro de otra palabra.
    "rain_rate:mirs_rain_rate.cpt"
    "_tpw_:mirs_tpw.cpt"
    "btemp_165h:mirs_btemp_165.cpt"
)

# Las paletas viven dentro de la imagen: install.sh las copia al compilar. Si
# el host tiene el directorio, se monta encima, para que agregar un CPT no
# obligue a recompilar el contenedor. Es el mismo criterio que con los LUTs de
# CSPP: binarios en la imagen, lo que cambia en el host.
COLORTABLES="${P2G_COLORTABLES:-/usr/local/share/lanot/colortables}"
BIND_CPT=()
[ -d "$COLORTABLES" ] && BIND_CPT=(--bind "$COLORTABLES:/usr/local/share/lanot/colortables:ro")

# Argumentos de decoración validados en producción (LANOT_tools,
# crea_vistas_viirs.sh:96-118)
DECORACION=(
    --layer "COUNTRIES:yellow:0.0005"
    --layer "MEXSTATES:yellow:0.0005"
    --logo-pos 0
    --logo-size 0.2
    --font-size 0.025
    --timestamp-pos 1
    --font-color white
    # Caja oscura semitransparente detrás de la fecha. Sin ella el título va en
    # blanco sobre el dato, y donde el swath llega a la esquina superior derecha
    # —que es donde cae, y la ÚNICA esquina libre: con el logo en 0 y la barra de
    # color abajo, las posiciones 0, 2 y 3 están ocupadas— sobre amarillo
    # brillante no se lee. Verificado el 2026-08-17 con la vista de sondeos de
    # 500 hPa; el problema no es de sondeos, es de cualquier producto cuyo dato
    # llegue a esa esquina.
    --font-bg black
    -s 0.5
    -j
    --lat-south 11
)

# ==============================================================================
# FUNCIONES
# ==============================================================================

uso() {
    cat <<EOF
Uso:
  $0             Renderiza la pasada más reciente de $HOST_SDR_IN
  $0 --force     Re-renderiza aunque ya exista el marcador

Opciones:
  -f, --force   Ignora el marcador de renderizado
  -p, --pasada  Pasada concreta en vez de la más reciente: la clave completa
                (j01_d20260813_t191402) o cualquier trozo que la identifique
  -h, --help    Muestra esta ayuda

Pasadas disponibles en $HOST_SDR_IN:
$(listar_pasadas "$HOST_SDR_IN" GMTCO 2>/dev/null | cut -d' ' -f1 | sed 's/^/  /' || true)
EOF
}

# Qué es una pasada y cómo se elige: por tiempo, no por órbita (ver pasadas.sh).
# Fija CLAVE, SAT, FECHA y la ventana VENTANA_INI – VENTANA_FIN.
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/pasadas.sh"

# Paletas cuyo color N sí es un fondo válido para "sin dato". Es lista explícita
# y no una heurística sobre el archivo: que un N "parezca" fondo no dice si el
# autor lo pensó para eso, y equivocarse tiñe la escena entera. Al agregar una
# CPT cuyo N sea el color de fondo que se quiere, agrégala también aquí.
CPT_CON_NODATA_PROPIO=(
    cld_top_press.cpt
    atmosrainbow.cpt
    # Su B (azul marino) es "fondo sin pluma y ruido negativo", el mismo color
    # que 0 DU; su N es negro. Con -b, fuera del barrido salía azul marino y no
    # se veía dónde termina la pasada (2026-12-14, primera vista de SO₂).
    so2.cpt
)

honra_su_nodata() {
    local cpt="$1" c
    for c in "${CPT_CON_NODATA_PROPIO[@]}"; do
        [ "$c" = "$cpt" ] && return 0
    done
    return 1
}

# Imprime el CPT que le toca a un GeoTIFF, o devuelve 1 si no hay ninguno.
paleta_de() {
    local nombre="$1" par
    for par in "${PALETAS[@]}"; do
        case "$nombre" in
            *"${par%%:*}"*) echo "${par#*:}"; return 0 ;;
        esac
    done
    return 1
}

formato_duracion() {
    local s="$1"
    if [ "$s" -ge 3600 ]; then
        printf '%dh %dm %ds' $((s / 3600)) $(((s % 3600) / 60)) $((s % 60))
    elif [ "$s" -ge 60 ]; then
        printf '%dm %ds' $((s / 60)) $((s % 60))
    else
        printf '%ds' "$s"
    fi
}

# La ventana de la pasada la fija resolver_pasada (pasadas.sh) con TODOS sus
# GMTCO; aquí solo se ensancha.
ventana_con_margen() {
    # Margen a ambos lados. Hace falta porque no todos los productos fechan
    # igual: el .nc de ACSPO de esta misma pasada sale como 20260811194400,
    # 3.5 minutos ANTES del primer gránulo (t1947330), y sin margen quedaba
    # fuera. Es seguro: dos pasadas consecutivas sobre la estación están
    # separadas ~100 minutos, así que ningún margen razonable las confunde.
    VENTANA_INI=$(desplazar_sello "$VENTANA_INI" "-$MARGEN_MIN")
    VENTANA_FIN=$(desplazar_sello "$VENTANA_FIN" "+$MARGEN_MIN")
}

# Suma o resta minutos a un sello AAAAMMDDHHMMSS.
# Se pasa por epoch a propósito: con "$s $minutos minutes", date lee un "-10"
# pegado a la hora como huso horario y devuelve otro día.
desplazar_sello() {
    local s="$1" minutos="$2" base
    base=$(date -u -d "${s:0:4}-${s:4:2}-${s:6:2} ${s:8:2}:${s:10:2}:${s:12:2} UTC" +%s)
    date -u -d "@$((base + minutos * 60))" +%Y%m%d%H%M%S
}

# Devuelve el sello temporal de un producto como AAAAMMDDHHMMSS, o código 1 si
# no lo reconoce. En Level 2 conviven cuatro convenciones:
#   JRR-CloudMask_v3r2_j01_s202608111947330_e...    -> fecha + hora + décimas
#   NOAA20_VIIRS_750M_2026223_1947_33_NWP_GFS-INTP  -> año + día juliano + HHMM_SS
#   20260811194733-CSPP-L2P_GHRSST-SSTsubskin-…     -> ACSPO, al principio y sin separadores
#   AFIMG_j01_d20260813_t1911067_e1912312_b45264_…  -> Active Fire, la de los SDR
sello_de_archivo() {
    local nombre="$1" s anio doy fecha

    # El campo de creación (_c<sello>) se quita ANTES de buscar nada, porque no
    # es tiempo de observación y compite con el que sí lo es.
    #
    # Esto costó una pasada entera el 2026-08-29. Un AFIMG se llama
    # AFIMG_npp_d20260829_t1852513_..._c20260829192258365504_cspp_dev.nc: la
    # fecha aparece DOS veces, y la regla de "fecha + 7 dígitos" no casa en el
    # campo de observación —entre la fecha y la hora va "_t", no un dígito— pero
    # sí en el de creación. Los ocho gránulos de esa pasada salieron con el
    # mismo sello, el de cuando se escribió el archivo, siete minutos fuera de
    # la ventana: 'FIRE: 0 productos en la ventana', etapa en ok, cero
    # incendios publicados y marcador escrito.
    #
    # Y no se había visto antes por pura casualidad de calendario: hasta ese día
    # solo se habían procesado crudos de fechas anteriores, donde la fecha de
    # creación NO coincide con FECHA_NUM y la regla no casaba. En operación real
    # —la antena entrega y se procesa enseguida— las dos fechas son la misma
    # SIEMPRE, así que esto habría fallado en cada pasada.
    nombre=$(echo "$nombre" | sed -E 's/_c[0-9]{6,}//')

    # Convención de ACSPO: 14 dígitos al inicio del nombre. Va primero porque es
    # la más específica; las otras dos exigen 7 dígitos tras la fecha y aquí solo
    # hay 6 antes del guion, así que no se pisan.
    s=$(echo "$nombre" | grep -oE "^(${FECHA_NUM}|${FECHA_SIG})[0-9]{6}" | head -1 || true)
    if [ -n "$s" ]; then
        echo "$s"
        return 0
    fi

    # Convención con fecha calendario
    s=$(echo "$nombre" | grep -oE "(${FECHA_NUM}|${FECHA_SIG})[0-9]{7}" | head -1 || true)
    if [ -n "$s" ]; then
        echo "${s:0:14}"   # se descartan las décimas de segundo
        return 0
    fi

    # Convención de los SDR, que es la que usan también los AFIMG de Active
    # Fire: fecha tras _d y hora tras _t, con décimas al final. No casa con la
    # de arriba porque entre la fecha y la hora hay "_t" y no dígitos.
    s=$(echo "$nombre" | grep -oE "_d(${FECHA_NUM}|${FECHA_SIG})_t[0-9]{7}_" | head -1 || true)
    if [ -n "$s" ]; then
        s="${s#_d}"; s="${s%_}"                 # 20260813_t1911067
        s="${s%%_*}${s#*_t}"                    # 202608131911067
        echo "${s:0:14}"                        # se descartan las décimas
        return 0
    fi

    # Convención con día juliano
    s=$(echo "$nombre" | grep -oE "_[0-9]{7}_[0-9]{4}_[0-9]{2}_" | head -1 || true)
    if [ -n "$s" ]; then
        s="${s#_}"; s="${s%_}"
        anio="${s:0:4}"; doy="${s:4:3}"
        fecha=$(date -u -d "${anio}-01-01 +$((10#$doy - 1)) days" +%Y%m%d)
        echo "${fecha}${s:8:4}${s:13:2}"
        return 0
    fi

    return 1
}

# Rechaza un archivo si nombra explícitamente a OTRO satélite. Si no reconoce
# ninguno, no estorba: la ventana temporal ya filtra.
#
# El mismo satélite aparece con varios nombres según el producto: j01 en los
# SDR, NOAA20 en los VIIRS_750M de ATMOS, n20 en los de Flood y N20 en ACSPO.
# El código de satélite tal como lo escribe Polar2Grid en sus salidas: noaa20 y
# no j01. run_flood_edr.sh nombra su .tif con esta misma forma —comparten árbol y
# filtro—, así que las dos definiciones tienen que moverse juntas.
sat_polar2grid() {
    case "$1" in
        npp) echo npp    ;;
        j01) echo noaa20 ;;
        j02) echo noaa21 ;;
        *)   echo "$1"   ;;
    esac
}

de_otro_satelite() {
    case "$SAT" in
        j01) echo "$1" | grep -qiE "j02|noaa21|n21|npp" ;;
        j02) echo "$1" | grep -qiE "j01|noaa20|n20|npp" ;;
        npp) echo "$1" | grep -qiE "j01|noaa20|n20|j02|noaa21|n21" ;;
        *)   return 1 ;;
    esac
}

# Enlaza en $1 los productos $3 de $2 cuyo sello temporal cae dentro de la
# ventana de la pasada. No se puede emparejar gránulo por gránulo: los SDR
# llegan agregados (un archivo por banda para toda la pasada, con un solo
# GMTCO), mientras que los productos de Level 2 son por gránulo.
enlazar() {
    ln -f "$1" "$2" 2>/dev/null || ln -sf "$1" "$2"
}

enlazar_en_ventana() {
    local destino="$1" origen="$2" patron="$3" enlazados=0 f nombre sello clave
    local -A elegido=()

    preparar_filtro_fechas
    shopt -s nullglob
    for f in "$origen"/${patron}*.nc; do
        nombre="${f##*/}"
        en_fechas_de_ventana "$nombre" || continue
        de_otro_satelite "$nombre" && continue
        sello=$(sello_de_archivo "$nombre") || continue
        [ "$sello" -ge "$VENTANA_INI" ] && [ "$sello" -le "$VENTANA_FIN" ] || continue

        # Deduplicación: los JRR-* llevan campo de creación (_c<sello>), así que
        # reprocesar una pasada deja DOS archivos del mismo producto y gránulo.
        # Hay que quedarse con el más reciente, porque LSR deduce cuántos
        # gránulos hay contando los JRR-AOD (cspp_viirs_surface_reflectance.py:313)
        # y luego exige esa misma cantidad de los demás productos. Los duplicados
        # inflan la cuenta y hacen fallar la corrida con un mensaje que culpa a
        # los NWP_GFS-INTP, que no se duplican porque su nombre no lleva _c.
        # El campo de creación va seguido de "." en los JRR-* pero de "_cspp_dev"
        # en los AFIMG, así que se recorta por los dígitos y no por lo que sigue.
        clave=$(echo "$nombre" | sed -E 's/_c[0-9]{6,}/_c/')
        if [ -z "${elegido[$clave]:-}" ] || [ "$f" -nt "${elegido[$clave]}" ]; then
            elegido[$clave]="$f"
        fi
    done
    shopt -u nullglob

    for f in "${elegido[@]}"; do
        enlazar "$f" "$destino"/
        enlazados=$((enlazados + 1))
    done

    echo "$enlazados"
}

# ==============================================================================
# ARGUMENTOS
# ==============================================================================

FORCE=0
PASADA=""

while [ $# -gt 0 ]; do
    case "$1" in
        -f|--force) FORCE=1 ;;
        -h|--help)  uso; exit 0 ;;
        -p|--pasada)
            if [ $# -lt 2 ]; then
                echo "ERROR: --pasada necesita un valor" >&2
                exit 1
            fi
            PASADA="$2"
            shift
            ;;
        *)
            echo "ERROR: Argumento no reconocido: $1" >&2
            uso >&2
            exit 1
            ;;
    esac
    shift
done

TIMESTAMP=$(date +%Y%m%d_%H%M%S)
START_EPOCH=$(date '+%s')
HOST_WORK="${WORK_BASE}/p2g_work_${JOB_ID}"

# ==============================================================================
# SELECCIÓN DE LA PASADA
# ==============================================================================

if [ ! -d "$HOST_SDR_IN" ]; then
    echo "ERROR: Directorio de SDR no encontrado: $HOST_SDR_IN" >&2
    exit 1
fi

resolver_pasada "$HOST_SDR_IN" GMTCO "$PASADA" || exit 1

if [ -z "$CLAVE" ]; then
    echo "No hay SDR que renderizar en $HOST_SDR_IN (no se ven archivos GMTCO*)."
    exit 0
fi
SAT_VISTA=$(sat_polar2grid "$SAT")

echo "=== POLAR2GRID v3.3 | pasada $CLAVE ==="

# ==============================================================================
# ¿YA FUE RENDERIZADA?
# ==============================================================================

MARKER="${STATE_DIR}/${CLAVE}.done"

if [ -f "$MARKER" ] && [ "$FORCE" -eq 0 ]; then
    echo ""
    echo "ℹ  La pasada $CLAVE ya fue renderizada:"
    while IFS= read -r linea; do
        echo "   $linea"
    done < "$MARKER"
    echo ""
    echo "   No hay nada que hacer. Usa --force para re-renderizarla."
    exit 0
fi

if [ -f "$MARKER" ]; then
    echo "--force: se re-renderiza a pesar del marcador existente"
fi

if [ ! -f "$SIF_P2G" ]; then
    echo "ERROR: Contenedor no encontrado: $SIF_P2G" >&2
    exit 1
fi

if [ ! -f "$GRID_CONFIG" ]; then
    echo "ERROR: No se encontró la definición de rejillas: $GRID_CONFIG" >&2
    echo "       Es config/grid.yaml del repositorio; sin ella Polar2Grid usaría" >&2
    echo "       una rejilla dinámica distinta en cada pasada." >&2
    exit 1
fi
GRID_CONFIG=$(realpath "$GRID_CONFIG")
# La reflectancia de superficie como fracción: sin este ajuste, Satpy la
# multiplica por 100 (config/satpy_viirs_edr.yaml explica por qué). Va aparte de
# grid.yaml porque Satpy lo busca en un árbol readers/, que se arma al montar.
SATPY_LSR="${P2G_SATPY_LSR:-$SCRIPT_DIR/../config/satpy_viirs_edr.yaml}"
if [ ! -f "$SATPY_LSR" ]; then
    echo "ERROR: No se encontró el ajuste al lector viirs_edr: $SATPY_LSR" >&2
    echo "       Sin él, los surf_refl_* saldrían en porcentaje y no como fracción." >&2
    exit 1
fi
SATPY_LSR=$(realpath "$SATPY_LSR")
# Dónde se dibuja un Skew-T: las estaciones de radiosondeo del SMN, para poder
# comparar contra el globo. Se lee en el host; al contenedor solo van lat y lon.
SITIOS_SKEWT="${P2G_SITIOS_SKEWT:-$SCRIPT_DIR/../config/sitios_skewt.tsv}"

# ==============================================================================
# STAGING DE LA PASADA
# ==============================================================================

STAGING_SDR="${HOST_WORK}/sdr_links"
STAGING_EDR="${HOST_WORK}/edr_links"
STAGING_LSR="${HOST_WORK}/lsr_links"
STAGING_ACSPO="${HOST_WORK}/acspo_links"
STAGING_FIRE="${HOST_WORK}/fire_links"
STAGING_SOUNDER="${HOST_WORK}/sounder_links"
STAGING_OMPS="${HOST_WORK}/omps_links"
STAGING_MIRS="${HOST_WORK}/mirs_links"

mkdir -p "$STAGING_SDR" "$STAGING_EDR" "$STAGING_LSR" "$STAGING_ACSPO" "$STAGING_FIRE" \
         "$STAGING_SOUNDER" "$STAGING_OMPS" "$STAGING_MIRS" \
         "$HOST_TIF_OUT" "$HOST_LSR_TIF_OUT" "$HOST_ACSPO_TIF_OUT" "$HOST_FIRE_TIF_OUT" \
         "$HOST_SOUNDER_TIF_OUT" "$HOST_OMPS_TIF_OUT" "$HOST_MIRS_TIF_OUT" \
         "$HOST_IMG_OUT" "$HOST_LSR_IMG_OUT" "$HOST_ACSPO_IMG_OUT" "$HOST_FIRE_IMG_OUT" \
         "$HOST_SOUNDER_IMG_OUT" "$HOST_SKEWT_OUT" "$HOST_OMPS_IMG_OUT" "$HOST_MIRS_IMG_OUT" \
         "$HOST_FLOOD_TIF_IN" "$HOST_FLOOD_IMG_OUT" \
         "$LOG_DIR" "$STATE_DIR"
trap 'rm -rf "$HOST_WORK"' EXIT

# Los montajes son los mismos para toda invocación del contenedor, sean las
# llamadas a Polar2Grid o las de LANOT_tools archivo por archivo. Se arman una
# vez, aquí, porque dependen de los directorios de staging que acaban de
# definirse.
# El directorio de sondeos puede no existir: HEAP es el eslabón más nuevo y hoy
# no produce NUCAPS-EDR en ningún servidor. Un --bind a una ruta inexistente
# tumba el `apptainer exec` entero, o sea que se llevaría por delante el
# renderizado de todo lo demás; se monta solo si está, como las paletas.
BIND_SOUNDER=()
[ -d "$HOST_SOUNDER_IN" ] && BIND_SOUNDER=(--bind "$HOST_SOUNDER_IN:$HOST_SOUNDER_IN")
# Lo mismo con el ozono: un servidor sin OMPS procesado no tiene level2/omps.
BIND_OMPS=()
[ -d "$HOST_OMPS_IN" ] && BIND_OMPS=(--bind "$HOST_OMPS_IN:$HOST_OMPS_IN")
# Y con MiRS, el eslabón más nuevo.
BIND_MIRS=()
[ -d "$HOST_MIRS_IN" ] && BIND_MIRS=(--bind "$HOST_MIRS_IN:$HOST_MIRS_IN")

BINDS_P2G=(
    "${BIND_CPT[@]}"
    "${BIND_SOUNDER[@]}"
    "${BIND_OMPS[@]}"
    "${BIND_MIRS[@]}"
    --bind "$STAGING_SDR:/input_sdr"
    --bind "$STAGING_EDR:/input_edr"
    --bind "$STAGING_LSR:/input_lsr"
    --bind "$STAGING_ACSPO:/input_acspo"
    --bind "$STAGING_FIRE:/input_fire"
    --bind "$STAGING_SOUNDER:/input_sounder"
    --bind "$STAGING_OMPS:/input_omps"
    --bind "$STAGING_MIRS:/input_mirs"
    --bind "$HOST_SDR_IN:$HOST_SDR_IN"
    --bind "$HOST_EDR_IN:$HOST_EDR_IN"
    --bind "$HOST_LSR_IN:$HOST_LSR_IN"
    --bind "$HOST_ACSPO_IN:$HOST_ACSPO_IN"
    --bind "$HOST_FIRE_IN:$HOST_FIRE_IN"
    --bind "$GRID_CONFIG:/config/grid.yaml:ro"
    --bind "$SATPY_LSR:/config/satpy/readers/viirs_edr.yaml:ro"
    # omps_a_geotiff.py viaja con el repositorio, no en la imagen: así se puede
    # corregir sin recompilar, y se tira cuando el ozono pase al lector omps_edr.
    --bind "$SCRIPT_DIR:/lanot_scripts:ro"
    --bind "$HOST_TIF_OUT:/output_tif"
    --bind "$HOST_LSR_TIF_OUT:/output_lsr_tif"
    --bind "$HOST_ACSPO_TIF_OUT:/output_acspo_tif"
    --bind "$HOST_FIRE_TIF_OUT:/output_fire_tif"
    --bind "$HOST_SOUNDER_TIF_OUT:/output_sounder_tif"
    --bind "$HOST_OMPS_TIF_OUT:/output_omps_tif"
    --bind "$HOST_MIRS_TIF_OUT:/output_mirs_tif"
    --bind "$HOST_FLOOD_TIF_IN:/output_flood_tif"
    --bind "$HOST_IMG_OUT:/output_img"
    --bind "$HOST_LSR_IMG_OUT:/output_lsr_img"
    --bind "$HOST_ACSPO_IMG_OUT:/output_acspo_img"
    --bind "$HOST_FIRE_IMG_OUT:/output_fire_img"
    --bind "$HOST_SOUNDER_IMG_OUT:/output_sounder_img"
    --bind "$HOST_OMPS_IMG_OUT:/output_omps_img"
    --bind "$HOST_MIRS_IMG_OUT:/output_mirs_img"
    --bind "$HOST_SKEWT_OUT:/output_skewt"
    --bind "$HOST_FLOOD_IMG_OUT:/output_flood_img"
    --bind "$HOST_WORK:/work"
)

# SDR de la pasada, CON su nombre original. El patrón de Satpy para viirs_sdr
# termina en _{source:8s}.h5, un campo obligatorio de 8 caracteres que es
# justamente 'cspp_dev': quitarlo no ayuda al match, lo impide. Verificado en
# tahan el 2026-08-13, cuando el lector rechazó los 28 archivos con
# "No filenames found for reader: viirs_sdr".
while IFS= read -r f; do
    ln -sf "$f" "$STAGING_SDR/"
done < <(archivos_de_pasada "$HOST_SDR_IN" '*')

SDR_COUNT=$(find "$STAGING_SDR" -name '*.h5' | wc -l)

if [ "$SDR_COUNT" -eq 0 ]; then
    echo "ERROR: No se enlazó ningún SDR de la pasada $CLAVE" >&2
    exit 1
fi

ventana_con_margen

EDR_COUNT=0
LSR_COUNT=0
ACSPO_COUNT=0
FIRE_COUNT=0
FIRE_M_COUNT=0
SOUNDER_COUNT=0
OMPS_COUNT=0
OMPS_TOS_COUNT=0
MIRS_COUNT=0
[ -d "$HOST_EDR_IN" ] && EDR_COUNT=$(enlazar_en_ventana "$STAGING_EDR" "$HOST_EDR_IN" "JRR-")
[ -d "$HOST_LSR_IN" ] && LSR_COUNT=$(enlazar_en_ventana "$STAGING_LSR" "$HOST_LSR_IN" "SurfRefl_")
# Los .nc de ACSPO empiezan con el sello temporal, no con un prefijo de producto
[ -d "$HOST_ACSPO_IN" ] && ACSPO_COUNT=$(enlazar_en_ventana "$STAGING_ACSPO" "$HOST_ACSPO_IN" "")
# Los AFIMG se emparejan por ventana y NO por órbita: la órbita cambia a media
# pasada (b45264 en el primer gránulo del 2026-08-13 y b45265 en los siguientes),
# así que un glob por órbita dejaría fuera parte de los gránulos.
[ -d "$HOST_FIRE_IN" ] && FIRE_COUNT=$(enlazar_en_ventana "$STAGING_FIRE" "$HOST_FIRE_IN" "AFIMG_")
# Y los AFMOD, la versión de banda M (750 m), que existe desde el 2026-10-23.
[ -d "$HOST_FIRE_IN" ] && FIRE_M_COUNT=$(enlazar_en_ventana "$STAGING_FIRE" "$HOST_FIRE_IN" "AFMOD_")
# Solo los NUCAPS-EDR, que son los perfiles. En level2/sounder conviven además
# los NUCAPS-ALL-HR (intermedios de NUCAPS) y los NUCAPS-OLR (onda larga
# saliente), que no tienen lector en Polar2Grid y que además harían fallar la
# llamada entera si entraran en el mismo -f.
#
# La ventana de la pasada la fija VIIRS, pero los sondeos son de CrIS+ATMS: se
# emparejan por tiempo y NUNCA por órbita, que no es común entre instrumentos
# (el mismo sobrevuelo es b45264 en VIIRS y b45265 en CrIS). Por eso van por
# enlazar_en_ventana como el resto de Level 2, y no por glob de órbita.
[ -d "$HOST_SOUNDER_IN" ] && SOUNDER_COUNT=$(enlazar_en_ventana "$STAGING_SOUNDER" "$HOST_SOUNDER_IN" "NUCAPS-EDR")
# Solo V8TOZ: los V8PRO son el perfil en 21 capas, que no es un mapa. Igual que
# los sondeos, por ventana y no por órbita: el mismo sobrevuelo es b45236 en
# VIIRS y b45237 en OMPS.
[ -d "$HOST_OMPS_IN" ] && OMPS_COUNT=$(enlazar_en_ventana "$STAGING_OMPS" "$HOST_OMPS_IN" "V8TOZ-EDR")
# Y los V8TOS (SO₂), al mismo staging: los dos lectores se separan por el glob
# de -f, no por directorio. Llegan del nivel 3 de procesar_pasada.sh (OMPS TOS
# come los V8TOZ), antes de este renderizado, que es el nivel 4.
[ -d "$HOST_OMPS_IN" ] && OMPS_TOS_COUNT=$(enlazar_en_ventana "$STAGING_OMPS" "$HOST_OMPS_IN" "V8TOS-EDR")
# Solo el IMG, que es el que lee el lector mirs; el SND son perfiles. Uno por
# pasada: MiRS agrega los gránulos, y si se reprocesó, enlazar_en_ventana se
# queda con el más reciente (el nombre lleva _c<creación>, como los JRR-*).
[ -d "$HOST_MIRS_IN" ] && MIRS_COUNT=$(enlazar_en_ventana "$STAGING_MIRS" "$HOST_MIRS_IN" "NPR-MIRS-IMG")

LOG_FILE="$LOG_DIR/p2g_${TIMESTAMP}_${CLAVE}.log"

echo "  SDR:      $SDR_COUNT archivos"                  | tee -a "$LOG_FILE"
echo "  ATMOS:    $EDR_COUNT productos en la ventana"    | tee -a "$LOG_FILE"
echo "  LSR:      $LSR_COUNT productos en la ventana"    | tee -a "$LOG_FILE"
echo "  ACSPO:    $ACSPO_COUNT productos en la ventana"  | tee -a "$LOG_FILE"
echo "  FIRE:     $FIRE_COUNT AFIMG y $FIRE_M_COUNT AFMOD en la ventana" | tee -a "$LOG_FILE"
echo "  SONDEOS:  $SOUNDER_COUNT productos en la ventana" | tee -a "$LOG_FILE"
echo "  OZONO:    $OMPS_COUNT productos en la ventana"    | tee -a "$LOG_FILE"
echo "  SO2:      $OMPS_TOS_COUNT productos en la ventana" | tee -a "$LOG_FILE"
echo "  MIRS:     $MIRS_COUNT productos en la ventana"    | tee -a "$LOG_FILE"

REF_FILE=$(mktemp -t p2g_ref_XXXXXX)
trap 'rm -rf "$HOST_WORK" "$REF_FILE"' EXIT

# ==============================================================================
# RENDERIZADO
# ==============================================================================
# Cada bloque es independiente: se registra su código pero no aborta a los demás.

en_contenedor() {
    local etiqueta="$1"; shift
    local codigo=0

    echo "--- $etiqueta --- $(date +%H:%M:%S)" >> "$LOG_FILE"
    apptainer exec "${BINDS_P2G[@]}" \
        "$SIF_P2G" /bin/bash -c "$*" >> "$LOG_FILE" 2>&1 || codigo=$?

    if [ $codigo -ne 0 ]; then
        echo "  ⚠ $etiqueta falló (código $codigo)" | tee -a "$LOG_FILE"
    fi

    return 0
}

# Corre UNA herramienta de LANOT_tools sobre UN archivo y devuelve su código de
# salida tal cual. Es lo que permite leer el código por archivo: antes las
# órdenes de toda una sección se concatenaban en una sola cadena para un único
# `bash -c`, y el código del conjunto era el de la ÚLTIMA orden — el de las demás
# se perdía. Con geotiff2view distinguiendo "sin datos válidos" (3) de "falló"
# (1), ese código es justo lo que hay que leer.
#
# De paso desaparece la cadena de órdenes con comillas anidadas: los argumentos
# viajan como arreglo, sin que nada tenga que sobrevivir a dos niveles de
# entrecomillado. Esa cadena ya costó una corrida en run_flood_edr.sh.
#
# Cuesta un arranque de contenedor por archivo en vez de uno por sección —unos
# 20-25 por pasada, del orden de 15 s— y solo aplica a las vistas: las llamadas a
# Polar2Grid, que son las caras, siguen siendo una por sección.
en_contenedor_uno() {
    local codigo=0
    apptainer exec "${BINDS_P2G[@]}" "$SIF_P2G" "$@" >> "$LOG_FILE" 2>&1 || codigo=$?
    return $codigo
}

# --- Etapa 1: remuestreo a la rejilla, una sola vez por conjunto ---

# Las tres llamadas van con P2G_DATOS: aquí todo es dato de una banda. P2G_COMUN
# queda separado porque es lo que necesitaría un RGB, que no se puede guardar en
# float32 — hoy no se pide ninguno, ver la nota del encabezado.
P2G_COMUN="--grid-configs /config/grid.yaml -g $GRID --method nearest"
P2G_DATOS="$P2G_COMUN --dtype float32 --no-enhance"
# Incendios llevan su propia cadena porque van a otra rejilla: los AFIMG son
# de banda I. --no-enhance no es opcional aquí — confidence_cat es CATEGÓRICO
# (los valores literales 7, 8 y 9) y viirs_confidence_cat.cpt es una paleta
# discreta que los usa como índice; si Polar2Grid los realza a 0-255, la
# correspondencia se rompe y la leyenda miente.
P2G_FIRE_DATOS="--grid-configs /config/grid.yaml -g $GRID_375 --method nearest --dtype float32 --no-enhance"
# Los AFMOD son de banda M: a la rejilla de 750 m, como el resto.
P2G_FIRE_M_DATOS="--grid-configs /config/grid.yaml -g $GRID --method nearest --dtype float32 --no-enhance"

if [ "$EDR_COUNT" -gt 0 ]; then
    # Los siete primeros son los que entregaba la lista por omisión, o sea que
    # enumerarlos no cambia nada; el octavo es la ganancia.
    #
    # CloudType NO está en el catálogo de Polar2Grid para este lector: es un
    # "producto no estándar de Satpy", de los que `--list-products` **oculta** y
    # solo enseña `--list-products-all` (con un `*` delante, que es marca y no
    # parte del nombre). Se pide igual y funciona — verificado en tahan el
    # 2026-08-14—, pero como no está en el catálogo no entra por omisión, y por
    # eso hay que enumerar: pasar -p reemplaza la lista por omisión, no la
    # extiende.
    #
    # Si resulta que la vista de tipo de nube no la usa nadie, basta quitar
    # CloudType de esta línea; lo demás sigue igual.
    ATMOS_DATOS="AOD550 CldBaseHght CldTopHght CldTopTemp CldTopPres CloudLayer CloudPhase"
    ATMOS_DATOS="$ATMOS_DATOS Total_Cloud_Fraction CloudType"

    en_contenedor "Productos atmosféricos (EDR)" \
        "cd /output_tif && polar2grid.sh -v -r viirs_edr -w geotiff -p $ATMOS_DATOS $P2G_DATOS -f /input_edr/JRR-*.nc /input_sdr/GMTCO*.h5"
else
    echo "  ⚠ Sin productos de ATMOS para esta pasada: se omite ese renderizado" | tee -a "$LOG_FILE"
fi

if [ "$LSR_COUNT" -gt 0 ]; then
    # Los SurfRefl traen su propia geolocalización, no necesitan GMTCO.
    #
    # Los catorce nombres van explícitos, y no se pide el conjunto por omisión,
    # porque ese incluye las dos composiciones RGB de superficie
    # (true_color_surf / false_color_surf) y un RGB no se puede guardar en
    # float32: aborta con "Image must be in 'L' mode for floating point geotiff
    # saving", y con ello se pierden también los que ya se habían remuestreado
    # (verificado en tahan el 2026-08-13: murió tras escribir 3 de 14).
    # Polar2Grid no tiene forma de excluir productos, así que hay que enumerar.
    LSR_DATOS="surf_refl_i01 surf_refl_i02 surf_refl_i03"
    LSR_DATOS="$LSR_DATOS surf_refl_m01 surf_refl_m02 surf_refl_m03 surf_refl_m04 surf_refl_m05"
    LSR_DATOS="$LSR_DATOS surf_refl_m07 surf_refl_m08 surf_refl_m10 surf_refl_m11 NDVI EVI"

    # --extra-config-path: los surf_refl_* como fracción (0–1), no en %. Solo
    # aquí: ATMOS también usa viirs_edr y no debe ver el ajuste, aunque hoy no
    # le cambiaría nada.
    en_contenedor "Productos de superficie (LSR)" \
        "cd /output_lsr_tif && polar2grid.sh -v -r viirs_edr -w geotiff --extra-config-path /config/satpy -p $LSR_DATOS $P2G_DATOS -f /input_lsr/SurfRefl_*.nc"
else
    echo "  ⚠ Sin productos de LSR para esta pasada: se omite ese renderizado" | tee -a "$LOG_FILE"
fi

if [ "$ACSPO_COUNT" -gt 0 ]; then
    # --grid-coverage=0.0 porque la SST solo cubre mar: en una pasada con poco
    # océano dentro de la rejilla, el umbral por omisión descartaría la imagen.
    #
    # Va con P2G_DATOS, no con P2G_COMUN: la SST es dato de una banda, como los
    # JRR-* y los surf_refl_*, no una composición RGB. Con P2G_COMUN salía una
    # imagen realzada de 8 bits con el sin-dato en un canal alfa que
    # geotiff2view no lee —solo abre la banda 1—, así que la máscara de NoData
    # quedaba vacía, la línea B del CPT nunca se aplicaba y todo el relleno caía
    # al índice 0 de la rampa: el fondo rosa de 268 K (verificado en tahan el
    # 2026-08-14 con gdalinfo: "Type=Byte" en las dos bandas, sin NoData Value).
    en_contenedor "SST (ACSPO)" \
        "cd /output_acspo_tif && polar2grid.sh -v -r acspo -w geotiff -p sst --grid-coverage=0.0 $P2G_DATOS -f /input_acspo/*.nc"
else
    echo "  ⚠ Sin productos de ACSPO para esta pasada: se omite ese renderizado" | tee -a "$LOG_FILE"
fi

if [ "$FIRE_COUNT" -gt 0 ]; then
    # Los AFIMG se bastan solos: traen su propia geolocalización y no hay que
    # montarles SDR (verificado con --list-products el 2026-08-14). Por eso
    # tampoco aplica aquí nada de lo del sufijo _cspp_dev ni del j01/J01:
    # eso solo estorbaba cuando se metía el lector viirs_sdr en la misma
    # llamada, que es lo que hacía referencia/test_render_fires.sh.
    #
    # --grid-coverage=0.0 por la misma razón que la SST: los píxeles de fuego
    # cubren una fracción minúscula de la rejilla y el umbral por omisión
    # descartaría la imagen entera.
    #
    # De los tres productos disponibles solo confidence_cat tiene paleta; T4
    # (temperatura de brillo a 4 um) y power (potencia radiativa, MW) salen
    # como GeoTIFF sin vista, que es el comportamiento correcto.
    en_contenedor "Incendios (Active Fire)" \
        "cd /output_fire_tif && polar2grid.sh -v -r viirs_edr_active_fires -w geotiff -p confidence_cat T4 power --grid-coverage=0.0 $P2G_FIRE_DATOS -f /input_fire/AFIMG_*.nc"
else
    echo "  ⚠ Sin productos de Active Fire para esta pasada: se omite ese renderizado" | tee -a "$LOG_FILE"
fi

# Cuántos píxeles de fuego trae un AFMOD: su dimensión nfire. ncdump la escribe
# como "nfire = 8 ;" o como "nfire = UNLIMITED ; // (0 currently)". No imprime
# nada si el archivo no se puede leer o si el host no tiene ncdump.
fuegos_de() {
    ncdump -h "$1" 2>/dev/null \
        | sed -nE 's/^[[:space:]]*nfire = ([0-9]+) ;.*/\1/p
                   s/^[[:space:]]*nfire = UNLIMITED ;.*\(([0-9]+) currently\).*/\1/p' \
        || true
}

# Sin un solo fuego en la pasada, Polar2Grid no puede calcular la extensión de la
# rejilla y muere con "zero-size array to reduction operation fmin": 10 de 324
# pasadas entre el 2026-10-25 y el 2026-12-20. Solo se da por vacía si TODOS los
# AFMOD dicen 0; con uno ilegible se renderiza, y si falla, que se vea.
FIRE_M_VACIA=0
if [ "$FIRE_M_COUNT" -gt 0 ]; then
    FIRE_M_VACIA=1
    for afmod in "$STAGING_FIRE"/AFMOD_*.nc; do
        if [ "$(fuegos_de "$afmod")" != "0" ]; then
            FIRE_M_VACIA=0
            break
        fi
    done
fi

if [ "$FIRE_M_VACIA" -eq 1 ]; then
    # Aviso para que el monitor no la tome por una pasada sin procesar, como el
    # de los Skew-T. Lleva la hora que llevarían los GeoTIFF, la del primer
    # gránulo. Se escribe aparte y se renombra, para que publicar_dataservice.sh
    # no copie uno a medias.
    PRIMERO=$(basename "$(printf '%s\n' "$STAGING_FIRE"/AFMOD_*.nc | sort | head -n 1)")
    SELLO=$(sed -nE 's/^AFMOD_[^_]+_d([0-9]{8})_t([0-9]{6}).*/\1_\2/p' <<< "$PRIMERO")
    AVISO="${SAT_VISTA}_viirs_750m_sin-fuego_${SELLO}.txt"
    printf 'AFMOD revisados: %s\npíxeles de fuego: 0\n' "$FIRE_M_COUNT" \
        > "$HOST_FIRE_TIF_OUT/.$AVISO.tmp"
    mv -f "$HOST_FIRE_TIF_OUT/.$AVISO.tmp" "$HOST_FIRE_TIF_OUT/$AVISO"
    echo "  · Sin fuego en banda M en toda la pasada: aviso $AVISO" | tee -a "$LOG_FILE"
elif [ "$FIRE_M_COUNT" -gt 0 ]; then
    # La versión de banda M trae otros productos que la de banda I: la confianza
    # es un PORCENTAJE (confidence_pct, 0-100) y no una categoría, y la
    # temperatura es la de M13 (T13), no la de I4. Por eso no se le puede pedir
    # confidence_cat: el lector de Satpy lo declara solo para los AFIMG. Los
    # nombres no chocan con los de banda I aunque power se llame igual: la
    # rejilla va en el nombre del archivo (…_wgs84_geo_750m.tif).
    #
    # Sin vista, de momento: viirs_confidence_cat.cpt es una paleta de tres
    # clases y no sirve para un porcentaje.
    en_contenedor "Incendios banda M (Active Fire)" \
        "cd /output_fire_tif && polar2grid.sh -v -r viirs_edr_active_fires -w geotiff -p confidence_pct T13 power --grid-coverage=0.0 $P2G_FIRE_M_DATOS -f /input_fire/AFMOD_*.nc"
else
    echo "  ⚠ Sin productos de Active Fire de banda M para esta pasada: se omite ese renderizado" | tee -a "$LOG_FILE"
fi

if [ "$SOUNDER_COUNT" -gt 0 ]; then
    # Sondeos NUCAPS. Cuatro cosas que costaron un intento cada una (tahan,
    # 2026-08-17, sobre los 19 gránulos NUCAPS-EDR_v3r2_n21 del paquete de
    # muestra de CSPP Sounder QL):
    #
    # 1. -p es OBLIGATORIO. La lista por omisión son 203 productos (100 niveles
    #    × 2 variables + 3), o sea 203 GeoTIFF por pasada.
    # 2. H2O_MR ya no revienta, pero sigue sin pedirse. Con los v3r2 moría con
    #    KeyError: 'H2O_MR/attr/valid_range' —satpy/readers/nucaps.py daba por
    #    hecho un atributo que esos archivos no traen— y se llevaba por delante
    #    la corrida entera, también los Temperature_* que sí cargaban. Se
    #    reportó a SSEC (forums.ssec.wisc.edu/viewtopic.php?t=60122) y davidh lo
    #    arregló en pytroll/satpy#3450; el bundle 3.2 llevaba satpy congelado y
    #    lo parcheábamos al compilar; la 3.3 ya lo trae (2026-12-14). Probado el
    #    2026-08-29 sobre los mismos 19 gránulos:
    #    con el parche la llamada sale en SUCCESS con 5 GeoTIFF en vez de morir
    #    con 0. Para sacar vapor de agua faltan todavía su CPT y su entrada en
    #    product_map: sin eso saldría un GeoTIFF sin vista, o una vista rotulada
    #    a secas. Dato para esa CPT: sin valid_range NO se aplica el recorte por
    #    valid_max —solo el _FillValue—, y aun así el campo sale físico,
    #    0.001-0.018 g/g (1-18 g/kg, media 10) en esa pasada.
    # 3. La máscara de calidad se queda puesta. Los huecos entre huellas no son
    #    del remuestreo (subir --radius-of-influence a 35 km casi no los movió):
    #    son recuperaciones que NUCAPS marcó como malas, y --no-mask-quality las
    #    rellena con valores disparatados que se pintan como frío extremo. El
    #    aspecto moteado es del producto —recuperación infrarroja, los huecos
    #    correlacionan con nubosidad—, no un defecto que perseguir.
    # 4. Sin --method: se deja el del lector, que es con lo que se probó.
    #
    # Los sondeos se bastan solos: traen su propia geolocalización, no llevan
    # GMTCO.
    SOUNDER_DATOS="Temperature_853mb Temperature_707mb Temperature_497mb Skin_Temperature"
    P2G_SOUNDER_DATOS="--grid-configs /config/grid.yaml -g $GRID_5KM --dtype float32 --no-enhance"

    en_contenedor "Sondeos (NUCAPS)" \
        "cd /output_sounder_tif && polar2grid.sh -v -r nucaps -w geotiff -p $SOUNDER_DATOS $P2G_SOUNDER_DATOS -f /input_sounder/NUCAPS-EDR*.nc"

    # Polar2Grid nombra el archivo con el platform_name del NetCDF, pasado por
    # su tabla de alias (polar2grid/glue.py). HEAP marca NOAA-21 como n21, que
    # la tabla traduce a noaa21, pero NOAA-20 como j01, que no está: salía
    # j01_atms-cris_… en vez de noaa20_…, y eso lo dejaba fuera de todo lo que
    # filtra por satélite. Se renombra aquí, antes de vestir, para que la vista
    # nazca con el nombre bueno. mv conserva el mtime, así que el filtro de
    # "solo lo de esta corrida" de vestir() lo sigue viendo como nuevo.
    while IFS= read -r -d '' tif; do
        nombre="$(basename "$tif")"
        sat="${nombre%%_*}"
        mv -f "$tif" "$(dirname "$tif")/$(sat_polar2grid "$sat")_${nombre#*_}"
    done < <(find "$HOST_SOUNDER_TIF_OUT" -maxdepth 1 -type f \
                  \( -name 'j01_*.tif' -o -name 'j02_*.tif' \) -newer "$REF_FILE" -print0)
else
    echo "  ⚠ Sin sondeos para esta pasada: se omite ese renderizado" | tee -a "$LOG_FILE"
fi

if [ "$OMPS_COUNT" -gt 0 ]; then
    # Ozono total (V8TOz). El único GeoTIFF de este script que NO hace Polar2Grid:
    # se escribió cuando la 3.2 no tenía lector para los V8TOZ de CSPP.
    # omps_a_geotiff.py hace lo que haría `polar2grid.sh -w geotiff` —dato
    # float32 en la rejilla— y lo demás sigue igual: la vista la hace
    # geotiff2view con su CPT. La 3.3 ya trae el lector omps_edr; pasar el ozono
    # a él y retirar este script es el paso 5 del estado, "2026-12-14". Ojo al
    # comparar: omps_edr remuestrea por vecino más cercano y este script rasteriza
    # la huella (ver su cabecera).
    #
    # Va a la rejilla de 5 km de los sondeos: el pixel de OMPS mide de 10 km
    # (NOAA-21, nadir) a más de 50 (NPP), así que 750 m sobremuestrearía como con
    # NUCAPS. Cada pixel se pinta con su huella real —el archivo trae las cuatro
    # esquinas—, no por vecino más cercano: ver el encabezado del script.
    #
    # Con el intérprete del bundle de Polar2Grid, que es el que trae rasterio y
    # netCDF4; el python3 del sistema de la imagen no tiene ninguno.
    en_contenedor "Ozono (OMPS)" \
        "/opt/polar2grid/libexec/python_runtime/bin/python3 /lanot_scripts/omps_a_geotiff.py --grid-config /config/grid.yaml --grid $GRID_5KM -o /output_omps_tif /input_omps/V8TOZ-EDR*.nc"
else
    echo "  ⚠ Sin ozono para esta pasada: se omite ese renderizado (de noche no hay)" | tee -a "$LOG_FILE"
fi

if [ "$OMPS_TOS_COUNT" -gt 0 ]; then
    # SO₂ (V8TOS), con el lector omps_edr de Polar2Grid 3.3. De los cuatro SO₂
    # del archivo se pide solo TRM, la capa de 5-10 km: es la de la pluma del
    # Popocatépetl (cráter a 5.4 km). Se compararon TRM y PBL sobre dos semanas
    # el 2026-12-14 (estado, "2026-12-14"): en las pasadas con emisión, TRM da
    # 10-16 DU sobre un fondo de 0.1-0.2; PBL satura y deja manchas de más de
    # 10 DU donde no hay fuente, porque supone la capa donde OMPS es menos
    # sensible.
    #
    # Filtros: los del lector por omisión —fuera ErrorFlag distinto de 0, 1 y 5,
    # eclipse y negativos—, que son los que se vieron en la comparación. El
    # lector no mira s_QualityFlags_TRM.
    #
    # Misma rejilla de 5 km que el ozono y los sondeos. El lector remuestrea por
    # vecino más cercano, no por huella como omps_a_geotiff.py; a 5 km, y con el
    # píxel de OMPS de 10 km o más, no deja huecos.
    en_contenedor "SO2 (OMPS)" \
        "cd /output_omps_tif && polar2grid.sh -v -r omps_edr -w geotiff -p s_ColumnamountSO2_TRM --grid-configs /config/grid.yaml -g $GRID_5KM --dtype float32 --no-enhance -f /input_omps/V8TOS-EDR*.nc"
else
    echo "  ⚠ Sin SO2 para esta pasada: se omite ese renderizado (de noche no hay)" | tee -a "$LOG_FILE"
fi

if [ "$MIRS_COUNT" -gt 0 ]; then
    # Microondas de ATMS (CSPP MiRS). El lector mirs aplica la corrección de
    # limbo a las temperaturas de brillo: sin ella la orilla del barrido sale
    # más fría por el ángulo y no por la atmósfera.
    #
    # -p obligatorio, como en los sondeos: por omisión saldrían también nieve,
    # hielo marino y tamaño de grano, que en México no dicen nada. De los 22
    # canales, los dos de dispersión por hielo: 165 GHz, que da la vista, y
    # 88 GHz, que queda como dato. El de 88 se probó con vista y no se lee: ATMS
    # solo lo mide en polarización vertical, y sin la horizontal el mar
    # despejado sale tan frío como la convección (el Golfo, a 210-230 K el
    # 2026-09-26). A 165 GHz el vapor tapa la superficie y solo el hielo enfría.
    #
    # Sin --method: se deja el ewa del lector, que es con lo que se probó
    # (tahan, 2026-09-26).
    MIRS_DATOS="rain_rate tpw clw tskin btemp_88v btemp_165h"
    P2G_MIRS_DATOS="--grid-configs /config/grid.yaml -g $GRID_5KM --dtype float32 --no-enhance"

    en_contenedor "Microondas (MiRS)" \
        "cd /output_mirs_tif && polar2grid.sh -v -r mirs -w geotiff -p $MIRS_DATOS $P2G_MIRS_DATOS -f /input_mirs/NPR-MIRS-IMG*.nc"
else
    echo "  ⚠ Sin productos de MiRS para esta pasada: se omite ese renderizado" | tee -a "$LOG_FILE"
fi

# --- Etapa 2: vistas decoradas a partir de los GeoTIFF recién escritos ---
# Los productos llegan sin paleta, así que recolorea geotiff2view. Un producto
# sin CPT no genera vista y no es error.

# $5 herramienta, $6 ERE opcional: solo se viste lo que haga match. Sirve para
# dejar fuera lo que es dato y no imagen.
#
# $7 solo-nuevos (1 por omisión): normalmente se viste únicamente lo que escribió
# ESTA corrida, contra REF_FILE. Flood es la excepción — su GeoTIFF lo produjo
# run_flood_edr.sh minutos antes, así que es más viejo que REF_FILE y con el
# filtro nunca se vestiría. Ahí se pasa 0 y quien acota la pasada es el ERE.
vestir() {
    local etiqueta="$1" dir_tif="$2" montaje_tif="$3" montaje_img="$4"
    local herramienta="${5:-geotiff2view}" filtro="${6:-.}" solo_nuevos="${7:-1}"
    # Paleta para la barra de color de mapdrawer, opcional. Va como parámetro y
    # NO en DECORACION, que es compartido: la rama de mapdrawer también se
    # conserva para los RGB de superficie retirados, y ésos no llevan barra.
    local cpt_barra="${8:-}"
    # $9: banderas extra de decoración, separadas por espacios. Van DESPUÉS de
    # DECORACION, así que una repetida gana: argparse se queda con la última. Es
    # como los sondeos anulan el -s 0.5 que sí quieren las imágenes de 750 m.
    local extras="${9:-}"
    local tif nombre cpt codigo
    local generadas=0 vacias=0 fallidas=0
    local -a criterio=() orden=() extra_args=()
    [ "$solo_nuevos" -eq 1 ] && criterio=(-newer "$REF_FILE")
    [ -n "$extras" ] && read -r -a extra_args <<< "$extras"

    echo "--- $etiqueta --- $(date +%H:%M:%S)" >> "$LOG_FILE"

    while IFS= read -r tif; do
        nombre=$(basename "$tif")

        if [ "$herramienta" = "mapdrawer" ]; then
            # Ya es imagen: solo se viste, no se recolorea
            orden=(mapdrawer "$montaje_tif/$nombre" "${DECORACION[@]}")
            # mapdrawer busca la paleta de la barra en tres lugares, por
            # prioridad: el tag de texto 'colormap' del TIFF, el --cpt externo, y
            # el colormap nativo. El de flood tiene colormap nativo, así que sin
            # --cpt saldría una barra con las 256 entradas —70 de ellas negro de
            # relleno—, sin etiquetas y numerada 0-255. El --cpt gana sobre el
            # nativo, que es justo lo que hace falta.
            [ -n "$cpt_barra" ] && orden+=(--cpt "$cpt_barra" --colorbar)
        else
            if ! cpt=$(paleta_de "$nombre"); then
                echo "  · sin paleta, no se genera vista: $nombre" >> "$LOG_FILE"
                continue
            fi
            # -b hace que el "sin dato" se pinte con el color B del CPT. Se pasa
            # a casi todas porque su N no sirve como fondo —el de cld_emiss.cpt
            # es rojo puro—, pero NO a las que sí declaran un N correcto: en
            # cld_top_press.cpt, B es blanco y significa "< 100 hPa", mientras
            # que N es negro y su comentario dice literalmente "No Data / Cielo
            # Despejado". Forzando -b, el 57 % de cielo despejado salía BLANCO y
            # además del mismo color que el extremo de 100 hPa de la rampa. Sin
            # la bandera sale negro, como en las vistas de GOES, que usan esa
            # misma paleta a través de hpsv —el cual honra N—.
            #
            # atmosrainbow.cpt está en el mismo caso: su N es el negro con el que
            # GOES dibuja el cielo despejado en esa misma paleta.
            orden=(geotiff2view "$montaje_tif/$nombre")
            honra_su_nodata "$cpt" || orden+=(-b)
            orden+=(-p "$cpt" "${DECORACION[@]}")
        fi
        orden+=("${extra_args[@]}" -o "$montaje_img/${nombre%.*}.jpg")

        codigo=0
        en_contenedor_uno "${orden[@]}" || codigo=$?

        # El 3 lo emite geotiff2view cuando el GeoTIFF no tiene un solo píxel
        # válido. No es un fallo: hay productos que salen vacíos en una pasada
        # —el EVI del 2026-08-13— y publicar un JPG en negro es peor que no
        # publicar nada. mapdrawer no usa ese código; si algún día lo devolviera,
        # se contaría aquí como vacío, que es lo más parecido.
        case $codigo in
            0) generadas=$((generadas + 1)) ;;
            3) echo "  · sin datos válidos, no se genera vista: $nombre" | tee -a "$LOG_FILE"
               vacias=$((vacias + 1)) ;;
            *) echo "  ⚠ no se pudo vestir: $nombre (código $codigo)" | tee -a "$LOG_FILE"
               fallidas=$((fallidas + 1)) ;;
        esac
    done < <(find "$dir_tif" -maxdepth 1 -name '*.tif' "${criterio[@]}" 2>/dev/null \
                  | grep -E "$filtro" | sort)

    if [ $((generadas + vacias + fallidas)) -eq 0 ]; then
        # Puede ser que el filtro dejara fuera todo (son datos, no imágenes) o
        # que ningún producto tenga CPT. El detalle queda arriba, en el log.
        echo "  ⚠ $etiqueta: nada que vestir" | tee -a "$LOG_FILE"
        return 0
    fi

    echo "  $etiqueta: generadas $generadas, sin datos $vacias, con error $fallidas" >> "$LOG_FILE"
    return 0
}

vestir "Vistas de ATMOS" "$HOST_TIF_OUT"       /output_tif       /output_img
# De LSR solo se miran los índices de vegetación: los 14 surf_refl_* son
# reflectancias por banda, o sea dato, igual que las bandas M/I de Level 1.
vestir "Vistas de LSR"   "$HOST_LSR_TIF_OUT"   /output_lsr_tif   /output_lsr_img geotiff2view 'NDVI|EVI'
vestir "Vistas de SST"   "$HOST_ACSPO_TIF_OUT" /output_acspo_tif /output_acspo_img
# De incendios solo se viste confidence_cat: T4 y power son dato y no tienen CPT.
vestir "Vistas de incendios" "$HOST_FIRE_TIF_OUT" /output_fire_tif /output_fire_img geotiff2view 'confidence_cat'
# Los sondeos van sin el -s 0.5 del resto: a 5 km la imagen ya sale de 772 × 797,
# y a la mitad la barra de color —que geotiff2view dibuja sola cuando hay CPT— no
# se puede leer. El -s 1 final es el que gana.
vestir "Vistas de sondeos" "$HOST_SOUNDER_TIF_OUT" /output_sounder_tif /output_sounder_img \
       geotiff2view . 1 '' '-s 1'
# El ozono y el SO₂ van en la misma rejilla de 5 km que los sondeos, y por lo
# mismo sin -s 0.5. Comparten directorio; cada uno toma su CPT de PALETAS.
vestir "Vistas de OMPS (ozono y SO2)" "$HOST_OMPS_TIF_OUT" /output_omps_tif /output_omps_img \
       geotiff2view . 1 '' '-s 1'
# Microondas: vista solo de lluvia, agua precipitable y 165 GHz. clw, tskin y
# 88 GHz quedan como dato. También a 5 km y sin -s 0.5.
vestir "Vistas de microondas" "$HOST_MIRS_TIF_OUT" /output_mirs_tif /output_mirs_img \
       geotiff2view 'rain_rate|_tpw_|btemp_165h' 1 '' '-s 1'

# Skew-T: el perfil vertical de los sondeos en cada estación de sitios_skewt.tsv.
# No es un GeoTIFF que vestir sino una figura por sitio: skewt (LANOT_tools) toma
# el FOR de NUCAPS más cercano en TODOS los gránulos de la pasada y la compila
# con mg a SVG, con el logo del LANOT junto al título.
#
# Que un sitio no salga es lo normal: fuera de la franja de la pasada, o con el
# perfil rechazado por NUCAPS (nubes), skewt sale con 3 y no escribe nada. Eso se
# cuenta aparte y no es error; cualquier otro código sí. Con las tres pasadas del
# 2026-09-22 salieron 21 de 42 combinaciones.
#
# El nombre lleva el satélite como Polar2Grid, la estación (número OMM y clave) y
# la hora del primer gránulo de NUCAPS, que es la misma de los mapas de sondeo.
SKEWT_OK=0
SKEWT_SIN=0
SKEWT_ERR=0
if [ "$SOUNDER_COUNT" -gt 0 ] && [ -f "$SITIOS_SKEWT" ]; then
    echo "--- Skew-T --- $(date +%H:%M:%S)" >> "$LOG_FILE"
    mapfile -t NUCAPS_PASADA < <(find "$STAGING_SOUNDER" -maxdepth 1 -name 'NUCAPS-EDR*.nc' \
                                      -printf '/input_sounder/%f\n' | sort)
    s=$(basename "${NUCAPS_PASADA[0]}" | grep -oE '_s[0-9]{14}' | head -1 || true)
    s="${s#_s}"
    LINEAS_ANTES=$(wc -l < "$LOG_FILE")
    case "$SAT" in
        j01) SAT_NOMBRE="NOAA-20" ;;
        j02) SAT_NOMBRE="NOAA-21" ;;
        *)   SAT_NOMBRE="$SAT_VISTA" ;;
    esac
    while IFS=$'\t' read -r omm clave lat lon nombre; do
        [[ "$omm" =~ ^[0-9]+$ ]] || continue
        codigo=0
        # < /dev/null: si no, apptainer se come el resto de la tabla de sitios,
        # que es la entrada estándar de este while.
        en_contenedor_uno skewt "${NUCAPS_PASADA[@]}" --lat "$lat" --lon "$lon" \
            --title "$SAT_NOMBRE · $nombre ($omm)" \
            -o "/output_skewt/${SAT_VISTA}_atms-cris_skewt_${omm}_${clave}_${s:0:8}_${s:8:6}.svg" \
            < /dev/null || codigo=$?
        case "$codigo" in
            0) SKEWT_OK=$((SKEWT_OK + 1)) ;;
            3) SKEWT_SIN=$((SKEWT_SIN + 1)) ;;
            *) SKEWT_ERR=$((SKEWT_ERR + 1))
               echo "  ⚠ Skew-T de $nombre falló (código $codigo)" | tee -a "$LOG_FILE" ;;
        esac
    done < "$SITIOS_SKEWT"
    # Ninguna estación tuvo perfil y nada falló: se avisa, para que el monitor no
    # lo tome por una pasada sin procesar. Se escribe aparte y se renombra, para
    # que publicar_dataservice.sh no copie uno a medias.
    if [ "$SKEWT_OK" -eq 0 ] && [ "$SKEWT_ERR" -eq 0 ] && [ "$SKEWT_SIN" -gt 0 ]; then
        AVISO="${SAT_VISTA}_skewt_sin-sondeo_${s:0:8}_${s:8:6}.txt"
        LEJOS=$(tail -n "+$((LINEAS_ANTES + 1))" "$LOG_FILE" | grep -c 'por encima del límite' || true)
        RECHAZADOS=$(tail -n "+$((LINEAS_ANTES + 1))" "$LOG_FILE" | grep -c 'Quality_Flag=' || true)
        printf 'sitios sin sondeo: %s\nfuera de alcance: %s\nrechazados por calidad: %s\n' \
            "$SKEWT_SIN" "$LEJOS" "$RECHAZADOS" > "$HOST_SKEWT_OUT/.$AVISO.tmp"
        mv -f "$HOST_SKEWT_OUT/.$AVISO.tmp" "$HOST_SKEWT_OUT/$AVISO"
        echo "  · Ningún Skew-T en la pasada: aviso $AVISO" | tee -a "$LOG_FILE"
    fi
elif [ "$SOUNDER_COUNT" -gt 0 ]; then
    echo "  ⚠ Sin tabla de sitios ($SITIOS_SKEWT): no se dibujan Skew-T" | tee -a "$LOG_FILE"
fi
# Flood ya viene como imagen: cspp_viirs_flood2tif.sh le pega la paleta flood.ct
# con add_colormap.py, así que solo hay que vestirlo. Es el único usuario que le
# queda a la rama de mapdrawer desde que se retiraron los RGB de superficie.
#
# Como no se filtra por REF_FILE, el filtro es lo único que acota la pasada. Era
# satélite y fecha, y con dos pasadas del mismo satélite en un día la segunda
# vestía el .tif de la primera (tahan, 2026-09-22: la de las 20:47 tomó
# noaa21_viirs_flood_20260922_190643.tif). Ahora se aceptan solo los .tif cuyo
# sello —el inicio del primer gránulo, que pone run_flood_edr.sh— cae en la
# ventana de la pasada.
FILTRO_FLOOD='^$'
for tif in "$HOST_FLOOD_TIF_IN"/"${SAT_VISTA}"_viirs_flood_*.tif; do
    [ -e "$tif" ] || continue
    nombre=$(basename "$tif" .tif)
    sello="${nombre##*_flood_}"; sello="${sello/_/}"
    [[ "$sello" =~ ^[0-9]{14}$ ]] || continue
    if [ "$sello" -ge "$VENTANA_INI" ] && [ "$sello" -le "$VENTANA_FIN" ]; then
        FILTRO_FLOOD="$FILTRO_FLOOD|/${nombre}\\.tif\$"
    fi
done
vestir "Vistas de inundaciones" "$HOST_FLOOD_TIF_IN" /output_flood_tif /output_flood_img \
       mapdrawer "$FILTRO_FLOOD" 0 flood.cpt

# ==============================================================================
# VERIFICACIÓN
# ==============================================================================

contar_nuevos() {
    find "$1" -maxdepth 1 -name "$2" -newer "$REF_FILE" 2>/dev/null | wc -l
}

# Polar2Grid escribe su propio .log en el pwd, que aquí es el directorio de
# productos. Lo que dice ya quedó en $LOG_FILE, así que se descarta para no
# ensuciar el árbol de salida.
find "$HOST_TIF_OUT" "$HOST_LSR_TIF_OUT" "$HOST_ACSPO_TIF_OUT" "$HOST_FIRE_TIF_OUT" \
     "$HOST_SOUNDER_TIF_OUT" "$HOST_MIRS_TIF_OUT" "$HOST_OMPS_TIF_OUT" \
     -maxdepth 1 -name '*.log' -delete 2>/dev/null || true

TIF_ATMOS=$(contar_nuevos "$HOST_TIF_OUT"       '*.tif')
TIF_LSR=$(contar_nuevos   "$HOST_LSR_TIF_OUT"   '*.tif')
TIF_SST=$(contar_nuevos   "$HOST_ACSPO_TIF_OUT" '*.tif')
TIF_FIRE=$(contar_nuevos  "$HOST_FIRE_TIF_OUT"  '*.tif')
TIF_SOUNDER=$(contar_nuevos "$HOST_SOUNDER_TIF_OUT" '*.tif')
# Ozono y SO₂ comparten directorio: se cuentan por el nombre de la variable.
TIF_OMPS=$(contar_nuevos  "$HOST_OMPS_TIF_OUT"  '*ColumnAmountO3*.tif')
TIF_SO2=$(contar_nuevos   "$HOST_OMPS_TIF_OUT"  '*ColumnamountSO2*.tif')
TIF_MIRS=$(contar_nuevos  "$HOST_MIRS_TIF_OUT"  '*.tif')
JPG_ATMOS=$(contar_nuevos "$HOST_IMG_OUT"       '*.jpg')
JPG_LSR=$(contar_nuevos   "$HOST_LSR_IMG_OUT"   '*.jpg')
JPG_SST=$(contar_nuevos   "$HOST_ACSPO_IMG_OUT" '*.jpg')
JPG_FIRE=$(contar_nuevos  "$HOST_FIRE_IMG_OUT"  '*.jpg')
JPG_SOUNDER=$(contar_nuevos "$HOST_SOUNDER_IMG_OUT" '*.jpg')
JPG_OMPS=$(contar_nuevos  "$HOST_OMPS_IMG_OUT"  '*ColumnAmountO3*.jpg')
JPG_SO2=$(contar_nuevos   "$HOST_OMPS_IMG_OUT"  '*ColumnamountSO2*.jpg')
JPG_MIRS=$(contar_nuevos  "$HOST_MIRS_IMG_OUT"  '*.jpg')
JPG_FLOOD=$(contar_nuevos "$HOST_FLOOD_IMG_OUT" '*.jpg')
SVG_SKEWT=$(contar_nuevos "$HOST_SKEWT_OUT" '*.svg')

TIF_TOTAL=$((TIF_ATMOS + TIF_LSR + TIF_SST + TIF_FIRE + TIF_SOUNDER + TIF_OMPS + TIF_SO2 + TIF_MIRS))
JPG_TOTAL=$((JPG_ATMOS + JPG_LSR + JPG_SST + JPG_FIRE + JPG_SOUNDER + JPG_OMPS + JPG_SO2 + JPG_MIRS + JPG_FLOOD))

echo "--- fin --- $(date +%H:%M:%S)" >> "$LOG_FILE"
DURACION=$(formato_duracion $(( $(date '+%s') - START_EPOCH )))

# El criterio de éxito son los GeoTIFF: las vistas dependen de que el producto
# tenga CPT, y hoy faltan paletas para varios JRR-*. Una pasada con datos y sin
# vistas está bien procesada; una sin datos, no.
if [ "$TIF_TOTAL" -eq 0 ]; then
    echo "❌ ERROR: Ningún renderizado produjo GeoTIFF." | tee -a "$LOG_FILE"
    echo "   Revisa el log: $LOG_FILE"                   | tee -a "$LOG_FILE"
    exit 1
fi

{
    echo "renderizado: $(date '+%Y-%m-%d %H:%M:%S')"
    echo "pasada:      $CLAVE"
    echo "atmos:       $TIF_ATMOS geotiff, $JPG_ATMOS vistas"
    echo "lsr:         $TIF_LSR geotiff, $JPG_LSR vistas"
    echo "sst:         $TIF_SST geotiff, $JPG_SST vistas"
    echo "fire:        $TIF_FIRE geotiff, $JPG_FIRE vistas"
    echo "sondeos:     $TIF_SOUNDER geotiff, $JPG_SOUNDER vistas"
    echo "ozono:       $TIF_OMPS geotiff, $JPG_OMPS vistas"
    echo "so2:         $TIF_SO2 geotiff, $JPG_SO2 vistas"
    echo "mirs:        $TIF_MIRS geotiff, $JPG_MIRS vistas"
    echo "skewt:       $SVG_SKEWT diagramas, $SKEWT_SIN sitios sin sondeo, $SKEWT_ERR con error"
    echo "flood:       $JPG_FLOOD vistas (el geotiff lo hace run_flood_edr.sh)"
    echo "duracion:    $DURACION"
    echo "log:         $LOG_FILE"
} > "$MARKER"

echo "✅ ÉXITO: pasada $CLAVE — $TIF_TOTAL geotiff (atmos $TIF_ATMOS, lsr $TIF_LSR, sst $TIF_SST, fire $TIF_FIRE, sondeos $TIF_SOUNDER, ozono $TIF_OMPS, so2 $TIF_SO2, mirs $TIF_MIRS) y $JPG_TOTAL vistas (atmos $JPG_ATMOS, lsr $JPG_LSR, sst $JPG_SST, fire $JPG_FIRE, sondeos $JPG_SOUNDER, ozono $JPG_OMPS, so2 $JPG_SO2, mirs $JPG_MIRS, flood $JPG_FLOOD) y $SVG_SKEWT Skew-T en $DURACION" | tee -a "$LOG_FILE"
echo "   GeoTIFF:  $GEOTIFF"  | tee -a "$LOG_FILE"
echo "   Vistas:   $VISTAS"   | tee -a "$LOG_FILE"
echo "   Marcador: $MARKER"   | tee -a "$LOG_FILE"
