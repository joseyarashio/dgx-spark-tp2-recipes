#!/bin/bash
# Decode gate same-session control (p24-ack full regression: C2 109.92 < 111.36, reps 116.2/109.5/109.9; p23 clean run
# C2 111.3/112.8/117.1). ABAB r1 p24 -> r2 p23 -> r3 p24 -> r4 p23, each: restart, cool both GPUs <= 50 C, decode gate
# --reps 3 with 2 s clock logs. Predeclared: REGRESSION if both p24 arms' C2 median < both p23 arms' AND below the gate
# need; else NO_BINARY_EFFECT (C2 within run-to-run noise / clocks). Serving restored to p24-ack after.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1
SSH="ssh -o BatchMode=yes"
PY=$H/spark-fastfail-proxy/.venv/bin/python
R0=$H/.cache/dsv41-1214-logs/rank0.sh
R1=$H/.cache/dsv41-1214-logs/rank1.sh
TOP=$B/results/decode_abab_p24_p23_$(date +%Y%m%d_%H%M)
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
cp -p "$R0" "$TOP/rank0.sh.p24"; $SSH $W "cat $R1" < /dev/null > "$TOP/rank1.sh.p24"
grep -q out.p24ack "$TOP/rank0.sh.p24" && grep -q out.p24ack "$TOP/rank1.sh.p24" || { log "ABORT: live scripts not p24"; exit 1; }
cp $B/results/p24ack_stage_20261220_2025/rank0.sh.p23 "$TOP/rank0.sh.p23"; cp $B/results/p24ack_stage_20261220_2025/rank1.sh.p23 "$TOP/rank1.sh.p23"
grep -q out.p23recallfix "$TOP/rank0.sh.p23" && grep -q out.p23recallfix "$TOP/rank1.sh.p23" || { log "ABORT: p23 scripts"; exit 1; }
put() { cp "$TOP/rank0.sh.$1" "$R0"; cat "$TOP/rank1.sh.$1" | $SSH $W "cat > $R1"; cp "$TOP/rank1.sh.$1" "$R1"; bash -n "$R0" && $SSH $W "bash -n $R1" < /dev/null; }
restart() {
  $H/start-dsv41.sh > "$1" 2>&1 < /dev/null; local rc=$?
  systemctl --user restart spark-fastfail-proxy
  $SSH $W "docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null < /dev/null
  sleep 8; return $rc
}
cool() {
  local i t1 t2
  for i in $(seq 1 60); do
    t1=$(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits | head -1)
    t2=$($SSH $W "nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits | head -1" < /dev/null)
    [ "$t1" -le 50 ] && [ "$t2" -le 50 ] && break; sleep 10
  done; echo "$t1/$t2 C"
}
finish() {
  log "restore p24"; put p24; restart "$TOP/final_start.log"
  log "final live md5 $(live_md5)/$(live_md5_1) (expect a044c5b4/1693ce9e)"
  systemctl --user start spark-dsv41-cluster.timer; log "=== runner exit ==="; touch "$TOP/DONE"
  [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1; }
trap finish EXIT
systemctl --user stop spark-dsv41-cluster.timer
log "=== decode ABAB p24/p23 start; live $(live_md5)/$(live_md5_1) ==="
arm() {
  local T=$1 OUT=$TOP/$1; mkdir -p "$OUT"
  bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
  put $2 || exit 1; restart "$OUT/start.log" || exit 1
  log "[$T] live $(live_md5)/$(live_md5_1); cool $(cool)"
  nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2 > "$OUT/clk_n1.csv" 2>&1 & local CK1=$!
  $SSH $W "nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2" > "$OUT/clk_n2.csv" 2>&1 < /dev/null & local CK2=$!
  "$PY" run_decode_gate.py --reps 3 --label "decode_abab_$T" > "$OUT/decode_gate.log" 2>&1
  local rc=$?
  kill $CK1 $CK2 2>/dev/null; $SSH $W "pkill -f 'nvidia-smi --query-gpu=timestamp'" < /dev/null
  local hi=$(awk -F', ' 'NR>1{n++; if ($2+0>=2350) h++} END{printf "%.1f", 100*h/n}' "$OUT/clk_n1.csv")
  log "[$T] gate rc=$rc; $(grep -o '"c2_agg": [0-9.]*\|"c4_agg": [0-9.]*\|"c8_agg": [0-9.]*\|"sweep_greedy_tps": [0-9.]*' $OUT/decode_gate.log | tail -4 | tr '\n' ' '); c2 reps $(grep '^c2 ' $OUT/decode_gate.log | awk '{print $3}' | tr '\n' '/'); n1 >=2350 MHz ${hi}%"
}
arm r1_p24 p24
arm r2_p23 p23
arm r3_p24 p24
arm r4_p23 p23
python3 - "$TOP" > "$TOP/verdict.log" <<'PY'
import json, re, sys, statistics
t = sys.argv[1]
v = {}
for a in ("r1_p24", "r2_p23", "r3_p24", "r4_p23"):
    s = open(f"{t}/{a}/decode_gate.log").read()
    j = json.loads(s[s.rindex('{"verdict"'):])
    v[a] = {k: j[k] for k in ("c2_agg", "c4_agg", "c8_agg", "sweep_greedy_tps")}
    v[a]["c2_need"] = j["checks"]["c2_agg"]["need"]
    print(a, v[a])
p24 = [v["r1_p24"], v["r3_p24"]]; p23 = [v["r2_p23"], v["r4_p23"]]
for k in ("c2_agg", "c4_agg", "c8_agg", "sweep_greedy_tps"):
    lower = all(b[k] < a[k] for a in p23 for b in p24)
    print(f"{k}: p24 {[x[k] for x in p24]} p23 {[x[k] for x in p23]} -> {'P24_LOWER' if lower else 'no binary order'}")
c2 = all(b["c2_agg"] < a["c2_agg"] for a in p23 for b in p24) and all(b["c2_agg"] < b["c2_need"] for b in p24)
print("VERDICT REGRESSION c2" if c2 else "VERDICT NO_BINARY_EFFECT")
PY
log "verdict: $(tail -1 $TOP/verdict.log)"
