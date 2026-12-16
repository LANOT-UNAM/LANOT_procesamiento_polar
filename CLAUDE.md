# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Qué es este repositorio

Infraestructura como código para el procesamiento de **todos los satélites polares** que recibe el LANOT-UNAM. Hoy cubre JPSS: NOAA-20 y NOAA-21 (Suomi-NPP, hasta su último crudo, el 2026-11-02 a las 09:16 UTC); **METOP-B/C entra aquí mismo** —decidido el 2026-09-26: comparte recepción, `cadenas.tsv`, HEAP, MiRS y el `.sif` de Polar2Grid, así que no se separa salvo que aparezca una buena razón—. Aqua queda fuera. **No contiene software científico ni datos**: solo recetas Apptainer (`contenedores/*.def`), scripts de orquestación en Bash (`scripts/`), los de recepción (`recepcion/`), plantillas XML de RT-STPS (`config/`) y documentación (`docs/`).

No hay build, tests ni linter. El "producto" son imágenes `.sif` que se compilan a partir de tarballs oficiales de CIMSS/SSEC —RT-STPS incluido: es de la NASA, pero el DRL está congelado y lo distribuye CSPP con su parche— que **no están versionados** (`.gitignore` excluye `*.tar.gz`, `*.sif`, `*.h5`, `*.nc`, `*.tif`, `*.log`). El sistema real corre en el servidor `tahan`; en esta máquina de desarrollo las rutas `/opt/containers` y `/var/log/lanot/...` no existen, así que los scripts no se pueden ejecutar de verdad — se editan y se validan con `bash -n`.

**Lo que sí se puede consultar en local**, y ahorra un viaje a tahan: `/data/cspp/polar2grid_v_3_3/` es el bundle de Polar2Grid extraído —el mismo tarball que entra al `.sif`— con todo su runtime de Python, así que el código de los lectores de Satpy se lee aquí (`libexec/python_runtime/lib/python3.13/site-packages/satpy/readers/`). Al lado sigue el de la 3.2 (`polar2grid_v_3_2`, Python 3.11), para comparar. Antes de dar por perdido un detalle de un contenedor, mirar ahí. LANOT_tools está clonado al lado —en `~/lanot/LANOT_tools` en las máquinas personales y en `~/proyectos/LANOT_tools` en las del laboratorio; `generar_catalogo.py` busca en los dos— y su suite de pruebas sí corre en local.

Todo (comentarios, mensajes de log, documentación) está en español. Mantener ese idioma.

## Pendiente abierto (2026-12-15)

Detalle en `docs/estado_y_pendientes.md`, secciones "2026-12-14", "2026-12-02", "2026-11-27", "2026-11-23", "2026-11-22", "2026-11-21", "2026-11-18", "2026-11-16" y "2026-11-14",
y en `docs/plan_metop.md`.

0. **Polar2Grid 3.3 en operación desde el 2026-12-14** (estado, "2026-12-14"); el A/B contra
   la 3.2 dio GeoTIFF idénticos píxel por píxel; la primera noche y la primera pasada de día
   (2026-12-15) salieron limpias. El
   `.sif` de la 3.2 se queda unos días en `/opt/containers` por si hay que volver; luego se
   retiran su receta, su fila en `tarballs.tsv` y los dos parches de #3450 de
   `aplicar_parches_satpy.py`.
1. **SO₂ TRM de OMPS en operación desde el 2026-12-14** (estado, "2026-12-14"), con la
   corrección del fondo (`so2.cpt` en `CPT_CON_NODATA_PROPIO`) instalada; la primera vista
   real (2026-12-15) salió bien, sin el Popocatépetl en el barrido. Falta verlo en una pasada
   que lo cubra. Después: pasar el ozono a `omps_edr` comparando contra `omps_a_geotiff.py`
   (vecino más cercano contra huella; los arcos sueltos bajo el barrido son de este) y borrar
   ese script.
2. **Avisos de fallos (`vigilar.sh`)**: propuesta en el estado, sección "2026-11-18". Falta
   decidir el canal (tahan no tiene `mail`) y a quién le llega.
3. **Apagar la rama METOP vieja: se decide el miércoles 2026-12-09**, entre Alejandro y
   Víctor (`docs/plan_metop.md`, "Plan para decidir el 2026-12-09"). El 2 de diciembre se
   cumplían todos los criterios, y los logs de la vieja ya se guardan por cron en stratus
   (`referencia/metop/guardar_logs_metop.sh`). Falta: correr `scripts/comparar_metop.py` en
   tahan el 7 y el 9, avisar a CENAPRED, que baja los AVHRR por FTP en darwin, y que Víctor
   acepte los GeoTIFF visibles corregidos por ángulo solar (pasan de 100; mismo documento). Sin urgencia: que un IASI con fecha
   corrupta no tire la pasada (dos de los tres `.fallido`), y por qué **ningún sondeo de
   METOP-B pasa el control de calidad** (sospecha: canales 6 y 15 de AMSU-A, vacíos).
4. **La rama JPSS vieja sigue viva para NOAA-20** (descubierto el 2026-11-27; estado,
   corrección al inicio de "2026-11-04"; **se puede decidir el 2026-12-09 junto con METOP**).
   Antes, avisar a CENAPRED, que baja ACSPO de `npp-jpss1`, y ver con Uriel el AFAI histórico
   (estado, "2026-12-02"). En este orden:
   1. En `~lanotadm/bin/recibe.sh` de stratus, cambiar la línea 51 (la que lanza `cspp.sh`)
      por `:`, sin borrarla, porque la 52 es un `elif` y quedaría suelto. Si METOP se apaga
      el mismo día, cambiar también la 53 (`metop2.sh`), o comentar el bloque entero, de la 50
      a la 54. El reenvío a tahan va antes y no se toca.
   2. Dos días después, quitar de su cron el `find … /data/output/npp_jpss … -delete`, que desde
      el 2026-12-08 sustituye a `almacena_polar.sh -s npp_jpss`: ya no se archiva, solo se
      limpia (estado, "2026-12-08"). Los de `-s aqua_terra` y `-s noaa_metop` no archivan nada
      desde noviembre (0 tars) y pueden salir ya.

   Hasta entonces, stratus no se puede reinstalar.
5. **Instalar el `copypolar.sh` nuevo en polaracq, después del 2026-12-09** (pasos en
   `recepcion/README.md`; lo que sigue, en el estado, "2026-12-02: la recepción"). No activar
   `DIRECTO` mientras el `recibe.sh` de stratus siga reenviando a tahan.

Al resolver cada punto, anotarlo en el estado y quitarlo de aquí.

## Comandos

```bash
# Compilar un contenedor. Las recetas parten de una imagen base común, así que
# hay un orden; construir.sh lo resuelve y compila donde están los tarballs
# (TARBALLS, por omisión /opt/contenedores)
./contenedores/construir.sh                    # lista lo disponible
./contenedores/construir.sh cspp_sdr_v4.1.1    # compila esa receta y su base

# A mano, si hace falta: primero la base de la serie, luego la receta
cd /opt/contenedores/
sudo apptainer build lanot_base_rocky8.sif ~/…/contenedores/lanot_base_rocky8.def
sudo apptainer build cspp_sdr_v4.1.1.sif   ~/…/contenedores/cspp_sdr_v4.1.1.def

# Sanity check de una imagen ya compilada
apptainer exec rt_stps_7.0.sif ./bin/batch.sh --help
apptainer exec cspp_sdr_v4.1.1.sif viirs_sdr.sh --help
apptainer exec polar2grid_v3.3-mapdrawer.sif polar2grid.sh -h
apptainer test polar2grid_v3.3-mapdrawer.sif          # verifica P2G + LANOT_tools

# Verificar sintaxis de un script sin ejecutarlo (útil en desarrollo)
bash -n scripts/run_sdr.sh

# Regenerar config/jpss1.xml (escribe rutas relativas: ejecutar desde la raíz del repo)
python3 scripts/generar_xml.py

# Catálogo de productos: docs/catalogo_productos.tsv → .md (desde la raíz del repo)
python3 scripts/generar_catalogo.py
python3 scripts/generar_catalogo.py --verificar  # TSV ÷ -p, PALETAS, product_map, rutas

# Resumen del proyecto en PDF, para mandar fuera (el repo es privado): sin rutas
# ni instrucciones. Fuentes en docs/resumen/; el PDF no se versiona
./docs/resumen/generar.sh

# Inventario de tarballs: qué falta, qué sobra, qué no cuadra (sin red)
./contenedores/obtener_tarballs.sh
./contenedores/obtener_tarballs.sh --novedades   # ¿hay versión nueva arriba?

# Preparar un servidor nuevo: directorios, estáticos, XMLs, leapsec, cachés.
# Una vez por servidor, desde el clon (necesita contenedores/tarballs.tsv).
./scripts/preparar_servidor.sh --verificar       # audita sin tocar nada
sudo ./scripts/preparar_servidor.sh              # las ocho fases
sudo ./scripts/preparar_servidor.sh --solo 4     # solo una

# Instalar el código de operación en /opt/lanot/polares. En cada despliegue.
sudo ./scripts/instalar.sh

# Registro de la cadena (TSV diarios en /data/registro/polares; scripts/registro.sh).
# Lo escriben recibe.sh y procesar_*.sh solos; esto rellena lo anterior desde los logs
./scripts/rellenar_registro.py --verificar         # qué días y cuántas filas
./scripts/rellenar_registro.py --hasta 2026-12-14

# Archivo a largo plazo en /depot/polar (cron diario; qué y por qué en config/archivo.tsv)
./scripts/archivar.sh --verificar                 # qué archivaría y cuánto pesa
./scripts/archivar.sh --solo jpss-vistas --desde 2026-08-29   # rellenar hacia atrás

# Sacar algo del archivo (sueltos, .idx con y sin semana, .tgz de stratus).
# restaurar.sh vive en LANOT_cluster/depot y se instala en /opt/lanot/depot.
/opt/lanot/depot/restaurar.sh -s ancillary -d 2026-11-16 -a 2026-11-17 -o /data/tmp/x/anc
/opt/lanot/depot/restaurar.sh -s raw -d 2026-09-28 -p '^(\./)?chain1-10_pass10' -o /data/tmp/x/raw

# Regenerar una pasada vieja desde /depot, aislada (como lanotadm, fuera de racimos)
./scripts/prueba_restauracion.sh -f 2026-11-17 chain1-3_pass3             # ancillary del archivo
./scripts/prueba_restauracion.sh --anc externo -f 2026-09-28 chain1-10_pass10   # de antes del archivo
```

**Qué se archiva lo decide qué se puede regenerar** (estado, "2026-11-21: el archivo en
`/depot`"). El ancillary dinámico —GFS, TLE, autocalibración— es lo que se pierde sin remedio;
con él y los crudos se regenera todo, y por eso **no** se archivan ni el nivel 1 (~70 GB al día
de JPSS) ni el 2 (desde el 2026-12-08: solo lo indispensable). `/depot` estaba al 96 % al empezar: antes de agregar una serie a `archivo.tsv`,
medir cuánto pesa al día.

**Estado y pendientes**: `docs/estado_y_pendientes.md` es el documento vivo — qué eslabón se ha probado con datos reales, qué falta y qué preguntas siguen abiertas. `docs/plan_metop.md` es el plan para integrar METOP-B/C, todavía por discutir con quien armó la rama vieja. Los otros dos documentos de `docs/` describen la primera fase de la migración y ya no reflejan cómo corre la cadena.

## Arquitectura

### Cadena de procesamiento

```
RAW (CCSDS de antena)
  └─ rt_stps_7.0.sif ────────────────► Level 0 / RDR (.h5)
       └─ cspp_sdr_v4.1.1.sif ───────► Level 1 / SDR, en CUATRO FLUJOS DE SENSOR (.h5).
            │                          Cada rama de Level 2 come de unos y no de otros:
            │
            ├─ VIIRS  SV*, GMTCO*, GITCO*, GDNBO*
            │    ├─ polar2grid_v3.3-mapdrawer.sif ► geotiff/{m_bands,i_bands,dnb,rgb} + vistas/{dnb,rgb}
            │    ├─ cspp_atmos_edr_v1.0.sif ──► Level 2 atmos (JRR-*.nc)
            │    │    ├─ cspp_lsr_v2.0.sif ───► Level 2 lsr (SurfRefl_*.nc)   [SDR + ATMOS]
            │    │    └─ cspp_cryo_edr_v1.0.sif ► Level 2 cryo                [SDR + ATMOS]
            │    ├─ cspp_acspo_v3.0.sif ──────► Level 2 acspo (SST)
            │    ├─ cspp_active_fire_v2.1.sif ► Level 2 fires (AFIMG_*.nc)
            │    └─ cspp_flood_v2.0.sif ──────► Level 2 flood (VIIRS-Flood_v2r0*.nc)
            │
            ├─ ATMS  SATMS*, TATMS*, GATMO*
            │    └─ cspp_mirs_v4.0.sif ─────────► Level 2 mirs (NPR-MIRS-{IMG,SND}*.nc)
            │         [lluvia, agua precipitable, Tb con corrección de limbo; perfiles en SND.
            │          Los tres satélites, NPP incluido; en el nivel 2 de procesar_pasada.sh]
            │
            ├─ CrIS + ATMS  SCRIF*/GCRSO*  +  TATMS*/GATMO*
            │    └─ cspp_heap_v3.0.sif ──────► Level 2 sounder (NUCAPS-{ALL-HR,OLR}*.nc)
            │         [la ÚNICA rama que come DOS sensores a la vez, y por eso empareja por
            │          traslape de intervalos con margen (HEAP_MARGEN_ATMS) y no por clave de
            │          pasada. No S-NPP. Estuvo desactivado del 2026-08-17 al 29 porque no
            │          salían NUCAPS-EDR ni NUCAPS-CCR-AR, y la causa era NUESTRA: el bundle
            │          dentro del .sif, que es de solo lectura. Montado desde el host, salen
            │          las cinco familias]
            │
            └─ OMPS  SOMTC*/GOTCO* (Nadir Mapper)  +  SOMPS*/GONPO* (Nadir Profiler)
                 └─ cspp_omps_l2_v1.0.sif ───► Level 2 omps (V8TOZ-EDR*, V8PRO-EDR* .nc)
                      └─ cspp_omps_tos_v1.0.sif ► Level 2 omps (V8TOS-EDR*: SO2 y ozono
                           corregido por SO2)  [de los V8TOZ, no de SDR; desde 2026-11-14]

  Los cuatro flujos salen de run_sdr.sh, que se invoca una vez por sensor (y DOS por OMPS:
  --sensor omps_nm y --sensor omps_np). La órbita del nombre NO es común entre instrumentos
  —el mismo sobrevuelo es b45236 en VIIRS y b45237 en OMPS— y ni siquiera es confiable dentro
  de uno —CSPP le puso b20040 a dos pasadas seguidas de NOAA-21—: las pasadas se identifican
  y se emparejan por tiempo (scripts/pasadas.sh).

  Los productos de Level 2 los renderiza run_polar2grid_edr.sh, con
  polar2grid_v3.3-mapdrawer.sif ► geotiff/{atmos,lsr,acspo,fire,sounder,omps,mirs} + vistas/…
  Dos excepciones al "lo hace Polar2Grid": el .tif de flood lo hace el convertidor
  del propio bundle de CSPP, en run_flood_edr.sh, y aquí solo se viste; el de
  ozono (V8TOz) lo hace scripts/omps_a_geotiff.py, de cuando la 3.2 no tenía
  lector; la 3.3 ya lo trae (omps_edr), con él sale desde el 2026-12-14 el SO₂ de
  5-10 km (s_ColumnamountSO2_TRM, de los V8TOS), y el script se borra al pasarle
  el ozono (pendiente 1). Sin renderizar queda solo
  cryo, y NO por falta de lector: `viirs_edr` de 3.2 ya lee JRR-IceConcentration
  y JRR-IceAge. Es que sobre México casi nunca hay hielo (2026-11-23: 33 de 688
  gránulos con algo, en el borde norte). Los sondeos van con el lector `nucaps`, a la
  rejilla wgs84_geo_5km y una CPT por nivel de presión; el ozono, a esa misma.
```

`run_polar2grid_edr.sh` es el **renderizador único de Level 2 de JPSS**: ningún `run_*_edr.sh` debe llamar a Polar2Grid por su cuenta. Los scripts de EDR producen `.nc` y nada más; ahí están las rejillas, las paletas y la separación `geotiff/` ÷ `vistas/`. La rama METOP tiene los suyos, uno por producto y por archivo de entrada (`run_polar2grid_avhrr.sh`, `run_polar2grid_mirs_metop.sh`, `run_polar2grid_heap_metop.sh`), porque allá la unidad es el crudo y no la pasada de VIIRS; los de MiRS y de sondeos copian rejilla, paletas y decoración de sus secciones en `run_polar2grid_edr.sh`, y si esas cambian, hay que cambiarlas en los dos. El de sondeos además renombra la dimensión `Number_of_Dice` de los NUCAPS de METOP, que el lector de Satpy no conoce ni en la 3.2 ni en la 3.3 (revisado el 2026-12-14): volver a mirarlo en el siguiente bundle.

`cryo` y `lsr` consumen tanto SDR como los productos ATMOS, así que **ATMOS debe correr antes** que ellos. CLAVR-x y ASCI se descartaron por dos razones, no una: ya no se actualizan, y el nuevo CSPP ATMOS genera sus productos. (Estaba en `notas.txt`, que se borró el 2026-08-17 por superado; esto es lo único de ahí que no vivía en otro lado.) NUCAPS **no** entró en ese descarte aunque una versión anterior de este archivo lo decía: son sondeos hiperespectrales de CrIS+ATMS, no productos de nube de VIIRS, y ATMOS no los cubre. Los produce `run_heap_edr.sh` con CSPP HEAP v3.0, que es el paquete que hoy distribuye el algoritmo NUCAPS.

### Las cuatro familias de scripts

- **`scripts/run_*.sh`** (RT-STPS, SDR, cada EDR, Polar2Grid): la generación **actual y funcional**. Un script por etapa, cada uno se invoca a mano o vía Slurm. Escriben en `/data/output/jpss/{level0,level1,level2,geotiff,vistas}`, con lo intermedio en `/data/tmp`. `geotiff/` son datos (float32) y `vistas/` son JPG decorados: no mezclarlos.
- **`scripts/procesar_pasada.sh` + `scripts/barrer_pendientes.sh` + `scripts/recibe.sh`**: la orquestación. `recibe.sh` es lo que invoca la antena y enruta por el nombre del RAW; `procesar_pasada.sh` encadena los catorce eslabones de una pasada con barreras entre niveles y hasta tres etapas a la vez; `barrer_pendientes.sh` va en cron y recoge lo que se quedó atrás: los crudos sin procesar y, desde el 2026-09-24, también las pasadas de las últimas 24 h a las que les falte ATMOS, LSR o CRYO, que retoma con `procesar_pasada.sh --clave` (una por tic, 60 min entre intentos, tres intentos; se rinde en `state/reintentos/<clave>.fallido`). Al retomar, `procesar_pasada.sh` fuerza `p2g_edr` si alguna de esas tres acaba de producir, porque su marcador es de la primera vuelta. Sustituyen al `procesar_cadena_completa.sh` monolítico de la primera fase, que se borró: su papel declarado era ser la plantilla para reunificar la cadena, y eso es justo lo que hacen esos tres. Sus logs van juntos en `cadena/`, que es el nivel al que operan: las otras carpetas de `/var/log/lanot/polares/` se llaman como el software de su etapa. Los documentos en `docs/` que describen aquella generación siguen ahí, pero ya no reflejan cómo corre la cadena.
- **`recepcion/`**: lo que trae los crudos de la antena —`watchpolar/` en polaracq y el `recibe.sh` de **stratus**, que no es `scripts/recibe.sh`, el de tahan—. Corre en producción, se mantiene aquí y se instala a mano en cada servidor; `instalar.sh` no lo toca (ver `recepcion/README.md`).
- **`referencia/`**: código que **no se ejecuta desde este repositorio**, solo se consulta (ver `referencia/README.md`). Los dos que importan corren **hoy en producción** en el servidor viejo: `cspp.sh` (orquestador RAW → Level 1 de los cuatro sensores, que dispara el resto por `ssh`) y `cspp_1_ptog.sh` (Level 1 → GeoTIFF, vistas DNB y RGB). De ahí salen las rejillas propias, ahora versionadas en `config/grid.yaml` (`wgs84_geo_750m` para bandas M, DNB y RGB; `wgs84_geo_375m` para bandas I), que hay que pasarle a Polar2Grid con `--grid-configs` porque el contenedor trae el de fábrica, sin ellas. `scripts/run_polar2grid_l1.sh` sustituye a `cspp_1_ptog.sh`; lo que sigue sin cubrirse de `cspp.sh` es **OMPS**. No copiar su manejo de estado: escribe el marcador *antes* de procesar (`cspp.sh:79`), así que un fallo a media pasada la da por hecha para siempre.

El árbol de salida es **uno solo**: `/data/output/jpss/*`. El viejo `/data/products/*` desapareció del repositorio junto con `procesar_cadena_completa.sh`; si aparece en algún documento de `docs/`, es de la primera fase de la migración y no describe nada vivo.

### Contrato host ↔ contenedor

Los `.def` instalan **solo binarios**. Todo lo que cambia con el tiempo o pesa mucho vive en el host y se monta con `--bind`:

- **Estático por software**: `/data/opt/SDR_4_1/{anc,<sensor>/luts}`, `/data/opt/CSPP_ATMOS_1_0/anc/static`, `/data/opt/RT-STPS/rt-stps/config` → se montan sobre la ruta interna equivalente (`/opt/SDR_4_1/...`, etc.). Se despliegan una vez con `scripts/preparar_servidor.sh` (fases 2 y 3), que extrae los tarballs del manifiesto `contenedores/tarballs.tsv` y **los borra** después de comprobar que el destino quedó poblado: conservarlos duplicaría en `/opt` decenas de GB que ya viven en `/data/opt`. Los bundles de software sí se conservan, porque son la entrada de `apptainer build`.
- **Paletas**: `/usr/local/share/lanot/colortables` del host se monta sobre el del contenedor cuando existe. `install.sh` de LANOT_tools las copia dentro de la imagen al compilar, así que sin ese montaje **cada CPT nuevo obligaría a recompilar** `polar2grid_v3.3-mapdrawer.sif`. Override: `P2G_COLORTABLES` / `L1G_COLORTABLES`.
- **El código de LANOT_tools NO se monta: viaja en el `.sif`.** `polar2grid_v3.3-mapdrawer.def` clona de **GitHub** y hace `git checkout` de un commit fijo (`LANOT_TOOLS_COMMIT`), así que cambiar LANOT_tools en el servidor y recompilar **no actualiza nada**, y recompilar sin mover el pin tampoco. La secuencia completa es: commitear, **empujar**, subir el pin en el `.def`, y recompilar. Esto ya costó dos compilaciones perdidas el 2026-08-14. La única excepción son las colortables, que sí entran por el montaje de arriba. Para no volver a descubrirlo hasta producción, el `%post` y el `%test` del `.def` comprueban que existan las banderas que la cadena usa (`--percentiles`, `--lat-south`, `--timestamp-pos`), la tabla de códigos de salida de `geotiff2view` y que `metadata.py` reconozca los sondeos: con `set -e`, un pin viejo tumba la compilación. **Al agregar una bandera nueva en LANOT_tools que use algún `run_*.sh`, agrégala también a esa lista.** Lo mismo vale para lo que no es bandera: si la cadena empieza a depender de algo nuevo que viaje dentro del `.sif`, ahí va su comprobación.
- **El bundle de CSPP HEAP, entero, vive en el host** (`/data/opt/CSPP_HEAP_3_0`, fase 7 de `preparar_servidor.sh`) y se monta sobre `/opt/cspp_heap`. Es la única excepción a "los `.def` instalan binarios", y no es por tamaño: **su árbol de instalación tiene que ser escribible**. `airsb103.exe`, el Fortran de la recuperación, abre una unidad sin nombre dentro de él y con el bundle en el `.sif` muere con `Cannot open file 'fort.40': Read-only file system`. Eso aborta `HEAP_Retrieval.pl` y con él los conversores a NetCDF: no salen `NUCAPS-EDR` ni `NUCAPS-CCR-AR` —solo el OLR, que lo escribe otro módulo— y el wrapper devuelve **0** con `EXECUTION COMPLETED SUCCESSFULLY` en 40 s en vez de 2 min. Se diagnosticó el 2026-08-29 después de dos semanas culpando a CIMSS; el primer aviso, no leído como tal, fue que el caché de ancillary por defecto (`$CSPP_HEAP_HOME/data/dynanc`) también cayera dentro de la imagen.
- **AAPP (rama METOP) escribe en su árbol en cada pasada, y no todo se redirige igual.** `aapp_v8.15.sif` lleva el software; lo que AAPP escribe vive en `/data/ancillary/aapp` (montado en `/anc`): MMAM, TLE/satpos y los auxiliares de IASI (`opsaux`, que refresca `update_aapp_ancillary.sh` cada semana). La trampa es que **cada script de AAPP vuelve a cargar `ATOVS_ENV8`** (vía `ATOVS_CONF`): las variables que ahí llevan `${VAR:=…}` —navegación, `DIR_IASICONFIG`— se exportan antes y sobreviven, pero las de calibración están fijas y un `export` dura hasta el primer programa. Por eso `calibration/` se **monta encima de la ruta interna** y `run_metop_l1.sh` la siembra desde la imagen la primera vez; y por eso lo que hay que apagar en ATOVS_ENV8 (la descarga de coeficientes visibles) va en el `.def`. Además `HOME` apunta al trabajo, porque `ATOVS_CONF` carga `$HOME/ATOVS_ENV8` si existe. El `%test` no corre ninguna pasada: los tres primeros fallos (libbz2 por `dlopen`, eigenvectores de IASI escritos la primera vez, la calibración) solo salieron al correr una.
- **CSPP MiRS va entero en su `.sif`, estático incluido** (viene en el mismo tarball y es de la versión). Probado el 2026-09-26 con el bundle montado de solo lectura: no escribe en su árbol, a diferencia de HEAP. Lo que sí necesita es un caché de ancillary **escribible** (`-d`, montado en `/anc` desde `/data/ancillary/mirs`) aunque con `--noSFR -l` no descargue nada: el driver lo exige y, por omisión, cae en `$CSPP_MIRS_HOME/anc/cache`, dentro de la imagen. Al probarlo con `chmod -R a-w` sale un falso fallo (`Permission denied` en `…_pcf_nde.bash`): el driver copia la plantilla con `shutil.copy`, que conserva el modo. Para simular la imagen, montar con `:ro` y no quitar permisos.
- **Dinámico**: `/data/ancillary` (LUTs de calibración, TLE, GFS, `common/leapsec.dat`) → refrescado por `scripts/update_sdr_daily.sh` (cron diario, ejecuta `sdr_luts.sh` y `sdr_ancillary.sh` dentro del SIF).
- **Datos**: entradas y salidas se montan en puntos genéricos (`/input`, `/input_sdr`, `/output`, `/output_data`, `/work`) para que el script del contenedor no vea rutas del host.

Cada `run_*.sh` sigue el mismo patrón: `apptainer exec` con los binds, y dentro un `/bin/bash -c` que exporta `CSPP_*_HOME`, `HDF5_USE_FILE_LOCKING=FALSE` y `LC_ALL=C`, hace `source <cspp_env.sh>` y luego invoca el ejecutable. Varios ejecutables CSPP escriben en el `pwd`, por eso los scripts usan `cd /output` o `--pwd /output_data`. **Todo `apptainer exec` necesita un `pwd` escribible, aunque el driver reciba `-W`**: `procesar_pasada.sh` y `recibe.sh` hacen `cd /` (apptainer no arranca si `lanotadm` no puede entrar al directorio actual), y `/` es de solo lectura dentro del contenedor. LSR, que era el único sin `--pwd`, falló así en las quince pasadas del 2026-09-23 y 24 —`Read-only file system: '/work_lsr_…'`— y nadie lo vio en dos días.

**Imagen base común**: todas las recetas parten de `lanot_base_rocky8.sif` o `lanot_base_rocky9.sif` (`Bootstrap: localimage`), que concentran las decisiones que antes estaban repetidas: registro (Quay, porque las imágenes de Docker Hub están congeladas en 9.3 y 8.9), versión menor fijada, repositorios EPEL/CRB/PowerTools y las utilidades comunes. Cada receta instala solo lo suyo (perl, Java, GDAL, mesa-libGL). Consecuencia: **hay orden de compilación** — la base antes que el resto, y el `.sif` de la base debe estar en el directorio desde donde se ejecuta `apptainer build`. Eso es lo que resuelve `contenedores/construir.sh`.

Cada `.def` crea un symlink genérico (`/opt/cspp_sdr` → `SDR_4_1`, `/opt/polar2grid` → `polar2grid_v_3_3`, …) para que los scripts no dependan del nombre exacto de la carpeta que produce el tarball.

**Un ajuste a Satpy que no es parche**: `config/satpy_viirs_edr.yaml` declara los `surf_refl_*` en unidades `1` para que el lector no los multiplique por 100, y entra por `--extra-config-path` solo en la llamada de LSR. Viaja con el repositorio, no en la imagen. Sigue haciendo falta en la 3.3 (revisado el 2026-12-14).

`polar2grid_v3.3-mapdrawer.def` es especial: además de Polar2Grid clona `github.com/asierra/LANOT_tools` (mapdrawer/geotiff2view, para logos y timestamps sobre las imágenes) y copia `/usr/local/share/lanot/{colortables,gpkg,logos,docs}` **desde el host de compilación**, así que solo se puede construir en una máquina que ya tenga esos recursos instalados. También compila **MetaGráfica** (`github.com/asierra/Metagrafica`, pin `MG_COMMIT`), porque `skewt` —los Skew-T de NUCAPS, en LANOT_tools— no dibuja pixeles: escribe un `.mg` y llama a `mg`, y sin él deja el `.mg` y avisa en vez de fallar; por eso `%post` y `%test` compilan una figura de prueba. Mismo trato que LANOT_tools: empujar, mover el pin (y su etiqueta en `%labels`), recompilar. Es además el único `.def` que **parchea el software que instala**: el bundle lleva su Satpy congelado dentro, y `contenedores/parches/aplicar_parches_satpy.py` le aplica siete cambios al lector `nucaps` desde el `%post` y los comprueba desde el `%test`. Dos son [pytroll/satpy#3450](https://github.com/pytroll/satpy/pull/3450) —sin él una pasada de sondeos muere entera en cuanto un producto no trae `valid_range`—, que la 3.3 ya trae y ahí salen "ya aplicado"; se quitan de la lista al retirar la receta de la 3.2. Los otros cinco (CAPE y Lifted Index) son nuestros, siguen haciendo falta en la 3.3 y están sin proponer aguas arriba. Cada parche declara el texto exacto que espera y tumba la compilación si el archivo cambió: **con cada bundle nuevo, probarlos antes en local** (receta en `contenedores/parches/README.md`).

### Cuando un eslabón no encuentra camino, mirar primero `referencia/`

Antes de concluir que a la cadena nueva le falta una herramienta, revisar cómo lo resuelve
hoy el servidor viejo. El 2026-08-14 se dio por bloqueado el renderizado de inundaciones
—"no hay lector en Polar2Grid"— cuando `referencia/cspp_6_flood.sh` mostraba que **las
vistas de flood nunca salieron de Polar2Grid**: las hace `flood2tif.sh`, del propio bundle
de CSPP. Ese script exporta `POLAR2GRID_HOME` sin llegar a usarlo nunca, lo que refuerza la
pista falsa. En sentido contrario, `referencia/test_render_fires.sh` es un intento fallido
y sus trucos (quitar `_cspp_dev`, pasar `j01` a `J01`) resultaron innecesarios y uno de
ellos dañino. O sea: `referencia/` sirve tanto para encontrar la solución como para
descartar callejones, pero hay que leerlo entero antes de copiarlo. Con **criósfera**
pasó lo mismo: se dio por bloqueada por "no hay lector" y el lector estaba en el
bundle desde 3.2 (`satpy/etc/readers/viirs_edr.yaml`, revisado el 2026-11-23). Lo
que la frena es que aporta poco sobre México, no que no se pueda.

### Convenciones específicas del dominio

- **Detección de satélite** por nombre del crudo: **`config/cadenas.tsv`**, que `recibe.sh`, `run_rt_stps.sh`, `run_metop_l1.sh` y `barrer_pendientes.sh` consultan con `consultar_cadena` (`scripts/cadenas.sh`). Es el único lugar donde vive el mapeo `chainN` → satélite → XML → **rama**: antes estaba repetido como expresión regular, y el 2026-09-21 TeraScan reasignó todas las cadenas al llegar NOAA-21 (hoy `chain1` NOAA-21 y `chain2` NOAA-20; `chain4` era NPP y desde el 2026-11-02 tiene rama `-`; Aqua, que no es de esta cadena, en `chain5`; METOP en `chain6`, rama `metop` desde el 2026-11-19). La rama decide el código: **0** `jpss` (a `procesar_pasada.sh`), **4** `metop` (a `run_metop_l1.sh`), **1** `-` (nadie). El 4 es aparte a propósito: todo lo anterior lee "0 = a RT-STPS", y RT-STPS sale en 0 con un crudo que no es suyo. La fila de METOP del 2026-11-19 es una **fecha de corte**, no un cambio de TeraScan: los 268 `chain6` previos siguen en el buzón con rama `-` para que el barrido no los procese. Cada fila lleva desde cuándo vale y gana la de la hora de modificación del crudo, porque los nombres se reciclan y en el buzón conviven crudos de los dos esquemas. Al próximo cambio se **agregan** filas; la verdad está en `system.config` de polaracq (telemetría de cada `[N]`) más `lspass` (satélite de cada telemetría). Una cadena sin fila no se procesa y `recibe.sh` lo avisa: **no mapear de antemano** las cadenas sin uso. Los nombres que no empiezan con `chainN-` (pruebas a mano) se reconocen por `npp`, `j01`/`noaa20`, `j02`/`noaa21`.
- **Detección de sensor** por nombre del RDR (`run_sdr.sh`): `RVIIRS`/`RVIRS`→`viirs_sdr.sh`, `RATMS`→`atms_sdr.sh`, `RCRIS`→`cris_sdr.sh`, `ROTCS`/`RONPS`→`omps_sdr.sh`. `detectar_sensor` devuelve **clave y sensor por separado**: la clave es lo que se pide con `--sensor` y el sensor determina las rutas (LUTs y salida). Solo difieren en OMPS, que son dos instrumentos —Nadir Mapper (`ROTCS`) y Nadir Profiler (`RONPS`)— con LUTs y directorio compartidos pero que el manual exige procesar en llamadas separadas: de ahí `--sensor omps_nm` y `--sensor omps_np`. Con una sola clave, la autoselección tomaría el más reciente de los dos y se detendría en su marcador sin procesar nunca el otro. `RNSCA` **no** identifica sensor: es el spacecraft diary que RT-STPS adjunta a los tres (`RNSCA-RVIRS`, `RATMS-RNSCA`, `RCRIS-RNSCA`). Las banderas tampoco son comunes: `adl_atms_sdr.py` no acepta `-g`, solo VIIRS lo entiende, así que cada sensor trae las suyas (override: `SDR_OPTS`).
- **Contexto entre gránulos (manual CSPP SDR 4.1.1 §2.2.2)**: para calibrar un gránulo hacen falta sus vecinos — VIIRS ±1, ATMS ±1, **CrIS ±4** (9 RDR contiguos). Un gránulo truncado, que el filtro de tamaño descarta, deja sin calibrar a todos los que lo tienen en su ventana, así que las pasadas con dropout salen con huecos y **eso es normal** — se ven como costuras negras horizontales en la vista. Cuidado al diagnosticar: la interferencia de antena produce franjas negras horizontales indistinguibles de estas (hay un árbol sin podar en la línea de vista, y su efecto varía por pasada), así que antes de perseguirlo en el código conviene preguntar por el estado de la antena. `-a` no viene al caso: `cris_sdr.sh`/`atms_sdr.sh` declaran `AGGREGATE_OPT` pero nunca lo usan —reenvían `"$@"` al driver de Python, donde `aggregate` ya es `True`—, así que para esos dos sensores es un no-op (A/B verificado en tahan el 2026-08-13: mismos `SCRIF`/`GCRSO` con y sin la bandera).
- **El directorio de trabajo debe estar limpio** (manual CSPP SDR 4.1.1 §§4.1, 5.1, 6.1: *"All files should be removed from the work directory before each execution"*). Los drivers agregan **todo lo que encuentran** en el `pwd`, así que si ahí quedaron los productos de la pasada anterior, `nagg` intenta cubrir el hueco entre ambas series, falla con `no more fill granule available` y la limpieza final se lleva las dos: el directorio queda **vacío** pese a un log lleno de `Completed without problems`. Verificado en tahan el 2026-08-13. Por eso `run_sdr.sh` corre en un directorio de trabajo propio y mueve los productos a `level1/<sensor>` al terminar, en vez de usar la salida como `pwd`. Los agregados le sirven igual a CSPP HEAP v3.0 —el sucesor de NUCAPS, que necesita CrIS **y** ATMS (`SCRIF*`/`GCRSO*` y `TATMS*`/`GATMO*`)— porque desagrega la entrada antes de procesar. **Pero "sale agregada" no es una garantía**: en `level1/cris` y `level1/atms` de tahan conviven las dos convenciones según cómo haya salido cada corrida — la pasada del 2026-08-11 dejó un `GCRSO` de 3 min y un `GATMO` de 11, y la del 2026-08-13, quince `GCRSO` de 30 s. Ningún script debe suponer que un archivo cubre la pasada entera: eso tumbó la primera corrida de `run_heap_edr.sh` el 2026-08-15, que sacaba la ventana temporal de un archivo representativo y le salía de medio minuto.
- **HEAP no habla el idioma de los SDR, y dejó atrás a NPP.** Dos trampas de CSPP HEAP v3.0 que no se parecen a nada del resto de la cadena. **(a)** El nombre de misión que pide `run_heap.bash -s` **no es** el del nombre de archivo: NOAA-21 es `j02` en los SDR y `n21` en HEAP (NOAA-20 sí coincide, `j01`); por eso `run_heap_edr.sh` traduce en vez de reenviar. **(b)** La 3.0 **retiró el soporte a S-NPP** (manual §1.2: solo `n21`, `j01`, `m03`, `m01`), que la 2.x sí tenía. Una pasada de NPP no es un fallo sino trabajo imposible, así que el script sale **en 0** con el aviso: si saliera en 1, el resumen de `procesar_pasada.sh` la contaría como error en cada sobrevuelo de NPP. **(c)** El emparejamiento CrIS ÷ ATMS va **por tiempo y por traslape de intervalos**, no por órbita ni por sello puntual — el mismo sobrevuelo es `b45264` en VIIRS y `b45265` en CrIS. Y el traslape necesita **margen**: la recuperación exige microondas que *envuelvan* al gránulo, no que solo lo toquen, así que con traslape estricto se pierde el **primer gránulo de cada pasada** (medido en tahan el 2026-08-15 sobre la misma pasada: 0 s → 14 gránulos de 15; 90 s → 15 de 15). Está en `HEAP_MARGEN_ATMS`.
- **Caché de ancillary dinámico, uno por software**: no compartir `/data/ancillary` entre productos. CSPP SDR usa subdirectorios por día (`2026_01_02_002/`); CSPP ATMOS guarda sus ~6 GB diarios sueltos en la raíz de su caché (`/data/ancillary/atmos`) y los poda con `delete_old_anc.sh`, que borra todo lo que pase de 14 días **en el directorio que se le indique** — apuntarlo al caché de SDR se lo llevaría entero. Cada driver descarga lo suyo al arrancar salvo que se le pase la bandera de "solo local" (`-l` en `viirs_atmos.sh`), en cuyo caso hay que precargar por cron. Precargar no alcanza para ATMOS: `atmos-anc` solo baja f003–f009 de cada ciclo del GFS, así que un gránulo de después de las 09 o las 21 UTC solo tiene pareja en el ciclo 06Z o 18Z, que se publica hacia las 09:30 o 21:30 —ningún horario de cron llega antes que la pasada—. Por eso `run_atmos_edr.sh` corre con `-l` y, si le faltó ancillary, repite sin él; y antes de eso, si el ciclo que cubre la pasada no está en el caché ni ha pasado `ATMOS_GFS_LATENCIA_MIN` (225 min) desde que arrancó, **no lo intenta**: sale en 75, `procesar_pasada.sh` lo cuenta como "pospuesto" y no lanza LSR ni CRYO, y el barrido la retoma (2026-11-03). **CSPP HEAP invierte el reparto**: baja su GFS solo (con `lftp`) a `/data/ancillary/heap`, en directorios por día `yyyy_mm_dd_jdy`, pero **no trae podador** —el manual §1.6.3 dice que esos datos "no se eliminan automáticamente"—, así que `update_heap_ancillary.sh` es lo contrario de `update_atmos_ancillary.sh`: no descarga nada, solo poda, y va en cron semanal.
- **Reprocesar duplica productos, y eso rompe LSR**: los `JRR-*` llevan un campo de creación en el nombre (`_c202608122142453`), así que volver a correr ATMOS sobre la misma pasada no sobrescribe: agrega. LSR deduce **cuántos gránulos hay contando los `JRR-AOD`** (`libexec/scripts/cspp_viirs_surface_reflectance.py:313`) y luego exige esa misma cantidad de cada producto; con duplicados la cuenta se infla y falla con un mensaje que culpa a los `NWP_GFS-INTP`, que son los únicos que no se duplican porque su nombre no lleva ese campo. Por eso el staging enlaza solo la versión más reciente de cada producto por gránulo.
- **Polar2Grid remuestrea una vez; lo visual sale de LANOT_tools.** El remuestreo swath → rejilla es la parte cara, así que se llama a `polar2grid.sh` **una vez por (lector, rejilla, conjunto de bandas)** y lo que entrega es GeoTIFF de datos (`--dtype float32 --no-enhance`). Las vistas se derivan de esos GeoTIFF, eligiendo herramienta según lo que P2G haya dejado: `geotiff2view` si es dato sin paleta (recolorea con un CPT y decora), `mapdrawer` si ya es imagen —los RGB, o los que traen `colormap` embebido— porque entonces solo hay que vestirlo. Excepción deliberada: los RGB `true_color`/`false_color` se siguen componiendo en Satpy, que aplica corrección de Rayleigh y afilado por razón con I01; `geotiff2view` sabe apilar tres GeoTIFF pero solo recorta y escala. **Los RGB salen de Level 1, no de Level 2**: hasta el 2026-08-14 se componían por los dos caminos —con el lector `viirs_sdr` sobre los SDR, y las variantes `_surf` con `viirs_edr` sobre los `SurfRefl_*` de LSR— y salían casi idénticos, porque TOA con Rayleigh ≈ reflectancia de superficie. Se conservaron los de Level 1, que están siempre disponibles; los de superficie dependían de que corriera LSR, y LSR depende de ATMOS. Los algoritmos DNB (`adaptive`, `dynamic`, `hncc`, `histogram`) **son productos, no realces**: el float32 ya trae el algoritmo aplicado, así que no hay que remuestrearlos otra vez para tener la vista — que es lo que hace de más `referencia/cspp_1_ptog.sh` con sus cinco llamadas. De los cuatro se pide **solo `dynamic_dnb`**: `adaptive` es idéntico a `histogram` sobre nuestra rejilla —el terminador nunca cae dentro de la escena— y `dynamic` gana en la comparación, siempre que se le estire por percentiles y no por min-max (ver `docs/estado_y_pendientes.md`, pendiente 11).
- **Vista solo para lo que se mira.** Los `run_polar2grid_*.sh` generan GeoTIFF de todo, pero JPG solo de lo que alguien va a ver: los RGB (`true_color`, `false_color`), el DNB, los productos geofísicos de ATMOS, la SST, NDVI, EVI, los incendios, las inundaciones, el ozono total, el SO₂ de 5–10 km (TRM: de los cuatro del V8TOS, el de la pluma del Popocatépetl), la lluvia, el agua precipitable y el 165 GHz de MiRS (no el 88: sin la polarización horizontal el mar despejado sale tan frío como la convección), los cuatro campos de sondeo (temperatura en 850/700/500 hPa y skin) y los **Skew-T** de las estaciones de radiosondeo del SMN (`config/sitios_skewt.tsv`), que `run_polar2grid_edr.sh` dibuja con `skewt` de LANOT_tools en `vistas/sounder/skewt/` como SVG. Un sitio sin Skew-T es lo normal —fuera de la franja o perfil rechazado por NUCAPS, código 3— y se cuenta aparte en el marcador. **No** llevan vista las bandas M/I con sus ángulos y radiancias, los `surf_refl_*` ni los ángulos del DNB: son datos por banda, y decorarlos con logo y timestamp solo llena `vistas/` de imágenes que nadie abre. El recorte se hace con el filtro (ERE) que acepta `vestir()`, que es la función homónima de los dos renderizadores.
- **Una vista que no se puede hacer no es un fallo, y no debe publicarse.** `vestir()` llama a la herramienta **una vez por archivo** (`en_contenedor_uno`) para poder leer su código de salida, y distingue tres desenlaces: **0** imagen generada, **3** el GeoTIFF no tenía un solo píxel válido —`geotiff2view` no escribe nada y lo dice—, y cualquier otro código, que sí es error. Hay productos que salen legítimamente vacíos en una pasada, y un JPG en negro es peor que ninguno: se publica y el resumen lo cuenta como bueno. **Pero un código 3 que se repite en todas las pasadas no es "legítimo": es un producto roto que el 3 está tapando.** El caso que lo enseñó fue el EVI de CSPP LSR, que se dio por "vacío esa pasada" el 2026-08-13 y resultó vacío en todas desde mayo: el driver de CIMSS escribe el EVI sin cerrar el archivo y lo copia de inmediato a `-o`; si `-o` es otro montaje, la copia sale sin el EVI (arreglado el 2026-10-23 en `run_lsr_edr.sh`, que ahora le da a `-o` una carpeta dentro de `/work` y mueve en el host). **No concatenar las órdenes de una sección en un solo `bash -c`**, que es como estaba: el código de salida del conjunto es el de la última orden y el de las demás se pierde. Las llamadas a `polar2grid.sh`, que son las caras, sí siguen siendo una por sección.
- **El nombre del producto en la etiqueta sale de `product_map`** (`LANOT_tools/metadata.py`), una lista ordenada donde gana la primera subcadena que aparezca en el nombre del archivo. Si no hay match, `geotiff2view` cae al nombre del sensor y la imagen queda rotulada "NOAA-20 VIIRS" a secas; `mapdrawer` ni eso —no tiene ese respaldo— y deja solo "NOAA-20". Por eso **un CPT nuevo obliga a agregar también su entrada en `product_map`**: si no, el producto sale sin nombre. Y **un producto nuevo, con o sin vista, necesita su fila en `docs/catalogo_productos.tsv`**, seguida de regenerar el `.md`. `generar_catalogo.py --verificar` reclama las dos cosas. El orden importa: lo específico antes que lo genérico (los algoritmos de DNB antes de `dnb`, o saldrían todos rotulados igual). Y el token tiene que ser el nombre **con el que Polar2Grid bautiza el archivo**, que para los EDR es el de la variable del NetCDF: `CloudType` sin guion bajo, no `cloud_type`, que es el del lector `clavrx`. Un producto que existe en las dos cadenas necesita las dos entradas, como `cloudphase`/`cloud_phase`.
- **Las clases de un producto categórico se citan del ATBD de NOAA, no de CLAVR-x.** Los `JRR-*` no traen `flag_meanings`: `CloudType` solo declara `valid_range = 0b, 8b`, y de ahí es tentador deducir la enumeración por comparación con la vista de CLAVR-x del servidor viejo. Se intentó dos veces y las dos salieron mal, porque son algoritmos distintos y no listas recortadas una de otra: el tipo de nube de JRR no tiene Fog, su 1 es un hueco reservado y su 8 es "no se pudo determinar" —no Overshooting—. La fuente es la Tabla 30 (tipo) y la 31 (fase) del [ATBD del algoritmo empresarial de nubes](https://www.star.nesdis.noaa.gov/JPSS/documents/ATBD/ATBD_EPS_Cloud_CldType_v3.0.pdf). Al colorear uno de estos productos, mapear los colores **por significado** a los de la paleta vieja, para que las dos vistas de la misma pasada se puedan comparar clase por clase; esa comparación es la prueba, no la lectura del documento.
- **Para comparar dos GeoTIFF, `gdalinfo -checksum`, nunca `cmp` ni `md5sum`.** El escritor de Polar2Grid escribe por bloques, con dask en paralelo y comprimido, así que dos corridas idénticas —misma imagen, misma entrada— dan archivos distintos byte a byte (más de un millón de bytes, empezando en el directorio TIFF) con exactamente los mismos píxeles. Medido el 2026-08-29 al validar una imagen recompilada: `cmp` señaló doce archivos, el control de la imagen nueva contra sí misma señaló quince **y no los mismos doce**, y los 27 checksums coincidían. Los `.nc` de CSPP sí son reproducibles en datos, con dos salvedades medidas el 2026-11-13 (estado, "2026-11-14"): **Active Fire** cambia de vez en cuando un píxel entre agua e incendio, y **ACSPO** cambia `l2p_flags` y `quality_level` aunque la SST salga idéntica (y la SST misma depende de cuántos núcleos se le den). Para comparar `.nc` con `h5diff`, ignorar su "Some objects are not comparable" final: sale con archivos idénticos por las dimensiones de NetCDF sin coordenada. Y **el `gdalinfo` bueno es el de `/usr/local/bin`** (GDAL 3.11): el de `/usr/bin` (3.10) no abre estos GeoTIFF, y bajo `sudo`/`at` es el que toma el PATH. Un checksum vacío no es un checksum igual: así salió el informe de la prueba de dos turnos con 132 iguales que eran 123.
- **Todo lo intermedio vive en `/data/tmp`**, nunca bajo `/data/output/jpss/`, que es árbol de productos reales. Es la raíz por omisión de `*_WORK_BASE` en los doce `run_*.sh`: staging de entrada, directorio de trabajo de CSPP y cualquier temporal. Se conserva cuando la etapa falla (para depurar) y se borra cuando termina bien.
- **Staging por enlaces simbólicos**: los EDR esperan un solo directorio de entrada, así que los scripts crean `/data/tmp/<algo>_staging_$JOB_ID` con symlinks a SDR (+ ATMOS cuando aplica) y lo borran al final. Dos condiciones que no se pueden saltar: **(a)** hay que montar además el directorio de origen sobre sí mismo (`--bind "$INPUT_SDR_DIR:$INPUT_SDR_DIR"`), porque si no el contenedor ve los nombres pero no los archivos y el driver los da por procesados sin abrir ninguno —OMPS terminó en 0 con `0 products of 20 without errors` y los 39 gránulos "listos" en el mismo segundo (tahan, 2026-08-13)—; **(b)** el staging va **al lado** del directorio de trabajo, nunca dentro, porque los drivers podan lo que cuelga de `-W` al terminar y se llevan la entrada junto con sus temporales.
- **Nombres para Satpy: `_cspp_dev` NO se quita.** El patrón del lector `viirs_sdr` termina en `_{source:8s}.h5`, un campo obligatorio de 8 caracteres que es justamente `cspp_dev`; quitarlo hace que el lector rechace todo con `No filenames found for reader: viirs_sdr` (verificado en tahan el 2026-08-13: los 28 SDR de la pasada, y los cuatro renderizados de Level 1 muertos con código 255). La creencia contraria venía de `referencia/test_render_fires.sh`, que es de Active Fire —otro lector, otro patrón— y que además pasa `j01` → `J01`. Cuando se implemente el renderizado de incendios, verificar ese caso por separado en vez de darlo por bueno.
- **XML de RT-STPS**: `run_rt_stps.sh` copia el XML del satélite a un temporal y reescribe con `sed` `<dest>`, `<outputPath>` y `<directory>` a `/output`, porque los XML traen rutas absolutas del host. `generar_xml.py` genera `jpss1.xml` desde tablas de APID/VCID por sensor.
- **Logs**: siempre `/var/log/lanot/polares/<etapa>/` (`rt-stps`, `cspp-sdr`, `cspp-edr`, `polar2grid`, `cadena`), con nombre `YYYYMMDD_HHMMSS_*.log` que incluye el basename de la entrada —salvo los de `cspp-edr/` y `polar2grid/`, que empiezan con la etapa (`atmos_edr_<fecha>_…`, `p2g_<fecha>_…`), y los que crecen sin fin, uno por script de cron (`cadena/barrido.log`…)—. Están en `/`, que es chico (100 GB en tahan). **Un criterio, en tres lugares** (2026-12-15): un nombre sin dígitos directamente en la carpeta de su etapa es de los que crecen y lo rota logrotate (`config/logrotate-lanot-polares`, que instala `preparar_servidor.sh`); todo lo demás es de una corrida, lo archiva `archivar.sh` (serie `logs`) y lo borra `limpiar.sh` a los 90 días (modo `logs` de `retencion.tsv`). Un log nuevo debe caer en uno de los dos lados; si el criterio cambia, en los tres. **Las estadísticas no deben salir de ellos** sino del registro en `/data/registro/polares/` (un TSV por tabla y por día UTC, que escriben los propios scripts; en construcción, estado "2026-12-15"): si se necesita un dato nuevo para estadísticas, se agrega ahí, no se parsea del log.
- **Estado ("ya procesado")**: marcador `<archivo_de_entrada>.done` en `/data/output/jpss/state/<etapa>/`, escrito **solo** si la etapa terminó con éxito, para que un fallo se reintente solo. Cuidado: el código de salida no basta como criterio de éxito — RT-STPS termina en 0 con un RAW corrupto sin decodificar nada (verificado en tahan), así que hay que exigir además que la etapa haya producido archivos, contados contra una marca de tiempo del inicio de la corrida y no contra el mtime de la entrada. **Y "produjo archivos" tampoco basta: tiene que haber producido todos.** ATMOS terminó en 0 con `completed 24 products of 96` —los gránulos anteriores a las 09 UTC tenían GFS y los de después no— y quedó marcado `ok` (2026-09-24). `run_atmos_edr.sh` exige `M = N` desde el 2026-09-24, y los demás desde el 2026-11-03, cada uno con lo que su driver deja leer (`m_de_n` en `pasadas.sh`; tabla en `docs/estado_y_pendientes.md`, sección "2026-11-03"). Los que el barrido retoma —LSR, CRYO— descartan lo parcial; los demás lo entregan sin marcador, porque borrarlo sería perderlo. ACSPO, que saca un archivo por pasada, sigue con "más de 0". Implementado en **todos** los `run_*.sh`, con la misma forma: autoselección de la entrada más reciente, `--force`, `--help`, validación del ambiente después de decidir si hay trabajo, elección explícita de la unidad de trabajo (los diez scripts de pasada aceptan `-p`/`--pasada` con la clave o cualquier trozo que la identifique, resuelto contra las pasadas que de verdad estén en el directorio; `run_rt_stps.sh` y `run_sdr.sh`, que van por archivo, lo reciben como argumento posicional), conteo de productos contra una marca de tiempo del inicio, duración en el resumen y overrides por variables de entorno (`RTSTPS_*`, `SDR_*`, `ATMOS_*`, `LSR_*`, `CRYO_*`, `ACSPO_*`, `FIRE_*`, `FLOOD_*`, `OMPS_*`, `OMPS_TOS_*`, `HEAP_*`, `L1G_*` para Level 1 y `P2G_*` para Level 2) para poder probar el flujo completo con un `apptainer` simulado, sin tocar `/data`.
- **Unidad de trabajo, según la etapa**: `run_rt_stps.sh` marca por archivo RAW y `run_sdr.sh` por RDR, pero de Level 2 en adelante la entrada es un directorio, así que la unidad es la **pasada**, identificada por satélite, fecha y **hora de inicio** (`j02_d20260922_t204743`): un grupo de SDR del mismo satélite sin huecos de más de 20 min, que forma `scripts/pasadas.sh` —la biblioteca que cargan los diez scripts de pasada y `procesar_pasada.sh`—. **No por órbita**, como fue hasta el 2026-09-22: ese día CSPP numeró `b20040` los SDR de VIIRS de dos sobrevuelos de NOAA-21 separados por una órbita (ATMS y OMPS, con el mismo TLE, sí pusieron `b20041` al segundo), y la segunda pasada heredó los marcadores de la primera —todo Level 2 en `ya estaba`— y su staging habría mezclado las dos. `-p`/`--clave` siguen aceptando las claves viejas con órbita, y avisan si son ambiguas. Cada script enlaza en un staging solo los archivos de esa pasada, porque los drivers de CSPP procesan todo lo que encuentren en el directorio que se les da. Los productos de Level 2 (`JRR-*`, `SurfRefl_*`) no llevan órbita en el nombre: se emparejan por el sello temporal del gránulo, que concatena fecha y hora de inicio (`GMTCO ... d20260811_t1947330` → `JRR ... s202608111947330`). **Al leer ese sello hay que quitar antes el campo de creación** (`_c<sello>`): la fecha aparece dos veces en el nombre y la de creación no es tiempo de observación. Mientras se procesaron crudos de días anteriores dio igual, pero en operación —la antena entrega y se procesa enseguida— las dos fechas coinciden y la de creación gana: el 2026-08-29 eso dejó los ocho AFIMG de una pasada de NPP fuera de la ventana, con la etapa en `ok` y cero incendios publicados. **La órbita tampoco es común entre instrumentos**: el sobrevuelo del 2026-08-11 es `b45236` en los SDR de VIIRS y `b45237` en los de OMPS, cubriendo la misma ventana, así que nunca sirvió para cruzar de uno a otro — para eso, tiempo, que desde el 2026-09-22 es también lo que separa una pasada de otra. No usar la existencia del log como estado: el log también queda cuando el proceso falla, y no es permanente: `limpiar.sh` lo borra a los 90 días (estado, "2026-12-15").
- **Slurm**: los scripts de Level 2 más nuevos (`run_acspo_edr.sh`, `run_active_fire_edr.sh`, `run_cryo_edr.sh`, `run_lsr_edr.sh`) traen cabecera `#SBATCH` y usan `${SLURM_CPUS_PER_TASK:-N}` / `${SLURM_JOB_ID:-$$}` para funcionar igual con o sin Slurm. Los más antiguos no. El clúster con Slurm todavía no está en producción.
- **Comillas dentro de `/bin/bash -c "…"`**: el guion que va dentro del contenedor viaja como **una sola cadena entrecomillada**, así que toda comilla doble interior tiene que ir escapada (`\"`). Una sin escapar cierra la cadena de afuera y lo que sigue queda sujeto a separación de palabras: el guion se parte y `bash` recibe argumentos extra. El síntoma no se parece a la causa —el 2026-08-14 un `echo "--- Fusionando…"` en `run_flood_edr.sh` produjo `Fusionando: -c: line 38: syntax error: unexpected end of file`, donde `Fusionando` era el `$0` del bash de adentro—, y peor: **bash ejecuta lo que va leyendo**, así que CSPP corrió completo y el guion murió después, al llegar al `if` sin `fi`, sin ejecutar el traslado de los productos a la salida. Para verificarlo sin contenedor: sustituir `apptainer exec … /bin/bash -c "…"` por una función que imprima `$#` y confirmar que son **3** argumentos (`/bin/bash`, `-c`, el guion), y pasarle `bash -n` al tercero.
- **Manejo de errores**: bajo `set -euo pipefail` un `EXIT_CODE=$?` después de un `apptainer exec` es código muerto: el script ya abortó y nunca se imprime el mensaje que apunta al log. Hay que usar `... || EXIT_CODE=$?`, como en `run_rt_stps.sh`. Los doce `run_*.sh` **sí usan `set -e`**; lo que los salva es que revisan el código con la forma `… || EXIT_CODE=$?`, no con un `$?` suelto. `procesar_pasada.sh` hace lo mismo con cada etapa, y por eso un fallo no detiene a las demás.

## Flujo de trabajo

**Se trabaja directo sobre `main`, sin ramas ni PR.** `tahan` es servidor de desarrollo, no el que está conectado a la antena, así que la ceremonia de rama + PR solo estorba: el ciclo real es editar aquí, `git push`, `git pull` en tahan y correr el script.

**Desarrollo desde el clon, operación desde `/opt/lanot/polares`** (decidido el 2026-09-22). Las pruebas a mano corren desde el clon, como la persona; lo que corre solo —cron y la recepción— corre como `lanotadm` desde la copia que deja `sudo ./scripts/instalar.sh`. Por eso **un `git pull` en tahan no llega a operación hasta que se reinstala**, y al dar pasos para tahan hay que distinguir si son prueba (clon) u operación (`/opt`). Las dos escriben en los mismos `/data/...`, así que el usuario de pruebas tiene que estar en el grupo de `lanotadm`. `/opt/lanot_shared` es de pruebas de otra persona: no es de esta cadena.

**El `push` lo hace siempre Alejandro, nunca Claude.** No es una formalidad: revisar lo que sale es como se mantiene al tanto de por dónde va el proyecto. Commitear está bien; empujar, no — dejarlo commiteado y avisar.

**Lo que sale del proyecto se firma `Alejandro Aguilar Sierra`**, el nombre oficial con los dos apellidos, que es el que ya llevan los nueve `.def` en su línea `Author`. En inglés la tentación es dejar un solo apellido —los dos reportes al foro de SSEC del 2026-08-24 se enviaron como "Alejandro Sierra"—, pero la forma oficial es la buena. Lo ya enviado **no se retoca**: los textos publicados se conservan tal cual en `docs/reporte_*.md` y `docs/respuesta_*.bbcode`, que son registro de lo que se envió, no borrador.

El README (sección "Contribución") todavía pide lo contrario —rama nueva y PR, porque describe `main` como "la versión operativa conectada a la antena"—. Esa restricción quedó atrás; si algún día `main` vuelve a alimentar la antena, hay que revisarla.
