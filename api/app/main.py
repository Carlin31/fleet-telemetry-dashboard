from contextlib import asynccontextmanager

from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware

from app.db import base_disponible, pool
from app.routers import alertas, posiciones, unidades


@asynccontextmanager
async def lifespan(app: FastAPI):
    pool.open()
    yield
    pool.close()


app = FastAPI(title="fleet-telemetry-dashboard", version="0.1.0", lifespan=lifespan)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],  # el mapa se sirve desde otro puerto; restringir en producción
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(unidades.router)
app.include_router(posiciones.router)
app.include_router(alertas.router)


@app.get("/salud")
def salud():
    """200 si la API y la base responden; 503 si la base no."""
    if not base_disponible():
        raise HTTPException(503, "La base de datos no responde")
    return {"estado": "ok"}
