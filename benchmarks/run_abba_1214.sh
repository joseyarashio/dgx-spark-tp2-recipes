#!/bin/bash
# ABBA A/B of checkpoint 1017 vs 1214 (dual external review 2026-12-15, results/review_1214_ab_20261215/).
# Order 1017 -> 1214 -> 1214 -> 1017. Every run: fresh empty Imprint dir, proxy restarted (clears single-flight /
# committed-prefix state), GPU cooled to <= COOL_C (max 15 min), same new scenario seed, needle waits up to 900 s.
# Per run: start -> OmniScenario-1h (front: OmniBench standard + run_full_eval 30 questions + D1-D4; thinking
# matrix; 37 min main load) -> summary -> decode gate reps 3 -> 10 min idle tail -> crash/restart/OOM counts.
# The 1017 alias is removed from the 1214 server. At the end 1214 is left serving on its original Imprint store
# (owner: no rollback until he has read the results); the 1017 rank0.sh is restored byte-for-byte.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1
PY=$H/spark-fastfail-proxy/.venv/bin/python
SSH="ssh -o BatchMode=yes"
SEED=${SEED:-20261215}
COOL_C=${COOL_C:-50}
TOP=$B/results/abba_1214_$(date +%Y%m%d_%H%M)
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB, n2 $($SSH $W "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo") GiB, swap n1 $(awk '/SwapTotal/{t=$2}/SwapFree/{f=$2}END{printf "%.2f", (t-f)/1048576}' /proc/meminfo) GiB, swap n2 $($SSH $W "awk '/SwapTotal/{t=\$2}/SwapFree/{f=\$2}END{printf \"%.2f\", (t-f)/1048576}' /proc/meminfo") GiB"; }
rc_line() { echo "rank0 $(docker inspect dsv41-rank0 --format '{{.RestartCount}}') rank1 $($SSH $W "docker inspect dsv41-rank1 --format '{{.RestartCount}}'")"; }
R17=$H/.cache/dsv41-1017-logs/rank0.sh
R14=$H/.cache/dsv41-1214-logs/rank0.sh
cp -p "$R17" "$R17.bak.before-abba"; cp -p "$R14" "$R14.bak.before-abba"
sha256sum "$R17" "$R14" > "$TOP/rank0_sha_before.txt"

final_state() {
  # 1017 script back to original; 1214 script = original minus the 1017 alias; serve 1214 on its own store.
  cp -p "$R17.bak.before-abba" "$R17"
  sed 's# --alias DeepSeek-V4.1-Flash-1017-TF##' "$R14.bak.before-abba" > "$R14"
  log "final: 1017 rank0.sh restored ($(sha256sum "$R17" | cut -c1-12)); 1214 rank0.sh without 1017 alias"
  (setsid $H/start-dsv41-1214.sh > "$TOP/final_start.log" 2>&1 < /dev/null); log "final start rc=$? $(tail -1 "$TOP/final_start.log")"
  systemctl --user restart spark-fastfail-proxy; sleep 5
  log "final ids: $(curl -s localhost:8888/v1/models | python3 -c 'import sys,json;print(" ".join(m["id"] for m in json.load(sys.stdin)["data"]))')"
  eval "ssh -o BatchMode=yes joseyarashio@10.100.184.1 docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null
  systemctl --user start spark-dsv41-cluster.timer; log "watchdog timer restarted"
}
finish() { log "=== runner exit ==="; touch "$TOP/DONE"; [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1; }
trap finish EXIT

quiet() {  # no live engine connection for 30 s, up to 10 min (local i: the caller loops on i too)
  local i c
  for i in $(seq 1 20); do
    c=$(curl -s localhost:8888/health | python3 -c 'import sys,json;print(json.load(sys.stdin)["live"]["connections"])' 2>/dev/null || echo 0)
    [ "$c" = 0 ] && sleep 30 && c=$(curl -s localhost:8888/health | python3 -c 'import sys,json;print(json.load(sys.stdin)["live"]["connections"])' 2>/dev/null || echo 0)
    [ "$c" = 0 ] && return 0; sleep 30
  done
  log "quiet window not reached (connections $c); proceeding"
}
cool() {
  for i in $(seq 1 90); do
    t1=$(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits | head -1)
    t2=$($SSH $W "nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits | head -1")
    [ "${t1:-99}" -le "$COOL_C" ] && [ "${t2:-99}" -le "$COOL_C" ] && break
    sleep 10
  done
  echo "$t1/$t2"
}

systemctl --user stop spark-dsv41-cluster.timer; log "=== ABBA start, seed $SEED; watchdog timer stopped (it heals with 1017) ==="
i=0
for ARM in 1017 1214 1214 1017; do
  i=$((i + 1)); TAG="r${i}_${ARM}"; OUT=$TOP/$TAG; mkdir -p "$OUT"
  IMP=$H/.cache/dsv41-nvme-imprint-abba-$TAG
  if [ "$ARM" = 1017 ]; then RS=$R17; BK=$R17.bak.before-abba; START=$H/start-dsv41.sh; NAME=DeepSeek-V4.1-Flash-1017-TF
  else RS=$R14; BK=$R14.bak.before-abba; START=$H/start-dsv41-1214.sh; NAME=DeepSeek-V4.1-Flash-1214-TF; fi
  sed -e "s#--learn-dir [^ ]*#--learn-dir $IMP#" -e 's# --alias DeepSeek-V4.1-Flash-1017-TF##' "$BK" > "$RS"
  diff "$BK" "$RS" > "$OUT/rank0.diff"
  quiet
  log "[$TAG] restart with fresh Imprint $IMP"
  t0=$(date +%s); (setsid "$START" > "$OUT/start.log" 2>&1 < /dev/null); src=$?
  log "[$TAG] start rc=$src in $(( $(date +%s) - t0 ))s; $(tail -1 "$OUT/start.log")"
  model=$(curl -s localhost:8888/health | python3 -c 'import sys,json;print(json.load(sys.stdin)["model"])' 2>/dev/null)
  if [ $src != 0 ] || [ "$model" != "$NAME" ]; then log "[$TAG] ABORT: start failed or wrong model ($model)"; final_state; exit 1; fi
  docker logs dsv41-rank0 2>&1 | grep -m1 'Imprint bound' | tee -a "$OUT/imprint_bound.txt" >/dev/null
  systemctl --user restart spark-fastfail-proxy; sleep 8
  temps=$(cool)
  START_TS=$(date +%Y-%m-%dT%H:%M:%S)
  log "[$TAG] run start; model $model; $(cat "$OUT/imprint_bound.txt" | cut -c1-160); start temp $temps; $(memline); $(rc_line)"
  nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2 > "$OUT/clk_n1.csv" 2>&1 & CK1=$!
  $SSH $W "nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2" > "$OUT/clk_n2.csv" 2>&1 & CK2=$!
  "$PY" "$B/mem_sampler.py" "$OUT/mem" 9000 5 > "$OUT/mem_sampler.log" 2>&1 & MS=$!
  SCN_SEED=$SEED SCN_MODEL=current IMPRINT_DIR=$IMP NEEDLE_WAIT=900 "$PY" "$B/run_omni_scenario_1h.py" "$OUT/scenario" > "$OUT/scenario.log" 2>&1
  log "[$TAG] scenario rc=$? ($(tail -n 1 "$OUT/scenario.log" | cut -c1-200)); $(memline)"
  grep -m1 ABORT "$OUT/scenario/events.jsonl" | cut -c1-200 | sed "s/^/[$TAG] scenario ABORT: /" | tee -a "$TOP/runner.log"
  ls -t "$B"/results/full_eval_omniscenario_*.json | head -1 > "$OUT/full_eval_path.txt"
  "$PY" "$B/summarize_omni_scenario.py" "$OUT/scenario" > "$OUT/scenario_summary.log" 2>&1
  "$PY" "$B/run_decode_gate.py" --reps 3 --label "abba_$TAG" > "$OUT/decode_gate.log" 2>&1
  log "[$TAG] decode gate rc=$? ($(tail -n 1 "$OUT/decode_gate.log" | cut -c1-300))"
  sleep 600
  log "[$TAG] idle tail end: $(memline)"
  log "[$TAG] crash lines: $(docker logs --since "$START_TS" dsv41-rank0 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused'); $(rc_line); OOM kills: $(journalctl -k --since "$START_TS" --no-pager | grep -c 'Killed process'); imprint r0 files $(sudo -n find "$IMP" -name '*.r0.bin' | wc -l)"
  touch "$OUT/mem/STOP"; wait $MS; kill $CK1 $CK2 2>/dev/null
  touch "$OUT/DONE"
done
final_state
log "=== ABBA done; 1214 left serving ==="
