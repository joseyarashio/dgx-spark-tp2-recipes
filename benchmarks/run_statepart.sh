#!/bin/bash
# Review (p24-ack #2) item 2: a test that fails without rank 1's state-part restore. repro_statepart.py: seed (cold B,
# learned to disk) -> restart -> check (cold C fills the slot's own state, then B recalled from disk: greedy 160 tokens
# must equal the cold answer). Arms x N (restart before seed and before check):
#   p24     (served) : must be SAME every time (also proves cold/warm greedy determinism)
#   nostate (p24-ablate + TF_DS_RECALL_ABLATE=nostate: rank 1 skips its state part) : expected DIFFERS
#   base0   (placement undone) : expected DIFFERS (positive control of the test itself)
# Predeclared: STATEPART_NEEDED if p24 SAME N/N and nostate DIFFERS >= 1; STATEPART_UNSEEN if nostate SAME N/N while
# p24 SAME N/N; TEST_NOISY if p24 not SAME N/N.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1
SSH="ssh -o BatchMode=yes"
PY=$H/spark-fastfail-proxy/.venv/bin/python
R0=$H/.cache/dsv41-1214-logs/rank0.sh
R1=$H/.cache/dsv41-1214-logs/rank1.sh
ATT=$B/results/recall_attrib_20261220_2112
N=${N:-3}
TOP=$B/results/statepart_$(date +%Y%m%d_%H%M)
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
for f in p24 nostate base0; do cp "$ATT/rank0.sh.$f" "$TOP/"; cp "$ATT/rank1.sh.$f" "$TOP/"; done
put() { cp "$TOP/rank0.sh.$1" "$R0"; cat "$TOP/rank1.sh.$1" | $SSH $W "cat > $R1"; cp "$TOP/rank1.sh.$1" "$R1"; bash -n "$R0" && $SSH $W "bash -n $R1" < /dev/null; }
restart() {
  $H/start-dsv41.sh > "$1" 2>&1 < /dev/null; local rc=$?
  systemctl --user restart spark-fastfail-proxy
  $SSH $W "docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null < /dev/null
  sleep 8; return $rc
}
finish() {
  log "restore p24"; put p24; restart "$TOP/final_start.log"
  log "final live md5 $(live_md5)/$(live_md5_1) (expect a044c5b4/1693ce9e)"
  systemctl --user start spark-dsv41-cluster.timer; log "=== runner exit ==="; touch "$TOP/DONE"
  [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1; }
trap finish EXIT
systemctl --user stop spark-dsv41-cluster.timer
log "=== state-part test start; N=$N; live $(live_md5)/$(live_md5_1) ==="
for a in p24 nostate base0; do
  put $a || exit 1
  for i in $(seq 1 $N); do
    bash $H/.cache/round2-profile/quiet.sh > /dev/null
    restart "$TOP/start_${a}_${i}s.log" || exit 1
    "$PY" repro_statepart.py seed "$TOP/${a}_$i.json" > "$TOP/${a}_${i}_seed.log" 2>&1; rs=$?
    restart "$TOP/start_${a}_${i}c.log" || exit 1
    "$PY" repro_statepart.py check "$TOP/${a}_$i.json" > "$TOP/${a}_${i}_check.log" 2>&1; rc=$?
    log "[$a $i] live $(live_md5)/$(live_md5_1) seed rc=$rs check rc=$rc $(tail -1 $TOP/${a}_${i}_check.log)"
    echo "$a $i $rs $rc" >> "$TOP/results.txt"
  done
done
python3 - "$TOP" > "$TOP/verdict.log" <<'PY'
import sys, collections
c = collections.defaultdict(collections.Counter)
for l in open(sys.argv[1] + "/results.txt"):
    a, i, rs, rc = l.split()
    c[a]["PRECOND" if rs != "0" or rc == "2" else ("SAME" if rc == "0" else "DIFFERS")] += 1
for a in ("p24", "nostate", "base0"):
    print(a, dict(c[a]))
n = sum(c["p24"].values())
if c["p24"]["SAME"] != n or n == 0:
    print("VERDICT TEST_NOISY (p24 not SAME every time)")
elif c["nostate"]["DIFFERS"] >= 1:
    print("VERDICT STATEPART_NEEDED")
elif c["nostate"]["SAME"] == sum(c["nostate"].values()):
    print("VERDICT STATEPART_UNSEEN (no observable effect in this test)")
else:
    print("VERDICT INCONCLUSIVE")
PY
log "$(tr '\n' ';' < $TOP/verdict.log)"
