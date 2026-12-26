# Arquitectura

## Componentes

| Servicio    | Imagen / código              | Puerto | Función                                                        |
|-------------|------------------------------|--------|----------------------------------------------------------------|
| `db`        | postgis/postgis:16-3.4       | 5433   | Unidades, posiciones, alertas y geocercas                      |
| `osrm`      | osrm-backend 5.27 (opcional) | 5000   | OSRM propio; por defecto se usa el servidor público de FOSSGIS |
| `api`       | `api/` (FastAPI)             | 8000   | Recibe posiciones, genera alertas de velocidad, sirve datos    |
| `simulador` | `simulador/`                 | —      | 1000 unidades virtuales que recorren rutas OSRM y reportan     |
| `web`       | nginx + `web/index.html`     | 8088   | Mapa Leaflet con posiciones y alertas                          |
| `mantenimiento` | `ops/scripts/mantenimiento.sh` | —  | Particiones diarias de `posiciones` y resumen para reportes    |

## Simulador

- Toma la lista de ciudades de `config.yaml` y forma pares a no más de `distancia_maxima_km` en línea recta.
- A cada unidad le asigna un par al azar. Obtiene una ruta por par, no una por unidad, y las unidades que comparten par comparten la ruta.
- Las rutas salen de la caché (`rutas.json`, en el volumen `rutas`). Las que faltan se piden a OSRM (`OSRM_URL`) una a la vez, con `OSRM_PAUSA_S` de separación (1.1 s para el servidor público, que permite 1 petición/s), y se guardan en la caché.
- Antes de guardar cada ruta se descartan los puntos a menos de 50 m del anterior. En CDMX–Guadalajara eso quita ~26 % de los puntos y la distancia cambia menos de 1 km.
- Cada unidad empieza en un punto al azar de su ruta y va y viene entre las dos ciudades.
- Al arrancar registra la flota con `POST /unidades/lote`. Las claves que ya existen se ignoran.
- En cada ciclo manda todas las posiciones con `POST /posiciones/lote`, en lotes de `tamano_lote`.

## Flujo de una posición

1. `POST /posiciones/lote` recibe hasta 1000 posiciones y las inserta en un solo `INSERT … SELECT FROM unnest(…)`.
2. Si una velocidad supera `VELOCIDAD_MAXIMA`, la API crea una alerta `exceso_velocidad`. Crea como máximo una cada 5 min por unidad.
3. El trigger `posiciones_actual` actualiza `posicion_actual`, que tiene una fila por unidad.
4. El trigger `posiciones_zona_restringida` revisa las geocercas restringidas. Hoy no hay ninguna, así que no genera alertas y casi no cuesta.
5. El mapa consulta `GET /posiciones/ultimas` y `GET /alertas` cada 5 s.

`POST /posiciones` (una sola posición) sigue disponible para dispositivos reales.

## Modelo de datos

- `unidades (id, clave, descripcion, activa)`
- `posiciones (id, unidad_id, ts, geom Point 4326, velocidad_kmh, rumbo)`: histórico, una partición por día (hora de México), con índice por `(unidad_id, ts)`
- `posicion_actual (unidad_id PK, ts, geom, velocidad_kmh, rumbo)`: última posición por unidad
- `alertas (id, unidad_id, ts, tipo, detalle, geom, atendida)`
- `geocercas (id, nombre, tipo base|restringida, geom Polygon 4326)`: vacía por defecto
- `resumen_diario (dia, unidad_id, km, horas_movimiento, velocidad_media, velocidad_maxima, excesos)`: una fila por unidad y día; no se borra
- Vista `reporte_diario`, sobre `resumen_diario`, para Power BI
- Vista `ultimas_posiciones`, sobre `posicion_actual`

## Operación

- **Instalación en un servidor:** `ops/instalar.sh`; guía en [ops/README.md](../ops/README.md)
- **Respaldo diario:** `ops/scripts/respaldo_db.sh` vía cron, retención de 14 días. No incluye el detalle de posiciones. Cada semana `probar_respaldo.sh` lo restaura en una base temporal.
- **Recuperación:** `restaurar_respaldo.sh` restaura aparte e intercambia las bases por nombre. Si el respaldo está dañado, la base en uso no se toca.
- **Vigilancia:** `ops/scripts/vigilante.sh` cada 5 min. Revisa disco, API, base, mapa, tamaño y particiones del histórico, y unidades sin reportar. Reinicia la API solo si es ella la que falla, y avisa cuando aparece un problema y cuando se resuelve.
- **Incidentes:** un archivo por incidente en `docs/incidentes/`, usando la plantilla

## Decisiones

- **OSRM público con caché en lugar de OSRM local:** OSRM local con todo México pide 8–12 GB de RAM para preparar el mapa y 4–6 GB para servirlo, demasiado para un equipo de desarrollo. El simulador solo necesita rutas al arrancar, así que con la caché el servidor público se usa una sola vez (~300 peticiones). El contenedor `osrm` sigue disponible con el perfil `osrm-local` para producción o para trabajar sin internet.
- **Sin geocercas por defecto:** la flota opera en todo el país sin zonas limitantes. La tabla y el trigger se quedan para cuando haga falta restringir una zona.
- **Envío en lotes:** 1000 peticiones individuales cada 5 s saturan la API. Con lotes de 250 son 4 peticiones por ciclo.
- **`posicion_actual` separada del histórico:** con ~17 M posiciones al día, buscar la última de cada unidad en `posiciones` cada 5 s sería cada vez más lento.
- **Alertas de geocerca en la base (trigger) y de velocidad en la API:** la geocerca depende de la posición anterior, que ya está en la base. El límite de velocidad es configuración de la API.

- **Particiones diarias en lugar de `DELETE`:** borrar un día es un `DROP TABLE`, que tarda milisegundos y devuelve el espacio. Un `DELETE` de millones de filas es lento y no reduce el archivo.
- **Sin partición `DEFAULT`:** si recibiera filas, impediría crear después la partición de ese día. A cambio, la API descarta las posiciones fuera del periodo que se conserva y dice cuántas fueron (`fuera_de_ventana`).
- **Sin índice GIST en el histórico:** ninguna consulta lo necesitaba; las búsquedas por ubicación usan `posicion_actual`. Quitarlo baja los índices de ~114 a ~81 bytes por fila.
- **Mantenimiento como servicio y no por cron:** funciona igual en Windows, WSL y Linux, y arranca con el resto.

- **Archivos dentro de las imágenes y no montados desde la carpeta:** en Docker Desktop con WSL, los contenedores pueden arrancar antes que la distribución donde está el proyecto y encontrar vacías las carpetas montadas. Ver [el incidente](incidentes/2026-12-24_mapa-vacio-tras-reinicio.md). A cambio, un cambio en `web/` necesita `make up` para verse.

- **El mapa pasa por nginx y no llama directo a la API:** así la clave se queda en el servidor y ya no hace falta CORS abierto a cualquier sitio.
- **Cada posición del lote se valida por separado:** una posición mala se rechaza y se informa, y las demás se guardan. Ver [el incidente](incidentes/2026-12-26_una-unidad-tumba-el-lote.md).
- **Resumen diario para los reportes:** el detalle se borra a los pocos días, así que los indicadores se guardan aparte. Power BI lee mil filas por día en lugar de millones. Un día nunca se borra si su resumen no está cerrado.
- **Kilómetros con filtro:** solo se suman tramos entre reportes separados por 2 minutos o menos y a una velocidad posible (hasta 250 km/h). Así, un equipo que se apaga o salta de lugar no infla el recorrido.

## Pendientes conocidos

- **Una sola clave para todos los equipos:** si se filtra, hay que cambiarla en todos. Con equipos reales convendría una por unidad.
- **Leer no pide clave y el mapa no tiene inicio de sesión:** hoy lo cubre que solo se accede desde el equipo. Antes de abrirlo a internet harían falta usuarios y HTTPS.
- **Las pruebas usan una conexión falsa:** falta probar contra PostGIS real.
