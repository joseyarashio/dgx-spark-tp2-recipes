#!/bin/bash
# Round 3 / Track B (2026-12-19): p20 (control) vs p22-x3gm (TF_DS_X3GM: x3gm v3/v2 routed experts in prompt chunks,
# TensorFold-p20 branch p21-x3gm). Same weights, Imprint store, proxy. BOTH ranks change (rank1 lanes runs prompt chunks).
# Arm A p20 : restart -> quiet/cool -> cold prefill 8K/32K/50K/100K x2 -> npushkarev toolkit -> decode gate reps 3
# Arm B x3gm: rank0 out.p21x3gm tensorfold-native + rank1 out.p21x3gm tf-dsv41-lanes, TF_DS_X3GM=$MODE exported in BOTH
#             rank0.sh / rank1.sh -> same suite -> OmniScenario-1h full regression -> summary -> decode gate reps 3
#             (c4 fail -> rerun once) -> 10 min idle tail -> crash / restart / OOM counts.
# Hard stop (restore p20 rank0.sh + rank1.sh byte-for-byte): arm start failure, wrong md5, x3gm not on in both rank logs,
# a needle miss in the toolkit, OmniScenario abort. Otherwise arm B is left serving; KEEP/REVERT is decided from VERDICT rules.
# usage: run_round3_x3gm.sh MODE(1|2)
set -u
MODE=${1:?mode 1 or 2}
VLOG=$MODE; [ "$MODE" = 1 ] && VLOG=3   # model.zig logs the enum: TF_DS_X3GM=1 -> "TF_DS_X3GM v3"
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1
PY=$H/spark-fastfail-proxy/.venv/bin/python
SSH="ssh -o BatchMode=yes"
R=$H/.cache/dsv41-1214-logs/rank0.sh
R1=$H/.cache/dsv41-1214-logs/rank1.sh            # on Node2
P20=$H/TensorFold-dsv41-zig/out.p20/native/bin/tensorfold-native
X0=$H/TensorFold-dsv41-zig/out.p21x3gm/native/bin/tensorfold-native
L20=$H/TensorFold-dsv41-zig/out/bin/tf-dsv41-lanes
X1=$H/TensorFold-dsv41-zig/out.p21x3gm/bin/tf-dsv41-lanes
TK=$H/benchmarks/npushkarev-baseline-20261218
COOL_C=${COOL_C:-50}
TOP=${TOP:-$B/results/round3_x3gm_20261219/s3_$(date +%H%M)}
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB, n2 $($SSH $W "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo" < /dev/null) GiB, swap n1 $(awk '/SwapTotal/{t=$2}/SwapFree/{f=$2}END{printf "%.2f", (t-f)/1048576}' /proc/meminfo) GiB, swap n2 $($SSH $W "awk '/SwapTotal/{t=\$2}/SwapFree/{f=\$2}END{printf \"%.2f\", (t-f)/1048576}' /proc/meminfo" < /dev/null) GiB"; }
rc_line() { echo "rank0 $(docker inspect dsv41-rank0 --format '{{.RestartCount}}') rank1 $($SSH $W "docker inspect dsv41-rank1 --format '{{.RestartCount}}'" < /dev/null)"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
quiet() { bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"; }
cool() {
  for i in $(seq 1 90); do
    t1=$(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits | head -1)
    t2=$($SSH $W "nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits | head -1" < /dev/null)
    [ "${t1:-99}" -le "$COOL_C" ] && [ "${t2:-99}" -le "$COOL_C" ] && break
    sleep 10
  done
  echo "$t1/$t2"
}
# backups (byte-for-byte) of both rank scripts
BK=$TOP/rank0.sh.p20; BK1=$TOP/rank1.sh.p20
cp -p "$R" "$BK"; cp -p "$R" "$R.bak.before-round3x3gm"
$SSH $W "cp -p $R1 $R1.bak.before-round3x3gm && cat $R1" < /dev/null > "$BK1"
cmp -s "$BK1" <($SSH $W "cat $R1.bak.before-round3x3gm" < /dev/null) || { log "ABORT: rank1 backup mismatch"; exit 1; }
grep -q "^exec $P20 " "$BK" || { log "ABORT: live rank0.sh is not p20"; exit 1; }
grep -q "^exec $L20 " "$BK1" || { log "ABORT: live rank1.sh is not prod lanes"; exit 1; }
finish() { systemctl --user start spark-dsv41-cluster.timer; log "watchdog timer started; live md5 rank0 $(live_md5) rank1 $(live_md5_1)"; log "=== runner exit ==="; touch "$TOP/DONE"; }
trap finish EXIT
put_scripts() {  # $1 = p20 | x3gm
  if [ "$1" = p20 ]; then
    cp -p "$BK" "$R"; $SSH $W "cp -p $R1.bak.before-round3x3gm $R1" < /dev/null
  else
    sed -e "s#^exec $P20 #export TF_DS_X3GM=$MODE  \# round3 x3gm (TF_DS_X3GM: x3gm routed experts in prompt chunks)\nexec $X0 #" "$BK" > "$R"
    sed -e "s#^exec $L20 #export TF_DS_X3GM=$MODE  \# round3 x3gm (rank1 runs prompt chunks too: same env on both ranks)\nexec $X1 #" "$BK1" > "$TOP/rank1.sh.x3gm"
    cat "$TOP/rank1.sh.x3gm" | $SSH $W "cat > $R1" ; diff "$BK" "$R" > "$TOP/rank0.diff"; diff "$BK1" "$TOP/rank1.sh.x3gm" > "$TOP/rank1.diff"
  fi
  bash -n "$R" && $SSH $W "bash -n $R1" < /dev/null
}
restore_p20() {
  log "RESTORE p20: $1"
  put_scripts p20
  cmp -s "$BK" "$R" && $SSH $W "cmp -s $R1 $R1.bak.before-round3x3gm" < /dev/null && log "rank0.sh/rank1.sh restored byte-for-byte"
  (setsid $H/start-dsv41.sh > "$TOP/restore_start.log" 2>&1 < /dev/null); log "restore start rc=$? live md5 rank0 $(live_md5) rank1 $(live_md5_1)"
  systemctl --user restart spark-fastfail-proxy; sleep 5
  eval "$SSH $W docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null < /dev/null
  touch "$TOP/RESTORED"; exit 1
}
start_arm() {  # $1 tag  $2 p20|x3gm  $3 rank0 md5  $4 rank1 md5
  local OUT=$TOP/$1; mkdir -p "$OUT"
  put_scripts $2 || restore_p20 "[$1] rank script syntax"
  quiet
  log "[$1] restart; $(memline)"
  local t0=$(date +%s); (setsid $H/start-dsv41.sh > "$OUT/start.log" 2>&1 < /dev/null); local src=$?
  local m=$(live_md5) m1=$(live_md5_1)
  log "[$1] start rc=$src in $(( $(date +%s) - t0 ))s; live md5 rank0 $m rank1 $m1; $(tail -1 "$OUT/start.log" | cut -c1-120)"
  [ $src = 0 ] && [ "$m" = "$3" ] && [ "$m1" = "$4" ] || restore_p20 "[$1] start failed or md5 $m/$m1 != $3/$4"
  if [ $2 = x3gm ]; then
    a=$(docker logs dsv41-rank0 2>&1 | grep -c "TF_DS_X3GM v${VLOG}[)]"); b=$($SSH $W "docker logs dsv41-rank1 2>&1" < /dev/null | grep -c "TF_DS_X3GM v${VLOG}[)]")
    log "[$1] x3gm on-lines rank0 $a rank1 $b: $(docker logs dsv41-rank0 2>&1 | grep -m1 'TF_DS_X3GM' | cut -c1-200)"
    [ "${a:-0}" -ge 1 ] && [ "${b:-0}" -ge 1 ] || restore_p20 "[$1] x3gm not on in both ranks"
  fi
  eval "$SSH $W docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null < /dev/null
  systemctl --user restart spark-fastfail-proxy; sleep 8
  log "[$1] ready; cool $(cool); $(memline); $(rc_line)"
}
suite() {  # $1 tag
  local OUT=$TOP/$1
  "$PY" "$B/run_cold_prefill_sizes.py" "$1" "$OUT/cold_prefill.json" > "$OUT/cold_prefill.log" 2>&1
  log "[$1] cold prefill rc=$? $(grep SUMMARY "$OUT/cold_prefill.log")"
  mkdir -p "$OUT/tk"; cp "$TK"/*.py "$OUT/tk/"
  ( cd "$OUT/tk"
    BENCH_LABEL=$1 BENCH_OUT_DIR=$PWD timeout 1800 python3 quality_gate_1214.py --label "$1" --out quality_gate.json > qg.log 2>&1
    BENCH_LABEL=$1 BENCH_OUT_DIR=$PWD timeout 3600 python3 perf_intel_bench.py > perf.log 2>&1
    timeout 1800 python3 bench_prefill_fp8_ab.py --label "$1" --salt "$(date +%s)" --out prefill_ab.json > prefill.log 2>&1
    timeout 1800 python3 stress_100k_needle.py http://127.0.0.1:8888 > stress100k.log 2>&1 )
  log "[$1] toolkit: $(grep -h 'Quality Gate' "$OUT/tk/qg.log" | head -1) | $(grep -h SUMMARY "$OUT/tk/perf.log" | cut -c1-80) | $(grep -h SUMMARY "$OUT/tk/prefill.log") | $(grep -h 'ALL_OK' "$OUT/tk/stress100k.log" | cut -c1-90)"
  grep -h '\[PERF\]\|COLD' "$OUT/tk/perf.log" "$OUT/tk/prefill.log" | sed "s/^/[$1]   /" | tee -a "$TOP/runner.log" >/dev/null
}
gate() {  # $1 tag  $2 suffix
  "$PY" "$B/run_decode_gate.py" --reps 3 --label round3_$1$2 > "$TOP/$1/decode_gate$2.log" 2>&1; local rc=$?
  log "[$1] decode gate$2 rc=$rc ($(tail -n 1 "$TOP/$1/decode_gate$2.log" | cut -c1-300))"; return $rc
}

systemctl --user stop spark-dsv41-cluster.timer
log "=== round 3 x3gm start: mode $MODE; p20 $(md5sum < $P20 | cut -c1-8)/$(md5sum < $L20 | cut -c1-8) vs x3gm $(md5sum < $X0 | cut -c1-8)/$(md5sum < $X1 | cut -c1-8); live md5 $(live_md5)/$(live_md5_1); watchdog timer stopped; $(memline); $(rc_line) ==="
DS=$(date '+%F %T'); echo "$DS" > "$TOP/DOWN_START"

# --- arm A: p20 control ---
start_arm a_p20 p20 f0bf180b 19b96878
S=$(date +%Y-%m-%dT%H:%M:%S)
suite a_p20
gate a_p20 ""
log "[a_p20] crash lines $(docker logs --since "$S" dsv41-rank0 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused'); $(rc_line)"

# --- arm B: x3gm ---
start_arm b_x3gm x3gm 72f543f2 b28e5e08
S=$(date +%Y-%m-%dT%H:%M:%S)
suite b_x3gm
OUT=$TOP/b_x3gm
grep -q 'all_ok=True' "$OUT/tk/prefill.log" && grep -q 'ALL_OK=True' "$OUT/tk/stress100k.log" && python3 -c "import json,sys; sys.exit(0 if json.load(open('$OUT/tk/quality_gate.json'))['needle_32k']['ok'] else 1)" \
  || restore_p20 "[b_x3gm] a needle was missed (toolkit)"
nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2 > "$OUT/clk_n1.csv" 2>&1 & CK1=$!
$SSH $W "nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2" > "$OUT/clk_n2.csv" 2>&1 < /dev/null & CK2=$!
"$PY" "$B/mem_sampler.py" "$OUT/mem" 9000 5 > "$OUT/mem_sampler.log" 2>&1 & MS=$!
SCN_MODEL=current IMPRINT_DIR=$H/.cache/dsv41-nvme-imprint-1214 "$PY" "$B/run_omni_scenario_1h.py" "$OUT/scenario" > "$OUT/scenario.log" 2>&1
log "[b_x3gm] scenario rc=$? ($(tail -n 1 "$OUT/scenario.log" | cut -c1-200)); $(memline)"
ls -t "$B"/results/full_eval_omniscenario_*.json | head -1 > "$OUT/full_eval_path.txt"
"$PY" "$B/summarize_omni_scenario.py" "$OUT/scenario" > "$OUT/scenario_summary.log" 2>&1
if grep -q ABORT "$OUT/scenario/events.jsonl"; then
  grep -m1 ABORT "$OUT/scenario/events.jsonl" | cut -c1-200 | sed 's/^/[b_x3gm] scenario ABORT: /' | tee -a "$TOP/runner.log"
  touch "$OUT/mem/STOP"; kill $CK1 $CK2 2>/dev/null; restore_p20 "[b_x3gm] OmniScenario abort"
fi
gate b_x3gm "" || { grep -q '"c4_agg": {[^}]*"ok": false' "$OUT/decode_gate.log" && { sleep 60; gate b_x3gm _rerun; }; }
sleep 600
log "[b_x3gm] idle tail end: $(memline)"
log "[b_x3gm] crash lines $(docker logs --since "$S" dsv41-rank0 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused') rank1 $($SSH $W "docker logs --since $S dsv41-rank1 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused'" < /dev/null); $(rc_line); OOM kills n1 $(journalctl -k --since "$S" --no-pager | grep -c 'Killed process') n2 $($SSH $W "journalctl -k --since '$S' --no-pager | grep -c 'Killed process'" < /dev/null)"
touch "$OUT/mem/STOP"; wait $MS; kill $CK1 $CK2 2>/dev/null
log "=== round 3 done; x3gm left serving pending verdict (rollback: cp $BK $R; ssh N2 cp $R1.bak.before-round3x3gm $R1; start-dsv41.sh) ==="
