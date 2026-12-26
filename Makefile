COMPOSE = docker compose

.PHONY: up up-osrm-local down logs backup probar-respaldo test vigilar migrar osrm

up:
	$(COMPOSE) up -d --build

# Con OSRM propio (requiere osrm/preparar_osrm.sh y OSRM_URL=http://osrm:5000 en .env)
up-osrm-local:
	$(COMPOSE) --profile osrm-local up -d --build

down:
	$(COMPOSE) --profile osrm-local down

logs:
	$(COMPOSE) logs -f --tail=100

backup:
	bash ops/scripts/respaldo_db.sh

# Restaura el último respaldo en una base temporal para comprobar que sirve
probar-respaldo:
	bash ops/scripts/probar_respaldo.sh

test:
	$(COMPOSE) run --rm --no-deps api pytest -q

vigilar:
	bash ops/scripts/vigilante.sh

# Aplica a una base que ya existe los cambios de particiones y resumen (se puede repetir)
migrar:
	$(COMPOSE) exec -T db sh -c 'psql -q -v ON_ERROR_STOP=1 -U "$$POSTGRES_USER" -d "$$POSTGRES_DB"' < db/init/03_particiones_y_resumen.sql

osrm:
	bash osrm/preparar_osrm.sh
