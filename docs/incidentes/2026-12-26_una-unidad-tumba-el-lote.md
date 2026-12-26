# 2026-12-26 — Una sola unidad hacía perder el reporte de toda la flota

- **Detectado:** 2026-12-26 13:13
- **Resuelto:** 2026-12-26 13:18
- **Severidad:** media. Se perdían datos sin que nada pareciera fallar.
- **Servicios afectados:** api, simulador

## Qué pasó

La API rechazó con error 422 lotes completos de 200 posiciones porque una de ellas traía un rumbo de 360.0. En la bitácora hay al menos 5 rechazos seguidos: unas 1,000 posiciones perdidas por un solo dato. El mapa seguía mostrando la flota y el vigilante decía "Todo en orden".

## Cómo se detectó

Leyendo los logs del simulador después de instalar el servidor. Ninguna alerta lo habría avisado: el vigilante solo se queja si una unidad pasa 10 minutos sin reportar, y estos huecos eran más cortos.

## Causa raíz

1. **El dato:** el simulador redondeaba el rumbo después de acotarlo. Una unidad que iba casi exactamente al norte, a 359.97°, reportaba 360.0, y la API solo acepta menos de 360.
2. **El efecto:** la API validaba el lote como un todo. Un valor malo anulaba los otros 199, que estaban bien. Este era el problema de fondo: con equipos reales, cualquier GPS defectuoso habría silenciado a los demás de su lote.

Pasaba solo mientras la unidad recorría un tramo hacia el norte, por eso era intermitente.

## Qué se hizo para resolverlo

- La API valida cada posición por separado: guarda las correctas y devuelve las malas con el motivo.
- Un rumbo de 360 se interpreta como 0. El simulador también lo corrige antes de enviar.
- Se agregó un límite a la velocidad (300 km/h). Una lectura absurda no cabía en la columna y habría tirado el lote completo de la misma forma.

## Acciones para que no se repita

- [x] Prueba automática: 200 posiciones, una mala, se guardan 199
- [x] Que el vigilante avise si la API rechaza datos

## Evidencia

```
[sim] unidades registradas: 200 nuevas, 0 ya existían
[sim] API respondió 422: {"detail":[{"type":"less_than",
  "loc":["body","posiciones",118,"rumbo"],
  "msg":"Input should be less than 360","input":360.0}]}
```
