#!/bin/bash
# Memory A/B (2026-12-20): does the Imprint recall fix (p23-recallfix) cost Node1 memory / swap vs the unfixed x3gm (p22)?
# ABBA: r1 p22 -> r2 p23 -> r3 p23 -> r4 p22. Every arm: restart the pair (fresh process, swap of rank0 cleared),
# 3 min idle, then OmniScenario main load only (SCN_MAIN_ONLY=1, SCN_ML_MIN=20, same SCN_SEED every arm),
# mem_sampler 1 s with /proc/vmstat, then the rank0 log's learn/recall counts. Same production Imprint dir for all
# arms (its growth is recorded). Kill switch of the scenario stays on (swap growth 512 MiB / MemAvailable 2.5 GiB).
# Predeclared reading (abba_mem_verdict.py): the fix costs memory if BOTH p23 arms are worse than BOTH p22 arms on
# Node1 swap growth AND on seconds below 3.0 GiB; the same on the opposite side means p22 is worse; otherwise no
# binary effect beyond the A/A band. After r4 the runner restores p23 (the fix) for service.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1
PY=$H/spark-fastfail-proxy/.venv/bin/python
SSH="ssh -o BatchMode=yes"
R=$H/.cache/dsv41-1214-logs/rank0.sh
R1=$H/.cache/dsv41-1214-logs/rank1.sh
TOP=${TOP:-$B/results/abba_mem_p22_p23_$(date +%Y%m%d_%H%M)}
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB swap $(awk '/SwapTotal/{t=$2}/SwapFree/{f=$2}END{printf "%.2f", (t-f)/1048576}' /proc/meminfo) GiB, n2 $($SSH $W "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo" < /dev/null) GiB"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
quiet() { bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"; }
# script pairs
P23_0=$TOP/rank0.sh.p23; P23_1=$TOP/rank1.sh.p23; P22_0=$R.bak.before-p23recallfix; P22_1=$R1.bak.before-p23recallfix
cp -p "$R" "$P23_0"; $SSH $W "cat $R1" < /dev/null > "$P23_1"
grep -q out.p23recallfix "$P23_0" && grep -q out.p23recallfix "$P23_1" || { log "ABORT: live scripts are not p23"; exit 1; }
grep -q out.p21x3gm "$P22_0" && $SSH $W "grep -q out.p21x3gm $P22_1" < /dev/null || { log "ABORT: p22 backups missing"; exit 1; }
$SSH $W "cat $P22_1" < /dev/null > "$TOP/rank1.sh.p22"
put() {  # $1 p22|p23
  if [ "$1" = p23 ]; then cp -p "$P23_0" "$R"; cat "$P23_1" | $SSH $W "cat > $R1"; cp -p "$P23_1" "$R1"
  else cp -p "$P22_0" "$R"; cat "$TOP/rank1.sh.p22" | $SSH $W "cat > $R1"; cp -p "$TOP/rank1.sh.p22" "$R1"; fi
  bash -n "$R" && $SSH $W "bash -n $R1" < /dev/null
}
restart() {  # $1 log
  $H/start-dsv41.sh > "$1" 2>&1 < /dev/null; local rc=$?
  systemctl --user restart spark-fastfail-proxy
  eval "$SSH $W docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null < /dev/null
  sleep 8; return $rc
}
restore_p23() {
  log "RESTORE p23: $1"; put p23; restart "$TOP/restore_start.log"
  log "restore live md5 $(live_md5)/$(live_md5_1) (expect 3a2389a5/b510cad7)"; touch "$TOP/RESTORED"; exit 1
}
finish() { systemctl --user start spark-dsv41-cluster.timer; log "watchdog timer started; live md5 $(live_md5)/$(live_md5_1)"; log "=== runner exit ==="; touch "$TOP/DONE"
  [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1; }
trap finish EXIT
arm() {  # $1 tag $2 p22|p23
  local T=$1 OUT=$TOP/$1; mkdir -p "$OUT"
  local e0 e1; if [ $2 = p23 ]; then e0=3a2389a5; e1=b510cad7; else e0=72f543f2; e1=b28e5e08; fi
  put $2 || restore_p23 "[$T] script put failed"
  quiet
  log "[$T] restart ($2); $(memline)"
  restart "$OUT/start.log" || restore_p23 "[$T] start failed"
  local m=$(live_md5) m1=$(live_md5_1)
  log "[$T] live md5 $m/$m1 (expect $e0/$e1)"
  [ "$m" = "$e0" ] && [ "$m1" = "$e1" ] || restore_p23 "[$T] md5 mismatch"
  sleep 180
  local S=$(date -u +%Y-%m-%dT%H:%M:%S)
  local IMP0=$(sudo -n find $H/.cache/dsv41-nvme-imprint-1214 -name '*.r0.bin' | wc -l)
  log "[$T] idle 3 min done; $(memline); imprint $IMP0"
  "$PY" "$B/mem_sampler.py" "$OUT/mem" 3000 1 > "$OUT/mem_sampler.log" 2>&1 & local MS=$!
  SCN_MAIN_ONLY=1 SCN_ML_MIN=20 SCN_SEED=20261220 SCN_MODEL=current IMPRINT_DIR=$H/.cache/dsv41-nvme-imprint-1214 NEEDLE_WAIT=240 \
    "$PY" "$B/run_omni_scenario_1h.py" "$OUT/scenario" > "$OUT/scenario.log" 2>&1
  log "[$T] scenario rc=$? ($(tail -n 1 "$OUT/scenario.log" | cut -c1-160)); $(memline)"
  sleep 60; touch "$OUT/mem/STOP"; wait $MS
  docker logs --since "$S" dsv41-rank0 > "$OUT/rank0.log" 2>&1
  log "[$T] learned-to-disk $(grep -c 'tokens to disk' "$OUT/rank0.log") from-disk $(grep -c 'from disk' "$OUT/rank0.log") crash $(grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused' "$OUT/rank0.log"); imprint $(sudo -n find $H/.cache/dsv41-nvme-imprint-1214 -name '*.r0.bin' | wc -l)"
}
systemctl --user stop spark-dsv41-cluster.timer
log "=== ABBA memory p22/p23 start; live md5 $(live_md5)/$(live_md5_1); $(memline) ==="
arm r1_p22 p22
arm r2_p23 p23
arm r3_p23 p23
arm r4_p22 p22
"$PY" "$B/abba_mem_verdict.py" "$TOP" > "$TOP/verdict.log" 2>&1
log "verdict: $(tail -n 1 "$TOP/verdict.log")"
put p23; restart "$TOP/final_start.log"; log "p23 restored for service: live md5 $(live_md5)/$(live_md5_1)"
