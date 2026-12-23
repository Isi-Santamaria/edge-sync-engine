-- Disposable test data. Run with psql -v ON_ERROR_STOP=1.
BEGIN;
SET LOCAL search_path = public;
SELECT current_database(), current_setting('server_version'), postgis_lib_version();
DO $test$
DECLARE
    org uuid := gen_random_uuid();
    partner uuid := gen_random_uuid();
    pilot uuid := gen_random_uuid();
    drone uuid := gen_random_uuid();
    person uuid := gen_random_uuid();
    outside uuid := gen_random_uuid();
    op uuid := gen_random_uuid();
    layer uuid := gen_random_uuid();
    fixed_layer uuid := gen_random_uuid();
    producer uuid := gen_random_uuid();
    drone_type int := (SELECT type_id FROM asset_types WHERE name='Drone');
    active int := (SELECT status_id FROM asset_statuses WHERE name='Active');
BEGIN
    INSERT INTO organisations (organisation_id, code, name)
    VALUES (org, org::text, 'Test'), (partner, partner::text, 'Partner');
    INSERT INTO users (user_id, organisation_id, issuer, subject, username)
    VALUES (pilot, org, 'test', pilot::text, 'Pilot');
    INSERT INTO overlays (overlay_id, organisation_id, name, membership_type)
    VALUES (layer, org, 'Drones', 'dynamic'), (fixed_layer, org, 'Manual', 'static');
    INSERT INTO overlay_rules (overlay_id, organisation_id, type_id)
    VALUES (layer, org, drone_type);
    INSERT INTO assets (asset_id, organisation_id, asset_code, name, type_id, status_id, user_id)
    VALUES (drone, org, 'D', 'Drone', drone_type, active, NULL),
           (outside, partner, 'D', 'Partner drone', drone_type, active, NULL),
           (person, org, 'P', 'Pilot', (SELECT type_id FROM asset_types WHERE name='Person'), active, pilot);
    IF (SELECT count(*) FROM resolved_overlay_assets WHERE overlay_id=layer) <> 1
       OR NOT EXISTS (SELECT FROM resolved_overlay_assets WHERE overlay_id=layer AND asset_id=drone)
    THEN RAISE EXCEPTION 'Dynamic membership'; END IF;
    BEGIN
        INSERT INTO overlay_assets (organisation_id, overlay_id, asset_id) VALUES (org, fixed_layer, outside);
        RAISE EXCEPTION 'Cross-organisation membership accepted';
    EXCEPTION WHEN foreign_key_violation THEN NULL;
    END;
    INSERT INTO overlay_assets (organisation_id, overlay_id, asset_id) VALUES (org, fixed_layer, person);
    INSERT INTO operations (operation_id, owner_organisation_id, name, status)
    VALUES (op, partner, 'Joint test', 'active');
    INSERT INTO operation_organisations (operation_id, organisation_id) VALUES (op, org), (op, partner);
    INSERT INTO operation_authorisations (operation_id, organisation_id, user_id, authorised_by)
    VALUES (op, org, pilot, pilot);
    INSERT INTO operation_assignments (operation_id, user_id) VALUES (op, pilot);
    INSERT INTO operation_assets (operation_id, organisation_id, asset_id, added_by)
    VALUES (op, org, person, pilot), (op, partner, outside, pilot);
    INSERT INTO operation_overlays (operation_id, organisation_id, overlay_id, added_by)
    VALUES (op, org, layer, pilot), (op, org, fixed_layer, pilot);
    IF (SELECT count(*) FROM current_assets WHERE operation_id=op) <> 2
       OR EXISTS (SELECT FROM current_assets WHERE operation_id=op AND asset_id=person)
    THEN RAISE EXCEPTION 'Observer privacy or missing contribution'; END IF;
    UPDATE operation_assignments SET share_location=true WHERE operation_id=op;
    IF (SELECT count(*) FROM current_assets WHERE operation_id=op) <> 3
    THEN RAISE EXCEPTION 'Opt-in or deduplication'; END IF;
    UPDATE operation_authorisations SET revoked_at=now() WHERE operation_id=op;
    IF EXISTS (SELECT FROM current_assets WHERE operation_id=op AND asset_id=person)
    THEN RAISE EXCEPTION 'Revoked contributor'; END IF;

    INSERT INTO location_sources (source_id, organisation_id, name, source_type)
    VALUES (producer, org, 'Demo', 'simulator');
    INSERT INTO asset_location_history (source_id, sequence, organisation_id, asset_id, recorded_at, position)
    SELECT producer, n, org, drone, now()-n*interval '1 second', 'POINT(-1 52)'::geography
    FROM generate_series(1,3) AS n;
    INSERT INTO asset_location_history (source_id, sequence, organisation_id, asset_id, recorded_at, position)
    VALUES (producer, 4, org, drone, now()-interval '8 days', 'POINT(-2 53)'::geography);
    IF (SELECT sequence FROM asset_locations WHERE asset_id=drone) IS DISTINCT FROM 1
       OR (SELECT count(*) FROM recent_history WHERE asset_id=drone) <> 3
    THEN RAISE EXCEPTION 'Out-of-order position or retention'; END IF;
    -- On an empty demo, exercise the deletion inside this rolled-back transaction.
    IF NOT EXISTS (SELECT FROM asset_location_history WHERE asset_id <> drone) THEN
        IF prune_batch() <> 1 THEN RAISE EXCEPTION 'Expired sample not deleted'; END IF;
        IF (SELECT count(*) FROM asset_location_history WHERE asset_id=drone) <> 3
           OR (SELECT sequence FROM asset_locations WHERE asset_id=drone) IS DISTINCT FROM 1
        THEN RAISE EXCEPTION 'Cleanup disturbed retained data'; END IF;
    END IF;
    BEGIN
        INSERT INTO asset_location_history (source_id, sequence, organisation_id, asset_id, recorded_at, position)
        VALUES (producer, 1, org, drone, now(), 'POINT(-1 52)'::geography);
        RAISE EXCEPTION 'Duplicate source sequence accepted';
    EXCEPTION WHEN unique_violation THEN NULL;
    END;
    IF append_change(org::text, 'asset', drone, 'upsert') <> 1 THEN RAISE EXCEPTION 'Journal'; END IF;
    IF append_change(org::text, 'asset', drone, 'remove') <> 2 THEN RAISE EXCEPTION 'Journal'; END IF;
END $test$;
ROLLBACK;
