using Microsoft.AspNetCore.RateLimiting;

var builder = WebApplication.CreateBuilder(args);

builder.Services.AddRateLimiter(options =>
{
    options.RejectionStatusCode = StatusCodes.Status429TooManyRequests;
    options.AddConcurrencyLimiter("sync", limiter =>
    {
        limiter.PermitLimit = 2;
        limiter.QueueLimit = 0;
    });
    options.OnRejected = (context, _) =>
    {
        context.HttpContext.Response.Headers.RetryAfter = "3";
        return ValueTask.CompletedTask;
    };
});

var app = builder.Build();
app.UseRouting();
app.UseRateLimiter();

// Local demo only. No authentication or database required.
var sync = app.MapGroup("/api/sync").RequireRateLimiting("sync");
sync.MapPost("/push", SimulateWork);
sync.MapGet("/pull", SimulateWork);
app.MapGet("/health", () => Results.Ok("Healthy"));

app.Run();

static async Task<IResult> SimulateWork(CancellationToken cancellationToken)
{
    await Task.Delay(TimeSpan.FromSeconds(3), cancellationToken);
    return Results.Ok("Done");
}
