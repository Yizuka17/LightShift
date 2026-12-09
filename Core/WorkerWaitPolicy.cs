namespace LightShift.Core;

// An awake-time safety net, not a wake timer. An exact parent registration must
// cover the registry source that actually supplied the decoded state.
public static class WorkerWaitPolicy
{
    public const int HealthySeconds = 300;
    public const int RetrySeconds = 10;
    public static bool Covers(string? watchedPath, string? statePath)
    {
        int separator = statePath?.LastIndexOf('\\') ?? -1;
        return watchedPath is not null && separator > 0 &&
            string.Equals(watchedPath, statePath![..separator], StringComparison.OrdinalIgnoreCase);
    }
    public static TimeSpan NightLightDelay(bool sourceCovered, bool testMode = false) =>
        TimeSpan.FromSeconds(testMode ? 1 : sourceCovered ? HealthySeconds : RetrySeconds);
}
