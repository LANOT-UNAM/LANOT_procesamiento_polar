# Plan: conectar polaracq a la red interna del clúster

**Estado (2026-12-02): POSPUESTO.** No se ha cambiado nada en polaracq, stratus, cirrus ni en los switches.
Se retoma cuando estén resueltas las verificaciones de la sección 3.

**Objetivo:** que el clúster llegue a polaracq por la red interna como `polaracql` = 172.16.5.148, y quitar la conexión de stratus al switch de TeraScan.

**Condiciones:**
- No arriesgar la conexión pública de polaracq (`eno1`, 132.247.103.148).
- No desconectar polaracq del switch de TeraScan.
- Trabajar fuera de un pase de satélite.

## 1. Situación actual

| Equipo | Interfaz | MAC | IP | Uso |
|---|---|---|---|---|
| polaracq (hostname `polaradq`) | `eno1` | 00:01:29:65:26:07 | 132.247.103.148/26 | Red pública. **No tocar** |
| polaracq | `enp2s0` | 00:01:29:65:26:06 | 192.168.124.177/24 | Switch de TeraScan |
| stratus | `eno100` | e4:43:4b:00:57:05 | 192.168.124.211/24 | Switch de TeraScan (la que se quiere quitar) |
| stratus | `enp109s0f0` | a0:36:9f:b5:d1:80 | 172.16.0.1/16 | Clúster (no cambia) |

```
polaracq eno1   ── red pública
polaracq enp2s0 ── switch TeraScan (16 puertos) ── stratus eno100
```

- polaracq solo tiene dos puertos de red y los dos están ocupados; goesacql tiene más, por eso allá fue más fácil.
- `eno1` y `enp2s0` son de 1G como máximo y están enlazados a 1000 Mb/s (`ethtool`, 2026-12-02). Es suficiente: un pase en banda X (~15 Mbps) produce 1 a 2 GB, que se copian en unos 10 a 20 s.
- 172.16.5.148 sigue el esquema de la rama de adquisición (mismo último octeto que la IP pública). El 2026-12-02 no respondía a ping y no estaba en `cirrus:/etc/hosts`.

### Flujo de los crudos (operación)
Fuente: esta carpeta (`README.md`, `terascan/system.config`) y `docs/plan_operacion_datawork.md`.

```
polaracq: watchpolar.sh (inotifywait, CLOSE_WRITE) -> copypolar.sh
   -> scp a lanotadm@192.168.124.211 (stratus eno100):/data/input/polar/raw/
   -> ssh a stratus: recibe.sh -> cadena vieja (cspp.sh, metop2.sh)
                               -> cp a /datawork (NFS) -> ssh a tahan: recibe.sh (cadena nueva)
```

- La copia **sí usa `eno100` de stratus**. No desconectarlo hasta que el reemplazo esté probado con pases completos.
- La inicia polaracq, así que la IP que hay que cambiar está en `copypolar.sh`, en polaracq. La versión nueva, **probada solo con ssh/scp simulados y sin instalar**, está en `watchpolar/copypolar.sh`; el original no se versiona (sigue en polaracq, y hay copia en el Dropbox, `servidores/adquisicion polar/copypolar/`).
- stratus ya resuelve el nombre `polaracql` (2026-12-02), seguramente a 192.168.124.177 en su `/etc/hosts`: hay que cambiarlo a 172.16.5.148 al migrar.
- Latencia medida entre el cierre del crudo y la señal en stratus: 12 s en promedio (máximo 635 s).
- Crudos de 0.8 a 1.4 GB (NPP, NOAA-20); el primero de NOAA-21, 2.4 GB (~22 s a 1G).
- Una tarjeta 10G no se justifica: la escritura a `/datawork` se midió en ~20 MB/s (una sola medida, 2026-10-14), muy por debajo de 1G. Un crudo de 2.4 GB tardaría ~2 min ahí.
- El plan de operación (fase 0.4) ya pide polaracq en la 172 con copia directa a tahan, y mantener en paralelo la copia a stratus mientras viva la cadena vieja.

## 2. Lo que ya sabemos y lo que falta

- **Confirmado: los receptores se controlan por la red de TeraScan.** `system.config`: HRD200 en 192.168.124.170:10001 y LRD200 en 192.168.124.171:10001. `enp2s0` no se puede mover de ese switch.
- Falta: si la red pública pasa por el switch de TeraScan (solo importa para la opción A).
- Falta: si algo más en stratus usa 192.168.124.x, además de la copia de crudos.

## 3. Verificaciones (no cambian nada)

### En el rack
- [ ] Seguir el cable de `eno1`: ¿a qué switch llega?
- [ ] Anotar qué hay en cada puerto del switch de TeraScan.
- [ ] Confirmar que no haya otro cable entre ese switch y el clúster (bucle).
- [ ] Confirmar a la vista las ranuras PCIe libres de polaracq (opción B). Según `lspci` (2026-12-02):
  - Puerto PCIe `00:1c.0` (bus 01) x4 y sin nada conectado (`Width x4`, `PresDet-`): corresponde a la ranura x4 del diagrama de SeaSpace. **Es la preferida**, porque ya tiene reservado el bus 01 y `enp2s0` (bus 02) conservaría su nombre.
  - No aparece nada en la x16 (`00:01.0`): parece libre, pero usarla puede recorrer los buses y renombrar `enp2s0`, y en algunos BIOS afecta al video integrado.
  - Ocupadas: frame sync EDT en una PCI (`06:06.0`) y tarjeta serial Exar, al parecer en una PCIe (`04:00.0`).
- [ ] Ver si hay un puerto libre en switch01 y si alcanza el cable.
- [ ] Confirmar que switch01 (10GBASE-T) acepte enlaces de 1G; al conectar, revisar con `show interface status`.

### En polaracq
- [ ] Equipos en la red de TeraScan, de preferencia durante un pase:
  ```bash
  ip neigh show dev enp2s0
  ss -tnp | grep 192.168.124
  ps aux | grep -i ptyP
  ```
- [ ] ¿Se ve tráfico público en `enp2s0`? Si aparecen 132.247.103.x, las redes están unidas. Que no aparezcan no lo descarta: revisar también el cable.
  ```bash
  sudo timeout 120 tcpdump -nni enp2s0 arp
  ```
- [ ] Guardar la configuración actual:
  ```bash
  (ip a; ip route; nmcli con show; nmcli dev show) > ~/red_antes.txt
  ```
- [x] Tarjetas de red (`lspci`, 2026-12-02): las dos son Intel, 82579LM (`eno1`) y 82574L (`enp2s0`)
- [x] Ancho y ocupación de las ranuras PCIe (2026-12-02: x4 libre; los otros tres puertos, x1 y ocupados), como root (no tiene `dmidecode` y no hace falta instalarlo):
  ```bash
  for p in 00:1c.0 00:1c.4 00:1c.6 00:1c.7; do echo "== $p"; lspci -vv -s $p | grep -E 'Root Port|LnkCap:|LnkSta:|SltSta:|PresDet'; done
  ```

### En stratus
- [ ] Qué depende de la red vieja:
  ```bash
  sudo grep -rnI "192\.168\.124" /etc /var/spool/cron /home/lanotadm 2>/dev/null
  ss -tnp | grep 192.168.124
  mount | grep 192.168.124
  ```

## 4. Opciones

| | A. Unir el switch de TeraScan a switch01 | B. Tercera tarjeta de red en polaracq |
|---|---|---|
| Cómo | El cable de `eno100` de stratus pasa a switch01; `enp2s0` queda con dos IP | Puerto nuevo, directo a switch01 |
| A favor | Sin hardware nuevo y sin apagar polaracq | Las redes pública, TeraScan y clúster quedan separadas |
| En contra | TeraScan y el clúster comparten red; el DHCP de cirrus llega a los equipos de TeraScan | Comprar tarjeta (basta 1G, p. ej. Intel i210 PCIe x1, controlador `igb`), apagar polaracq y revisar compatibilidad |

**Recomendación (2026-12-02): opción B.**
- Los receptores quedan aislados. Con A, los módulos de red que los controlan compartirían red con todo el clúster.
- La copia actual a stratus sigue funcionando mientras se prueba la nueva.
- No depende de por dónde pase `eno1` ni toca la red de TeraScan.
- Hay una ranura PCIe x4 libre y basta una tarjeta de 1G.

La opción A queda de respaldo, y solo si la red pública **no** pasa por el switch de TeraScan.

## 5. Ejecución

### Común: cirrus (root)
- [ ] `/etc/hosts`: agregar `172.16.5.148  polaracql`

La entrada `host polaracq` en `dhcpd.conf.propuesto` (en el Dropbox, `servidores/cirrus/`) **no está aplicada**. Tiene la MAC de `enp2s0`; con la opción B hay que poner la de la tarjeta nueva. La IP en polaracq será fija, para no depender de cirrus, así que la entrada solo serviría de registro.

### Opción A
1. [ ] En polaracq, como root, agregar la IP sin quitar la actual:
   ```bash
   CON=$(nmcli -g GENERAL.CONNECTION dev show enp2s0); echo "$CON"
   nmcli con mod "$CON" +ipv4.addresses 172.16.5.148/16
   nmcli dev reapply enp2s0
   ip -4 a show enp2s0; ip route
   ```
   Deben verse las dos IP y `default` debe seguir por `eno1`.
2. [ ] Tener listo `copypolar.sh` con 172.16.0.1 en lugar de 192.168.124.211: al mover el cable, la IP vieja de stratus deja de responder.
3. [ ] Pasar el cable de `eno100` de stratus a switch01 y reiniciar la copia con la IP nueva.
4. [ ] Hacer las pruebas de la sección 6.

### Opción B
1. [ ] Apagar polaracq fuera de un pase e instalar la tarjeta.
2. [ ] Al encender, revisar que `eno1` y `enp2s0` conserven nombre e IP: una tarjeta PCIe nueva puede renumerar `enp2s0`.
3. [ ] Configurar el puerto nuevo, sin gateway:
   ```bash
   nmcli con add type ethernet ifname <NUEVA> con-name lanot ipv4.method manual ipv4.addresses 172.16.5.148/16 ipv4.never-default yes ipv6.method ignore
   ```
4. [ ] Conectarlo a switch01 y hacer las pruebas de red de la sección 6.
5. [ ] Como `teradm`, comprobar las llaves: `ssh -o BatchMode=yes lanotadm@172.16.0.1 hostname` (stratus) y lo mismo hacia tahan, que necesita una llave nueva.
6. [ ] En `copypolar.sh` (versión nueva), cambiar 192.168.124.211 por 172.16.0.1.
   La copia directa a tahan (`directo=172.16.0.9`) se activa aparte y **solo al quitar el reenvío a tahan del `recibe.sh` de stratus**; si no, cada pasada se procesa dos veces.
7. [ ] Tras varios pases sin fallas, desconectar `eno100` de stratus.

## 6. Pruebas
- [ ] La IP pública 132.247.103.148 responde y `default` sigue por `eno1`.
- [ ] `ping 172.16.5.148` desde cirrus y stratus.
- [ ] polaracq ve los mismos equipos de TeraScan que antes.
- [ ] Se recibe un pase completo y el crudo llega solo a la cadena, con su aviso.
- [ ] En stratus, lo que usaba 192.168.124.177 ya usa `polaracql`. Solo entonces, desactivar `eno100` en su configuración.

## 7. Regreso
- **Opción A:** regresar el cable a `eno100` de stratus. Para quitar la IP:
  `nmcli con mod "$CON" -ipv4.addresses 172.16.5.148/16 && nmcli dev reapply enp2s0`
- **Opción B:** desconectar el puerto nuevo y volver a conectar `eno100` de stratus.
