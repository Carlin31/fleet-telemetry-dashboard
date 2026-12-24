# Reportes

`flota.pbix` es el tablero de Power BI. Se crea y guarda desde Power BI Desktop; no se genera desde código.

## Conexión

1. Obtener datos → Base de datos PostgreSQL
2. Servidor: `localhost:5433` (el `DB_PORT` de `.env`) · Base de datos: `flota` (el contenedor de la base publica el puerto solo en 127.0.0.1)
3. Modo: Import (actualizar a diario después del respaldo)

## Tablas / vistas sugeridas

- `unidades`
- `ultimas_posiciones` (vista)
- `alertas`
- `posiciones` — usa una consulta con filtro de fechas para no importar todo el histórico:

```sql
SELECT unidad_id, ts, velocidad_kmh, ST_Y(geom) AS lat, ST_X(geom) AS lon
FROM posiciones
WHERE ts >= now() - interval '30 days'
```

Más consultas en `db/consultas/ejemplos.sql`.
