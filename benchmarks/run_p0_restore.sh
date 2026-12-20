#!/bin/bash
# Review item 5: does a restore of a recalled state (rank 1 imports its rows inside snap_restore since the fix) hold up
# P0 probes? Build rank0 + rank1 at HEAD (694a2c416a: adds a log-only line per restore: rank0 us, follower wait us) in
# a downtime, run it 20 min main load (seed 20261220, S8 on), docker -t logs on both ranks, then:
#  - restore time by kind (recalled / copied / in place): p50, p90, max of rank0 and follower wait
#  - P0 TTFT near a recalled restore (within W s) vs not (p0_recall_analysis.py, by restore lines)
# Predeclared: P0_OK if the follower wait of recalled restores has p90 < 1 s (one P0 TTFT p50 order) AND P0 TTFT p50
# near recalled restores is within the run's own no-recall p90. Serving restored to p24-ack (a044c5b4/1693ce9e) after.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
TF=$H/TensorFold-p20
O=$H/TensorFold-dsv41-zig
OUTD=$O/out.p24rt
W=joseyarashio@10.100.184.1
SSH="ssh -o BatchMode=yes"
PY=$H/spark-fastfail-proxy/.venv/bin/python
R0=$H/.cache/dsv41-1214-logs/rank0.sh
R1=$H/.cache/dsv41-1214-logs/rank1.sh
TOP=$B/results/p0_restore_$(date +%Y%m%d_%H%M)
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
cp -p "$R0" "$TOP/rank0.sh.p24served"; $SSH $W "cat $R1" < /dev/null > "$TOP/rank1.sh.p24served"
grep -q out.p24ack "$TOP/rank0.sh.p24served" && grep -q out.p24ack "$TOP/rank1.sh.p24served" || { log "ABORT: live scripts not p24"; exit 1; }
sed 's#out.p24ack#out.p24rt#' "$TOP/rank0.sh.p24served" > "$TOP/rank0.sh.rt"
sed 's#out.p24ack#out.p24rt#' "$TOP/rank1.sh.p24served" > "$TOP/rank1.sh.rt"
put() { cp "$TOP/rank0.sh.$1" "$R0"; cat "$TOP/rank1.sh.$1" | $SSH $W "cat > $R1"; cp "$TOP/rank1.sh.$1" "$R1"; bash -n "$R0" && $SSH $W "bash -n $R1" < /dev/null; }
restart() {
  $H/start-dsv41.sh > "$1" 2>&1 < /dev/null; local rc=$?
  systemctl --user restart spark-fastfail-proxy
  $SSH $W "docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null < /dev/null
  sleep 8; return $rc
}
finish() {
  log "restore served p24"; put p24served; restart "$TOP/final_start.log"
  log "final live md5 $(live_md5)/$(live_md5_1) (expect a044c5b4/1693ce9e)"
  systemctl --user start spark-dsv41-cluster.timer; log "=== runner exit ==="; touch "$TOP/DONE"
  [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1; }
trap finish EXIT
systemctl --user stop spark-dsv41-cluster.timer
log "=== P0 / restore time start; live $(live_md5)/$(live_md5_1); tf $(git -C $TF rev-parse --short HEAD) ==="
bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
(cd $TF && systemd-run --user --scope -q -p MemoryMax=3G -p MemorySwapMax=1G nice -n 19 zig build tf-dsv41-lanes -j1 -Doptimize=fast -Dfatbins=$O/fatbins.x3gm -p $OUTD) > "$TOP/build_lanes.log" 2>&1 || exit 1
docker stop dsv41-rank0 >/dev/null; $SSH $W "docker stop dsv41-rank1 >/dev/null" < /dev/null; sleep 5
log "serving stopped for the native build"
(cd $TF && /usr/bin/time -f "%e s %M KB" systemd-run --user --scope -q -p MemoryMax=8G nice -n 10 zig build native -j1 -Doptimize=fast -Dfatbins=$O/fatbins.x3gm -p $OUTD) > "$TOP/build_native.log" 2>&1
log "native build rc=$? ($(tail -1 $TOP/build_native.log))"
[ -x $OUTD/native/bin/tensorfold-native ] || exit 1
E0=$(md5sum $OUTD/native/bin/tensorfold-native | cut -c1-8); E1=$(md5sum $OUTD/bin/tf-dsv41-lanes | cut -c1-8)
$SSH $W "mkdir -p $OUTD/bin" < /dev/null; scp -q $OUTD/bin/tf-dsv41-lanes $W:$OUTD/bin/ || exit 1
put rt || exit 1; restart "$TOP/start.log" || exit 1
log "live $(live_md5)/$(live_md5_1) (expect $E0/$E1)"
[ "$(live_md5)" = "$E0" ] && [ "$(live_md5_1)" = "$E1" ] || exit 1
systemd-run --user --unit=follow-logs-p0 --collect bash $B/follow_rank_logs.sh "$TOP" >/dev/null
sleep 180
mkdir -p "$TOP/r1_p24rt"
"$PY" mem_sampler.py "$TOP/r1_p24rt/mem" 3000 1 > "$TOP/mem_sampler.log" 2>&1 & MS=$!
SCN_FP=1 SCN_MAIN_ONLY=1 SCN_ML_MIN=20 SCN_SEED=20261220 SCN_MODEL=current IMPRINT_DIR=$H/.cache/dsv41-nvme-imprint-1214 NEEDLE_WAIT=240 \
  "$PY" run_omni_scenario_1h.py "$TOP/r1_p24rt/scenario" > "$TOP/scenario.log" 2>&1
log "scenario rc=$? ($(tail -n 1 $TOP/scenario.log | cut -c1-140))"
sleep 30; touch "$TOP/r1_p24rt/mem/STOP"; wait $MS
cp "$TOP/ts_rank0.log" "$TOP/ts_rank0.snapshot.log"
python3 - "$TOP" > "$TOP/restore_times.json" <<'PY'
import json, re, statistics, sys
top = sys.argv[1]
by = {}
for l in open(top + "/ts_rank0.log", errors="replace"):
    m = re.search(r"restore (\d+) tokens \((\w+(?: \w+)?)\) rank0 (\d+) us, follower wait (\d+) us", l)
    if m:
        by.setdefault(m.group(2), []).append((int(m.group(1)), int(m.group(3)), int(m.group(4))))
def q(v):
    v = sorted(v); return {"n": len(v), "p50": v[len(v) // 2], "p90": v[min(len(v) - 1, int(len(v) * 0.9))], "max": v[-1]} if v else None
print(json.dumps({k: {"rank0_us": q([x[1] for x in v]), "follower_wait_us": q([x[2] for x in v]), "tokens_max": max(x[0] for x in v)} for k, v in by.items()}))
PY
log "restore times: $(cat $TOP/restore_times.json)"
"$PY" p0_recall_analysis.py "$TOP" 10 > "$TOP/p0_near_recall.log" 2>&1
log "P0: $(cat $TOP/p0_near_recall.log)"
python3 - "$TOP" > "$TOP/verdict.log" <<'PY'
import json, sys
t = sys.argv[1]
rt = json.load(open(t + "/restore_times.json")).get("recalled") or {}
p0 = json.loads(open(t + "/p0_near_recall.log").read().splitlines()[0])
fw = (rt.get("follower_wait_us") or {}).get("p90")
near, far = p0.get("p0_near_recall"), p0.get("p0_no_recall")
ok1 = fw is not None and fw < 1_000_000
ok2 = near is None or (far is not None and near["p50"] <= far["p90"])
print(f"recalled restores {rt.get('follower_wait_us')} ; P0 near {near} vs no-recall {far}")
print("P0_OK" if ok1 and ok2 else f"P0_CHECK restore_wait_ok={ok1} p0_ok={ok2}")
PY
log "verdict: $(tr '\n' ';' < $TOP/verdict.log)"
