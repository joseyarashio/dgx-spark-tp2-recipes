#!/bin/bash
# TF_DS_NON_BOS_GUARD ABBA (gates: gates/nonbos_guard_predeclared_gates.md + gates/nonbos_guard_amendment1_abba.md,
# both committed before this run). Same p27 binaries as nonbos_ab_20261223_1933 (b375a3d6 / f386f55d, already on both
# nodes; no rebuild). Order r1 OFF -> r2 ON -> r3 ON -> r4 OFF; every arm restarted with its own EMPTY scratch learn dir.
# Per arm: exactness, short-prompt probe, vision probe, cold prefill reps (8K x5, 32K x3), 3 min idle, mem_sampler 1 s
# both nodes + OmniScenario main load only (20 min, seed 20261225, S8 on), decode gate x3, rank logs.
# Always ends with p26 restored and serving (isolated test; adoption is the owner's decision).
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
TOP=$B/results/nonbos_abba_$(date +%Y%m%d_%H%M)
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
  wipe; log "scratch dirs removed"
  systemctl --user start spark-dsv41-cluster.timer
  "$PY" "$B/nonbos_abba_verdict.py" "$TOP" > "$TOP/verdict.json" 2> "$TOP/verdict.err"; log "verdict rc=$? $(python3 -c "import json;d=json.load(open('$TOP/verdict.json'));print(d['verdict'], d['fails'])" 2>&1)"
  log "=== runner exit ==="; touch "$TOP/DONE"
  [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1; }
trap finish EXIT
systemctl --user stop spark-dsv41-cluster.timer
log "=== nonbos ABBA start; gates $(git -C $H/dgx-spark-tp2-recipes log -1 --format='%h %ci' -- benchmarks/gates/nonbos_guard_amendment1_abba.md); $(memline) ==="
bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
"$PY" run_cutin_resume_probe.py exact "$TOP/a0_exact.json" > "$TOP/a0_exact.log" 2>&1; log "A0 exact rc=$? $(tr '\n' ' ' < $TOP/a0_exact.log | cut -c1-300)"
n=0
for a in off on on off; do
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
  "$PY" run_cutin_resume_probe.py exact "$D/exact.json" > "$D/exact.log" 2>&1; log "[$tag] exact rc=$? $(tr '\n' ' ' < $D/exact.log | cut -c1-300)"
  if [ $a = off ]; then
    same=$(python3 -c "import json;a={x['name']:x.get('token_sha') for x in json.load(open('$TOP/a0_exact.json'))};b={x['name']:x.get('token_sha') for x in json.load(open('$D/exact.json'))};print(sum(a[k]==b.get(k) for k in a))")
    if [ "$same" != 5 ]; then
      "$PY" run_cutin_resume_probe.py exact "$D/exact_rerun.json" > "$D/exact_rerun.log" 2>&1
      same=$(python3 -c "import json;a={x['name']:x.get('token_sha') for x in json.load(open('$TOP/a0_exact.json'))};b={x['name']:x.get('token_sha') for x in json.load(open('$D/exact_rerun.json'))};print(sum(a[k]==b.get(k) for k in a))")
    fi
    log "[$tag] exactness vs p26: $same/5"; [ "$same" = 5 ] || { echo "FAIL off-path identity $tag $same/5" >> "$TOP/gates.txt"; exit 1; }
  fi
  "$PY" run_nonbos_probe.py "$D/probe.json" 8 > "$D/probe.log" 2>&1; log "[$tag] probe rc=$? $(grep SUMMARY $D/probe.log)"
  "$PY" $H/dgx-spark-tp2-recipes/scripts/vision_probe.py > "$D/vision.log" 2>&1; log "[$tag] vision rc=$? $(tr '\n' ' ' < $D/vision.log | cut -c1-260)"
  "$PY" run_cold_prefill_reps.py "$D/cold.json" 5 3 > "$D/cold.log" 2>&1; log "[$tag] cold rc=$? $(grep SUMMARY $D/cold.log)"
  sleep 180; log "[$tag] idle 3 min done; $(memline)"
  "$PY" mem_sampler.py "$D/mem" 3000 1 > "$D/mem_sampler.log" 2>&1 & MS=$!
  SCN_FP=1 SCN_MAIN_ONLY=1 SCN_ML_MIN=20 SCN_SEED=20261225 SCN_MODEL=current IMPRINT_DIR=$SCR/$a NEEDLE_WAIT=240 \
    "$PY" run_omni_scenario_1h.py "$D/scenario" > "$D/scenario.log" 2>&1
  log "[$tag] scenario rc=$? ($(tail -n 1 $D/scenario.log | cut -c1-160)); $(memline)"
  sleep 60; touch "$D/mem/STOP"; wait $MS
  "$PY" summarize_omni_scenario.py "$D/scenario" > "$D/scenario_summary.log" 2>&1; log "[$tag] summary rc=$?"
  "$PY" run_decode_gate.py --reps 3 --label nonbos_abba_$tag > "$D/decode_gate.log" 2>&1; log "[$tag] decode gate rc=$? ($(tail -n 1 $D/decode_gate.log | cut -c1-260))"
  cp "$B/results/decode_gate_nonbos_abba_$tag.json" "$D/decode_gate.json" 2>/dev/null
  docker logs --since "$T0" dsv41-rank0 > "$D/rank0.log" 2>&1; $SSH $W "docker logs --since $T0 dsv41-rank1" > "$D/rank1.log" 2>&1 < /dev/null
  log "[$tag] crash lines rank0 $(grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused' $D/rank0.log) rank1 $(grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused' $D/rank1.log)"
done
log "=== all arms done ==="
