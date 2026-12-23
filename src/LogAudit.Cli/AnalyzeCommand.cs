using System.ComponentModel;
using LogAudit.Core;
using Spectre.Console;
using Spectre.Console.Cli;

namespace LogAudit.Cli;

public sealed class AnalyzeCommand : Command<AnalyzeCommand.Settings>
{
    public sealed class Settings : CommandSettings
    {
        [CommandArgument(0, "<CSV_PATH>")]
        [Description("Path to the CSV log file to inspect.")]
        public string CsvPath { get; init; } = string.Empty;

        [CommandOption("-m|--min-ms")]
        [Description("Latency threshold in milliseconds to flag slow requests.")]
        [DefaultValue(250.0)]
        public double SlowThresholdMs { get; init; } = 250.0;
    }

    public override int Execute(CommandContext context, Settings settings, CancellationToken cancellationToken)
    {
        if (!File.Exists(settings.CsvPath))
        {
            AnsiConsole.MarkupLine($"[red]Error:[/] File not found: {Markup.Escape(settings.CsvPath)}");
            return 1;
        }

        var summary = LogAnalyzer.AnalyzeFile(settings.CsvPath, settings.SlowThresholdMs);

        AnsiConsole.MarkupLine($"[bold]LogAudit Summary[/] ({Markup.Escape(settings.CsvPath)})");
        AnsiConsole.MarkupLine(
            $"Requests: [cyan]{summary.TotalRequests}[/] | " +
            $"5xx Errors: [red]{summary.ServerErrorCount}[/] ({summary.ErrorRatePercent}%) | " +
            $"Slow (>={summary.SlowThresholdMs}ms): [yellow]{summary.SlowRequestCount}[/] | " +
            $"Avg: {summary.AverageDurationMs}ms | P95: {summary.P95DurationMs}ms");

        var table = new Table().Border(TableBorder.Rounded);
        table.AddColumn("Service");
        table.AddColumn(new TableColumn("Requests").RightAligned());
        table.AddColumn(new TableColumn("5xx").RightAligned());
        table.AddColumn(new TableColumn("Avg (ms)").RightAligned());
        table.AddColumn(new TableColumn("P95 (ms)").RightAligned());

        foreach (var svc in summary.ByService)
        {
            table.AddRow(
                Markup.Escape(svc.Service),
                svc.RequestCount.ToString(),
                svc.ServerErrorCount.ToString(),
                svc.AverageDurationMs.ToString("F2"),
                svc.P95DurationMs.ToString("F2")
            );
        }

        AnsiConsole.Write(table);
        return 0;
    }
}
