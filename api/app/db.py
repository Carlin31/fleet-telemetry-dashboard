import os

import psycopg
from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool

DATABASE_URL = os.getenv("DATABASE_URL", "postgresql://flota:flota@localhost:5432/flota")

pool = ConnectionPool(
    DATABASE_URL,
    min_size=1,
    max_size=10,
    kwargs={"row_factory": dict_row},
    open=False,  # se abre en el lifespan de la app, no al importar
)


def get_conn():
    """Dependencia de FastAPI: una conexión por petición, commit al terminar sin error."""
    with pool.connection() as conn:
        yield conn


def base_disponible() -> bool:
    """Abre una conexión nueva, fuera del pool, para que el límite de 2 s también
    cubra una base congelada y no solo una apagada."""
    try:
        with psycopg.connect(DATABASE_URL, connect_timeout=2) as conn:
            conn.execute("SELECT 1")
        return True
    except psycopg.Error:
        return False
