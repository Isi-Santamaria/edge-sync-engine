-- A reservation survives pausing a scenario. New assets and sources default to external ingestion.
ALTER TABLE public.location_sources ADD COLUMN direct_simulation boolean NOT NULL DEFAULT false,
    ADD CHECK (NOT direct_simulation OR source_type = 'simulator');
ALTER TABLE public.simulated_assets ADD COLUMN direct_simulation boolean NOT NULL DEFAULT false,
    ADD COLUMN phase_seconds integer NOT NULL DEFAULT 0 CHECK (phase_seconds BETWEEN 0 AND 3599);
CREATE UNIQUE INDEX one_direct_profile ON public.simulated_assets (asset_id) WHERE direct_simulation;
CREATE SEQUENCE public.direct_sample_sequence;

-- Validate an entire batch, including direct COPY and future API inserts.
CREATE FUNCTION public.check_simulation_source() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (
        SELECT FROM (SELECT DISTINCT asset_id, source_id FROM incoming) i
        JOIN public.location_sources s USING (source_id)
        LEFT JOIN public.simulated_assets p ON p.asset_id = i.asset_id AND p.direct_simulation
        LEFT JOIN public.scenarios c ON c.scenario_id = p.scenario_id
        WHERE (s.direct_simulation AND (p.source_id IS DISTINCT FROM i.source_id OR NOT c.enabled OR NOT s.is_active))
           OR (NOT s.direct_simulation AND p.asset_id IS NOT NULL)
    ) THEN
        RAISE EXCEPTION 'Location source conflicts with direct simulation enrolment' USING ERRCODE = '23514';
    END IF;
    RETURN NULL;
END $$;

CREATE TRIGGER check_simulation_source AFTER INSERT ON public.asset_location_history
    REFERENCING NEW TABLE AS incoming FOR EACH STATEMENT EXECUTE FUNCTION public.check_simulation_source();

INSERT INTO public.scenarios (scenario_id, name, enabled)
VALUES ('de000000-0000-4000-8000-000000000201', 'North Valley direct telemetry', true);

-- One local coordinate frame per vehicle. Alternate mission phases at first start.
DO $$
DECLARE
    fleet record;
    producer uuid;
    route uuid;
BEGIN
    FOR fleet IN SELECT o.organisation_id, o.code, f.*
        FROM (VALUES
            ('de000000-0000-4000-8000-000000000001'::uuid, -1.610, 53.350, 0),
            ('de000000-0000-4000-8000-000000000002'::uuid, -1.590, 53.355, 1080),
            ('de000000-0000-4000-8000-000000000003'::uuid, -1.550, 53.300, 3550)
        ) f(id, lon, lat, phase)
        JOIN public.organisations o ON o.organisation_id = f.id
    LOOP
        INSERT INTO public.location_sources (organisation_id, name, source_type, direct_simulation)
        VALUES (fleet.organisation_id, fleet.code || ' direct', 'simulator', true)
        RETURNING source_id INTO producer;

        INSERT INTO public.routes (name, centre, radius_m, loop)
        VALUES (fleet.code || ' patrol', ST_Point(fleet.lon, fleet.lat, 4326)::geography, 225, true)
        RETURNING route_id INTO route;

        -- Synthetic ground elevation, metres MSL. The aircraft launch at stop 0 and land at stop 2.
        INSERT INTO public.waypoints (route_id, sequence, position, altitude_m, dwell_seconds)
        SELECT route, n, ST_Point(fleet.lon + dx, fleet.lat + dy, 4326)::geography, 220, dwell
        FROM (VALUES (0,-0.005,-0.002,450), (1,0.005,-0.002,60),
                     (2,0.005,0.002,720), (3,-0.005,0.002,90)) w(n, dx, dy, dwell);

        INSERT INTO public.simulated_assets
            (scenario_id, organisation_id, asset_id, source_id, route_id, direct_simulation,
             movement_type, interval_ms, max_speed_mps, max_altitude_m, gps_noise_m, phase_seconds)
        SELECT 'de000000-0000-4000-8000-000000000201', fleet.organisation_id, a.asset_id,
               producer, route, true, p.pattern, p.ms, p.speed, p.height, p.noise, fleet.phase
        FROM (VALUES
            ('V1','waypoints',1000,12,0,1.5),
            ('D1','search_grid',250,12,75,0.8),
            ('D2','orbit',250,10,60,0.8),
            ('P1','random_walk',1000,1.8,0,2.5),
            ('P2','stationary',1000,0,0,2.5)
        ) p(suffix, pattern, ms, speed, height, noise)
        JOIN public.assets a ON a.organisation_id = fleet.organisation_id
            AND a.asset_code = fleet.code || '-' || p.suffix;
    END LOOP;
END $$;
