#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

# Keep build tuning off for the baseline run
export BenchOptimized=false

# Isolate cold NuGet cache so baseline reflects a fresh uncached CI run
COLD_NUGET_DIR="$REPO_ROOT/.bench-tmp/nuget-cold"
PUBLISH_DIR="$REPO_ROOT/out/baseline-publish"
TOUCH_FILE="$REPO_ROOT/src/LogAudit.Core/LogAnalyzer.cs"
BACKUP_FILE="$REPO_ROOT/.bench-tmp/LogAnalyzer.cs.bak"

cleanup() {
  if [[ -f "$BACKUP_FILE" ]]; then
    mv "$BACKUP_FILE" "$TOUCH_FILE"
  fi
  rm -rf "$REPO_ROOT/.bench-tmp"
}
trap cleanup EXIT

# Uses the uptime clock because date +%3N can drop leading zeros on Ubuntu 26.04,
# which gives wrong (even negative) times
now_ms() {
  if [[ -r /proc/uptime ]]; then
    local up _
    read -r up _ < /proc/uptime
    echo $(( 10#${up/./} * 10 ))
  else
    # macOS
    python3 -c 'import time; print(int(time.monotonic()*1000))'
  fi
}

elapsed_sec() {
  local start_ms="$1"
  local end_ms="$2"
  awk -v s="$start_ms" -v e="$end_ms" 'BEGIN { printf "%.2f", (e - s) / 1000.0 }'
}

echo "=== ENVIRONMENT (BASELINE / LINUX) ==="
echo "OS: $(uname -srm)"
if [[ -f /etc/os-release ]]; then
  grep -E '^(PRETTY_NAME)=' /etc/os-release || true
fi
echo "CPUs: $(nproc 2>/dev/null || echo unknown)"
echo "Dotnet SDK: $(dotnet --version)"
echo ""

# Clean previous build artifacts and isolate NuGet cache
rm -rf "$REPO_ROOT/.bench-tmp" "$PUBLISH_DIR" "$REPO_ROOT/.artifacts"
find "$REPO_ROOT/src" "$REPO_ROOT/tests" -type d \( -name bin -o -name obj \) -exec rm -rf {} + 2>/dev/null || true
mkdir -p "$COLD_NUGET_DIR"
export NUGET_PACKAGES="$COLD_NUGET_DIR"
export NUGET_HTTP_CACHE_PATH="$REPO_ROOT/.bench-tmp/http-cold"
dotnet build-server shutdown

# One throwaway run, so the first timed run isn't penalised for a freshly started machine
echo "--- Warm-up run (not timed) ---"
dotnet restore LogAudit.sln -p:BenchOptimized=false
dotnet build LogAudit.sln -c Release -p:BenchOptimized=false
dotnet test LogAudit.sln -c Release -p:BenchOptimized=false
dotnet publish src/LogAudit.Cli/LogAudit.Cli.csproj -c Release -o "$PUBLISH_DIR" -p:BenchOptimized=false
rm -rf "$REPO_ROOT/.bench-tmp" "$PUBLISH_DIR"
find "$REPO_ROOT/src" "$REPO_ROOT/tests" -type d \( -name bin -o -name obj \) -exec rm -rf {} + 2>/dev/null || true
mkdir -p "$COLD_NUGET_DIR"
dotnet build-server shutdown

echo "--- Running BASELINE COLD pipeline (uncached NuGet + implicit rebuilds) ---"
t_total_start=$(now_ms)

t0=$(now_ms)
dotnet restore LogAudit.sln -p:BenchOptimized=false
t1=$(now_ms)
cold_restore=$(elapsed_sec "$t0" "$t1")

t0=$(now_ms)
dotnet build LogAudit.sln -c Release -p:BenchOptimized=false
t1=$(now_ms)
cold_build=$(elapsed_sec "$t0" "$t1")

t0=$(now_ms)
dotnet test LogAudit.sln -c Release -p:BenchOptimized=false
t1=$(now_ms)
cold_test=$(elapsed_sec "$t0" "$t1")

t0=$(now_ms)
dotnet publish src/LogAudit.Cli/LogAudit.Cli.csproj -c Release -o "$PUBLISH_DIR" -p:BenchOptimized=false
t1=$(now_ms)
cold_publish=$(elapsed_sec "$t0" "$t1")

t_total_end=$(now_ms)
cold_total=$(elapsed_sec "$t_total_start" "$t_total_end")

echo "--- Smoke test built CLI ---"
dotnet "$PUBLISH_DIR/LogAudit.Cli.dll" data/sample-logs.csv --min-ms 250

echo ""
echo "--- Running BASELINE WARM rebuild (1-line edit in LogAudit.Core) ---"
cp "$TOUCH_FILE" "$BACKUP_FILE"
printf '\n// baseline warm rebuild touch\n' >> "$TOUCH_FILE"

tw_start=$(now_ms)
dotnet build LogAudit.sln -c Release -p:BenchOptimized=false
dotnet test LogAudit.sln -c Release -p:BenchOptimized=false
dotnet publish src/LogAudit.Cli/LogAudit.Cli.csproj -c Release -o "$PUBLISH_DIR" -p:BenchOptimized=false
tw_end=$(now_ms)
warm_total=$(elapsed_sec "$tw_start" "$tw_end")

mv "$BACKUP_FILE" "$TOUCH_FILE"

echo ""
echo "=== SUMMARY: BASELINE (LINUX) ==="
echo "baseline_cold_restore_s=${cold_restore}"
echo "baseline_cold_build_s=${cold_build}"
echo "baseline_cold_test_s=${cold_test}"
echo "baseline_cold_publish_s=${cold_publish}"
echo "baseline_cold_total_s=${cold_total}"
echo "baseline_warm_total_s=${warm_total}"
