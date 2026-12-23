-- Vary the command vehicle's stops around the four corners of each demo route.
UPDATE public.waypoints w
SET dwell_seconds = CASE w.sequence
    WHEN 0 THEN 12
    WHEN 1 THEN 6
    WHEN 2 THEN 24
    WHEN 3 THEN 15
END
WHERE w.sequence BETWEEN 0 AND 3 AND EXISTS (
    SELECT FROM public.simulated_assets p
    WHERE p.route_id = w.route_id AND p.direct_simulation
      AND p.scenario_id = 'de000000-0000-4000-8000-000000000201'
      AND p.movement_type = 'waypoints'
);

-- Offset the second walker so each pair takes breaks at different times.
UPDATE public.simulated_assets p
SET phase_seconds = (p.phase_seconds + 45) % 3600
FROM public.assets a
WHERE p.asset_id = a.asset_id AND p.direct_simulation
  AND p.scenario_id = 'de000000-0000-4000-8000-000000000201'
  AND p.movement_type = 'random_walk' AND a.asset_code LIKE 'DEMO-%-P2';
