# Current state

**Stage** — Local cloud database implemented. Sync services, edge database,
simulator worker and Keycloak integration remain future work.

## What exists

- [Local setup and migration workflow](README.md#local-cloud-database).
  Seven embedded [DbUp migrations](src/EdgeSync.Cloud.DbMigrator/Scripts)
  create 35 application tables in `public`. Lookup rows are seeded.
  The SQL views are membership helpers, not complete authorisation checks.
- The isolated Compose project was left running on 127.0.0.1:6941.
  Stop with `Docker\infra-down.bat` to preserve its data.
- [ConcurrencyDemo](samples/ConcurrencyDemo/Program.cs) is a standalone
  [ASP.NET Core project](samples/ConcurrencyDemo/ConcurrencyDemo.csproj).
  It simulates work with a delay and has no connection to the cloud database.

## Last verified behaviour

The migrator reads `Docker/.env` directly with DotNetEnv 3.2.0. For new
checkouts use [the template](Docker/.env.example). The build passed without
warnings. With Docker off PATH, the file and full connection string each
connected with zero pending scripts. An invalid shell port overrode the
file and failed validation, then the full connection string bypassed it.

PostgreSQL 19.0 and PostGIS 3.7.0 were verified locally. Migration 007
moved the application objects in place. All seven scripts also passed on
a disposable fresh database. The upgraded container restarted healthy,
the migrator found no pending scripts, and manual pruning succeeded. The
[smoke test](tests/cloud-smoke.sql) passed with rollback, covering overlays,
ownership, joint operations, opt-in and revocation, out-of-order telemetry,
deduplication, retention and journal positions. The cleanup procedure ran
on container start and manually. No load test or destructive volume reset ran.

The demo previously built with SDK 11.0.101 with zero warnings or errors.
Run it from the repository root with:

```powershell
dotnet run --project samples/ConcurrencyDemo --urls http://127.0.0.1:5050
```

In a local smoke test, concurrent `POST /api/sync/push` and
`GET /api/sync/pull` occupied both permits. A third request received
`429` with `Retry-After: 3`. `GET /health` stayed available and the next
sync request succeeded after release. The policy has no queue. Each process
has its own permits. These settings demonstrate middleware behaviour and
provide no evidence of production PostgreSQL capacity.

## Suggested next steps

1. Design synthetic seed data and a direct bulk writer. Decide how writers
   record changes using the journal without duplicating high-volume telemetry.
2. Define how pull cursors handle a permission-only change and late commits.
3. When implementation starts, exercise the [README scenario](README.md#first-integration-test)
   against two PostgreSQL databases. Test reconnect jitter and retry behaviour
   under load once there is a real ingestion path.
