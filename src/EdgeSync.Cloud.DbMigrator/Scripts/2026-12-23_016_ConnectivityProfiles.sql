CREATE TABLE public.connectivity_profiles (
    profile_id integer PRIMARY KEY,
    name text NOT NULL UNIQUE,
    min_interval_ms integer NOT NULL CHECK (min_interval_ms >= 1000),
    max_interval_ms integer NOT NULL CHECK (max_interval_ms >= min_interval_ms),
    loss_percent real NOT NULL CHECK (loss_percent BETWEEN 0 AND 100),
    mean_blackout_interval_s integer NOT NULL,
    min_blackout_s integer NOT NULL CHECK (min_blackout_s > 0),
    max_blackout_s integer NOT NULL CHECK (max_blackout_s >= min_blackout_s),
    CHECK (mean_blackout_interval_s > max_blackout_s)
);

INSERT INTO public.connectivity_profiles
    (profile_id, name, min_interval_ms, max_interval_ms, loss_percent,
     mean_blackout_interval_s, min_blackout_s, max_blackout_s)
VALUES
    (1, 'Excellent',  1000,  1200, 0.5, 3600,  2,  5),
    (2, 'Good',       1000,  2000,   2, 1800,  3, 10),
    (3, 'Moderate',   1000,  3000,   5,  900,  5, 20),
    (4, 'Poor',       2000,  5000,  15,  300, 10, 45),
    (5, 'Unreliable', 3000, 10000,  30,  120, 15, 90);

ALTER TABLE public.simulated_assets ADD COLUMN connectivity_profile_id integer
    NOT NULL DEFAULT 2 REFERENCES public.connectivity_profiles;

-- Stable assignments across rebuilds. The existing interval_ms is a per-asset floor.
UPDATE public.simulated_assets p
SET connectivity_profile_id = assignment.profile_id, interval_ms = 1000
FROM public.assets a
JOIN (VALUES
    ('DEMO-POL-D1',1), ('DEMO-POL-D2',3), ('DEMO-POL-V1',1), ('DEMO-POL-P1',2), ('DEMO-POL-P2',4),
    ('DEMO-FIR-D1',2), ('DEMO-FIR-D2',5), ('DEMO-FIR-V1',1), ('DEMO-FIR-P1',3), ('DEMO-FIR-P2',2),
    ('DEMO-MED-D1',1), ('DEMO-MED-D2',4), ('DEMO-MED-V1',2), ('DEMO-MED-P1',2), ('DEMO-MED-P2',3)
) assignment(code, profile_id) ON assignment.code = a.asset_code
WHERE p.asset_id = a.asset_id AND p.direct_simulation
  AND p.scenario_id = 'de000000-0000-4000-8000-000000000201';
