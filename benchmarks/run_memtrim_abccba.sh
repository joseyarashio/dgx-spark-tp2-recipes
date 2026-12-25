#!/bin/bash
# Memory trim stage 1 ABCCBA (gates: gates/memtrim_stage1_predeclared_gates.md, committed before this run).
# Env only on the served p26 binaries: base (served) / nccl (NCCL_MAX_NCHANNELS=4, BUFFSIZE 2 MiB, PROTO Simple) /
# nccl+malloc (+ MALLOC_ARENA_MAX=2, MMAP/TRIM threshold 128 KiB), both ranks. Order r1 base -> r2 nccl -> r3 nm ->
# r4 nm -> r5 nccl -> r6 base. Every arm restarted with its own EMPTY scratch learn dir.
# Always ends with the served scripts restored and serving.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1
SSH="ssh -o BatchMode=yes"
PY=$H/spark-fastfail-proxy/.venv/bin/python
R0=$H/.cache/dsv41-1214-logs/rank0.sh
R1=$H/.cache/dsv41-1214-logs/rank1.sh
SCR=$H/.cache/dsv41-imprint-scratch-memtrim
E0=2534a882; E1=79a3e243
TOP=$B/results/memtrim_abccba_$(date +%Y%m%d_%H%M)
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB, n2 $($SSH $W "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo" < /dev/null) GiB"; }
snap() {  # $1 = out file: one JSON object {n1:{...}, n2:{...}}
  local a b; a=$(sudo -n python3 $B/memtrim_snapshot.py '[t]ensorfold-native serve'); b=$($SSH $W "sudo -n python3 /home/joseyarashio/memtrim_snapshot.py '[t]f-dsv41-lanes'" < /dev/null)
  echo "{\"n1\": $a, \"n2\": $b}" > "$1"; }
cp -p "$R0" "$TOP/rank0.sh.served"; $SSH $W "cat $R1" < /dev/null > "$TOP/rank1.sh.served"
grep -q out.p26 "$TOP/rank0.sh.served" && grep -q out.p26 "$TOP/rank1.sh.served" || { echo "ABORT: served scripts are not p26" >> "$TOP/runner.log"; exit 1; }
scp -q $B/memtrim_snapshot.py $W:/home/joseyarashio/memtrim_snapshot.py || exit 1
NC='export NCCL_MAX_NCHANNELS=4\nexport NCCL_BUFFSIZE=2097152\nexport NCCL_PROTO=Simple\n'
ML='export MALLOC_ARENA_MAX=2\nexport MALLOC_MMAP_THRESHOLD_=131072\nexport MALLOC_TRIM_THRESHOLD_=131072\n'
for a in base nccl nm; do
  e=""; [ $a = nccl ] && e="$NC"; [ $a = nm ] && e="$NC$ML"
  sed "s#--learn-dir [^ ]*#--learn-dir $SCR/$a#; s#^exec #${e}exec #" "$TOP/rank0.sh.served" > "$TOP/rank0.sh.$a"
  sed "s#^exec #${e}exec #" "$TOP/rank1.sh.served" > "$TOP/rank1.sh.$a"
  bash -n "$TOP/rank0.sh.$a" && bash -n "$TOP/rank1.sh.$a" || { echo "ABORT: bad script $a" >> "$TOP/runner.log"; exit 1; }
done
put() { cp "$TOP/rank0.sh.$1" "$R0"; cat "$TOP/rank1.sh.$1" | $SSH $W "cat > $R1"; cp "$TOP/rank1.sh.$1" "$R1"; bash -n "$R0" && $SSH $W "bash -n $R1" < /dev/null; }
put_served() { cp -p "$TOP/rank0.sh.served" "$R0"; cat "$TOP/rank1.sh.served" | $SSH $W "cat > $R1"; cp "$TOP/rank1.sh.served" "$R1"; }
restart() {
  $H/start-dsv41.sh > "$1" 2>&1 < /dev/null; local rc=$?
  systemctl --user restart spark-fastfail-proxy
  $SSH $W "docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null < /dev/null
  sleep 8; return $rc
}
wipe() { sudo -n rm -rf "$SCR"; $SSH $W "sudo -n rm -rf $SCR" < /dev/null; }
finish() {
  log "restore served scripts"; put_served; restart "$TOP/final_start.log"
  log "final live $(live_md5)/$(live_md5_1) (expect $E0/$E1); r0 sha $(md5sum < $R0 | cut -c1-8) served $(md5sum < $TOP/rank0.sh.served | cut -c1-8); $(memline)"
  sleep 60; snap "$TOP/final_snapshot.json"; log "final snapshot $(cat $TOP/final_snapshot.json | cut -c1-400)"
  wipe; log "scratch dirs removed"
  systemctl --user start spark-dsv41-cluster.timer
  "$PY" "$B/memtrim_verdict.py" "$TOP" > "$TOP/verdict.json" 2> "$TOP/verdict.err"; log "verdict rc=$? $(python3 -c "import json;d=json.load(open('$TOP/verdict.json'));print({k:(v['verdict'],v['fails']) for k,v in d['items'].items()})" 2>&1)"
  log "=== runner exit ==="; touch "$TOP/DONE"
  [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1; }
trap finish EXIT
systemctl --user stop spark-dsv41-cluster.timer
log "=== memtrim ABCCBA start; gates $(git -C $H/dgx-spark-tp2-recipes log -1 --format='%h %ci' -- benchmarks/gates/memtrim_stage1_predeclared_gates.md); $(memline) ==="
snap "$TOP/a0_snapshot.json"; log "A0 snapshot (served, up since last start) $(cut -c1-400 $TOP/a0_snapshot.json)"
bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
"$PY" run_cutin_resume_probe.py exact "$TOP/a0_exact.json" > "$TOP/a0_exact.log" 2>&1; log "A0 exact rc=$? $(tr '\n' ' ' < $TOP/a0_exact.log | cut -c1-300)"
n=0
for a in base nccl nm nm nccl base; do
  n=$((n+1)); tag=r${n}_$a; D="$TOP/$tag"; mkdir -p "$D"; T0=$(date +%Y-%m-%dT%H:%M:%S)
  bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
  wipe; mkdir -p $SCR/$a; $SSH $W "mkdir -p $SCR/$a" < /dev/null
  put $a || exit 1
  restart "$D/start.log" || { log "[$tag] start failed"; echo "FAIL start $tag" >> "$TOP/gates.txt"; exit 1; }
  log "[$tag] live $(live_md5)/$(live_md5_1) (expect $E0/$E1); $(memline)"
  [ "$(live_md5)/$(live_md5_1)" = "$E0/$E1" ] || { echo "FAIL md5 $tag" >> "$TOP/gates.txt"; exit 1; }
  sleep 60; snap "$D/idle_snapshot.json"; log "[$tag] idle snapshot $(cut -c1-500 $D/idle_snapshot.json)"
  bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
  "$PY" run_cutin_resume_probe.py exact "$D/exact.json" > "$D/exact.log" 2>&1
  same=$(python3 -c "import json;a={x['name']:x.get('token_sha') for x in json.load(open('$TOP/a0_exact.json'))};b={x['name']:x.get('token_sha') for x in json.load(open('$D/exact.json'))};print(sum(a[k]==b.get(k) for k in a))" 2>/dev/null)
  if [ "$same" != 5 ]; then
    "$PY" run_cutin_resume_probe.py exact "$D/exact_rerun.json" > "$D/exact_rerun.log" 2>&1
    same=$(python3 -c "import json;a={x['name']:x.get('token_sha') for x in json.load(open('$TOP/a0_exact.json'))};b={x['name']:x.get('token_sha') for x in json.load(open('$D/exact_rerun.json'))};print(sum(a[k]==b.get(k) for k in a))" 2>/dev/null)
  fi
  log "[$tag] exactness vs A0: $same/5"; [ "$same" = 5 ] || { echo "FAIL exactness $tag $same/5" >> "$TOP/gates.txt"; exit 1; }
  "$PY" $H/dgx-spark-tp2-recipes/scripts/vision_probe.py > "$D/vision.log" 2>&1; log "[$tag] vision rc=$? $(tr '\n' ' ' < $D/vision.log | cut -c1-200)"
  "$PY" run_cold_prefill_reps.py "$D/cold.json" 5 3 > "$D/cold.log" 2>&1; log "[$tag] cold rc=$? $(grep SUMMARY $D/cold.log)"
  sleep 180; log "[$tag] idle 3 min done; $(memline)"
  "$PY" mem_sampler.py "$D/mem" 3000 1 > "$D/mem_sampler.log" 2>&1 & MS=$!
  SCN_FP=1 SCN_MAIN_ONLY=1 SCN_ML_MIN=20 SCN_SEED=20261226 SCN_MODEL=current IMPRINT_DIR=$SCR/$a NEEDLE_WAIT=240 \
    "$PY" run_omni_scenario_1h.py "$D/scenario" > "$D/scenario.log" 2>&1
  log "[$tag] scenario rc=$? ($(tail -n 1 $D/scenario.log | cut -c1-160)); $(memline)"
  sleep 60; touch "$D/mem/STOP"; wait $MS
  "$PY" summarize_omni_scenario.py "$D/scenario" > "$D/scenario_summary.log" 2>&1; log "[$tag] summary rc=$?"
  "$PY" run_decode_gate.py --reps 3 --label memtrim_$tag > "$D/decode_gate.log" 2>&1; log "[$tag] decode gate rc=$? ($(tail -n 1 $D/decode_gate.log | cut -c1-260))"
  cp "$B/results/decode_gate_memtrim_$tag.json" "$D/decode_gate.json" 2>/dev/null
  docker logs --since "$T0" dsv41-rank0 > "$D/rank0.log" 2>&1; $SSH $W "docker logs --since $T0 dsv41-rank1" > "$D/rank1.log" 2>&1 < /dev/null
  c0=$(grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused|NCCL (WARN|error)' $D/rank0.log); c1=$(grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused|NCCL (WARN|error)' $D/rank1.log)
  log "[$tag] crash lines rank0 $c0 rank1 $c1; restarts rank0 $(docker inspect dsv41-rank0 --format '{{.RestartCount}}') rank1 $($SSH $W "docker inspect dsv41-rank1 --format '{{.RestartCount}}'" < /dev/null)"
  [ "$c0" = 0 ] && [ "$c1" = 0 ] || echo "FAIL crash lines $tag $c0/$c1" >> "$TOP/gates.txt"
done
log "=== all arms done ==="
