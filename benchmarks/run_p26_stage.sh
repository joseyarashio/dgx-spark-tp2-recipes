#!/bin/bash
# p26-ownlog stage (gates/p25_predeclared_gates.md amendment 3): p23-recallfix HEAD = p25 + ownership log by id (log only).
# 0 build (one downtime)  1 G1 repro (rc=2 allowance once)  2 G1 faults x4  3 G2 verify x2 (sensitivity carried)
# 4 main load in serving config (no TF_DS_RECALL_* env), S8 on  5 drain probe  6 G3 by id (g3_ids.py, hard) + counts
# (g3_score.py, reported), G4  7 G6 link-loss drill.  All hard gates pass -> p26 stays serving; else p24 restored.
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
TOP=$B/results/p26_stage_$(date +%Y%m%d_%H%M)
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
rc0() { docker inspect -f '{{.RestartCount}}' dsv41-rank0; }
rc1() { $SSH $W "docker inspect -f '{{.RestartCount}}' dsv41-rank1" < /dev/null; }
envs() { echo "r0: $(docker exec dsv41-rank0 sh -c 'tr "\0" "\n" < /proc/$(pgrep -f tensorfold-native | head -1)/environ' 2>/dev/null | grep -c '^TF_DS_RECALL_') r1: $($SSH $W "docker exec dsv41-rank1 sh -c 'tr \"\\0\" \"\\n\" < /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/environ'" < /dev/null 2>/dev/null | grep -c '^TF_DS_RECALL_')"; }
cp -p "$R0" "$TOP/rank0.sh.p24"; $SSH $W "cat $R1" < /dev/null > "$TOP/rank1.sh.p24"
grep -q out.p24ack "$TOP/rank0.sh.p24" && grep -q out.p24ack "$TOP/rank1.sh.p24" || { log "ABORT: live scripts not p24"; exit 1; }
mk() {  # $1 name $2 rank0 env lines $3 rank1 env lines
  sed "s#out.p24ack#out.p26#; s#^exec #$2exec #" "$TOP/rank0.sh.p24" > "$TOP/rank0.sh.$1"
  sed "s#out.p24ack#out.p26#; s#^exec #$3exec #" "$TOP/rank1.sh.p24" > "$TOP/rank1.sh.$1"
}
mk p26 "" ""
mk f_load "" 'export TF_DS_RECALL_FAULT=load\n'
mk f_restore "" 'export TF_DS_RECALL_FAULT=restore\n'
mk f_late "" 'export TF_DS_RECALL_FAULT=restore_late\n'
mk f_r0 'export TF_DS_RECALL_FAULT=r0restore\n' ""
mk verify "" 'export TF_DS_RECALL_VERIFY=1\n'
grep -q TF_DS_RECALL "$TOP/rank0.sh.p26" "$TOP/rank1.sh.p26" && { log "ABORT: p26 scripts carry test env"; exit 1; }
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
  touch "$TOP/DONE"
  if [ $PASS = 1 ]; then log "p26 stays serving: $(live_md5)/$(live_md5_1), env $(envs)"
  else log "restore p24"; put p24; restart "$TOP/final_start.log"; log "p24 restored: $(live_md5)/$(live_md5_1) (expect a044c5b4/1693ce9e)"; fi
  systemctl --user start spark-dsv41-cluster.timer; log "=== runner exit ==="
  [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1; }
trap finish EXIT
systemctl --user stop spark-dsv41-cluster.timer
log "=== p26-ownlog stage; tf $(git -C $TF rev-parse --short p23-recallfix); gates $(git -C $H/dgx-spark-tp2-recipes log -1 --format='%h %ci' -- benchmarks/gates/p25_predeclared_gates.md) ==="
# 0 build
WT=$H/.cache/tf-wt-p26; rm -rf "$WT"; git -C $TF worktree prune; git -C $TF worktree add -q -f "$WT" p23-recallfix || exit 1
(cd "$WT" && systemd-run --user --scope -q -p MemoryMax=3G -p MemorySwapMax=1G nice -n 19 zig build tf-dsv41-lanes -j1 -Doptimize=fast -Dfatbins=$O/fatbins.x3gm -p $O/out.p26) > "$TOP/build_lanes.log" 2>&1 || exit 1
bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
docker stop dsv41-rank0 >/dev/null; $SSH $W "docker stop dsv41-rank1 >/dev/null" < /dev/null; sleep 5
log "serving stopped for build"
(cd "$WT" && /usr/bin/time -f "%e s %M KB" systemd-run --user --scope -q -p MemoryMax=8G nice -n 10 zig build native -j1 -Doptimize=fast -Dfatbins=$O/fatbins.x3gm -p $O/out.p26) > "$TOP/build_native.log" 2>&1
log "build -> out.p26 rc=$? ($(tail -1 $TOP/build_native.log))"
[ -x $O/out.p26/native/bin/tensorfold-native ] || exit 1
$SSH $W "mkdir -p $O/out.p26/bin" < /dev/null; scp -q $O/out.p26/bin/tf-dsv41-lanes $W:$O/out.p26/bin/ || exit 1
git -C $TF worktree remove --force "$WT"
E0=$(md5sum $O/out.p26/native/bin/tensorfold-native | cut -c1-8); E1=$(md5sum $O/out.p26/bin/tf-dsv41-lanes | cut -c1-8)
log "p26 md5 $E0/$E1"
up() { put $1 || exit 1; restart "$TOP/start_$2.log" || fail "[$2] start"; log "[$2] live $(live_md5)/$(live_md5_1)"; [ "$(live_md5)/$(live_md5_1)" = "$E0/$E1" ] || fail "md5 [$2]"; }
# 1 G1 repro
for i in 1 2; do
  up p26 "repro$i"
  "$PY" repro_recall_clobber.py > "$TOP/repro_$i.log" 2>&1; rc=$?
  log "[repro $i] rc=$rc $(tail -1 $TOP/repro_$i.log)"
  [ $rc = 0 ] && break
  [ $rc = 2 ] && [ $i = 1 ] && continue
  fail "G1 repro $i rc=$rc"
done
# 2 G1 faults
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
# 3 G2 verify (sensitivity carried from p25_stage_20261221_1052)
for i in 1 2; do
  up verify "verify_$i"; S=$(date -u +%Y-%m-%dT%H:%M:%S)
  "$PY" repro_recall_clobber.py > "$TOP/verify_$i.log" 2>&1
  $SSH $W "docker logs --since $S dsv41-rank1 2>&1 | grep restore_verify" < /dev/null > "$TOP/verify_${i}_verify.txt"
  log "[verify $i] repro $(tail -1 $TOP/verify_$i.log); restore_verify: $(grep -c '"same": true' $TOP/verify_${i}_verify.txt) same, $(grep -c '"same": false' $TOP/verify_${i}_verify.txt) differ"
done
vt=$(cat $TOP/verify_*_verify.txt | grep -c '"same": false'); vn=$(cat $TOP/verify_*_verify.txt | grep -c '"same": true')
[ "$vt" = 0 ] && [ "$vn" -ge 1 ] || fail "G2 restore_verify differ=$vt same=$vn"
echo "G1 repro+faults PASS; G2 PASS ($vn same, sensitivity carried)" >> "$TOP/gates.txt"
# 4 main load, serving config
up p26 main; [ "$(envs)" = "r0: 0 r1: 0" ] || fail "test env: $(envs)"; sleep 120
systemd-run --user --unit=follow-logs-p26 --collect bash $B/follow_rank_logs.sh "$TOP" >/dev/null; sleep 3
mkdir -p "$TOP/main"
"$PY" mem_sampler.py "$TOP/main/mem" 3000 1 > "$TOP/mem_sampler.log" 2>&1 & MS=$!
S=$(docker inspect -f '{{.State.StartedAt}}' dsv41-rank0 | cut -c1-19); m0=$(rc0); m1=$(rc1)
SCN_FP=1 SCN_MAIN_ONLY=1 SCN_ML_MIN=20 SCN_SEED=20261223 SCN_MODEL=current IMPRINT_DIR=$H/.cache/dsv41-nvme-imprint-1214 NEEDLE_WAIT=240 \
  "$PY" run_omni_scenario_1h.py "$TOP/main/scenario" > "$TOP/main_scenario.log" 2>&1
log "[main] scenario rc=$? ($(tail -n 1 $TOP/main_scenario.log | cut -c1-140))"
sleep 30
LOAD_END=$(date -u +%Y-%m-%dT%H:%M:%S)
# 5 drain probe (long fresh prompt, then short ones, until rank 1 logs a drop; <= 4 rounds)
probe_round() { "$PY" - "$1" >> "$TOP/final_probe.log" 2>&1 <<'PY'
import httpx, time, random, sys
c = httpx.Client(timeout=900)
def ask(n):
    r = random.Random(time.time_ns())
    body = "\n".join(f"line {j}: value {r.randint(0, 10**9)}" for j in range(n))
    o = c.post("http://127.0.0.1:8888/v1/chat/completions", json={"model": "current", "messages": [{"role": "user", "content": f"{body}\nHow many lines? Number only."}],
               "max_tokens": 8, "reasoning_effort": "none", "temperature": 0}).json()
    print(sys.argv[1], n, o["usage"]["prompt_tokens"], flush=True)
ask(11000); time.sleep(2); ask(5); time.sleep(2); ask(5)
PY
}
for p in 1 2 3 4; do
  probe_round $p; sleep 3
  n=$($SSH $W "docker logs --since $LOAD_END dsv41-rank1 2>&1 | grep -c rank1_held" < /dev/null)
  log "[drain probe $p] rank1_held lines since load end: $n"
  [ "${n:-0}" -ge 1 ] && break
done
sleep 20; touch "$TOP/main/mem/STOP"; wait $MS
# whole container lifetime (own lines from the start), timestamped for the scorers
docker logs -t --since $S dsv41-rank0 > "$TOP/main/rank0.log" 2>&1
$SSH $W "docker logs -t --since $S dsv41-rank1 2>&1" < /dev/null > "$TOP/main/rank1.log"
python3 g3_score.py "$TOP" "$LOAD_END" > "$TOP/g3_counts.json"; log "[G3 counts, reported] $(cut -c1-400 $TOP/g3_counts.json)"
python3 g3_ids.py "$TOP" > "$TOP/g3.json"; log "[G3 by id] $(cat $TOP/g3.json)"
python3 - "$TOP" > "$TOP/main_gates.json" <<'PY'
import json, re, sys
t = sys.argv[1]; d = t + "/main"
rows = [json.loads(l) for l in open(d + "/scenario/rows.jsonl")]
ev = [json.loads(l) for l in open(d + "/scenario/events.jsonl")]
s8 = [r for r in rows if r.get("scenario") == "S8" and r.get("status") == 200]
s4 = [r for r in rows if r.get("scenario") == "S4" and r.get("status") == 200 and (r.get("content") or "").strip()]
mem = [json.loads(l) for l in open(d + "/mem/mem.jsonl")]
av = [m["n1"]["MemAvailable"] for m in mem]
lt = [i for i, v in enumerate(av) if v < 3.0]
r0 = open(d + "/rank0.log", errors="replace").read()
g3 = json.load(open(t + "/g3.json"))
out = {"abort": [e.get("reason") for e in ev if e["kind"] == "ABORT"],
       "s8": {"n": len(s8), "n_cached": sum(1 for r in s8 if r.get("fp_cached")), "wrong_cached": sum(1 for r in s8 if r.get("fp_cached") and not r.get("fp_ok")),
              "wrong_cold": sum(1 for r in s8 if not r.get("fp_cached") and not r.get("fp_ok"))},
       "s4_dsml_valid": [sum(1 for r in s4 if r.get("dsml_in_content")), len(s4)],
       "recalls": len(re.findall(r"from disk", r0)), "restores": len(re.findall(r"restore \d+ tokens", r0)),
       "g3": g3["verdict"],
       "mem": {"n1_min": round(min(av), 3), "s_lt30": len(lt), "swap_growth_mib": round(1024 * (mem[-1]["n1"]["SwapUsed"] - mem[0]["n1"]["SwapUsed"]), 1)}}
out["g4"] = "PASS" if out["mem"]["n1_min"] >= 3.0 and out["mem"]["swap_growth_mib"] < 64 else ("CONDITIONAL" if len(lt) <= 3 and out["mem"]["n1_min"] >= 2.8 and out["mem"]["swap_growth_mib"] < 64 else "FAIL")
out["hard_ok"] = (not out["abort"] and out["s8"]["n_cached"] > 0 and out["s8"]["wrong_cached"] == 0 and out["s8"]["wrong_cold"] == 0
                  and out["s4_dsml_valid"][0] == 0 and out["recalls"] > 0 and g3["verdict"] == "PASS")
print(json.dumps(out))
PY
log "[main] $(cat $TOP/main_gates.json); restarts $(rc0)/$(rc1) (before $m0/$m1)"
python3 -c "import json,sys;sys.exit(0 if json.load(open('$TOP/main_gates.json'))['hard_ok'] else 1)" && [ "$(rc0)" = "$m0" ] && [ "$(rc1)" = "$m1" ] || fail "main gates"
echo "main + G3 by id PASS; G4 $(python3 -c "import json;print(json.load(open('$TOP/main_gates.json'))['g4'])")" >> "$TOP/gates.txt"
# 7 G6 link-loss drill
systemctl --user start spark-dsv41-cluster.timer
K=$(date -u +%Y-%m-%dT%H:%M:%S); KT=$(date +%s)
( "$PY" - > "$TOP/g6_inflight.log" 2>&1 <<'PY'
import httpx
try:
    o = httpx.post("http://127.0.0.1:8888/v1/chat/completions", json={"model": "current", "messages": [{"role": "user", "content": "Write a 600-word essay on bridges."}], "max_tokens": 900, "temperature": 0}, timeout=900)
    print(o.status_code, o.text[:200])
except Exception as e:
    print("ERR", repr(e)[:200])
PY
) & sleep 6
$SSH $W "docker kill dsv41-rank1" < /dev/null > /dev/null 2>&1; log "[G6] killed dsv41-rank1 at $K"
ok=0
for s in $(seq 1 60); do
  sleep 10
  if curl -s -m 5 http://127.0.0.1:8888/health | grep -q '"status": "ok"' && [ "$(live_md5_1)" = "$E1" ]; then
    "$PY" repro_recall_clobber.py > "$TOP/g6_repro.log" 2>&1; rc=$?
    [ $rc = 2 ] && { "$PY" repro_recall_clobber.py > "$TOP/g6_repro2.log" 2>&1; rc=$?; }
    [ $rc = 0 ] && { ok=1; break; }
    log "[G6] serving again but repro rc=$rc"; break
  fi
done
wait
log "[G6] recovered=$ok in $(( $(date +%s) - KT )) s; live $(live_md5)/$(live_md5_1); inflight: $(head -c 150 $TOP/g6_inflight.log)"
docker logs --since $K dsv41-rank0 2>&1 | grep -E "lane link|exit|error|panic|NCCL|wire version" | head -20 > "$TOP/g6_rank0_lines.txt"
journalctl --user -u spark-dsv41-cluster --since "$(date -d @$KT '+%F %T')" --no-pager 2>/dev/null | tail -20 > "$TOP/g6_watchdog.txt"
log "[G6] rank0 lines: $(head -3 $TOP/g6_rank0_lines.txt | tr '\n' ' ' | cut -c1-300)"
[ $ok = 1 ] && [ "$(live_md5)/$(live_md5_1)" = "$E0/$E1" ] || fail "G6 link-loss drill"
[ "$(envs)" = "r0: 0 r1: 0" ] || fail "test env after recovery"
echo "G6 PASS" >> "$TOP/gates.txt"
PASS=1
log "ALL HARD GATES PASS: p26 ($E0/$E1) stays serving"
