"""Pruebas sin base de datos: se sustituye get_conn por una conexión falsa
que devuelve respuestas preparadas y registra el SQL ejecutado."""
import os

import pytest
from fastapi.testclient import TestClient

os.environ["API_KEY"] = "clave-de-prueba"  # antes de importar la app

from app.db import get_conn
from app.main import app


class CursorFalso:
    def __init__(self, filas):
        self._filas = filas

    def fetchone(self):
        return self._filas[0] if self._filas else None

    def fetchall(self):
        return self._filas


class ConexionFalsa:
    def __init__(self):
        self.respuestas: list[list[dict]] = []
        self.ejecutado: list[tuple[str, object]] = []

    def execute(self, sql, params=None):
        self.ejecutado.append((sql, params))
        return CursorFalso(self.respuestas.pop(0) if self.respuestas else [])


@pytest.fixture
def conn():
    return ConexionFalsa()


@pytest.fixture
def client(conn):
    app.dependency_overrides[get_conn] = lambda: conn
    # Sin "with": no se ejecuta el lifespan, así que no se abre el pool real
    yield TestClient(app, headers={"X-API-Key": "clave-de-prueba"})
    app.dependency_overrides.clear()
