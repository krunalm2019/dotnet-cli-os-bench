# dotnet-cli-os-bench
A repo to showcase dotnet CLI runs (GitHub Ubuntu & Windows, InstaBox Debian) benchmarked, tuned and compared over a demo project. Below are further details on it.

## The Demo Project:
LogAudit is a small .NET 10 based project that reads a CSV of request logs and outputs errors, slow requests and response time per service. It is only used to give benchmarks something real to build: 3 projects with 3 tests and a 500 row csv file.

## Results [3 runs each per row and middle value (median)]
| Seconds | Before | Tuned | Saved |
|---|---:|---:|---:|
| Ubuntu cold | 8.97 | 6.79 | 24% |
| Ubuntu one line change rebuild | 5.38 | 3.20 | 41% |
| Windows cold | 9.80 | 8.14 | 20% |
| Windows one line change rebuild | 6.26 | 3.79 | 32% |
| InstaBox cold | 9.46 | 7.07 | 25% |
| InstaBox one line change rebuild | 5.46 | 3.31 | 36% |

Saved is worked out in each run, then the middle of 3 is used, so it won't match the columns exactly.

Links:

- GitHub runs: [run 1](https://github.com/krunalm2019/dotnet-cli-os-bench/actions/runs/51421911281), [run 2](https://github.com/krunalm2019/dotnet-cli-os-bench/actions/runs/51424006913), [run 3](https://github.com/krunalm2019/dotnet-cli-os-bench/actions/runs/51424516672)
- InstaBox runs: [trimmed log](results/instabox-debian.log)

## What was measured
4 steps: restore (dotnet way to get NuGet packages), build, test, publish

| Name | Packages on disk? | Old build output? | Notes |
|---|---|---|---|
| Cold | no | no | a first build |
| Cached (tuned only) | yes | no | a repeat CI run |
| Warm | yes | yes (one line changed) | everyday coding |

* Cold before vs cold tuned is the fair test of the tuning.
* Cold tuned vs cached tuned shows what the package cache adds (Ubuntu 14%, Windows 10%, InstaBox 11%).
* Warm is build, test, publish only with no separate restore step.

## What was tuned
* Before: normal restore, build, test and publish. Later steps check packages again for projects each time.
* After: restore once, then `--no-restore` on build and `--no-build` on test and publish.
* Lockfiles pin exact packages for better caching in GitHub CI.
* Code analyzers are off for faster builds, but we lose the code-quality checks.
* Smaller changes: one `.artifacts` output folder, .NET telemetry off & logo off.

## How scripts measure
* Bash script for Linux, PowerShell for Windows - both run the same steps & print same result names.
* One untimed warm-up first, then packages, build output and background build processes are cleared.
* Bash uses system uptime clock, PowerShell uses .NET stopwatch.
* Before and after are measured on the same machine, one after the other.
* Machines: GitHub Ubuntu 26.04.1 and Windows Server 2025, 4 CPUs each. InstaBox Debian 13, 4 CPUs, 8 GB. .NET SDK 10.0.405 on all three.

## What went wrong
* Before and tuned ran on separate machines, which made Windows look slower after tuning ([run 51416548483](https://github.com/krunalm2019/dotnet-cli-os-bench/actions/runs/51416548483)), so both now run on one machine.
* One step took -0.31 seconds ([run 51420490893](https://github.com/krunalm2019/dotnet-cli-os-bench/actions/runs/51420490893)) on Ubuntu CI. So I looked into it as that can't be correct and found that the date command on Ubuntu 26.04 can print wrong milliseconds. I changed the timer and ran everything again. https://github.com/uutils/coreutils/issues/15697

## Additional Notes
* The warm up hides the slow start of a fresh CI machine.
* The test step saved the most time. Cold restore got slightly slower.
* Changes were timed together, so I can't say how much each one saved.
* InstaBox (https://instabox.sh/) machine was used on the free tier, and was idle before the benchmarks ran.
* It isn't about finding which environment is faster but the tuning part.

## Run it yourself
- Needs the .NET 10 SDK
- Linux/macOS: `bash scripts/bench-baseline.sh`, then `bash scripts/bench-optimized.sh`
- Windows: `pwsh -File scripts/bench.ps1 -Mode baseline`, then the same with `-Mode optimized`

Full steps on a fresh Linux machine or InstaBox:
```bash
# install .NET 10
curl -fsSL https://dot.net/v1/dotnet-install.sh -o dotnet-install.sh
bash dotnet-install.sh --version 10.0.405
export DOTNET_ROOT="$HOME/.dotnet" PATH="$HOME/.dotnet:$PATH"

# get the repo and run both
git clone https://github.com/krunalm2019/dotnet-cli-os-bench.git
cd dotnet-cli-os-bench
bash scripts/bench-baseline.sh
bash scripts/bench-optimized.sh
```