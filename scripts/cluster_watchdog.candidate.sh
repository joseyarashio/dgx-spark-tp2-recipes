#!/bin/bash
# Health watchdog for the TP=2 serving pair on :8888. Run by spark-dsv41-cluster.timer (boot + every 5 min).
# Heals (start-dsv41.sh) when any of these holds, and no start-dsv41.sh is already running (manual restarts win):
#   1. /health stays non-200 for 60 s.
#   2. The pair is broken while rank0 /health is 200 (2026-11-16: rank1 crash-looped on ncclAllGather for 40 min
#      after Node2 rebooted, and the old check never fired):
#      a. rank1 on Node2 is not running, or its RestartCount grew since the last run. The ring is set up once at
#         start, so a restarted rank1 cannot rejoin the running rank0.
#      b. the engine is idle (running = waiting = 0) and a 1-token request gets no answer within PROBE_S, twice.
#      c. requests are running, every ACTIVE RoCE rail and the engine progress counters stay flat for STALL_S, and a
#         1-token probe then gets no answer (STALL_MODE=heal; the default observe only logs).
# HEALTH_URL / METRICS_URL / CHAT_URL / RANK1_INSPECT / START / RESTART_LOCK / IB_ROOT / RDMA_COUNTERS / STALL_* /
# DEBUG=1 / DRY_RUN=1 exist for testing.
set -uo pipefail
HEALTH_URL="${HEALTH_URL:-http://127.0.0.1:8888/health}"
METRICS_URL="${METRICS_URL:-http://127.0.0.1:8888/metrics}"
CHAT_URL="${CHAT_URL:-http://127.0.0.1:8888/v1/chat/completions}"
RANK1_INSPECT="${RANK1_INSPECT:-ssh -o BatchMode=yes -o ConnectTimeout=10 joseyarashio@10.100.184.1 docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1}"
PROBE_S="${PROBE_S:-90}"
RANK0_STARTED="${RANK0_STARTED:-docker inspect -f '{{.State.StartedAt}}' dsv41-rank0}"
LOG="${LOG:-/home/joseyarashio/.cache/dsv41-1017-logs/cluster_watchdog.log}"
START="${START:-/home/joseyarashio/start-dsv41.sh}"
RESTART_LOCK="${RESTART_LOCK:-/home/joseyarashio/.cache/dsv41-1214-logs/start-dsv41.lock}"  # serializes watchdog heals
STATE="${STATE:-/home/joseyarashio/.cache/dsv41-1017-logs/cluster_watchdog.rank1}"
log() { echo "[$(date '+%F %T')] [WATCHDOG] $*" >> "$LOG"; }
# A restart is running when some process has start-dsv41.sh as argv[0] or argv[1] (bash start-dsv41.sh). Matching the
# whole command line (pgrep -f) also matched shells and editors whose arguments merely contain the name.
restart_running() {
  local c a0 a1
  for c in /proc/[0-9]*/cmdline; do
    { IFS= read -r -d '' a0; IFS= read -r -d '' a1; } < "$c" 2>/dev/null || true
    [ "${a0##*/}" = start-dsv41.sh ] || [ "${a1##*/}" = start-dsv41.sh ] && return 0
  done 2>/dev/null
  return 1
}

heal() {
  log "$1. Triggering auto-heal (dry_run=${DRY_RUN:-0})..."
  [ "${DRY_RUN:-0}" = 1 ] && exit 0
  if flock -n "$RESTART_LOCK" "$START" >> "$LOG" 2>&1; then
    log "Auto-heal completed."
    # record the new rank1 so its fresh RestartCount is the baseline for the next run
    eval "$RANK1_INSPECT" > "$STATE" 2>/dev/null || true
  else
    log "Auto-heal FAILED (exit $?)."; exit 1
  fi
  exit 0
}

if restart_running; then
  log "start-dsv41.sh already running; skip."; exit 0
fi

probe() {
  [ "$(curl -s -m "$PROBE_S" -o /dev/null -w '%{http_code}' "$CHAT_URL" -H 'Content-Type: application/json' \
    -d '{"model":"current","messages":[{"role":"user","content":"ok"}],"max_tokens":1,"temperature":0,"chat_template_kwargs":{"enable_thinking":false}}')" = 200 ]
}

# SHADOW=1: 2c only, observe only, never restarts (paths 1/2a/2b stay with the production watchdog). Forces
# DRY_RUN=1 and STALL_MODE=observe so a shadow unit cannot heal even if its environment is edited wrongly.
if [ "${SHADOW:-0}" = 1 ]; then DRY_RUN=1; STALL_MODE=observe; fi
if [ "${SHADOW:-0}" != 1 ]; then
# 1. /health
healthy=0
for i in {1..30}; do
  if [ "$(curl -s -m 5 -o /dev/null -w '%{http_code}' "$HEALTH_URL")" = 200 ]; then healthy=1; break; fi
  if restart_running; then log "start-dsv41.sh already running; skip."; exit 0; fi
  sleep 2
done
[ "$healthy" = 1 ] || heal "$HEALTH_URL unhealthy for 60s"

# 2a. rank1 container on Node2
now="$(eval "$RANK1_INSPECT" 2>/dev/null)"
prev="$(cat "$STATE" 2>/dev/null || true)"
if [ -n "$now" ]; then
  echo "$now" > "$STATE"
  st="${now%%_*}"; rest="${now#*_}"; rc="${rest%%_*}"; started="${rest#*_}"
  prc=""; pstarted=""
  if [ -n "$prev" ]; then prest="${prev#*_}"; prc="${prest%%_*}"; pstarted="${prest#*_}"; fi
  if [ "$st" != running ]; then
    heal "rank1 container is $st (RestartCount $rc) while rank0 /health is 200"
  fi
  # A grown counter means docker restarted rank1 in place. start-dsv41.sh recreates the container, which resets
  # the counter to 0, so a manual restart never looks like growth. A rank1 that restarted *before* rank0 started
  # is fine: rebooting Node1 crashes rank1 (peer gone), docker restarts it, and the new rank0 then forms the ring
  # with it (2026-11-16 18:04). Only a restart after rank0 started leaves a rank1 that cannot rejoin.
  if [ -n "$prc" ] && [ "$rc" -gt "$prc" ] 2>/dev/null; then
    r0started="$(eval "$RANK0_STARTED" 2>/dev/null)"
    if [ -n "$r0started" ] && [[ "${started:0:19}" > "${r0started:0:19}" ]]; then
      heal "rank1 restarted after rank0 started (RestartCount $prc -> $rc, rank1 $started > rank0 $r0started) while rank0 /health is 200"
    fi
    log "rank1 RestartCount $prc -> $rc, but it started ($started) before rank0 ($r0started); ring formed after, no heal."
  fi
else
  log "rank1 inspect failed (Node2 unreachable or container missing); /health is 200, not healing on this alone."
fi

# 2b. end-to-end probe, started only when the engine is idle (so a busy engine never looks hung). A hung probe
#     stays counted as running, so the retry does not wait for idle again.
idle() {
  local m; m="$(curl -s -m 5 "$METRICS_URL")" || return 1
  echo "$m" | grep -q '^tensorfold:requests_running 0$' && echo "$m" | grep -q '^tensorfold:requests_waiting 0$'
}
if idle; then
  probe && exit 0
  sleep 10
  probe && exit 0
  heal "1-token probe got no answer within ${PROBE_S}s twice (first sent while idle) and /health is 200"
fi
fi  # end of paths 1/2a/2b (skipped when SHADOW=1)

# 2c. busy but frozen. 2b never fires while a request is in flight, and a follower that dies or wedges inside a
#     decode collective leaves rank0 /health at 200 with its requests hanging (G6 capture 2026-12-21). Every TP=2
#     step, prefill chunk or decode round, moves bytes over the RoCE rails, so a pair that makes progress moves
#     port_xmit_data. Measured 2026-12-31 on p26 (0.2 s sampling, requests running): longest flat gap 2.2 s
#     (400K cold prefill alone; 240K prefill + decode + thinking), 0 s for vision. Engine counters alone stay flat
#     for a whole cold prefill (184 s at 400K), so the rails are the primary signal and the engine counters a veto.
#     A frozen verdict needs, for STALL_S of wall time: requests running, every ACTIVE rail flat, the engine progress
#     fingerprint complete and flat, and then a 1-token probe that also gets no answer. No slot count or load level is
#     assumed. Any missing or malformed signal is "coverage degraded": logged, never a restart.
#     STALL_MODE=observe (default) only logs "would heal"; STALL_MODE=heal restarts.
#     Known limits: one stuck request among others that progress is not detected (the pair is not frozen); unrelated
#     RDMA traffic on the rails would mask a freeze (rdma res show qp: only tensorfold-native QPs on 2026-12-31).
STALL_S="${STALL_S:-120}"
STALL_STEP="${STALL_STEP:-5}"
STALL_MODE="${STALL_MODE:-observe}"
IB_ROOT="${IB_ROOT:-/sys/class/infiniband}"
DEBUG="${DEBUG:-0}"
case "$STALL_S$STALL_STEP" in *[!0-9]*|"") log "2c: STALL_S/STALL_STEP not integers ($STALL_S/$STALL_STEP); 2c off."; exit 0;; esac
if [ "$STALL_S" -lt 30 ] || [ "$STALL_STEP" -lt 1 ] || [ "$STALL_STEP" -gt "$STALL_S" ]; then
  log "2c: STALL_S=$STALL_S STALL_STEP=$STALL_STEP out of range (STALL_S >= 30, 1 <= STALL_STEP <= STALL_S); 2c off."; exit 0
fi
dbg() { [ "$DEBUG" = 1 ] && log "2c: $*"; return 0; }
degraded() { log "2c: coverage degraded: $*; no stall verdict this run."; exit 0; }
active_rails() {  # port_xmit_data of every ACTIVE port; the set is re-read each step and must not change
  if [ -n "${RDMA_COUNTERS:-}" ]; then echo "$RDMA_COUNTERS"; return; fi
  local st out=""
  for st in "$IB_ROOT"/*/ports/*/state; do
    [ -f "$st" ] && grep -q ACTIVE "$st" && out="$out ${st%/state}/counters/port_xmit_data"
  done
  echo $out
}
rdma_sum() {  # $1 = counter files; prints the sum, fails on an unreadable or non-numeric file
  local s=0 f v
  for f in $1; do v="$(cat "$f" 2>/dev/null)" || return 1; case "$v" in ''|*[!0-9]*) return 1;; esac; s=$((s + v)); done
  echo "$s"
}
PROG_KEYS="generation_tokens_running decode_rounds_total prompt_tokens_total generation_tokens_total"
progress() {  # "<running> <fingerprint>"; fails unless HTTP 2xx and every key is present and numeric
  local m; m="$(curl -sf -m 5 "$METRICS_URL")" || return 1
  echo "$m" | awk -v keys="$PROG_KEYS" '
    BEGIN{n=split(keys, k, " ")}
    $1 == "tensorfold:requests_running" {r=$2}
    {for (i = 1; i <= n; i++) if ($1 == "tensorfold:" k[i]) v[i]=$2}
    END{ if (r !~ /^[0-9]+$/) exit 1
         for (i = 1; i <= n; i++) { if (v[i] !~ /^[0-9.]+$/) exit 1; fp = fp v[i] "," }
         print r " " fp }'
}

p0="$(progress)" || degraded "/metrics unreachable, non-2xx, or missing $PROG_KEYS"
[ "${p0%% *}" -gt 0 ] || exit 0   # idle: nothing to judge (not logged; 1440 runs/day)
rails="$(active_rails)"
[ -n "$rails" ] || degraded "no ACTIVE RoCE port under $IB_ROOT"
x0="$(rdma_sum "$rails")" || degraded "RoCE counter unreadable or non-numeric ($rails)"
t0=$(date +%s)
while :; do
  sleep "$STALL_STEP"
  restart_running && { log "2c: start-dsv41.sh started during the stall check; skip."; exit 0; }
  p="$(progress)" || degraded "/metrics lost during the stall check"
  [ "${p%% *}" -gt 0 ] || { dbg "drained (running 0)"; exit 0; }
  [ "$(active_rails)" = "$rails" ] || degraded "ACTIVE RoCE port set changed during the stall check"
  x="$(rdma_sum "$rails")" || degraded "RoCE counter unreadable during the stall check"
  [ "$x" = "$x0" ] || { dbg "rails moved (+$((x - x0)) B) after $(( $(date +%s) - t0 ))s"; exit 0; }
  [ "${p#* }" = "${p0#* }" ] || { dbg "engine counters moved after $(( $(date +%s) - t0 ))s, rails flat"; exit 0; }
  [ $(( $(date +%s) - t0 )) -ge "$STALL_S" ] && break
done
# Rails and engine flat for STALL_S with requests running. Confirm end to end before acting.
if probe; then
  log "2c: anomaly: ${p%% *} request(s) running, rails and engine counters flat for $(( $(date +%s) - t0 ))s, but a 1-token probe answered; no heal."
  exit 0
fi
hc="$(curl -s -m 5 -o /dev/null -w '%{http_code}' "$HEALTH_URL")"
msg="busy but frozen: ${p%% *} request(s) running, ACTIVE RoCE xmit and engine progress flat for $(( $(date +%s) - t0 ))s, 1-token probe got no answer within ${PROBE_S}s, /health now $hc"
if [ "$STALL_MODE" != heal ]; then log "2c: WOULD HEAL (STALL_MODE=$STALL_MODE): $msg"; exit 0; fi
restart_running && { log "2c: start-dsv41.sh started before heal; skip."; exit 0; }
heal "$msg"
