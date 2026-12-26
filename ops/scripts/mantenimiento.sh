#!/usr/bin/env bash
# Corre dentro del servicio `mantenimiento`: cada hora revisa las particiones y
# actualiza el resumen diario.
# Si la base no responde o la tabla está ocupada, lo registra y reintenta en 10 s.
set -uo pipefail
trap 'exit 0' TERM INT

while true; do
  if cambios=$(psql -v ON_ERROR_STOP=1 -qAt -F ' ' \
      -c "SET lock_timeout = '5s'" \
      -c "SELECT * FROM mantener_particiones(${RETENCION_DIAS:-3})" \
      -c "SELECT 'resumen', * FROM actualizar_resumen()" 2>&1); then
    espera=3600
    [ -n "$cambios" ] && echo "$(date '+%F %T') mantenimiento:"$'\n'"$cambios"
  else
    espera=10
    echo "$(date '+%F %T') ERROR: $cambios" >&2
  fi
  sleep "$espera" &
  wait $!
done
