#!/bin/bash
# Round 3 / Track B GPU phase S1+S2 (one maintenance window, both ranks down):
#  S1 kernel parity/speed: zig/tests/dsv41/x3gm/run_x3gm_check.sh (tf-dsv41-x3gm-check, rank-0 experts, one GPU)
#     GATE per mode: every case nonfinite 0, cos >= 0.9999, bad 0, deterministic. v3 else v2 else restore + stop.
#  S2 cold prefill A/B: run_x3gm_prof.sh arms ctl / x3gm0 / x3gm(mode) [/ x3gm2] at 50K, 100K (round-2 nonce prompts) +
#     a needle file (3 needles at 10/50/90%, 58.8K and 126K tokens) on ctl and x3gm.
# Queues behind the stage0 profile window (its DONE file) + prod stable 10 min. Restores prod with unchanged start-dsv41.sh.
set -uo pipefail
H=/home/joseyarashio
TOP=$H/dgx-spark-tp2-recipes/benchmarks/results/round3_x3gm_20261219
ST0=$H/dgx-spark-tp2-recipes/benchmarks/results/stage0_prefill_profile_20261219
TF=$H/TensorFold-p20
N2=joseyarashio@10.100.184.1; SSH="ssh -o BatchMode=yes"
LOG=$TOP/s12_runner.log
log() { echo "[$(date '+%F %T')] $*" | tee -a "$LOG"; }
prod_up() { curl -s -m 5 localhost:8888/v1/models 2>/dev/null | grep -q 'DeepSeek-V4.1-Flash-1214-TF'; }
memok() { a=$(awk '/MemAvailable/{printf "%d",$2/1048576}' /proc/meminfo); b=$($SSH $N2 "awk '/MemAvailable/{printf \"%d\",\$2/1048576}' /proc/meminfo"); echo "n1=${a}G n2=${b}G"; [ "$a" -ge 105 ] && [ "$b" -ge 105 ]; }
gpu_busy() { { docker ps --format '{{.Names}}' | grep -E 'dsv41|mia|prof|warpgrid|x3' ; $SSH $N2 "docker ps --format '{{.Names}}' | grep -E 'dsv41|mia|prof|warpgrid|x3'"; } 2>/dev/null; }
log "=== S1+S2 queued: waiting for stage0 DONE ($ST0/DONE) then prod LIVE + watchdog active 10 min (deadline 06:30)"
while [ ! -f $ST0/DONE ] && systemctl --user is-active -q stage0-prefill-profile.service; do
  [ $(date +%H%M) -ge 0630 ] && { log "ABORT: stage0 not done by 06:30"; date > $TOP/S12_DONE; exit 4; }; sleep 30; done
log "stage0 finished: $(cat $ST0/DONE 2>/dev/null) / unit $(systemctl --user is-active stage0-prefill-profile.service)"
stable=0
while :; do
  if prod_up && systemctl --user is-active -q spark-dsv41-cluster.timer && [ -z "$(docker ps --format '{{.Names}}' | grep -E 'prof|mia|x3')" ]; then stable=$((stable+1)); else stable=0; fi
  [ $stable -ge 20 ] && break
  [ $(date +%H%M) -ge 0630 ] && { log "ABORT: prod not stable by 06:30"; date > $TOP/S12_DONE; exit 4; }
  sleep 30
done
log "prod stable 10 min; quiet window:"
bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a $LOG
systemctl --user stop spark-dsv41-cluster.timer; log "watchdog timer stopped"
date '+%F %T' > $TOP/DOWN_START
docker stop -t 30 dsv41-rank0 >/dev/null; $SSH $N2 "docker stop -t 30 dsv41-rank1" >/dev/null < /dev/null
log "DOWNTIME_START prod stopped both nodes"
restore() {
  rc=$?
  docker stop -t 10 dsv41-x3-r0 dsv41-x3-check >/dev/null 2>&1; $SSH $N2 "docker stop -t 10 dsv41-x3-r1" >/dev/null 2>&1 < /dev/null
  log "restoring prod via unchanged start-dsv41.sh (rc so far $rc)"
  setsid $H/start-dsv41.sh > $TOP/s12_restore_start.log 2>&1 < /dev/null; log "start-dsv41 rc=$? $(tail -1 $TOP/s12_restore_start.log | cut -c1-100)"
  for i in $(seq 1 60); do prod_up && break; sleep 10; done
  systemctl --user restart spark-fastfail-proxy; sleep 5
  eval "$SSH $N2 docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null < /dev/null
  systemctl --user start spark-dsv41-cluster.timer
  m0=$(docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-32)
  m1=$($SSH $N2 "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-32)
  code=$(curl -s -o $TOP/s12_chat.json -w '%{http_code}' -m 60 localhost:8889/v1/chat/completions -H content-type:application/json -d '{"model":"current","messages":[{"role":"user","content":"Say OK"}],"max_tokens":1}')
  log "DOWNTIME_END prod_up=$(prod_up && echo 1 || echo 0) rank0 md5 $m0 rank1 md5 $m1 chat8889 HTTP $code watchdog $(systemctl --user is-active spark-dsv41-cluster.timer) proxy $(systemctl --user is-active spark-fastfail-proxy) rank1state $(cat $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1)"
  log "test containers n1: $(docker ps --format '{{.Names}}' | grep -c x3) n2: $($SSH $N2 "docker ps --format '{{.Names}}' | grep -c x3" < /dev/null)"
  date '+%F %T' > $TOP/S12_DONE
}
trap restore EXIT
sleep 5
off=$(gpu_busy); [ -z "$off" ] || { log "ABORT: GPU in use: $off"; exit 2; }
for i in $(seq 1 60); do memok >/dev/null && break; sleep 5; done
m=$(memok) || { log "ABORT: MemAvailable low $m"; exit 3; }; log "mem $m"

# ---- S1 ----
mkdir -p $TOP/s1
log "S1 start (temps $(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader))"
timeout 1200 bash $TF/zig/tests/dsv41/x3gm/run_x3gm_check.sh $TOP/s1/check.jsonl > $TOP/s1/check_stdout.log 2>&1; rc=$?
log "S1 check rc=$rc: $(tail -1 $TOP/s1/check_stdout.log)"
MODE=$(python3 - $TOP/s1/check.jsonl <<'PY'
import json,sys
rows=[]
for l in open(sys.argv[1],errors="ignore"):
    l=l.strip()
    if l.startswith("{"):
        try: rows.append(json.loads(l))
        except Exception: pass
ok={}
for m in ("x3gm_v3","x3gm_v2"):
    rs=[r for r in rows if r.get("mode")==m]
    good=bool(rs) and all(r["nonfinite"]==0 and r["cos"]>=0.9999 and r["bad"]==0 and r["deterministic"] for r in rs)
    ok[m]=(good,len(rs))
    print(m,"cases",len(rs),"gate",good,file=sys.stderr)
print(1 if ok["x3gm_v3"][0] else (2 if ok["x3gm_v2"][0] else 0))
PY
)
log "S1 gate -> mode ${MODE:-0} (1=v3, 2=v2, 0=both fail)"
echo "${MODE:-0}" > $TOP/s1/MODE
[ "${MODE:-0}" = 0 ] && { log "S1 FAIL: both v3 and v2 fail the parity gate -> restore prod, stop"; exit 5; }

# ---- S2 ----
B=$TF/zig/tests/dsv41/x3gm/run_x3gm_prof.sh
export X3GM_RESULTS=$TOP/s2; mkdir -p $TOP/s2/raw; $SSH $N2 "mkdir -p $TOP/s2/raw" < /dev/null
ARMX=x3gm; [ "$MODE" = 2 ] && ARMX=x3gm2
REQ=$H/.cache/round2-profile/req; NREQ=$H/.cache/x3gm-prof/req/needles.json
run() { log "S2 run $1 $3 (temps $(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader)/$($SSH $N2 'nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader' < /dev/null))"
  timeout 900 bash $B "$1" "$2" "$3" < /dev/null >> $TOP/s2/prof_stdout.log 2>&1; log "  rc=$? $(grep -h '"token_sha"' $TOP/s2/raw/${1}_${3}_rank0.log 2>/dev/null | python3 -c 'import sys,json
print(" | ".join(f"{d[\"name\"]} sha {d[\"token_sha\"]} {d[\"seconds\"]}s" for d in map(json.loads,sys.stdin)))')"
  scp -q $N2:$TOP/s2/raw/${1}_${3}_rank1.log $TOP/s2/raw/ 2>/dev/null < /dev/null || log "  WARN no rank1 log"
  docker stop -t 5 dsv41-x3-r0 >/dev/null 2>&1; $SSH $N2 "docker stop -t 5 dsv41-x3-r1" >/dev/null 2>&1 < /dev/null; sleep 5; }
run p50k $REQ/p50k_x2.json ctl
run p50k $REQ/p50k_x2.json x3gm0
run p50k $REQ/p50k_x2.json $ARMX
[ "$MODE" = 1 ] && run p50k $REQ/p50k_x2.json x3gm2
run p100k $REQ/p100k_x2.json $ARMX
run p100k $REQ/p100k_x2.json ctl
run needles $NREQ $ARMX
run needles $NREQ ctl
log "S2 runs done"
exit 0
