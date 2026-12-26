"""Rutas reales con OSRM (servidor público o propio), caché en disco
y utilidades para moverse sobre ellas."""
import json
import math
import os
import time
from bisect import bisect_right
from pathlib import Path

import requests

RADIO_TIERRA_M = 6_371_000

# Identificación genérica: los servidores públicos piden un User-Agent descriptivo
USER_AGENT = "fleet-telemetry-dashboard/0.3 (simulacion de flota, uso no comercial)"


class SinRuta(Exception):
    """OSRM respondió, pero no hay camino por carretera entre los dos puntos."""


def distancia_m(a, b):
    """Haversine entre dos puntos (lat, lon) en metros."""
    lat1, lon1, lat2, lon2 = map(math.radians, (*a, *b))
    h = math.sin((lat2 - lat1) / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin((lon2 - lon1) / 2) ** 2
    return 2 * RADIO_TIERRA_M * math.asin(math.sqrt(h))


def rumbo(a, b):
    """Rumbo en grados (0 = norte, sentido horario) de a hacia b."""
    lat1, lon1, lat2, lon2 = map(math.radians, (*a, *b))
    y = math.sin(lon2 - lon1) * math.cos(lat2)
    x = math.cos(lat1) * math.sin(lat2) - math.sin(lat1) * math.cos(lat2) * math.cos(lon2 - lon1)
    return (math.degrees(math.atan2(y, x)) + 360) % 360


def adelgazar(puntos, separacion_min_m):
    """Quita puntos a menos de separacion_min_m del último conservado.
    Reduce mucho la memoria en carreteras largas sin deformar visiblemente la ruta."""
    if separacion_min_m <= 0 or len(puntos) <= 2:
        return puntos
    salida = [puntos[0]]
    for p in puntos[1:-1]:
        if distancia_m(salida[-1], p) >= separacion_min_m:
            salida.append(p)
    salida.append(puntos[-1])
    return salida


class ClienteOSRM:
    """Pide rutas a OSRM respetando una pausa mínima entre peticiones.

    El servidor público de FOSSGIS permite como máximo 1 petición por segundo.
    """

    def __init__(self, url_base, pausa_s=1.1, reintentos=30, espera_error_s=10):
        self.url_base = url_base.rstrip("/")
        self.pausa_s = pausa_s
        self.reintentos = reintentos
        self.espera_error_s = espera_error_s
        self.sesion = requests.Session()
        self.sesion.headers["User-Agent"] = USER_AGENT
        self._ultima = 0.0
        self.peticiones = 0

    def _esperar_turno(self):
        falta = self.pausa_s - (time.monotonic() - self._ultima)
        if falta > 0:
            time.sleep(falta)
        self._ultima = time.monotonic()

    def ruta(self, origen, destino):
        """Lista de puntos (lat, lon) de la ruta por carretera. Lanza SinRuta si no hay camino."""
        coords = f"{origen[1]},{origen[0]};{destino[1]},{destino[0]}"
        url = f"{self.url_base}/route/v1/driving/{coords}"
        params = {"overview": "full", "geometries": "geojson"}

        for intento in range(1, self.reintentos + 1):
            self._esperar_turno()
            self.peticiones += 1
            try:
                r = self.sesion.get(url, params=params, timeout=60)
            except requests.RequestException as e:
                print(f"[rutas] OSRM no responde (intento {intento}/{self.reintentos}): {e}", flush=True)
                time.sleep(self.espera_error_s)
                continue

            if r.status_code == 429:  # demasiadas peticiones: bajar el ritmo
                print("[rutas] OSRM pidió bajar el ritmo (429); esperando 60 s", flush=True)
                self.pausa_s = max(self.pausa_s, 2.0)
                time.sleep(60)
                continue

            try:
                datos = r.json()
            except ValueError:
                datos = {}
            if r.ok and datos.get("code") == "Ok":
                # GeoJSON viene en [lon, lat]
                return [(lat, lon) for lon, lat in datos["routes"][0]["geometry"]["coordinates"]]
            if datos.get("code") in ("NoRoute", "NoSegment"):
                raise SinRuta(f"{datos['code']}: {origen} -> {destino}")

            print(f"[rutas] OSRM respondió {r.status_code} {datos.get('code')} "
                  f"(intento {intento}/{self.reintentos})", flush=True)
            time.sleep(self.espera_error_s)

        raise RuntimeError(f"No se pudo obtener ruta {origen} -> {destino}")


class CacheRutas:
    """Rutas ya calculadas, guardadas en un JSON para no volver a pedirlas a OSRM."""

    def __init__(self, ruta_archivo):
        self.archivo = Path(ruta_archivo)
        self.datos = {}
        if self.archivo.exists():
            self.datos = json.loads(self.archivo.read_text(encoding="utf-8"))
        self._pendientes = 0

    @staticmethod
    def clave(origen, destino):
        return f"{origen[0]:.5f},{origen[1]:.5f};{destino[0]:.5f},{destino[1]:.5f}"

    def obtener(self, origen, destino):
        """Puntos de la ruta, None si no está en caché. Una entrada [] significa 'sin ruta'."""
        valor = self.datos.get(self.clave(origen, destino))
        return None if valor is None else [tuple(p) for p in valor]

    def guardar(self, origen, destino, puntos, cada=10):
        self.datos[self.clave(origen, destino)] = [[round(a, 5), round(b, 5)] for a, b in puntos]
        self._pendientes += 1
        if self._pendientes >= cada:
            self.escribir()

    def escribir(self):
        if not self._pendientes:
            return
        self.archivo.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.archivo.with_suffix(".tmp")
        tmp.write_text(json.dumps(self.datos, separators=(",", ":")), encoding="utf-8")
        os.replace(tmp, self.archivo)  # escritura atómica: un corte no deja el archivo a medias
        self._pendientes = 0


class Recorrido:
    """Permite consultar la posición a X metros del inicio de una ruta."""

    def __init__(self, puntos):
        if len(puntos) < 2:
            raise ValueError("La ruta necesita al menos dos puntos")
        self.puntos = puntos
        self.acumulado = [0.0]
        for a, b in zip(puntos, puntos[1:]):
            self.acumulado.append(self.acumulado[-1] + distancia_m(a, b))

    @property
    def longitud_m(self):
        return self.acumulado[-1]

    def posicion(self, metros):
        """Devuelve ((lat, lon), rumbo) a 'metros' del inicio."""
        metros = max(0.0, min(metros, self.longitud_m))
        i = min(bisect_right(self.acumulado, metros) - 1, len(self.puntos) - 2)
        a, b = self.puntos[i], self.puntos[i + 1]
        tramo = self.acumulado[i + 1] - self.acumulado[i]
        f = 0.0 if tramo == 0 else (metros - self.acumulado[i]) / tramo
        punto = (a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f)
        return punto, rumbo(a, b)
