#!/bin/bash
# TF_DS_NON_BOS_GUARD targeted runaway replay (gates: gates/nonbos_guard_runaway_replay_gates.md, committed before
# this run). p27 binaries b375a3d6 / f386f55d (no rebuild). r1 OFF -> r2 ON -> r3 ON -> r4 OFF, each restarted with an
# empty scratch learn dir. Per arm: hard gates, OFF exactness vs A0, then run_nonbos_runaway_replay.py (4 prefixes x
# 16 seeds). Always ends with p26 restored and serving.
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
TOP=$B/results/nonbos_runaway_$(date +%Y%m%d_%H%M)
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB, n2 $($SSH $W "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo" < /dev/null) GiB"; }
cp -p "$R0" "$TOP/rank0.sh.served"; $SSH $W "cat $R1" < /dev/null > "$TOP/rank1.sh.served"
grep -q out.p26 "$TOP/rank0.sh.served" && grep -q out.p26 "$TOP/rank1.sh.served" || { echo "ABORT: served scripts are not p26" >> "$TOP/runner.log"; exit 1; }
[ "$(md5sum $O/out.p27/native/bin/tensorfold-native | cut -c1-8)" = $E0 ] && [ "$(md5sum $O/out.p27/bin/tf-dsv41-lanes | cut -c1-8)" = $E1 ] \
  && [ "$($SSH $W "md5sum $O/out.p27/bin/tf-dsv41-lanes" < /dev/null | cut -c1-8)" = $E1 ] || { echo "ABORT: p27 binaries changed" >> "$TOP/runner.log"; exit 1; }
for a in off on; do
  env0=""; [ $a = on ] && env0='export TF_DS_NON_BOS_GUARD=1\n'
  sed "s#out.p26#out.p27#; s#--learn-dir [^ ]*#--learn-dir $SCR/$a#; s#^exec #${env0}exec #" "$TOP/rank0.sh.served" > "$TOP/rank0.sh.$a"
  sed "s#out.p26#out.p27#; s#^exec #${env0}exec #" "$TOP/rank1.sh.served" > "$TOP/rank1.sh.$a"
  bash -n "$TOP/rank0.sh.$a" && bash -n "$TOP/rank1.sh.$a" || { echo "ABORT: bad script $a" >> "$TOP/runner.log"; exit 1; }
done
put() { cp "$TOP/rank0.sh.$1" "$R0"; cat "$TOP/rank1.sh.$1" | $SSH $W "cat > $R1"; cp "$TOP/rank1.sh.$1" "$R1"; bash -n "$R0" && $SSH $W "bash -n $R1" < /dev/null; }
restart() {
  $H/start-dsv41.sh > "$1" 2>&1 < /dev/null; local rc=$?
  systemctl --user restart spark-fastfail-proxy
  $SSH $W "docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null < /dev/null
  sleep 8; return $rc
}
wipe() { sudo -n rm -rf "$SCR"; $SSH $W "sudo -n rm -rf $SCR" < /dev/null; }
finish() {
  log "restore p26"; put served; restart "$TOP/final_start.log"; log "final live $(live_md5)/$(live_md5_1) (expect 2534a882/79a3e243); $(memline)"
  cmp -s "$R0" "$TOP/rank0.sh.served" && log "rank0.sh restored (cmp ok)" || log "WARN rank0.sh differs from served copy"
  wipe; log "scratch dirs removed"
  systemctl --user start spark-dsv41-cluster.timer
  python3 "$B/nonbos_runaway_verdict.py" "$TOP" > "$TOP/verdict.json" 2> "$TOP/verdict.err"; log "verdict rc=$? $(python3 -c "import json;d=json.load(open('$TOP/verdict.json'));print(d['verdict'])" 2>&1)"
  log "=== runner exit ==="; touch "$TOP/DONE"
  [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1; }
trap finish EXIT
systemctl --user stop spark-dsv41-cluster.timer
log "=== nonbos runaway replay start; gates $(git -C $H/dgx-spark-tp2-recipes log -1 --format='%h %ci' -- benchmarks/gates/nonbos_guard_runaway_replay_gates.md); $(memline) ==="
bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
"$PY" run_cutin_resume_probe.py exact "$TOP/a0_exact.json" > "$TOP/a0_exact.log" 2>&1; log "A0 exact rc=$? $(tr '\n' ' ' < $TOP/a0_exact.log | cut -c1-300)"
n=0
for spec in off:1 on:1 on:17 off:17; do
  a=${spec%%:*}; s0=${spec##*:}
  n=$((n+1)); tag=r${n}_$a; D="$TOP/$tag"; mkdir -p "$D"; T0=$(date +%Y-%m-%dT%H:%M:%S)
  bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
  wipe; mkdir -p $SCR/$a; $SSH $W "mkdir -p $SCR/$a" < /dev/null
  put $a || exit 1
  restart "$D/start.log" || { log "[$tag] start failed"; echo "FAIL start $tag" >> "$TOP/gates.txt"; exit 1; }
  log "[$tag] live $(live_md5)/$(live_md5_1) (expect $E0/$E1); $(memline)"
  [ "$(live_md5)/$(live_md5_1)" = "$E0/$E1" ] || { echo "FAIL md5 $tag" >> "$TOP/gates.txt"; exit 1; }
  g0=$(docker logs dsv41-rank0 2>&1 | grep -c 'non-bos guard: on'); g1=$($SSH $W "docker logs dsv41-rank1 2>&1 | grep -c 'non-bos guard: on'" < /dev/null)
  log "[$tag] guard lines rank0=$g0 rank1=$g1"
  if [ $a = on ]; then [ "$g0" -ge 1 ] && [ "$g1" -ge 1 ] || { echo "FAIL guard not on $tag" >> "$TOP/gates.txt"; exit 1; }
  else [ "$g0" = 0 ] && [ "$g1" = 0 ] || { echo "FAIL guard on in off arm $tag" >> "$TOP/gates.txt"; exit 1; }; fi
  sleep 60; bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
  if [ $a = off ]; then
    "$PY" run_cutin_resume_probe.py exact "$D/exact.json" > "$D/exact.log" 2>&1
    same=$(python3 -c "import json;a={x['name']:x.get('token_sha') for x in json.load(open('$TOP/a0_exact.json'))};b={x['name']:x.get('token_sha') for x in json.load(open('$D/exact.json'))};print(sum(a[k]==b.get(k) for k in a))")
    if [ "$same" != 5 ]; then
      "$PY" run_cutin_resume_probe.py exact "$D/exact_rerun.json" > "$D/exact_rerun.log" 2>&1
      same=$(python3 -c "import json;a={x['name']:x.get('token_sha') for x in json.load(open('$TOP/a0_exact.json'))};b={x['name']:x.get('token_sha') for x in json.load(open('$D/exact_rerun.json'))};print(sum(a[k]==b.get(k) for k in a))")
    fi
    log "[$tag] exactness vs p26: $same/5"; [ "$same" = 5 ] || { echo "FAIL off-path identity $tag $same/5" >> "$TOP/gates.txt"; exit 1; }
  fi
  "$PY" run_nonbos_runaway_replay.py run "$TOP" "$tag" "$s0" 16 > "$D/replay.log" 2>&1; rc=$?
  log "[$tag] replay rc=$rc rows=$(grep -c '"arm": "'$tag'"' $D/rows.jsonl 2>/dev/null) length=$(grep -c 'finish=length' $D/replay.log) dsml=$(grep -c 'dsml=True' $D/replay.log); $(memline)"
  docker logs --since "$T0" dsv41-rank0 > "$D/rank0.log" 2>&1; $SSH $W "docker logs --since $T0 dsv41-rank1" > "$D/rank1.log" 2>&1 < /dev/null
  log "[$tag] crash lines rank0 $(grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused' $D/rank0.log) rank1 $(grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused' $D/rank1.log); parse warnings $(grep -c '0 parsed' $D/rank0.log)"
  [ $rc = 0 ] || { echo "FAIL replay rc=$rc $tag" >> "$TOP/gates.txt"; exit 1; }
done
log "=== all arms done ==="
