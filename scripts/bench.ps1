param(
    [ValidateSet("baseline", "optimized")]
    [string]$Mode = "baseline"
)

$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
Set-Location $RepoRoot

$TempDir = Join-Path $RepoRoot ".bench-tmp"
$ColdNuget = Join-Path $TempDir "nuget-cold"
$PublishDir = Join-Path $RepoRoot "out/$Mode-publish"
$TouchFile = Join-Path $RepoRoot "src/LogAudit.Core/LogAnalyzer.cs"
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

# Remove build output and stop build servers, but leave packages alone
function Reset-Build {
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $PublishDir, (Join-Path $RepoRoot ".artifacts")
    Get-ChildItem -Path (Join-Path $RepoRoot "src"), (Join-Path $RepoRoot "tests") -Include bin,obj -Directory -Recurse -ErrorAction SilentlyContinue |
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    dotnet build-server shutdown | Out-Host
}

# Times the full optimized pipeline and returns the summary lines
function Measure-Optimized {
    param([string]$Name)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $restore = Measure-Step { dotnet restore LogAudit.sln --locked-mode }
    $build   = Measure-Step { dotnet build LogAudit.sln -c Release --no-restore }
    $test    = Measure-Step { dotnet test LogAudit.sln -c Release --no-build }
    $publish = Measure-Step { dotnet publish src/LogAudit.Cli/LogAudit.Cli.csproj -c Release --no-build -o $PublishDir }
    $sw.Stop()
    $total = [math]::Round($sw.Elapsed.TotalSeconds, 2)
    return @(
        "optimized_${Name}_restore_s=$restore",
        "optimized_${Name}_build_s=$build",
        "optimized_${Name}_test_s=$test",
        "optimized_${Name}_publish_s=$publish",
        "optimized_${Name}_total_s=$total"
    )
}

function Invoke-Baseline {
    $env:BenchOptimized = "false"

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

    # One throwaway run, so the first timed run isn't penalised for a freshly started machine
    Write-Host "--- Warm-up run (not timed) ---"
    Reset-Build
    Measure-Step { dotnet restore LogAudit.sln -p:BenchOptimized=false } | Out-Null
    Measure-Step { dotnet build LogAudit.sln -c Release -p:BenchOptimized=false } | Out-Null
    Measure-Step { dotnet test LogAudit.sln -c Release -p:BenchOptimized=false } | Out-Null
    Measure-Step { dotnet publish src/LogAudit.Cli/LogAudit.Cli.csproj -c Release -o $PublishDir -p:BenchOptimized=false } | Out-Null
    Reset-Build
    Remove-Item -Recurse -Force $ColdNuget, $env:NUGET_HTTP_CACHE_PATH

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

function Invoke-Optimized {
    $env:BenchOptimized = "true"
    $env:DOTNET_CLI_TELEMETRY_OPTOUT = "1"
    $env:DOTNET_NOLOGO = "1"

    $SharedNuget = $env:NUGET_PACKAGES
    if (-not $SharedNuget) { $SharedNuget = Join-Path $HOME ".nuget/packages" }

    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $TempDir
    New-Item -ItemType Directory -Force -Path $TempDir | Out-Null

    Write-Host "=== ENVIRONMENT (OPTIMIZED / WINDOWS) ==="
    Write-Host "OS: $([System.Environment]::OSVersion.VersionString)"
    Write-Host "CPUs: $([System.Environment]::ProcessorCount)"
    Write-Host "Dotnet SDK: $(dotnet --version)"
    if (Test-Path (Join-Path $SharedNuget "csvhelper")) {
        Write-Host "Packages already in shared cache: yes"
    } else {
        Write-Host "Packages already in shared cache: no"
    }
    Write-Host ""

    $env:NUGET_PACKAGES = $ColdNuget
    $env:NUGET_HTTP_CACHE_PATH = Join-Path $TempDir "http-cold"

    # One throwaway run, so the first timed run isn't penalised for a freshly started machine
    Write-Host "--- Warm-up run (not timed) ---"
    Reset-Build
    Measure-Optimized "warmup" | Out-Null

    Write-Host ""
    Write-Host "--- Running OPTIMIZED COLD pipeline (empty package cache) ---"
    Reset-Build
    Remove-Item -Recurse -Force $ColdNuget, $env:NUGET_HTTP_CACHE_PATH
    $coldSummary = Measure-Optimized "cold"

    Write-Host ""
    Write-Host "--- Running OPTIMIZED CACHED pipeline (packages already on disk) ---"
    $env:NUGET_PACKAGES = $SharedNuget
    # Not timed: makes sure the packages really are there
    dotnet restore LogAudit.sln --locked-mode
    if ($LASTEXITCODE -ne 0) { throw "Restore failed" }
    Reset-Build
    $cachedSummary = Measure-Optimized "cached"

    Write-Host "--- Smoke test built CLI ---"
    dotnet (Join-Path $PublishDir "LogAudit.Cli.dll") data/sample-logs.csv --min-ms 250
    if ($LASTEXITCODE -ne 0) { throw "Smoke test failed" }

    Write-Host ""
    Write-Host "--- Running OPTIMIZED WARM rebuild (1-line edit in LogAudit.Core) ---"
    Copy-Item $TouchFile $BackupFile
    Add-Content -Path $TouchFile -Value "`n// optimized warm rebuild touch"

    $warmTotal = Measure-Step {
        dotnet build LogAudit.sln -c Release --no-restore
        if ($LASTEXITCODE -ne 0) { throw "Warm build failed" }
        dotnet test LogAudit.sln -c Release --no-build
        if ($LASTEXITCODE -ne 0) { throw "Warm test failed" }
        dotnet publish src/LogAudit.Cli/LogAudit.Cli.csproj -c Release --no-build -o $PublishDir
    }

    Write-Host ""
    Write-Host "=== SUMMARY: OPTIMIZED (WINDOWS) ==="
    $coldSummary + $cachedSummary | ForEach-Object { Write-Host $_ }
    Write-Host "optimized_warm_total_s=$warmTotal"
}

try {
    if ($Mode -eq "baseline") { Invoke-Baseline } else { Invoke-Optimized }
}
finally {
    if (Test-Path $BackupFile) {
        Move-Item -Force $BackupFile $TouchFile
    }
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $TempDir
}
