import json

from fastapi import APIRouter, Depends, HTTPException, Query
from psycopg.errors import UniqueViolation

from app.db import get_conn
from app.schemas import LoteUnidades, Unidad, UnidadIn
from app.seguridad import exigir_clave

router = APIRouter(prefix="/unidades", tags=["unidades"])


@router.post("/lote", status_code=201, dependencies=[Depends(exigir_clave)])
def crear_lote(lote: LoteUnidades, conn=Depends(get_conn)):
    """Alta masiva; las claves que ya existen se ignoran."""
    filas = conn.execute(
        """INSERT INTO unidades (clave, descripcion)
           SELECT c, d FROM unnest(%s::text[], %s::text[]) AS x(c, d)
           ON CONFLICT (clave) DO NOTHING
           RETURNING id""",
        ([u.clave for u in lote.unidades], [u.descripcion for u in lote.unidades]),
    ).fetchall()
    return {"recibidas": len(lote.unidades), "creadas": len(filas)}


@router.get("", response_model=list[Unidad])
def listar(conn=Depends(get_conn)):
    return conn.execute(
        "SELECT id, clave, descripcion, activa FROM unidades ORDER BY clave"
    ).fetchall()


@router.post("", response_model=Unidad, status_code=201, dependencies=[Depends(exigir_clave)])
def crear(u: UnidadIn, conn=Depends(get_conn)):
    try:
        return conn.execute(
            """INSERT INTO unidades (clave, descripcion) VALUES (%s, %s)
               RETURNING id, clave, descripcion, activa""",
            (u.clave, u.descripcion),
        ).fetchone()
    except UniqueViolation:
        raise HTTPException(409, f"Ya existe la unidad {u.clave}")


@router.get("/{clave}/recorrido")
def recorrido(clave: str, horas: int = Query(2, ge=1, le=72), conn=Depends(get_conn)):
    """Recorrido de las últimas N horas como GeoJSON LineString."""
    fila = conn.execute(
        """SELECT ST_AsGeoJSON(ST_MakeLine(p.geom ORDER BY p.ts)) AS geojson
           FROM posiciones p JOIN unidades u ON u.id = p.unidad_id
           WHERE u.clave = %s AND p.ts >= now() - make_interval(hours => %s)""",
        (clave, horas),
    ).fetchone()
    if not fila or not fila["geojson"]:
        raise HTTPException(404, "Sin posiciones en ese periodo")
    return {"type": "Feature", "properties": {"clave": clave}, "geometry": json.loads(fila["geojson"])}
