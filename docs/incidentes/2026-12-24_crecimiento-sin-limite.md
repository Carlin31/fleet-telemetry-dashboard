# 2026-12-24 — La tabla de posiciones crecía sin límite

- **Detectado:** 2026-12-24 08:58
- **Resuelto:** 2026-12-24 09:24
- **Severidad:** baja. Se detectó antes de que afectara el servicio: quedaban 122 GB libres.
- **Servicios afectados:** db

## Qué pasó

La base llegó a 7,165 MB en ocho días, del 16 al 24 de diciembre, con el equipo encendido solo por ratos. Casi todo estaba en `posiciones`: 3,260 MB de datos y 3,881 MB de índices, unos 34 millones de filas (estimado por tamaño).

## Cómo se detectó

Al revisar `docker ps` se vio que el simulador llevaba días arrancando solo junto con Docker (`restart: unless-stopped`). Se detuvo y se midió la base. No hubo ninguna alerta: el vigilante no revisa el espacio.

Una pista engañosa: `n_live_tup` indicaba solo 91,750 filas. Ese contador es una estadística que puede reiniciarse, por ejemplo tras un apagado no limpio, así que no sirve para contar. El tamaño en disco sí era confiable.

## Causa raíz

1. El histórico no tenía política de retención. Con 1,000 unidades cada 5 s entran unos 17 millones de filas por cada 24 horas encendido, más de 3 GB.
2. El histórico tenía un índice espacial (GIST) que ninguna consulta necesitaba. Contribuía a que los índices pesaran más que los datos.

## Qué se hizo para resolverlo

- `posiciones` se dividió en una partición por día.
- El servicio `mantenimiento` crea las particiones siguientes y borra las que pasan de `RETENCION_DIAS`.
- Se quitó el índice GIST del histórico.
- La API descarta posiciones con fecha fuera del periodo, para que un equipo con el reloj mal no haga fallar un lote completo.

En una prueba con 500,000 filas, el espacio por fila bajó de 215 a 182 bytes (15 %). Con 3 días de retención, el histórico queda por debajo de unos 13 GB aunque la flota reporte sin parar.

## Acciones para que no se repita

- [x] Retención automática del histórico
- [x] Que el vigilante avise cuando el disco pase de 80 % o la base crezca más de lo esperado
- [x] Que `/salud` falle si la base no responde

## Evidencia

```
 base
---------
 7165 MB

      tabla      | filas_aprox |  datos  | indices
-----------------+-------------+---------+---------
 posiciones      |       91750 | 3260 MB | 3881 MB

 primera | 2026-12-16 18:31:21-06
 ultima  | 2026-12-24 08:53:29-06

C:\  476G total, 122G libres (75 % usado)
```
