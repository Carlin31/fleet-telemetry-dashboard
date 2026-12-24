-- Consultas PostGIS de ejemplo. Ejecutar con:
--   docker compose exec db psql -U flota -d flota -f /ruta/ejemplos.sql
-- o copiarlas a un cliente SQL.

-- 1. Última posición de cada unidad
SELECT * FROM ultimas_posiciones;

-- 2. Kilómetros recorridos hoy por unidad
SELECT u.clave,
       round((ST_Length(ST_MakeLine(p.geom ORDER BY p.ts)::geography) / 1000)::numeric, 2) AS km
FROM posiciones p
JOIN unidades u ON u.id = p.unidad_id
WHERE p.ts >= date_trunc('day', now())
GROUP BY u.clave
ORDER BY km DESC;

-- 3. Las 10 unidades más cercanas al Zócalo de la CDMX ahora mismo
--    (<-> usa el índice GIST de posicion_actual; luego se mide en metros reales)
SELECT u.clave,
       round(ST_Distance(pa.geom::geography,
                         ST_SetSRID(ST_MakePoint(-99.1332, 19.4326), 4326)::geography)) AS metros
FROM posicion_actual pa
JOIN unidades u ON u.id = pa.unidad_id
ORDER BY pa.geom <-> ST_SetSRID(ST_MakePoint(-99.1332, 19.4326), 4326)
LIMIT 10;

-- 3b. Unidades por estado (requiere cargar una capa de estados, p. ej. del INEGI,
--     en una tabla estados(nombre, geom MultiPolygon 4326))
-- SELECT e.nombre, count(*)
-- FROM posicion_actual pa JOIN estados e ON ST_Contains(e.geom, pa.geom)
-- GROUP BY e.nombre ORDER BY count(*) DESC;

-- 4. ¿En qué geocerca está cada unidad? (vacía mientras no se definan geocercas)
SELECT u.clave, g.nombre, g.tipo
FROM posicion_actual pa
JOIN unidades u  ON u.id = pa.unidad_id
JOIN geocercas g ON ST_Contains(g.geom, pa.geom);

-- 5. Tiempo dentro de cada geocerca hoy (aprox. por intervalos entre reportes)
WITH r AS (
    SELECT unidad_id, geom, ts,
           lead(ts) OVER (PARTITION BY unidad_id ORDER BY ts) - ts AS duracion
    FROM posiciones
    WHERE ts >= date_trunc('day', now())
)
SELECT u.clave, g.nombre, sum(r.duracion) AS tiempo
FROM r
JOIN geocercas g ON ST_Contains(g.geom, r.geom)
JOIN unidades u  ON u.id = r.unidad_id
GROUP BY u.clave, g.nombre
ORDER BY u.clave, tiempo DESC;

-- 6. Unidades sin reportar en los últimos 10 minutos
SELECT u.clave, pa.ts AS ultimo_reporte
FROM unidades u
LEFT JOIN posicion_actual pa ON pa.unidad_id = u.id
WHERE u.activa AND (pa.ts IS NULL OR pa.ts < now() - interval '10 minutes')
ORDER BY u.clave;

-- 7. Alertas pendientes por tipo
SELECT tipo, count(*) FROM alertas WHERE NOT atendida GROUP BY tipo;

-- 8. Recorrido de una unidad como GeoJSON (para pegar en geojson.io)
SELECT ST_AsGeoJSON(ST_MakeLine(geom ORDER BY ts))
FROM posiciones
WHERE unidad_id = 1 AND ts >= now() - interval '2 hours';
