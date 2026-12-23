# Project context

## Operating environment

A vehicle runs its own network and manages several drones. Local connectivity
is good even when internet access to AWS disappears. Operators must be able to
keep working and recording telemetry offline. A drone normally reports through
one vehicle at intervals of 250 ms to 1 second.

AWS holds the complete system data. A vehicle and its drones belong to one
organisation. The vehicle uploads its own telemetry to that organisation.
Other assets and people may be visible through organisation and user
permissions, including sharing during a joint operation. Joining an operation
can change visibility even when no asset record changes.

## Agreed direction

| Area | Decision and rationale |
| --- | --- |
| Ownership | Build a bespoke, private engine for this project. Keep control over business rules and recovery behaviour. |
| Topology | Edge initiates connections to AWS. Local operators can use the vehicle API. Multi-hop sync is outside V1. |
| Runtime | .NET 11 and separate PostgreSQL databases on both sides. Linux Docker containers are the likely edge deployment. Defer native iOS and Android. |
| Identity | Keycloak is the IdP. The vehicle needs to sync without a signed-in operator. Cloud policy determines the permitted scope. Local users can have narrower access than the vehicle. |
| Durable sync | Use HTTPS REST for bidirectional, selective sync of historical telemetry and ordinary CRUD. Domain rules determine how to apply conflicting edits. |
| Live updates | Use a separate WebSocket service for current positions. A fleet snapshot can contain multiple drones. Receiving a live position never acknowledges missing history. |
| Resilience | Keep unacknowledged work on the edge. Start without RabbitMQ. Protect the cloud against mass reconnection. Per-vehicle and organisation quotas are out of scope for now. |

## Cloud demo decisions

- Start with the full cloud database. The edge will have a separate, smaller
  schema. Use embedded, ordered DbUp migrations and local PostgreSQL with PostGIS.
- Keep cloud application objects in `public` for straightforward queries and
  ER diagrams. Group migrations by domain without creating domain schemas.
- The local demo database is disposable. It may be recreated during development.
  Compose provisions the empty database. DbUp must rebuild the schema and
  reference data and synthetic scenario in one unconditional migration sequence.
  This applies only to this project's local demo database.
- Database migrations are append-only. Include data corrections and backfills
  in the migration sequence so upgrades and clean builds converge on the
  same schema and baseline data.
- Operations combine explicitly assigned assets and contributed overlays.
  Distinguish permission to join, actual attendance and location sharing.
  An observer can join without sharing a location.
- System-managed overlays can list assets or resolve membership dynamically.
  One overlay contains only its owner's assets. Users combine authorised
  overlays across organisations, including outside operations.
- Run the real-time simulator as an ASP.NET Core web app with a background
  worker and local dashboard. No acceleration. Simulate all explicitly
  enrolled assets independently of operation membership or sharing consent.
  Drones launch, survey, return to the assigned vehicle, land and recharge.
  Direct database writers and future device clients use separate assets
  and location sources. New assets are outside direct simulation by default.
- Vary vehicle and walking patrol stops up to 30 seconds. Keep drone
  recharge at two minutes aboard the carrier. Each direct patrol uses
  an explicit operation circle as a geographic limit, independent
  of participation. Check positions after GPS noise, before committing history.
- Space direct reports at least one second apart per asset. Simulate jitter,
  random loss and blackouts independently. Discard missed reports while
  movement continues. Reserve buffering and replay for the edge server.
- Keep 24 hours of cloud location history by capture time. Run cleanup in
  the database container independently of tracking. Exclude partitioning and
  federation. Never assume this expiry policy applies to pending edge uploads.

## Recovery requirements

- A lost response after a cloud commit must be safe to retry. One logical
  operation must have one effect even when delivered repeatedly.
- Save downloaded changes and progress atomically. A late telemetry sample
  must enter history without replacing a newer position.
- On reconnect, restore current positions promptly. Where history is enabled,
  fetch missing authorised samples even if their capture times are old.
- Re-evaluate access when sharing changes. Account for overlapping grants
  before purging cached data. A disconnected vehicle cannot learn about
  a new revocation until it reconnects.

## Design still open

The [README](README.md) sketches the protocol and first failure scenario.
Endpoint paths, schema and implementation choices remain provisional.

- How should writes be captured? Compare PostgreSQL triggers, an explicit
  application outbox and EF interceptors against the actual write paths.
- How will cursors handle transactions committing out of order, changed
  visibility, new grants, expired history and snapshot recovery?
- Which offline access expiry, retention and mutable-record conflict rules
  should each domain enforce?
- Should the worker share the vehicle application process? How much sync
  concurrency can the database sustain across all API replicas?
