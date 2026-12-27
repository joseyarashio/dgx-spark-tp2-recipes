#!/bin/bash
# rank1 MALLOC_ARENA_MAX=4 production window (gates: gates/arena_r1_prodwindow_gates.md, committed before this run).
# Derived from run_memtrim_prodwindow.sh; only the change differs. P0 pre on the served pair (NCCL trim, rank1 without
# malloc env) -> P1 rank1.sh gets the one export line (rank0.sh unchanged) -> P2 +60 s checks -> P3 exactness, vision,
# rails + cold reps, long cold -> P4 full OmniScenario-1h + decode gate x3 + 10 min tail. Automatic rollback on the
# gate file's list; otherwise the candidate stays serving and the verdict says ADOPT / HOLD*.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1
SSH="ssh -o BatchMode=yes"
PY=$H/spark-fastfail-proxy/.venv/bin/python
R0=$H/.cache/dsv41-1214-logs/rank0.sh
R1=$H/.cache/dsv41-1214-logs/rank1.sh
LEARN=$H/.cache/dsv41-nvme-imprint-1214
E0=2534a882; E1=79a3e243
TOP=$B/results/arena_r1_window_$(date +%Y%m%d_%H%M)
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
fail() { echo "$*" >> "$TOP/gates.txt"; log "GATE $*"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB, n2 $($SSH $W "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo" < /dev/null) GiB"; }
snap() { local a b c e; a=$(sudo -n python3 $B/memtrim_snapshot.py '[t]ensorfold-native serve'); b=$($SSH $W "sudo -n python3 /home/joseyarashio/memtrim_snapshot.py '[t]f-dsv41-lanes'" < /dev/null)
  c=$(sudo -n python3 $B/arena_probe.py '[t]ensorfold-native serve'); e=$($SSH $W "sudo -n python3 /home/joseyarashio/arena_probe.py '[t]f-dsv41-lanes'" < /dev/null)
  echo "{\"n1\": $a, \"n2\": $b, \"arena_n1\": ${c:-null}, \"arena_n2\": ${e:-null}}" > "$1"; }
rails() { local a b; a=$(for h in rocep1s0f0 roceP2p1s0f0; do echo -n "\"$h\": $(cat /sys/class/infiniband/$h/ports/1/counters/port_xmit_data), "; done)
  b=$($SSH $W 'for h in rocep1s0f1 roceP2p1s0f1; do echo -n "\"$h\": $(cat /sys/class/infiniband/$h/ports/1/counters/port_xmit_data), "; done' < /dev/null)
  echo "{\"t\": $(date +%s), \"n1\": {${a%, }}, \"n2\": {${b%, }}}" >> "$TOP/rails.jsonl"; }
quiet() { bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"; }
same5() { python3 -c "import json;a={x['name']:x.get('token_sha') for x in json.load(open('$TOP/a0_exact.json'))};b={x['name']:x.get('token_sha') for x in json.load(open('$1'))};print(sum(a[k]==b.get(k) for k in a))" 2>/dev/null; }
vision_ok() { python3 - "$1" <<'EOF'
import re, sys
t = open(sys.argv[1]).read()
def ans(n):  # the lines after the challenge header up to the next header
    m = re.search(rf"\[Challenge {n}:[^\]]*\]\n(.*?)(?=\n\[Challenge |\Z)", t, re.S)
    return m.group(1).lower() if m else ""
ok = [("circle" in ans(1) and "red" in ans(1)), ("square" in ans(2) and "green" in ans(2)),
      bool(re.search(r"\b4\b|four", ans(3))), "invoice-8899" in ans(4)]
print(sum(ok))
EOF
}
# served pair = v2b2-p26-nccltrim (rank0 c7e0a4d2, rank1 18117a61 = rank1.sh.bak.before-arena); candidate rank1 = 4ac075c6
# candidate comes from the recipes repo (commit 7b5c333); the live rank1.sh may be either version before P1
cp -p "$R0" "$TOP/rank0.sh.served"; $SSH $W "cat $R1.bak.before-arena" < /dev/null > "$TOP/rank1.sh.served"
cp $H/dgx-spark-tp2-recipes/scripts/rank1.sh "$TOP/rank1.sh.arena"; cp -p "$TOP/rank0.sh.served" "$TOP/rank0.sh.arena"
[ "$(md5sum < $TOP/rank0.sh.served | cut -c1-8)" = c7e0a4d2 ] && [ "$(md5sum < $TOP/rank1.sh.served | cut -c1-8)" = 18117a61 ] \
  && [ "$(md5sum < $TOP/rank1.sh.arena | cut -c1-8)" = 4ac075c6 ] \
  || { echo "ABORT: scripts differ from served nccltrim pair / candidate 4ac075c6" >> "$TOP/runner.log"; exit 1; }
# 2026-12-27 first window: rank1.sh (rewritten 15:53 outside the runner) had mode 0664; the container exits 126
# "Permission denied" -> start failed -> rollback. put() now sets 0775 and checks test -x on node 2.
d=$(diff "$TOP/rank1.sh.served" "$TOP/rank1.sh.arena"); echo "$d" > "$TOP/rank1.diff"
[ "$(echo "$d" | grep -c '^>')" = 1 ] && [ "$(echo "$d" | grep -c '^<')" = 0 ] && echo "$d" | grep -q '^> export MALLOC_ARENA_MAX=4 ' && bash -n "$TOP/rank1.sh.arena" \
  || { echo "ABORT: rank1 diff not the one MALLOC_ARENA_MAX export" >> "$TOP/runner.log"; exit 1; }
scp -q $B/memtrim_snapshot.py $B/arena_probe.py $W:/home/joseyarashio/ || exit 1
put() { cat "$TOP/rank1.sh.$1" | $SSH $W "cat > $R1 && chmod 0775 $R1"; cp "$TOP/rank1.sh.$1" "$R1"; chmod 0775 "$R1"; bash -n "$R0" && $SSH $W "bash -n $R1 && test -x $R1" < /dev/null \
  && [ "$($SSH $W "md5sum < $R1" < /dev/null | cut -c1-8)" = "$(md5sum < $TOP/rank1.sh.$1 | cut -c1-8)" ] && [ "$(md5sum < $R0 | cut -c1-8)" = c7e0a4d2 ]; }
restart() {
  $H/start-dsv41.sh > "$1" 2>&1 < /dev/null; local rc=$?
  systemctl --user restart spark-fastfail-proxy
  $SSH $W "docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null < /dev/null
  sleep 8; return $rc
}
ROLLED=0
rollback() {
  [ $ROLLED = 1 ] && return; ROLLED=1; fail "ROLLBACK $*"
  put served; restart "$TOP/rollback_start.log"; log "rollback start rc=$?; live $(live_md5)/$(live_md5_1); rank1.sh $($SSH $W "md5sum < $R1" < /dev/null | cut -c1-8)"
  sleep 60; snap "$TOP/rollback_snapshot.json"; log "rollback env n1 $(python3 -c "import json;d=json.load(open('$TOP/rollback_snapshot.json'));print(d['n1']['env'],d['n2']['env'],d['n1']['RssShmem'])")"
  quiet; "$PY" run_cutin_resume_probe.py exact "$TOP/rollback_exact.json" > "$TOP/rollback_exact.log" 2>&1; log "rollback exactness $(same5 $TOP/rollback_exact.json)/5"
  exit 1; }
finish() {
  [ -n "${MS:-}" ] && { touch "$TOP/mem/STOP"; wait $MS 2>/dev/null; }; [ -n "${CK1:-}" ] && kill $CK1 $CK2 2>/dev/null
  systemctl --user start spark-dsv41-cluster.timer
  "$PY" "$B/arena_window_verdict.py" "$TOP" > "$TOP/verdict.json" 2> "$TOP/verdict.err"; log "verdict rc=$? $(python3 -c "import json;d=json.load(open('$TOP/verdict.json'));print(d['verdict'], d['fails'])" 2>&1)"
  log "serving: rank0.sh md5 $(md5sum < $R0 | cut -c1-8) (c7e0a4d2); rank1.sh $($SSH $W "md5sum < $R1" < /dev/null | cut -c1-8) (served 18117a61 / arena 4ac075c6); live $(live_md5)/$(live_md5_1); $(memline)"
  log "=== runner exit ==="; touch "$TOP/DONE"
  [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1; }
trap finish EXIT
systemctl --user stop spark-dsv41-cluster.timer
log "=== rank1 MALLOC_ARENA_MAX window start; gates $(git -C $H/dgx-spark-tp2-recipes log -1 --format='%h %ci' -- benchmarks/gates/arena_r1_prodwindow_gates.md); $(memline) ==="
# P0 pre (served, no restart)
quiet; snap "$TOP/p0_snapshot.json"; log "P0 snapshot $(cut -c1-600 $TOP/p0_snapshot.json)"
"$PY" run_cutin_resume_probe.py exact "$TOP/a0_exact.json" > "$TOP/a0_exact.log" 2>&1; log "A0 exact rc=$? $(tr '\n' ' ' < $TOP/a0_exact.log | cut -c1-300)"
quiet; "$PY" run_cold_prefill_sizes.py pre "$TOP/long_pre.json" --sizes 64000,128000,250000 --reps 2 > "$TOP/long_pre.log" 2>&1; log "P0 long cold rc=$? $(grep SUMMARY $TOP/long_pre.log)"
# P1 switch (backup rank1.sh.bak.before-arena already exists on both nodes, md5 checked above)
quiet; put arena || rollback "script write failed"
restart "$TOP/start.log" || rollback "start failed"
log "P1 live $(live_md5)/$(live_md5_1); $(memline)"
[ "$(live_md5)/$(live_md5_1)" = "$E0/$E1" ] || rollback "md5 $(live_md5)/$(live_md5_1)"
# P2 +60 s
sleep 60; snap "$TOP/p2_snapshot.json"; log "P2 snapshot $(cut -c1-700 $TOP/p2_snapshot.json)"
ld=$(docker exec dsv41-rank0 sh -c 'tr "\0" " " < /proc/$(pgrep -f tensorfold-native | head -1)/cmdline' | grep -c -- "--learn-dir $LEARN ")
p2=$(python3 - "$TOP/p2_snapshot.json" <<'EOF'
import json, sys
d = json.load(open(sys.argv[1]))
nc = ["NCCL_BUFFSIZE=2097152", "NCCL_MAX_NCHANNELS=4", "NCCL_PROTO=Simple"]
bad = []
want = sorted(nc + ["MALLOC_ARENA_MAX=4"])
for n in ("n1", "n2"):
    if d[n]["env"] != want: bad.append(f"env {n} {d[n]['env']}")
    if d[n]["RssShmem"] > 0.2: bad.append(f"RssShmem {n} {d[n]['RssShmem']}")
print("; ".join(bad) or "ok")
EOF
)
log "P2 learn-dir match $ld; checks: $p2"
[ "$ld" = 1 ] || rollback "learn dir not served"
[ "$p2" = ok ] || rollback "P2 $p2"
# P3
quiet; "$PY" run_cutin_resume_probe.py exact "$TOP/exact.json" > "$TOP/exact.log" 2>&1; s=$(same5 "$TOP/exact.json"); log "P3 exactness vs A0: $s/5"
[ "$s" = 5 ] || rollback "exactness $s/5"
"$PY" $H/dgx-spark-tp2-recipes/scripts/vision_probe.py > "$TOP/vision.log" 2>&1; v=$(vision_ok "$TOP/vision.log"); log "P3 vision answers $v/4"
[ "$v" = 4 ] || rollback "vision $v/4"
rails; "$PY" run_cold_prefill_reps.py "$TOP/cold.json" 5 3 > "$TOP/cold.log" 2>&1; rails; log "P3 cold rc=$? $(grep SUMMARY $TOP/cold.log); rails $(tail -2 $TOP/rails.jsonl | tr '\n' ' ')"
quiet; "$PY" run_cold_prefill_sizes.py post "$TOP/long_post.json" --sizes 64000,128000,250000 --reps 2 > "$TOP/long_post.log" 2>&1; log "P3 long cold rc=$? $(grep SUMMARY $TOP/long_post.log)"
# P4 hour
sleep 300; log "idle 5 min done; $(memline)"; START=$(date +%Y-%m-%dT%H:%M:%S)
nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2 > "$TOP/clk_n1.csv" 2>&1 & CK1=$!
$SSH $W "nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2" > "$TOP/clk_n2.csv" 2>&1 < /dev/null & CK2=$!
"$PY" mem_sampler.py "$TOP/mem" 9000 1 > "$TOP/mem_sampler.log" 2>&1 & MS=$!
SCN_FP=1 SCN_MODEL=current IMPRINT_DIR=$LEARN "$PY" run_omni_scenario_1h.py "$TOP/scenario" > "$TOP/scenario.log" 2>&1
log "scenario rc=$? ($(tail -n 1 $TOP/scenario.log | cut -c1-200)); $(memline)"
ls -t "$B"/results/full_eval_omniscenario_*.json | head -1 > "$TOP/full_eval_path.txt"
"$PY" summarize_omni_scenario.py "$TOP/scenario" > "$TOP/scenario_summary.log" 2>&1; log "summary rc=$?"
crash() { local c0 c1; c0=$(docker logs --since "$START" dsv41-rank0 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused'); c1=$($SSH $W "docker logs --since $START dsv41-rank1 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused'" < /dev/null)
  echo "$c0 $c1 $(docker inspect dsv41-rank0 --format '{{.RestartCount}}') $($SSH $W "docker inspect dsv41-rank1 --format '{{.RestartCount}}'" < /dev/null) $(journalctl -k --since "$START" --no-pager | grep -c 'Killed process') $($SSH $W "journalctl -k --since '$START' --no-pager | grep -c 'Killed process'" < /dev/null)"; }
hr=$(python3 - "$TOP/scenario" <<'EOF'
import json, sys
d = sys.argv[1]
try:
    s = json.load(open(f"{d}/summary.json"))
except Exception as e:
    print(f"no summary ({e!r})"); sys.exit()
g = s["gates"]; rows = [json.loads(l) for l in open(f"{d}/rows.jsonl")]
s8 = sum(1 for r in rows if r.get("scenario") == "S8" and r.get("status") == 200 and not r.get("fp_ok"))
bad = [f"{k} {v}" for k, v in (("S8 wrong", s8), ("engine failures", len(g.get("engine_failures(5xx or truncated 200)") or [])),
                                 ("DSML leak tools", len(g.get("dsml_leak_with_tools_active") or [])), ("abort", len(g.get("abort") or []))) if v]
print("; ".join(bad) or "ok")
EOF
)
cr=$(crash); log "hour checks: $hr; crash/restart/OOM (r0 r1 rc0 rc1 oom1 oom2): $cr"
[ "$hr" = ok ] || rollback "hour $hr"
[ "$cr" = "0 0 0 0 0 0" ] || rollback "crash/restart/OOM $cr"
"$PY" run_decode_gate.py --reps 3 --label memtrim_window > "$TOP/decode_gate.log" 2>&1; rc=$?; log "decode gate rc=$rc ($(tail -n 1 $TOP/decode_gate.log | cut -c1-300))"
cp "$B/results/decode_gate_memtrim_window.json" "$TOP/decode_gate.json" 2>/dev/null
if [ $rc != 0 ]; then
  "$PY" run_decode_gate.py --reps 3 --label memtrim_window_rerun > "$TOP/decode_gate_rerun.log" 2>&1; rc=$?; log "decode gate rerun rc=$rc ($(tail -n 1 $TOP/decode_gate_rerun.log | cut -c1-300))"
  cp "$B/results/decode_gate_memtrim_window_rerun.json" "$TOP/decode_gate_rerun.json" 2>/dev/null
  [ $rc = 0 ] || rollback "decode gate failed twice"
fi
sleep 600; log "idle tail end: $(memline)"
touch "$TOP/mem/STOP"; wait $MS; MS=""; kill $CK1 $CK2 2>/dev/null; CK1=""
snap "$TOP/tail_snapshot.json"; log "tail snapshot $(cut -c1-600 $TOP/tail_snapshot.json)"
cr=$(crash); log "final crash/restart/OOM: $cr"; [ "$cr" = "0 0 0 0 0 0" ] || rollback "crash/restart/OOM at tail $cr"
docker logs --since "$START" dsv41-rank0 > "$TOP/rank0.log" 2>&1; $SSH $W "docker logs --since $START dsv41-rank1" > "$TOP/rank1.log" 2>&1 < /dev/null
log "=== window done; rank1 MALLOC_ARENA_MAX=4 left serving ==="
