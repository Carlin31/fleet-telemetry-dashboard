#!/usr/bin/env bash
# Revisa la API, la base, el mapa, el disco, las particiones y que las unidades reporten.
# Escribe en el log (y avisa a AVISO_URL, si existe) solo cuando cambia la situación:
# al aparecer un problema y al recuperarse. Termina con 0 si todo está bien, 1 si no.
set -uo pipefail

RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$RAIZ" || exit 1
# shellcheck disable=SC1091
set -a; source .env; set +a

API_URL="${API_URL:-http://localhost:${API_PORT:-8000}}"
WEB_URL="${WEB_URL:-http://localhost:${WEB_PORT:-8088}/}"
MAX_MINUTOS_SIN_REPORTE="${MAX_MINUTOS_SIN_REPORTE:-10}"
DISCO_MAX_PCT="${DISCO_MAX_PCT:-80}"
BASE_MAX_GB="${BASE_MAX_GB:-15}"      # con 3 días de retención no debería pasar de ~13
AVISO_URL="${AVISO_URL:-}"            # opcional: webhook que recibe el campo "mensaje"
LOG="${LOG:-$RAIZ/ops/vigilante.log}"
ESTADO="${ESTADO:-$RAIZ/ops/.vigilante.estado}"

CODIGOS=""   # qué está fallando, para comparar con la revisión anterior
DETALLE=""   # lo mismo, explicado
problema() { CODIGOS+="$1 "; DETALLE+="${DETALLE:+; }$2"; }

consultar() { docker compose exec -T db psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Atc "$1" 2>/dev/null; }

revisar_disco() {  # nombre, porcentaje usado
  if [ -n "$2" ] && [ "$2" -ge "$DISCO_MAX_PCT" ]; then
    problema "disco_$1" "disco de $1 al $2 % (límite $DISCO_MAX_PCT %)"
  fi
}
porcentaje() { awk 'NR==2 {gsub("%", "", $5); print $5}'; }

# 1. Disco. Va primero porque un disco lleno también tira la base.
#    En WSL el disco que importa es C:, donde Docker Desktop guarda sus datos.
EQUIPO="$RAIZ"; [ -d /mnt/c ] && EQUIPO=/mnt/c
revisar_disco equipo "$(df -P "$EQUIPO" | porcentaje)"
revisar_disco docker "$(docker compose exec -T db df -P /var/lib/postgresql/data 2>/dev/null | porcentaje)"

# 2. API y base. 503 = la API vive pero la base no; reiniciar la API no serviría.
CODIGO=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$API_URL/salud")
case "$CODIGO" in
  200) ;;
  503) problema base "la base de datos no responde" ;;
  *)   problema api "la API no responde (código $CODIGO); se reinició"
       docker compose restart api > /dev/null 2>&1 ;;
esac

# Datos rechazados: no tiran nada, así que solo se notan revisando los logs
RECHAZOS=$(docker compose logs --since 5m api 2>/dev/null | grep -cE 'posiciones inválidas|" 422 ')
if [ "$RECHAZOS" -gt 0 ]; then
  problema rechazos "la API rechazó datos $RECHAZOS veces en 5 min; revisa: docker compose logs api"
fi

# 3. Mapa: un nginx sin archivos sigue "Up", pero responde 403
if ! curl -fs --max-time 5 -o /dev/null "$WEB_URL"; then
  problema mapa "el mapa no carga en $WEB_URL"
elif [ "$CODIGO" != "000" ] && ! curl -fs --max-time 5 -o /dev/null "${WEB_URL%/}/api/openapi.json"; then
  problema mapa "el mapa carga, pero no llega a la API"
fi

# 4. Base: tamaño, particiones y unidades calladas (solo si la base responde)
GB=$(consultar "SELECT pg_database_size(current_database()) / 1000000000")
if [ -n "$GB" ]; then
  if [ "$GB" -ge "$BASE_MAX_GB" ]; then
    problema tamano "la base ocupa $GB GB (límite $BASE_MAX_GB); revisa el servicio mantenimiento"
  fi
  # `mantenimiento` crea 3 días por adelantado; si falta pasado mañana, lleva tiempo sin correr
  LISTA=$(consultar "SELECT to_regclass('posiciones_' || to_char(
    (now() AT TIME ZONE 'America/Mexico_City')::date + 2, 'YYYYMMDD')) IS NOT NULL")
  if [ "$LISTA" != "t" ]; then
    problema particiones "faltan particiones por crear; revisa el servicio mantenimiento"
  fi
  CALLADAS=$(consultar "
    SELECT count(*) FROM unidades u LEFT JOIN posicion_actual pa ON pa.unidad_id = u.id
    WHERE u.activa AND (pa.ts IS NULL OR pa.ts < now() - interval '$MAX_MINUTOS_SIN_REPORTE minutes')")
  if [ "${CALLADAS:-0}" -gt 0 ]; then
    problema sin_reporte "$CALLADAS unidades sin reportar en $MAX_MINUTOS_SIN_REPORTE min"
  fi
elif [[ "$CODIGOS" != *base* ]]; then
  problema consulta "no se pudo consultar la base"
fi

# 5. Avisar solo si algo cambió
ANTERIOR=$(cat "$ESTADO" 2>/dev/null || true)
if [ "$CODIGOS" != "$ANTERIOR" ]; then
  MENSAJE="${DETALLE:-todo volvió a la normalidad}"
  echo "$(date '+%F %T') $MENSAJE" >> "$LOG"
  if [ -n "$AVISO_URL" ] && ! curl -fsS --max-time 10 -o /dev/null --data-urlencode "mensaje=$MENSAJE" "$AVISO_URL"; then
    echo "$(date '+%F %T') no se pudo enviar el aviso" >> "$LOG"
  fi
  echo -n "$CODIGOS" > "$ESTADO"
fi

echo "${DETALLE:-Todo en orden}"
[ -z "$CODIGOS" ]
