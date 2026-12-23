using Microsoft.AspNetCore.HostFiltering;

var builder = WebApplication.CreateBuilder(args);
builder.WebHost.UseUrls("http://127.0.0.1:5177");
builder.Services.Configure<HostFilteringOptions>(options =>
    options.AllowedHosts = ["localhost", "127.0.0.1"]);
builder.Services.AddSingleton<SimulationWorker>();
builder.Services.AddHostedService(sp => sp.GetRequiredService<SimulationWorker>());

var app = builder.Build();
app.UseDefaultFiles();
app.UseStaticFiles();
app.MapGet("/api/fleet", (SimulationWorker worker, HttpResponse response) =>
{
    response.Headers.CacheControl = "no-store";
    return Results.Ok(worker.Snapshot);
});
app.Run();
