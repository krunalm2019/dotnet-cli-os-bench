using System.Globalization;
using CsvHelper;
using CsvHelper.Configuration;

namespace LogAudit.Core;

public static class LogAnalyzer
{
    public static AuditSummary AnalyzeFile(string filePath, double slowThresholdMs = 250.0)
    {
        using var reader = new StreamReader(filePath);
        return AnalyzeReader(reader, slowThresholdMs);
    }

    public static AuditSummary AnalyzeReader(TextReader reader, double slowThresholdMs = 250.0)
    {
        var config = new CsvConfiguration(CultureInfo.InvariantCulture)
        {
            HasHeaderRecord = true,
            TrimOptions = TrimOptions.Trim
        };

        using var csv = new CsvReader(reader, config);
        var entries = csv.GetRecords<LogEntry>().ToList();

        if (entries.Count == 0)
        {
            return new AuditSummary(0, 0, 0, 0, slowThresholdMs, 0, 0, Array.Empty<ServiceBreakdown>());
        }

        var durations = entries.Select(e => e.DurationMs).OrderBy(d => d).ToArray();
        var serverErrors = entries.Count(e => e.StatusCode >= 500);
        var slowCount = entries.Count(e => e.DurationMs >= slowThresholdMs);
        var avgMs = Math.Round(durations.Average(), 2);
        var p95Ms = Math.Round(Percentile(durations, 0.95), 2);
        var errorRate = Math.Round((double)serverErrors / entries.Count * 100.0, 2);

        var byService = entries
            .GroupBy(e => e.Service, StringComparer.OrdinalIgnoreCase)
            .Select(g =>
            {
                var svcDurations = g.Select(x => x.DurationMs).OrderBy(d => d).ToArray();
                return new ServiceBreakdown(
                    Service: g.Key,
                    RequestCount: g.Count(),
                    ServerErrorCount: g.Count(x => x.StatusCode >= 500),
                    AverageDurationMs: Math.Round(svcDurations.Average(), 2),
                    P95DurationMs: Math.Round(Percentile(svcDurations, 0.95), 2)
                );
            })
            .OrderByDescending(s => s.P95DurationMs)
            .ToList();

        return new AuditSummary(
            TotalRequests: entries.Count,
            ServerErrorCount: serverErrors,
            ErrorRatePercent: errorRate,
            SlowRequestCount: slowCount,
            SlowThresholdMs: slowThresholdMs,
            AverageDurationMs: avgMs,
            P95DurationMs: p95Ms,
            ByService: byService
        );
    }

    private static double Percentile(double[] sortedValues, double percentile)
    {
        if (sortedValues.Length == 0)
        {
            return 0;
        }

        var index = (int)Math.Ceiling(percentile * sortedValues.Length) - 1;
        index = Math.Clamp(index, 0, sortedValues.Length - 1);
        return sortedValues[index];
    }
}
