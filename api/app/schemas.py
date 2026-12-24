from datetime import datetime

from pydantic import AwareDatetime, BaseModel, Field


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
    velocidad_kmh: float | None = Field(default=None, ge=0)
    rumbo: float | None = Field(default=None, ge=0, lt=360)
    ts: AwareDatetime | None = None  # con zona horaria; si falta, la base usa now()


class PosicionCreada(BaseModel):
    id: int
    ts: datetime
    alerta_velocidad: bool


class LotePosiciones(BaseModel):
    posiciones: list[PosicionIn] = Field(min_length=1, max_length=1000)


class LoteResultado(BaseModel):
    insertadas: int
    excesos_velocidad: int
    desconocidas: list[str]  # claves que no existen o están inactivas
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
