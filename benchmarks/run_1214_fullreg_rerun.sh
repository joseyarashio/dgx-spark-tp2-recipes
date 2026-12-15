#!/bin/bash
# 1214 full regression rerun, no restart (1214 already serving since 2026-12-15 10:40). The first 1214 run
# (fullreg_1214_nixlab_20261215_1039) aborted at +0.6 min on the swap0 baseline bug (Node 2 swap None -> 0);
# run_omni_scenario_1h.py now takes the baseline only after both nodes report. Same flow as run_p20_fullreg.sh:
# mem_sampler -> OmniScenario-1h -> summary -> decode gate reps 3 -> 10 min idle tail -> crash/restart/OOM counts.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1
PY=$H/spark-fastfail-proxy/.venv/bin/python
SSH="ssh -o BatchMode=yes"
OUT=$B/results/fullreg_1214_rerun_$(date +%Y%m%d_%H%M)
mkdir -p "$OUT"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$OUT/runner.log"; }
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB, n2 $($SSH $W "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo") GiB, swap n1 $(awk '/SwapTotal/{t=$2}/SwapFree/{f=$2}END{printf "%.2f", (t-f)/1048576}' /proc/meminfo) GiB, swap n2 $($SSH $W "awk '/SwapTotal/{t=\$2}/SwapFree/{f=\$2}END{printf \"%.2f\", (t-f)/1048576}' /proc/meminfo") GiB"; }
rc_line() { echo "rank0 $(docker inspect dsv41-rank0 --format '{{.RestartCount}}') rank1 $($SSH $W "docker inspect dsv41-rank1 --format '{{.RestartCount}}'")"; }
finish() { log "=== runner exit ==="; touch "$OUT/DONE"; [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$OUT/runner.log" 2>&1; }
trap finish EXIT

model=$(curl -s localhost:8888/health | python3 -c 'import sys,json;print(json.load(sys.stdin)["model"])' 2>/dev/null)
START=$(date +%Y-%m-%dT%H:%M:%S)
log "=== 1214 full regression rerun start; model $model; imprint-1214 states $(sudo -n find $H/.cache/dsv41-nvme-imprint-1214 -name '*.r0.bin' 2>/dev/null | wc -l); $(memline); $(rc_line) ==="
[ "$model" = "DeepSeek-V4.1-Flash-1214-TF" ] || { log "ABORT: 8888 is not serving 1214 ($model)"; exit 1; }
nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2 > "$OUT/clk_n1.csv" 2>&1 & CK1=$!
$SSH $W "nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2" > "$OUT/clk_n2.csv" 2>&1 & CK2=$!
"$PY" "$B/mem_sampler.py" "$OUT/mem" 9000 5 > "$OUT/mem_sampler.log" 2>&1 & MS=$!

"$PY" "$B/run_omni_scenario_1h.py" "$OUT/scenario" > "$OUT/scenario.log" 2>&1
log "scenario rc=$? ($(tail -n 1 "$OUT/scenario.log" | cut -c1-200)); $(memline)"
grep -m1 ABORT "$OUT/scenario/events.jsonl" | cut -c1-200 | sed 's/^/scenario ABORT: /' | tee -a "$OUT/runner.log"
"$PY" "$B/summarize_omni_scenario.py" "$OUT/scenario" > "$OUT/scenario_summary.log" 2>&1
log "summary rc=$?"
"$PY" "$B/run_decode_gate.py" --reps 3 --label 1214_rerun_fullreg > "$OUT/decode_gate.log" 2>&1
log "decode gate rc=$? ($(tail -n 1 "$OUT/decode_gate.log" | cut -c1-300))"
sleep 600
log "idle tail end: $(memline)"
log "crash lines since start: $(docker logs --since "$START" dsv41-rank0 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused'); $(rc_line); OOM kills since start: $(journalctl -k --since "$START" --no-pager | grep -c 'Killed process')"
touch "$OUT/mem/STOP"; wait $MS; kill $CK1 $CK2 2>/dev/null
log "=== done; 1214 left serving ==="
