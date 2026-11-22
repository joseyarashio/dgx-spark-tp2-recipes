#!/usr/bin/env bash
# D1-only p18/p19 restart A/B from the same state + deploy the dual-node GID fix (2026-11-22).
# Order: deploy GID fix (both nodes) -> arm A p18 (restart, warm-up round discarded, D1 reps) ->
#        arm B p19 (restart, warm-up discarded, D1 reps). p19 ends in service. Any failure -> restore p19 rank0.sh.
set -u
PY=/home/joseyarashio/spark-fastfail-proxy/.venv/bin/python
REPO=/home/joseyarashio/dgx-spark-tp2-recipes
B=$REPO/benchmarks
R=/home/joseyarashio/.cache/dsv41-1017-logs
W=joseyarashio@10.100.184.1
TS=$(date +%Y%m%d_%H%M)
OUT=$B/results/d1_ab_$TS
RETEST=$B/results/p19_fill_uaf_20261118/retest
P18=/home/joseyarashio/TensorFold-dsv41-zig/out/native/bin/tensorfold-native
P19=/home/joseyarashio/TensorFold-dsv41-zig/out.p19/native/bin/tensorfold-native
REPS=${REPS:-7}
mkdir -p "$OUT"
log() { echo "$(date '+%F %T') $*" | tee -a "$OUT/runner.log"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB, n2 $(ssh -o BatchMode=yes $W "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo") GiB"; }
clk() { nvidia-smi --query-gpu=clocks.sm,temperature.gpu --format=csv,noheader | tr '\n' ' '; }
P19_RANK0="$OUT/rank0.sh.p19"
restore_p19() {
  log "RESTORE p19: $1"
  cp -p "$P19_RANK0" "$R/rank0.sh"
  /home/joseyarashio/start-dsv41.sh > "$OUT/restore_restart.log" 2>&1
  log "restore restart rc=$? live md5 $(live_md5); $(memline)"
  touch "$OUT/DONE" "$OUT/RESTORED"; exit 1
}
restart_arm() {  # $1 label  $2 expected md5
  log "[$1] restart start; $(memline); clk $(clk)"
  local t0=$(date +%s)
  /home/joseyarashio/start-dsv41.sh > "$OUT/restart_$1.log" 2>&1 || restore_p19 "[$1] restart failed: $(tail -n 2 "$OUT/restart_$1.log" | tr '\n' ' ')"
  local m=$(live_md5)
  log "[$1] restart ok in $(( $(date +%s) - t0 )) s; live md5 $m; $(grep -E 'RoCE v2 GID' "$OUT/restart_$1.log" | tr '\n' ' ')"
  [ "$m" = "$2" ] || restore_p19 "[$1] live md5 $m != $2"
  sleep 60
  log "[$1] idle 60 s; $(memline); clk $(clk)"
}
run_arm() {  # $1 label
  local lab="ab${TS}_$1"
  "$PY" "$B/run_d1_reps.py" "$lab" "$REPS" > "$OUT/d1_$1.log" 2>&1
  local rc=$?
  cp -p "$RETEST/d1_reps_$lab.json" "$OUT/d1_$1.json" 2>/dev/null
  log "[$1] D1 rc=$rc; $(tail -n 1 "$OUT/d1_$1.log" | cut -c1-200); clk $(clk)"
  docker logs -t --since "$2" dsv41-rank0 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused' > "$OUT/crash_$1.txt"
}

log "=== D1 A/B start; live md5 $(live_md5) (p19 4947e2a4, p18 3378db64); $(memline) ==="
cp -p "$R/rank0.sh" "$P19_RANK0"
grep -q "out.p19/native/bin/tensorfold-native" "$P19_RANK0" || { log "ABORT: live rank0.sh is not p19"; exit 1; }

# --- deploy the GID fix on both nodes (backups kept) ---
cp -p /home/joseyarashio/start-dsv41.sh "$OUT/start-dsv41.sh.before"
cp -p "$R/roce_gid.py" "$OUT/roce_gid.py.before"
ssh -o BatchMode=yes $W "cp -p $R/roce_gid.py $R/roce_gid.py.bak.before-reset-$TS"
cp -p "$REPO/scripts/roce_gid.py" "$R/roce_gid.py"
scp -q -p "$REPO/scripts/roce_gid.py" "$W:$R/roce_gid.py"
cp -p "$REPO/scripts/start-dsv41.sh" /home/joseyarashio/start-dsv41.sh
bash -n /home/joseyarashio/start-dsv41.sh || { cp -p "$OUT/start-dsv41.sh.before" /home/joseyarashio/start-dsv41.sh; log "ABORT: start-dsv41.sh syntax"; exit 1; }
log "GID fix deployed: n1 $(md5sum < "$R/roce_gid.py" | cut -c1-8) n2 $(ssh -o BatchMode=yes $W "md5sum < $R/roce_gid.py" | cut -c1-8) start $(md5sum < /home/joseyarashio/start-dsv41.sh | cut -c1-8); plain lookup n1=$(python3 "$R/roce_gid.py" rocep1s0f0,roceP2p1s0f0) n2=$(ssh -o BatchMode=yes $W "python3 $R/roce_gid.py rocep1s0f1,roceP2p1s0f1")"

# --- arm A: p18 ---
sed "s#^exec $P19 #exec $P18 #" "$P19_RANK0" > "$R/rank0.sh"
grep -q "^exec $P18 " "$R/rank0.sh" && bash -n "$R/rank0.sh" || restore_p19 "p18 rank0.sh not built"
restart_arm p18 3378db64
S=$(date +%Y-%m-%dT%H:%M:%S); run_arm p18 "$S"

# --- arm B: p19 ---
cp -p "$P19_RANK0" "$R/rank0.sh"
restart_arm p19 4947e2a4
S=$(date +%Y-%m-%dT%H:%M:%S); run_arm p19 "$S"

# --- verdict input (rep 0 = warm-up, discarded) ---
"$PY" - "$OUT/d1_p18.json" "$OUT/d1_p19.json" > "$OUT/compare.txt" 2>&1 << 'PYEOF'
import json, sys, statistics as st
for lab, p in zip(("p18", "p19"), sys.argv[1:]):
    d = json.load(open(p)); reps = [r for r in d["reps"] if r["rep"] > 0]
    for mode in ("same_prefix", "fresh_prefix"):
        xs = [r["agg_tok_s"] for r in reps if r["mode"] == mode]
        tt = [max(v for v in r["ttft"].values()) for r in reps if r["mode"] == mode]
        bad = sum(1 for r in reps for s in r["status"].values() if s != 200)
        print(f"{lab} {mode}: agg tok/s {xs} median {st.median(xs):.1f} | worst-worker TTFT {tt} | non-200 {bad}")
PYEOF
log "$(cat "$OUT/compare.txt")"
log "restarts rank0 $(docker inspect dsv41-rank0 --format '{{.RestartCount}}') rank1 $(ssh -o BatchMode=yes $W "docker inspect dsv41-rank1 --format '{{.RestartCount}}'"); crash p18 $(cat "$OUT/crash_p18.txt") p19 $(cat "$OUT/crash_p19.txt"); $(memline)"
touch "$OUT/DONE"
log "=== done; p19 in service (live md5 $(live_md5)) ==="
