#!/usr/bin/env bash
# Recupera la base desde un respaldo. Lo restaura aparte y, solo si salió bien, intercambia
# las bases. La que estaba en uso se conserva con otro nombre.
#   restaurar_respaldo.sh ARCHIVO.sql.gz
set -euo pipefail

ARCHIVO="$(realpath "${1:?Indica el archivo: restaurar_respaldo.sh respaldos/flota_....sql.gz}")"
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$RAIZ"
# shellcheck disable=SC1091
set -a; source .env; set +a
NUEVA="${POSTGRES_DB}_restaurando"
ANTERIOR="${POSTGRES_DB}_antes_$(date +%Y%m%d_%H%M%S)"

sql() { docker compose exec -T db psql -q -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$1" "${@:2}"; }

echo "Se va a reemplazar la base '$POSTGRES_DB' con $(basename "$ARCHIVO")."
read -rp "Escribe SI para continuar: " RESPUESTA
[ "$RESPUESTA" = "SI" ] || { echo "Cancelado"; exit 1; }

echo "1/3 Restaurando en una base aparte"
sql postgres -c "DROP DATABASE IF EXISTS $NUEVA WITH (FORCE)" < /dev/null 2>/dev/null
sql postgres -c "CREATE DATABASE $NUEVA TEMPLATE template0" < /dev/null
gunzip -c "$ARCHIVO" | sql "$NUEVA" > /dev/null

echo "2/3 Intercambiando"
trap 'docker compose up -d --wait' EXIT   # pase lo que pase, el sistema vuelve a encender
docker compose stop api simulador mantenimiento
sql postgres < /dev/null > /dev/null -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity
  WHERE datname = '$POSTGRES_DB' AND pid <> pg_backend_pid()"
sql postgres -c "ALTER DATABASE $POSTGRES_DB RENAME TO $ANTERIOR" < /dev/null
sql postgres -c "ALTER DATABASE $NUEVA RENAME TO $POSTGRES_DB" < /dev/null

echo "3/3 Encendiendo"
echo "La base anterior quedó como '$ANTERIOR'. Cuando confirmes que todo está bien:"
echo "  docker compose exec db psql -U $POSTGRES_USER -d postgres -c 'DROP DATABASE $ANTERIOR'"
