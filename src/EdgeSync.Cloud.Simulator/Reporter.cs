record Connectivity(string Name, int MinMs, int MaxMs, double LossPercent,
    int MeanBlackoutSeconds, int MinBlackoutSeconds, int MaxBlackoutSeconds);

// Each asset has an independent report schedule and alternating online/offline periods.
sealed class Reporter
{
    private readonly Profile asset;
    private readonly Motion motion;
    private readonly Connectivity link;
    private DateTime nextDue;
    private DateTime transition;
    private bool blackout;
    private long generated;
    private long discarded;
    private Reading? latest;
    public long Generated => generated;
    public long Discarded => discarded;

    public Reporter(Profile profile, Profile? vehicle, DateTime start)
    {
        asset = profile;
        motion = new Motion(profile, vehicle);
        link = profile.Link;
        nextDue = NextReport(start);
        transition = start + OnlineDuration();
    }

    private DateTime NextReport(DateTime now) =>
        now.AddMilliseconds(Random.Shared.NextInt64(link.MinMs, (long)link.MaxMs + 1));

    private TimeSpan OnlineDuration()
    {
        // The configured mean is measured between blackout starts, including downtime.
        var meanOnline = link.MeanBlackoutSeconds - (link.MinBlackoutSeconds + link.MaxBlackoutSeconds) / 2d;
        return TimeSpan.FromSeconds(-meanOnline * Math.Log(1 - Random.Shared.NextDouble()));
    }

    public void Tick(DateTime now, long elapsedMs, List<Reading> batch)
    {
        while (now >= transition)
        {
            blackout = !blackout;
            transition += blackout
                ? TimeSpan.FromSeconds(Random.Shared.NextInt64(link.MinBlackoutSeconds, (long)link.MaxBlackoutSeconds + 1))
                : OnlineDuration();
        }
        if (now < nextDue) return;
        nextDue = NextReport(now);
        generated++;
        if (blackout || Random.Shared.NextDouble() * 100 < link.LossPercent)
        {
            discarded++;
            return;
        }

        // Motion is a function of elapsed time. No missed positions are queued or replayed.
        latest = motion.Sample(now, elapsedMs);
        batch.Add(latest);
    }

    // Only called after the entire frame commits. Failed DB sessions discard the roster.
    public object Snapshot(DateTime now) => new
    {
        asset.Code, asset.Name, asset.Pattern, connectivity = link.Name, generated, discarded,
        delivered = generated - discarded,
        state = blackout ? "Blackout" : latest == null ? "Waiting" :
            (now - latest.Time).TotalMilliseconds > link.MaxMs + 100 ? "Stale" : "Online",
        latest?.Time, latest?.Lon, latest?.Lat, latest?.Altitude, latest?.Speed, latest?.Climb,
        latest?.Heading, latest?.Phase, latest?.Battery,
        x = (latest?.Lon - asset.Route.Lon) * asset.Route.MetresPerLongitude,
        y = (latest?.Lat - asset.Route.Lat) * 111_320
    };
}
