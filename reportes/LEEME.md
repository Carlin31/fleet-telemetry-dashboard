# Reporte en Power BI

`flota.pbix` lee la vista `reporte_diario`: una fila por unidad y día, sin tocar el histórico de posiciones.

## Conexión

1. **Obtener datos → Base de datos PostgreSQL**
2. Servidor: `127.0.0.1:5433` (el `DB_PORT` de `.env`) · Base de datos: `flota`
3. Modo: **Importar**
4. Credenciales: pestaña **Base de datos**, con `POSTGRES_USER` y `POSTGRES_PASSWORD` de `.env`
5. Marca `public.reporte_diario`, pulsa **Cargar** y renombra la tabla a `Reporte`

Una vez importados los datos, se puede diseñar con Docker apagado. Solo hace falta encendido para **Actualizar**.

## Medidas

```dax
Km totales = SUM(Reporte[km])
Horas en movimiento = SUM(Reporte[horas_movimiento])
Total de excesos = SUM(Reporte[excesos])
Unidades activas = DISTINCTCOUNT(Reporte[unidad])
Velocidad media = DIVIDE([Km totales], [Horas en movimiento])
Excesos por 100 km = DIVIDE([Total de excesos], [Km totales]) * 100
```

## Página «Resumen de flota»

| Visual | Contenido | Pregunta que responde |
|---|---|---|
| 4 tarjetas | Km totales, Unidades activas, Horas en movimiento, Total de excesos | ¿Cómo va la flota? |
| Columnas | `dia` · Km totales | ¿Cuánto se recorrió cada día? |
| Barras, 10 primeras | `unidad` · Total de excesos | ¿Con qué unidades hay que hablar? |
| Barras, 10 primeras | `ruta` · Excesos por 100 km | ¿En qué rutas se corre más? |
| Segmentador | `dia` | Filtrar el periodo |

## Cómo leer los datos

- Las horas y los kilómetros dependen de cuánto tiempo estuvo encendido el simulador cada día.
- El día en curso es parcial y se actualiza cada hora. El anterior queda definitivo a partir de la 1:00.
- Los excesos son alertas: como máximo una cada 5 minutos por unidad.
