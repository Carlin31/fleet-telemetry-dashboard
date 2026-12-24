-- Geocercas: el sistema opera en todo el país y arranca SIN zonas restringidas.
-- La tabla y el trigger quedan listos por si más adelante se quiere limitar alguna zona.

CREATE TABLE geocercas (
    id     SERIAL PRIMARY KEY,
    nombre TEXT NOT NULL UNIQUE,
    tipo   TEXT NOT NULL CHECK (tipo IN ('base', 'restringida')),
    geom   GEOMETRY(Polygon, 4326) NOT NULL
);

CREATE INDEX geocercas_geom_idx ON geocercas USING GIST (geom);

-- Ejemplo para agregar una (círculo de 400 m):
--   INSERT INTO geocercas (nombre, tipo, geom) VALUES
--     ('Zona X', 'restringida',
--      ST_Buffer(ST_SetSRID(ST_MakePoint(<lon>, <lat>), 4326)::geography, 400)::geometry);

-- Genera una alerta solo al ENTRAR (la posición anterior estaba fuera).
-- La posición anterior se consulta solo si la nueva cae dentro de alguna zona,
-- así el trigger casi no cuesta mientras no haya geocercas.
CREATE OR REPLACE FUNCTION alerta_zona_restringida() RETURNS trigger AS $$
DECLARE
    g        RECORD;
    anterior GEOMETRY;
    cargada  BOOLEAN := FALSE;
BEGIN
    FOR g IN
        SELECT id, nombre, geom FROM geocercas
        WHERE tipo = 'restringida' AND ST_Contains(geom, NEW.geom)
    LOOP
        IF NOT cargada THEN
            -- Estrictamente anterior por (ts, id): en un lote varias filas comparten ts
            -- y el trigger ya ve las demás filas del mismo INSERT.
            SELECT geom INTO anterior
            FROM posiciones
            WHERE unidad_id = NEW.unidad_id AND (ts, id) < (NEW.ts, NEW.id)
            ORDER BY ts DESC, id DESC
            LIMIT 1;
            cargada := TRUE;
        END IF;

        IF anterior IS NULL OR NOT ST_Contains(g.geom, anterior) THEN
            INSERT INTO alertas (unidad_id, ts, tipo, detalle, geom)
            VALUES (NEW.unidad_id, NEW.ts, 'zona_restringida',
                    'Entró a ' || g.nombre, NEW.geom);
        END IF;
    END LOOP;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER posiciones_zona_restringida
AFTER INSERT ON posiciones
FOR EACH ROW EXECUTE FUNCTION alerta_zona_restringida();
