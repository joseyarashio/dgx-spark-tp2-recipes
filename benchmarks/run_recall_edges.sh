#!/bin/bash
# Review R2 edge cases (Astra 6.3 / Fable 5.2) on the served candidate with TF_DS_RECALL_VERIFY on rank 1, plus the
# positive control (p25-ablate base0) for the shared case. For each case: seed (learn P 14K, Q 26K) -> restart ->
# case. Predeclared: EDGES_OK if every fingerprint answer is right in every case on the candidate (cold and warm),
# no restore_verify differs, no restart; the base0 control must show >= 1 wrong answer in some case (else the cases
# are reported as not sensitive). Serving restored to the candidate after.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1
SSH="ssh -o BatchMode=yes"
PY=$H/spark-fastfail-proxy/.venv/bin/python
R0=$H/.cache/dsv41-1214-logs/rank0.sh
R1=$H/.cache/dsv41-1214-logs/rank1.sh
TOP=$B/results/recall_edges_$(date +%Y%m%d_%H%M)
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
rc0() { docker inspect -f '{{.RestartCount}}' dsv41-rank0; }
rc1() { $SSH $W "docker inspect -f '{{.RestartCount}}' dsv41-rank1" < /dev/null; }
cp -p "$R0" "$TOP/rank0.sh.served"; $SSH $W "cat $R1" < /dev/null > "$TOP/rank1.sh.served"
OUTD=$(grep -o 'out\.[a-z0-9]*' "$TOP/rank0.sh.served" | head -1)
sed 's#^exec #export TF_DS_RECALL_VERIFY=1\nexec #' "$TOP/rank1.sh.served" > "$TOP/rank1.sh.cand"
grep -q -- "--learn-dir" "$TOP/rank0.sh.served" || { echo "no --learn-dir in rank0.sh"; exit 1; }; cp "$TOP/rank0.sh.served" "$TOP/rank0.sh.cand"
mkdir -p $H/.cache/dsv41-imprint-scratch-ablate
sed "s#$OUTD#out.p25ablate#; s#--learn-dir [^ ]*#--learn-dir $H/.cache/dsv41-imprint-scratch-ablate#; s#^exec #export TF_DS_RECALL_ABLATE=base0\nexec #" "$TOP/rank0.sh.served" > "$TOP/rank0.sh.base0"
sed "s#$OUTD#out.p25ablate#; s#^exec #export TF_DS_RECALL_ABLATE=base0\nexec #" "$TOP/rank1.sh.served" > "$TOP/rank1.sh.base0"
put() { cp "$TOP/rank0.sh.$1" "$R0"; cat "$TOP/rank1.sh.$1" | $SSH $W "cat > $R1"; cp "$TOP/rank1.sh.$1" "$R1"; bash -n "$R0" && $SSH $W "bash -n $R1" < /dev/null; }
restart() {
  $H/start-dsv41.sh > "$1" 2>&1 < /dev/null; local rc=$?
  systemctl --user restart spark-fastfail-proxy
  $SSH $W "docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null < /dev/null
  sleep 8; return $rc
}
finish() {
  log "restore served ($OUTD)"; put served; restart "$TOP/final_start.log"
  log "final live md5 $(live_md5)/$(live_md5_1)"
  systemctl --user start spark-dsv41-cluster.timer; log "=== runner exit ==="; touch "$TOP/DONE"
  [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1; }
trap finish EXIT
systemctl --user stop spark-dsv41-cluster.timer
log "=== recall edge cases start; served $OUTD live $(live_md5)/$(live_md5_1) ==="
for arm in cand base0; do
  put $arm || exit 1
  for case in shared two_recalls live_writer cutin pool_pressure; do
    [ $arm = base0 ] && [ $case != shared ] && [ $case != two_recalls ] && continue
    bash $H/.cache/round2-profile/quiet.sh > /dev/null
    restart "$TOP/start_${arm}_${case}_s.log" || exit 1
    "$PY" repro_recall_edges.py seed "$TOP/${arm}_$case.json" > "$TOP/${arm}_${case}_seed.log" 2>&1 || { log "[$arm $case] seed failed"; continue; }
    restart "$TOP/start_${arm}_${case}_c.log" || exit 1
    b0=$(rc0); b1=$(rc1); S=$(date -u +%Y-%m-%dT%H:%M:%S)
    "$PY" repro_recall_edges.py $case "$TOP/${arm}_$case.json" > "$TOP/${arm}_${case}.log" 2>&1; rc=$?
    $SSH $W "docker logs --since $S dsv41-rank1 2>&1 | grep restore_verify" < /dev/null > "$TOP/${arm}_${case}_verify.txt"
    log "[$arm $case] rc=$rc $(tail -1 $TOP/${arm}_${case}.log); verify differ $(grep -c '"same": false' $TOP/${arm}_${case}_verify.txt)/$(grep -c restore_verify $TOP/${arm}_${case}_verify.txt); restarts $(rc0)/$(rc1) (before $b0/$b1)"
    echo "$arm $case $rc $(grep -c '"same": false' $TOP/${arm}_${case}_verify.txt) $([ "$(rc0)" = "$b0" ] && [ "$(rc1)" = "$b1" ] && echo 0 || echo 1)" >> "$TOP/results.txt"
  done
done
python3 - "$TOP" > "$TOP/verdict.log" <<'PY'
import sys
r = [l.split() for l in open(sys.argv[1] + "/results.txt")]
cand = [x for x in r if x[0] == "cand"]; ctl = [x for x in r if x[0] == "base0"]
for x in r: print(" ".join(x))
ok = all(x[2] == "0" and x[3] == "0" and x[4] == "0" for x in cand) and len(cand) == 5
sens = any(x[2] == "1" for x in ctl)
print("VERDICT", "EDGES_OK" if ok else "EDGES_FAIL", "| control", "SENSITIVE" if sens else "NOT_SENSITIVE")
PY
log "$(tail -1 $TOP/verdict.log)"
