#!/bin/bash
# Round 1 (2026-12-18): p20 (control) vs p21pred (OpenAI `prediction` copy drafts, TensorFold-p20 ac874a7fc1).
# Same weights, same Imprint store, same proxy. Rank1 unchanged (no dsv41 family / wire change).
# Arm A p20 : restart -> quiet/cool -> prediction probe x3 -> npushkarev toolkit suite -> decode gate reps 3
# Arm B p21 : restart -> quiet/cool -> prediction probe x3 -> npushkarev toolkit suite -> OmniScenario-1h full
#             regression (front: OmniBench + full_eval 30q A-D, thinking matrix, main load) -> summary -> decode gate
#             reps 3 -> 10 min idle tail -> crash / restart / OOM counts.
# Hard stop: any arm start failure, wrong md5, or p21 exactness break -> restore p20 rank0.sh and restart.
# Ends with p21pred serving if its hard gates pass (keep/revert decided by the owner from the report).
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1
PY=$H/spark-fastfail-proxy/.venv/bin/python
SSH="ssh -o BatchMode=yes"
R=$H/.cache/dsv41-1214-logs/rank0.sh
P20=$H/TensorFold-dsv41-zig/out.p20/native/bin/tensorfold-native
P21=$H/TensorFold-dsv41-zig/out.p21pred/native/bin/tensorfold-native
TK=$H/benchmarks/npushkarev-baseline-20261218
COOL_C=${COOL_C:-50}
TOP=$B/results/round1_p21pred_$(date +%Y%m%d_%H%M)
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB, n2 $($SSH $W "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo") GiB, swap n1 $(awk '/SwapTotal/{t=$2}/SwapFree/{f=$2}END{printf "%.2f", (t-f)/1048576}' /proc/meminfo) GiB, swap n2 $($SSH $W "awk '/SwapTotal/{t=\$2}/SwapFree/{f=\$2}END{printf \"%.2f\", (t-f)/1048576}' /proc/meminfo") GiB"; }
rc_line() { echo "rank0 $(docker inspect dsv41-rank0 --format '{{.RestartCount}}') rank1 $($SSH $W "docker inspect dsv41-rank1 --format '{{.RestartCount}}'")"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
quiet() {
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
BK=$TOP/rank0.sh.p20
cp -p "$R" "$BK"; cp -p "$R" "$R.bak.before-round1"
grep -q "^exec $P20 " "$BK" || { log "ABORT: live rank0.sh is not p20"; exit 1; }
finish() { systemctl --user start spark-dsv41-cluster.timer; log "watchdog timer restarted; live md5 $(live_md5)"; log "=== runner exit ==="; touch "$TOP/DONE"; }
trap finish EXIT
restore_p20() {
  log "RESTORE p20: $1"
  cp -p "$BK" "$R"
  (setsid $H/start-dsv41.sh > "$TOP/restore_start.log" 2>&1 < /dev/null); log "restore start rc=$? live md5 $(live_md5)"
  systemctl --user restart spark-fastfail-proxy; sleep 5
  eval "$SSH $W docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null
  touch "$TOP/RESTORED"; exit 1
}
start_arm() {  # $1 tag  $2 binary  $3 expected md5
  local OUT=$TOP/$1; mkdir -p "$OUT"
  sed "s#^exec $P20 #exec $2 #" "$BK" > "$R"; diff "$BK" "$R" > "$OUT/rank0.diff"
  bash -n "$R" || restore_p20 "[$1] rank0.sh syntax"
  quiet
  log "[$1] restart; $(memline)"
  local t0=$(date +%s); (setsid $H/start-dsv41.sh > "$OUT/start.log" 2>&1 < /dev/null); local src=$?
  local m=$(live_md5)
  log "[$1] start rc=$src in $(( $(date +%s) - t0 ))s; live md5 $m; $(tail -1 "$OUT/start.log" | cut -c1-120)"
  [ $src = 0 ] && [ "$m" = "$3" ] || restore_p20 "[$1] start failed or md5 $m != $3"
  eval "$SSH $W docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null
  systemctl --user restart spark-fastfail-proxy; sleep 8
  log "[$1] ready; cool $(cool); $(memline); $(rc_line)"
}
probe_and_toolkit() {  # $1 tag
  local OUT=$TOP/$1
  "$PY" "$B/run_prediction_probe.py" "$1" "$OUT/pred_probe.json" 3 > "$OUT/pred_probe.log" 2>&1
  log "[$1] prediction probe rc=$? $(grep SUMMARY "$OUT/pred_probe.log" | cut -c1-300)"
  mkdir -p "$OUT/tk"; cp "$TK"/*.py "$OUT/tk/"
  ( cd "$OUT/tk"
    BENCH_LABEL=$1 BENCH_OUT_DIR=$PWD timeout 1800 python3 quality_gate_1214.py --label "$1" --out quality_gate.json > qg.log 2>&1
    BENCH_LABEL=$1 BENCH_OUT_DIR=$PWD timeout 3600 python3 perf_intel_bench.py > perf.log 2>&1
    timeout 1800 python3 bench_prefill_fp8_ab.py --label "$1" --salt "$(date +%s)" --out prefill_ab.json > prefill.log 2>&1
    timeout 1800 python3 stress_100k_needle.py http://127.0.0.1:8888 > stress100k.log 2>&1 )
  log "[$1] toolkit: $(grep -h 'Quality Gate' "$OUT/tk/qg.log" | head -1) | $(grep -h SUMMARY "$OUT/tk/perf.log" | cut -c1-80) | $(grep -h SUMMARY "$OUT/tk/prefill.log") | $(grep -h 'ALL_OK' "$OUT/tk/stress100k.log" | cut -c1-90)"
}

systemctl --user stop spark-dsv41-cluster.timer
log "=== round 1 start: p20 $(md5sum < $P20 | cut -c1-8) vs p21pred $(md5sum < $P21 | cut -c1-8); live md5 $(live_md5); watchdog timer stopped; $(memline); $(rc_line) ==="

# --- arm A: p20 control ---
start_arm a_p20 "$P20" f0bf180b
S=$(date +%Y-%m-%dT%H:%M:%S)
probe_and_toolkit a_p20
"$PY" "$B/run_decode_gate.py" --reps 3 --label round1_a_p20 > "$TOP/a_p20/decode_gate.log" 2>&1
log "[a_p20] decode gate rc=$? ($(tail -n 1 "$TOP/a_p20/decode_gate.log" | cut -c1-300))"
log "[a_p20] crash lines $(docker logs --since "$S" dsv41-rank0 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused'); $(rc_line)"

# --- arm B: p21pred ---
start_arm b_p21 "$P21" 701e6eff
S=$(date +%Y-%m-%dT%H:%M:%S)
probe_and_toolkit b_p21
python3 -c "import json,sys; sys.exit(0 if json.load(open('$TOP/b_p21/pred_probe.json'))['exact_all_same_sha'] else 1)" || restore_p20 "[b_p21] prediction changed token_sha (not lossless)"
OUT=$TOP/b_p21
nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2 > "$OUT/clk_n1.csv" 2>&1 & CK1=$!
$SSH $W "nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2" > "$OUT/clk_n2.csv" 2>&1 & CK2=$!
"$PY" "$B/mem_sampler.py" "$OUT/mem" 9000 5 > "$OUT/mem_sampler.log" 2>&1 & MS=$!
SCN_MODEL=current IMPRINT_DIR=$H/.cache/dsv41-nvme-imprint-1214 "$PY" "$B/run_omni_scenario_1h.py" "$OUT/scenario" > "$OUT/scenario.log" 2>&1
log "[b_p21] scenario rc=$? ($(tail -n 1 "$OUT/scenario.log" | cut -c1-200)); $(memline)"
grep -m1 ABORT "$OUT/scenario/events.jsonl" | cut -c1-200 | sed 's/^/[b_p21] scenario ABORT: /' | tee -a "$TOP/runner.log"
ls -t "$B"/results/full_eval_omniscenario_*.json | head -1 > "$OUT/full_eval_path.txt"
"$PY" "$B/summarize_omni_scenario.py" "$OUT/scenario" > "$OUT/scenario_summary.log" 2>&1
"$PY" "$B/run_decode_gate.py" --reps 3 --label round1_b_p21 > "$OUT/decode_gate.log" 2>&1
log "[b_p21] decode gate rc=$? ($(tail -n 1 "$OUT/decode_gate.log" | cut -c1-300))"
sleep 600
log "[b_p21] idle tail end: $(memline)"
log "[b_p21] crash lines $(docker logs --since "$S" dsv41-rank0 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused'); $(rc_line); OOM kills $(journalctl -k --since "$S" --no-pager | grep -c 'Killed process')"
touch "$OUT/mem/STOP"; wait $MS; kill $CK1 $CK2 2>/dev/null
log "=== round 1 done; p21pred left serving (rollback: cp $BK $R && start-dsv41.sh) ==="
