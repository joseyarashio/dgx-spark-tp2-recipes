#!/bin/bash
# 1214 switch + full regression. Waits for prepare (PREP_DONE) and the 1017 supplementary probes, switches 8888 to
# nixlab 1214, smoke-checks it (rolls back to 1017 on any failure), then runs the p20 full regression flow
# (OmniScenario-1h front + main load, decode gate reps 3, idle tail) plus the supplementary probes.
# 1214 stays serving at the end; the user decides keep/revert after the A/B report.
set -u
H=/home/joseyarashio
D=$H/.cache/dsv41-1214
B=$H/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1
PY=$H/spark-fastfail-proxy/.venv/bin/python
SSH="ssh -o BatchMode=yes"
OUT=$B/results/fullreg_1214_nixlab_$(date +%Y%m%d_%H%M)
mkdir -p "$OUT"
log() { echo "$(date '+%F %T') $*" | tee -a "$OUT/runner.log"; }
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB, n2 $($SSH $W "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo") GiB"; }
rc_line() { echo "rank0 $(docker inspect dsv41-rank0 --format '{{.RestartCount}}') rank1 $($SSH $W "docker inspect dsv41-rank1 --format '{{.RestartCount}}'")"; }
finish() { log "=== runner exit ==="; touch "$OUT/DONE"; [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$OUT/runner.log" 2>&1; }
trap finish EXIT
rollback() {
  log "ROLLBACK to 1017: $1"
  echo "$1" > "$OUT/ROLLBACK"
  (setsid $H/start-dsv41.sh > "$OUT/rollback_start.log" 2>&1) ;
  systemctl --user start spark-dsv41-cluster.timer; log "rollback rc=$? health $(curl -s -o /dev/null -w '%{http_code}' localhost:8888/health)"
  exit 1
}

log "=== waiting for prepare + 1017 supplementary probes ==="
while [ ! -f "$D/PREP_DONE" ]; do
  [ -f "$D/PREP_FAILED" ] && { log "prepare failed: $(tail -2 $D/prepare.log)"; echo "prepare failed" > "$OUT/ROLLBACK"; exit 1; }
  sleep 30
done
while systemctl --user is-active -q dsv41-supp-1017; do sleep 30; done
log "prepare + 1017 probes done; $(memline)"

# Quiet window: no live engine connection for 60 s (up to 20 min), then switch.
for i in $(seq 1 40); do
  c=$(curl -s localhost:8888/health | python3 -c 'import sys,json;print(json.load(sys.stdin)["live"]["connections"])' 2>/dev/null || echo 0)
  [ "$c" = 0 ] && sleep 30 && c=$(curl -s localhost:8888/health | python3 -c 'import sys,json;print(json.load(sys.stdin)["live"]["connections"])' 2>/dev/null || echo 0)
  [ "$c" = 0 ] && break; sleep 30
done
systemctl --user stop spark-dsv41-cluster.timer; log "watchdog timer stopped (it heals with start-dsv41.sh = 1017)"
log "switching to 1214 (live connections $c)"
t0=$(date +%s)
(setsid $H/start-dsv41-1214.sh > "$OUT/switch_start.log" 2>&1); src=$?
log "start-dsv41-1214.sh rc=$src in $(( $(date +%s) - t0 ))s; $(tail -1 $OUT/switch_start.log)"
[ $src = 0 ] || rollback "start rc=$src: $(grep -m3 -iE 'error|panic|Missing|Unexpected' $OUT/switch_start.log; docker logs --tail 30 dsv41-rank0 2>&1 | grep -iE 'error|panic|Missing' | head -3)"
docker logs dsv41-rank0 > "$OUT/rank0_boot.log" 2>&1
$SSH $W "docker logs dsv41-rank1" > "$OUT/rank1_boot.log" 2>&1
grep -m2 -E "serving|Imprint bound" "$OUT/rank0_boot.log" | tee -a "$OUT/runner.log"

# Smoke: model ids, Chinese completion, tokenmap probe; any failure -> rollback.
ids=$(curl -s localhost:8888/v1/models | python3 -c 'import sys,json;print(" ".join(m["id"] for m in json.load(sys.stdin)["data"]))')
log "model ids: $ids"
echo "$ids" | grep -q "DeepSeek-V4.1-Flash-1214-TF" || rollback "1214 id missing"
ans=$(curl -s localhost:8889/v1/chat/completions -H 'Content-Type: application/json' -d '{"model":"DeepSeek-V4.1-Flash-TF","messages":[{"role":"user","content":"用一句話說明台北101"}],"max_tokens":120,"chat_template_kwargs":{"enable_thinking":false}}' | python3 -c 'import sys,json;print(json.load(sys.stdin)["choices"][0]["message"]["content"])' 2>&1)
log "zh smoke: $ans"
echo "$ans" | grep -q "101" || rollback "zh smoke failed: $ans"
cd "$B"
python3 run_tokenmap_probe.py > "$OUT/tokenmap_smoke.txt" 2>&1
log "tokenmap smoke: $(tail -1 $OUT/tokenmap_smoke.txt)"
n=$(tail -1 "$OUT/tokenmap_smoke.txt" | grep -oE '[0-9]+/5' | cut -d/ -f1)
[ "${n:-0}" -ge 3 ] || rollback "tokenmap probe ${n:-?}/5 (engram/token map or weights broken)"

eval "ssh -o BatchMode=yes joseyarashio@10.100.184.1 docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null
systemctl --user start spark-dsv41-cluster.timer; log "watchdog timer restarted (fallback heal = 1017)"
# Full regression, same flow as run_p20_fullreg.sh
START=$(date +%Y-%m-%dT%H:%M:%S)
log "=== 1214 full regression start; $(memline); $(rc_line) ==="
nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2 > "$OUT/clk_n1.csv" 2>&1 & CK1=$!
$SSH $W "nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2" > "$OUT/clk_n2.csv" 2>&1 & CK2=$!
"$PY" "$B/mem_sampler.py" "$OUT/mem" 9000 5 > "$OUT/mem_sampler.log" 2>&1 & MS=$!
"$PY" "$B/run_omni_scenario_1h.py" "$OUT/scenario" > "$OUT/scenario.log" 2>&1
log "scenario rc=$? ($(tail -n 1 $OUT/scenario.log | cut -c1-200)); $(memline)"
"$PY" "$B/summarize_omni_scenario.py" "$OUT/scenario" > "$OUT/scenario_summary.log" 2>&1
log "summary rc=$?"
"$PY" "$B/run_decode_gate.py" --reps 3 --label 1214_nixlab_fullreg > "$OUT/decode_gate.log" 2>&1
log "decode gate rc=$? ($(tail -n 1 $OUT/decode_gate.log | cut -c1-300))"
sleep 600
log "idle tail end: $(memline)"
log "crash lines since start: $(docker logs --since "$START" dsv41-rank0 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused'); $(rc_line); OOM kills since start: $(journalctl -k --since "$START" --no-pager | grep -c 'Killed process')"
touch "$OUT/mem/STOP"; wait $MS; kill $CK1 $CK2 2>/dev/null
log "=== supplementary probes on 1214 ==="
bash "$B/run_supp_1214ab.sh" 1214 >> "$OUT/runner.log" 2>&1
log "=== done; 1214 left serving ==="
