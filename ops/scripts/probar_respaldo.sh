#!/usr/bin/env bash
# Restaura un respaldo en una base temporal, cuenta lo recuperado y la borra.
# No toca la base real. Uso: probar_respaldo.sh [archivo]   (por defecto, el más reciente)
set -euo pipefail

RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$RAIZ"
# shellcheck disable=SC1091
set -a; source .env; set +a
DESTINO="${DESTINO:-$RAIZ/respaldos}"
PRUEBA="prueba_respaldo"

ARCHIVO="${1:-$(find "$DESTINO" -name 'flota_*.sql.gz' 2>/dev/null | sort | tail -1)}"
[ -f "$ARCHIVO" ] || { echo "No hay respaldos en $DESTINO" >&2; exit 1; }

sql() { docker compose exec -T db psql -q -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$1" "${@:2}"; }
borrar() { sql postgres -c "DROP DATABASE IF EXISTS $PRUEBA WITH (FORCE)" 2>/dev/null; }
trap borrar EXIT

borrar
sql postgres -c "CREATE DATABASE $PRUEBA TEMPLATE template0"
gunzip -c "$ARCHIVO" | sql "$PRUEBA" > /dev/null 2>&1 \
  || { echo "$(date '+%F %T') FALLA: $ARCHIVO no se pudo restaurar" >&2; exit 1; }

CUENTA="SELECT (SELECT count(*) FROM unidades) || ' unidades, ' || (SELECT count(*) FROM alertas)
  || ' alertas, ' || (SELECT count(*) FROM resumen_diario) || ' resúmenes diarios'"
RECUPERADO=$(sql "$PRUEBA" -Atc "$CUENTA" < /dev/null)
if [[ "$RECUPERADO" == "0 unidades"* ]]; then
  echo "$(date '+%F %T') FALLA: $ARCHIVO se restauró, pero está vacío" >&2
  exit 1
fi
echo "$(date '+%F %T') respaldo restaurado: $(basename "$ARCHIVO")"
echo "  recuperado:  $RECUPERADO"
echo "  base actual: $(sql "$POSTGRES_DB" -Atc "$CUENTA" < /dev/null)"
