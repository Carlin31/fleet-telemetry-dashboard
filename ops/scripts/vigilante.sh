#!/usr/bin/env bash
# Revisa que la API responda y que las unidades sigan reportando.
# Si la API no responde, reinicia el servicio y deja constancia en el log.
set -uo pipefail

RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"
API_URL="${API_URL:-http://localhost:8000}"
MAX_MINUTOS_SIN_REPORTE="${MAX_MINUTOS_SIN_REPORTE:-10}"
LOG="${LOG:-$RAIZ/ops/vigilante.log}"

registrar() { echo "$(date '+%F %T') $*" >> "$LOG"; }

cd "$RAIZ"

# 1. ¿La API responde?
if ! curl -fsS --max-time 5 "$API_URL/salud" > /dev/null; then
  registrar "API sin respuesta; reiniciando api"
  docker compose restart api
  exit 1
fi

# 2. ¿Hay unidades sin reportar?
# shellcheck disable=SC1091
set -a; source .env; set +a
# Devuelve "N|clave1,clave2,..." (máximo 20 claves para no inundar el log)
RESULTADO=$(docker compose exec -T db psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Atc "
  SELECT count(*) || '|' || coalesce(string_agg(clave, ',' ORDER BY clave) FILTER (WHERE n <= 20), '')
  FROM (
    SELECT u.clave, row_number() OVER (ORDER BY u.clave) AS n
    FROM unidades u
    LEFT JOIN posicion_actual pa ON pa.unidad_id = u.id
    WHERE u.activa
      AND (pa.ts IS NULL OR pa.ts < now() - interval '$MAX_MINUTOS_SIN_REPORTE minutes')
  ) s")

TOTAL="${RESULTADO%%|*}"
CLAVES="${RESULTADO#*|}"
if [ "${TOTAL:-0}" -gt 0 ]; then
  registrar "$TOTAL unidades sin reportar en $MAX_MINUTOS_SIN_REPORTE min (primeras: $CLAVES)"
  exit 2
fi
