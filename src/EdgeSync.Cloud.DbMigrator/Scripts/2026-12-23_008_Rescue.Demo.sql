-- Synthetic identities only. DbUp commits the entire scenario and journal entry together.
-- The temporary roster limits all joins to the organisations created by this script.
CREATE TEMP TABLE demo_services (
    id uuid PRIMARY KEY,
    code text UNIQUE,
    name text,
    drones uuid DEFAULT gen_random_uuid(),
    vehicles uuid DEFAULT gen_random_uuid()
) ON COMMIT DROP;

INSERT INTO demo_services (id, code, name) VALUES
    ('de000000-0000-4000-8000-000000000001', 'DEMO-POL', 'North Valley Police'),
    ('de000000-0000-4000-8000-000000000002', 'DEMO-FIR', 'North Valley Fire and Rescue'),
    ('de000000-0000-4000-8000-000000000003', 'DEMO-MED', 'North Valley Ambulance');

INSERT INTO public.organisations (organisation_id, code, name)
SELECT id, code, name FROM demo_services;

INSERT INTO public.users (organisation_id, issuer, subject, username, first_name, surname, email)
SELECT s.id, 'https://idp.example.invalid/realms/rescue', lower(s.code || '-' || p.role_name),
       lower(s.code || '-' || p.role_name), p.given_name, p.family_name,
       lower(s.code || '-' || p.role_name) || '@example.invalid'
FROM demo_services s
JOIN (VALUES
    ('DEMO-POL','Administrator','Mia','Reed'),
    ('DEMO-POL','Commander','Noah','Ward'),
    ('DEMO-POL','Operator','Asha','Green'),
    ('DEMO-POL','Observer','Leo','Ellis'),
    ('DEMO-FIR','Administrator','Ella','Stone'),
    ('DEMO-FIR','Commander','Sam','Brooks'),
    ('DEMO-FIR','Operator','Ivy','Taylor'),
    ('DEMO-FIR','Observer','Arun','Cole'),
    ('DEMO-MED','Administrator','Milo','Bell'),
    ('DEMO-MED','Commander','Ada','Rose'),
    ('DEMO-MED','Operator','Lucas','Hill'),
    ('DEMO-MED','Observer','Nia','Hayes')
) p(code, role_name, given_name, family_name) USING (code);

INSERT INTO public.user_roles (user_id, role_id)
SELECT u.user_id, r.role_id FROM demo_services s
JOIN public.users u ON u.organisation_id = s.id
JOIN public.roles r ON u.subject = lower(s.code || '-' || r.name);

INSERT INTO public.assets (organisation_id, asset_code, name, type_id, status_id, user_id)
SELECT s.id, s.code || '-' || a.code, a.label, t.type_id, st.status_id, u.user_id
FROM demo_services s
CROSS JOIN (VALUES
    ('V1', 'Vehicle', 'Command vehicle', NULL),
    ('D1', 'Drone', 'Search drone', NULL),
    ('D2', 'Drone', 'Thermal drone', NULL),
    ('P1', 'Person', 'Field operator', 'operator'),
    ('P2', 'Person', 'Observer', 'observer')
) a(code, type_name, label, account)
JOIN public.asset_types t ON t.name = a.type_name
JOIN public.asset_statuses st ON st.name = 'Active'
LEFT JOIN public.users u ON u.organisation_id = s.id AND u.subject = lower(s.code) || '-' || a.account;

INSERT INTO public.asset_assignments (organisation_id, parent_asset_id, child_asset_id, relationship)
SELECT s.id, v.asset_id, a.asset_id, 'carried_by_vehicle'
FROM demo_services s
JOIN public.assets v ON v.organisation_id = s.id AND v.asset_code = s.code || '-V1'
JOIN public.assets a ON a.organisation_id = s.id AND a.asset_code IN (s.code || '-D1', s.code || '-D2');

INSERT INTO public.overlays (organisation_id, overlay_id, name, membership_type)
SELECT id, drones, name || ' drones', 'dynamic' FROM demo_services
UNION ALL
SELECT id, vehicles, name || ' command vehicles', 'static' FROM demo_services;

INSERT INTO public.overlay_rules (organisation_id, overlay_id, type_id)
SELECT s.id, s.drones, t.type_id FROM demo_services s CROSS JOIN public.asset_types t WHERE t.name = 'Drone';

INSERT INTO public.overlay_assets (organisation_id, overlay_id, asset_id)
SELECT s.id, s.vehicles, a.asset_id FROM demo_services s
JOIN public.assets a ON a.organisation_id = s.id AND a.asset_code = s.code || '-V1';

DO $$
DECLARE
    rescue uuid := 'de000000-0000-4000-8000-000000000101';
    exercise uuid := 'de000000-0000-4000-8000-000000000102';
    police uuid := (SELECT id FROM demo_services WHERE code = 'DEMO-POL');
    medical uuid := (SELECT id FROM demo_services WHERE code = 'DEMO-MED');
    commander uuid := (SELECT user_id FROM public.users WHERE organisation_id = police AND username = 'demo-pol-commander');
BEGIN
    INSERT INTO public.operations (operation_id, owner_organisation_id, name, status, centre, radius_metres)
    VALUES (rescue, police, 'North Valley Search', 'active', 'POINT(-1.60 53.35)'::geography, 5000),
           (exercise, medical, 'Ambulance Exercise', 'planned', 'POINT(-1.55 53.30)'::geography, 2000);

    INSERT INTO public.operation_organisations (operation_id, organisation_id, participation_role)
    SELECT rescue, id, CASE WHEN id = police THEN 'coordinator' ELSE 'participant' END
    FROM demo_services WHERE id <> medical
    UNION ALL SELECT exercise, medical, 'coordinator';

    INSERT INTO public.operation_authorisations (operation_id, organisation_id, user_id, authorised_by)
    SELECT rescue, s.id, u.user_id, admin.user_id FROM demo_services s
    JOIN public.users u ON u.organisation_id = s.id
    JOIN public.users admin ON admin.organisation_id = s.id AND admin.username = lower(s.code) || '-administrator'
    WHERE s.id <> medical AND u.user_id <> admin.user_id;

    INSERT INTO public.operation_assignments (operation_id, user_id, share_location)
    SELECT rescue, u.user_id, u.username LIKE '%-operator'
    FROM public.operation_authorisations auth JOIN public.users u USING (user_id)
    WHERE auth.operation_id = rescue;

    -- Direct assignments include observers to exercise the consent filter.
    INSERT INTO public.operation_assets (operation_id, organisation_id, asset_id, added_by)
    SELECT rescue, s.id, a.asset_id, u.user_id FROM demo_services s
    JOIN public.users u ON u.organisation_id = s.id AND u.username = lower(s.code) || '-commander'
    JOIN public.assets a ON a.organisation_id = s.id
    WHERE s.id <> medical AND (a.user_id IS NOT NULL OR a.asset_code = s.code || '-V1');

    INSERT INTO public.operation_overlays (operation_id, organisation_id, overlay_id, added_by, allow_history)
    SELECT rescue, s.id, s.drones, u.user_id, true FROM demo_services s
    JOIN public.users u ON u.organisation_id = s.id AND u.username = lower(s.code) || '-commander'
    WHERE s.id <> medical;

    -- Independent grants. Ambulance does not participate in the search.
    INSERT INTO public.overlay_organisation_grants (overlay_id, organisation_id)
    SELECT vehicles, police FROM demo_services WHERE id = medical;
    INSERT INTO public.overlay_user_grants (overlay_id, user_id, allow_history)
    SELECT drones, commander, true FROM demo_services WHERE id = medical;
    INSERT INTO public.user_subscriptions (user_id, overlay_id)
    SELECT commander, vehicles FROM demo_services WHERE id = medical
    UNION ALL SELECT commander, drones FROM demo_services WHERE id = medical;
END $$;
