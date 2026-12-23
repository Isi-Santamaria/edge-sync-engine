-- Preserve object identities, rows, foreign keys, owned sequences and indexes.
SET LOCAL lock_timeout = '10s';

ALTER TABLE identity.organisations SET SCHEMA public;
ALTER TABLE identity.users SET SCHEMA public;
ALTER TABLE identity.roles SET SCHEMA public;
ALTER TABLE identity.user_roles SET SCHEMA public;
ALTER TABLE assets.asset_types SET SCHEMA public;
ALTER TABLE assets.asset_statuses SET SCHEMA public;
ALTER TABLE assets.assets SET SCHEMA public;
ALTER TABLE assets.asset_assignments SET SCHEMA public;
ALTER TABLE overlays.overlays SET SCHEMA public;
ALTER TABLE overlays.overlay_assets SET SCHEMA public;
ALTER TABLE overlays.overlay_rules SET SCHEMA public;
ALTER VIEW overlays.resolved_overlay_assets SET SCHEMA public;
ALTER TABLE overlays.overlay_organisation_grants SET SCHEMA public;
ALTER TABLE overlays.overlay_user_grants SET SCHEMA public;
ALTER TABLE overlays.user_subscriptions SET SCHEMA public;
ALTER TABLE operations.operations SET SCHEMA public;
ALTER TABLE operations.operation_organisations SET SCHEMA public;
ALTER TABLE operations.operation_authorisations SET SCHEMA public;
ALTER TABLE operations.operation_assignments SET SCHEMA public;
ALTER TABLE operations.operation_assets SET SCHEMA public;
ALTER TABLE operations.operation_overlays SET SCHEMA public;
ALTER VIEW operations.current_assets SET SCHEMA public;
ALTER TABLE tracking.location_sources SET SCHEMA public;
ALTER TABLE tracking.asset_location_history SET SCHEMA public;
ALTER TABLE tracking.asset_locations SET SCHEMA public;
ALTER VIEW tracking.recent_history SET SCHEMA public;
ALTER TABLE sync.edge_nodes SET SCHEMA public;
ALTER TABLE sync.node_sources SET SCHEMA public;
ALTER TABLE sync.subscriptions SET SCHEMA public;
ALTER TABLE sync.ingestion_receipts SET SCHEMA public;
ALTER TABLE sync.checkpoints SET SCHEMA public;
ALTER TABLE sync.streams SET SCHEMA public;
ALTER TABLE sync.change_journal SET SCHEMA public;
ALTER TABLE simulation.scenarios SET SCHEMA public;
ALTER TABLE simulation.routes SET SCHEMA public;
ALTER TABLE simulation.waypoints SET SCHEMA public;
ALTER TABLE simulation.simulated_assets SET SCHEMA public;
ALTER TABLE simulation.runs SET SCHEMA public;

ALTER FUNCTION tracking.refresh_locations() SET SCHEMA public;
ALTER FUNCTION tracking.prune_batch() SET SCHEMA public;
ALTER PROCEDURE tracking.prune_history() SET SCHEMA public;
ALTER FUNCTION sync.append_change(text, text, uuid, text) SET SCHEMA public;

-- PostgreSQL tracks dependencies for views but PL/pgSQL bodies contain literal names.
CREATE OR REPLACE FUNCTION public.refresh_locations() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO public.asset_locations AS current_location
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

CREATE OR REPLACE FUNCTION public.prune_batch() RETURNS int LANGUAGE plpgsql AS $$
DECLARE
    removed int;
BEGIN
    DELETE FROM public.asset_location_history WHERE event_id IN (
        SELECT event_id FROM public.asset_location_history
        WHERE recorded_at < now() - interval '168 hours'
        ORDER BY recorded_at LIMIT 10000 FOR UPDATE SKIP LOCKED
    );
    GET DIAGNOSTICS removed = ROW_COUNT;
    RETURN removed;
END $$;

CREATE OR REPLACE PROCEDURE public.prune_history() LANGUAGE plpgsql AS $$
DECLARE
    removed int;
BEGIN
    LOOP
        removed := public.prune_batch();
        COMMIT;
        EXIT WHEN removed < 10000;
    END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.append_change(p_stream text, p_entity_type text, p_entity_id uuid, p_kind text)
RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    allocated bigint;
BEGIN
    INSERT INTO public.streams AS s (stream, last_position) VALUES (p_stream, 1)
    ON CONFLICT (stream) DO UPDATE SET last_position = s.last_position + 1
    RETURNING last_position INTO allocated;
    INSERT INTO public.change_journal (stream, journal_position, entity_type, entity_id, change_kind)
    VALUES (p_stream, allocated, p_entity_type, p_entity_id, p_kind);
    RETURN allocated;
END $$;

-- RESTRICT aborts the migration if an unexpected object remains.
DROP SCHEMA identity, assets, overlays, operations, tracking, sync, simulation RESTRICT;
