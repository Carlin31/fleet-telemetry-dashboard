from datetime import datetime, timedelta, timezone

import pytest

AHORA = datetime(2026, 12, 16, 12, 0, tzinfo=timezone.utc)


def test_salud(client, monkeypatch):
    monkeypatch.setattr("app.main.base_disponible", lambda: True)
    r = client.get("/salud")
    assert r.status_code == 200
    assert r.json() == {"estado": "ok"}


def test_salud_falla_sin_base(client, monkeypatch):
    monkeypatch.setattr("app.main.base_disponible", lambda: False)
    assert client.get("/salud").status_code == 503


def test_posicion_latitud_invalida(client):
    r = client.post("/posiciones", json={"clave": "CAM-01", "lat": 95, "lon": -96.9})
    assert r.status_code == 422


def test_posicion_unidad_inexistente(client, conn):
    conn.respuestas = [[]]
    r = client.post("/posiciones", json={"clave": "NO-EXISTE", "lat": 18.89, "lon": -96.93})
    assert r.status_code == 404


def test_posicion_normal_no_genera_alerta(client, conn):
    conn.respuestas = [[{"id": 1}], [{"id": 10, "ts": AHORA}]]
    r = client.post(
        "/posiciones",
        json={"clave": "CAM-01", "lat": 18.89, "lon": -96.93, "velocidad_kmh": 50},
    )
    assert r.status_code == 201
    assert r.json()["alerta_velocidad"] is False
    assert not any("INSERT INTO alertas" in sql for sql, _ in conn.ejecutado)


def test_exceso_de_velocidad_genera_alerta(client, conn):
    conn.respuestas = [[{"id": 1}], [{"id": 11, "ts": AHORA}]]
    r = client.post(
        "/posiciones",
        json={"clave": "CAM-01", "lat": 18.89, "lon": -96.93, "velocidad_kmh": 120},
    )
    assert r.status_code == 201
    assert r.json()["alerta_velocidad"] is True
    assert any("INSERT INTO alertas" in sql for sql, _ in conn.ejecutado)


def test_ultimas_posiciones(client, conn):
    conn.respuestas = [[{
        "unidad_id": 1, "clave": "CAM-01", "ts": AHORA,
        "lat": 18.89, "lon": -96.93, "velocidad_kmh": 40.0, "rumbo": 90.0,
    }]]
    r = client.get("/posiciones/ultimas")
    assert r.status_code == 200
    assert r.json()[0]["clave"] == "CAM-01"


def _pos(clave, vel=50):
    return {"clave": clave, "lat": 19.43, "lon": -99.13, "velocidad_kmh": vel}


def test_lote_inserta_validas_y_reporta_desconocidas(client, conn):
    conn.respuestas = [[{"id": 1, "clave": "UNI-0001"}, {"id": 2, "clave": "UNI-0002"}]]
    r = client.post("/posiciones/lote", json={"posiciones": [
        _pos("UNI-0001"), _pos("UNI-0002"), _pos("UNI-9999"),
    ]})
    assert r.status_code == 201
    assert r.json() == {"insertadas": 2, "excesos_velocidad": 0, "desconocidas": ["UNI-9999"],
                        "invalidas": [], "fuera_de_ventana": 0}
    inserts = [p for sql, p in conn.ejecutado if "INSERT INTO posiciones" in sql]
    assert len(inserts) == 1            # un solo INSERT para todo el lote
    assert inserts[0][0] == [1, 2]      # ids de unidad en orden


def test_una_posicion_mala_no_tumba_el_lote(client, conn):
    conn.respuestas = [[{"id": i, "clave": f"UNI-{i:04d}"} for i in range(200)]]
    lote = [_pos(f"UNI-{i:04d}") for i in range(200)]
    lote[118]["rumbo"] = 400
    r = client.post("/posiciones/lote", json={"posiciones": lote})
    assert r.status_code == 201
    assert r.json()["insertadas"] == 199
    assert [(m["indice"], m["clave"]) for m in r.json()["invalidas"]] == [(118, "UNI-0118")]


@pytest.mark.parametrize("dato", [
    {"velocidad_kmh": 123456},   # no cabe en la columna: tumbaría el INSERT completo
    {"lat": None},
    {"ts": "2026-12-26T12:00:00"},   # sin zona horaria
])
def test_lote_con_todo_invalido_se_rechaza(client, conn, dato):
    r = client.post("/posiciones/lote", json={"posiciones": [_pos("UNI-0001") | dato, "basura"]})
    assert r.status_code == 422
    assert conn.ejecutado == []


def test_rumbo_360_se_guarda_como_0(client, conn):
    conn.respuestas = [[{"id": 1, "clave": "UNI-0001"}]]
    r = client.post("/posiciones/lote", json={"posiciones": [_pos("UNI-0001") | {"rumbo": 360}]})
    assert r.json()["insertadas"] == 1
    insert = next(p for sql, p in conn.ejecutado if "INSERT INTO posiciones" in sql)
    assert insert[5] == [0.0]


def test_lote_descarta_fechas_fuera_de_ventana(client, conn):
    conn.respuestas = [[{"id": 1, "clave": "UNI-0001"}]]
    ahora = datetime.now(timezone.utc)
    fechas = [ahora, ahora - timedelta(days=30), ahora + timedelta(days=2)]
    r = client.post("/posiciones/lote", json={"posiciones": [
        _pos("UNI-0001") | {"ts": f.isoformat()} for f in fechas
    ]})
    assert r.status_code == 201
    assert (r.json()["insertadas"], r.json()["fuera_de_ventana"]) == (1, 2)


def test_posicion_antigua_se_rechaza(client):
    r = client.post("/posiciones", json=_pos("UNI-0001") | {"ts": "2020-01-01T00:00:00Z"})
    assert r.status_code == 422


def test_lote_exceso_genera_alerta(client, conn):
    conn.respuestas = [[{"id": 1, "clave": "UNI-0001"}]]
    r = client.post("/posiciones/lote", json={"posiciones": [_pos("UNI-0001", 120)]})
    assert r.status_code == 201
    assert r.json()["excesos_velocidad"] == 1
    assert any("INSERT INTO alertas" in sql for sql, _ in conn.ejecutado)


def test_lote_sin_unidades_validas_no_inserta(client, conn):
    conn.respuestas = [[]]
    r = client.post("/posiciones/lote", json={"posiciones": [_pos("UNI-9999")]})
    assert r.json()["insertadas"] == 0
    assert not any("INSERT INTO posiciones" in sql for sql, _ in conn.ejecutado)


def test_lote_demasiado_grande(client):
    r = client.post("/posiciones/lote", json={"posiciones": [_pos("UNI-0001")] * 1001})
    assert r.status_code == 422


def test_lote_vacio(client):
    r = client.post("/posiciones/lote", json={"posiciones": []})
    assert r.status_code == 422


def test_alta_masiva_de_unidades(client, conn):
    conn.respuestas = [[{"id": 1}, {"id": 2}]]
    r = client.post("/unidades/lote", json={"unidades": [
        {"clave": "UNI-0001"}, {"clave": "UNI-0002"}, {"clave": "UNI-0003"},
    ]})
    assert r.status_code == 201
    assert r.json() == {"recibidas": 3, "creadas": 2}


def test_atender_alerta_inexistente(client, conn):
    conn.respuestas = [[]]
    r = client.patch("/alertas/999/atender")
    assert r.status_code == 404


@pytest.mark.parametrize("clave", [None, "", "incorrecta"])
@pytest.mark.parametrize("metodo, ruta", [
    ("POST", "/posiciones"),
    ("POST", "/posiciones/lote"),
    ("POST", "/unidades"),
    ("POST", "/unidades/lote"),
    ("PATCH", "/alertas/1/atender"),
])
def test_escribir_exige_clave(client, conn, metodo, ruta, clave):
    client.headers.pop("X-API-Key")
    headers = {} if clave is None else {"X-API-Key": clave}
    assert client.request(metodo, ruta, json={}, headers=headers).status_code == 401
    assert conn.ejecutado == []  # se rechaza antes de tocar la base


def test_leer_no_exige_clave(client):
    client.headers.pop("X-API-Key")
    assert client.get("/posiciones/ultimas").status_code == 200
