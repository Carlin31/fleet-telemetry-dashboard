#!/usr/bin/env bash
# Instala el proyecto como servicio en Ubuntu 24.04. Se puede repetir: actualiza sin perder datos.
#   sudo bash ops/instalar.sh
set -euo pipefail

REPO="${REPO:-https://github.com/Carlin31/fleet-telemetry-dashboard.git}"
DIR=/opt/fleet-telemetry-dashboard
USUARIO=flota
UNIDADES="${UNIDADES:-200}"

[ "$(id -u)" -eq 0 ] || { echo "Ejecútalo con sudo" >&2; exit 1; }
paso() { echo; echo "==> $*"; }
como_flota() { runuser -u "$USUARIO" -- "$@"; }

paso "Paquetes"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq git curl cron logrotate make openssl > /dev/null
# Respeta un Docker ya instalado: el de Ubuntu y el oficial no pueden convivir
if ! docker compose version > /dev/null 2>&1; then
  apt-get install -y -qq docker.io docker-compose-v2 docker-buildx > /dev/null
fi

paso "Usuario $USUARIO (sin contraseña ni acceso por terminal)"
id "$USUARIO" > /dev/null 2>&1 \
  || useradd --system --user-group --create-home --home-dir /var/lib/flota --shell /usr/sbin/nologin "$USUARIO"
usermod -aG docker "$USUARIO"   # ojo: el grupo docker equivale a ser administrador

paso "Código en $DIR"
if [ -d "$DIR/.git" ]; then
  como_flota git -C "$DIR" pull --ff-only
else
  install -d -o "$USUARIO" -g "$USUARIO" "$DIR"
  como_flota git clone --quiet "$REPO" "$DIR"
fi

if [ ! -f "$DIR/.env" ]; then
  paso "Configuración nueva, con contraseñas al azar"
  sed -e "s/^POSTGRES_PASSWORD=.*/POSTGRES_PASSWORD=$(openssl rand -hex 24)/" \
      -e "s/^API_KEY=.*/API_KEY=$(openssl rand -hex 24)/" \
      -e "s/^UNIDADES=.*/UNIDADES=$UNIDADES/" "$DIR/.env.example" \
    | install -o "$USUARIO" -g "$USUARIO" -m 600 /dev/stdin "$DIR/.env"
fi

paso "Imágenes (la primera vez tarda varios minutos)"
systemctl enable --now docker cron
cd "$DIR"
como_flota docker compose build
como_flota docker compose pull --ignore-buildable

paso "Servicio, tareas programadas y rotación de logs"
install -m 644 ops/systemd/fleet-telemetry.service /etc/systemd/system/fleet-telemetry.service
install -m 644 ops/cron/fleet-telemetry /etc/cron.d/fleet-telemetry
install -m 644 ops/logrotate/fleet-telemetry /etc/logrotate.d/fleet-telemetry
systemctl daemon-reload
systemctl enable fleet-telemetry
systemctl restart fleet-telemetry

paso "Listo"
systemctl --no-pager --lines=0 status fleet-telemetry || true
echo "Mapa: http://localhost:8088"
echo "La primera vez el simulador tarda unos minutos en pedir las rutas:"
echo "  sudo -u $USUARIO docker compose --project-directory $DIR logs -f simulador"
