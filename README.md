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
.\Docker\infra-test.bat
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
The test and maintenance scripts always target the local Compose database.

| Script in Docker | Action |
| --- | --- |
| `infra-up.bat` | Start the service and wait for readiness. |
| `infra-migrate.bat` | Run [DbUp](src/EdgeSync.Cloud.DbMigrator/Program.cs) against an existing database. |
| `infra-test.bat` | Run [smoke tests](tests/cloud-smoke.sql) inside a rolled-back transaction. |
| `infra-logs.bat` | Follow PostgreSQL output. |
| `infra-prune.bat` | Immediately delete expired history. |
| `infra-down.bat` | Stop the project and keep the volume. |
| `infra-down-volumes.bat` | After confirmation, permanently delete the local database volume. |

### Evolving the schema

Add a new file under [Scripts](src/EdgeSync.Cloud.DbMigrator/Scripts) named
`YYYY-MM-DD_NNN_Description.sql` that sorts after existing scripts. Run
`infra-migrate.bat` and the smoke tests. Each script commits separately.
DbUp records embedded resource names in `public.schema_versions`. Leave
applied scripts and their names unchanged. Use a new migration for corrections.

All 35 application tables and three application views live in `public`.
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
the last 168 hours. The [local launcher](Docker/start-postgres.sh) calls
`public.prune_history()` after migrations become available and every
15 minutes thereafter, deleting up to 10,000 rows per transaction. Schedule
that procedure separately outside Compose. Current positions persist until replaced.

The operation view combines assigned and overlay assets. A linked person
must explicitly opt in during an authorised session to appear there.
The views resolve membership only. The future API must check viewer rights,
owner approval, grant windows and historical consent before returning data.
The journal helper requires explicit calls by writers. The demo has no
automatic change capture, sync API or simulator worker yet.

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

## First integration test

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

Assert one cloud copy of X. Leave B and D unchanged in the asset table
throughout the test. Revocation must remove cached B history when no other
grant remains. A crash before the local commit must leave the previous
cursor intact so the page can be fetched again.

## Open decisions

- Whether the sync worker runs inside the vehicle application or in its own container.
- How to track visibility changes and bootstrap clients with expired cursors.
- Offline access expiry, retention limits and conflict rules for mutable records.
