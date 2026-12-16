#!/bin/bash
# ==============================================================================
# LANOT - UNAM | Compilación de contenedores
# ==============================================================================
#
# Las recetas parten de una imagen base común (lanot_base_rocky8.sif y
# lanot_base_rocky9.sif), así que hay un orden: primero la base de su serie,
# después el contenedor. Este script se encarga de eso.
#
# La compilación ocurre en el directorio donde están los tarballs, porque el
# %files de cada receta los referencia por nombre, relativos al directorio de
# trabajo.
#
# Uso:
#   ./construir.sh                      # lista lo que se puede compilar
#   ./construir.sh cspp_flood_v2.0      # compila esa receta (y su base si falta)
#   ./construir.sh --base 9             # solo la base de la serie 9
#   ./construir.sh --todos              # las dos bases y todas las recetas
#
# Variables de entorno:
#   TARBALLS  Directorio con los .tar.gz y donde quedan los .sif
#             (def. /opt/contenedores)
#   DESTINO   Dónde instalar el .sif ya compilado (def. no se instala)
#   APPTAINER_TRABAJO  Temporales y caché de apptainer build
#             (def. /data/tmp/apptainer). Por omisión irían a /tmp y a
#             /root/.apptainer, los dos en /, que es chico: con el bundle de
#             Polar2Grid son decenas de GB mientras dura la compilación.
#
# ==============================================================================

set -euo pipefail

RECETAS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARBALLS="${TARBALLS:-/opt/contenedores}"
DESTINO="${DESTINO:-}"
APPTAINER_TRABAJO="${APPTAINER_TRABAJO:-/data/tmp/apptainer}"

# sudo borra el entorno, así que las dos variables van en su línea de órdenes
construir_sif() {   # destino.sif receta.def
    mkdir -p "$APPTAINER_TRABAJO/tmp" "$APPTAINER_TRABAJO/cache"
    sudo APPTAINER_TMPDIR="$APPTAINER_TRABAJO/tmp" \
         APPTAINER_CACHEDIR="$APPTAINER_TRABAJO/cache" \
         apptainer build "$1" "$2"
}

serie_de() {
    grep -q "lanot_base_rocky8" "$RECETAS_DIR/$1.def" && echo 8 || echo 9
}

compilar_base() {
    local serie="$1"
    local sif="$TARBALLS/lanot_base_rocky${serie}.sif"

    if [ -f "$sif" ]; then
        echo "  base rocky$serie: ya existe ($(du -h "$sif" | cut -f1))"
        return 0
    fi

    echo ">>> Compilando base rocky$serie..."
    ( cd "$TARBALLS" && construir_sif "lanot_base_rocky${serie}.sif" \
                             "$RECETAS_DIR/lanot_base_rocky${serie}.def" )
}

compilar() {
    local receta="$1"
    local def="$RECETAS_DIR/$receta.def"

    if [ ! -f "$def" ]; then
        echo "ERROR: No existe la receta: $def" >&2
        exit 1
    fi

    compilar_base "$(serie_de "$receta")"

    # El %files de una receta es relativo al directorio de compilación, no al
    # clon, así que lo que la receta necesita del repositorio hay que llevarlo
    # ahí antes. Hoy son los parches: al Satpy del bundle de Polar2Grid y al
    # rs_decode del metopizer (aapp_v8.15).
    if [ -d "$RECETAS_DIR/parches" ]; then
        rm -rf "$TARBALLS/parches"
        cp -r "$RECETAS_DIR/parches" "$TARBALLS/parches"
    fi

    echo ">>> Compilando $receta..."
    ( cd "$TARBALLS" && construir_sif "$receta.sif" "$def" )

    echo ">>> Verificando..."
    apptainer test "$TARBALLS/$receta.sif"

    if [ -n "$DESTINO" ]; then
        echo ">>> Instalando en $DESTINO"
        sudo install -m 755 "$TARBALLS/$receta.sif" "$DESTINO/"
    fi

    echo "✅ $receta listo: $TARBALLS/$receta.sif ($(du -h "$TARBALLS/$receta.sif" | cut -f1))"
}

if [ ! -d "$TARBALLS" ]; then
    echo "ERROR: No existe el directorio de tarballs: $TARBALLS" >&2
    echo "       Indícalo con la variable TARBALLS." >&2
    exit 1
fi

case "${1:-}" in
    "")
        echo "Recetas disponibles en $RECETAS_DIR:"
        for d in "$RECETAS_DIR"/*.def; do
            n=$(basename "$d" .def)
            case "$n" in lanot_base_*) continue ;; esac
            printf "  %-32s base rocky%s\n" "$n" "$(serie_de "$n")"
        done
        echo
        echo "Tarballs y .sif en: $TARBALLS"
        echo "Uso: $0 <receta> | --base <8|9> | --todos"
        ;;
    --base)
        compilar_base "${2:?indica la serie: 8 o 9}"
        ;;
    --todos)
        compilar_base 8
        compilar_base 9
        for d in "$RECETAS_DIR"/*.def; do
            n=$(basename "$d" .def)
            case "$n" in lanot_base_*) continue ;; esac
            compilar "$n"
        done
        ;;
    -h|--help)
        awk 'NR > 1 && !/^#/ {exit} NR > 1' "${BASH_SOURCE[0]}"
        ;;
    *)
        compilar "${1%.def}"
        ;;
esac
