#!/usr/bin/env bash
# Re-run the latest cr/release fork-build while its only failures are "runner not acquired".
# Personal fork only; the local stand-in for fork-build-runner-retry.yml while its schedule never fires. See cr1315/orca#2.
# bash, needs the api.github.com entry in ~/.netrc. Run it as a user unit, outside the agent's process tree
# (a setsid nohup copy died silently when the Orca session dropped); a second start fails on the unit name:
#   systemd-run --user --unit=fork-build-retry bash "$PWD/.ci/fork-build-retry.sh"
#   journalctl --user -u fork-build-retry
set -uo pipefail
A=https://api.github.com/repos/cr1315/orca
MAX=${MAX_ATTEMPTS:-10}
POLL=${POLL_SECONDS:-180}
api() { curl -sS --netrc -H 'Accept: application/vnd.github+json' "$@"; }
log() { echo "$(date -u +%FT%TZ) $*"; }
for sig in HUP INT TERM; do trap "log 'killed by SIG$sig'; exit 1" "$sig"; done

ensure_enabled() {
  local s; s=$(api "$A/actions/workflows/fork-build.yml" | python3 -c 'import json,sys;print(json.load(sys.stdin)["state"])')
  if [[ $s != active ]]; then
    log "fork-build.yml was $s; enabling"
    api -X PUT "$A/actions/workflows/fork-build.yml/enable" -o /dev/null -w '%{http_code}\n'
  fi
}

latest() {
  api "$A/actions/workflows/fork-build.yml/runs?branch=cr/release&per_page=1" | python3 -c '
import json,sys
r=json.load(sys.stdin)["workflow_runs"][0]
print(r["id"],r["run_attempt"],r["status"],r["conclusion"],r["head_sha"][:9])'
}

# Prints "ok" when every failed job of the attempt carries the runner-not-acquired annotation.
only_runner_failures() {
  local run=$1 att=$2
  api "$A/actions/runs/$run/attempts/$att/jobs?per_page=100" | python3 -c '
import json,sys,subprocess
jobs=[j for j in json.load(sys.stdin)["jobs"] if j["conclusion"] in ("failure","cancelled","timed_out","startup_failure")]
if not jobs: print("no-failed-job"); sys.exit()
for j in jobs:
  out=subprocess.run(["curl","-sS","--netrc","https://api.github.com/repos/cr1315/orca/check-runs/%d/annotations"%j["id"]],capture_output=True,text=True).stdout
  if "was not acquired by Runner" not in "".join(a["message"] for a in json.loads(out)):
    print("other:"+j["name"]); sys.exit()
print("ok:"+", ".join(j["name"] for j in jobs))'
}

while :; do
  if ! read -r run att status concl sha < <(latest); then
    log "could not read the latest run; trying again next tick"; sleep "$POLL"; continue
  fi
  if [[ $status != completed ]]; then
    log "run $run attempt $att ($sha) is $status"; sleep "$POLL"; continue
  fi
  if [[ $concl == success ]]; then log "DONE: run $run attempt $att ($sha) succeeded"; exit 0; fi
  if [[ $concl != failure ]]; then log "STOP: run $run attempt $att ended $concl"; exit 2; fi
  verdict=$(only_runner_failures "$run" "$att")
  if [[ $verdict != ok:* ]]; then log "STOP: run $run attempt $att failed: $verdict"; exit 3; fi
  if (( att >= MAX )); then log "STOP: run $run used $att of $MAX attempts"; exit 4; fi
  ensure_enabled
  log "rerunning failed jobs of run $run (attempt $((att + 1)) of $MAX): ${verdict#ok:}"
  api -X POST "$A/actions/runs/$run/rerun-failed-jobs" -o /dev/null -w 'rerun http %{http_code}\n'
  sleep "$POLL"
done
