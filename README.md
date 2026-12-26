# fleet-telemetry-dashboard

Monitoreo de una flota de 1000 unidades en todo México. Las unidades simuladas recorren rutas reales entre ciudades, calculadas con OSRM, y reportan su posición en lotes a una API. La API las guarda en PostGIS y genera alertas de velocidad. Un mapa Leaflet las muestra.

![Mapa con 1,000 unidades simuladas en movimiento](docs/capturas/mapa.png)

![Reporte de Power BI: kilómetros, rutas y unidades con más excesos](docs/capturas/reporte.png)

```
simulador ──► api (FastAPI) ──► db (PostgreSQL + PostGIS)
    │                ▲
    └──► osrm        └── web (Leaflet)
```

## Requisitos

- Docker y Docker Compose v2
- `make`
- Internet la primera vez que arranca el simulador
- Aproximadamente 1 GB de RAM para los contenedores, más lo que reserve Docker Desktop

## Arranque rápido

**Windows (PowerShell, sin make):**

```powershell
Copy-Item .env.example .env   # cambia POSTGRES_PASSWORD y pon API_KEY
.\tareas.ps1 up               # levanta todo
.\tareas.ps1 logs             # sigue el avance (Ctrl+C para salir)
```

Si PowerShell bloquea el script: `powershell -ExecutionPolicy Bypass -File .\tareas.ps1 up`.
`tareas.ps1` acepta lo mismo que el Makefile: `up`, `down`, `logs`, `estado`, `test`, `backup`, `up-osrm-local`.

**Linux / macOS:**

```bash
cp .env.example .env          # edita la contraseña y pon API_KEY
make up                       # levanta todo
```

- Mapa: http://localhost:8088
- API: http://localhost:8000/docs

Al arrancar, el simulador obtiene las rutas, da de alta las unidades `UNI-0001` … `UNI-1000` y empieza a reportar. El tamaño de la flota, las ciudades y el intervalo se cambian en [simulador/config.yaml](simulador/config.yaml).

## Rutas: OSRM público, con caché

El simulador pide las rutas al servidor OSRM público de FOSSGIS (`routing.openstreetmap.de`), así que no hace falta instalar ni procesar el mapa en tu equipo. Solo lo usa **al arrancar**:

- **Primer arranque:** unas 300 rutas a 1 petición por segundo, que es el límite del servidor. Tarda unos **5–6 min**. Sigue el avance con `make logs`.
- **Siguientes arranques:** las rutas salen del volumen `rutas` y no se hace ninguna petición. Si cambias ciudades o `distancia_maxima_km`, solo se piden las rutas nuevas.
- **Si el servidor no responde:** el simulador reintenta. Si se interrumpe a medias, lo ya descargado queda guardado.

Es un servicio gratuito y sin garantía de disponibilidad. Úsalo para desarrollo y pruebas, no en producción.

### OSRM propio (opcional)

Para producción, o para no depender de internet, usa tu propio OSRM. Necesita bastante RAM: unos 8–12 GB para preparar el mapa una vez y 4–6 GB para servirlo.

```bash
bash osrm/preparar_osrm.sh                # una sola vez
# en .env: OSRM_URL=http://osrm:5000  y  OSRM_PAUSA_S=0
make up-osrm-local
```

## Instalarlo en un servidor

En Ubuntu 24.04, `sudo bash ops/instalar.sh` lo deja como servicio de `systemd`, con vigilancia y respaldos programados. Detalles en [ops/README.md](ops/README.md).

## Seguridad

- **Escribir exige clave.** Registrar unidades o posiciones y atender alertas requiere el encabezado `X-API-Key` con el `API_KEY` de `.env`. Sin clave configurada, la API no arranca.
- **La clave no llega al navegador.** El mapa habla con nginx, que solo deja pasar lecturas y la acción de atender una alerta, a la que añade la clave.
- **Solo accesible desde el equipo.** La base, la API y el mapa escuchan en `127.0.0.1`. Se cambia con `BIND_IP`.

```bash
curl -X POST http://localhost:8000/posiciones \
  -H "X-API-Key: $API_KEY" -H "Content-Type: application/json" \
  -d '{"clave": "UNI-0001", "lat": 18.89, "lon": -96.93, "velocidad_kmh": 60}'
```

## Comandos

| Comando       | Qué hace                                  |
|---------------|-------------------------------------------|
| `make up`     | Construye y levanta los servicios         |
| `make down`   | Detiene los servicios                     |
| `make logs`   | Sigue los logs                            |
| `make backup` | Respaldo de la base en `respaldos/`       |
| `make probar-respaldo` | Restaura el último respaldo en una base temporal |
| `make test`   | Corre las pruebas de la API               |
| `make vigilar`| Revisa API, base, mapa, disco y unidades  |
| `make migrar` | Actualiza una base creada con una versión anterior |

## Volumen de datos

Con 1000 unidades cada 5 s entran unas 200 posiciones por segundo, es decir unos 17 millones de filas al día. Eso son unos 3 GB por cada 24 horas encendido.

La tabla `posiciones` se divide en una partición por día. El servicio `mantenimiento` crea las siguientes y borra las que pasan de `RETENCION_DIAS` (3 por defecto, en `.env`), así que el histórico se mantiene por debajo de unos 13 GB aunque la flota reporte sin parar. Antes de borrar un día, `mantenimiento` guarda su resumen por unidad (kilómetros, horas en movimiento, velocidades y excesos) en `resumen_diario`, que alimenta el [reporte de Power BI](reportes/LEEME.md) y se conserva siempre.

El origen de las particiones está en [este incidente](docs/incidentes/2026-12-24_crecimiento-sin-limite.md).

## Estructura

| Carpeta      | Contenido                                              |
|--------------|--------------------------------------------------------|
| `osrm/`      | OSRM propio (opcional): preparación del mapa de México |
| `simulador/` | Flota virtual que reporta posición                     |
| `api/`       | API REST (unidades, posiciones, alertas)               |
| `db/`        | Esquema, geocercas y consultas PostGIS de ejemplo      |
| `web/`       | Mapa en vivo                                           |
| `ops/`       | systemd, cron, respaldo y vigilancia                   |
| `reportes/`  | Tablero de Power BI                                    |
| `docs/`      | Arquitectura, incidentes y capturas                    |

Ver [docs/arquitectura.md](docs/arquitectura.md) para el detalle.
