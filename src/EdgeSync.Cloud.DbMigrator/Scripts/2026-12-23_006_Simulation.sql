CREATE TABLE simulation.scenarios (
    scenario_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    name text NOT NULL UNIQUE,
    random_seed int NOT NULL DEFAULT 1,
    time_multiplier real NOT NULL DEFAULT 1 CHECK (time_multiplier > 0),
    enabled boolean NOT NULL DEFAULT false
);

CREATE TABLE simulation.routes (
    route_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    name text NOT NULL,
    centre geography(Point,4326),
    radius_m real CHECK (radius_m > 0),
    loop boolean NOT NULL DEFAULT false
);

CREATE TABLE simulation.waypoints (
    route_id uuid REFERENCES simulation.routes,
    sequence int CHECK (sequence >= 0),
    position geography(Point,4326) NOT NULL,
    altitude_m real,
    target_speed_mps real CHECK (target_speed_mps >= 0),
    dwell_seconds int NOT NULL DEFAULT 0 CHECK (dwell_seconds >= 0),
    PRIMARY KEY (route_id, sequence)
);

CREATE TABLE simulation.simulated_assets (
    scenario_id uuid REFERENCES simulation.scenarios,
    organisation_id uuid NOT NULL,
    asset_id uuid,
    source_id uuid NOT NULL,
    route_id uuid REFERENCES simulation.routes,
    movement_type text NOT NULL CHECK (movement_type IN
        ('stationary','random_walk','waypoints','orbit','search_grid','follow')),
    follow_asset_id uuid,
    interval_ms int NOT NULL DEFAULT 1000 CHECK (interval_ms > 0),
    min_speed_mps real NOT NULL DEFAULT 0 CHECK (min_speed_mps >= 0),
    max_speed_mps real NOT NULL DEFAULT 10,
    min_altitude_m real,
    max_altitude_m real,
    gps_noise_m real NOT NULL DEFAULT 0 CHECK (gps_noise_m >= 0),
    PRIMARY KEY (scenario_id, asset_id),
    FOREIGN KEY (organisation_id, asset_id) REFERENCES assets.assets (organisation_id, asset_id),
    FOREIGN KEY (organisation_id, follow_asset_id) REFERENCES assets.assets (organisation_id, asset_id),
    FOREIGN KEY (organisation_id, source_id) REFERENCES tracking.location_sources (organisation_id, source_id),
    CHECK (min_speed_mps <= max_speed_mps),
    CHECK (min_altitude_m <= max_altitude_m),
    CHECK ((movement_type = 'follow') = (follow_asset_id IS NOT NULL)),
    CHECK (follow_asset_id <> asset_id),
    CHECK (movement_type NOT IN ('waypoints','orbit','search_grid') OR route_id IS NOT NULL)
);

CREATE TABLE simulation.runs (
    run_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    scenario_id uuid NOT NULL REFERENCES simulation.scenarios,
    started_at timestamptz NOT NULL DEFAULT now(),
    ended_at timestamptz,
    status text NOT NULL CHECK (status IN ('running','completed','failed','cancelled')),
    CHECK (started_at <= ended_at)
);
