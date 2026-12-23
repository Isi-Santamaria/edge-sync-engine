CREATE TABLE operations.operations (
    operation_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_organisation_id uuid NOT NULL REFERENCES identity.organisations,
    name text NOT NULL,
    description text,
    centre geography(Point,4326),
    radius_metres double precision CHECK (radius_metres > 0),
    start_at timestamptz NOT NULL DEFAULT now(),
    end_at timestamptz,
    status text NOT NULL DEFAULT 'planned' CHECK (status IN ('planned','active','closed','cancelled')),
    CHECK (start_at < end_at)
);

CREATE TABLE operations.operation_organisations (
    operation_id uuid REFERENCES operations.operations,
    organisation_id uuid REFERENCES identity.organisations,
    participation_role text NOT NULL DEFAULT 'participant',
    joined_at timestamptz NOT NULL DEFAULT now(),
    left_at timestamptz,
    PRIMARY KEY (operation_id, organisation_id),
    CHECK (joined_at < left_at)
);

CREATE TABLE operations.operation_authorisations (
    operation_id uuid,
    organisation_id uuid NOT NULL,
    user_id uuid,
    authorised_by uuid NOT NULL REFERENCES identity.users,
    authorised_at timestamptz NOT NULL DEFAULT now(),
    revoked_at timestamptz,
    PRIMARY KEY (operation_id, user_id),
    FOREIGN KEY (operation_id, organisation_id) REFERENCES operations.operation_organisations,
    FOREIGN KEY (organisation_id, user_id) REFERENCES identity.users (organisation_id, user_id),
    CHECK (authorised_at <= revoked_at)
);

CREATE TABLE operations.operation_assignments (
    assignment_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    operation_id uuid NOT NULL,
    user_id uuid NOT NULL,
    share_location boolean NOT NULL DEFAULT false,
    joined_at timestamptz NOT NULL DEFAULT now(),
    left_at timestamptz,
    FOREIGN KEY (operation_id, user_id) REFERENCES operations.operation_authorisations,
    CHECK (joined_at < left_at)
);
CREATE UNIQUE INDEX one_open_session ON operations.operation_assignments (operation_id,user_id)
    WHERE left_at IS NULL;

CREATE TABLE operations.operation_assets (
    operation_id uuid,
    organisation_id uuid NOT NULL,
    asset_id uuid,
    added_by uuid NOT NULL REFERENCES identity.users,
    allow_history boolean NOT NULL DEFAULT false,
    valid_from timestamptz NOT NULL DEFAULT now(),
    valid_until timestamptz,
    PRIMARY KEY (operation_id, asset_id, valid_from),
    FOREIGN KEY (operation_id, organisation_id) REFERENCES operations.operation_organisations,
    FOREIGN KEY (organisation_id, asset_id) REFERENCES assets.assets (organisation_id, asset_id),
    CHECK (valid_from < valid_until)
);

CREATE TABLE operations.operation_overlays (
    operation_id uuid,
    organisation_id uuid NOT NULL,
    overlay_id uuid,
    added_by uuid NOT NULL REFERENCES identity.users,
    allow_history boolean NOT NULL DEFAULT false,
    valid_from timestamptz NOT NULL DEFAULT now(),
    valid_until timestamptz,
    PRIMARY KEY (operation_id, overlay_id, valid_from),
    FOREIGN KEY (operation_id, organisation_id) REFERENCES operations.operation_organisations,
    FOREIGN KEY (organisation_id, overlay_id) REFERENCES overlays.overlays (organisation_id, overlay_id),
    CHECK (valid_from < valid_until)
);

-- Current operation contributions only. The API must also authorise the viewer.
-- Both direct and overlay paths respect the linked person's current opt-in.
CREATE VIEW operations.current_assets AS
WITH contributions AS (
    SELECT operation_id, organisation_id, asset_id, valid_from, valid_until, allow_history
    FROM operations.operation_assets
    UNION ALL
    SELECT operation_id, organisation_id, asset_id, valid_from, valid_until, allow_history
    FROM operations.operation_overlays
    JOIN overlays.resolved_overlay_assets USING (organisation_id, overlay_id)
)
SELECT c.operation_id, c.asset_id, bool_or(c.allow_history) AS allow_history
FROM contributions c
JOIN operations.operations o USING (operation_id)
JOIN operations.operation_organisations p USING (operation_id, organisation_id)
JOIN assets.assets a USING (organisation_id, asset_id)
WHERE o.status = 'active' AND o.start_at <= now() AND (o.end_at IS NULL OR o.end_at > now())
  AND p.joined_at <= now() AND (p.left_at IS NULL OR p.left_at > now())
  AND c.valid_from <= now() AND (c.valid_until IS NULL OR c.valid_until > now())
  AND a.retired_at IS NULL
  AND (a.user_id IS NULL OR EXISTS (
      SELECT FROM operations.operation_assignments s
      JOIN operations.operation_authorisations u USING (operation_id,user_id)
      JOIN identity.users person USING (user_id)
      WHERE s.operation_id = c.operation_id AND s.user_id = a.user_id
        AND person.is_active AND s.share_location AND s.joined_at <= now()
        AND (s.left_at IS NULL OR s.left_at > now())
        AND u.authorised_at <= now() AND (u.revoked_at IS NULL OR u.revoked_at > now())
  ))
GROUP BY c.operation_id, c.asset_id;
