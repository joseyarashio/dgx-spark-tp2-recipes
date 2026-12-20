#!/bin/bash
# Review item 4: does the recall fix cost memory, on BOTH nodes? ABBA r1 p22 -> r2 p24 -> r3 p24 -> r4 p22 in one session.
# p22 = unfixed x3gm (72f543f2 / b28e5e08); p24 = served p24-ack rank0 a044c5b4 + rank1 out.p24held 0abd0126 (p24-ack
# plus a log-only rank1_held line every 16 snap_drops: kept/staged counts and MiB). Each arm: restart (fresh processes,
# swap of the ranks cleared), 3 min idle, 20 min main load (SCN_MAIN_ONLY, seed 20261220 as the first ABBA, S8 off for
# the same mix), mem_sampler 1 s (Node1 + Node2 meminfo, rank0 + lanes RSS, vmstat).
# Predeclared (abba_mem2_verdict.py): COSTS_MEMORY on a node if both p24 arms' MemAvailable min AND median are below both
# p22 arms'; the size is reported as (mean p22 - mean p24) next to the A/A spread (|r1 - r4|, |r2 - r3|).
# Leak check: rank1_held kept/staged counts must not grow without bound (last <= 2 x the median of the arm).
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1
SSH="ssh -o BatchMode=yes"
PY=$H/spark-fastfail-proxy/.venv/bin/python
R0=$H/.cache/dsv41-1214-logs/rank0.sh
R1=$H/.cache/dsv41-1214-logs/rank1.sh
O=$H/TensorFold-dsv41-zig
TOP=$B/results/abba_mem2_p22_p24_$(date +%Y%m%d_%H%M)
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
# wait for a run in progress (fp gate) to finish and restore p24
while [ -n "${WAIT_DIR:-}" ] && [ ! -e "$WAIT_DIR/DONE" ]; do sleep 30; done
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB, n2 $($SSH $W "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo" < /dev/null) GiB"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
cp -p "$R0" "$TOP/rank0.sh.p24served"; $SSH $W "cat $R1" < /dev/null > "$TOP/rank1.sh.p24served"
grep -q out.p24ack "$TOP/rank0.sh.p24served" && grep -q out.p24ack "$TOP/rank1.sh.p24served" || { log "ABORT: live scripts not p24"; exit 1; }
cp "$TOP/rank0.sh.p24served" "$TOP/rank0.sh.p24"
sed 's#out.p24ack/bin#out.p24held/bin#' "$TOP/rank1.sh.p24served" > "$TOP/rank1.sh.p24"
cp $H/.cache/dsv41-1214-logs/rank0.sh.bak.before-p23recallfix "$TOP/rank0.sh.p22"
$SSH $W "cat $H/.cache/dsv41-1214-logs/rank1.sh.bak.before-p23recallfix" < /dev/null > "$TOP/rank1.sh.p22"
grep -q out.p21x3gm "$TOP/rank0.sh.p22" && grep -q out.p21x3gm "$TOP/rank1.sh.p22" || { log "ABORT: p22 scripts"; exit 1; }
$SSH $W "mkdir -p $O/out.p24held/bin" < /dev/null; scp -q $O/out.p24held/bin/tf-dsv41-lanes $W:$O/out.p24held/bin/ || exit 1
put() { cp "$TOP/rank0.sh.$1" "$R0"; cat "$TOP/rank1.sh.$1" | $SSH $W "cat > $R1"; cp "$TOP/rank1.sh.$1" "$R1"; bash -n "$R0" && $SSH $W "bash -n $R1" < /dev/null; }
restart() {
  $H/start-dsv41.sh > "$1" 2>&1 < /dev/null; local rc=$?
  systemctl --user restart spark-fastfail-proxy
  $SSH $W "docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null < /dev/null
  sleep 8; return $rc
}
finish() {
  log "restore served p24"; put p24served; restart "$TOP/final_start.log"
  log "final live md5 $(live_md5)/$(live_md5_1) (expect a044c5b4/1693ce9e)"
  systemctl --user start spark-dsv41-cluster.timer; log "=== runner exit ==="; touch "$TOP/DONE"
  [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1; }
trap finish EXIT
systemctl --user stop spark-dsv41-cluster.timer
log "=== ABBA mem2 p22/p24 start; live $(live_md5)/$(live_md5_1); $(memline) ==="
arm() {  # $1 tag $2 p22|p24
  local T=$1 OUT=$TOP/$1; mkdir -p "$OUT"
  local e0 e1; if [ $2 = p24 ]; then e0=a044c5b4; e1=0abd0126; else e0=72f543f2; e1=b28e5e08; fi
  bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
  put $2 || exit 1
  log "[$T] restart ($2); $(memline)"
  restart "$OUT/start.log" || { log "[$T] start failed"; exit 1; }
  local m=$(live_md5) m1=$(live_md5_1)
  log "[$T] live md5 $m/$m1 (expect $e0/$e1)"
  [ "$m" = "$e0" ] && [ "$m1" = "$e1" ] || { log "[$T] md5 mismatch"; exit 1; }
  sleep 180
  local S=$(date -u +%Y-%m-%dT%H:%M:%S)
  log "[$T] idle 3 min done; $(memline)"
  "$PY" "$B/mem_sampler.py" "$OUT/mem" 3000 1 > "$OUT/mem_sampler.log" 2>&1 & local MS=$!
  SCN_FP=0 SCN_MAIN_ONLY=1 SCN_ML_MIN=20 SCN_SEED=20261220 SCN_MODEL=current IMPRINT_DIR=$H/.cache/dsv41-nvme-imprint-1214 NEEDLE_WAIT=240 \
    "$PY" "$B/run_omni_scenario_1h.py" "$OUT/scenario" > "$OUT/scenario.log" 2>&1
  log "[$T] scenario rc=$? ($(tail -n 1 "$OUT/scenario.log" | cut -c1-140)); $(memline)"
  sleep 60; touch "$OUT/mem/STOP"; wait $MS
  docker logs --since "$S" dsv41-rank0 > "$OUT/rank0.log" 2>&1
  $SSH $W "docker logs --since $S dsv41-rank1 2>&1" < /dev/null > "$OUT/rank1.log"
  log "[$T] learned $(grep -c 'tokens to disk' "$OUT/rank0.log") recalled $(grep -c 'from disk' "$OUT/rank0.log"); rank1_held lines $(grep -c rank1_held "$OUT/rank1.log"), last $(grep rank1_held "$OUT/rank1.log" | tail -1)"
}
arm r1_p22 p22
arm r2_p24 p24
arm r3_p24 p24
arm r4_p22 p22
"$PY" "$B/abba_mem2_verdict.py" "$TOP" > "$TOP/verdict.log" 2>&1
log "verdict: $(tail -n 3 "$TOP/verdict.log" | tr '\n' ';')"
