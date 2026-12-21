#!/bin/bash
# p26 full regression after a clean restart + 5 min idle (p26 recall fix release, serving since 2026-12-21 14:58); S8 fingerprint gate on.
# Same flow as run_1214_fullreg_rerun.sh: mem_sampler + 2 s clocks -> OmniScenario-1h (standard front + 30-q bank,
# thinking matrix, main load) -> summary -> decode gate reps 3 -> 10 min idle tail -> crash/restart/OOM counts.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1
PY=$H/spark-fastfail-proxy/.venv/bin/python
SSH="ssh -o BatchMode=yes"
OUT=$B/results/p26_fullreg_$(date +%Y%m%d_%H%M)
mkdir -p "$OUT"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$OUT/runner.log"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB, n2 $($SSH $W "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo" < /dev/null) GiB, swap n1 $(awk '/SwapTotal/{t=$2}/SwapFree/{f=$2}END{printf "%.2f", (t-f)/1048576}' /proc/meminfo) GiB, swap n2 $($SSH $W "awk '/SwapTotal/{t=\$2}/SwapFree/{f=\$2}END{printf \"%.2f\", (t-f)/1048576}' /proc/meminfo" < /dev/null) GiB"; }
rc_line() { echo "rank0 $(docker inspect dsv41-rank0 --format '{{.RestartCount}}') rank1 $($SSH $W "docker inspect dsv41-rank1 --format '{{.RestartCount}}'" < /dev/null)"; }
finish() { log "=== runner exit ==="; touch "$OUT/DONE"; [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$OUT/runner.log" 2>&1; }
trap finish EXIT

systemctl --user stop spark-dsv41-cluster.timer
bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$OUT/runner.log"
$H/start-dsv41.sh > "$OUT/start.log" 2>&1 < /dev/null; log "clean restart rc=$?"
systemctl --user restart spark-fastfail-proxy
$SSH $W "docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null < /dev/null
systemctl --user start spark-dsv41-cluster.timer
sleep 300; log "idle 5 min done"
model=$(curl -s localhost:8888/health | python3 -c 'import sys,json;print(json.load(sys.stdin)["model"])' 2>/dev/null)
x3=$(docker exec dsv41-rank0 sh -c 'tr "\0" "\n" < /proc/$(pgrep -f tensorfold-native | head -1)/environ' | grep -c '^TF_DS_X3GM=1$')
recall_env=$(docker exec dsv41-rank0 sh -c 'tr "\0" "\n" < /proc/$(pgrep -f tensorfold-native | head -1)/environ' | grep -c '^TF_DS_RECALL_')
x3n2=$($SSH $W "docker exec dsv41-rank1 sh -c 'tr \"\\0\" \"\\n\" < /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/environ' | grep -c '^TF_DS_X3GM=1$'" < /dev/null)
START=$(date +%Y-%m-%dT%H:%M:%S)
log "=== p26 full regression start; model $model; live md5 $(live_md5) (expect 2534a882); X3GM env rank0=$x3 rank1=$x3n2; imprint-1214 states $(sudo -n find $H/.cache/dsv41-nvme-imprint-1214 -name '*.r0.bin' 2>/dev/null | wc -l); $(memline); $(rc_line) ==="
[ "$model" = "DeepSeek-V4.1-Flash-1214-TF" ] || { log "ABORT: 8888 is not serving 1214 ($model)"; exit 1; }
[ "$(live_md5)" = "2534a882" ] || { log "ABORT: live rank0 binary is not p26"; exit 1; }
[ "$x3" = 1 ] || { log "ABORT: TF_DS_X3GM=1 missing in rank0 env"; exit 1; }
[ "$recall_env" = 0 ] || { log "ABORT: test env TF_DS_RECALL_* in rank0"; exit 1; }
nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2 > "$OUT/clk_n1.csv" 2>&1 & CK1=$!
$SSH $W "nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2" > "$OUT/clk_n2.csv" 2>&1 < /dev/null & CK2=$!
"$PY" "$B/mem_sampler.py" "$OUT/mem" 9000 1 > "$OUT/mem_sampler.log" 2>&1 & MS=$!

SCN_FP=1 SCN_MODEL=current IMPRINT_DIR=$H/.cache/dsv41-nvme-imprint-1214 "$PY" "$B/run_omni_scenario_1h.py" "$OUT/scenario" > "$OUT/scenario.log" 2>&1
log "scenario rc=$? ($(tail -n 1 "$OUT/scenario.log" | cut -c1-200)); $(memline)"
grep -m1 ABORT "$OUT/scenario/events.jsonl" | cut -c1-200 | sed 's/^/scenario ABORT: /' | tee -a "$OUT/runner.log"
ls -t "$B"/results/full_eval_omniscenario_*.json | head -1 > "$OUT/full_eval_path.txt"
"$PY" "$B/summarize_omni_scenario.py" "$OUT/scenario" > "$OUT/scenario_summary.log" 2>&1
log "summary rc=$?"
"$PY" "$B/run_decode_gate.py" --reps 3 --label p26_fullreg > "$OUT/decode_gate.log" 2>&1
log "decode gate rc=$? ($(tail -n 1 "$OUT/decode_gate.log" | cut -c1-300))"
sleep 600
log "idle tail end: $(memline)"
log "crash lines since start: rank0 $(docker logs --since "$START" dsv41-rank0 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused') rank1 $($SSH $W "docker logs --since $START dsv41-rank1 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused'" < /dev/null); $(rc_line); OOM kills n1 $(journalctl -k --since "$START" --no-pager | grep -c 'Killed process') n2 $($SSH $W "journalctl -k --since '$START' --no-pager | grep -c 'Killed process'" < /dev/null)"
touch "$OUT/mem/STOP"; wait $MS; kill $CK1 $CK2 2>/dev/null
log "=== done; p26 left serving ==="
