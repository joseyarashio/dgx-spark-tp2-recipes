#!/bin/bash
# Same-session ABAB, p20 vs p22-x3gm (2026-12-19, approved by Johnny after the HOLD review of the p22-x3gm full regression).
# Order: r1 p20 -> r2 x3gm -> r3 p20 -> r4 x3gm. Each arm: restart -> md5 (+ x3gm on-lines) -> proxy restart -> cool
#   -> decode gate reps 3 -> no-tools S4 DSML probe (run_s4_dsml_probe.py: imprint_old / own_arm / cold, fixed seeds)
#   -> 220K needle (run_needle_220k.py). 2 s clocks on both nodes per arm.
# Predeclared rule (verdict.py): KEEP x3gm only if mean(x3gm C4) >= min(p20 C4), mean(x3gm C8) >= min(p20 C8),
#   mean(x3gm DSML leaks) <= max(p20 DSML leaks), and every x3gm needle found. Otherwise REVERT to p20.
# Any arm start failure / wrong md5 / x3gm not on -> restore p20 and stop.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1
PY=$H/spark-fastfail-proxy/.venv/bin/python
SSH="ssh -o BatchMode=yes"
R=$H/.cache/dsv41-1214-logs/rank0.sh
R1=$H/.cache/dsv41-1214-logs/rank1.sh            # on Node2 (Node1 keeps a copy for the manifest)
TOP=${TOP:-$B/results/abab_p20_x3gm_$(date +%Y%m%d_%H%M)}
COOL_C=${COOL_C:-50}
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB, n2 $($SSH $W "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo" < /dev/null) GiB"; }
rc_line() { echo "rank0 $(docker inspect dsv41-rank0 --format '{{.RestartCount}}') rank1 $($SSH $W "docker inspect dsv41-rank1 --format '{{.RestartCount}}'" < /dev/null)"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
quiet() { bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"; }
cool() {
  local i t1 t2
  for i in $(seq 1 90); do
    t1=$(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits | head -1)
    t2=$($SSH $W "nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits | head -1" < /dev/null)
    [ "${t1:-99}" -le "$COOL_C" ] && [ "${t2:-99}" -le "$COOL_C" ] && break
    sleep 10
  done
  echo "$t1/$t2"
}

# byte-for-byte copies of both script pairs
P20_0=$R.bak.before-round3x3gm; P20_1=$R1.bak.before-round3x3gm      # p20 (rank1 copy lives on Node2)
X_0=$TOP/rank0.sh.x3gm; X_1=$TOP/rank1.sh.x3gm
cp -p "$R" "$X_0"; $SSH $W "cat $R1" < /dev/null > "$X_1"
grep -q 'out.p21x3gm/native/bin/tensorfold-native' "$X_0" && grep -q 'out.p21x3gm/bin/tf-dsv41-lanes' "$X_1" \
  || { log "ABORT: live scripts are not x3gm"; exit 1; }
grep -q 'out.p20/native/bin/tensorfold-native' "$P20_0" && $SSH $W "grep -q 'out/bin/tf-dsv41-lanes' $P20_1" < /dev/null \
  || { log "ABORT: p20 backups missing"; exit 1; }
$SSH $W "cat $P20_1" < /dev/null > "$TOP/rank1.sh.p20"; cp -p "$P20_0" "$TOP/rank0.sh.p20"

put_scripts() {  # $1 = p20 | x3gm ; also keeps Node1's rank1.sh copy equal to Node2's live one
  if [ "$1" = p20 ]; then
    cp -p "$P20_0" "$R"; $SSH $W "cp -p $P20_1 $R1" < /dev/null; cp -p "$TOP/rank1.sh.p20" "$R1"
  else
    cp -p "$X_0" "$R"; cat "$X_1" | $SSH $W "cat > $R1"; cp -p "$X_1" "$R1"
  fi
  bash -n "$R" && $SSH $W "bash -n $R1" < /dev/null && cmp -s "$R1" <($SSH $W "cat $R1" < /dev/null)
}
restart_pair() {  # $1 out dir
  (setsid $H/start-dsv41.sh > "$1/start.log" 2>&1 < /dev/null); local rc=$?
  eval "$SSH $W docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null < /dev/null
  systemctl --user restart spark-fastfail-proxy; sleep 8
  return $rc
}
restore_p20() {
  log "RESTORE p20: $1"
  mkdir -p "$TOP/restore"; put_scripts p20; restart_pair "$TOP/restore"
  log "restore rc=$? live md5 rank0 $(live_md5) rank1 $(live_md5_1) (expect f0bf180b/19b96878)"
  cp -p $H/dgx-spark-tp2-recipes/deployments/manifest.json "$TOP/manifest.x3gm.json"
  python3 $H/dgx-spark-tp2-recipes/scripts/generate_deployment_manifest.py >> "$TOP/runner.log" 2>&1  # binaries follow the p20 exec lines; engine_commit field to be fixed to 0d2b0be1b by hand
  log "manifest regenerated for p20: rank0 sha $(python3 -c "import json;print(json.load(open('$H/dgx-spark-tp2-recipes/deployments/manifest.json'))['engine_binaries']['rank0_tensorfold_native_sha256'][:8])")"
  $PY $H/dgx-spark-tp2-recipes/scripts/post_reboot_verify.py arm >> "$TOP/runner.log" 2>&1
  echo "REVERT ($1)" > "$TOP/FINAL"; touch "$TOP/RESTORED"; exit 1
}
finish() {
  systemctl --user start spark-dsv41-cluster.timer
  log "watchdog timer started; live md5 rank0 $(live_md5) rank1 $(live_md5_1); $(rc_line)"
  log "=== runner exit ==="; touch "$TOP/DONE"
  [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1
}
trap finish EXIT

arm() {  # $1 tag  $2 p20|x3gm
  local T=$1 OUT=$TOP/$1; mkdir -p "$OUT"
  local e0 e1; if [ $2 = p20 ]; then e0=f0bf180b; e1=19b96878; else e0=72f543f2; e1=b28e5e08; fi
  put_scripts $2 || restore_p20 "[$T] script put/sync failed"
  quiet
  log "[$T] restart ($2); $(memline)"
  local t0=$(date +%s); restart_pair "$OUT"; local src=$?
  local m=$(live_md5) m1=$(live_md5_1)
  log "[$T] start rc=$src in $(( $(date +%s) - t0 ))s; live md5 $m/$m1 (expect $e0/$e1)"
  [ $src = 0 ] && [ "$m" = "$e0" ] && [ "$m1" = "$e1" ] || restore_p20 "[$T] start failed or md5 $m/$m1"
  local a b
  a=$(docker logs dsv41-rank0 2>&1 | grep -c 'TF_DS_X3GM v3)'); b=$($SSH $W "docker logs dsv41-rank1 2>&1" < /dev/null | grep -c 'TF_DS_X3GM v3)')
  log "[$T] x3gm on-lines rank0 $a rank1 $b"
  if [ $2 = x3gm ]; then [ "$a" -ge 1 ] && [ "$b" -ge 1 ] || restore_p20 "[$T] x3gm not on"; else [ "$a" = 0 ] && [ "$b" = 0 ] || restore_p20 "[$T] p20 arm shows x3gm on"; fi
  log "[$T] ready; cool $(cool); $(memline); $(rc_line)"
  local S=$(date +%Y-%m-%dT%H:%M:%S)
  nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2 > "$OUT/clk_n1.csv" 2>&1 & local CK1=$!
  $SSH $W "nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2" > "$OUT/clk_n2.csv" 2>&1 < /dev/null & local CK2=$!
  quiet
  "$PY" "$B/run_decode_gate.py" --reps 3 --label abab_$T > "$OUT/decode_gate.log" 2>&1; local g=$?
  if [ $g = 2 ]; then log "[$T] decode gate inconclusive (external traffic), rerun"; quiet
    "$PY" "$B/run_decode_gate.py" --reps 3 --label abab_$T > "$OUT/decode_gate.log" 2>&1; g=$?; fi
  log "[$T] decode gate rc=$g ($(tail -n 1 "$OUT/decode_gate.log" | cut -c1-260))"
  quiet
  "$PY" "$B/run_s4_dsml_probe.py" "$OUT/s4_probe.json" "$T" --conc 4 > "$OUT/s4_probe.log" 2>&1
  log "[$T] s4 probe rc=$? $(grep SUMMARY "$OUT/s4_probe.log")"
  quiet
  "$PY" "$B/run_needle_220k.py" "$OUT/needle.json" > "$OUT/needle.log" 2>&1
  log "[$T] needle rc=$? $(tail -n 1 "$OUT/needle.log" | cut -c1-220)"
  kill $CK1 $CK2 2>/dev/null
  log "[$T] crash lines rank0 $(docker logs --since "$S" dsv41-rank0 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused') rank1 $($SSH $W "docker logs --since $S dsv41-rank1 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused'" < /dev/null); $(rc_line); $(memline)"
}

systemctl --user stop spark-dsv41-cluster.timer
log "=== ABAB p20/x3gm start; live md5 $(live_md5)/$(live_md5_1); imprint-1214 states $(sudo -n find $H/.cache/dsv41-nvme-imprint-1214 -name '*.r0.bin' 2>/dev/null | wc -l); watchdog timer stopped; $(memline); $(rc_line) ==="
arm r1_p20 p20
arm r2_x3gm x3gm
arm r3_p20 p20
arm r4_x3gm x3gm

"$PY" "$B/abab_verdict.py" "$TOP" > "$TOP/verdict.log" 2>&1
log "verdict: $(tail -n 1 "$TOP/verdict.log")"
if grep -q '^VERDICT KEEP' "$TOP/verdict.log"; then
  echo "KEEP x3gm" > "$TOP/FINAL"; log "x3gm (r4) left serving"
  $PY $H/dgx-spark-tp2-recipes/scripts/post_reboot_verify.py arm >> "$TOP/runner.log" 2>&1
else
  restore_p20 "verdict $(tail -n 1 "$TOP/verdict.log" | cut -c1-120)"
fi
