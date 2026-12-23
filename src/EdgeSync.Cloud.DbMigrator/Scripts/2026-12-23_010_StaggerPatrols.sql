-- Space the three vehicle schedules equally through the real-time hour.
-- Each search flight lasts 20 minutes and its thermal partner departs two minutes later.
UPDATE public.simulated_assets
SET phase_seconds = CASE organisation_id
    WHEN 'de000000-0000-4000-8000-000000000002'::uuid THEN 1200
    WHEN 'de000000-0000-4000-8000-000000000003'::uuid THEN 2400
END
WHERE scenario_id = 'de000000-0000-4000-8000-000000000201'
  AND direct_simulation
  AND organisation_id IN ('de000000-0000-4000-8000-000000000002',
                          'de000000-0000-4000-8000-000000000003');
