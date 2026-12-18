#!/bin/bash
# Rollback: stop the Mia stack and bring prod p20 back exactly as before (via the unchanged ~/start-dsv41.sh).
# Safe to run any time after start-mia.sh; idempotent.
set -uo pipefail
H=/home/joseyarashio; W=$H/mia-ab; R=$W/mia-recipe; N2=joseyarashio@10.100.184.1
LOG=$W/logs/restore-p20-$(date +%Y%m%d_%H%M%S).log; mkdir -p "$W/logs"
exec > >(tee -a "$LOG") 2>&1

# 1. stop Mia (its own stop.sh saves both ranks' logs, removes its containers + vision sidecar + memguards)
( cd "$R" && CONTAINER_NAME=dsv41-rank0 ./stop.sh ) || echo "WARN: mia stop.sh returned $?"

# 2. the parked p20 containers are not reused: start-dsv41.sh recreates dsv41-rank0/1 from the same image + scripts
#    (it runs 'docker rm -f dsv41-rank0 ...' itself). Parked ones stay for log inspection; delete later by hand.

# 3. verify prod files are byte-identical to the pre-switch fingerprint
{ md5sum $H/TensorFold-dsv41-zig/out.p20/native/bin/tensorfold-native $H/.cache/dsv41-1214-logs/rank0.sh $H/start-dsv41.sh
  ssh -o BatchMode=yes $N2 "md5sum $H/TensorFold-dsv41-zig/out/bin/tf-dsv41-lanes $H/.cache/dsv41-1214-logs/rank1.sh"; } > "$W/logs/prod_md5_after.txt"
if [ -f "$W/logs/prod_md5_before.txt" ] && ! diff "$W/logs/prod_md5_before.txt" "$W/logs/prod_md5_after.txt"; then
  echo "ERROR: prod files changed since start-mia.sh; NOT starting p20 automatically"; exit 1
fi
grep -q '^f0bf180b' "$W/logs/prod_md5_after.txt" && grep -q '^19b96878' "$W/logs/prod_md5_after.txt" || { echo "ERROR: binary md5 mismatch"; exit 1; }

# 4. memory back up before the p20 load (prod start needs ~110 GiB free per node)
for i in $(seq 1 60); do
  a=$(awk '/MemAvailable/{printf "%d", $2/1048576}' /proc/meminfo); b=$(ssh -o BatchMode=yes $N2 "awk '/MemAvailable/{printf \"%d\", \$2/1048576}' /proc/meminfo")
  [ "$a" -ge 105 ] && [ "$b" -ge 105 ] && break; sleep 5
done
echo "MemAvailable n1=${a}G n2=${b}G"

# 5. prod start (unchanged script) + watchdog + proxy
$H/start-dsv41.sh
curl -sf localhost:8888/health | python3 -c 'import sys,json;d=json.load(sys.stdin);assert d["model"]=="DeepSeek-V4.1-Flash-1214-TF",d;print("p20 back:",d["model"],d["model_ids"])'
ssh -o BatchMode=yes $N2 "docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1
systemctl --user restart spark-fastfail-proxy
systemctl --user start spark-dsv41-cluster.timer
echo "restore done: watchdog timer on, proxy restarted"
