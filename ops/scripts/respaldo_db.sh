#!/usr/bin/env bash
# Respaldo comprimido de la base de datos. Conserva los últimos DIAS_RETENCION días.
set -euo pipefail

RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"
DESTINO="${DESTINO:-$RAIZ/respaldos}"
DIAS_RETENCION="${DIAS_RETENCION:-14}"

cd "$RAIZ"
# shellcheck disable=SC1091
set -a; source .env; set +a

mkdir -p "$DESTINO"
ARCHIVO="$DESTINO/flota_$(date +%Y%m%d_%H%M%S).sql.gz"

docker compose exec -T db pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists \
  | gzip > "$ARCHIVO.tmp"
mv "$ARCHIVO.tmp" "$ARCHIVO"

find "$DESTINO" -name 'flota_*.sql.gz' -mtime +"$DIAS_RETENCION" -delete

echo "$(date '+%F %T') respaldo creado: $ARCHIVO ($(du -h "$ARCHIVO" | cut -f1))"

# Restaurar:
#   gunzip -c respaldos/flota_AAAAMMDD_HHMMSS.sql.gz | docker compose exec -T db psql -U flota -d flota
