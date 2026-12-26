"""Clave que deben mandar los equipos GPS y el mapa para escribir en la API."""
import os
import secrets

from fastapi import HTTPException, Security
from fastapi.security import APIKeyHeader

# Sin clave la API no arranca: es preferible a quedar abierta por un olvido
API_KEY = os.environ["API_KEY"]
if not API_KEY:
    raise RuntimeError("API_KEY está vacía")

_encabezado = APIKeyHeader(name="X-API-Key", auto_error=False)


def exigir_clave(clave: str | None = Security(_encabezado)) -> None:
    # compare_digest tarda lo mismo acierte o no, así no se puede adivinar por tiempos
    if clave is None or not secrets.compare_digest(clave.encode(), API_KEY.encode()):
        raise HTTPException(401, "Falta el encabezado X-API-Key o es incorrecto")
