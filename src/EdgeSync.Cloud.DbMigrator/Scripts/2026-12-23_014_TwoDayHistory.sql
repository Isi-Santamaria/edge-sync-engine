-- Only cloud history expires. Current positions and sync receipts are independent.
CREATE FUNCTION public.history_cutoff() RETURNS timestamptz
LANGUAGE sql STABLE AS $$
    SELECT now() - interval '48 hours'
$$;

CREATE OR REPLACE VIEW public.recent_history AS
SELECT * FROM public.asset_location_history
WHERE recorded_at >= public.history_cutoff();

-- The existing prune_history procedure commits each batch separately.
CREATE OR REPLACE FUNCTION public.prune_batch() RETURNS int LANGUAGE plpgsql AS $$
DECLARE
    removed int;
BEGIN
    DELETE FROM public.asset_location_history WHERE event_id IN (
        SELECT event_id FROM public.asset_location_history
        WHERE recorded_at < public.history_cutoff()
        ORDER BY recorded_at LIMIT 10000 FOR UPDATE SKIP LOCKED
    );
    GET DIAGNOSTICS removed = ROW_COUNT;
    RETURN removed;
END $$;

-- Recycle space earlier on this high-churn table without blocking normal writes.
ALTER TABLE public.asset_location_history SET (autovacuum_vacuum_scale_factor = 0.02);
