using LogAudit.Cli;
using Spectre.Console.Cli;

var app = new CommandApp<AnalyzeCommand>();
app.Configure(cfg =>
{
    cfg.SetApplicationName("logaudit");
});

return app.Run(args);
