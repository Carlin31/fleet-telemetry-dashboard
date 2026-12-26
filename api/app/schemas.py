from datetime import datetime
from typing import Any

from pydantic import AwareDatetime, BaseModel, Field, field_validator


class UnidadIn(BaseModel):
    clave: str = Field(min_length=1, max_length=20)
    descripcion: str | None = None


class Unidad(UnidadIn):
    id: int
    activa: bool


class LoteUnidades(BaseModel):
    unidades: list[UnidadIn] = Field(min_length=1, max_length=5000)


class PosicionIn(BaseModel):
    clave: str
    lat: float = Field(ge=-90, le=90)
    lon: float = Field(ge=-180, le=180)
    velocidad_kmh: float | None = Field(default=None, ge=0, le=300)
    rumbo: float | None = Field(default=None, ge=0, le=360)
    ts: AwareDatetime | None = None  # con zona horaria; si falta, la base usa now()

    @field_validator("rumbo")
    @classmethod
    def norte_es_cero(cls, v: float | None) -> float | None:
        return 0.0 if v == 360 else v   # hay equipos que reportan el norte como 360


class PosicionCreada(BaseModel):
    id: int
    ts: datetime
    alerta_velocidad: bool


class LotePosiciones(BaseModel):
    # Cada posición se valida por separado en la ruta: si se validaran aquí, un solo dato
    # malo haría rechazar el lote completo
    posiciones: list[Any] = Field(
        min_length=1,
        max_length=1000,
        json_schema_extra={"items": {"$ref": "#/components/schemas/PosicionIn"}},
    )


class PosicionInvalida(BaseModel):
    indice: int
    clave: str | None
    motivo: str


class LoteResultado(BaseModel):
    insertadas: int
    excesos_velocidad: int
    desconocidas: list[str]  # claves que no existen o están inactivas
    invalidas: list[PosicionInvalida]
    fuera_de_ventana: int  # más viejas que la retención o con fecha futura


class UltimaPosicion(BaseModel):
    unidad_id: int
    clave: str
    ts: datetime
    lat: float
    lon: float
    velocidad_kmh: float | None
    rumbo: float | None


class Alerta(BaseModel):
    id: int
    unidad_id: int
    clave: str
    ts: datetime
    tipo: str
    detalle: str | None
    atendida: bool
