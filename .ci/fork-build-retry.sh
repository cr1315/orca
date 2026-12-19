#!/usr/bin/env bash
# One sweep: re-run the latest cr/release fork-build if its only failures are "runner not acquired".
# Personal fork only; runs off GitHub because a scheduled sweeper in the fork never fired. See cr1315/orca#2.
# bash, needs the api.github.com entry in ~/.netrc. install-fork-build-retry-timer.sh runs it every few minutes;
# every tick reads the state from GitHub, so a skipped or late tick only delays the retry.
set -uo pipefail
A=https://api.github.com/repos/cr1315/orca
MAX=${MAX_ATTEMPTS:-10}
api() { curl -sS --fail-with-body --netrc -H 'Accept: application/vnd.github+json' "$@"; }

# fork-build.yml keeps turning disabled_manually right after runs, and a disabled workflow refuses re-runs.
ensure_enabled() {
  local s
  s=$(api "$A/actions/workflows/fork-build.yml" | python3 -c 'import json,sys;print(json.load(sys.stdin)["state"])') || return 1
  if [[ $s != active ]]; then
    echo "fork-build.yml was $s; enabling"
    api -X PUT "$A/actions/workflows/fork-build.yml/enable" -o /dev/null || return 1
  fi
}

latest() {
  api "$A/actions/workflows/fork-build.yml/runs?branch=cr/release&per_page=1" | python3 -c '
import json,sys
r=json.load(sys.stdin)["workflow_runs"][0]
print(r["id"],r["run_attempt"],r["status"],r["conclusion"],r["head_sha"][:9])'
}

# Prints "ok:<jobs>" when every failed job of the attempt carries the runner-not-acquired annotation.
only_runner_failures() {
  local run=$1 att=$2
  api "$A/actions/runs/$run/attempts/$att/jobs?per_page=100" | python3 -c '
import json,sys,subprocess
jobs=[j for j in json.load(sys.stdin)["jobs"] if j["conclusion"] in ("failure","cancelled","timed_out","startup_failure")]
if not jobs: print("no-failed-job"); sys.exit()
for j in jobs:
  out=subprocess.run(["curl","-sS","--fail","--netrc","https://api.github.com/repos/cr1315/orca/check-runs/%d/annotations"%j["id"]],capture_output=True,text=True,check=True).stdout
  if "was not acquired by Runner" not in "".join(a["message"] for a in json.loads(out)):
    print("other:"+j["name"]); sys.exit()
print("ok:"+", ".join(j["name"] for j in jobs))'
}

read -r run att status concl sha < <(latest) || { echo "could not read the latest run" >&2; exit 1; }
where="run $run attempt $att ($sha)"
if [[ $status != completed ]]; then echo "$where is $status"; exit 0; fi
if [[ $concl != failure ]]; then echo "$where ended $concl; nothing to do"; exit 0; fi
verdict=$(only_runner_failures "$run" "$att") || { echo "could not read the failed jobs of $where" >&2; exit 1; }
if [[ $verdict != ok:* ]]; then echo "$where failed: $verdict; not retrying"; exit 0; fi
if (( att >= MAX )); then echo "$where used $att of $MAX attempts; not retrying"; exit 0; fi
ensure_enabled || { echo "could not enable fork-build.yml" >&2; exit 1; }
api -X POST "$A/actions/runs/$run/rerun-failed-jobs" -o /dev/null || { echo "re-run of $where was refused" >&2; exit 1; }
echo "re-ran failed jobs of $where (attempt $((att + 1)) of $MAX): ${verdict#ok:}"
