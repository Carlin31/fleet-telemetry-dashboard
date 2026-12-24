-- Esquema base. Se ejecuta solo la primera vez que arranca el contenedor de PostGIS.
CREATE EXTENSION IF NOT EXISTS postgis;

CREATE TABLE unidades (
    id          SERIAL PRIMARY KEY,
    clave       TEXT NOT NULL UNIQUE,          -- p. ej. "CAM-01"
    descripcion TEXT,
    activa      BOOLEAN NOT NULL DEFAULT TRUE,
    creada      TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Histórico, dividido en una partición por día (hora de México). Así, borrar un día
-- viejo es un DROP TABLE instantáneo que devuelve el espacio, no un DELETE masivo.
CREATE TABLE posiciones (
    id            BIGSERIAL,
    unidad_id     INTEGER NOT NULL REFERENCES unidades(id),
    ts            TIMESTAMPTZ NOT NULL DEFAULT now(),
    geom          GEOMETRY(Point, 4326) NOT NULL,
    velocidad_kmh NUMERIC(5,1),
    rumbo         NUMERIC(5,1),                -- grados, 0 = norte
    PRIMARY KEY (id, ts)                       -- la clave debe incluir la columna de partición
) PARTITION BY RANGE (ts);

-- Sin índice GIST aquí: las búsquedas por ubicación usan posicion_actual, y en el
-- histórico siempre se filtra antes por unidad o fecha.
CREATE INDEX posiciones_unidad_ts_idx ON posiciones (unidad_id, ts DESC);

-- Deja una partición por día desde (hoy - dias_retencion) hasta (hoy + dias_adelante)
-- y borra las anteriores. Se puede llamar las veces que sea: si no hay nada que hacer,
-- no hace nada. La ejecuta cada hora el servicio `mantenimiento`.
CREATE OR REPLACE FUNCTION mantener_particiones(
    dias_retencion INTEGER DEFAULT 3,
    dias_adelante  INTEGER DEFAULT 3
) RETURNS TABLE (accion TEXT, tabla TEXT) AS $$
DECLARE
    zona CONSTANT TEXT := 'America/Mexico_City';
    hoy  CONSTANT DATE := (now() AT TIME ZONE zona)::date;
    dia  DATE;
BEGIN
    IF dias_retencion < 1 OR dias_adelante < 1 THEN
        RAISE EXCEPTION 'dias_retencion y dias_adelante deben ser al menos 1';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtext('mantener_particiones'));

    FOR dia IN SELECT generate_series(hoy - dias_retencion, hoy + dias_adelante, '1 day')::date LOOP
        tabla := 'posiciones_' || to_char(dia, 'YYYYMMDD');
        IF to_regclass(tabla) IS NULL THEN
            EXECUTE format('CREATE TABLE %I PARTITION OF posiciones FOR VALUES FROM (%L) TO (%L)',
                           tabla, dia::timestamp AT TIME ZONE zona, (dia + 1)::timestamp AT TIME ZONE zona);
            accion := 'creada';
            RETURN NEXT;
        END IF;
    END LOOP;

    FOR tabla IN
        SELECT c.relname FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid
        WHERE i.inhparent = 'posiciones'::regclass
          AND c.relname::text < 'posiciones_' || to_char(hoy - dias_retencion, 'YYYYMMDD')
        ORDER BY 1
    LOOP
        EXECUTE format('DROP TABLE %I', tabla);
        accion := 'borrada';
        RETURN NEXT;
    END LOOP;
END;
$$ LANGUAGE plpgsql;

SELECT * FROM mantener_particiones();

CREATE TABLE alertas (
    id        BIGSERIAL PRIMARY KEY,
    unidad_id INTEGER NOT NULL REFERENCES unidades(id),
    ts        TIMESTAMPTZ NOT NULL DEFAULT now(),
    tipo      TEXT NOT NULL,                   -- exceso_velocidad | zona_restringida | sin_reporte
    detalle   TEXT,
    geom      GEOMETRY(Point, 4326),
    atendida  BOOLEAN NOT NULL DEFAULT FALSE
);

CREATE INDEX alertas_pendientes_idx ON alertas (ts DESC) WHERE NOT atendida;

-- Última posición de cada unidad, una fila por unidad. Se mantiene con un trigger
-- para no tener que buscar en todo el histórico de posiciones (millones de filas).
CREATE TABLE posicion_actual (
    unidad_id     INTEGER PRIMARY KEY REFERENCES unidades(id),
    ts            TIMESTAMPTZ NOT NULL,
    geom          GEOMETRY(Point, 4326) NOT NULL,
    velocidad_kmh NUMERIC(5,1),
    rumbo         NUMERIC(5,1)
);

CREATE INDEX posicion_actual_geom_idx ON posicion_actual USING GIST (geom);

CREATE OR REPLACE FUNCTION actualizar_posicion_actual() RETURNS trigger AS $$
BEGIN
    INSERT INTO posicion_actual (unidad_id, ts, geom, velocidad_kmh, rumbo)
    VALUES (NEW.unidad_id, NEW.ts, NEW.geom, NEW.velocidad_kmh, NEW.rumbo)
    ON CONFLICT (unidad_id) DO UPDATE
        SET ts = EXCLUDED.ts, geom = EXCLUDED.geom,
            velocidad_kmh = EXCLUDED.velocidad_kmh, rumbo = EXCLUDED.rumbo
        WHERE posicion_actual.ts <= EXCLUDED.ts;   -- ignora reportes atrasados
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER posiciones_actual
AFTER INSERT ON posiciones
FOR EACH ROW EXECUTE FUNCTION actualizar_posicion_actual();

CREATE VIEW ultimas_posiciones AS
SELECT pa.unidad_id, u.clave, pa.ts, pa.velocidad_kmh, pa.rumbo,
       ST_Y(pa.geom) AS lat, ST_X(pa.geom) AS lon
FROM posicion_actual pa
JOIN unidades u ON u.id = pa.unidad_id;

-- Las unidades las registra el simulador (POST /unidades/lote) o se dan de alta por la API.
