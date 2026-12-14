#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Compara dos árboles de GeoTIFF píxel por píxel: el de A contra el de B.

Lo usa comparar_p2g.sh para el A/B entre dos imágenes de Polar2Grid, pero sirve
para cualquier par de árboles con los mismos nombres relativos. No compara bytes
ni checksums: el escritor de Polar2Grid no es reproducible byte a byte, y un
checksum solo dice "distinto", no cuánto. Aquí, para cada par:

  - georreferencia: forma, transformación, CRS, tipo y número de bandas;
  - máscara: píxeles válidos en uno y no en el otro (NaN o nodata);
  - valores: cuántos píxeles válidos en los dos difieren y por cuánto.

Corre con el intérprete del bundle de Polar2Grid (trae rasterio y numpy):

    apptainer exec -B <base> <sif> /opt/polar2grid/libexec/python_runtime/bin/python3 \\
        comparar_geotiff.py <dir_a> <dir_b> [--tsv detalle.tsv]

Sale con 0 si no hay diferencias, 1 si las hay y 2 si no pudo comparar algo.
"""

import argparse
import os
import sys

import numpy as np
import rasterio


def tifs(raiz):
    out = set()
    for d, _, archivos in os.walk(raiz):
        for a in archivos:
            if a.endswith(".tif"):
                out.add(os.path.relpath(os.path.join(d, a), raiz))
    return out


def validos(arr, nodata):
    m = np.ones(arr.shape, dtype=bool)
    if np.issubdtype(arr.dtype, np.floating):
        m &= np.isfinite(arr)
    if nodata is not None and not (isinstance(nodata, float) and np.isnan(nodata)):
        m &= arr != nodata
    return m


def comparar(pa, pb):
    """Devuelve (veredicto, detalle) para un par de archivos."""
    with rasterio.open(pa) as a, rasterio.open(pb) as b:
        geo = []
        if (a.width, a.height) != (b.width, b.height):
            geo.append("forma %dx%d→%dx%d" % (a.width, a.height, b.width, b.height))
        if a.count != b.count:
            geo.append("bandas %d→%d" % (a.count, b.count))
        if a.dtypes != b.dtypes:
            geo.append("tipo %s→%s" % (a.dtypes[0], b.dtypes[0]))
        if a.crs != b.crs:
            geo.append("CRS distinto")
        if not a.transform.almost_equals(b.transform):
            geo.append("transformación distinta")
        if geo:
            return "georref", "; ".join(geo)

        solo_a = solo_b = n_dif = n_val = 0
        max_abs = 0.0
        for i in range(1, a.count + 1):
            xa = a.read(i)
            xb = b.read(i)
            ma = validos(xa, a.nodata)
            mb = validos(xb, b.nodata)
            solo_a += int((ma & ~mb).sum())
            solo_b += int((mb & ~ma).sum())
            ambos = ma & mb
            n_val += int(ambos.sum())
            if ambos.any():
                d = np.abs(xa[ambos].astype("float64") - xb[ambos].astype("float64"))
                n_dif += int((d > 0).sum())
                max_abs = max(max_abs, float(d.max()))

    if solo_a == solo_b == n_dif == 0:
        return "igual", "%d válidos" % n_val
    partes = []
    if solo_a or solo_b:
        partes.append("válidos solo en A %d, solo en B %d" % (solo_a, solo_b))
    if n_dif:
        partes.append("%d de %d difieren (%.3g %%), máx |Δ| %.4g"
                      % (n_dif, n_val, 100.0 * n_dif / max(n_val, 1), max_abs))
    return "distinto", "; ".join(partes)


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("dir_a")
    p.add_argument("dir_b")
    p.add_argument("--tsv", help="detalle por archivo, en TSV")
    args = p.parse_args()

    ta, tb = tifs(args.dir_a), tifs(args.dir_b)
    filas = []
    for rel in sorted(ta | tb):
        if rel not in tb:
            filas.append((rel, "solo_A", ""))
        elif rel not in ta:
            filas.append((rel, "solo_B", ""))
        else:
            try:
                v, det = comparar(os.path.join(args.dir_a, rel), os.path.join(args.dir_b, rel))
            except Exception as e:  # un archivo ilegible es un hallazgo, no un aborto
                v, det = "error", "%s: %s" % (type(e).__name__, e)
            filas.append((rel, v, det))

    cuenta = {}
    for _, v, _ in filas:
        cuenta[v] = cuenta.get(v, 0) + 1
    print("GeoTIFF: %d en A, %d en B" % (len(ta), len(tb)))
    for v in ("igual", "distinto", "georref", "solo_A", "solo_B", "error"):
        if cuenta.get(v):
            print("  %-9s %d" % (v, cuenta[v]))
    for rel, v, det in filas:
        if v != "igual":
            print("  [%s] %s  %s" % (v, rel, det))

    if args.tsv:
        with open(args.tsv, "w", encoding="utf-8") as f:
            f.write("archivo\tveredicto\tdetalle\n")
            for fila in filas:
                f.write("\t".join(fila) + "\n")

    if cuenta.get("error"):
        return 2
    return 0 if set(cuenta) <= {"igual"} else 1


if __name__ == "__main__":
    sys.exit(main())
