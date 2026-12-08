#!/usr/bin/env python3
# ==============================================================================
# LANOT - UNAM | Cadena METOP vieja (stratus/tsom03) contra la nueva (tahan)
# ==============================================================================
#
# Compara lo que las dos cadenas hicieron con las mismas pasadas y dice si se
# cumplen los criterios para apagar la vieja (docs/plan_metop.md, "Criterio para
# apagar la rama METOP vieja"). Solo lee. Se borra cuando la vieja se apague.
#
#   Cobertura  nada que saque la vieja le falta a la nueva, por instrumento
#   Logs       contadores de cadu_to_ccsds y Level 0 idénticos
#   AMSU-A/MHS temperaturas de brillo del 1C, canal por canal
#   AVHRR      banda por banda, en el barrido original (1B, sin remuestrear: las
#              rejillas de los GeoTIFF difieren en el borde por un píxel)
#   GeoTIFF    los de AVHRR, que es lo que se descarga: percentiles por banda. Un
#              1B idéntico NO garantiza un GeoTIFF igual (Polar2Grid 3.0 contra 3.2)
#   Sondeos    mismos gránulos NUCAPS-EDR y FOR aceptados (Quality_Flag 0)
#
# No cuentan en contra las diferencias ya explicadas (plan_metop.md, "Vieja
# contra nueva"): canales 3, 4, 5 y 8 de AMSU-A en METOP-C, porque la vieja
# usa amsua_clparams.dat v47 (el 5, visto el 2026-12-08), y los visibles de METOP-B, porque perdió sus
# coeficientes en agosto; y los GeoTIFF visibles de los dos satélites, que la
# nueva divide entre el coseno del ángulo cenital solar. Se informan igual.
#
# /dataservice guarda unos 5 días: para cubrir una semana, correrlo dos veces.
# Los logs de stratus se reciclan cada 10 pasadas; los conserva
# referencia/metop/guardar_logs_metop.sh.
#
# Uso, en tahan (se vuelve a lanzar solo dentro del .sif de Polar2Grid, que es
# donde hay h5py y Satpy):
#   ./comparar_metop.py                        # todo lo que quede en los dos lados
#   ./comparar_metop.py --desde 20261204       # desde esa fecha (UTC)
#   ./comparar_metop.py --sin-avhrr            # sin lo más lento
#
# Salida: 0 se cumplen los criterios, 1 alguno no, 2 no se pudo comparar.
# ==============================================================================

import argparse
import collections
import glob
import os
import re
import sys

SIF = os.environ.get("P2G_CONTAINER", "/opt/containers/polar2grid_v3.2-mapdrawer.sif")
PYTHON_SIF = "/opt/polar2grid/libexec/python_runtime/bin/python3"
SATELITE = {"M01": "METOP-B", "M03": "METOP-C"}
TOLERANCIA_K = 0.05
# Diferencias explicadas: (satélite, instrumento) → canales o bandas
EXPLICADO = {
    ("M03", "amsua"): {3, 4, 5, 8},
    ("M01", "avhrr"): {"1", "2", "3a"},
}


def argumentos():
    p = argparse.ArgumentParser(description="Cadena METOP vieja contra la nueva")
    p.add_argument("--desde", default="00000000", metavar="AAAAMMDD",
                   help="primera fecha de observación, UTC")
    p.add_argument("--vieja", default="/dataservice/noaa-metop")
    p.add_argument("--nueva", default="/data/output/metop")
    p.add_argument("--logs-vieja", default="/datawork/tmp/logs_metop_vieja")
    p.add_argument("--logs-nueva", default="/var/log/lanot/polares/aapp")
    p.add_argument("--sin-avhrr", action="store_true")
    return p.parse_args()


def dentro_del_contenedor(args):
    """Se relanza en el .sif si este Python no trae h5py."""
    try:
        import h5py  # noqa: F401
        return
    except ImportError:
        pass
    if os.environ.get("COMPARAR_METOP_EN_SIF") or not os.path.exists(SIF):
        print(f"ERROR: sin h5py y sin {SIF}", file=sys.stderr)
        sys.exit(2)
    yo = os.path.realpath(__file__)
    orden = ["apptainer", "exec", "--pwd", "/tmp",
             "--env", "COMPARAR_METOP_EN_SIF=1,HDF5_USE_FILE_LOCKING=FALSE",
             "--bind", f"{os.path.dirname(yo)}:/guion:ro"]
    for ruta in sorted({args.vieja, args.nueva, args.logs_vieja, args.logs_nueva}):
        if os.path.isdir(ruta):
            orden += ["--bind", f"{os.path.realpath(ruta)}:{ruta}:ro"]
    orden += [SIF, PYTHON_SIF, f"/guion/{os.path.basename(yo)}"] + sys.argv[1:]
    sys.stdout.flush()
    os.execvp("apptainer", orden)


class Informe:
    def __init__(self):
        self.criterios = []

    def criterio(self, nombre, cumple, detalle):
        """cumple: True, False o None (no hubo con qué compararlo)."""
        self.criterios.append((nombre, cumple, detalle))

    def cerrar(self):
        marca = {True: "✅", False: "❌", None: "⚠ "}
        print("\n" + "=" * 78 + "\nCRITERIOS\n" + "=" * 78)
        for nombre, cumple, detalle in self.criterios:
            print(f"  {marca[cumple]} {nombre}: {detalle}")
        estados = [c for _, c, _ in self.criterios]
        if False in estados:
            print("\nNO se cumplen todos los criterios.")
            return 1
        if None in estados:
            print("\nLo comparado cumple, pero faltó comparar algo (⚠).")
            return 2
        print("\nSe cumplen todos los criterios.")
        return 0


# --- Índices ------------------------------------------------------------------
def pasadas(patron, desde):
    """{M03_20261202_1612: archivo}. Sin la órbita."""
    salida = {}
    for f in glob.glob(patron):
        m = re.search(r"_(M0[13]_(\d{8})_\d{4})", os.path.basename(f))
        if m and m.group(2) >= desde:
            salida[m.group(1)] = f
    return salida


def granulos(patron, desde):
    """{(M03, sello de inicio): archivo}. La vieja saca dos por gránulo en METOP-C."""
    salida = {}
    for f in sorted(glob.glob(patron)):
        m = re.search(r"_m(0[13])_s(\d{14})", os.path.basename(f))
        if m and m.group(2)[:8] >= desde:
            salida.setdefault(("M" + m.group(1), m.group(2)), f)
    return salida


# --- Logs ---------------------------------------------------------------------
def leer_log(ruta):
    with open(ruta, "rb") as f:
        return f.read().decode("utf-8", "replace")


def contadores(texto):
    i, j = texto.find("CADUReader report"), texto.find("MultiFileWriter report")
    return [x.strip() for x in texto[i:j].splitlines() if x.strip()] if 0 <= i < j else []


def level0(texto):
    return sorted(re.findall(
        r"/(\w{4})_HRP_00_(M0\d)_(\d+Z_\d+Z)_\S+ \((\d+) bytes\)\s+MDR count (\d+)", texto))


def comparar_logs(args, informe):
    print("\n--- Logs: decodificación y Level 0")
    nuevos = {}
    for f in sorted(glob.glob(f"{args.logs_nueva}/*_chain6-*.log")):
        texto = leer_log(f)
        for x in level0(texto):
            nuevos[x[0], x[1], x[2]] = texto   # gana la última corrida
    iguales, distintos, solos, sin_l0 = 0, [], [], []
    for f in sorted(glob.glob(f"{args.logs_vieja}/chain6-*.log")):
        texto = leer_log(f)
        l0 = level0(texto)
        nombre = os.path.basename(f)
        if not l0:
            # La vieja no llegó a Level 0: se dice, pero no cuenta contra la nueva.
            # La fecha es la de escritura, que guardar_logs_metop.sh pone en el nombre.
            m = re.search(r"_(\d{8})T\d{6}\.log$", nombre)
            if not m or m.group(1) >= args.desde:
                sin_l0.append(nombre)
            continue
        if l0[0][2][:8] < args.desde:
            continue
        otro = next((nuevos[x[:3]] for x in l0 if x[:3] in nuevos), None)
        if otro is None:
            solos.append(nombre)
        elif contadores(texto) == contadores(otro) and l0 == level0(otro):
            iguales += 1
        else:
            distintos.append(nombre)
    print(f"  {iguales} iguales, {len(distintos)} distintos, {len(solos)} sin pareja, "
          f"{len(sin_l0)} sin Level 0 en la vieja")
    for x in distintos:
        print(f"    distinto:   {x}")
    for x in solos:
        print(f"    sin pareja: {x}")
    for x in sin_l0:
        print(f"    la vieja no llegó a Level 0: {x}")
    if not iguales and not distintos:
        informe.criterio("Logs", None, f"ningún par; ¿están en {args.logs_vieja}?")
    else:
        informe.criterio("Logs", not distintos and not solos,
                         f"{iguales} pasadas con los mismos contadores y Level 0, "
                         f"{len(distintos)} distintas, {len(solos)} sin pareja")


# --- AMSU-A y MHS ---------------------------------------------------------------
def comparar_1c(args, informe, ins):
    import h5py
    import numpy as np
    vieja = pasadas(f"{args.vieja}/{ins}/level1/{ins}l1c_*.h5", args.desde)
    nueva = pasadas(f"{args.nueva}/level1/{ins}/{ins}l1c_*.h5", args.desde)
    comunes = sorted(set(vieja) & set(nueva))
    print(f"\n--- {ins.upper()} 1C: {len(comunes)} pasadas en las dos")
    malos = []
    for sat in SATELITE:
        a, b = [], []
        for k in (x for x in comunes if x.startswith(sat)):
            with h5py.File(vieja[k], "r") as x, h5py.File(nueva[k], "r") as y:
                p = x["Data/btemps"][...].astype("f8") * 0.01
                q = y["Data/btemps"][...].astype("f8") * 0.01
            if p.shape != q.shape:
                malos.append(f"{k} forma {p.shape}≠{q.shape}")
                continue
            a.append(p.reshape(-1, p.shape[-1]))
            b.append(q.reshape(-1, q.shape[-1]))
        if not a:
            continue
        a, b = np.concatenate(a), np.concatenate(b)
        ok_a, ok_b = (a > 50) & (a < 400), (b > 50) & (b < 400)
        explicados = EXPLICADO.get((sat, ins), set())
        for c in range(a.shape[1]):
            los_dos = ok_a[:, c] & ok_b[:, c]
            dif = float(abs(a[los_dos, c] - b[los_dos, c]).max()) if los_dos.any() else 0.0
            va, vb = 100 * ok_a[:, c].mean(), 100 * ok_b[:, c].mean()
            # Mal: difieren, o la nueva pierde datos que la vieja tiene
            mal = dif > TOLERANCIA_K or vb < va - 0.5
            if mal and (c + 1) not in explicados:
                malos.append(f"{SATELITE[sat]} canal {c + 1}")
            if mal or abs(va - vb) > 0.5 or not (ok_a[:, c].any() and ok_b[:, c].any()):
                nota = " (explicado)" if (c + 1) in explicados else ""
                print(f"  {SATELITE[sat]} canal {c + 1:2}: válidos vieja {va:5.1f} %, "
                      f"nueva {vb:5.1f} %; |dif| máx {dif:.2f} K{nota}")
    if comunes:
        informe.criterio(ins.upper(), not malos, ", ".join(malos) or
                         f"{len(comunes)} pasadas, ≤ {TOLERANCIA_K} K fuera de lo explicado")
    else:
        informe.criterio(ins.upper(), None, "ninguna pasada común")


# --- AVHRR --------------------------------------------------------------------
def comparar_avhrr(args, informe):
    import logging
    import warnings
    import numpy as np
    from satpy import Scene
    warnings.filterwarnings("ignore")
    logging.disable(logging.CRITICAL)
    vieja = pasadas(f"{args.vieja}/avhrr/level1/hrpt_*.l1b", args.desde)
    nueva = pasadas(f"{args.nueva}/level1/avhrr/hrpt_*.l1b", args.desde)
    comunes = sorted(set(vieja) & set(nueva))
    print(f"\n--- AVHRR 1B: {len(comunes)} pasadas en las dos")
    res, malos = collections.defaultdict(list), []
    for k in comunes:
        esc = [Scene(reader="avhrr_l1b_aapp", filenames=[f]) for f in (vieja[k], nueva[k])]
        for banda in ("1", "2", "3a", "3b", "4", "5"):
            datos = []
            for e in esc:
                try:
                    e.load([banda])
                    datos.append(e[banda].values)
                except KeyError:     # 3a de día, 3b de noche
                    datos.append(None)
            p, q = datos
            if p is None and q is None:
                continue
            if p is None or q is None or p.shape != q.shape:
                malos.append(f"{k} banda {banda}: no está igual en las dos")
                continue
            fp, fq = np.isfinite(p), np.isfinite(q)
            if not fp.any() and not fq.any():
                continue
            iguales = 100 * np.mean((p == q) | (~fp & ~fq))
            m = fp & fq & (p > 1)
            res[k[:3], banda].append((iguales, np.median(q[m] / p[m]) if m.any() else np.nan))
    for (sat, banda), filas in sorted(res.items()):
        filas = np.array(filas)
        explicado = banda in EXPLICADO.get((sat, "avhrr"), set())
        print(f"  {SATELITE[sat]} banda {banda:2}: {len(filas):2} pasadas, píxeles iguales "
              f"≥ {filas[:, 0].min():.2f} %, nueva/vieja ×{np.nanmedian(filas[:, 1]):.3f}"
              f"{' (explicado)' if explicado else ''}")
        if filas[:, 0].min() < 99.9 and not explicado:
            malos.append(f"{SATELITE[sat]} banda {banda}")
    if res:
        informe.criterio("AVHRR", not malos, ", ".join(malos) or
                         f"{len(comunes)} pasadas, idénticas fuera de lo explicado")
    else:
        informe.criterio("AVHRR", None, "ninguna pasada común")


def comparar_geotiff(args, informe):
    import numpy as np
    import rasterio
    vieja = {os.path.basename(f): f for f in
             glob.glob(f"{args.vieja}/avhrr/level1/metop[bc]_avhrr_band*.tif")}
    nueva = {os.path.basename(f): f for f in
             glob.glob(f"{args.nueva}/geotiff/avhrr/metop[bc]_avhrr_band*.tif")}
    comunes = sorted(k for k in set(vieja) & set(nueva)
                     if re.search(r"_(\d{8})_\d{6}_", k).group(1) >= args.desde)
    print(f"\n--- AVHRR GeoTIFF: {len(comunes)} archivos en las dos (p5 / p50 / p95)")
    res, malos = collections.defaultdict(list), []
    for k in comunes:
        fila = []
        for f in (vieja[k], nueva[k]):
            with rasterio.open(f) as d:
                x = d.read(1)[::2, ::2]
            x = x[np.isfinite(x) & (x != 0)]
            fila.append(np.percentile(x, [5, 50, 95]) if x.size else np.full(3, np.nan))
        res[tuple(re.match(r"(metop.)_avhrr_(band\w+?)_", k).groups())].append(fila)
    for (sat, banda), filas in sorted(res.items()):
        filas = np.array(filas)                       # pasada, cadena, percentil
        if np.isnan(filas).all():
            continue
        dif = np.nanmax(abs(filas[:, 1] - filas[:, 0]))
        v, n = np.nanmedian(filas, axis=0)
        visible = banda in ("band1", "band2", "band3a")
        print(f"  {sat} {banda:6}: {len(filas):2} pasadas, vieja "
              f"{' / '.join('%.1f' % x for x in v)}, nueva {' / '.join('%.1f' % x for x in n)}, "
              f"dif. máx {dif:.2f}{' (explicado: ángulo solar)' if visible else ' K'}")
        if not visible and not dif <= 0.3:
            malos.append(f"{sat} {banda} ({dif:.2f} K)")
    if comunes:
        informe.criterio("GeoTIFF", not malos, ", ".join(malos) or
                         f"{len(comunes)} de AVHRR, infrarrojos iguales; los visibles, explicado")
    else:
        informe.criterio("GeoTIFF", None, "ninguno común")


# --- Sondeos ------------------------------------------------------------------
def comparar_sondeos(args, informe):
    import h5py
    vieja = granulos(f"{args.vieja}/nucaps/level2/NUCAPS-EDR_*.nc", args.desde)
    nueva = granulos(f"{args.nueva}/level2/sounder/NUCAPS-EDR_*.nc", args.desde)
    comunes = sorted(set(vieja) & set(nueva))
    print(f"\n--- Sondeos NUCAPS-EDR: {len(comunes)} gránulos en las dos")
    malos = []
    for sat in SATELITE:
        total, ok = 0, [0, 0]
        for k in (x for x in comunes if x[0] == sat):
            for i, f in enumerate((vieja[k], nueva[k])):
                with h5py.File(f, "r") as h:
                    q = h["Quality_Flag"][...].ravel()
                ok[i] += int((q == 0).sum())
            total += q.size
        if total:
            print(f"  {SATELITE[sat]}: FOR aceptados, vieja {ok[0]}, nueva {ok[1]}, de {total}")
            if ok[1] < ok[0]:
                malos.append(f"{SATELITE[sat]} acepta menos ({ok[1]} < {ok[0]})")
    if comunes:
        informe.criterio("Sondeos", not malos, ", ".join(malos) or
                         f"{len(comunes)} gránulos; la nueva acepta al menos los mismos")
    else:
        informe.criterio("Sondeos", None, "ningún gránulo común")


# --- Cobertura ------------------------------------------------------------------
def comparar_cobertura(args, informe):
    print("\n--- Cobertura: lo que tiene una y no la otra")
    pares = {
        "AMSU-A": ("amsua/level1/amsual1b_*.l1b", "level1/amsua/amsual1b_*.l1b"),
        "MHS": ("mhs/level1/mhsl1b_*.l1b", "level1/mhs/mhsl1b_*.l1b"),
        "AVHRR": ("avhrr/level1/hrpt_*.l1b", "level1/avhrr/hrpt_*.l1b"),
        "IASI": ("iasi/level1/iasil1c_*.l1c", "level1/iasi/iasil1c_*.l1c"),
    }
    faltan, total = [], 0
    filas = [(n, pasadas(f"{args.vieja}/{v}", args.desde),
              pasadas(f"{args.nueva}/{m}", args.desde)) for n, (v, m) in pares.items()]
    filas.append(("Sondeos",
                  granulos(f"{args.vieja}/nucaps/level2/NUCAPS-EDR_*.nc", args.desde),
                  granulos(f"{args.nueva}/level2/sounder/NUCAPS-EDR_*.nc", args.desde)))
    for nombre, v, n in filas:
        total += len(v)
        # La nueva guarda más días: lo anterior a la primera de la vieja no es un hueco
        hora = (lambda k: k[1]) if nombre == "Sondeos" else (lambda k: k[4:])
        inicio = min(map(hora, v)) if v else "9"
        solo_v = sorted(set(v) - set(n))
        solo_n = sorted(k for k in set(n) - set(v) if hora(k) >= inicio)
        print(f"  {nombre:8} vieja {len(v):3}; solo en la vieja {len(solo_v)}, "
              f"solo en la nueva {len(solo_n)}")
        for titulo, lista in (("solo vieja", solo_v), ("solo nueva", solo_n)):
            for k in lista:
                print(f"      {titulo}: {k if isinstance(k, str) else ' '.join(k)}")
        faltan += [f"{nombre} {k if isinstance(k, str) else ' '.join(k)}" for k in solo_v]
    fallidos = sorted(glob.glob(f"{args.nueva}/state/aapp/*.fallido"))
    fallidos = [os.path.basename(f)[:-8] for f in fallidos]
    fallidos = [f for f in fallidos if f.rsplit("_", 1)[-1][:8] >= args.desde]
    print(f"  Crudos en .fallido en la nueva: {', '.join(fallidos) or 'ninguno'}")
    if total:
        informe.criterio("Cobertura", not faltan, "le falta a la nueva: " + ", ".join(faltan)
                         if faltan else "la nueva tiene todo lo que sacó la vieja")
    else:
        informe.criterio("Cobertura", None, f"nada en {args.vieja}")


def main():
    args = argumentos()
    dentro_del_contenedor(args)
    print(f"METOP: vieja {args.vieja} ÷ nueva {args.nueva}"
          + (f", desde {args.desde}" if args.desde != "00000000" else ""))
    informe = Informe()
    comparar_cobertura(args, informe)
    comparar_logs(args, informe)
    comparar_1c(args, informe, "amsua")
    comparar_1c(args, informe, "mhs")
    if not args.sin_avhrr:
        comparar_avhrr(args, informe)
        comparar_geotiff(args, informe)
    comparar_sondeos(args, informe)
    sys.exit(informe.cerrar())


if __name__ == "__main__":
    main()
