using System.Reflection;
using DbUp;
using DotNetEnv;
using Npgsql;

try
{
    var connectionString = Environment.GetEnvironmentVariable("ConnectionStrings__CloudDatabase")
        ?? ReadLocalConnectionString();
    // Serialise competing migration runs on this database.
    await using var guard = new NpgsqlConnection(connectionString);
    await guard.OpenAsync();
    await using var command = new NpgsqlCommand(
        "SELECT pg_advisory_lock(hashtext('edge-sync-cloud-migrations'))", guard);
    await command.ExecuteNonQueryAsync();

    var result = DeployChanges.To
        .PostgresqlDatabase(connectionString)
        .JournalToPostgresqlTable("public", "schema_versions")
        .WithScriptsEmbeddedInAssembly(Assembly.GetExecutingAssembly())
        .WithTransactionPerScript()
        .LogToConsole()
        .Build()
        .PerformUpgrade();

    if (result.Successful)
    {
        Console.WriteLine($"Cloud database is up to date. Applied {result.Scripts.Count()} migrations.");
        return 0;
    }
    Console.Error.WriteLine(result.Error);
}
catch (Exception error)
{
    Console.Error.WriteLine(error.Message);
}
return 1;

static string ReadLocalConnectionString()
{
    var root = new DirectoryInfo(AppContext.BaseDirectory);
    while (root != null && !File.Exists(Path.Combine(root.FullName, "Docker", ".env")))
        root = root.Parent;

    // Keep file values local to the migrator and honour shell overrides.
    var settings = new Dictionary<string, string>();
    if (root != null)
    {
        var path = Path.Combine(root.FullName, "Docker", ".env");
        foreach (var (key, value) in Env.NoEnvVars().Load(path))
            settings[key] = value;
    }

    string Required(string key)
    {
        var value = Environment.GetEnvironmentVariable(key) ?? settings.GetValueOrDefault(key);
        if (string.IsNullOrEmpty(value))
            throw new InvalidOperationException($"Set {key} in the environment or Docker/.env.");
        return value;
    }

    if (!int.TryParse(Required("EDGE_SYNC_PORT"), out var port) || port is < 1 or > 65535)
        throw new InvalidOperationException("EDGE_SYNC_PORT must be between 1 and 65535.");

    return new NpgsqlConnectionStringBuilder
    {
        Host = "127.0.0.1",
        Port = port,
        Database = Required("EDGE_SYNC_DB"),
        Username = Required("EDGE_SYNC_USER"),
        Password = Required("EDGE_SYNC_PASSWORD")
    }.ConnectionString;
}
