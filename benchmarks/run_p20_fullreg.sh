#!/usr/bin/env bash
# p20 full regression (think split at the close token; 23b943cb5 + cf6541ade) — 2026-12-05.
# mem_sampler -> OmniScenario-1h (standard front: OmniBench standard + full_eval 30-q bank A-D, thinking matrix,
# main load with bursts / 220K needle / cancels) -> summary -> decode gate reps 3 -> 10 min idle tail.
set -u
PY=/home/joseyarashio/spark-fastfail-proxy/.venv/bin/python
B=/home/joseyarashio/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1
OUT=$B/results/p20_fullreg_$(date +%Y%m%d_%H%M)
mkdir -p "$OUT"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$OUT/runner.log"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB, n2 $(ssh -o BatchMode=yes $W "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo") GiB, swap n1 $(awk '/SwapTotal/{t=$2}/SwapFree/{f=$2}END{printf "%.2f", (t-f)/1048576}' /proc/meminfo) GiB"; }
rc_line() { echo "rank0 $(docker inspect dsv41-rank0 --format '{{.RestartCount}}') rank1 $(ssh -o BatchMode=yes $W "docker inspect dsv41-rank1 --format '{{.RestartCount}}'")"; }
START=$(date +%Y-%m-%dT%H:%M:%S)
log "=== p20 full regression start; live md5 $(live_md5) (expect f0bf180b); $(memline); $(rc_line) ==="
[ "$(live_md5)" = "f0bf180b" ] || { log "ABORT: live binary is not p20"; touch "$OUT/DONE"; exit 1; }
nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2 > "$OUT/clk_n1.csv" 2>&1 & CK1=$!
ssh -o BatchMode=yes $W "nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2" > "$OUT/clk_n2.csv" 2>&1 & CK2=$!
"$PY" "$B/mem_sampler.py" "$OUT/mem" 9000 5 > "$OUT/mem_sampler.log" 2>&1 & MS=$!

"$PY" "$B/run_omni_scenario_1h.py" "$OUT/scenario" > "$OUT/scenario.log" 2>&1
log "scenario rc=$? ($(tail -n 1 "$OUT/scenario.log" | cut -c1-200)); $(memline)"
"$PY" "$B/summarize_omni_scenario.py" "$OUT/scenario" > "$OUT/scenario_summary.log" 2>&1
log "summary rc=$?"
"$PY" "$B/run_decode_gate.py" --reps 3 --label p20_fullreg > "$OUT/decode_gate.log" 2>&1
log "decode gate rc=$? ($(tail -n 1 "$OUT/decode_gate.log" | cut -c1-240))"
sleep 600
log "idle tail end: $(memline)"
log "crash lines since start: $(docker logs --since "$START" dsv41-rank0 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused'); $(rc_line); OOM kills since start: $(journalctl -k --since "$START" --no-pager | grep -c 'Killed process')"
touch "$OUT/mem/STOP"; wait $MS; kill $CK1 $CK2 2>/dev/null
touch "$OUT/DONE"
log "=== done ==="
