# Servicio `mantenimiento`: trae psql de la misma imagen que usa la base
FROM postgis/postgis:16-3.4
COPY scripts/mantenimiento.sh /mantenimiento.sh
CMD ["bash", "/mantenimiento.sh"]
