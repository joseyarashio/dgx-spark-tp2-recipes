#!/usr/bin/env bash
# p19 = p18 + patch 0071 (StrixFold 8b644ed7e backport: a pass in pieces reports its restore after its first piece;
# fixes the TF_FILL_CHUNKS + TF_FILL_CUT_IN prompt-cache entry use-after-free). rank0 only; rank1 lanes unchanged.
# Pipeline: back up rank0.sh -> repoint exec to out.p19 -> restart -> exactness gate vs p18 (5 types) -> live cut-in /
# resume / cancel probe -> OmniScenario-1h (standard front: full_eval 30-q bank + OmniBench standard, thinking
# matrix, main load) with mem_sampler -> summary -> decode gate reps 3 -> 10 min idle tail.
# Auto-rollback (restore rank0.sh.bak.before-p19 + restart) if the restart, the md5 check or the exactness gate fails.
# The new binary stays in service after a full run; keep/revert is decided from the results (逐項推進、不進則退).
set -u
PY=/home/joseyarashio/spark-fastfail-proxy/.venv/bin/python
B=/home/joseyarashio/dgx-spark-tp2-recipes/benchmarks
R=/home/joseyarashio/.cache/dsv41-1017-logs
OUT="$B/results/p19_fill_uaf_20261118"
NEW=/home/joseyarashio/TensorFold-dsv41-zig/out.p19/native/bin/tensorfold-native
OLD=/home/joseyarashio/TensorFold-dsv41-zig/out/native/bin/tensorfold-native
mkdir -p "$OUT"
cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$OUT/runner.log"; }
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB, n2 $(ssh -o BatchMode=yes 192.168.10.149 "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo") GiB"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
rollback() {
  log "ROLLBACK: $1"
  cp -p "$R/rank0.sh.bak.before-p19" "$R/rank0.sh"
  /home/joseyarashio/start-dsv41.sh > "$OUT/rollback_restart.log" 2>&1
  log "rollback restart rc=$? live md5 $(live_md5); $(memline)"
  touch "$OUT/DONE" "$OUT/ROLLED_BACK"
  exit 1
}

log "=== p19 stage start; live md5 $(live_md5) (p18 3378db64); new $(md5sum "$NEW" | cut -c1-8); $(memline) ==="
cp -p "$R/rank0.sh" "$R/rank0.sh.bak.before-p19"
sed -i "s#^exec $OLD #exec $NEW #" "$R/rank0.sh"
diff "$R/rank0.sh.bak.before-p19" "$R/rank0.sh" > "$OUT/rank0.diff"
grep -q "out.p19/native/bin/tensorfold-native" "$R/rank0.sh" || rollback "rank0.sh exec line not repointed"
bash -n "$R/rank0.sh" || rollback "rank0.sh syntax"
log "rank0.sh diff: $(tr '\n' ' ' < "$OUT/rank0.diff" | cut -c1-240)"

"$PY" "$B/mem_sampler.py" "$OUT/mem" 12000 5 > "$OUT/mem_sampler.log" 2>&1 &
MS=$!
/home/joseyarashio/start-dsv41.sh > "$OUT/restart.log" 2>&1 || { touch "$OUT/mem/STOP"; rollback "restart failed ($(tail -n 1 "$OUT/restart.log"))"; }
M=$(live_md5)
log "restart ok; live md5 $M"
[ "$M" = "4947e2a4" ] || { touch "$OUT/mem/STOP"; rollback "live md5 $M is not out.p19 4947e2a4"; }
docker exec dsv41-rank0 sh -c 'tr "\0" "\n" < /proc/$(pgrep -f tensorfold-native | head -1)/environ | grep -E "^TF_FILL|MALLOC"' > "$OUT/engine_env.log" 2>&1
log "engine env: $(tr '\n' ' ' < "$OUT/engine_env.log")"
sleep 60
log "idle 60 s: $(memline)"

# exactness gate: all five token_sha must equal p18's (recorded on p18 before the swap)
"$PY" "$B/run_cutin_resume_probe.py" exact "$OUT/exact_p19.json" > "$OUT/exact_p19.log" 2>&1
"$PY" - "$OUT/exact_p18.json" "$OUT/exact_p19.json" > "$OUT/exact_compare.log" 2>&1 << 'PYEOF'
import json, sys
a = {r["name"]: r.get("token_sha") for r in json.load(open(sys.argv[1]))}
b = {r["name"]: r.get("token_sha") for r in json.load(open(sys.argv[2]))}
bad = [k for k in a if a[k] != b.get(k)]
print("exact", "PASS" if not bad else "FAIL", {k: (a[k], b.get(k)) for k in a})
sys.exit(1 if bad else 0)
PYEOF
RC=$?
log "$(cat "$OUT/exact_compare.log")"
[ $RC -eq 0 ] || { touch "$OUT/mem/STOP"; wait $MS; rollback "exactness gate failed"; }

"$PY" "$B/run_cutin_resume_probe.py" cutin "$OUT/cutin_p19.json" 3 > "$OUT/cutin_p19.log" 2>&1
log "cut-in probe: $(tail -n 1 "$OUT/cutin_p19.log" | cut -c1-220)"

"$PY" "$B/run_omni_scenario_1h.py" "$OUT/scenario" > "$OUT/scenario.log" 2>&1
log "scenario rc=$? ($(tail -n 1 "$OUT/scenario.log" | cut -c1-200))"
"$PY" "$B/summarize_omni_scenario.py" "$OUT/scenario" > "$OUT/scenario_summary.log" 2>&1
"$PY" "$B/run_decode_gate.py" --reps 3 --label p19_post > "$OUT/decode_gate.log" 2>&1
log "decode gate rc=$? ($(tail -n 1 "$OUT/decode_gate.log" | cut -c1-160))"
sleep 600
log "idle tail end: $(memline)"
docker logs --tail 5000 dsv41-rank0 2>&1 | grep "prompt cache:" | tail -1 > "$OUT/prompt_cache_last.log"
log "crash lines since start: $(docker logs dsv41-rank0 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused'); rank0 $(docker inspect dsv41-rank0 --format '{{.RestartCount}}') rank1 $(ssh -o BatchMode=yes joseyarashio@10.100.184.1 "docker inspect dsv41-rank1 --format '{{.RestartCount}}'")"
touch "$OUT/mem/STOP"; wait $MS
touch "$OUT/DONE"
log "=== done (p19 stays in service; rollback: cp $R/rank0.sh.bak.before-p19 $R/rank0.sh && ~/start-dsv41.sh) ==="
