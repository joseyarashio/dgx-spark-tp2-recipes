#!/bin/bash
# Review item 2: attribution of the recall fix, and the bug on p20 (non-x3gm) too. Each arm: put rank scripts, restart
# (empty RAM cache), repro_recall_clobber.py; N reps per arm (restart before each). Expected (predeclared):
#   p20      (unmodified p20, out.p20 + out/ lanes)            : RED   (the bug predates x3gm)
#   p20fix   (p20 + the 4 fix commits, out.p24p20)             : GREEN (fix works without x3gm)
#   base0    (p24 + TF_DS_RECALL_ABLATE=base0: placement off)  : RED   (placement is the cause)
#   nostate  (p24 + TF_DS_RECALL_ABLATE=nostate: rank1 skips its own state part): answers recorded; GREEN means the
#            state part is not what made 5ac7943105 RED->GREEN (it is a second correctness change, measured by
#            its warm answers vs cold)
#   p24      (served p24-ack, control)                          : GREEN
# Build: rank0 of p24-ack-p20 and p24-ablate in a downtime (native link ~3.2 GiB). Serving restored to p24-ack at the end.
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
N=${N:-5}
TOP=$B/results/recall_attrib_$(date +%Y%m%d_%H%M)
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
cp -p "$R0" "$TOP/rank0.sh.p24"; $SSH $W "cat $R1" < /dev/null > "$TOP/rank1.sh.p24"
grep -q out.p24ack "$TOP/rank0.sh.p24" && grep -q out.p24ack "$TOP/rank1.sh.p24" || { log "ABORT: live scripts not p24"; exit 1; }
cp -p $H/.cache/dsv41-1214-logs/rank0.sh.bak.before-round3x3gm "$TOP/rank0.sh.p20"
$SSH $W "cat $H/.cache/dsv41-1214-logs/rank1.sh.bak.before-round3x3gm" < /dev/null > "$TOP/rank1.sh.p20"
grep -q "out.p20/native" "$TOP/rank0.sh.p20" && grep -q "zig/out/bin/tf-dsv41-lanes" "$TOP/rank1.sh.p20" || { log "ABORT: p20 scripts"; exit 1; }
sed 's#out.p20/native#out.p24p20/native#' "$TOP/rank0.sh.p20" > "$TOP/rank0.sh.p20fix"
sed 's#zig/out/bin/tf-dsv41-lanes#zig/out.p24p20/bin/tf-dsv41-lanes#' "$TOP/rank1.sh.p20" > "$TOP/rank1.sh.p20fix"
for a in base0 nostate; do
  sed "s#out.p24ack/native#out.p24ablate/native#; s#^exec #export TF_DS_RECALL_ABLATE=$a\nexec #" "$TOP/rank0.sh.p24" > "$TOP/rank0.sh.$a"
  sed "s#out.p24ack/bin#out.p24ablate/bin#; s#^exec #export TF_DS_RECALL_ABLATE=$a\nexec #" "$TOP/rank1.sh.p24" > "$TOP/rank1.sh.$a"
done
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
log "=== recall attribution start; N=$N; live $(live_md5)/$(live_md5_1) ==="
# build rank0 for p24-ack-p20 and p24-ablate in one downtime (git worktrees: the served tree stays on p23-recallfix)
bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
docker stop dsv41-rank0 >/dev/null; $SSH $W "docker stop dsv41-rank1 >/dev/null" < /dev/null; sleep 5
log "serving stopped for builds; n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB"
for spec in "p24-ack-p20 out.p24p20 fatbins" "p24-ablate out.p24ablate fatbins.x3gm"; do
  set -- $spec
  WT=$H/.cache/tf-wt-$1; rm -rf "$WT"; git -C $TF worktree prune; git -C $TF worktree add -q -f "$WT" "$1" || { log "worktree $1 failed"; exit 1; }
  (cd "$WT" && /usr/bin/time -f "%e s %M KB" systemd-run --user --scope -q -p MemoryMax=8G nice -n 10 zig build native -j1 -Doptimize=fast -Dfatbins=$O/$3 -p $O/$2) > "$TOP/build_$2.log" 2>&1
  log "build $1 -> $2 rc=$? ($(tail -1 $TOP/build_$2.log)) md5 $(md5sum $O/$2/native/bin/tensorfold-native | cut -c1-8)"
  [ -x $O/$2/native/bin/tensorfold-native ] || exit 1
  $SSH $W "mkdir -p $O/$2/bin" < /dev/null; scp -q $O/$2/bin/tf-dsv41-lanes $W:$O/$2/bin/ || exit 1
  git -C $TF worktree remove --force "$WT"
done
arm() {  # $1 arm name
  local a=$1 i rc
  for i in $(seq 1 $N); do
    put $a || exit 1
    restart "$TOP/start_${a}_$i.log" || { log "[$a $i] start failed"; echo "$a $i START_FAIL" >> "$TOP/results.txt"; return; }
    "$PY" repro_recall_clobber.py > "$TOP/${a}_$i.log" 2>&1; rc=$?
    local v=$(tail -1 "$TOP/${a}_$i.log")
    log "[$a $i] live $(live_md5)/$(live_md5_1) rc=$rc $v"
    echo "$a $i $rc $v" >> "$TOP/results.txt"
  done
}
for a in p20 p20fix base0 nostate p24; do arm $a; done
python3 - "$TOP" > "$TOP/summary.log" 2>&1 <<'PY'
import json, sys, collections
top = sys.argv[1]
c = collections.defaultdict(collections.Counter)
for l in open(top + "/results.txt"):
    a, i, rc, *v = l.split()
    c[a][{"0": "GREEN", "1": "RED", "2": "PRECOND"}.get(rc, rc)] += 1
for a in ("p20", "p20fix", "base0", "nostate", "p24"):
    print(a, dict(c[a]))
exp = {"p20": "RED", "p20fix": "GREEN", "base0": "RED", "p24": "GREEN"}
bad = [a for a, e in exp.items() if c[a][e] != sum(c[a].values()) or not c[a]]
print("ATTRIB_OK" if not bad else "ATTRIB_MISMATCH " + " ".join(bad))
PY
log "$(tr '\n' ';' < $TOP/summary.log)"
