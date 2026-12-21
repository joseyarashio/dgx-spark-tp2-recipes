#!/bin/bash
# p25 stage: p23-recallfix HEAD (wire version handshake, ack transport errors -> linkLost, DSKV_VERSION 2 + part sizes,
# partial-restore fault hooks, restore/recall timing, rank1_held at every drop, TF_DS_RECALL_VERIFY) against the gates in
# gates/p25_predeclared_gates.md (committed febab91 before this run). Any hard-gate failure -> restore p24-ack.
# Downtime: one native build per tree (~85 s each, both ranks stopped). Steps:
#  0 builds: p25 (HEAD) and p25-ablate (HEAD + TF_DS_RECALL_ABLATE) -> out.p25, out.p25ablate
#  1 p25 up (wire v2 both ranks); DSKV v1 files now fail their reads and are forgotten (by design)
#  2 G1 repro x3 (restart before each; the first learns shared_22000 again under v2)
#  3 G1 faults: load, restore, restore_late (rank 1), r0restore (rank 0)
#  4 G2 verify: p25 + TF_DS_RECALL_VERIFY (rank 1), repro x2 -> restore_verify same=true; then p25ablate nostate +
#    VERIFY x2 -> expect same=false (sensitivity)
#  5 G1/G3/G4/G5: p25 + VERIFY, 20 min main load S8 on, mem 1 s, ts logs
# p25 stays serving if every hard gate passes.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
TF=$H/TensorFold-p20
O=$H/TensorFold-dsv41-zig
W=joseyarashio@10.100.184.1
SSH="ssh -o BatchMode=yes"
PY=$H/spark-fastfail-proxy/.venv/bin/python
R0=$H/.cache/dsv41-1214-logs/rank0.sh
R1=$H/.cache/dsv41-1214-logs/rank1.sh
TOP=$B/results/p25_stage${MAIN_ONLY:+_main}_$(date +%Y%m%d_%H%M)
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
rc0() { docker inspect -f '{{.RestartCount}}' dsv41-rank0; }
rc1() { $SSH $W "docker inspect -f '{{.RestartCount}}' dsv41-rank1" < /dev/null; }
cp -p "$R0" "$TOP/rank0.sh.p24"; $SSH $W "cat $R1" < /dev/null > "$TOP/rank1.sh.p24"
grep -q out.p24ack "$TOP/rank0.sh.p24" && grep -q out.p24ack "$TOP/rank1.sh.p24" || { log "ABORT: live scripts not p24"; exit 1; }
mk() {  # $1 name $2 outdir $3 rank0 env lines $4 rank1 env lines
  sed "s#out.p24ack#$2#; s#^exec #$3exec #" "$TOP/rank0.sh.p24" > "$TOP/rank0.sh.$1"
  sed "s#out.p24ack#$2#; s#^exec #$4exec #" "$TOP/rank1.sh.p24" > "$TOP/rank1.sh.$1"
}
mk p25 out.p25 "" ""
mk f_load out.p25 "" 'export TF_DS_RECALL_FAULT=load\n'
mk f_restore out.p25 "" 'export TF_DS_RECALL_FAULT=restore\n'
mk f_late out.p25 "" 'export TF_DS_RECALL_FAULT=restore_late\n'
mk f_r0 out.p25 'export TF_DS_RECALL_FAULT=r0restore\n' ""
mk verify out.p25 "" 'export TF_DS_RECALL_VERIFY=1\n'
mk ns_verify out.p25ablate 'export TF_DS_RECALL_ABLATE=nostate\n' 'export TF_DS_RECALL_ABLATE=nostate\nexport TF_DS_RECALL_VERIFY=1\n'
put() { cp "$TOP/rank0.sh.$1" "$R0"; cat "$TOP/rank1.sh.$1" | $SSH $W "cat > $R1"; cp "$TOP/rank1.sh.$1" "$R1"; bash -n "$R0" && $SSH $W "bash -n $R1" < /dev/null; }
restart() {
  $H/start-dsv41.sh > "$1" 2>&1 < /dev/null; local rc=$?
  systemctl --user restart spark-fastfail-proxy
  $SSH $W "docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null < /dev/null
  sleep 8; return $rc
}
PASS=0
fail() { log "HARD GATE FAIL: $1"; echo "FAIL $1" >> "$TOP/gates.txt"; exit 1; }
finish() {
  if [ $PASS = 1 ]; then put p25; restart "$TOP/final_start.log"; log "p25 left serving: $(live_md5)/$(live_md5_1)"
  else log "restore p24"; put p24; restart "$TOP/final_start.log"; log "p24 restored: $(live_md5)/$(live_md5_1) (expect a044c5b4/1693ce9e)"; fi
  systemctl --user start spark-dsv41-cluster.timer; log "=== runner exit ==="; touch "$TOP/DONE"
  [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1; }
trap finish EXIT
systemctl --user stop spark-dsv41-cluster.timer
log "=== p25 stage start; tf $(git -C $TF rev-parse --short p23-recallfix) / ablate $(git -C $TF rev-parse --short p25-ablate); gates $(git -C $H/dgx-spark-tp2-recipes log -1 --format=%h -- benchmarks/gates/p25_predeclared_gates.md) ==="
if [ -z "${MAIN_ONLY:-}" ]; then
# 0 builds (worktrees; lanes first while serving, native in one downtime)
for spec in "p23-recallfix out.p25" "p25-ablate out.p25ablate"; do
  set -- $spec; WT=$H/.cache/tf-wt-$1; rm -rf "$WT"; git -C $TF worktree prune; git -C $TF worktree add -q -f "$WT" "$1" || exit 1
  (cd "$WT" && systemd-run --user --scope -q -p MemoryMax=3G -p MemorySwapMax=1G nice -n 19 zig build tf-dsv41-lanes -j1 -Doptimize=fast -Dfatbins=$O/fatbins.x3gm -p $O/$2) > "$TOP/build_lanes_$2.log" 2>&1 || exit 1
done
bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
docker stop dsv41-rank0 >/dev/null; $SSH $W "docker stop dsv41-rank1 >/dev/null" < /dev/null; sleep 5
log "serving stopped for builds"
for spec in "p23-recallfix out.p25" "p25-ablate out.p25ablate"; do
  set -- $spec; WT=$H/.cache/tf-wt-$1
  (cd "$WT" && /usr/bin/time -f "%e s %M KB" systemd-run --user --scope -q -p MemoryMax=8G nice -n 10 zig build native -j1 -Doptimize=fast -Dfatbins=$O/fatbins.x3gm -p $O/$2) > "$TOP/build_native_$2.log" 2>&1
  log "build $1 -> $2 rc=$? ($(tail -1 $TOP/build_native_$2.log)) md5 $(md5sum $O/$2/native/bin/tensorfold-native | cut -c1-8)/$(md5sum $O/$2/bin/tf-dsv41-lanes | cut -c1-8)"
  [ -x $O/$2/native/bin/tensorfold-native ] || exit 1
  $SSH $W "mkdir -p $O/$2/bin" < /dev/null; scp -q $O/$2/bin/tf-dsv41-lanes $W:$O/$2/bin/ || exit 1
  git -C $TF worktree remove --force "$WT"
done
fi
E0=$(md5sum $O/out.p25/native/bin/tensorfold-native | cut -c1-8); E1=$(md5sum $O/out.p25/bin/tf-dsv41-lanes | cut -c1-8)
up() {  # $1 scripts $2 log tag
  put $1 || exit 1; restart "$TOP/start_$2.log" || fail "[$2] start"
  local m=$(live_md5) m1=$(live_md5_1); log "[$2] live $m/$m1"
}
if [ -z "${MAIN_ONLY:-}" ]; then
# 2 repro x3
for i in 1 2 3; do
  up p25 "repro$i"; [ "$(live_md5)" = "$E0" ] || fail "md5"
  "$PY" repro_recall_clobber.py > "$TOP/repro_$i.log" 2>&1; rc=$?
  log "[repro $i] rc=$rc $(tail -1 $TOP/repro_$i.log)"
  if [ $i = 1 ] && [ $rc = 2 ]; then  # DSKV v2: shared_22000 is learned again on this pass; next restarts recall it
    log "[repro 1] precondition expected after the DSKV version bump (v1 files forgotten); not counted"; continue; fi
  [ $rc = 0 ] || fail "repro $i rc=$rc"
done
grep -h "SnapshotRead\|forgotten" $TOP/start_*.log > /dev/null 2>&1
# 3 faults
for f in f_load f_restore f_late f_r0; do
  up $f $f; b0=$(rc0); b1=$(rc1)
  S=$(date -u +%Y-%m-%dT%H:%M:%S)
  "$PY" repro_recall_clobber.py > "$TOP/$f.log" 2>&1; rc=$?
  fc=$(docker logs --since $S dsv41-rank0 2>&1 | grep -cE "could not (read back|restore)|restoring a kept state.*failed")
  ok=$(python3 -c "
import json;t=open('$TOP/$f.log').read();j=json.loads(t[:t.rindex('}')+1])
print(int(j['3_B'][1]==j['truth_B'] and j['5_B_warm'][1]==j['truth_B'] and j['5_B_warm'][0]>0 and j['4_A_warm'][1]==j['truth_A']))" 2>/dev/null)
  log "[$f] repro rc=$rc, answers ok $ok, fail-closed lines $fc, restarts $(rc0)/$(rc1) (before $b0/$b1)"
  [ "$ok" = 1 ] && [ "$fc" -ge 1 ] && [ "$(rc0)" = "$b0" ] && [ "$(rc1)" = "$b1" ] || fail "fault $f"
done
# 4 G2 verify + sensitivity
for a in verify ns_verify; do
  for i in 1 2; do
    up $a "${a}_$i"; S=$(date -u +%Y-%m-%dT%H:%M:%S)
    "$PY" repro_recall_clobber.py > "$TOP/${a}_$i.log" 2>&1
    $SSH $W "docker logs --since $S dsv41-rank1 2>&1 | grep restore_verify" < /dev/null > "$TOP/${a}_${i}_verify.txt"
    log "[$a $i] repro $(tail -1 $TOP/${a}_$i.log); restore_verify: $(grep -c '"same": true' $TOP/${a}_${i}_verify.txt) same, $(grep -c '"same": false' $TOP/${a}_${i}_verify.txt) differ"
  done
done
vt=$(cat $TOP/verify_*_verify.txt | grep -c '"same": false'); vn=$(cat $TOP/verify_*_verify.txt | grep -c '"same": true')
nf=$(cat $TOP/ns_verify_*_verify.txt | grep -c '"same": false')
[ "$vt" = 0 ] && [ "$vn" -ge 1 ] || fail "G2 p25 restore_verify differ=$vt same=$vn"
if [ "$nf" -ge 1 ]; then echo "G2 PASS (sensitive: nostate differ $nf)" >> "$TOP/gates.txt"; else echo "G2 UNVERIFIED (nostate shows no difference: check blind)" >> "$TOP/gates.txt"; fi
else log "MAIN_ONLY: G1 repro/faults and G2 carried from ${MAIN_ONLY}"; echo "G1 repro/faults + G2 from $MAIN_ONLY" >> "$TOP/gates.txt"; fi
# 5 main load 20 min on p25 + VERIFY
up verify main; sleep 120
systemd-run --user --unit=follow-logs-p25 --collect bash $B/follow_rank_logs.sh "$TOP" >/dev/null
mkdir -p "$TOP/main"
"$PY" mem_sampler.py "$TOP/main/mem" 3000 1 > "$TOP/mem_sampler.log" 2>&1 & MS=$!
S=$(date -u +%Y-%m-%dT%H:%M:%S); m0=$(rc0); m1=$(rc1)
SCN_FP=1 SCN_MAIN_ONLY=1 SCN_ML_MIN=20 SCN_SEED=20261221 SCN_MODEL=current IMPRINT_DIR=$H/.cache/dsv41-nvme-imprint-1214 NEEDLE_WAIT=240 \
  "$PY" run_omni_scenario_1h.py "$TOP/main/scenario" > "$TOP/main_scenario.log" 2>&1
log "[main] scenario rc=$? ($(tail -n 1 $TOP/main_scenario.log | cut -c1-140))"
sleep 60; touch "$TOP/main/mem/STOP"; wait $MS
docker logs --since $S dsv41-rank0 > "$TOP/main/rank0.log" 2>&1
$SSH $W "docker logs --since $S dsv41-rank1 2>&1" < /dev/null > "$TOP/main/rank1.log"
python3 - "$TOP" > "$TOP/main_gates.json" <<'PY'
import json, re, sys, bisect
from datetime import datetime, timezone
t = sys.argv[1]; d = t + "/main"
rows = [json.loads(l) for l in open(d + "/scenario/rows.jsonl")]
ev = [json.loads(l) for l in open(d + "/scenario/events.jsonl")]
s8 = [r for r in rows if r.get("scenario") == "S8" and r.get("status") == 200]
s4 = [r for r in rows if r.get("scenario") == "S4" and r.get("status") == 200 and (r.get("content") or "").strip()]
r1 = open(d + "/rank1.log", errors="replace").read()
ver = [json.loads(m)["restore_verify"] for m in re.findall(r'\{"restore_verify": \{[^}]*\}\}', r1)]
def ts(s): return datetime.fromisoformat(s[:26]).replace(tzinfo=timezone.utc).timestamp()
r0c = []
for l in open(t + "/ts_rank0.log", errors="replace"):
    m = re.match(r"(\S+)Z .*prompt cache: \d+ tokens, resumed at \d+, kept \d+; (\d+) states", l)
    if m: r0c.append((ts(m.group(1)), int(m.group(2))))
held = []
for l in open(t + "/ts_rank1.log", errors="replace"):
    m = re.match(r'(\S+)Z (\{"rank1_held.*)', l)
    if m: held.append((ts(m.group(1)), json.loads(m.group(2))["rank1_held"]))
bursts, cur = [], []
for x, h in held:  # G3 amended (gates file): drop bursts, end of burst <= rank 0's next state count
    if cur and x - cur[-1][0] >= 0.5: bursts.append(cur); cur = []
    cur.append((x, h))
if cur: bursts.append(cur)
viol = []
for b in bursts:
    x, h = b[-1]
    nxt = [c for tt, c in r0c if tt >= x - 0.5][:1]
    if nxt and h["kept"] > nxt[0]: viol.append((round(x), h["kept"], nxt[0]))
if held and r0c and held[-1][1]["kept"] > r0c[-1][1] and r0c[-1][0] > held[-1][0]: viol.append(("last", held[-1][1]["kept"], r0c[-1][1]))
mem = [json.loads(l) for l in open(d + "/mem/mem.jsonl")]
av = [m["n1"]["MemAvailable"] for m in mem]
out = {"abort": [e.get("reason") for e in ev if e["kind"] == "ABORT"],
       "s8": {"n": len(s8), "wrong_cached": sum(1 for r in s8 if r.get("fp_cached") and not r.get("fp_ok")), "n_cached": sum(1 for r in s8 if r.get("fp_cached")),
              "wrong_cold": sum(1 for r in s8 if not r.get("fp_cached") and not r.get("fp_ok"))},
       "s4_dsml_valid": [sum(1 for r in s4 if r.get("dsml_in_content")), len(s4)],
       "verify": {"n": len(ver), "differ": sum(1 for v in ver if not v["same"])},
       "held": {"n": len(held), "violations": viol[:10], "last_staged": held[-1][1]["staged"] if held else None},
       "mem": {"n1_min": round(min(av), 3), "s_lt30": sum(v < 3.0 for v in av), "swap_growth_mib": round(1024 * (mem[-1]["n1"]["SwapUsed"] - mem[0]["n1"]["SwapUsed"]), 1)},
       "recalls": len(re.findall(r"from disk", open(d + "/rank0.log", errors="replace").read()))}
hard = not out["abort"] and out["s8"]["wrong_cached"] == 0 and out["s8"]["wrong_cold"] == 0 and out["s4_dsml_valid"][0] == 0 \
       and out["verify"]["differ"] == 0 and not out["held"]["violations"] and out["held"]["last_staged"] in (0, None)
out["hard_ok"] = hard
print(json.dumps(out))
PY
log "[main] $(cat $TOP/main_gates.json); restarts $(rc0)/$(rc1) (before $m0/$m1)"
python3 -c "import json,sys;sys.exit(0 if json.load(open('$TOP/main_gates.json'))['hard_ok'] else 1)" && [ "$(rc0)" = "$m0" ] && [ "$(rc1)" = "$m1" ] || fail "main load gates"
echo "G1 G3 PASS" >> "$TOP/gates.txt"
PASS=1
log "ALL HARD GATES PASS: p25 ($E0/$E1) stays serving"
