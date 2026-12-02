# Recepción

Lo que lleva cada crudo de la antena a las cadenas de procesamiento. Corre **fuera de tahan** y
`scripts/instalar.sh` no lo copia: cada archivo se instala a mano en su servidor.

```
polaracq (teradm)    watchpolar.sh → copypolar.sh
                        │ scp y ssh
stratus (lanotadm)   recibe.sh → cadena vieja (cspp.sh, metop2.sh)
                        │ cp a /datawork/input/polar/raw y ssh
tahan (lanotadm)     scripts/recibe.sh → cadena nueva
```

**Hay dos `recibe.sh`**: el de esta carpeta es el de stratus; el de tahan es `scripts/recibe.sh`.
Un cambio aquí afecta a las dos cadenas, así que se instala fuera de un pase.

| Archivo | Qué es | Notas |
|---|---|---|
| `watchpolar/watchpolar.sh` | Corre **hoy en producción** en polaracq: vigila el passdisk con `inotifywait` y, en cada `CLOSE_WRITE`, llama a `copypolar.sh`. | Es el arranque de toda la cadena, y el plan de operación lo conserva tal cual. Lo que cambia es `copypolar.sh`. |
| `watchpolar/keepruningwatch.sh` | Cron de `teradm` en polaracq (`0 * * * *`) que relanza `watchpolar.sh` si muere. | Desde que existe (junio de 2021), el monitor no ha estado caído más de 12 horas seguidas. Como corre cada hora, una caída puede durar hasta una, y lo que se reciba en ese rato solo lo recupera `copypolar.sh --conciliar`. |
| `watchpolar/copypolar.sh` | La versión **corregida, todavía sin instalar** en polaracq (2026-12-02). Copia cada crudo a stratus y avisa a su `recibe.sh`. La que corre hoy (`referencia/watchpolar/copypolar.sh`) hace lo mismo con un `scp` y un `ssh` sin revisar nada. | Copia con nombre temporal, compara el tamaño y renombra; reintenta cinco veces, deja los errores en `watchlog.txt`, anota lo enviado en `enviados.txt` y **no avisa si la copia no llegó completa**. Trae la copia directa a tahan (`DIRECTO`), apagada: encenderla con el reenvío del `recibe.sh` de stratus todavía activo procesaría cada pasada dos veces. Probada solo con `ssh` y `scp` simulados. |
| `recibe.sh` | El despachador de stratus: recibe un RAW de la antena y lo enruta según la cadena. | Es la entrada de todo el sistema en producción. Desde el 2026-09-22 además **reenvía cada crudo a la cadena nueva**: lo copia a `/datawork/input/polar/raw` con nombre único y avisa por `ssh` al `recibe.sh` de tahan; es el puente hasta que polaracq esté en la red del clúster (plan de `/datawork`, 0.4). El enrutamiento viejo se ajustó ese mismo día al esquema de cadenas nuevo: `chain2` (NOAA-20) y `chain4` (NPP) a `cspp.sh`, `chain6` (METOP) a `metop2.sh`; NOAA-21 solo va a la cadena nueva, y `noaa2` salió. Con él cambiaron también los patrones de `cspp.sh` y la forma en que `metop2.sh` toma su crudo. |
| `terascan/system.config` | Configuración de TeraScan en polaracq, con su `README` de SeaSpace. | Dice qué telemetría tiene cada cadena: el `N` de `chainN` es la sección `[N]`. Es la mitad de `config/cadenas.tsv`; la otra mitad la da `lspass`. |
| `PLAN_CONEXION_POLARACQ.md` | El plan para conectar polaracq a la red interna del clúster y quitar a stratus del switch de TeraScan. | **Pospuesto** (2026-12-02): faltan las verificaciones de su sección 3. |

## Instalar el `copypolar.sh` corregido

En polaracq, como `teradm`, fuera de un pase. El monitor no se reinicia: llama al script de nuevo
con cada crudo.

```bash
cd /home/teradm/watchpolar
md5sum copypolar.sh                     # = referencia/watchpolar/copypolar.sh
cp -p copypolar.sh copypolar.sh.original
# dejar el nuevo aquí como copypolar.sh.nuevo, y entonces:
bash -n copypolar.sh.nuevo && chmod 755 copypolar.sh.nuevo && mv copypolar.sh.nuevo copypolar.sh
./copypolar.sh --conciliar              # la primera vez no envía nada: solo anota desde cuándo
ls -l desde.stratus enviados.txt
crontab -e
```

```
0 * * * *     /home/teradm/watchpolar/keepruningwatch.sh
*/10 * * * *  /home/teradm/watchpolar/copypolar.sh --conciliar
```

La línea de `keepruningwatch.sh` se queda como está. **La corrida a mano no se puede saltar**:
la conciliación solo mira los crudos posteriores a `desde.stratus`, que se crea entonces.

Después del primer pase, `watchlog.txt` debe decir `Copiado` y `Avisado`, sin `CONCILIA`. Un
`CONCILIA` es una pasada que el monitor no pudo enviar. Para regresar: quitar la línea del cron y
`cp -p copypolar.sh.original copypolar.sh`.

Para reenviar a mano una pasada ya enviada: `FORZAR=1 ./copypolar.sh <archivo>`. Los demás ajustes
(`STRATUS`, `DIRECTO`, `INTENTOS`, `HORAS`…) están al inicio del script. Para que valgan también con
el monitor y el cron, se cambian ahí, no en la línea de órdenes.

Qué satélite es cada `chainN` está en `config/cadenas.tsv`, y sale de `terascan/system.config`. El
diseño de la recepción con copia directa a tahan, en `docs/plan_operacion_datawork.md`, 0.4.
