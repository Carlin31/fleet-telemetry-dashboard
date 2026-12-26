# Operación en Linux

Probado en Ubuntu 24.04 con `systemd`.

```bash
git clone https://github.com/Carlin31/fleet-telemetry-dashboard.git
sudo bash fleet-telemetry-dashboard/ops/instalar.sh
```

El instalador deja el proyecto en `/opt/fleet-telemetry-dashboard`, a nombre de un usuario de sistema `flota`, con contraseñas generadas al azar. Volver a ejecutarlo actualiza el código sin tocar datos ni contraseñas.

| Tarea | Comando |
|---|---|
| Estado | `systemctl status fleet-telemetry` |
| Encender / apagar | `sudo systemctl start fleet-telemetry` / `stop` |
| Bitácora del servicio | `journalctl -u fleet-telemetry -b` |
| Tareas programadas ejecutadas | `journalctl -u cron -b` |
| Avisos del vigilante | `cat /opt/fleet-telemetry-dashboard/ops/vigilante.log` |

Los siguientes se ejecutan desde `/opt/fleet-telemetry-dashboard`:

| Tarea | Comando |
|---|---|
| Revisar ahora | `sudo -u flota make vigilar` |
| Respaldar ahora | `sudo -u flota make backup` |
| Probar el último respaldo | `sudo -u flota make probar-respaldo` |
| Recuperar la base | `sudo -u flota ops/scripts/restaurar_respaldo.sh respaldos/ARCHIVO.sql.gz` |

## Qué corre solo

- **Al encender:** `systemd` levanta los contenedores y espera a que la base y la API estén sanas.
- **Cada 5 minutos:** el vigilante, solo si el servicio debe estar encendido.
- **Diario a las 02:30:** respaldo, con 14 días de retención.
- **Domingos a las 03:00:** el último respaldo se restaura en una base temporal para comprobar que sirve.
- **Cada semana:** rotación de los logs de `ops/`. Los de los contenedores se limitan a 30 MB por servicio.

## Límites conocidos

- Los respaldos se guardan en el mismo disco. En producción deben copiarse a otro equipo.
- En WSL, el servidor solo corre mientras la distribución está abierta, así que las tareas nocturnas no se ejecutan si está cerrada.
