# Current state

**Stage** — Cloud demo database and real-time simulator implemented.
Sync services, edge database and Keycloak integration remain future work.

## What exists

- [Local setup and migration workflow](README.md#local-cloud-database).
  The [DbUp migrations](src/EdgeSync.Cloud.DbMigrator/Scripts)
  create 36 application tables in `public`. Lookup rows are seeded.
  The SQL views are membership helpers, not complete authorisation checks.
- [Rescue migration](README.md#rescue-demo) 008 runs with all other migrations and was applied
  to the local cloud. Three organisations, 12 users, 15 assets, two operations
  and six overlays exist. These users have no actual Keycloak accounts.
- [Real-time simulator](README.md#real-time-simulator) uses migrations 009–013
  and 016. Five connectivity profiles govern 15 assets. Lost reports are
  discarded. Start the simulator in Visual Studio to load the new profiles.
- Migration 015 reduces history to 24 hours. The Compose database
  runs cleanup every 15 minutes regardless of tracking. Next migration is 017.
- The isolated Compose project was left running on 127.0.0.1:6941.
  Stop with `Docker\infra-down.bat` to preserve its data.
- [ConcurrencyDemo](samples/ConcurrencyDemo/Program.cs) is a standalone
  [ASP.NET Core project](samples/ConcurrencyDemo/ConcurrencyDemo.csproj).
  It simulates work with a delay and has no connection to the cloud database.

## Last verified behaviour

Applied 015 and 016 locally. Cleanup preserved all 346,053 unexpired readings.
Rebuilt a disposable database from all 16 migrations. Observed a blackout,
281 generated reports with 273 written and eight discarded in one snapshot,
and a minimum persisted gap of 1.009657 seconds across 15 assets. A rolled-back
cleanup removed the sample before the cutoff and retained the cutoff and newer samples.

The web app built cleanly. Migration 013 applied locally. Over an hour of
in-memory motion sampled each second, the longest stops below 0.05 m/s
were 25 seconds for vehicles and 23 for people. In a rolled-back transaction,
PostGIS accepted all route centres
and rejected a position one metre outside the reference circle.
Previously verified all 15 current
positions, eight active operation contributions, rejection of both directions
of source mixing, dashboard filtering, single-writer lock and sequence
continuity on restart. Observed the flight phases across different assets,
but did not wait an hour for an entire cycle. Use builds and manual verification.

The migrator reads `Docker/.env` directly with DotNetEnv 3.2.0. For new
checkouts use [the template](Docker/.env.example). The build passed without
warnings. With Docker off PATH, the file and full connection string each
connected with zero pending scripts. An invalid shell port overrode the
file and failed validation, then the full connection string bypassed it.

PostgreSQL 19.0 and PostGIS 3.7.0 were verified locally. Migration 007
moved the application objects in place. The upgraded container restarted
healthy. The cleanup procedure ran on container start and manually.

The demo previously built with SDK 11.0.101 with zero warnings or errors.
Run it from the repository root with:

```powershell
dotnet run --project samples/ConcurrencyDemo --urls http://127.0.0.1:5050
```

In the local demo, concurrent `POST /api/sync/push` and
`GET /api/sync/pull` occupied both permits. A third request received
`429` with `Retry-After: 3`. `GET /health` stayed available and the next
sync request succeeded after release. The policy has no queue. Each process
has its own permits. These settings demonstrate middleware behaviour and
provide no evidence of production PostgreSQL capacity.

## Suggested next steps

1. Decide how to capture direct telemetry for sync without duplicating payloads.
2. Define how pull cursors handle a permission-only change and late commits.
3. Implement [recovery after a lost acknowledgement](README.md#recovery-after-a-lost-acknowledgement)
   across two PostgreSQL databases, including reconnect jitter and retries.
