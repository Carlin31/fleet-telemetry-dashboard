COMPOSE = docker compose

.PHONY: up up-osrm-local down logs backup test vigilar osrm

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

test:
	$(COMPOSE) run --rm --no-deps api pytest -q

vigilar:
	bash ops/scripts/vigilante.sh

osrm:
	bash osrm/preparar_osrm.sh
