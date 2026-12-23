using LogAudit.Core;
using Xunit;

namespace LogAudit.Tests;

public sealed class LogAnalyzerTests
{
    private const string SampleCsv = """
Timestamp,Service,Endpoint,StatusCode,DurationMs
2026-12-01T08:00:00Z,auth-api,/v1/login,200,80.0
2026-12-01T08:00:10Z,auth-api,/v1/login,500,320.0
2026-12-01T08:00:20Z,billing-api,/v1/charges,200,190.0
2026-12-01T08:00:30Z,billing-api,/v1/charges,503,410.0
2026-12-01T08:00:40Z,edge-gateway,/health,200,25.0
""";

    [Fact]
    public void AnalyzeReader_ComputesTotalsErrorsAndSlowRequests()
    {
        using var reader = new StringReader(SampleCsv);

        var summary = LogAnalyzer.AnalyzeReader(reader, slowThresholdMs: 250.0);

        Assert.Equal(5, summary.TotalRequests);
        Assert.Equal(2, summary.ServerErrorCount);
        Assert.Equal(40.0, summary.ErrorRatePercent);
        Assert.Equal(2, summary.SlowRequestCount);
        Assert.Equal(410.0, summary.P95DurationMs);
    }

    [Fact]
    public void AnalyzeReader_GroupsByServiceOrderedByP95Descending()
    {
        using var reader = new StringReader(SampleCsv);

        var summary = LogAnalyzer.AnalyzeReader(reader);

        Assert.Equal(3, summary.ByService.Count);
        Assert.Equal("billing-api", summary.ByService[0].Service);
        Assert.Equal("auth-api", summary.ByService[1].Service);
        Assert.Equal("edge-gateway", summary.ByService[2].Service);
    }

    [Fact]
    public void AnalyzeReader_HandlesEmptyInput()
    {
        using var reader = new StringReader("Timestamp,Service,Endpoint,StatusCode,DurationMs\n");

        var summary = LogAnalyzer.AnalyzeReader(reader);

        Assert.Equal(0, summary.TotalRequests);
        Assert.Empty(summary.ByService);
    }
}
