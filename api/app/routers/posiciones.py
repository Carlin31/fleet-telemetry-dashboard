import logging
import os
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException
from pydantic import ValidationError

from app.db import get_conn
from app.schemas import (
    LotePosiciones,
    LoteResultado,
    PosicionCreada,
    PosicionIn,
    UltimaPosicion,
)
from app.seguridad import exigir_clave

router = APIRouter(prefix="/posiciones", tags=["posiciones"])
log = logging.getLogger("uvicorn.error")

VELOCIDAD_MAXIMA = float(os.getenv("VELOCIDAD_MAXIMA", "80"))
RETENCION = timedelta(days=int(os.getenv("RETENCION_DIAS", "3")))
ADELANTO_MAXIMO = timedelta(hours=1)  # tolerancia para equipos con el reloj adelantado


def _en_ventana(p: PosicionIn) -> bool:
    """Solo hay particiones para los días que se conservan. Sin este filtro, un equipo
    con la fecha mal puesta haría fallar el INSERT del lote completo."""
    if p.ts is None:
        return True
    ahora = datetime.now(timezone.utc)
    return ahora - RETENCION <= p.ts <= ahora + ADELANTO_MAXIMO


def _separar(datos: list) -> tuple[list[PosicionIn], list[dict]]:
    """Valida una por una: las correctas se guardan aunque otras vengan mal."""
    buenas, malas = [], []
    for i, dato in enumerate(datos):
        try:
            buenas.append(PosicionIn.model_validate(dato))
        except ValidationError as e:
            error = e.errors()[0]
            clave = dato.get("clave") if isinstance(dato, dict) else None
            malas.append({
                "indice": i,
                "clave": str(clave)[:20] if clave is not None else None,
                "motivo": f"{'.'.join(map(str, error['loc']))}: {error['msg']}",
            })
    return buenas, malas


def _es_exceso(p: PosicionIn) -> bool:
    return p.velocidad_kmh is not None and p.velocidad_kmh > VELOCIDAD_MAXIMA


def _alerta_velocidad(conn, unidad_id: int, ts: datetime | None, p: PosicionIn):
    """Crea alerta de exceso de velocidad; máximo una por unidad cada 5 minutos."""
    conn.execute(
        """WITH d AS (SELECT COALESCE(%(ts)s::timestamptz, now()) AS ts)
           INSERT INTO alertas (unidad_id, ts, tipo, detalle, geom)
           SELECT %(u)s, d.ts, 'exceso_velocidad', %(det)s,
                  ST_SetSRID(ST_MakePoint(%(lon)s, %(lat)s), 4326)
           FROM d
           WHERE NOT EXISTS (
               SELECT 1 FROM alertas a
               WHERE a.unidad_id = %(u)s AND a.tipo = 'exceso_velocidad'
                 AND a.ts > d.ts - interval '5 minutes')""",
        {
            "u": unidad_id,
            "ts": ts,
            "det": f"{p.velocidad_kmh:.0f} km/h (límite {VELOCIDAD_MAXIMA:.0f})",
            "lon": p.lon,
            "lat": p.lat,
        },
    )


@router.post("", response_model=PosicionCreada, status_code=201, dependencies=[Depends(exigir_clave)])
def registrar(p: PosicionIn, conn=Depends(get_conn)):
    if not _en_ventana(p):
        raise HTTPException(422, "Fecha fuera del periodo que se conserva")
    unidad = conn.execute(
        "SELECT id FROM unidades WHERE clave = %s AND activa", (p.clave,)
    ).fetchone()
    if not unidad:
        raise HTTPException(404, f"Unidad {p.clave} no existe o está inactiva")

    nueva = conn.execute(
        """INSERT INTO posiciones (unidad_id, ts, geom, velocidad_kmh, rumbo)
           VALUES (%s, COALESCE(%s, now()), ST_SetSRID(ST_MakePoint(%s, %s), 4326), %s, %s)
           RETURNING id, ts""",
        (unidad["id"], p.ts, p.lon, p.lat, p.velocidad_kmh, p.rumbo),
    ).fetchone()

    exceso = _es_exceso(p)
    if exceso:
        _alerta_velocidad(conn, unidad["id"], nueva["ts"], p)

    return {"id": nueva["id"], "ts": nueva["ts"], "alerta_velocidad": exceso}


@router.post("/lote", response_model=LoteResultado, status_code=201, dependencies=[Depends(exigir_clave)])
def registrar_lote(lote: LotePosiciones, conn=Depends(get_conn)):
    """Hasta 1000 posiciones en una sola petición y un solo INSERT. Las que vienen mal
    se devuelven en `invalidas`, sin afectar a las demás."""
    recibidas, invalidas = _separar(lote.posiciones)
    if invalidas:
        log.warning("posiciones inválidas: %d de %d; primera: %s",
                    len(invalidas), len(lote.posiciones), invalidas[0])
    if not recibidas:
        raise HTTPException(422, "Ninguna posición del lote es válida")

    claves = sorted({p.clave for p in recibidas})
    ids = {
        f["clave"]: f["id"]
        for f in conn.execute(
            "SELECT id, clave FROM unidades WHERE clave = ANY(%s) AND activa", (claves,)
        ).fetchall()
    }
    conocidas = [p for p in recibidas if p.clave in ids]
    validas = [p for p in conocidas if _en_ventana(p)]

    if validas:
        conn.execute(
            """INSERT INTO posiciones (unidad_id, ts, geom, velocidad_kmh, rumbo)
               SELECT u, COALESCE(t, now()), ST_SetSRID(ST_MakePoint(lo, la), 4326), v, r
               FROM unnest(%s::int[], %s::timestamptz[], %s::float8[], %s::float8[],
                           %s::float8[], %s::float8[]) AS x(u, t, lo, la, v, r)""",
            (
                [ids[p.clave] for p in validas],
                [p.ts for p in validas],
                [p.lon for p in validas],
                [p.lat for p in validas],
                [p.velocidad_kmh for p in validas],
                [p.rumbo for p in validas],
            ),
        )

    excesos = [p for p in validas if _es_exceso(p)]
    for p in excesos:
        _alerta_velocidad(conn, ids[p.clave], p.ts, p)

    return {
        "insertadas": len(validas),
        "excesos_velocidad": len(excesos),
        "desconocidas": [c for c in claves if c not in ids],
        "invalidas": invalidas,
        "fuera_de_ventana": len(conocidas) - len(validas),
    }


@router.get("/ultimas", response_model=list[UltimaPosicion])
def ultimas(conn=Depends(get_conn)):
    return conn.execute("SELECT * FROM ultimas_posiciones ORDER BY clave").fetchall()
