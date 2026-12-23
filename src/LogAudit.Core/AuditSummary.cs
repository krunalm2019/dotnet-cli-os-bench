namespace LogAudit.Core;

public sealed record ServiceBreakdown(
    string Service,
    int RequestCount,
    int ServerErrorCount,
    double AverageDurationMs,
    double P95DurationMs
);

public sealed record AuditSummary(
    int TotalRequests,
    int ServerErrorCount,
    double ErrorRatePercent,
    int SlowRequestCount,
    double SlowThresholdMs,
    double AverageDurationMs,
    double P95DurationMs,
    IReadOnlyList<ServiceBreakdown> ByService
);
