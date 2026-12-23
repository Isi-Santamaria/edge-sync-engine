CREATE TABLE overlays.overlays (
    overlay_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    organisation_id uuid NOT NULL REFERENCES identity.organisations,
    name text NOT NULL,
    description text,
    colour text,
    membership_type text NOT NULL CHECK (membership_type IN ('static','dynamic')),
    is_active boolean NOT NULL DEFAULT true,
    valid_from timestamptz NOT NULL DEFAULT now(),
    valid_until timestamptz,
    CHECK (valid_from < valid_until),
    UNIQUE (organisation_id, name),
    UNIQUE (organisation_id, overlay_id),
    UNIQUE (organisation_id, overlay_id, membership_type)
);

CREATE TABLE overlays.overlay_assets (
    organisation_id uuid NOT NULL,
    overlay_id uuid,
    asset_id uuid,
    membership_type text GENERATED ALWAYS AS ('static'::text) STORED,
    PRIMARY KEY (overlay_id, asset_id),
    FOREIGN KEY (organisation_id, overlay_id, membership_type)
        REFERENCES overlays.overlays (organisation_id, overlay_id, membership_type),
    FOREIGN KEY (organisation_id, asset_id) REFERENCES assets.assets (organisation_id, asset_id)
);

-- All populated fields must match within one rule. Multiple rules are alternatives.
-- An explicit empty rule matches all non-retired assets in the owning organisation.
CREATE TABLE overlays.overlay_rules (
    rule_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    organisation_id uuid NOT NULL,
    overlay_id uuid NOT NULL,
    membership_type text GENERATED ALWAYS AS ('dynamic'::text) STORED,
    type_id int REFERENCES assets.asset_types,
    status_id int REFERENCES assets.asset_statuses,
    parent_asset_id uuid,
    FOREIGN KEY (organisation_id, overlay_id, membership_type)
        REFERENCES overlays.overlays (organisation_id, overlay_id, membership_type),
    FOREIGN KEY (organisation_id, parent_asset_id) REFERENCES assets.assets (organisation_id, asset_id)
);
CREATE INDEX rules_by_overlay ON overlays.overlay_rules (overlay_id);

CREATE VIEW overlays.resolved_overlay_assets AS
SELECT o.overlay_id, a.asset_id, o.organisation_id
FROM overlays.overlays o
JOIN assets.assets a USING (organisation_id)
WHERE o.is_active AND a.retired_at IS NULL
  AND o.valid_from <= now() AND (o.valid_until IS NULL OR o.valid_until > now())
  AND (EXISTS (
      SELECT FROM overlays.overlay_assets m
      WHERE m.overlay_id = o.overlay_id AND m.asset_id = a.asset_id
  ) OR EXISTS (
      SELECT FROM overlays.overlay_rules r
      WHERE r.overlay_id = o.overlay_id
        AND (r.type_id IS NULL OR r.type_id = a.type_id)
        AND (r.status_id IS NULL OR r.status_id = a.status_id)
        AND (r.parent_asset_id IS NULL OR EXISTS (
            SELECT FROM assets.asset_assignments x
            WHERE x.parent_asset_id = r.parent_asset_id AND x.child_asset_id = a.asset_id
              AND x.valid_from <= now() AND (x.valid_until IS NULL OR x.valid_until > now())
        ))
  ));

CREATE TABLE overlays.overlay_organisation_grants (
    overlay_id uuid REFERENCES overlays.overlays,
    organisation_id uuid REFERENCES identity.organisations,
    allow_current boolean NOT NULL DEFAULT true,
    allow_history boolean NOT NULL DEFAULT false,
    valid_from timestamptz NOT NULL DEFAULT now(),
    valid_until timestamptz,
    PRIMARY KEY (overlay_id, organisation_id, valid_from),
    CHECK (allow_current OR allow_history),
    CHECK (valid_from < valid_until)
);
CREATE INDEX grants_by_organisation ON overlays.overlay_organisation_grants (organisation_id, overlay_id);

CREATE TABLE overlays.overlay_user_grants (
    overlay_id uuid REFERENCES overlays.overlays,
    user_id uuid REFERENCES identity.users,
    allow_current boolean NOT NULL DEFAULT true,
    allow_history boolean NOT NULL DEFAULT false,
    valid_from timestamptz NOT NULL DEFAULT now(),
    valid_until timestamptz,
    PRIMARY KEY (overlay_id, user_id, valid_from),
    CHECK (allow_current OR allow_history),
    CHECK (valid_from < valid_until)
);
CREATE INDEX grants_by_user ON overlays.overlay_user_grants (user_id, overlay_id);

CREATE TABLE overlays.user_subscriptions (
    user_id uuid REFERENCES identity.users,
    overlay_id uuid REFERENCES overlays.overlays,
    PRIMARY KEY (user_id, overlay_id)
);
