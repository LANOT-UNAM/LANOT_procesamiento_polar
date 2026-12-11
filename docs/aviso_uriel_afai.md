# Aviso a Uriel: los SDR de VIIRS en /depot dejan de crecer

Borrador del 2026-12-09, sin enviar. Falta poner la fecha de apagado de la rama JPSS vieja en
lugar de [fecha]. Contexto en `estado_y_pendientes.md` ("2026-12-08" y el AFAI histórico).
Al enviarlo, dejar aquí el texto tal como salió y anotar fecha y destinatario.

---

**Asunto:** Los SDR de VIIRS en /depot dejan de crecer el [fecha]

Hola, Uriel:

El [fecha] apagamos la cadena vieja de NOAA-20 en stratus. Te afecta en el AFAI histórico: tus
scripts (`viirs_afai_procesar_rango.sh` y compañía, en `/opt/lanot_shared/scripts`) sacan los
SDR de los tar de `/depot/polar/npp_jpss/viirs`. Esos tar ya no crecen: dejamos de archivarlos
el 8 de diciembre, y desde el apagado ya ni siquiera se generan.

Los SDR más recientes salen de la cadena nueva, en `/data/output/jpss/level1/viirs` de tahan.
Ahí no se guardan para siempre, porque se pueden regenerar. Lo que sí se archiva en
`/depot/polar` son los crudos y el ancillary, y con eso se puede regenerar cualquier pasada
(`/opt/lanot/depot/restaurar.sh` y `scripts/prueba_restauracion.sh`). Desde el 2027 los crudos
quedan sueltos en `/depot/polar/raw/<año>/<JJJ>/`, uno por pasada: se saca solo la que se necesita.

Las preguntas son:

1. ¿Vas a necesitar SDR posteriores al [fecha]? Si es así, vemos cómo te los dejamos: que tus
   scripts lean de `level1/viirs` antes de que se poden, o que regeneres desde los crudos.
2. Tus copias de `run_atmos_edr.sh` y `run_polar2grid_edr.sh` son de mediados de agosto. Desde
   entonces cambiaron cosas, por ejemplo que ATMOS ya no da por buena una pasada incompleta.
   ¿Te sirve que las revisemos juntos?

Antes del [fecha] no cambia nada para ti.

Saludos,
Alejandro
