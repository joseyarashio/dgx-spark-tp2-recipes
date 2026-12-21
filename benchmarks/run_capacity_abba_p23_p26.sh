#!/bin/bash
# Capacity A/B (review R4, Astra 6.3): p23 (out.p23recallfix, no ack) vs p26 (served) in ABBA order p23 p26 p26 p23.
# Same start for every arm: an EMPTY scratch learn dir (DSKV v1 builds cannot read v2 files and the reverse, so the served
# imprint cannot be shared; empty is the only start both can use). S8 fingerprints on in every arm. Restart before each.
# Predeclared (written before the run, committed with this file):
#   metric C = main_load_completed (summary observe), plus valid deliveries excl. 429 and S1 ttft p50 (reported)
#   A/A spread = |p23_1 - p23_2| and |p26_1 - p26_2|; diff = mean(p26) - mean(p23)
#   CAPACITY_COST if diff < 0 and |diff| > max(A/A spread) and |diff| > 5% of mean(p23); NO_BINARY_EFFECT otherwise
#   Correctness in every arm: S8 wrong (cached or cold) and S4 DSML reported per arm (p23 is expected to be clean on S8 too)
# Serving: p26 restored after; scratch dirs deleted.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1
SSH="ssh -o BatchMode=yes"
PY=$H/spark-fastfail-proxy/.venv/bin/python
R0=$H/.cache/dsv41-1214-logs/rank0.sh
R1=$H/.cache/dsv41-1214-logs/rank1.sh
SCR=$H/.cache/dsv41-imprint-scratch-cap
TOP=$B/results/capacity_abba_p23_p26_$(date +%Y%m%d_%H%M)
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
# wait for the edge-case runner if it is still going
while systemctl --user is-active -q recall-edges; do sleep 30; done
cp -p "$R0" "$TOP/rank0.sh.served"; $SSH $W "cat $R1" < /dev/null > "$TOP/rank1.sh.served"
grep -q out.p26 "$TOP/rank0.sh.served" || { log "ABORT: served is not p26"; exit 1; }
for a in p23 p26; do
  o=$([ $a = p23 ] && echo out.p23recallfix || echo out.p26)
  sed "s#out.p26#$o#; s#--learn-dir [^ ]*#--learn-dir $SCR/$a#" "$TOP/rank0.sh.served" > "$TOP/rank0.sh.$a"
  sed "s#out.p26#$o#" "$TOP/rank1.sh.served" > "$TOP/rank1.sh.$a"
done
cp "$TOP/rank0.sh.served" "$TOP/rank0.sh.back"; cp "$TOP/rank1.sh.served" "$TOP/rank1.sh.back"
put() { cp "$TOP/rank0.sh.$1" "$R0"; cat "$TOP/rank1.sh.$1" | $SSH $W "cat > $R1"; cp "$TOP/rank1.sh.$1" "$R1"; bash -n "$R0" && $SSH $W "bash -n $R1" < /dev/null; }
restart() {
  $H/start-dsv41.sh > "$1" 2>&1 < /dev/null; local rc=$?
  systemctl --user restart spark-fastfail-proxy
  $SSH $W "docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null < /dev/null
  sleep 8; return $rc
}
wipe() { sudo -n rm -rf "$SCR"
         $SSH $W "sudo -n rm -rf $SCR" < /dev/null; }
finish() {
  log "restore p26"; put back; restart "$TOP/final_start.log"; log "final live $(live_md5)/$(live_md5_1) (expect 2534a882/79a3e243)"
  wipe; log "scratch dirs removed"
  systemctl --user start spark-dsv41-cluster.timer; log "=== runner exit ==="; touch "$TOP/DONE"
  [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1; }
trap finish EXIT
systemctl --user stop spark-dsv41-cluster.timer
log "=== capacity ABBA p23/p26 start ==="
n=0
for a in p23 p26 p26 p23; do
  n=$((n+1)); tag=r${n}_$a
  wipe; mkdir -p $SCR/$a; $SSH $W "mkdir -p $SCR/$a" < /dev/null
  put $a || exit 1
  bash $H/.cache/round2-profile/quiet.sh > /dev/null
  restart "$TOP/start_$tag.log" || { log "[$tag] start failed"; exit 1; }
  log "[$tag] live $(live_md5)/$(live_md5_1)"; sleep 120
  mkdir -p "$TOP/$tag"
  SCN_FP=1 SCN_MAIN_ONLY=1 SCN_ML_MIN=20 SCN_SEED=20261224 SCN_MODEL=current IMPRINT_DIR=$SCR/$a NEEDLE_WAIT=240 \
    "$PY" run_omni_scenario_1h.py "$TOP/$tag/scenario" > "$TOP/$tag/scenario.log" 2>&1
  log "[$tag] scenario rc=$? ($(tail -n 1 $TOP/$tag/scenario.log | cut -c1-120))"
done
python3 - "$TOP" > "$TOP/verdict.json" <<'PY'
import json, sys, glob, os
t = sys.argv[1]; arms = {}
for d in sorted(glob.glob(t + "/r*_p2*")):
    tag = os.path.basename(d); s = json.load(open(d + "/scenario/summary.json")); g = s["gates"]; o = s["observe"]; sc = s["scenarios"]
    rows = [json.loads(l) for l in open(d + "/scenario/rows.jsonl")]
    s8 = [r for r in rows if r.get("scenario") == "S8" and r.get("status") == 200]
    s4 = [r for r in rows if r.get("scenario") == "S4" and r.get("status") == 200 and (r.get("content") or "").strip()]
    arms[tag] = {"completed": o.get("main_load_completed"), "valid_excl_429": g.get("main_valid_delivery_excl_429"),
                 "S1_ttft_p50": sc.get("S1", {}).get("ttft_p50"), "S8_wrong": sum(1 for r in s8 if not r.get("fp_ok")), "S8_n": len(s8),
                 "S8_cached": sum(1 for r in s8 if r.get("fp_cached")), "S4_dsml": [sum(1 for r in s4 if r.get("dsml_in_content")), len(s4)], "abort": g.get("abort")}
c = lambda a: [v["completed"] for k, v in sorted(arms.items()) if k.endswith(a)]
p23, p26 = c("p23"), c("p26")
out = {"arms": arms}
if len(p23) == 2 and len(p26) == 2 and None not in p23 + p26:
    aa = max(abs(p23[0] - p23[1]), abs(p26[0] - p26[1])); diff = sum(p26) / 2 - sum(p23) / 2
    cost = diff < 0 and abs(diff) > aa and abs(diff) > 0.05 * sum(p23) / 2
    out.update({"p23": p23, "p26": p26, "aa_spread": aa, "diff_p26_minus_p23": diff, "verdict": "CAPACITY_COST" if cost else "NO_BINARY_EFFECT"})
else:
    out["verdict"] = "INCOMPLETE"
print(json.dumps(out))
PY
log "$(cat $TOP/verdict.json)"
