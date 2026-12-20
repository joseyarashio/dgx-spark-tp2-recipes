#!/bin/bash
# p24-ack stage (review item 1: followers ack snap_load/snap_restore, fail closed). Steps, any failure -> restore p23:
#  0 stop serving (docker stop both ranks: the native link needs ~3.2 GiB), build rank0 native (fatbins.x3gm)
#  1 rank scripts -> out.p24ack on both nodes (wire protocol changed: both together), restart, md5 check
#  2 repro_recall_clobber.py x3 (must be GREEN each time)
#  3 fault load    (TF_DS_RECALL_FAULT=load on rank1): recall refused -> prompt cold on both ranks, correct answer, no crash
#  4 fault restore (TF_DS_RECALL_FAULT=restore on rank1): restore refused -> state stale, prompt cold, correct, no crash
#  5 clean restart, 20 min OmniScenario main load (same seed as ABBA) + mem 1 s; S4 DSML, valid, crash/restart
# then p24 stays serving if all pass (verdict.log), else p23 restored.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
TF=$H/TensorFold-p20
OUTD=$H/TensorFold-dsv41-zig/out.p24ack
W=joseyarashio@10.100.184.1
SSH="ssh -o BatchMode=yes"
PY=$H/spark-fastfail-proxy/.venv/bin/python
R0=$H/.cache/dsv41-1214-logs/rank0.sh
R1=$H/.cache/dsv41-1214-logs/rank1.sh
TOP=$B/results/p24ack_stage_$(date +%Y%m%d_%H%M)
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
r1count() { $SSH $W "docker inspect -f '{{.RestartCount}}' dsv41-rank1" < /dev/null; }
r0count() { docker inspect -f '{{.RestartCount}}' dsv41-rank0; }
cp -p "$R0" "$TOP/rank0.sh.p23"; $SSH $W "cat $R1" < /dev/null > "$TOP/rank1.sh.p23"
grep -q out.p23recallfix "$TOP/rank0.sh.p23" && grep -q out.p23recallfix "$TOP/rank1.sh.p23" || { log "ABORT: live scripts not p23"; exit 1; }
sed 's#out.p23recallfix#out.p24ack#' "$TOP/rank0.sh.p23" > "$TOP/rank0.sh.p24"
sed 's#out.p23recallfix#out.p24ack#' "$TOP/rank1.sh.p23" > "$TOP/rank1.sh.p24"
sed 's#^exec #export TF_DS_RECALL_FAULT=load\nexec #' "$TOP/rank1.sh.p24" > "$TOP/rank1.sh.p24.fault_load"
sed 's#^exec #export TF_DS_RECALL_FAULT=restore\nexec #' "$TOP/rank1.sh.p24" > "$TOP/rank1.sh.p24.fault_restore"
put() {  # $1 rank0 script $2 rank1 script
  cp "$1" "$R0"; cat "$2" | $SSH $W "cat > $R1"; cp "$2" "$R1"
  bash -n "$R0" && $SSH $W "bash -n $R1" < /dev/null
}
restart() {  # $1 log
  $H/start-dsv41.sh > "$1" 2>&1 < /dev/null; local rc=$?
  systemctl --user restart spark-fastfail-proxy
  $SSH $W "docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null < /dev/null
  sleep 8; return $rc
}
VERDICT=FAIL
restore_p23() {
  log "FAIL: $1 -> restore p23"
  put "$TOP/rank0.sh.p23" "$TOP/rank1.sh.p23"; restart "$TOP/restore_start.log"
  log "restore live md5 $(live_md5)/$(live_md5_1) (expect 3a2389a5/b510cad7)"; echo "VERDICT FAIL $1" > "$TOP/verdict.log"; exit 1
}
finish() { systemctl --user start spark-dsv41-cluster.timer; log "timer started; live md5 $(live_md5)/$(live_md5_1)"; log "=== runner exit ==="; touch "$TOP/DONE"
  [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1; }
trap finish EXIT
systemctl --user stop spark-dsv41-cluster.timer
log "=== p24-ack stage start; live $(live_md5)/$(live_md5_1); tf $(git -C $TF rev-parse --short HEAD) ==="
# 0 build rank0 during downtime
bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
if [ "${SKIP_BUILD:-0}" = 1 ] && [ -x $OUTD/native/bin/tensorfold-native ]; then
  BRC=0; log "native build skipped (SKIP_BUILD=1, built from $(git -C $TF rev-parse --short HEAD))"
else
docker stop dsv41-rank0 >/dev/null; $SSH $W "docker stop dsv41-rank1 >/dev/null" < /dev/null
sleep 5; log "serving stopped; n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB"
(cd $TF && /usr/bin/time -f "%e s %M KB" systemd-run --user --scope -q -p MemoryMax=8G nice -n 10 zig build native -j1 -Doptimize=fast -Dfatbins=$H/TensorFold-dsv41-zig/fatbins.x3gm -p $OUTD) > "$TOP/build_native.log" 2>&1
BRC=$?; log "native build rc=$BRC ($(tail -1 $TOP/build_native.log))"
fi
[ $BRC = 0 ] && [ -x $OUTD/native/bin/tensorfold-native ] || restore_p23 "native build"
E0=$(md5sum $OUTD/native/bin/tensorfold-native | cut -c1-8); E1=$(md5sum $OUTD/bin/tf-dsv41-lanes | cut -c1-8)
$SSH $W "mkdir -p $OUTD/bin" < /dev/null; scp -q $OUTD/bin/tf-dsv41-lanes $W:$OUTD/bin/ || restore_p23 "scp lanes"
[ "$($SSH $W "md5sum $OUTD/bin/tf-dsv41-lanes" < /dev/null | cut -c1-8)" = "$E1" ] || restore_p23 "node2 lanes md5"
log "built rank0 $E0 rank1 $E1"
# 1 p24 up
up() {  # $1 tag $2 rank1 script
  put "$TOP/rank0.sh.p24" "$2" || restore_p23 "[$1] put"
  restart "$TOP/start_$1.log" || restore_p23 "[$1] start failed"
  local m=$(live_md5) m1=$(live_md5_1)
  log "[$1] live md5 $m/$m1 (expect $E0/$E1); rank0 restarts $(r0count), rank1 $(r1count)"
  [ "$m" = "$E0" ] && [ "$m1" = "$E1" ] || restore_p23 "[$1] md5 mismatch"
}
# 2 repro x3: each right after a restart (its precondition: an empty RAM cache, B read back from disk)
for i in 1 2 3; do
  up "base$i" "$TOP/rank1.sh.p24"
  "$PY" repro_recall_clobber.py > "$TOP/repro_$i.log" 2>&1; rc=$?
  log "repro $i rc=$rc ($(tail -1 $TOP/repro_$i.log))"
  [ $rc = 0 ] || restore_p23 "repro $i rc=$rc"
done
# 3/4 faults: a recalled prompt must come back correct (cold), both ranks alive
fault() {  # $1 load|restore
  up "fault_$1" "$TOP/rank1.sh.p24.fault_$1"
  $SSH $W "docker logs dsv41-rank1 2>&1 | grep -c recall_fault" < /dev/null | tee -a "$TOP/runner.log"
  "$PY" repro_recall_clobber.py > "$TOP/fault_$1.log" 2>&1; local rc=$?
  log "[fault_$1] repro rc=$rc ($(tail -1 $TOP/fault_$1.log))"
  $SSH $W "docker logs dsv41-rank1 2>&1 | grep -o 'follow_refused[^}]*' | sort | uniq -c" < /dev/null > "$TOP/fault_$1.rank1_refused.txt"
  docker logs dsv41-rank0 2>&1 | grep -E "could not (read back|restore)|from disk|forgotten" > "$TOP/fault_$1.rank0.txt"
  log "[fault_$1] rank1 refused: $(tr '\n' ' ' < $TOP/fault_$1.rank1_refused.txt); rank0: $(grep -c 'could not' $TOP/fault_$1.rank0.txt) fail-closed lines, $(grep -c 'from disk' $TOP/fault_$1.rank0.txt) recalls"
  # pass: rank1 refused at least once, rank0 logged fail-closed, both alive (health ok, restart counts 0), B answer correct
  local hb=$(curl -s -m 5 localhost:8888/health | grep -c '"status": "ok"')
  local okB=$(python3 -c "
import json,re,sys;t=open('$TOP/fault_$1.log').read();j=json.loads(t[:t.rindex('}')+1]);print(int(j['5_B_warm'][1]==j['truth_B'] and j['3_B'][1]==j['truth_B'] and j['4_A_warm'][1]==j['truth_A']))" 2>/dev/null)
  log "[fault_$1] health $hb, answers correct $okB, restarts rank0 $(r0count) rank1 $(r1count)"
  [ -s "$TOP/fault_$1.rank1_refused.txt" ] && [ "$(grep -c 'could not' $TOP/fault_$1.rank0.txt)" -ge 1 ] && [ "$hb" = 1 ] && [ "$okB" = 1 ] && [ "$(r0count)" = 0 ] && [ "$(r1count)" = 0 ] || restore_p23 "fault $1"
}
fault load
fault restore
# 5 main load 20 min on a clean p24
up main "$TOP/rank1.sh.p24"
sleep 180
S=$(date -u +%Y-%m-%dT%H:%M:%S)
"$PY" mem_sampler.py "$TOP/main/mem" 3000 1 > "$TOP/mem_sampler.log" 2>&1 & MS=$!
SCN_MAIN_ONLY=1 SCN_ML_MIN=20 SCN_SEED=20261220 SCN_MODEL=current IMPRINT_DIR=$H/.cache/dsv41-nvme-imprint-1214 NEEDLE_WAIT=240 \
  "$PY" run_omni_scenario_1h.py "$TOP/main/scenario" > "$TOP/main_scenario.log" 2>&1
log "[main] scenario rc=$? ($(tail -n 1 $TOP/main_scenario.log | cut -c1-160))"
sleep 60; touch "$TOP/main/mem/STOP"; wait $MS
docker logs --since "$S" dsv41-rank0 > "$TOP/main/rank0.log" 2>&1
$SSH $W "docker logs --since $S dsv41-rank1 2>&1" < /dev/null > "$TOP/main/rank1.log"
python3 - "$TOP" > "$TOP/main_check.log" 2>&1 <<'PY'
import json, sys, os
top = sys.argv[1]; d = top + "/main"
ev = [json.loads(l) for l in open(d + "/scenario/events.jsonl")]
rows = [json.loads(l) for l in open(d + "/scenario/rows.jsonl")]
main = [r for r in rows if r.get("scenario", "").startswith("S")]
s4 = [r for r in main if r["scenario"] == "S4" and r.get("status") == 200]
mem = [json.loads(l) for l in open(d + "/mem/mem.jsonl")]
av = [m["n1"]["MemAvailable"] for m in mem]
r0 = open(d + "/rank0.log", errors="replace").read(); r1 = open(d + "/rank1.log", errors="replace").read()
x = {"abort": [e.get("reason") for e in ev if e["kind"] == "ABORT"], "main_valid": [sum(1 for r in main if r.get("valid")), len(main)],
     "s4_dsml": [sum(1 for r in s4 if r.get("dsml_in_content")), len(s4)], "n1_min": round(min(av), 3), "n1_lt30_s": sum(v < 3.0 for v in av),
     "swap_growth": round(mem[-1]["n1"]["SwapUsed"] - mem[0]["n1"]["SwapUsed"], 3), "learned": r0.count("tokens to disk"), "recalled": r0.count("from disk"),
     "fail_closed": r0.count("could not"), "rank1_refused": r1.count("follow_refused"),
     "crash": sum(r0.count(k) + r1.count(k) for k in ("panic", "Segmentation", "reached unreachable", "UnknownSnapshot", "OutOfStep", "PeerDown"))}
print(json.dumps(x))
ok = not x["abort"] and x["s4_dsml"][0] <= 1 and x["crash"] == 0 and x["recalled"] > 0 and x["main_valid"][1] > 0 and x["main_valid"][0] / x["main_valid"][1] >= 0.85
print("MAIN_OK" if ok else "MAIN_FAIL")
PY
log "[main] $(head -1 $TOP/main_check.log); restarts rank0 $(r0count) rank1 $(r1count)"
grep -q MAIN_OK "$TOP/main_check.log" && [ "$(r0count)" = 0 ] && [ "$(r1count)" = 0 ] || restore_p23 "main load"
echo "VERDICT PASS p24-ack serving ($E0/$E1)" > "$TOP/verdict.log"
log "PASS: p24-ack stays serving ($E0/$E1)"
