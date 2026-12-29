#!/bin/bash
# k1028 burst2 retest (Johnny option 2): 3 x main-only OmniScenario (ML 20 min) on the served k1028 pair, no restart.
# Gates: gates/k1028_burst2_retest_predeclared_gates.md. Never rolls back on its own; the verdict cron job reports.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1
PY=$H/spark-fastfail-proxy/.venv/bin/python
SSH="ssh -o BatchMode=yes -o ConnectTimeout=10"
OUT=$B/results/k1028_burst2_retest_$(date +%Y%m%d_%H%M)
mkdir -p "$OUT"; cd "$B"
echo "$OUT" > $H/.cache/k1028-upgrade/BURST2_OUT
log() { echo "$(date '+%F %T') $*" | tee -a "$OUT/runner.log"; }
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB, n2 $($SSH $W "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo" < /dev/null) GiB, swap n1 $(awk '/SwapTotal/{t=$2}/SwapFree/{f=$2}END{printf "%.2f", (t-f)/1048576}' /proc/meminfo) GiB"; }
rc_pair() { echo "$(docker inspect dsv41-rank0 --format '{{.RestartCount}}')/$($SSH $W "docker inspect dsv41-rank1 --format '{{.RestartCount}}'" < /dev/null)"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
finish() { log "=== runner exit ==="; "$PY" "$B/k1028_burst2_verdict.py" "$OUT" > "$OUT/verdict.log" 2>&1; log "verdict: $(head -c 300 "$OUT/verdict.log")"; touch "$OUT/DONE"; [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$OUT/runner.log" 2>&1; }
trap finish EXIT

log "=== k1028 burst2 retest start; kernel $(uname -r) n2 $($SSH $W uname -r < /dev/null); driver $(nvidia-smi --query-gpu=driver_version --format=csv,noheader | head -1); live md5 $(live_md5) (expect 2534a882); proxy sha $(sha256sum $H/spark-fastfail-proxy/proxy.py | cut -c1-8); $(memline); rc $(rc_pair) ==="
[ "$(live_md5)" = 2534a882 ] || { log "ABORT: live rank0 binary is not p26"; exit 1; }
for i in 1 2 3; do
  R=$OUT/r$i; mkdir -p "$R"
  # wait for an idle proxy (no active request) up to 5 min so each rep starts from the same state
  for k in $(seq 1 60); do a=$(curl -s -m3 localhost:8889/proxy/status | python3 -c 'import sys,json;print(json.load(sys.stdin)["active_running"])' 2>/dev/null); [ "$a" = 0 ] && break; sleep 5; done
  ext=$(journalctl --user -u spark-fastfail-proxy --since "-10 min" -o cat | grep 'POST /v1/' | grep -vc 127.0.0.1)
  RC0=$(rc_pair); S=$(date '+%Y-%m-%d %H:%M:%S')
  log "rep $i start: proxy active=$a; external POST last 10 min=$ext; $(memline); rc $RC0"
  SCN_FP=1 SCN_MAIN_ONLY=1 SCN_ML_MIN=20 SCN_SEED=$((20261228 + i)) SCN_MODEL=current IMPRINT_DIR=$H/.cache/dsv41-nvme-imprint-1214 NEEDLE_WAIT=240 \
    "$PY" "$B/run_omni_scenario_1h.py" "$R/scenario" > "$R/scenario.log" 2>&1
  log "rep $i scenario rc=$? ($(tail -n 1 "$R/scenario.log" | cut -c1-160))"
  "$PY" "$B/summarize_omni_scenario.py" "$R/scenario" > "$R/summary.log" 2>&1
  b2=$(grep '"burst2_done"' "$R/scenario/events.jsonl" | head -1)
  b1=$(grep '"burst1_done"' "$R/scenario/events.jsonl" | head -1)
  log "rep $i burst1: $(echo "$b1" | cut -c1-220)"
  log "rep $i burst2: $(echo "$b2" | cut -c1-260)"
  grep -m1 '"ABORT"' "$R/scenario/events.jsonl" | cut -c1-200 | sed "s/^/rep $i ABORT: /" | tee -a "$OUT/runner.log"
  # proxy journal around burst2 (attribution of any reject: who held the 8 queue spots)
  w=$(echo "$b2" | python3 -c 'import sys,json;print(json.loads(sys.stdin.read() or "{}").get("wall",""))' 2>/dev/null)
  if [ -n "$w" ]; then
    d=$(date +%F); t0=$(date -d "$d $w 5 seconds ago" '+%F %T'); t1=$(date -d "$d $w 2 seconds" '+%F %T')
    journalctl --user -u spark-fastfail-proxy --since "$t0" --until "$t1" -o short-precise --no-pager | grep -E 'standby queue|Fast-Fail|Direct GPU|Promoted' > "$R/proxy_burst2.log"
  fi
  {
    echo "rc_before=$RC0"; echo "rc_after=$(rc_pair)"
    echo "crash_r0=$(docker logs --since "$(date -d "$S" +%Y-%m-%dT%H:%M:%S)" dsv41-rank0 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused')"
    echo "crash_r1=$($SSH $W "docker logs --since $(date -d "$S" +%Y-%m-%dT%H:%M:%S) dsv41-rank1 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused'" < /dev/null)"
    echo "oom_n1=$(journalctl -k --since "$S" --no-pager | grep -c 'Killed process')"
    echo "oom_n2=$($SSH $W "journalctl -k --since '$S' --no-pager | grep -c 'Killed process'" < /dev/null)"
    echo "xid_n1=$(journalctl -k --since "$S" --no-pager | grep -c 'NVRM: Xid')"
    echo "xid_n2=$($SSH $W "journalctl -k --since '$S' --no-pager | grep -c 'NVRM: Xid'" < /dev/null)"
  } > "$R/health.txt"
  log "rep $i health: $(tr '\n' ' ' < "$R/health.txt"); $(memline)"
  sleep 60
done
log "=== done; k1028 left serving ==="
