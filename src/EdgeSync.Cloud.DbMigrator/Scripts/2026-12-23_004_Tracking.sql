CREATE TABLE tracking.location_sources (
    source_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    organisation_id uuid NOT NULL REFERENCES identity.organisations,
    name text NOT NULL,
    source_type text NOT NULL CHECK (source_type IN ('edge','simulator','device')),
    is_active boolean NOT NULL DEFAULT true,
    UNIQUE (organisation_id, source_id)
);

-- The immutable source/sequence pair identifies one reading across retries.
CREATE TABLE tracking.asset_location_history (
    event_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    source_id uuid NOT NULL,
    sequence bigint NOT NULL CHECK (sequence >= 0),
    organisation_id uuid NOT NULL,
    asset_id uuid NOT NULL,
    recorded_at timestamptz NOT NULL,
    received_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    position geography(Point,4326) NOT NULL,
    altitude_msl_m real,
    altitude_agl_m real,
    ground_speed_mps real CHECK (ground_speed_mps >= 0),
    vertical_speed_mps real,
    heading_deg real CHECK (heading_deg >= 0 AND heading_deg < 360),
    accuracy_m real CHECK (accuracy_m >= 0),
    battery_percent real CHECK (battery_percent BETWEEN 0 AND 100),
    telemetry jsonb,
    UNIQUE (source_id, sequence),
    FOREIGN KEY (organisation_id, source_id) REFERENCES tracking.location_sources (organisation_id, source_id),
    FOREIGN KEY (organisation_id, asset_id) REFERENCES assets.assets (organisation_id, asset_id)
);
CREATE INDEX asset_track ON tracking.asset_location_history (asset_id, recorded_at DESC);
CREATE INDEX history_expiry ON tracking.asset_location_history (recorded_at);

-- Current state survives history expiry. Only one upsert per asset per insert batch.
CREATE TABLE tracking.asset_locations (
    LIKE tracking.asset_location_history INCLUDING CONSTRAINTS,
    PRIMARY KEY (asset_id),
    FOREIGN KEY (organisation_id, source_id) REFERENCES tracking.location_sources (organisation_id, source_id),
    FOREIGN KEY (organisation_id, asset_id) REFERENCES assets.assets (organisation_id, asset_id)
);
CREATE INDEX current_position ON tracking.asset_locations USING gist (position);

CREATE FUNCTION tracking.refresh_locations() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO tracking.asset_locations AS current_location
    SELECT DISTINCT ON (asset_id) * FROM incoming
    ORDER BY asset_id, recorded_at DESC, sequence DESC, event_id DESC
    ON CONFLICT (asset_id) DO UPDATE SET
        (event_id, source_id, sequence, organisation_id, recorded_at, received_at, position,
         altitude_msl_m, altitude_agl_m, ground_speed_mps, vertical_speed_mps, heading_deg,
         accuracy_m, battery_percent, telemetry)
      = (EXCLUDED.event_id, EXCLUDED.source_id, EXCLUDED.sequence, EXCLUDED.organisation_id,
         EXCLUDED.recorded_at, EXCLUDED.received_at, EXCLUDED.position, EXCLUDED.altitude_msl_m,
         EXCLUDED.altitude_agl_m, EXCLUDED.ground_speed_mps, EXCLUDED.vertical_speed_mps,
         EXCLUDED.heading_deg, EXCLUDED.accuracy_m, EXCLUDED.battery_percent, EXCLUDED.telemetry)
    WHERE (current_location.recorded_at, current_location.sequence, current_location.event_id)
        < (EXCLUDED.recorded_at, EXCLUDED.sequence, EXCLUDED.event_id);
    RETURN NULL;
END $$;

CREATE TRIGGER refresh_locations AFTER INSERT ON tracking.asset_location_history
    REFERENCING NEW TABLE AS incoming FOR EACH STATEMENT EXECUTE FUNCTION tracking.refresh_locations();

CREATE VIEW tracking.recent_history AS
SELECT * FROM tracking.asset_location_history WHERE recorded_at >= now() - interval '168 hours';

CREATE FUNCTION tracking.prune_batch() RETURNS int LANGUAGE plpgsql AS $$
DECLARE
    removed int;
BEGIN
    DELETE FROM tracking.asset_location_history WHERE event_id IN (
        SELECT event_id FROM tracking.asset_location_history
        WHERE recorded_at < now() - interval '168 hours'
        ORDER BY recorded_at LIMIT 10000 FOR UPDATE SKIP LOCKED
    );
    GET DIAGNOSTICS removed = ROW_COUNT;
    RETURN removed;
END $$;

-- Run as a top-level CALL so each batch releases its locks.
CREATE PROCEDURE tracking.prune_history() LANGUAGE plpgsql AS $$
DECLARE
    removed int;
BEGIN
    LOOP
        removed := tracking.prune_batch();
        COMMIT;
        EXIT WHEN removed < 10000;
    END LOOP;
END $$;
