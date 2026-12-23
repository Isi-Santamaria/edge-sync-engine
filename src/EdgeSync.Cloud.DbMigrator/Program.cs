using System.Reflection;
using DbUp;
using Npgsql;

try
{
    var connectionString = CloudDatabase.ConnectionString();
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
