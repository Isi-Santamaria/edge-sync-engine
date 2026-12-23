-- Keep the three fleets evenly spaced through a 20-minute flight and two-minute recharge.
UPDATE public.simulated_assets
SET phase_seconds = CASE organisation_id
    WHEN 'de000000-0000-4000-8000-000000000002' THEN 440
    WHEN 'de000000-0000-4000-8000-000000000003' THEN 880
END
WHERE scenario_id = 'de000000-0000-4000-8000-000000000201'
  AND direct_simulation
  AND organisation_id IN ('de000000-0000-4000-8000-000000000002',
                          'de000000-0000-4000-8000-000000000003');
