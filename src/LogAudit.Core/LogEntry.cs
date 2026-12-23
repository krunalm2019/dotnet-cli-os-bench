namespace LogAudit.Core;

public sealed class LogEntry
{
    public DateTimeOffset Timestamp { get; set; }
    public string Service { get; set; } = string.Empty;
    public string Endpoint { get; set; } = string.Empty;
    public int StatusCode { get; set; }
    public double DurationMs { get; set; }
}
