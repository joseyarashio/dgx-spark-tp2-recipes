#!/bin/bash
# TF_DS_NON_BOS_GUARD isolated A/B (gates: gates/nonbos_guard_predeclared_gates.md, committed before this run).
# A0 exactness on served p26 (no restart) -> stop pair, build p27 native (one downtime) -> arm OFF (p27, guard unset)
# -> arm ON (p27, TF_DS_NON_BOS_GUARD=1 both ranks). Each arm: empty scratch learn dir, exactness, short-prompt probe,
# vision probe, tool-eval-bench Hard Mode, OmniScenario-1h (front + bank + thinking matrix + main load), decode gate x3.
# Always ends with p26 restored and serving (isolated test; adoption is the owner's decision).
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
TF=$H/TensorFold-p27
O=$H/TensorFold-dsv41-zig
W=joseyarashio@10.100.184.1
SSH="ssh -o BatchMode=yes"
PY=$H/spark-fastfail-proxy/.venv/bin/python
R0=$H/.cache/dsv41-1214-logs/rank0.sh
R1=$H/.cache/dsv41-1214-logs/rank1.sh
SCR=$H/.cache/dsv41-imprint-scratch-nonbos
TOP=$B/results/nonbos_ab_$(date +%Y%m%d_%H%M)
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB, n2 $($SSH $W "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo" < /dev/null) GiB"; }
cp -p "$R0" "$TOP/rank0.sh.served"; $SSH $W "cat $R1" < /dev/null > "$TOP/rank1.sh.served"
grep -q out.p26 "$TOP/rank0.sh.served" && grep -q out.p26 "$TOP/rank1.sh.served" || { log "ABORT: served scripts are not p26"; exit 1; }
for a in off on; do
  env0=""; [ $a = on ] && env0='export TF_DS_NON_BOS_GUARD=1\n'
  sed "s#out.p26#out.p27#; s#--learn-dir [^ ]*#--learn-dir $SCR/$a#; s#^exec #${env0}exec #" "$TOP/rank0.sh.served" > "$TOP/rank0.sh.$a"
  sed "s#out.p26#out.p27#; s#^exec #${env0}exec #" "$TOP/rank1.sh.served" > "$TOP/rank1.sh.$a"
  bash -n "$TOP/rank0.sh.$a" && bash -n "$TOP/rank1.sh.$a" || { log "ABORT: bad script $a"; exit 1; }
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
  "$PY" "$B/nonbos_verdict.py" "$TOP" > "$TOP/verdict.json" 2> "$TOP/verdict.err"; log "verdict rc=$? $(python3 -c "import json;d=json.load(open('$TOP/verdict.json'));print(d['verdict'], d['fails'])" 2>&1)"
  log "=== runner exit ==="; touch "$TOP/DONE"
  [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1; }
trap finish EXIT
systemctl --user stop spark-dsv41-cluster.timer
log "=== nonbos A/B start; tf $(git -C $TF rev-parse --short HEAD); gates $(git -C $H/dgx-spark-tp2-recipes log -1 --format='%h %ci' -- benchmarks/gates/nonbos_guard_predeclared_gates.md); $(memline) ==="
# A0: served p26, no restart
bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
"$PY" run_cutin_resume_probe.py exact "$TOP/a0_exact.json" > "$TOP/a0_exact.log" 2>&1; log "A0 exact rc=$? $(tr '\n' ' ' < $TOP/a0_exact.log | cut -c1-300)"
# build (one downtime: rank0 native needs ~3.2 GiB)
bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
docker stop dsv41-rank0 >/dev/null; $SSH $W "docker stop dsv41-rank1 >/dev/null" < /dev/null; sleep 5; log "serving stopped for build; $(memline)"
(cd "$TF" && systemd-run --user --scope -q -p MemoryMax=3G -p MemorySwapMax=1G nice -n 19 zig build tf-dsv41-lanes -j1 -Doptimize=fast -Dfatbins=$O/fatbins.x3gm -p $O/out.p27) > "$TOP/build_lanes.log" 2>&1 || exit 1
(cd "$TF" && /usr/bin/time -f "%e s %M KB" systemd-run --user --scope -q -p MemoryMax=8G nice -n 10 zig build native -j1 -Doptimize=fast -Dfatbins=$O/fatbins.x3gm -p $O/out.p27) > "$TOP/build_native.log" 2>&1
log "build rc=$? ($(tail -1 $TOP/build_native.log))"
[ -x $O/out.p27/native/bin/tensorfold-native ] || exit 1
s0=$(strings $O/out.p27/native/bin/tensorfold-native | grep -c TF_DS_NON_BOS_GUARD); s1=$(strings $O/out.p27/bin/tf-dsv41-lanes | grep -c TF_DS_NON_BOS_GUARD)
log "H1 strings native=$s0 lanes=$s1"; [ "$s0" -ge 1 ] && [ "$s1" -ge 1 ] || { echo "FAIL H1 strings" >> "$TOP/gates.txt"; exit 1; }
$SSH $W "mkdir -p $O/out.p27/bin" < /dev/null; scp -q $O/out.p27/bin/tf-dsv41-lanes $W:$O/out.p27/bin/ || exit 1
E0=$(md5sum $O/out.p27/native/bin/tensorfold-native | cut -c1-8); E1=$(md5sum $O/out.p27/bin/tf-dsv41-lanes | cut -c1-8)
log "p27 md5 $E0/$E1"
for a in off on; do
  T0=$(date +%Y-%m-%dT%H:%M:%S); D="$TOP/$a"; mkdir -p "$D"
  wipe; mkdir -p $SCR/$a; $SSH $W "mkdir -p $SCR/$a" < /dev/null
  put $a || exit 1
  restart "$D/start.log" || { log "[$a] start failed"; echo "FAIL start $a" >> "$TOP/gates.txt"; exit 1; }
  log "[$a] live $(live_md5)/$(live_md5_1) (expect $E0/$E1); $(memline)"
  [ "$(live_md5)/$(live_md5_1)" = "$E0/$E1" ] || { echo "FAIL H1 md5 $a" >> "$TOP/gates.txt"; exit 1; }
  g0=$(docker logs dsv41-rank0 2>&1 | grep -c 'non-bos guard: on'); g1=$($SSH $W "docker logs dsv41-rank1 2>&1 | grep -c 'non-bos guard: on'" < /dev/null)
  log "[$a] guard lines rank0=$g0 rank1=$g1"
  if [ $a = on ]; then [ "$g0" -ge 1 ] && [ "$g1" -ge 1 ] || { echo "FAIL H3 guard not on" >> "$TOP/gates.txt"; exit 1; }
  else [ "$g0" = 0 ] && [ "$g1" = 0 ] || { echo "FAIL guard on in off arm" >> "$TOP/gates.txt"; exit 1; }; fi
  sleep 60; bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
  "$PY" run_cutin_resume_probe.py exact "$D/exact.json" > "$D/exact.log" 2>&1; log "[$a] exact rc=$? $(tr '\n' ' ' < $D/exact.log | cut -c1-300)"
  if [ $a = off ]; then
    same=$(python3 -c "import json;a={x['name']:x.get('token_sha') for x in json.load(open('$TOP/a0_exact.json'))};b={x['name']:x.get('token_sha') for x in json.load(open('$D/exact.json'))};print(sum(a[k]==b.get(k) for k in a))")
    if [ "$same" != 5 ]; then
      "$PY" run_cutin_resume_probe.py exact "$D/exact_rerun.json" > "$D/exact_rerun.log" 2>&1
      same=$(python3 -c "import json;a={x['name']:x.get('token_sha') for x in json.load(open('$TOP/a0_exact.json'))};b={x['name']:x.get('token_sha') for x in json.load(open('$D/exact_rerun.json'))};print(sum(a[k]==b.get(k) for k in a))")
    fi
    log "[off] H2 exactness vs p26: $same/5"; [ "$same" = 5 ] || { echo "FAIL H2 off-path identity $same/5" >> "$TOP/gates.txt"; exit 1; }
  fi
  "$PY" run_nonbos_probe.py "$D/probe.json" 8 > "$D/probe.log" 2>&1; log "[$a] probe rc=$? $(grep SUMMARY $D/probe.log)"
  "$PY" $H/dgx-spark-tp2-recipes/scripts/vision_probe.py > "$D/vision.log" 2>&1; log "[$a] vision rc=$? $(tr '\n' ' ' < $D/vision.log | cut -c1-260)"
  mkdir -p "$D/tooleval"
  timeout 5400 $H/.local/bin/tool-eval-bench --base-url http://127.0.0.1:8889 --model current --hardmode --seed 42 \
    --temperature 0.3 --top-p 0.95 --top-k 20 --header X-Priority=2 --timeout 600 --no-live --trials 1 --weight-by-difficulty \
    --label nonbos_$a --output-dir "$D/tooleval" --json-file "$D/tooleval/result.json" > "$D/tooleval.log" 2>&1
  log "[$a] tool-eval rc=$? $(python3 -c "import json;d=json.load(open('$D/tooleval/result.json'));print({k:d.get(k) for k in ('final_score','weighted_score','rating')})" 2>&1 | tail -1)"
  SCN_FP=1 SCN_SEED=20261223 SCN_MODEL=current IMPRINT_DIR=$SCR/$a "$PY" run_omni_scenario_1h.py "$D/scenario" > "$D/scenario.log" 2>&1
  log "[$a] scenario rc=$? ($(tail -n 1 $D/scenario.log | cut -c1-160)); $(memline)"
  grep -m1 ABORT "$D/scenario/events.jsonl" | cut -c1-200 | sed 's/^/scenario ABORT: /' | tee -a "$TOP/runner.log"
  ls -t "$B"/results/full_eval_omniscenario_*.json | head -1 > "$D/full_eval_path.txt"
  "$PY" summarize_omni_scenario.py "$D/scenario" > "$D/scenario_summary.log" 2>&1; log "[$a] summary rc=$?"
  "$PY" run_decode_gate.py --reps 3 --label nonbos_$a > "$D/decode_gate.log" 2>&1; log "[$a] decode gate rc=$? ($(tail -n 1 $D/decode_gate.log | cut -c1-260))"
  cp "$B/results/decode_gate_nonbos_$a.json" "$D/decode_gate.json" 2>/dev/null
  docker logs --since "$T0" dsv41-rank0 > "$D/rank0.log" 2>&1; $SSH $W "docker logs --since $T0 dsv41-rank1" > "$D/rank1.log" 2>&1 < /dev/null
  log "[$a] crash lines rank0 $(grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused' $D/rank0.log) rank1 $(grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused' $D/rank1.log)"
done
log "=== both arms done ==="
