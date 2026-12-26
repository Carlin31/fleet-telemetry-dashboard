"""Flota virtual: N unidades recorren rutas reales entre ciudades de México
y reportan su posición a la API en lotes."""
import os
import random
import time
from dataclasses import dataclass
from itertools import combinations
from pathlib import Path

import requests
import yaml

from rutas import CacheRutas, ClienteOSRM, Recorrido, SinRuta, adelgazar, distancia_m

API_URL = os.getenv("API_URL", "http://localhost:8000")
# Servidor público de FOSSGIS (máx. 1 petición/s). Para un OSRM propio: http://osrm:5000
API_KEY = os.environ["API_KEY"]
OSRM_URL = os.getenv("OSRM_URL", "https://routing.openstreetmap.de/routed-car")
OSRM_PAUSA_S = float(os.getenv("OSRM_PAUSA_S", "1.1"))
CACHE_RUTAS = os.getenv("CACHE_RUTAS", str(Path(__file__).with_name("cache") / "rutas.json"))
CONFIG = Path(os.getenv("CONFIG", Path(__file__).with_name("config.yaml")))


@dataclass
class Unidad:
    clave: str
    ruta: str
    recorrido: Recorrido
    velocidad_kmh: float
    tope_kmh: float
    avance_m: float = 0.0
    sentido: int = 1  # 1 = ida, -1 = vuelta

    def avanzar(self, segundos, probabilidad_exceso):
        if random.random() < probabilidad_exceso:
            velocidad = random.uniform(90, 115)
        else:
            variada = random.gauss(self.velocidad_kmh, self.velocidad_kmh * 0.10)
            velocidad = min(max(0.0, variada), self.tope_kmh)

        self.avance_m += velocidad / 3.6 * segundos * self.sentido
        largo = self.recorrido.longitud_m
        if self.avance_m >= largo:
            self.avance_m, self.sentido = largo, -1
        elif self.avance_m <= 0:
            self.avance_m, self.sentido = 0.0, 1

        (lat, lon), rumbo = self.recorrido.posicion(self.avance_m)
        if self.sentido == -1:
            rumbo = (rumbo + 180) % 360
        return {
            "clave": self.clave,
            "lat": round(lat, 6),
            "lon": round(lon, 6),
            "velocidad_kmh": round(velocidad, 1),
            "rumbo": round(rumbo, 1) % 360,  # 359.97 se redondea a 360, que es 0
        }


def pares_de_ciudades(ciudades, distancia_maxima_km):
    """Pares (i, j) de ciudades a no más de distancia_maxima_km en línea recta."""
    limite = distancia_maxima_km * 1000
    return [
        (i, j)
        for (i, a), (j, b) in combinations(enumerate(ciudades), 2)
        if distancia_m(a[1:], b[1:]) <= limite
    ]


def calcular_rutas(ciudades, pares, separacion_min_m):
    """Ruta de cada par: primero de la caché en disco, si no, de OSRM (una a la vez,
    respetando el límite del servidor). Omite los pares sin camino."""
    cache = CacheRutas(CACHE_RUTAS)
    osrm = ClienteOSRM(OSRM_URL, pausa_s=OSRM_PAUSA_S)
    faltan = [p for p in pares if cache.obtener(ciudades[p[0]][1:], ciudades[p[1]][1:]) is None]
    if faltan:
        print(f"[sim] {len(pares) - len(faltan)} rutas en caché; pidiendo {len(faltan)} a {OSRM_URL} "
              f"(~{len(faltan) * OSRM_PAUSA_S / 60:.0f} min)", flush=True)

    rutas = {}
    try:
        for par in pares:
            a, b = ciudades[par[0]], ciudades[par[1]]
            puntos = cache.obtener(a[1:], b[1:])
            if puntos is None:
                try:
                    puntos = adelgazar(osrm.ruta(a[1:], b[1:]), separacion_min_m)
                except SinRuta as e:
                    print(f"[sim] sin ruta {a[0]} <-> {b[0]}: {e}", flush=True)
                    puntos = []
                cache.guardar(a[1:], b[1:], puntos)
                if osrm.peticiones % 25 == 0:
                    print(f"[sim] rutas pedidas: {osrm.peticiones}/{len(faltan)}", flush=True)
            if len(puntos) >= 2:
                rutas[par] = Recorrido(puntos)
    finally:
        cache.escribir()  # conserva lo avanzado aunque el proceso se interrumpa
    return rutas


def crear_flota(cfg):
    cu = cfg["unidades"]
    ciudades = cu["ciudades"]
    vmin, vmax = cu["velocidad_kmh"]

    candidatos = pares_de_ciudades(ciudades, cu["distancia_maxima_km"])
    if not candidatos:
        raise SystemExit("Ningún par de ciudades cumple distancia_maxima_km")

    asignados = [random.choice(candidatos) for _ in range(cu["cantidad"])]
    print(f"[sim] {len(candidatos)} pares posibles, {len(set(asignados))} rutas a calcular", flush=True)
    rutas = calcular_rutas(ciudades, sorted(set(asignados)), cu.get("separacion_puntos_m", 50))
    if not rutas:
        raise SystemExit("OSRM no devolvió ninguna ruta")
    disponibles = list(rutas)
    km = sum(r.longitud_m for r in rutas.values()) / 1000
    print(f"[sim] {len(rutas)} rutas listas ({km:,.0f} km en total)", flush=True)

    flota = []
    for n, par in enumerate(asignados, start=1):
        if par not in rutas:  # el par no tuvo ruta: se reasigna
            par = random.choice(disponibles)
        rec = rutas[par]
        flota.append(Unidad(
            clave=f"{cu['prefijo']}-{n:04d}",
            ruta=f"{ciudades[par[0]][0]} ↔ {ciudades[par[1]][0]}",
            recorrido=rec,
            velocidad_kmh=random.uniform(vmin, vmax),
            tope_kmh=cu.get("velocidad_tope_kmh", 78),
            avance_m=random.uniform(0, rec.longitud_m),  # repartidas a lo largo de la ruta
            sentido=random.choice((1, -1)),
        ))
    return flota


def en_lotes(lista, tamano):
    for i in range(0, len(lista), tamano):
        yield lista[i:i + tamano]


def registrar_flota(sesion, flota):
    """Da de alta las unidades en la API (las que ya existen se ignoran)."""
    unidades = [{"clave": u.clave, "descripcion": f"Ruta {u.ruta}"} for u in flota]
    while True:
        try:
            creadas = 0
            for lote in en_lotes(unidades, 1000):
                r = sesion.post(f"{API_URL}/unidades/lote", json={"unidades": lote}, timeout=30)
                r.raise_for_status()
                creadas += r.json()["creadas"]
            print(f"[sim] unidades registradas: {creadas} nuevas, {len(unidades) - creadas} ya existían", flush=True)
            return
        except requests.RequestException as e:
            print(f"[sim] esperando a la API para registrar unidades: {e}", flush=True)
            time.sleep(5)


def main():
    cfg = yaml.safe_load(CONFIG.read_text(encoding="utf-8"))
    if os.getenv("UNIDADES"):  # permite otro tamaño de flota sin editar config.yaml
        cfg["unidades"]["cantidad"] = int(os.environ["UNIDADES"])
    random.seed(cfg.get("semilla"))
    intervalo = cfg.get("intervalo_segundos", 5)
    aceleracion = cfg.get("aceleracion", 1)
    prob_exceso = cfg.get("probabilidad_exceso", 0.0)
    tamano_lote = cfg.get("tamano_lote", 250)

    flota = crear_flota(cfg)
    sesion = requests.Session()
    sesion.headers["X-API-Key"] = API_KEY
    registrar_flota(sesion, flota)

    while True:
        inicio = time.monotonic()
        reportes = [u.avanzar(intervalo * aceleracion, prob_exceso) for u in flota]
        for lote in en_lotes(reportes, tamano_lote):
            try:
                r = sesion.post(f"{API_URL}/posiciones/lote", json={"posiciones": lote}, timeout=30)
                if r.status_code >= 400:
                    print(f"[sim] API respondió {r.status_code}: {r.text[:300]}", flush=True)
                elif r.json().get("invalidas"):
                    print(f"[sim] posiciones rechazadas: {r.json()['invalidas'][:3]}", flush=True)
                elif r.json().get("desconocidas"):
                    print(f"[sim] claves desconocidas: {r.json()['desconocidas'][:10]}", flush=True)
            except requests.RequestException as e:
                print(f"[sim] sin conexión con la API: {e}", flush=True)
                break
        transcurrido = time.monotonic() - inicio
        if transcurrido > intervalo:
            print(f"[sim] el ciclo tardó {transcurrido:.1f} s (> {intervalo} s)", flush=True)
        time.sleep(max(0.0, intervalo - transcurrido))


if __name__ == "__main__":
    main()
