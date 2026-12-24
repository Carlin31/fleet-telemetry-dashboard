# 2026-12-24 — El mapa quedó vacío después de reiniciar Docker

- **Detectado:** 2026-12-24 10:38
- **Resuelto:** 2026-12-24 10:49
- **Severidad:** media. La recepción de posiciones siguió funcionando, pero el mapa no cargaba y el servicio de retención estaba detenido.
- **Servicios afectados:** web, mantenimiento

## Qué pasó

Docker dejó de responder durante una construcción y hubo que reiniciarlo junto con WSL. Al volver, los contenedores aparecían como `Up`, pero la carpeta que sirve nginx estaba vacía y `mantenimiento` no había arrancado.

## Cómo se detectó

Al comparar `docker ps` con la lista de servicios se vio que faltaba `mantenimiento`. Al revisar los demás, `ls /usr/share/nginx/html` devolvió `total 0`. El vigilante no lo notó: decía "Todo en orden" porque no revisaba ni el mapa ni las particiones.

## Causa raíz

1. **Del mapa vacío:** `web` y `mantenimiento` usaban archivos montados desde la carpeta del proyecto, que vive dentro de la distribución de WSL. Docker Desktop arrancó los contenedores antes de que esa carpeta estuviera disponible. Es la explicación más probable: `mantenimiento` volvió a funcionar al levantarlo de nuevo con la distribución abierta.
2. **Del bloqueo inicial:** probable falta de memoria. WSL estaba limitado a 2 GB y quedaban 191 MB disponibles, con otros dos contenedores ajenos al proyecto encendidos.

## Qué se hizo para resolverlo

- El mapa y el script de mantenimiento ahora van dentro de sus imágenes, y la caché de rutas en un volumen de Docker. Al arrancar ya no dependen de la carpeta del proyecto.
- Se subió la memoria de WSL a 3 GB y se apagaron los contenedores que no se usaban.

## Acciones para que no se repita

- [x] Que el vigilante revise que el mapa cargue
- [x] Que el vigilante avise si faltan particiones por crear
- [x] Probar un reinicio completo: todo vuelve sin intervención

## Evidencia

```
$ docker compose exec web ls -l /usr/share/nginx/html
total 0

$ free -h
        total   used   free   available
Mem:    1.9Gi  1.7Gi   53Mi       191Mi
```
