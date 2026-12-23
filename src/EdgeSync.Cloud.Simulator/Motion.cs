using System.Numerics;

record Profile(Guid Asset, Guid Organisation, Guid Source, string Code, string Name, string Pattern, Connectivity Link,
    double Speed, double Height, double Noise, int Phase, Guid? Vehicle, Route Route);

record Stop(Vector2 Point, int Dwell);
record Route(double Lon, double Lat, double Elevation, double Radius, List<Stop> Stops)
{
    // Local tangent plane for the small North Valley patrol areas.
    public double MetresPerLongitude => 111_320 * Math.Cos(Lat * Math.PI / 180);
    public Vector2 Offset(double lon, double lat) =>
        new((float)((lon - Lon) * MetresPerLongitude), (float)((lat - Lat) * 111_320));
}

readonly record struct Pose(Vector2 Point, double Height, string Phase, double? Battery = null);
record Reading(Profile Asset, DateTime Time, double Lon, double Lat, double Altitude,
    double Speed, double Climb, double Heading, string Phase, double? Battery);

sealed class Motion(Profile profile, Profile? carrier)
{
    private const int FlightSeconds = 1200;
    private const int RechargeSeconds = 120;
    private const int MaxStopSeconds = 30;
    private static readonly int[] PatrolStops = [8, 16, 22];
    private readonly Random random = new();
    private double heading;

    public Reading Sample(DateTime utc, long elapsedMs)
    {
        var t = elapsedMs / 1000d + profile.Phase;
        var pose = At(t);
        // Derive reported motion from the true track, before adding GPS error.
        var previous = At(t - 0.1);
        var velocity = (pose.Point - previous.Point) * 10;
        if (velocity.Length() > 0.05)
            heading = (Math.Atan2(velocity.X, velocity.Y) * 180 / Math.PI + 360) % 360;
        var position = pose.Point + Polar(random.NextDouble() * Math.Tau,
            profile.Noise * Math.Sqrt(random.NextDouble()));
        return new(profile, utc, profile.Route.Lon + position.X / profile.Route.MetresPerLongitude,
            profile.Route.Lat + position.Y / 111_320, pose.Height, velocity.Length(),
            (pose.Height - previous.Height) * 10, heading, pose.Phase, pose.Battery);
    }

    private Pose At(double t) => profile.Pattern switch
    {
        "waypoints" => Drive(profile, t),
        "stationary" => new(profile.Route.Stops[0].Point + new Vector2(8, 4), 0, "stationary"),
        "random_walk" => Walk(t),
        "orbit" or "search_grid" => Fly(t),
        _ => throw new InvalidOperationException($"Unsupported pattern: {profile.Pattern}")
    };

    // Freeze progress during a pause. Integrate two-second speed ramps at each end
    // so the operator stops and resumes at the same point, including across restarts.
    private Pose Walk(double t)
    {
        const int leg = 90;
        const int ramp = 2;
        const int travel = leg - ramp;
        var cycle = leg * PatrolStops.Length + PatrolStops.Sum();
        var progress = Math.Floor(t / cycle) * PatrolStops.Length * travel;
        var remaining = Wrap(t, cycle);
        foreach (var stop in PatrolStops)
        {
            if (remaining < leg) break;
            remaining -= leg + stop;
            progress += travel;
            if (remaining < 0) break;
        }

        var moving = Math.Max(0, remaining);
        progress += moving switch
        {
            < ramp => moving * moving / (2 * ramp),
            > leg - ramp => travel - (leg - moving) * (leg - moving) / (2 * ramp),
            _ => moving - ramp / 2.0
        };
        var phase = progress * Math.Tau / 180;
        var time = (0.85 * progress - 0.15 * Math.Sin(phase) * 180 / Math.Tau) * profile.Speed;
        var point = Polar(time / 150, 85) + Polar(time / 85, 24) + Polar(time / 37, 5);
        return new(point, 0, remaining < 0 ? "paused" : "patrol");
    }

    private static double Wrap(double time, double period) => (time % period + period) % period;
    private static double Ease(double u) => u * u * (3 - 2 * u);
    private static Vector2 Polar(double angle, double radius) =>
        new((float)(Math.Cos(angle) * radius), (float)(Math.Sin(angle) * radius));

    private static Pose Drive(Profile vehicle, double t)
    {
        var stops = vehicle.Route.Stops;
        // Repeat as soon as the vehicle returns home, independently of the drone clock.
        double TravelSeconds(int i) =>
            1.5 * Vector2.Distance(stops[i].Point, stops[(i + 1) % stops.Count].Point) / vehicle.Speed;
        double lap = 0;
        for (int i = 0; i < stops.Count; i++)
            lap += Math.Min(stops[i].Dwell, MaxStopSeconds) + TravelSeconds(i);
        var remaining = Wrap(t, lap);
        for (int i = 0; i < stops.Count; i++)
        {
            var from = stops[i];
            var to = stops[(i + 1) % stops.Count];
            remaining -= Math.Min(from.Dwell, MaxStopSeconds);
            if (remaining < 0) return new(from.Point, 0, "parked");

            // Smoothstep peaks at 1.5 times the average speed.
            var duration = TravelSeconds(i);
            if (remaining < duration)
                return new(Vector2.Lerp(from.Point, to.Point, (float)Ease(remaining / duration)), 0, "driving");
            remaining -= duration;
        }
        return new(stops[0].Point, 0, "parked");
    }

    private Pose Fly(double t)
    {
        var vehicle = carrier!;
        var basePoint = Drive(vehicle, t).Point;
        var age = Wrap(t - (profile.Pattern == "orbit" ? 120 : 0), FlightSeconds + RechargeSeconds);
        // Short demo recharge while riding the carrier. Simulation time remains wall-clock time.
        if (age >= FlightSeconds)
            return new(basePoint, 0, "charging", 15 + 85 * (age - FlightSeconds) / RechargeSeconds);

        var battery = 100 - 85 * age / FlightSeconds;
        var height = profile.Height;
        if (age < 35)
            return new(basePoint, height * Ease(age / 35), "takeoff", battery);
        if (age < 140)
            return new(Vector2.Lerp(basePoint, Mission(0), (float)Ease((age - 35) / 105)), height, "outbound", battery);
        if (age < 1060)
            return new(Mission(age - 140), height, profile.Pattern, battery);
        if (age < 1165)
            return new(Vector2.Lerp(Mission(920), basePoint, (float)Ease((age - 1060) / 105)), height, "returning", battery);
        return new(basePoint, height * Ease((FlightSeconds - age) / 35), "landing", battery);
    }

    private Vector2 Mission(double seconds)
    {
        // Ease into and out of the survey over ten seconds at either end.
        var t = seconds switch
        {
            < 10 => seconds * seconds / 20,
            > 910 => 910 - (920 - seconds) * (920 - seconds) / 20,
            _ => seconds - 5
        };
        var radius = profile.Route.Radius;
        if (profile.Pattern == "orbit")
            return Polar(t * profile.Speed / radius, radius);

        // Sweep six parallel lanes, reversing the lane order at the boundary.
        var leg = 3.2 * radius / profile.Speed;
        var n = (int)(t / leg);
        var u = t / leg - n;
        double Lane(int index) => radius * 0.6 * (1 - Math.Abs(index % 10 - 5) / 2.5);
        var x = (n % 2 == 0 ? -1 : 1) * radius * 0.8 * Math.Cos(Math.PI * u);
        var y = Lane(n) + (Lane(n + 1) - Lane(n)) * Ease(Math.Clamp((u - 0.75) * 4, 0, 1));
        return new((float)x, (float)y);
    }
}
