# Aviso a CENAPRED: cambio de carpetas en el FTP

Borrador del 2026-12-09, sin enviar. Falta poner la fecha de apagado de la rama JPSS vieja en
lugar de [fecha]. Rutas comprobadas ese día en darwin contra `~lanotadm/ftplogs/202611.csv`
(lo que baja CENAPRED, `132.248.15.84`) y contra `/dataservice` (lo publicado por la nueva).
Al enviarlo, dejar aquí el texto tal como salió y anotar fecha y destinatario.

---

**Asunto:** Cambio de carpetas en el FTP de satélites polares del LANOT (AVHRR de METOP y SST de NOAA-20)

Estimados colegas:

Les escribimos porque vemos que descargan con regularidad del FTP del LANOT los productos AVHRR
de METOP y la temperatura superficial del mar (ACSPO) de NOAA-20. Estamos terminando de pasar el
procesamiento de satélites polares a un sistema nuevo, y eso cambia las carpetas de donde se
bajan. El servidor y el usuario siguen siendo los mismos.

**1. AVHRR de METOP-B y METOP-C: desde hoy, 9 de diciembre**

| Antes | Ahora |
| --- | --- |
| `/dataservice/noaa-metop/avhrr/level1/` | `/dataservice/metop/level1/avhrr/` |
| `/dataservice/noaa-metop/avhrr/vistas/` | `/dataservice/metop/vistas/avhrr/` (imágenes JPG) |

- Los nombres de los archivos no cambian (`hrpt_*.l1b`, `*.l1b.h5`, `metop*_avhrr_*.tif`). Los
  GeoTIFF ahora están junto al 1B, en `level1/avhrr`. En `vistas` quedan imágenes JPG para
  consulta visual.
- La carpeta `noaa-metop` deja de recibir datos hoy y se vacía sola en unos cinco días.
- **Cambian los valores de los canales visibles (1, 2 y 3a):**
  - En el 1B de METOP-B, los visibles del sistema anterior estaban sin la calibración vigente
    desde el 21 de agosto. Los nuevos son mayores: ×1.04, ×1.20 y ×1.37 en las bandas 1, 2 y 3a.
  - En los GeoTIFF de los dos satélites, los visibles ahora están corregidos por el ángulo
    cenital solar. Es decir, son reflectancia y no albedo, igual que los de VIIRS. Pueden
    compararse entre pasadas de distinta hora, pero son más altos que antes, típicamente entre
    1.7 y 2 veces. Además pueden pasar de 100 en nubes brillantes con el sol bajo. Si usan
    umbrales fijos calibrados con los GeoTIFF anteriores, habrá que ajustarlos.
  - Los canales infrarrojos (3b, 4 y 5) no cambian.

**2. SST de NOAA-20 (ACSPO): a partir del [fecha]**

| Antes | Ahora |
| --- | --- |
| `/dataservice/npp-jpss1/viirs/level2/acspo/` | `/dataservice/jpss/level2/acspo/` |
| `/dataservice/npp-jpss1/viirs/vistas/acspo/` | `/dataservice/jpss/vistas/acspo/` (imágenes JPG) |

- Los datos son los mismos: comparamos nueve pasadas, con diferencia media de 0.000 K y
  desviación de 0.04 K.
- En el nombre del `.nc` cambia `SSTskin` por `SSTsubskin`. Es solo el nombre: la variable
  siempre fue la temperatura subsuperficial.
- Los GeoTIFF (`noaa20_viirs_sst_*.tif`) ahora están en `level2/acspo`, junto a los `.nc`.
  Vienen en `float32`, en kelvin y con NaN donde no hay dato. Antes eran `uint8`, con
  K = valor × 0.16732 + 267.15. En `vistas` quedan imágenes JPG.
- Como novedad, también se publica la SST de NOAA-21 (`VIIRS_N21`), con el mismo formato.
- Las dos carpetas nuevas ya tienen datos. Pueden cambiarse desde hoy, y les recomendamos
  hacerlo antes del [fecha].

Si algo de esto les causa problemas, o si usan algún otro producto que no mencionemos,
avísennos por favor.

Saludos cordiales,

Alejandro Aguilar Sierra
Laboratorio Nacional de Observación de la Tierra (LANOT), UNAM
