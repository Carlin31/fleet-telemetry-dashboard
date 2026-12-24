#!/usr/bin/env bash
# Descarga el mapa completo de México de OpenStreetMap y lo procesa para OSRM
# (perfil de automóvil, algoritmo MLD).
#
# Recursos aproximados: ~1 GB de descarga, 8–12 GB de RAM durante osrm-extract
# y varios GB de disco para los archivos .osrm*. Tarda de 20 a 60 min según el equipo.
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)/data"
URL="https://download.geofabrik.de/north-america/mexico-latest.osm.pbf"
OSRM_IMG="ghcr.io/project-osrm/osrm-backend:v5.27.1"

mkdir -p "$DIR"
cd "$DIR"

# OSRM nombra sus archivos según el .pbf de entrada: mexico.osm.pbf -> mexico.osrm*
if [ ! -f mexico.osm.pbf ]; then
  echo ">> Descargando México..."
  curl -L --fail -o mexico.osm.pbf.part "$URL"
  mv mexico.osm.pbf.part mexico.osm.pbf
fi

echo ">> Procesando con OSRM (esto tarda)..."
docker run --rm -v "$DIR:/data" "$OSRM_IMG" osrm-extract -p /opt/car.lua /data/mexico.osm.pbf
docker run --rm -v "$DIR:/data" "$OSRM_IMG" osrm-partition /data/mexico.osrm
docker run --rm -v "$DIR:/data" "$OSRM_IMG" osrm-customize /data/mexico.osrm

echo ">> Listo: $DIR/mexico.osrm"
