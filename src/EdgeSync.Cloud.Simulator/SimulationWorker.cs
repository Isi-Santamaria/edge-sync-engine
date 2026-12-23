using Npgsql;

sealed class SimulationWorker(ILogger<SimulationWorker> log) : BackgroundService
{
    private volatile object snapshot = new { status = "Starting" };
    public object Snapshot => snapshot;

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        var config = new NpgsqlConnectionStringBuilder(CloudDatabase.ConnectionString())
        {
            Pooling = false, ApplicationName = "EdgeSync direct simulator"
        };
        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                await using var db = new NpgsqlConnection(config.ConnectionString);
                var store = new TelemetryStore(db);
                if (!await store.AcquireAsync(stoppingToken))
                    snapshot = new { status = "Another simulator is running" };
                else
                    await RunAsync(store, stoppingToken);
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { break; }
            catch (Exception ex)
            {
                log.LogError(ex, "Telemetry session failed. Retrying in five seconds.");
                snapshot = new { status = "Waiting for database or configuration" };
            }
            await Task.Delay(TimeSpan.FromSeconds(5), stoppingToken);
        }
    }

    private async Task RunAsync(TelemetryStore store, CancellationToken token)
    {
        var roster = await store.LoadAsync(token);
        if (roster.Count == 0)
        {
            snapshot = new { status = "No active direct profiles" };
            return;
        }

        var fleet = roster.Select(p =>
        {
            Profile? vehicle = null;
            if (p.Pattern is "orbit" or "search_grid")
            {
                vehicle = roster.SingleOrDefault(v => v.Asset == p.Vehicle && v.Pattern == "waypoints");
                if (vehicle == null || vehicle.Phase != p.Phase || vehicle.Route.Lon != p.Route.Lon
                    || vehicle.Route.Lat != p.Route.Lat)
                    throw new InvalidOperationException($"Missing matching carrier route for {p.Code}");
            }
            return new Reporter(p, vehicle, DateTime.UtcNow);
        }).ToList();

        var run = Guid.NewGuid();
        var origin = await store.StartAsync(run, token);
        log.LogInformation("Started {Run} for {Count} direct assets", run, fleet.Count);
        var nextSnapshot = DateTime.MinValue;
        var batch = new List<Reading>();
        var rateWindow = new Queue<DateTime>();
        using var timer = new PeriodicTimer(TimeSpan.FromMilliseconds(50));

        try
        {
            while (await timer.WaitForNextTickAsync(token))
            {
                var now = DateTime.UtcNow;
                var elapsed = Math.Max(0, (long)(now - origin).TotalMilliseconds);
                foreach (var reporter in fleet)
                    reporter.Tick(now, elapsed, batch);

                // One bounded frame in flight. Skip missed ticks instead of replaying a burst.
                if (batch.Count > 0)
                {
                    await store.WriteAsync(batch, CancellationToken.None);
                    for (var i = 0; i < batch.Count; i++) rateWindow.Enqueue(now);
                    batch.Clear();
                }
                // Keep the dashboard alive even if every report is lost.
                if (now < nextSnapshot) continue;
                nextSnapshot = now.AddMilliseconds(250);
                while (rateWindow.TryPeek(out var timestamp) && timestamp <= now.AddSeconds(-1))
                    rateWindow.Dequeue();
                var generated = fleet.Sum(r => r.Generated);
                var discarded = fleet.Sum(r => r.Discarded);
                snapshot = new
                {
                    status = "Running", at = now, rate = rateWindow.Count,
                    generated, discarded, written = generated - discarded,
                    assets = fleet.Select(reporter => reporter.Snapshot(now)).ToArray()
                };
            }
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        await store.EndAsync(run);
    }
}
