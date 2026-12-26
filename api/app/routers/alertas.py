from fastapi import APIRouter, Depends, HTTPException, Query

from app.db import get_conn
from app.schemas import Alerta
from app.seguridad import exigir_clave

router = APIRouter(prefix="/alertas", tags=["alertas"])


@router.get("", response_model=list[Alerta])
def listar(
    pendientes: bool = True,
    limite: int = Query(100, ge=1, le=1000),
    conn=Depends(get_conn),
):
    return conn.execute(
        """SELECT a.id, a.unidad_id, u.clave, a.ts, a.tipo, a.detalle, a.atendida
           FROM alertas a JOIN unidades u ON u.id = a.unidad_id
           WHERE NOT %s OR NOT a.atendida
           ORDER BY a.ts DESC LIMIT %s""",
        (pendientes, limite),
    ).fetchall()


@router.patch("/{alerta_id}/atender", status_code=204, dependencies=[Depends(exigir_clave)])
def atender(alerta_id: int, conn=Depends(get_conn)):
    fila = conn.execute(
        "UPDATE alertas SET atendida = TRUE WHERE id = %s RETURNING id", (alerta_id,)
    ).fetchone()
    if not fila:
        raise HTTPException(404, "Alerta no encontrada")
