#!/bin/bash
# Review item 3: a direct contamination gate. S8 (run_omni_scenario_1h.py) asks each request a question whose answer is
# only in its own corpus (fp_ok). Arms, each after a restart, 20 min main load, same seed (SCN_FP=1):
#   ctl_base0 : p24-ablate + TF_DS_RECALL_ABLATE=base0 (the bug back) -> positive control: the gate must see failures
#   p24       : served p24-ack -> the gate must see 0 failures on warm/recalled requests
# Predeclared: GATE_VALID if ctl_base0 has >= 1 S8 failure (or S4 DSML) ; P24_CLEAN if p24 S8 failures == 0.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1
SSH="ssh -o BatchMode=yes"
PY=$H/spark-fastfail-proxy/.venv/bin/python
R0=$H/.cache/dsv41-1214-logs/rank0.sh
R1=$H/.cache/dsv41-1214-logs/rank1.sh
ATT=${ATT:-$B/results/recall_attrib_20261220_2112}
TOP=$B/results/fp_gate_$(date +%Y%m%d_%H%M)
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
for f in rank0.sh.p24 rank1.sh.p24 rank0.sh.base0 rank1.sh.base0; do cp "$ATT/$f" "$TOP/$f" || exit 1; done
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
log "=== fp gate start; live $(live_md5)/$(live_md5_1) ==="
arm() {  # $1 tag $2 scripts
  local T=$1 OUT=$TOP/$1; mkdir -p "$OUT"
  bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
  put $2 || exit 1; restart "$OUT/start.log" || { log "[$T] start failed"; return; }
  log "[$T] live $(live_md5)/$(live_md5_1)"
  sleep 120
  local S=$(date -u +%Y-%m-%dT%H:%M:%S)
  SCN_FP=1 SCN_MAIN_ONLY=1 SCN_ML_MIN=20 SCN_SEED=20261221 SCN_MODEL=current IMPRINT_DIR=$H/.cache/dsv41-nvme-imprint-1214 NEEDLE_WAIT=240 \
    "$PY" run_omni_scenario_1h.py "$OUT/scenario" > "$OUT/scenario.log" 2>&1
  log "[$T] scenario rc=$? ($(tail -n 1 $OUT/scenario.log | cut -c1-140))"
  docker logs --since "$S" dsv41-rank0 > "$OUT/rank0.log" 2>&1
  python3 - "$OUT" > "$OUT/check.json" <<'PY'
import json, sys, collections
d = sys.argv[1]
rows = [json.loads(l) for l in open(d + "/scenario/rows.jsonl")]
s8 = [r for r in rows if r.get("scenario") == "S8" and r.get("status") == 200]
s4 = [r for r in rows if r.get("scenario") == "S4" and r.get("status") == 200]
lg = open(d + "/rank0.log", errors="replace").read()
by = collections.Counter((r["tag"], "warm" if r.get("fp_cached") else "cold", "ok" if r.get("fp_ok") else "FAIL") for r in s8)
fails = [{k: r.get(k) for k in ("tag", "fp_name", "fp_k", "fp_truth", "fp_got", "fp_cached", "t_end")} for r in s8 if not r.get("fp_ok")]
ev = [json.loads(l) for l in open(d + "/scenario/events.jsonl")]
print(json.dumps({"s8_n": len(s8), "s8_fail": len(fails), "by": {"|".join(k): v for k, v in by.items()}, "fails": fails[:20],
                  "s4_dsml": [sum(1 for r in s4 if r.get("dsml_in_content")), len(s4)], "recalled": lg.count("from disk"),
                  "learned": lg.count("tokens to disk"), "abort": [e.get("reason") for e in ev if e["kind"] == "ABORT"]}))
PY
  log "[$T] $(python3 -c "import json;j=json.load(open('$OUT/check.json'));print({k:j[k] for k in ('s8_n','s8_fail','by','s4_dsml','recalled','learned','abort')})")"
}
arm ctl_base0 base0
arm p24 p24
python3 - "$TOP" > "$TOP/verdict.log" <<'PY'
import json, sys
t = sys.argv[1]
c = json.load(open(t + "/ctl_base0/check.json")); p = json.load(open(t + "/p24/check.json"))
gate = c["s8_fail"] >= 1 or c["s4_dsml"][0] >= 1
print("GATE_VALID" if gate else "GATE_BLIND (positive control saw no contamination: the gate cannot certify p24)")
print("P24_CLEAN" if p["s8_fail"] == 0 and p["s4_dsml"][0] == 0 else f"P24_DIRTY s8_fail={p['s8_fail']} s4_dsml={p['s4_dsml']}")
PY
log "verdict: $(tr '\n' ';' < $TOP/verdict.log)"
