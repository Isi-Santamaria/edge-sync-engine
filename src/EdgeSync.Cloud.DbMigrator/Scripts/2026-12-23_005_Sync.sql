CREATE TABLE sync.edge_nodes (
    node_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    organisation_id uuid NOT NULL,
    vehicle_asset_id uuid NOT NULL UNIQUE,
    issuer text NOT NULL,
    subject text NOT NULL,
    is_active boolean NOT NULL DEFAULT true,
    scope_revision bigint NOT NULL DEFAULT 0,
    UNIQUE (issuer, subject),
    UNIQUE (organisation_id, node_id),
    FOREIGN KEY (organisation_id, vehicle_asset_id) REFERENCES assets.assets (organisation_id, asset_id)
);

CREATE TABLE sync.node_sources (
    node_id uuid NOT NULL,
    source_id uuid PRIMARY KEY,
    organisation_id uuid NOT NULL,
    FOREIGN KEY (organisation_id, node_id) REFERENCES sync.edge_nodes (organisation_id,node_id),
    FOREIGN KEY (organisation_id, source_id) REFERENCES tracking.location_sources (organisation_id,source_id)
);

-- Subscription preferences never grant visibility by themselves.
CREATE TABLE sync.subscriptions (
    subscription_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    node_id uuid NOT NULL REFERENCES sync.edge_nodes,
    operation_id uuid REFERENCES operations.operations,
    overlay_id uuid REFERENCES overlays.overlays,
    include_history boolean NOT NULL DEFAULT false,
    CHECK (num_nonnulls(operation_id, overlay_id) = 1),
    UNIQUE NULLS NOT DISTINCT (node_id, operation_id, overlay_id)
);

CREATE TABLE sync.ingestion_receipts (
    node_id uuid REFERENCES sync.edge_nodes,
    operation_id uuid,
    committed_at timestamptz NOT NULL DEFAULT now(),
    result jsonb NOT NULL,
    PRIMARY KEY (node_id, operation_id)
);

CREATE TABLE sync.checkpoints (
    node_id uuid REFERENCES sync.edge_nodes,
    stream text,
    direction text CHECK (direction IN ('push','pull')),
    cursor_token text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (node_id, stream, direction)
);

-- Writers allocate positions in the same transaction as their domain changes.
-- The row lock serialises allocation per stream until commit, unlike nextval().
CREATE TABLE sync.streams (
    stream text PRIMARY KEY,
    last_position bigint NOT NULL DEFAULT 0
);
CREATE TABLE sync.change_journal (
    stream text REFERENCES sync.streams,
    journal_position bigint,
    entity_type text NOT NULL,
    entity_id uuid NOT NULL,
    change_kind text NOT NULL CHECK (change_kind IN ('upsert','remove','scope')),
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (stream, journal_position)
);
CREATE FUNCTION sync.append_change(p_stream text, p_entity_type text, p_entity_id uuid, p_kind text)
RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    allocated bigint;
BEGIN
    INSERT INTO sync.streams AS s (stream, last_position) VALUES (p_stream, 1)
    ON CONFLICT (stream) DO UPDATE SET last_position = s.last_position + 1
    RETURNING last_position INTO allocated;
    INSERT INTO sync.change_journal (stream, journal_position, entity_type, entity_id, change_kind)
    VALUES (p_stream, allocated, p_entity_type, p_entity_id, p_kind);
    RETURN allocated;
END $$;
