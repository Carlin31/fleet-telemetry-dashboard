-- Particiones diarias de `posiciones` y resumen por unidad y día para los reportes.
-- Se puede ejecutar varias veces. En una base que ya existe: make migrar

CREATE TABLE IF NOT EXISTS resumen_diario (
    dia              DATE NOT NULL,                       -- día en hora de México
    unidad_id        INTEGER NOT NULL REFERENCES unidades(id),
    km               NUMERIC(8,2) NOT NULL,
    horas_movimiento NUMERIC(5,2) NOT NULL,
    velocidad_media  NUMERIC(5,1),                        -- en movimiento
    velocidad_maxima NUMERIC(5,1),
    excesos          INTEGER NOT NULL,                    -- alertas de exceso de velocidad
    reportes         INTEGER NOT NULL,                    -- posiciones recibidas
    actualizado      TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (dia, unidad_id)
);

CREATE OR REPLACE FUNCTION inicio_dia(dia DATE) RETURNS TIMESTAMPTZ AS $$
    SELECT dia::timestamp AT TIME ZONE 'America/Mexico_City'
$$ LANGUAGE sql STABLE;

-- ¿El día tiene posiciones y su resumen todavía no es definitivo? Lo es cuando se
-- calculó al menos una hora después de terminar el día, para incluir reportes tardíos.
CREATE OR REPLACE FUNCTION resumen_pendiente(d DATE) RETURNS BOOLEAN AS $$
    SELECT EXISTS (SELECT 1 FROM posiciones WHERE ts >= inicio_dia(d) AND ts < inicio_dia(d + 1))
       AND NOT EXISTS (SELECT 1 FROM resumen_diario r
                       WHERE r.dia = d AND r.actualizado >= inicio_dia(d + 1) + interval '1 hour')
$$ LANGUAGE sql STABLE;

-- Calcula (o recalcula) el resumen de un día. Devuelve cuántas unidades tuvo.
CREATE OR REPLACE FUNCTION resumir_dia(d DATE) RETURNS INTEGER AS $$
DECLARE
    filas INTEGER;
BEGIN
    INSERT INTO resumen_diario AS r
        (dia, unidad_id, km, horas_movimiento, velocidad_media, velocidad_maxima, excesos, reportes)
    SELECT d, t.unidad_id,
           coalesce(sum(metros) FILTER (WHERE valido), 0) / 1000,
           coalesce(sum(segundos) FILTER (WHERE valido AND velocidad_kmh >= 3), 0) / 3600,
           avg(velocidad_kmh) FILTER (WHERE velocidad_kmh >= 3),
           max(velocidad_kmh),
           (SELECT count(*) FROM alertas a
            WHERE a.unidad_id = t.unidad_id AND a.tipo = 'exceso_velocidad'
              AND a.ts >= inicio_dia(d) AND a.ts < inicio_dia(d + 1)),
           count(*)
    FROM (
        SELECT *, segundos > 0 AND segundos <= 120             -- sin huecos: equipo apagado
                  AND metros / segundos <= 250 / 3.6 AS valido -- sin saltos imposibles
        FROM (
            SELECT unidad_id, velocidad_kmh,
                   extract(epoch FROM ts - lag(ts) OVER w) AS segundos,
                   ST_DistanceSphere(geom, lag(geom) OVER w) AS metros
            FROM posiciones
            WHERE ts >= inicio_dia(d) AND ts < inicio_dia(d + 1)
            WINDOW w AS (PARTITION BY unidad_id ORDER BY ts)
        ) tramos
    ) t
    GROUP BY t.unidad_id
    ON CONFLICT (dia, unidad_id) DO UPDATE SET
        km = EXCLUDED.km, horas_movimiento = EXCLUDED.horas_movimiento,
        velocidad_media = EXCLUDED.velocidad_media, velocidad_maxima = EXCLUDED.velocidad_maxima,
        excesos = EXCLUDED.excesos, reportes = EXCLUDED.reportes, actualizado = now();
    GET DIAGNOSTICS filas = ROW_COUNT;
    RETURN filas;
END;
$$ LANGUAGE plpgsql;

-- Días que existen como partición, hasta hoy
CREATE OR REPLACE FUNCTION dias_con_particion() RETURNS SETOF DATE AS $$
    SELECT to_date(right(c.relname::text, 8), 'YYYYMMDD') AS d
    FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid
    WHERE i.inhparent = 'posiciones'::regclass
      AND to_date(right(c.relname::text, 8), 'YYYYMMDD') <= (now() AT TIME ZONE 'America/Mexico_City')::date
    ORDER BY d
$$ LANGUAGE sql STABLE;

-- Resume los días que falten. El día en curso queda parcial y se recalcula cada hora.
CREATE OR REPLACE FUNCTION actualizar_resumen() RETURNS TABLE (dia DATE, unidades INTEGER) AS $$
BEGIN
    FOR dia IN SELECT * FROM dias_con_particion() LOOP
        IF resumen_pendiente(dia) THEN
            unidades := resumir_dia(dia);
            RETURN NEXT;
        END IF;
    END LOOP;
END;
$$ LANGUAGE plpgsql;

-- Deja una partición por día desde (hoy - dias_retencion) hasta (hoy + dias_adelante) y
-- borra las anteriores, salvo las que aún no tienen resumen definitivo: esas esperan a la
-- siguiente vuelta. La ejecuta cada hora el servicio `mantenimiento`.
CREATE OR REPLACE FUNCTION mantener_particiones(
    dias_retencion INTEGER DEFAULT 3,
    dias_adelante  INTEGER DEFAULT 3
) RETURNS TABLE (accion TEXT, tabla TEXT) AS $$
DECLARE
    hoy CONSTANT DATE := (now() AT TIME ZONE 'America/Mexico_City')::date;
    d   DATE;
BEGIN
    IF dias_retencion < 1 OR dias_adelante < 1 THEN
        RAISE EXCEPTION 'dias_retencion y dias_adelante deben ser al menos 1';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtext('mantener_particiones'));

    FOR d IN SELECT generate_series(hoy - dias_retencion, hoy + dias_adelante, '1 day')::date LOOP
        tabla := 'posiciones_' || to_char(d, 'YYYYMMDD');
        IF to_regclass(tabla) IS NULL THEN
            EXECUTE format('CREATE TABLE %I PARTITION OF posiciones FOR VALUES FROM (%L) TO (%L)',
                           tabla, inicio_dia(d), inicio_dia(d + 1));
            accion := 'creada';
            RETURN NEXT;
        END IF;
    END LOOP;

    FOR d IN SELECT x FROM dias_con_particion() AS x WHERE x < hoy - dias_retencion LOOP
        CONTINUE WHEN resumen_pendiente(d);
        tabla := 'posiciones_' || to_char(d, 'YYYYMMDD');
        EXECUTE format('DROP TABLE %I', tabla);
        accion := 'borrada';
        RETURN NEXT;
    END LOOP;
END;
$$ LANGUAGE plpgsql;

-- Lo que lee Power BI
CREATE OR REPLACE VIEW reporte_diario AS
SELECT r.dia, u.clave AS unidad, regexp_replace(u.descripcion, '^Ruta ', '') AS ruta,
       r.km, r.horas_movimiento, r.velocidad_media, r.velocidad_maxima, r.excesos,
       r.reportes, r.actualizado
FROM resumen_diario r JOIN unidades u ON u.id = r.unidad_id;

SELECT * FROM mantener_particiones();
