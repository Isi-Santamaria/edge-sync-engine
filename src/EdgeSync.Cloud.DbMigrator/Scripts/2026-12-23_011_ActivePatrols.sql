-- A route uses an operation's geometry independently of participants and grants.
ALTER TABLE public.routes ADD COLUMN boundary_operation_id uuid REFERENCES public.operations;

UPDATE public.routes r
SET boundary_operation_id = CASE WHEN p.organisation_id = 'de000000-0000-4000-8000-000000000003'
    THEN 'de000000-0000-4000-8000-000000000102'::uuid
    ELSE 'de000000-0000-4000-8000-000000000101'::uuid END
FROM public.simulated_assets p
WHERE p.route_id = r.route_id AND p.scenario_id = 'de000000-0000-4000-8000-000000000201'
  AND p.direct_simulation;

UPDATE public.waypoints w SET dwell_seconds = 3
WHERE EXISTS (
    SELECT FROM public.simulated_assets p WHERE p.route_id = w.route_id
    AND p.scenario_id = 'de000000-0000-4000-8000-000000000201' AND p.direct_simulation
);

-- Spread three fleets over the 1,230 second cycle. Give observers their own pace.
UPDATE public.simulated_assets
SET phase_seconds = CASE organisation_id
        WHEN 'de000000-0000-4000-8000-000000000002' THEN 410
        WHEN 'de000000-0000-4000-8000-000000000003' THEN 820
        ELSE 0 END,
    movement_type = CASE WHEN movement_type = 'stationary' THEN 'random_walk' ELSE movement_type END,
    max_speed_mps = CASE WHEN movement_type = 'stationary' THEN 1.3 ELSE max_speed_mps END
WHERE scenario_id = 'de000000-0000-4000-8000-000000000201' AND direct_simulation;

-- Check the final geography, including GPS noise, before the current-position trigger.
-- Reject the whole batch on misconfiguration instead of silently dropping positions.
CREATE FUNCTION public.check_patrol_boundary() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (
        SELECT FROM incoming i
        JOIN public.simulated_assets p ON p.asset_id = i.asset_id AND p.direct_simulation
        LEFT JOIN public.routes r ON r.route_id = p.route_id
        LEFT JOIN public.operations o ON o.operation_id = r.boundary_operation_id
        WHERE p.scenario_id = 'de000000-0000-4000-8000-000000000201'
          AND ST_DWithin(i.position, o.centre, o.radius_metres) IS NOT TRUE
    ) THEN
        RAISE EXCEPTION 'Direct simulation position outside its operation circle or missing boundary'
            USING ERRCODE = '23514';
    END IF;
    RETURN NULL;
END $$;

CREATE TRIGGER check_patrol_boundary AFTER INSERT ON public.asset_location_history
    REFERENCING NEW TABLE AS incoming FOR EACH STATEMENT EXECUTE FUNCTION public.check_patrol_boundary();
