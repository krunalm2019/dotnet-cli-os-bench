#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

export BenchOptimized=true
export DOTNET_CLI_TELEMETRY_OPTOUT=1
export DOTNET_NOLOGO=1

TEMP_DIR="$REPO_ROOT/.bench-tmp"
PUBLISH_DIR="$REPO_ROOT/out/optimized-publish"
TOUCH_FILE="$REPO_ROOT/src/LogAudit.Core/LogAnalyzer.cs"
BACKUP_FILE="$TEMP_DIR/LogAnalyzer.cs.bak"
SHARED_NUGET_DIR="${NUGET_PACKAGES:-$HOME/.nuget/packages}"

cleanup() {
  if [[ -f "$BACKUP_FILE" ]]; then
    mv "$BACKUP_FILE" "$TOUCH_FILE"
  fi
  rm -rf "$TEMP_DIR"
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
  awk -v s="$1" -v e="$2" 'BEGIN { printf "%.2f", (e - s) / 1000.0 }'
}

# Remove build output and stop build servers, but leave packages alone
reset_build() {
  rm -rf "$PUBLISH_DIR" "$REPO_ROOT/.artifacts"
  find "$REPO_ROOT/src" "$REPO_ROOT/tests" -type d \( -name bin -o -name obj \) -exec rm -rf {} + 2>/dev/null || true
  dotnet build-server shutdown
}

# Times the full pipeline and leaves the results in t_restore, t_build, t_test, t_publish, t_total
run_pipeline() {
  local a b c d e
  a=$(now_ms)
  dotnet restore LogAudit.sln --locked-mode
  b=$(now_ms)
  dotnet build LogAudit.sln -c Release --no-restore
  c=$(now_ms)
  dotnet test LogAudit.sln -c Release --no-build
  d=$(now_ms)
  dotnet publish src/LogAudit.Cli/LogAudit.Cli.csproj -c Release --no-build -o "$PUBLISH_DIR"
  e=$(now_ms)
  t_restore=$(elapsed_sec "$a" "$b")
  t_build=$(elapsed_sec "$b" "$c")
  t_test=$(elapsed_sec "$c" "$d")
  t_publish=$(elapsed_sec "$d" "$e")
  t_total=$(elapsed_sec "$a" "$e")
}

print_summary() {
  echo "optimized_$1_restore_s=${t_restore}"
  echo "optimized_$1_build_s=${t_build}"
  echo "optimized_$1_test_s=${t_test}"
  echo "optimized_$1_publish_s=${t_publish}"
  echo "optimized_$1_total_s=${t_total}"
}

rm -rf "$TEMP_DIR"
mkdir -p "$TEMP_DIR"

echo "=== ENVIRONMENT (OPTIMIZED / LINUX) ==="
echo "OS: $(uname -srm)"
if [[ -f /etc/os-release ]]; then
  grep -E '^(PRETTY_NAME)=' /etc/os-release || true
fi
echo "CPUs: $(nproc 2>/dev/null || echo unknown)"
echo "Dotnet SDK: $(dotnet --version)"
if [[ -d "$SHARED_NUGET_DIR/csvhelper" ]]; then
  echo "Packages already in shared cache: yes"
else
  echo "Packages already in shared cache: no"
fi
echo ""

export NUGET_PACKAGES="$TEMP_DIR/nuget-cold"
export NUGET_HTTP_CACHE_PATH="$TEMP_DIR/http-cold"

# One throwaway run, so the first timed run isn't penalised for a freshly started machine
echo "--- Warm-up run (not timed) ---"
reset_build
run_pipeline

echo ""
echo "--- Running OPTIMIZED COLD pipeline (empty package cache) ---"
rm -rf "$NUGET_PACKAGES" "$NUGET_HTTP_CACHE_PATH"
reset_build
run_pipeline
cold_summary=$(print_summary cold)

echo ""
echo "--- Running OPTIMIZED CACHED pipeline (packages already on disk) ---"
export NUGET_PACKAGES="$SHARED_NUGET_DIR"
# Not timed: makes sure the packages really are there
dotnet restore LogAudit.sln --locked-mode
reset_build
run_pipeline
cached_summary=$(print_summary cached)

echo "--- Smoke test built CLI ---"
dotnet "$PUBLISH_DIR/LogAudit.Cli.dll" data/sample-logs.csv --min-ms 250

echo ""
echo "--- Running OPTIMIZED WARM rebuild (1-line edit in LogAudit.Core) ---"
cp "$TOUCH_FILE" "$BACKUP_FILE"
printf '\n// optimized warm rebuild touch\n' >> "$TOUCH_FILE"

tw_start=$(now_ms)
dotnet build LogAudit.sln -c Release --no-restore
dotnet test LogAudit.sln -c Release --no-build
dotnet publish src/LogAudit.Cli/LogAudit.Cli.csproj -c Release --no-build -o "$PUBLISH_DIR"
tw_end=$(now_ms)
warm_total=$(elapsed_sec "$tw_start" "$tw_end")

mv "$BACKUP_FILE" "$TOUCH_FILE"

echo ""
echo "=== SUMMARY: OPTIMIZED (LINUX) ==="
echo "$cold_summary"
echo "$cached_summary"
echo "optimized_warm_total_s=${warm_total}"
