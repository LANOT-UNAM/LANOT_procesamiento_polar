#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Rellena hacia atrás el registro de la cadena a partir de los logs de cadena/.

El registro (scripts/registro.sh, estado "2026-12-15") lo escriben los propios
scripts desde que se desplegó. Lo de antes solo está en los logs, y este script
lo pasa a las mismas tablas, un archivo por tabla y por día UTC:

  recepcion  de AAAAMMDD_recibe.log (desde el 2026-09-22, horas en UTC)
  pasadas    del log de cada corrida de procesar_pasada.sh (el RESUMEN) y de
  etapas     procesar_metop.sh (su línea final); sus horas son locales, del
             sello del nombre y de los corchetes, y se pasan a UTC

Lo que los logs no traen queda en "-": el tamaño del crudo, la hora de inicio y
fin de cada etapa (solo hay duración, y solo de las que salieron ok) y los
productos de METOP. Una corrida sin RESUMEN —abortó, o la mataron— sale como
"abortada", con sus etapas tomadas de las líneas "······ etapa (código N)" y
estado "sin_resumen" las que terminaron en 0, porque sin el resumen no se
distingue "ok" de "ya estaba". Su fin es la hora de modificación del log.

Nunca toca un día que ya tenga archivo: puede ser del registro en vivo, que
manda. Los que escribe los anota en .rellenado, en el mismo directorio, y con
--forzar reescribe esos y solo esos (para volver a correrlo si se corrige el
parser). No escribe el día de hoy ni los posteriores a --hasta.

A cada archivo le pone de mtime el último segundo de su día, para que
archivar.sh (que archiva por día de mtime) lo guarde en su día. Para mandar a
/depot lo ya rellenado: archivar.sh --solo registro --desde 2026-08-01.

Uso:
  rellenar_registro.py [--logs DIR] [--salida DIR] [--hasta AAAA-MM-DD]
                       [--verificar] [--forzar]

  --verificar  no escribe: dice qué días y cuántas filas escribiría.

Solo biblioteca estándar: corre en tahan con el python3 del sistema.
"""

import argparse
import collections
import datetime as dt
import os
import re
import sys
from zoneinfo import ZoneInfo

AQUI = os.path.dirname(os.path.abspath(__file__))
ZONA = ZoneInfo("America/Mexico_City")   # la de los sellos de los logs, en tahan
UTC = dt.timezone.utc

ESTADOS = {"ok": "ok", "fallo": "fallo", "pospuesto": "pospuesto",
           "sin datos": "sin_datos", "ya estaba": "ya_estaba", "dry-run": "dry-run"}
FILA_RESUMEN = re.compile(
    r"^  (\S+) +(ok|fallo|pospuesto|sin datos|ya estaba|dry-run) +"
    r"(-|(?:\d+h )?(?:\d+m )?\d+s) +(.*)$")
TITULO = re.compile(r"RESUMEN \| pasada (\S+) \| (\d+)m (\d+)s")
COSECHA = re.compile(r"^······ (\S+) \(código (\d+)\) ······")
SELLO = re.compile(r"^(\d{8})_(\d{6})_(.+)\.log$")
LLEGADA = re.compile(r"_(\d{8})T(\d{6})$")


def columnas():
    """Las columnas de cada tabla, de REGISTRO_COLUMNAS en registro.sh."""
    texto = open(os.path.join(AQUI, "registro.sh"), encoding="utf-8").read()
    cols = dict(re.findall(r'^\s*\[(\w+)\]="([^"]+)"', texto, re.M))
    for t in ("recepcion", "pasadas", "etapas"):
        if t not in cols:
            sys.exit(f"ERROR: registro.sh no declara la tabla {t}")
    return {t: c.split() for t, c in cols.items()}


def iso(t):
    return t.astimezone(UTC).strftime("%Y-%m-%dT%H:%M:%SZ") if t else "-"


def local(fecha, hora):
    """AAAAMMDD, HHMMSS en hora de tahan → datetime con zona."""
    return dt.datetime.strptime(fecha + hora, "%Y%m%d%H%M%S").replace(tzinfo=ZONA)


def compacta(v):
    """AAAAMMDDHHMMSS (UTC) → ISO."""
    if not v or not re.match(r"^\d{14}", v):
        return "-"
    return f"{v[0:4]}-{v[4:6]}-{v[6:8]}T{v[8:10]}:{v[10:12]}:{v[12:14]}Z"


def segundos(d):
    """'1h 2m 3s', '8m 9s', '45s' → '3723', '489', '45'; '-' → '-'."""
    if d == "-":
        return "-"
    total = 0
    for n, u in re.findall(r"(\d+)([hms])", d):
        total += int(n) * {"h": 3600, "m": 60, "s": 1}[u]
    return str(total)


def satelite(codigo):
    return {"j01": "NOAA-20", "j02": "NOAA-21", "npp": "NPP",
            "M01": "METOP-B", "M03": "METOP-C"}.get(codigo, codigo or "-")


def sensor_sdr(etapa):
    """sdr_<RDR> → sdr_<sensor>, como clave_sensor de procesar_pasada.sh."""
    if not etapa.startswith("sdr_"):
        return etapa
    for patron, s in (("RVIIRS", "viirs"), ("RVIRS", "viirs"), ("RATMS", "atms"),
                      ("RCRIS", "cris"), ("ROTCS", "omps_nm"), ("RONPS", "omps_np")):
        if patron in etapa:
            return "sdr_" + s
    return etapa


def mtime(ruta):
    return dt.datetime.fromtimestamp(os.path.getmtime(ruta), tz=UTC)


# ------------------------------------------------------------------ recepción

def leer_recibe(ruta):
    filas = []
    actual = None
    for linea in open(ruta, encoding="utf-8", errors="replace"):
        m = re.match(r"^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d) UTC\] (.*)$", linea.rstrip("\n"))
        if not m:
            continue
        t = dt.datetime.strptime(m.group(1), "%Y-%m-%d %H:%M:%S").replace(tzinfo=UTC)
        texto = m.group(2)
        if texto.startswith("RECIBIDO: "):
            crudo = texto[len("RECIBIDO: "):].strip()
            c = re.match(r"^chain(\d+)-", crudo)
            actual = {"t": t, "crudo": crudo, "cadena": c.group(1) if c else "-",
                      "satelite": "-", "rama": "-", "destino": "-"}
            filas.append(actual)
        elif actual and texto.startswith("SATÉLITE: "):
            sat, _, resto = texto[len("SATÉLITE: "):].partition(" -> ")
            actual["satelite"] = sat.strip()
            if resto.startswith("procesar_pasada.sh"):
                actual["rama"], actual["destino"] = "jpss", "procesar_pasada.sh"
            elif resto.startswith("procesar_metop.sh"):
                actual["rama"], actual["destino"] = "metop", "procesar_metop.sh"
            else:
                actual["rama"], actual["destino"] = "-", "no es de esta cadena"
        elif actual and texto.startswith("AVISO:") and "no está en" in texto:
            actual.update(satelite="?", rama="?", destino="sin fila en cadenas.tsv")
        elif texto.startswith("ERROR: Archivo no encontrado"):
            filas.append({"t": t, "crudo": os.path.basename(texto.split(":", 2)[-1].strip()),
                          "cadena": "-", "satelite": "-", "rama": "-",
                          "destino": "no encontrado"})
    return [(f["t"], [f["crudo"], "-", "-", f["cadena"], f["satelite"], f["rama"], f["destino"]])
            for f in filas]


# ------------------------------------------------------------------ JPSS

def leer_jpss(ruta, sello_t):
    lineas = open(ruta, encoding="utf-8", errors="replace").read().splitlines()
    if any("MODO DRY-RUN" in l for l in lineas):
        return None
    entrada = clave = v_ini = v_fin = "-"
    llegada = None
    total = None
    filas = []
    cosechas = []
    en_resumen = False
    for l in lineas:
        if l.startswith("  Entrada:  "):
            e = l[len("  Entrada:  "):].strip()
            m = re.match(r"^\(pasada (.+)\)$", e)
            if m:
                entrada = "--clave " + m.group(1)
            else:
                entrada = os.path.basename(e)
                m = LLEGADA.search(entrada)
                if m:
                    llegada = dt.datetime.strptime(m.group(1) + m.group(2),
                                                   "%Y%m%d%H%M%S").replace(tzinfo=UTC)
        elif l.startswith("  Pasada:      "):
            clave = l.split()[-1]
        elif l.startswith("  Ventana:     "):
            p = l.split()
            v_ini, v_fin = p[1], p[-1]
        m = TITULO.search(l)
        if m:
            clave = m.group(1)
            total = int(m.group(2)) * 60 + int(m.group(3))
            en_resumen = True
            continue
        m = COSECHA.match(l)
        if m:
            cosechas.append((m.group(1), int(m.group(2))))
        if en_resumen:
            m = FILA_RESUMEN.match(l)
            if m:
                filas.append(m.groups())

    if total is not None:
        fin = sello_t + dt.timedelta(seconds=total)
        resumen = True
    else:
        fin = mtime(ruta)
        total = int((fin - sello_t).total_seconds())
        resumen = False
    sat = satelite(clave.split("_")[0]) if clave != "-" else "-"

    etapas = []
    cuenta = collections.Counter()
    if resumen:
        for etapa, estado, dur, prod in filas:
            # La columna se llena con '-' cuando no hay dato (printf "${x:--}")
            # y queda así ya cuando se parte en campos.
            e = ESTADOS[estado]
            codigo = "75" if e == "pospuesto" else "0"
            m = re.match(r"^código (\d+)$", prod)
            if e == "fallo" and m:
                codigo = m.group(1)
            cuenta[e] += 1
            etapas.append([sensor_sdr(etapa), e, codigo, "-", "-", segundos(dur), prod or "-"])
    else:
        for etapa, codigo in cosechas:
            e = "pospuesto" if codigo == 75 else ("fallo" if codigo else "sin_resumen")
            cuenta[e] += 1
            etapas.append([sensor_sdr(etapa), e, str(codigo), "-", "-", "-", "-"])

    if not resumen:
        resultado = "abortada"
    elif cuenta["fallo"] == 0 and cuenta["pospuesto"] == 0:
        resultado = "completa"
    elif cuenta["fallo"] == 0:
        resultado = "pospuesta"
    elif cuenta["ok"] or cuenta["ya_estaba"]:
        resultado = "parcial"
    else:
        resultado = "fallida"

    log = "/var/log/lanot/polares/cadena/" + os.path.basename(ruta)
    pasada = ["jpss", clave, sat, entrada, compacta(v_ini), compacta(v_fin), iso(llegada),
              iso(sello_t), iso(fin), str(total), str(len(etapas)), str(cuenta["ok"]),
              str(cuenta["fallo"]), str(cuenta["pospuesto"]), str(cuenta["sin_datos"]),
              str(cuenta["ya_estaba"]), resultado, log]
    return fin, pasada, [["jpss", clave, sat] + e + [log] for e in etapas]


# ------------------------------------------------------------------ METOP

def estado_metop(texto):
    """'ok', 'FALLÓ (código 1)', 'pospuesto (…)', 'ok, render FALLÓ (código 2)',
    'ok, pero sin IMG…', 'sin hrpt…' → [(sufijo, estado, código)]: la etapa y, si
    el texto lo dice, su render."""
    m = re.search(r"código (\d+)", texto)
    c = m.group(1) if m else "-"
    if texto.startswith("ok, render FALLÓ"):
        return [("", "ok", "0"), ("render", "fallo", c)]
    if texto.startswith("ok, pero sin IMG"):
        return [("", "ok", "0"), ("render", "sin_datos", "-")]
    if texto.startswith("ok"):
        return [("", "ok", "0"), ("render", "ok", "0")]
    if texto.startswith("FALLÓ"):
        return [("", "fallo", c)]
    if texto.startswith("pospuesto"):
        return [("", "pospuesto", "75")]
    return [("", "sin_datos", "-")]


def leer_metop(ruta, sello_t, base):
    texto = open(ruta, encoding="utf-8", errors="replace").read()
    sat, ini_obs = "METOP", "-"
    m = re.search(r"hrpt_(M0[13])_(\d{8})_(\d{4})", texto)
    if m:
        sat = satelite(m.group(1))
        ini_obs = compacta(m.group(2) + m.group(3) + "00")
    llegada = None
    m = LLEGADA.search(base)
    if m:
        llegada = dt.datetime.strptime(m.group(1) + m.group(2), "%Y%m%d%H%M%S").replace(tzinfo=UTC)

    etapas = []
    m = re.search(r"^\[([\d -:]+)\] === \S+: (Level 1 ok · .*) · (\d+) s ===$", texto, re.M)
    if m:
        fin = dt.datetime.strptime(m.group(1), "%Y-%m-%d %H:%M:%S").replace(tzinfo=ZONA)
        total = int(m.group(3))
        etapas.append(["l1", "ok", "0"])
        for parte in m.group(2).split(" · ")[1:]:
            nombre, _, estado = parte.partition(" ")
            etapa = {"AVHRR": "avhrr", "sondeos": "heap", "MiRS": "mirs"}.get(nombre, nombre.lower())
            for sufijo, e, c in estado_metop(estado):
                if sufijo == "render":
                    if etapa == "avhrr":
                        continue
                    etapas.append(["p2g_" + etapa, e, c])
                else:
                    etapas.append([etapa, e, c])
        resultado_forzado = None
    else:
        m = re.search(r"Level 1 sin marcador \(código (\d+)\)", texto)
        fin = mtime(ruta)
        total = int((fin - sello_t).total_seconds())
        if m:
            c = m.group(1)
            etapas.append(["l1", "pospuesto" if c == "75" else "fallo", c])
            resultado_forzado = None
        else:
            resultado_forzado = "abortada"

    cuenta = collections.Counter(e[1] for e in etapas)
    if resultado_forzado:
        resultado = resultado_forzado
    elif cuenta["fallo"] == 0 and cuenta["pospuesto"] == 0:
        resultado = "completa"
    elif cuenta["fallo"] == 0:
        resultado = "pospuesta"
    elif cuenta["ok"]:
        resultado = "parcial"
    else:
        resultado = "fallida"

    log = "/var/log/lanot/polares/cadena/" + os.path.basename(ruta)
    pasada = ["metop", base, sat, base, ini_obs, "-", iso(llegada), iso(sello_t), iso(fin),
              str(total), str(len(etapas)), str(cuenta["ok"]), str(cuenta["fallo"]),
              str(cuenta["pospuesto"]), str(cuenta["sin_datos"]), "0", resultado, log]
    return fin, pasada, [["metop", base, sat, e, est, c, "-", "-", "-", "-", log]
                         for e, est, c in etapas]


# ------------------------------------------------------------------ principal

def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--logs", default="/var/log/lanot/polares/cadena")
    ap.add_argument("--salida", default=os.environ.get("REGISTRO_DIR", "/data/registro/polares"))
    ap.add_argument("--hasta", help="último día UTC a escribir (def. ayer)")
    ap.add_argument("--verificar", action="store_true")
    ap.add_argument("--forzar", action="store_true")
    a = ap.parse_args()

    cols = columnas()
    hoy = dt.datetime.now(UTC).date()
    hasta = dt.date.fromisoformat(a.hasta) if a.hasta else hoy - dt.timedelta(days=1)
    if hasta >= hoy:
        sys.exit(f"ERROR: --hasta {hasta}: el día de hoy ({hoy}) todavía no está cerrado")

    # tabla → día → [(registrado, fila)]
    datos = collections.defaultdict(lambda: collections.defaultdict(list))
    leidos = collections.Counter()

    for nombre in sorted(os.listdir(a.logs)):
        ruta = os.path.join(a.logs, nombre)
        if re.match(r"^\d{8}_recibe\.log$", nombre):
            for t, fila in leer_recibe(ruta):
                datos["recepcion"][t.date()].append((t, fila))
            leidos["recibe"] += 1
            continue
        m = SELLO.match(nombre)
        if not m:
            continue
        sello_t = local(m.group(1), m.group(2))
        resto = m.group(3)
        if resto.startswith("metop_"):
            r = leer_metop(ruta, sello_t, resto[len("metop_"):])
            leidos["metop"] += 1
        else:
            r = leer_jpss(ruta, sello_t)
            leidos["jpss"] += 1
        if r is None:
            leidos["dry-run"] += 1
            continue
        fin, pasada, etapas = r
        dia = fin.astimezone(UTC).date()
        datos["pasadas"][dia].append((fin, pasada))
        for e in etapas:
            datos["etapas"][dia].append((fin, e))

    print(f"Logs leídos: {leidos['jpss']} de JPSS, {leidos['metop']} de METOP, "
          f"{leidos['recibe']} de recibe ({leidos['dry-run']} dry-run, omitidos)")

    lista = os.path.join(a.salida, ".rellenado")
    rellenados = set()
    if os.path.exists(lista):
        rellenados = set(open(lista, encoding="utf-8").read().split())

    escritos = saltados = 0
    for tabla in ("recepcion", "pasadas", "etapas"):
        for dia in sorted(datos[tabla]):
            if dia > hasta:
                continue
            filas = sorted(datos[tabla][dia], key=lambda x: x[0])
            ruta = os.path.join(a.salida, f"{tabla}_{dia:%Y%m%d}.tsv")
            if os.path.exists(ruta) and not (a.forzar and os.path.basename(ruta) in rellenados):
                print(f"  ○ {os.path.basename(ruta)}: ya existe, no se toca")
                saltados += 1
                continue
            escritos += 1
            if a.verificar:
                print(f"  [verificar] {os.path.basename(ruta)}: {len(filas)} filas")
                continue
            os.makedirs(a.salida, exist_ok=True)
            tmp = ruta + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                f.write("\t".join(cols[tabla]) + "\n")
                for t, fila in filas:
                    if len(fila) != len(cols[tabla]) - 1:
                        sys.exit(f"ERROR interno: {tabla} con {len(fila)} campos: {fila}")
                    f.write("\t".join([iso(t)] + [c.replace("\t", " ") or "-" for c in fila]) + "\n")
            os.replace(tmp, ruta)
            if os.path.basename(ruta) not in rellenados:
                rellenados.add(os.path.basename(ruta))
                with open(lista, "a", encoding="utf-8") as f:
                    f.write(os.path.basename(ruta) + "\n")
            fin_dia = dt.datetime.combine(dia, dt.time(23, 59, 59), tzinfo=UTC).timestamp()
            os.utime(ruta, (fin_dia, fin_dia))
    accion = "escribiría" if a.verificar else "escritos"
    print(f"Archivos {accion}: {escritos}; ya existían: {saltados}")


if __name__ == "__main__":
    main()
