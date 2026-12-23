-- Shared by recent_history and the independent 15-minute cleanup job.
CREATE OR REPLACE FUNCTION public.history_cutoff() RETURNS timestamptz
LANGUAGE sql STABLE AS $$
    SELECT now() - interval '24 hours'
$$;
