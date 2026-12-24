#!/bin/bash
# q_mark side-effect probe with system prompts (gates/nonbos_guard_qmark_sys_probe.md). A1 p26 served -> B p27 ON ->
# A2 p26 restored. Always ends with p26 serving.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
O=$H/TensorFold-dsv41-zig
W=joseyarashio@10.100.184.1
SSH="ssh -o BatchMode=yes"
PY=$H/spark-fastfail-proxy/.venv/bin/python
R0=$H/.cache/dsv41-1214-logs/rank0.sh
R1=$H/.cache/dsv41-1214-logs/rank1.sh
SCR=$H/.cache/dsv41-imprint-scratch-nonbos
E0=b375a3d6; E1=f386f55d
TOP=$B/results/nonbos_qmark_$(date +%Y%m%d_%H%M)
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
cp -p "$R0" "$TOP/rank0.sh.served"; $SSH $W "cat $R1" < /dev/null > "$TOP/rank1.sh.served"
grep -q out.p26 "$TOP/rank0.sh.served" && grep -q out.p26 "$TOP/rank1.sh.served" || { echo "ABORT: served scripts are not p26" >> "$TOP/runner.log"; exit 1; }
sed "s#out.p26#out.p27#; s#--learn-dir [^ ]*#--learn-dir $SCR/on#; s#^exec #export TF_DS_NON_BOS_GUARD=1\nexec #" "$TOP/rank0.sh.served" > "$TOP/rank0.sh.on"
sed "s#out.p26#out.p27#; s#^exec #export TF_DS_NON_BOS_GUARD=1\nexec #" "$TOP/rank1.sh.served" > "$TOP/rank1.sh.on"
bash -n "$TOP/rank0.sh.on" && bash -n "$TOP/rank1.sh.on" || { echo "ABORT: bad script" >> "$TOP/runner.log"; exit 1; }
put() { cp "$TOP/rank0.sh.$1" "$R0"; cat "$TOP/rank1.sh.$1" | $SSH $W "cat > $R1"; cp "$TOP/rank1.sh.$1" "$R1"; bash -n "$R0" && $SSH $W "bash -n $R1" < /dev/null; }
restart() {
  $H/start-dsv41.sh > "$1" 2>&1 < /dev/null; local rc=$?
  systemctl --user restart spark-fastfail-proxy
  $SSH $W "docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null < /dev/null
  sleep 8; return $rc
}
wipe() { sudo -n rm -rf "$SCR"; $SSH $W "sudo -n rm -rf $SCR" < /dev/null; }
SWAPPED=0
finish() {
  if [ $SWAPPED = 1 ]; then
    log "restore p26"; put served; restart "$TOP/final_start.log"
    bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
    "$PY" run_nonbos_qmark_probe.py "$TOP/a2_p26.json" 8 > "$TOP/a2_p26.log" 2>&1; log "A2 p26 rc=$? $(grep SUMMARY $TOP/a2_p26.log | cut -c1-600)"
  fi
  log "final live $(live_md5)/$(live_md5_1) (expect 2534a882/79a3e243)"
  cmp -s "$R0" "$TOP/rank0.sh.served" && log "rank0.sh restored (cmp ok)" || log "WARN rank0.sh differs from served copy"
  wipe; systemctl --user start spark-dsv41-cluster.timer
  log "=== runner exit ==="; touch "$TOP/DONE"
  [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1; }
trap finish EXIT
systemctl --user stop spark-dsv41-cluster.timer
log "=== q_mark probe start; gates $(git -C $H/dgx-spark-tp2-recipes log -1 --format='%h' -- benchmarks/gates/nonbos_guard_qmark_sys_probe.md) ==="
bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
"$PY" run_nonbos_qmark_probe.py "$TOP/a1_p26.json" 8 > "$TOP/a1_p26.log" 2>&1; log "A1 p26 rc=$? $(grep SUMMARY $TOP/a1_p26.log | cut -c1-600)"
bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
wipe; mkdir -p $SCR/on; $SSH $W "mkdir -p $SCR/on" < /dev/null
SWAPPED=1; put on || exit 1
restart "$TOP/on_start.log" || { log "start failed"; echo "FAIL start" >> "$TOP/gates.txt"; exit 1; }
log "[on] live $(live_md5)/$(live_md5_1) (expect $E0/$E1)"
[ "$(live_md5)/$(live_md5_1)" = "$E0/$E1" ] || { echo "FAIL md5" >> "$TOP/gates.txt"; exit 1; }
g0=$(docker logs dsv41-rank0 2>&1 | grep -c 'non-bos guard: on'); g1=$($SSH $W "docker logs dsv41-rank1 2>&1 | grep -c 'non-bos guard: on'" < /dev/null)
log "[on] guard lines rank0=$g0 rank1=$g1"; [ "$g0" -ge 1 ] && [ "$g1" -ge 1 ] || { echo "FAIL guard not on" >> "$TOP/gates.txt"; exit 1; }
sleep 30; bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
"$PY" run_nonbos_qmark_probe.py "$TOP/b_on.json" 8 > "$TOP/b_on.log" 2>&1; log "B on rc=$? $(grep SUMMARY $TOP/b_on.log | cut -c1-600)"
