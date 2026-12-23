# edge-sync-engine

Private, project-specific software. No external distribution or publication.

This offline-first engine synchronises authorised data between a vehicle and
AWS over HTTPS. Both run .NET 11 with independent PostgreSQL databases.
The proposed vehicle deployment uses Linux Docker containers with persistent
database storage. Native iOS and Android clients are outside V1.

## Local cloud database

Use Docker Desktop with Linux containers and the .NET 11 SDK. On a new
checkout, copy [Docker/.env.example](Docker/.env.example) to `Docker/.env`
and set a non-empty `EDGE_SYNC_PASSWORD` before first start. Keep the single
quotes for literal special characters. Git ignores the local file.

From PowerShell at the repository root, run these commands in order.

```powershell
.\Docker\infra-up.bat
.\Docker\infra-migrate.bat
```

The [Compose project](Docker/docker-compose.infra.yml) starts only PostgreSQL
19 with PostGIS 3.7. The template uses `127.0.0.1:6941`, database
`edge_sync_cloud` and user `postgres`. Compose and the migrator share
`EDGE_SYNC_DB`, `EDGE_SYNC_USER`, `EDGE_SYNC_PASSWORD` and
`EDGE_SYNC_PORT`. Shell variables take precedence over `Docker/.env`.
Run the scripts from the same shell. Treat resolved Compose output as secret.

PostgreSQL uses the initial credentials when creating a fresh volume.
Changing the file alone cannot change an existing database password.
The migrator reads the file directly with DotNetEnv and needs no Docker CLI.
It uses loopback for local connections. Set `ConnectionStrings__CloudDatabase`
to bypass file loading and all four local settings, including for remote hosts.
The maintenance scripts always target the local Compose database.

| Script in Docker | Action |
| --- | --- |
| `infra-up.bat` | Start the service and wait for readiness. |
| `infra-migrate.bat` | Run [DbUp](src/EdgeSync.Cloud.DbMigrator/Program.cs) against an existing database. |
| `simulator.bat` | Start the local simulator web app and its background writer. |
| `infra-logs.bat` | Follow PostgreSQL output. |
| `infra-prune.bat` | Immediately delete expired history. |
| `infra-down.bat` | Stop the project and keep the volume. |
| `infra-down-volumes.bat` | After confirmation, permanently delete the local database volume. |

### Rescue demo

Run `.\Docker\infra-migrate.bat` to apply the schema and seed data together.
DbUp journals every script once, so repeats preserve existing edits.
Check the target connection before running, especially if a full connection
string is set.

The [rescue migration](src/EdgeSync.Cloud.DbMigrator/Scripts/2026-12-23_008_Rescue.Demo.sql)
creates Police, Fire and Ambulance. Each has four synthetic accounts, a
vehicle, two drones, two linked people and two overlays. No Keycloak accounts
or telemetry are created. Police and Fire join North Valley Search. The
two operators opt in and the observers stay hidden. Ambulance shares its
vehicle with Police and its drones with the Police commander separately.

### Real-time simulator

After starting PostgreSQL and applying migrations, run
`.\Docker\simulator.bat` or `dotnet run --project src/EdgeSync.Cloud.Simulator`.
Open [North Valley](http://127.0.0.1:5177/). Stop the host with Ctrl+C.
Closing a browser tab leaves the writer running. Both .NET projects use
[the same settings](src/Shared/CloudDatabase.cs). Use the local demo database.

The local-only dashboard polls `/api/fleet` once per second for committed
positions, speeds, heights, headings and battery levels. It plots each
organisation relative to its own route centre. It is an unauthenticated
diagnostic view of synthetic assets, including observers. Operation visibility
and user permissions still need enforcement in the future application API.

| Asset per organisation | Behaviour |
| --- | --- |
| D1 | Search grid at 75 m above ground |
| D2 | Orbit at 60 m, launching two minutes after D1 |
| V1 | Waypoint loop with stops of 12, 6, 24 and 15 seconds |
| P1 | Walking patrol with 8, 16 and 22 second breaks |
| P2 | Slower walking observer, still hidden from the operation |

[Migration 016](src/EdgeSync.Cloud.DbMigrator/Scripts/2026-12-23_016_ConnectivityProfiles.sql)
assigns each asset a stable profile. Each [reporter](src/EdgeSync.Cloud.Simulator/Reporter.cs)
independently samples the next interval and blackout duration uniformly.
The worker checks every 50 ms, so actual gaps can exceed the target range.

| Profile | Assets | Target interval | Online loss | Mean between blackout starts | Blackout duration |
| --- | ---: | --- | ---: | --- | --- |
| Excellent | 4 | 1–1.2 s | 0.5% | 60 min | 2–5 s |
| Good | 5 | 1–2 s | 2% | 30 min | 3–10 s |
| Moderate | 3 | 1–3 s | 5% | 15 min | 5–20 s |
| Poor | 2 | 2–5 s | 15% | 5 min | 10–45 s |
| Unreliable | 1 | 3–10 s | 30% | 2 min | 15–90 s |

All reports during a blackout are discarded. Movement continues and the next
successful report contains only the current position. The dashboard tracks
generated, written and discarded reports per session. It marks the last
position stale after the maximum interval plus 100 ms outside blackouts.

The [motion model](src/EdgeSync.Cloud.Simulator/Motion.cs) uses a 22-minute
drone cycle anchored to the first scenario run. Each drone takes off from its
assigned vehicle, flies out, surveys, returns at about 25% battery, lands
at 15% and charges on the vehicle. The demo keeps 20-minute flights and
shortens charging to two minutes. Fleet offsets are 440 seconds apart.
Vehicle loops repeat independently. [Migration 013](src/EdgeSync.Cloud.DbMigrator/Scripts/2026-12-23_013_PatrolStops.sql)
sets the vehicle stops and staggers the two walkers' breaks by 45 seconds.
The ground plane
is synthetic. No terrain, road routing or weather service is involved.

[Migration 011](src/EdgeSync.Cloud.DbMigrator/Scripts/2026-12-23_011_ActivePatrols.sql)
links each patrol route to its reference circle. Police and Fire use North
Valley Search (5 km). Ambulance uses Ambulance Exercise (2 km). This does
not grant participation. PostGIS checks final positions including GPS noise.
A missing boundary or out-of-bounds point rejects the whole direct demo
batch. Check the host logs and correct the route before resuming.

#### Which assets write directly?

[Migration 009](src/EdgeSync.Cloud.DbMigrator/Scripts/2026-12-23_009_DirectSimulation.sql)
enrols the 15 existing demo assets. [Migration 010](src/EdgeSync.Cloud.DbMigrator/Scripts/2026-12-23_010_StaggerPatrols.sql)
set the original offsets, updated in 011 and 012. Inspect the roster with this read-only query.

```sql
SELECT a.asset_code, p.movement_type, link.name AS connectivity,
       p.interval_ms AS floor_ms, s.name AS source, c.enabled
FROM simulated_assets p
JOIN connectivity_profiles link ON link.profile_id = p.connectivity_profile_id
JOIN assets a USING (asset_id)
JOIN location_sources s ON s.source_id = p.source_id
JOIN scenarios c USING (scenario_id)
WHERE p.direct_simulation
ORDER BY a.asset_code;
```

New assets default to external ingestion. Reserve a direct asset only via
a new migration with an explicit direct profile and matching direct source.
Use separate assets and ordinary sources for a future device simulator.
History inserts enforce this separation even with the direct scenario paused.
Restart the host after roster changes. A drone requires an enrolled vehicle
on the same route and schedule. The worker never selects assets by operation.

A PostgreSQL session lock allows one writer. Binary COPY stages each due
batch in a temporary table. A single insert commits its history and current
positions together. A database sequence allocates sample numbers across
the direct fleet. Gaps are possible, so these numbers are not sync cursors.
During outages or slow writes, missed samples are skipped. On restart the
worker resumes the current wall-clock phase without backfilling downtime.

### Evolving the schema

Add a new file under [Scripts](src/EdgeSync.Cloud.DbMigrator/Scripts) named
`YYYY-MM-DD_NNN_Description.sql` that sorts after existing scripts. Run
`infra-migrate.bat`. Each script commits separately.
DbUp records embedded resource names in `public.schema_versions`. Leave
applied scripts and their names unchanged. Use a new migration for corrections.

All 36 application tables and three application views live in `public`.
Use unqualified names such as `assets` and `asset_locations` with the
default search path. For an application-only ER diagram omit the DbUp
journal `schema_versions` and PostGIS table `spatial_ref_sys`.

| Domain | Responsibility |
| --- | --- |
| identity | Organisations, Keycloak issuer/subject pairs, users and roles. |
| assets | Assets, types, statuses, optional person links and timed assignments. |
| overlays | Static lists, dynamic rules, subscriptions and external grants. |
| operations | Participating organisations, authorisations, attendance, direct assets and contributed overlays. |
| tracking | Sources, PostGIS points, current positions and unpartitioned history. |
| sync | Nodes, subscriptions, receipts, checkpoints and a per-stream journal. |
| simulation | Movement profiles, routes, waypoints, scenarios and runs. |

Insert batches into `public.asset_location_history` using WGS84 longitude
then latitude. One statement trigger maintains `public.asset_locations`.
The current row is selected by capture time, source sequence and event ID.
Keep both table layouts aligned when adding telemetry columns. The demo
assumes reliable capture clocks. `public.recent_history` limits reads to
the last 24 hours by capture time. The [local launcher](Docker/start-postgres.sh) calls
`public.prune_history()` after migrations become available and every
15 minutes thereafter, deleting up to 10,000 rows per transaction even when
the simulator is stopped. Expired rows may remain in the base table until
the next successful sweep. Current positions persist until replaced.
PostgreSQL reuses freed space, so disk usage need not shrink after cleanup.
Schedule the procedure separately outside Compose.

The operation view combines assigned and overlay assets. A linked person
must explicitly opt in during an authorised session to appear there.
The views resolve membership only. The future API must check viewer rights,
owner approval, grant windows and historical consent before returning data.
The journal helper requires explicit calls by writers. The simulator writes
telemetry only. Automatic change capture and the sync API remain future work.

## Target architecture

```mermaid
flowchart LR
    subgraph Vehicle
        App[Vehicle application] <--> Local[(Edge PostgreSQL)]
        Local <--> Engine[.NET 11 sync worker]
    end
    subgraph AWS
        API[ASP.NET Core 11 sync API] <--> Policies[Domain rules and permissions]
        Policies <--> DB[(Cloud PostgreSQL)]
        Hub[Live position hub]
    end
    Engine <-->|Push and pull| API
    Engine -->|Client credentials| IdP[Keycloak]
    IdP -->|Issuer metadata and signing keys| API
    App <-->|Optional WebSocket| Hub
```

Keycloak is the identity provider for vehicles and users. Each vehicle uses
its own service account so sync can run without a signed-in operator.
The API validates the access token and derives each caller's
organisation and permitted operations server-side. A vehicle uploads its
own drones' telemetry to its organisation. Access to other assets depends
on sharing rules. Local user permissions still apply to cached data.

## Proposed V1 protocol

| Request | Durable progress |
| --- | --- |
| `POST /sync/push` | The client retries unacknowledged operations with stable IDs. The server commits each effect and its deduplication record together before acknowledging it. |
| `GET /sync/pull?cursor=…` | The server returns authorised changes, removals and an opaque next cursor. The worker applies the page and saves its cursor in one edge PostgreSQL transaction. |

Keep local edits and their pending uploads in the same transaction. Applying
remote changes must not enqueue them for upload. Separate retryable failures,
permanent rejections and conflicts so a rejected edit is visible to the user.

The engine owns batching, retries and checkpoints. Domain code defines
validation, visibility and conflict handling. Start with append-only drone
telemetry and cloud-managed asset metadata. Live positions never advance
history checkpoints. History-enabled clients pull missing samples, including
late uploads, in committed feed order independent of GPS time.

## Recovery after a lost acknowledgement

```mermaid
sequenceDiagram
    participant E as Vehicle
    participant C as Cloud API
    E->>C: Push sample X
    C->>C: Commit sample X and receipt
    C--xE: Response lost
    Note over C: Revoke asset B and grant D while vehicle is offline
    E->>C: Retry X with the same ID
    C-->>E: Confirm prior commit
    E->>C: Pull with previous cursor
    C-->>E: Remove B, add D, return next cursor
    E->>E: Commit changes and cursor together
```

The retry leaves one cloud copy of X. Access to B and D changes even when
their asset records stay unchanged. Revocation must remove cached B history when no other
grant remains. A crash before the local commit must leave the previous
cursor intact so the page can be fetched again.

## Open decisions

- Whether the sync worker runs inside the vehicle application or in its own container.
- How to track visibility changes and bootstrap clients with expired cursors.
- Offline access expiry, retention limits and conflict rules for mutable records.
