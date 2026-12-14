# Parches

Dos familias: los del Satpy del bundle de Polar2Grid y el del metopizer de la
rama METOP.

## Metopizer 3.57: `metopizer-3.57_rs_decode_return.patch`

A `rs_decode()` (`src/rs.cpp`) le falta el `return`. Con gcc 8 o más nuevo,
`cadu_to_ccsds` truena en el primer CADU (SIGILL con `-O0`, SIGSEGV con `-O2`);
el gcc 6 de stratus lo dejaba pasar. Es una línea y no cambia nada más: con el
parche, `-std=c++14 -O2` y la libfec de abajo, `cadu_to_ccsds` separa los 12
instrumentos de un crudo real de METOP-C en 13 s. Lo aplica el `%post` de la
receta de AAPP con `patch -p1`. Hay que reportarlo a EUMETSAT, y quitarlo cuando
salga una versión corregida.

**libfec**: el metopizer la carga en tiempo de ejecución con
`dlopen("libfec.so")`, así que no aparece en `ldd` ni al compilar. Sin ella,
`cadu_to_ccsds` sale con 255 y "Cannot open Reed-Solomon library libfec". No
hay paquete en Rocky (BaseOS, AppStream, CRB, EPEL ni ELRepo). Se usa
`github.com/quiet/libfec` fijado en `9750ca0a6d0a`, compilado **con CMake** y
`-DBUILD_SHARED_LIBS=ON`, que en x86_64 usa solo C portable. Su `rstest` pasa.
Hace falta el `libfec.so` sin versión en la ruta de bibliotecas.

# Parches al Satpy del bundle de Polar2Grid

El bundle de Polar2Grid trae su propio runtime de Python con **Satpy congelado
dentro**: 0.59.1.dev110 en la 3.2 (Python 3.11) y 0.60.1.dev498 en la 3.3
(Python 3.13). Nada de lo que se arregle aguas arriba nos llega hasta el bundle
siguiente, así que lo que necesitamos lo aplicamos aquí.

`aplicar_parches_satpy.py` lleva la lista, y cada entrada explica **por qué**
existe. Lo ejecuta el `%post` de `polar2grid_v3.{2,3}-mapdrawer.def` con el
intérprete del propio bundle, y el `%test` lo vuelve a llamar con `--verificar`:
una sola lista, imposible de desincronizar.

## Cómo probarlos sin compilar nada

En bucéfalo están los bundles extraídos en `/data/cspp/polar2grid_v_3_{2,3}/`, con la
**suite de tests de Satpy** incluida — y los del lector `nucaps` son
`unittest.TestCase` puro, así que corren con el intérprete del bundle sin
pytest… salvo `test_netcdf_utils`, que sí lo importa. La receta completa:

```bash
S=/tmp/pruebas                 # donde sea
B=/data/cspp/polar2grid_v_3_3   # o polar2grid_v_3_2
SP=$(echo $B/libexec/python_runtime/lib/python3.*/site-packages)
PY=$B/libexec/python_runtime/bin/python

# pytest aparte, sin tocar el bundle
$PY -m pip install --quiet --target="$S/pylibs" pytest

# copia del árbol con symlinks, para poder sustituir solo lo que se parchea
cp -rs "$SP/satpy" "$S/arbol/satpy"
for f in satpy/readers/nucaps.py satpy/etc/readers/nucaps.yaml; do
    rm -f "$S/arbol/$f"; cp "$SP/$f" "$S/arbol/$f"
done

python3 aplicar_parches_satpy.py "$S/arbol"

# OJO: satpy resuelve su etc/ con realpath, así que con symlinks acabaría
# leyendo el YAML del bundle. Hay que apuntarlo con SATPY_CONFIG_PATH.
mkdir -p "$S/cfg/readers" && cp "$S/arbol/satpy/etc/readers/nucaps.yaml" "$S/cfg/readers/"

SATPY_CONFIG_PATH=$S/cfg PYTHONPATH=$S/arbol:$S/pylibs \
    $PY -m unittest satpy.tests.reader_tests.test_nucaps
```

## Qué hacer con cada parche

Los dos primeros son **pytroll/satpy#3450**, ya mergeado aguas arriba y
**incluido en la 3.3**, donde salen "ya aplicado" (comprobado el 2026-12-14). Se
quitan de la lista cuando se retire la receta de la 3.2, que todavía los necesita.

Los cinco restantes **siguen haciendo falta en la 3.3**: aplican limpio sobre su
`nucaps.py` y la suite `test_nucaps` de la 3.3 pasa con ellos (22 de 22). Los cinco
—`column_index`, `extra_fill_values`, la precedencia de
`units` y las dos entradas del YAML— son **nuestros y están sin proponer**.
Deberían ir como PR a `pytroll/satpy`: el lector no tiene mantenedor activo y
davidh pidió expresamente que reportáramos lo que encontrásemos.
