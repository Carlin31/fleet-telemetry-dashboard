#!/usr/bin/env bash
# Respaldo comprimido de la base. Conserva los últimos DIAS_RESPALDO días.
# No incluye el detalle de posiciones: son varios GB que de todos modos se borran a los
# pocos días. Lo que importa conservar (unidades, alertas, resumen diario) sí va.
set -euo pipefail

RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$RAIZ"
# shellcheck disable=SC1091
set -a; source .env; set +a
DESTINO="${DESTINO:-$RAIZ/respaldos}"
DIAS_RESPALDO="${DIAS_RESPALDO:-14}"

mkdir -p "$DESTINO"
chmod 700 "$DESTINO"
ARCHIVO="$DESTINO/flota_$(date +%Y%m%d_%H%M%S).sql.gz"
trap 'rm -f "$ARCHIVO.tmp"' EXIT

docker compose exec -T db pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" \
  --no-owner --exclude-table-data='public.posiciones_2*' \
  | gzip > "$ARCHIVO.tmp"
mv "$ARCHIVO.tmp" "$ARCHIVO"

# Solo se llega aquí si el respaldo salió bien: nunca borra los viejos si falla el nuevo
find "$DESTINO" -name 'flota_*.sql.gz' -mtime +"$DIAS_RESPALDO" -delete

echo "$(date '+%F %T') respaldo creado: $ARCHIVO ($(du -h "$ARCHIVO" | cut -f1))"
echo "  comprobarlo: ops/scripts/probar_respaldo.sh · recuperarlo: ops/scripts/restaurar_respaldo.sh"
