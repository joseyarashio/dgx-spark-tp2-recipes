#!/bin/bash
# Phase B ONLY - DO NOT RUN in Phase A. Switch the pair from the p20 engine to the Mia v1.4.5 / ashhart engine.
# Usage: start-mia.sh [mia|nix]     (checkpoint arm: Mia v3 pack, or our nixlab pack; default mia)
# Rollback: ~/mia-ab/restore-p20.sh (restores prod with ~/start-dsv41.sh and verifies binaries/configs by md5).
set -euo pipefail
ARM=${1:-mia}
H=/home/joseyarashio; W=$H/mia-ab; R=$W/mia-recipe; N2=joseyarashio@10.100.184.1
LOG=$W/logs/start-mia-$(date +%Y%m%d_%H%M%S).log; mkdir -p "$W/logs"
exec > >(tee -a "$LOG") 2>&1
[ "${I_AM_PHASE_B:-0}" = 1 ] || { echo "refusing: set I_AM_PHASE_B=1 (Phase B window approved by Johnny)"; exit 2; }

# 0. prod fingerprint before switching (restore-p20.sh compares against it)
{ md5sum $H/TensorFold-dsv41-zig/out.p20/native/bin/tensorfold-native $H/.cache/dsv41-1214-logs/rank0.sh $H/start-dsv41.sh
  ssh -o BatchMode=yes $N2 "md5sum $H/TensorFold-dsv41-zig/out/bin/tf-dsv41-lanes $H/.cache/dsv41-1214-logs/rank1.sh"; } > "$W/logs/prod_md5_before.txt"
grep -q '^f0bf180b' "$W/logs/prod_md5_before.txt" || { echo "rank0 binary md5 is not f0bf180b; stop"; exit 1; }

# 1. checkpoint arm
case "$ARM" in
  mia) MD=$H/models/DeepSeek-V4.1-Flash-1214-EXL3-v3-2.9bpw; WMD=$MD ;;
  # nixlab: Node1 reads the prod dir read-only; Node2 gets its own full copy (prod Node2 dir holds metadata only and
  # prepare.sh does 'rsync -a --delete MODEL_DIR -> WORKER_MODEL_DIR', so never point WORKER_MODEL_DIR at the prod dir)
  nix) MD=$H/models/DeepSeek-V4.1-Flash-1214-EXL3-2.9bpw-nixlab; WMD=$W/models/nixlab ;;
  *) echo "arm must be mia|nix"; exit 2 ;;
esac
bash -c "test -f $MD/config.json && echo local shards \$(ls $MD/model-*-of-*.safetensors | wc -l)"
ssh -o BatchMode=yes $N2 "test -f $WMD/config.json && echo node2 shards \$(ls $WMD/model-*-of-*.safetensors | wc -l)"

# 2. watchdog off (it heals with start-dsv41.sh); proxy stays up (it polls /v1/models and re-detects)
systemctl --user stop spark-dsv41-cluster.timer
echo "watchdog timer stopped"

# 3. stop prod p20 ranks (docker stop only; keep containers for log inspection; Mia start.sh needs the names free,
#    so rename them out of the way instead of removing)
docker stop -t 30 dsv41-rank0 >/dev/null 2>&1 || true
ssh -o BatchMode=yes $N2 "docker stop -t 30 dsv41-rank1 >/dev/null 2>&1 || true"
TS=$(date +%Y%m%d_%H%M%S)
docker rename dsv41-rank0 p20-rank0-$TS 2>/dev/null || true
ssh -o BatchMode=yes $N2 "docker rename dsv41-rank1 p20-rank1-$TS 2>/dev/null || true"
echo "$TS" > "$W/logs/p20_parked_suffix"
# docker update: no auto-restart of the parked p20 containers while Mia runs
docker update --restart=no p20-rank0-$TS >/dev/null 2>&1 || true
ssh -o BatchMode=yes $N2 "docker update --restart=no p20-rank1-$TS >/dev/null 2>&1 || true"

# 4. RoCE GID sanity (same helper prod uses); Mia's nodes.sh finds the GID itself, this only fails early
python3 $H/.cache/dsv41-1017-logs/roce_gid.py rocep1s0f0,roceP2p1s0f0 --repair
ssh -o BatchMode=yes $N2 "python3 $H/.cache/dsv41-1017-logs/roce_gid.py rocep1s0f1,roceP2p1s0f1 --repair"

# 5. launch Mia (container names = prod names so harnesses that read `docker logs dsv41-rank0` keep working)
cd "$R"
export MODEL_DIR=$MD WORKER_MODEL_DIR=$WMD CONTAINER_NAME=dsv41-rank0
export MODEL_NAME=$(basename "$MD")
# rank 1's container is also named dsv41-rank0 by start.sh (one name for both ranks); harness rank1 log readers
# (run_omni_scenario_1h.py:1126 'docker logs dsv41-rank1') need: ssh N2 docker logs dsv41-rank0 -> see report §4.
# extra serve args = prod rank0.sh equivalents the ashhart CLI accepts (server/cli.zig). NOT passed (refused/absent):
#   --drop-reasoning-history --keep-last-n-reasoning 2 (no such flag -> "unrecognized arguments", cli.zig:230)
#   --learn --learn-dir ... --learn-gib 186.26 (CUDA refuses --learn without --learn-conversations, native/cuda_refusal.zig:51;
#    Mia's prefix store is TF_DSV41_SESSIONS + SESSION_DISK under $CACHE_ROOT/sessions-*, 64 GiB)
WAIT_TIMEOUT=3600 ./start.sh --alias DeepSeek-V4.1-Flash-TF --alias current \
  --prompt-cache-gib 2.0 --temperature 0.30 --top-p 0.95 --top-k 20
curl -sf localhost:8888/v1/models | python3 -c 'import sys,json;print([m["id"] for m in json.load(sys.stdin)["data"]])'
curl -sf localhost:8888/health | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d["model"],d["live"])'
echo "Mia arm=$ARM up. Restart proxy to reset its state: systemctl --user restart spark-fastfail-proxy"
