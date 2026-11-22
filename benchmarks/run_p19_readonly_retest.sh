#!/usr/bin/env bash
# p19 read-only retest of the 3 single-shot deviations from the 2026-11-18 regression verdict.
# No restart, no launch-script edit. Order: cut-in reps x5 -> smoke x3 -> full_eval Part B/C/D x1.
set -u
cd /home/joseyarashio/dgx-spark-tp2-recipes/benchmarks
D=results/p19_fill_uaf_20261118/retest
mkdir -p "$D"
PY=/home/joseyarashio/spark-fastfail-proxy/.venv/bin/python
log(){ echo "$(date '+%F %T') $*" | tee -a "$D/runner.log"; }

# clock / temp telemetry every 2 s
( while [ ! -f "$D/STOP" ]; do
    echo "$(date +%s) $(nvidia-smi --query-gpu=clocks.gr,temperature.gpu --format=csv,noheader,nounits) $(ssh -o ConnectTimeout=2 10.100.184.1 nvidia-smi --query-gpu=clocks.gr,temperature.gpu --format=csv,noheader,nounits 2>/dev/null)" >> "$D/clk.log"
    sleep 2; done ) &
TEL=$!
T0=$(date '+%F %T'); echo "$T0" > "$D/start"
log "start; live md5 $(docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/1/exe)' | cut -c1-8)"
RC0=$(docker inspect -f '{{.RestartCount}} {{.State.StartedAt}}' dsv41-rank0); RC1=$(ssh -o BatchMode=yes 10.100.184.1 "docker inspect -f '{{.RestartCount}} {{.State.StartedAt}}' dsv41-rank1")
log "rank0 $RC0 | rank1 $RC1"

log "cut-in reps x5"
$PY run_cutin_reps.py p19_retest 5 > "$D/cutin_reps.log" 2>&1; log "cut-in rc=$?"
cp results/cutin_reps_p19_retest.json "$D/" 2>/dev/null

for i in 1 2 3; do
  log "smoke $i"
  $PY run_omni_eval.py --profile smoke --output-report "$PWD/$D/smoke_$i.json" > "$D/smoke_$i.log" 2>&1; log "smoke $i rc=$?"
done

log "full_eval Part B/C/D"
$PY run_partBD_only.py p19_retest > "$D/partBD.log" 2>&1; log "partBD rc=$?"
cp results/full_eval_partBD_p19_retest.json "$D/" 2>/dev/null

log "rank0 $(docker inspect -f '{{.RestartCount}} {{.State.StartedAt}}' dsv41-rank0) | rank1 $(ssh -o BatchMode=yes 10.100.184.1 "docker inspect -f '{{.RestartCount}} {{.State.StartedAt}}' dsv41-rank1")"
docker logs --since "$(date -d "$T0" +%Y-%m-%dT%H:%M:%S)" dsv41-rank0 2>&1 | grep -ciE 'segfault|panic|BadSlot|follow_refused' > "$D/crash_lines" || true
log "crash_lines $(cat $D/crash_lines)"
touch "$D/STOP"; kill $TEL 2>/dev/null
date '+%F %T' > "$D/DONE"
log "done"
