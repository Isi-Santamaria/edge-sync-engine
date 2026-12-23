using Npgsql;
using NpgsqlTypes;

sealed class TelemetryStore(NpgsqlConnection db)
{
    public static readonly Guid Scenario = Guid.Parse("de000000-0000-4000-8000-000000000201");

    public async Task<bool> AcquireAsync(CancellationToken token)
    {
        await db.OpenAsync(token);
        await using var command = new NpgsqlCommand(
            "SELECT pg_try_advisory_lock(hashtext('north-valley-direct-simulation'))", db);
        return (bool)(await command.ExecuteScalarAsync(token))!;
    }

    public async Task<List<Profile>> LoadAsync(CancellationToken token)
    {
        const string sql = """
            SELECT a.asset_id, a.organisation_id, p.source_id, a.asset_code, a.name, p.movement_type,
                   greatest(p.interval_ms, link.min_interval_ms), p.max_speed_mps, p.max_altitude_m, p.gps_noise_m, p.phase_seconds,
                   parent.parent_asset_id, ST_X(r.centre::geometry), ST_Y(r.centre::geometry),
                   r.radius_m, w.altitude_m, ST_X(w.position::geometry), ST_Y(w.position::geometry),
                   w.dwell_seconds, link.name, greatest(p.interval_ms, link.max_interval_ms),
                   link.loss_percent, link.mean_blackout_interval_s, link.min_blackout_s, link.max_blackout_s
            FROM simulated_assets p
            JOIN connectivity_profiles link ON link.profile_id = p.connectivity_profile_id
            JOIN scenarios c USING (scenario_id)
            JOIN assets a USING (asset_id)
            JOIN location_sources s ON s.source_id = p.source_id
            JOIN routes r USING (route_id)
            JOIN waypoints w USING (route_id)
            LEFT JOIN asset_assignments parent ON parent.child_asset_id = a.asset_id
                AND parent.relationship = 'carried_by_vehicle'
                AND parent.valid_from <= now() AND (parent.valid_until IS NULL OR parent.valid_until > now())
            WHERE c.scenario_id = $1 AND c.enabled AND p.direct_simulation
              AND s.direct_simulation AND s.is_active AND a.retired_at IS NULL
            ORDER BY a.asset_code, w.sequence
            """;
        await using var command = new NpgsqlCommand(sql, db);
        command.Parameters.AddWithValue(Scenario);
        await using var reader = await command.ExecuteReaderAsync(token);
        var profiles = new List<Profile>();
        while (await reader.ReadAsync(token))
        {
            var id = reader.GetGuid(0);
            if (profiles.Count == 0 || profiles[^1].Asset != id)
            {
                profiles.Add(new(id, reader.GetGuid(1), reader.GetGuid(2), reader.GetString(3),
                    reader.GetString(4), reader.GetString(5),
                    new Connectivity(reader.GetString(19), reader.GetInt32(6), reader.GetInt32(20),
                        reader.GetFloat(21), reader.GetInt32(22), reader.GetInt32(23), reader.GetInt32(24)),
                    reader.GetFloat(7),
                    reader.GetFloat(8), reader.GetFloat(9), reader.GetInt32(10),
                    reader.IsDBNull(11) ? null : reader.GetGuid(11),
                    new(reader.GetDouble(12), reader.GetDouble(13), reader.GetFloat(15), reader.GetFloat(14), [])));
            }
            var route = profiles[^1].Route;
            route.Stops.Add(new(route.Offset(reader.GetDouble(16), reader.GetDouble(17)), reader.GetInt32(18)));
        }
        return profiles;
    }

    public async Task<DateTime> StartAsync(Guid run, CancellationToken token)
    {
        const string sql = """
            CREATE TEMP TABLE samples (
                asset uuid, source uuid, org uuid, captured timestamptz, lon float8, lat float8,
                msl float8, agl float8, speed float8, climb float8, heading float8,
                accuracy float8, battery float8, phase text
            ) ON COMMIT DELETE ROWS;
            UPDATE runs SET status='failed', ended_at=now()
                WHERE scenario_id=@scenario AND status='running';
            INSERT INTO runs (run_id,scenario_id,status) VALUES (@run,@scenario,'running');
            SELECT min(started_at) FROM runs WHERE scenario_id=@scenario;
            """;
        await using var cmd = new NpgsqlCommand(sql, db);
        cmd.Parameters.AddWithValue("run", run);
        cmd.Parameters.AddWithValue("scenario", Scenario);
        return (DateTime)(await cmd.ExecuteScalarAsync(token))!;
    }

    public async Task EndAsync(Guid run)
    {
        await using var cmd = new NpgsqlCommand(
            "UPDATE runs SET status='completed', ended_at=now() WHERE run_id=$1", db);
        cmd.Parameters.AddWithValue(run);
        await cmd.ExecuteNonQueryAsync();
    }

    public async Task WriteAsync(List<Reading> batch, CancellationToken token)
    {
        await using var transaction = await db.BeginTransactionAsync(token);
        await using (var writer = await db.BeginBinaryImportAsync("COPY pg_temp.samples FROM STDIN (FORMAT BINARY)", token))
        {
            foreach (var row in batch)
            {
                var p = row.Asset;
                await writer.StartRowAsync(token);
                await writer.WriteAsync(p.Asset, token);
                await writer.WriteAsync(p.Source, token);
                await writer.WriteAsync(p.Organisation, token);
                await writer.WriteAsync(row.Time, NpgsqlDbType.TimestampTz, token);
                await writer.WriteAsync(row.Lon, token);
                await writer.WriteAsync(row.Lat, token);
                await writer.WriteAsync(row.Altitude + p.Route.Elevation, token);
                await writer.WriteAsync(row.Altitude, token);
                await writer.WriteAsync(row.Speed, token);
                await writer.WriteAsync(row.Climb, token);
                await writer.WriteAsync(row.Heading, token);
                await writer.WriteAsync(p.Noise, token);
                if (row.Battery is double battery) await writer.WriteAsync(battery, token);
                else await writer.WriteNullAsync(token);
                await writer.WriteAsync(row.Phase, token);
            }
            await writer.CompleteAsync(token);
        }

        // One trigger invocation per batch. Allocate durable IDs even across worker restarts.
        const string sql = """
            INSERT INTO public.asset_location_history
                (source_id, sequence, organisation_id, asset_id, recorded_at, position, altitude_msl_m,
                 altitude_agl_m, ground_speed_mps, vertical_speed_mps, heading_deg, accuracy_m,
                 battery_percent, telemetry)
            SELECT source, nextval('public.direct_sample_sequence'), org, asset, captured,
                   ST_Point(lon, lat, 4326)::geography, msl, agl, speed, climb,
                   LEAST(heading, 359.9999), accuracy, battery, jsonb_build_object('phase', phase)
            FROM pg_temp.samples ORDER BY captured, asset
            """;
        await using var cmd = new NpgsqlCommand(sql, db);
        await cmd.ExecuteNonQueryAsync(token);
        await transaction.CommitAsync(token);
    }
}
