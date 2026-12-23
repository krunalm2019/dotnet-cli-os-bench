param(
    [ValidateSet("baseline")]
    [string]$Mode = "baseline"
)

$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
Set-Location $RepoRoot

$env:BenchOptimized = "false"

$TempDir = Join-Path $RepoRoot ".bench-tmp"
$ColdNuget = Join-Path $TempDir "nuget-cold"
$PublishDir = Join-Path $RepoRoot "out\baseline-publish"
$TouchFile = Join-Path $RepoRoot "src\LogAudit.Core\LogAnalyzer.cs"
$BackupFile = Join-Path $TempDir "LogAnalyzer.cs.bak"

function Measure-Step {
    param([scriptblock]$Action)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    & $Action | Out-Host
    if ($LASTEXITCODE -ne 0) {
        throw "Command failed with exit code $LASTEXITCODE"
    }
    $sw.Stop()
    return [math]::Round($sw.Elapsed.TotalSeconds, 2)
}

try {
    Write-Host "=== ENVIRONMENT (BASELINE / WINDOWS) ==="
    Write-Host "OS: $([System.Environment]::OSVersion.VersionString)"
    Write-Host "CPUs: $([System.Environment]::ProcessorCount)"
    Write-Host "Dotnet SDK: $(dotnet --version)"
    Write-Host ""

    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $TempDir, $PublishDir, (Join-Path $RepoRoot ".artifacts")
    Get-ChildItem -Path (Join-Path $RepoRoot "src"), (Join-Path $RepoRoot "tests") -Include bin,obj -Directory -Recurse -ErrorAction SilentlyContinue |
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue

    New-Item -ItemType Directory -Force -Path $ColdNuget | Out-Null
    $env:NUGET_PACKAGES = $ColdNuget
    $env:NUGET_HTTP_CACHE_PATH = Join-Path $TempDir "http-cold"
    dotnet build-server shutdown

    Write-Host "--- Running BASELINE COLD pipeline (uncached NuGet + implicit rebuilds) ---"
    $totalSw = [System.Diagnostics.Stopwatch]::StartNew()

    $coldRestore = Measure-Step { dotnet restore LogAudit.sln -p:BenchOptimized=false }
    $coldBuild   = Measure-Step { dotnet build LogAudit.sln -c Release -p:BenchOptimized=false }
    $coldTest    = Measure-Step { dotnet test LogAudit.sln -c Release -p:BenchOptimized=false }
    $coldPublish = Measure-Step { dotnet publish src/LogAudit.Cli/LogAudit.Cli.csproj -c Release -o $PublishDir -p:BenchOptimized=false }

    $totalSw.Stop()
    $coldTotal = [math]::Round($totalSw.Elapsed.TotalSeconds, 2)

    Write-Host "--- Smoke test built CLI ---"
    dotnet (Join-Path $PublishDir "LogAudit.Cli.dll") data/sample-logs.csv --min-ms 250
    if ($LASTEXITCODE -ne 0) { throw "Smoke test failed" }

    Write-Host ""
    Write-Host "--- Running BASELINE WARM rebuild (1-line edit in LogAudit.Core) ---"
    Copy-Item $TouchFile $BackupFile
    Add-Content -Path $TouchFile -Value "`n// baseline warm rebuild touch"

    $warmTotal = Measure-Step {
        dotnet build LogAudit.sln -c Release -p:BenchOptimized=false
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        dotnet test LogAudit.sln -c Release -p:BenchOptimized=false
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        dotnet publish src/LogAudit.Cli/LogAudit.Cli.csproj -c Release -o $PublishDir -p:BenchOptimized=false
    }

    Write-Host ""
    Write-Host "=== SUMMARY: BASELINE (WINDOWS) ==="
    Write-Host "baseline_cold_restore_s=$coldRestore"
    Write-Host "baseline_cold_build_s=$coldBuild"
    Write-Host "baseline_cold_test_s=$coldTest"
    Write-Host "baseline_cold_publish_s=$coldPublish"
    Write-Host "baseline_cold_total_s=$coldTotal"
    Write-Host "baseline_warm_total_s=$warmTotal"
}
finally {
    if (Test-Path $BackupFile) {
        Move-Item -Force $BackupFile $TouchFile
    }
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $TempDir
}
