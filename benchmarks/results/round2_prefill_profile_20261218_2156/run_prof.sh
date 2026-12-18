#!/bin/bash
# Round 2 prefill profile: one tf-dsv41-lanes --profile 2 pair (rank1 on Node2, rank0 here) in temp containers.
# usage: run_prof.sh TAG REQFILE [nsys]
# Prod (dsv41-rank0/1) must already be stopped. Mirrors start-dsv41.sh docker flags and rank0.sh/rank1.sh args/envs.
set -uo pipefail
TAG="$1"; REQ="$2"; NSYS="${3:-}"
D="$(cat /home/joseyarashio/.cache/round2-profile/RESULTS_DIR)"
W=10.100.184.1; HEAD_IP=10.100.184.2; PORT=29620
IMAGE=tensorfold-glm53:v0.6.0
MODEL=/home/joseyarashio/models/DeepSeek-V4.1-Flash-1214-EXL3-2.9bpw-nixlab
CACHE=/home/joseyarashio/.cache/dsv41-1214-rank-cache/tf-ds-rank
KIT=/home/joseyarashio/dsv41-1214-kit
ENGRAM=/home/joseyarashio/dsv41-engram-1214
TMAP=/home/joseyarashio/.cache/dsv41-1017-rank-cache/dsv41_token_map.json
BIN0=/home/joseyarashio/.cache/round2-profile/out/bin/tf-dsv41-lanes
BIN1=/home/joseyarashio/.cache/round2-profile/tf-dsv41-lanes
GID_PY=/home/joseyarashio/.cache/dsv41-1017-logs/roce_gid.py
HG="$(python3 $GID_PY rocep1s0f0,roceP2p1s0f0)" || { echo "head GID fail"; exit 1; }
WG="$(ssh -o BatchMode=yes joseyarashio@$W "python3 $GID_PY rocep1s0f1,roceP2p1s0f1")" || { echo "worker GID fail"; exit 1; }
[ "$HG" = "$WG" ] || { echo "GID differ $HG $WG"; exit 1; }
G=$HG; echo "GID $G"
COMMON_FLAGS="--gpus all --network host --ipc host --ulimit memlock=-1 --ulimit stack=67108864 --cap-add IPC_LOCK --device /dev/infiniband -v /home/joseyarashio:/home/joseyarashio --cpuset-cpus=5-9,15-19 --entrypoint /opt/nvidia/nvidia_entrypoint.sh"
ARGS_TAIL="--engram $ENGRAM --token-map $TMAP --vision-bias $KIT/vision/gate_bias_vl.safetensors --pool 2097152 --graphs 1 --side 1 --prefetch 1 --aio 1 --streams 8 --profile 2"
L1="$D/raw/${TAG}_rank1.log"; L0="$D/raw/${TAG}_rank0.log"
ssh -o BatchMode=yes joseyarashio@$W "mkdir -p $D/raw; docker run -d --rm --name dsv41-prof-r1 $COMMON_FLAGS \
  -e TF_DS_REPLAY_FLOOR=1 -e TF_DS_STREAMS=8 -e TF_DS_PROMPT_ALIAS=1 \
  -e NCCL_IB_HCA=rocep1s0f1,roceP2p1s0f1 -e NCCL_IB_GID_INDEX=$G -e NCCL_SOCKET_IFNAME=enp1s0f1np1 -e TF_RDMA_GID_INDEX=$G \
  $IMAGE /bin/bash -lc '$BIN1 $MODEL $CACHE 1 2 $HEAD_IP $PORT $KIT $ARGS_TAIL --rdma rocep1s0f1,roceP2p1s0f1 > $L1 2>&1'"
sleep 2
PRE=""
if [ "$NSYS" = "nsys" ]; then PRE="nsys profile -t cuda-sw --cuda-flush-interval=1000 -o $D/raw/${TAG}_rank0 --force-overwrite true"; fi
docker run -d --rm --name dsv41-prof-r0 $COMMON_FLAGS \
  -e TF_DS_REPLAY_FLOOR=1 -e TF_DS_STREAMS=8 -e TF_DS_PROMPT_ALIAS=1 -e MALLOC_ARENA_MAX=4 \
  -e TF_RDMA_GID_INDEX=$G -e NCCL_IB_HCA=rocep1s0f0,roceP2p1s0f0 -e NCCL_IB_GID_INDEX=$G -e NCCL_SOCKET_IFNAME=enp1s0f0np0 \
  -e TENSORFOLD_CUDA_KERNELS=$KIT/aot \
  $IMAGE /bin/bash -lc "$PRE $BIN0 $MODEL $CACHE 0 2 $HEAD_IP $PORT $KIT --requests $REQ --parallel 1 $ARGS_TAIL --rdma rocep1s0f0,roceP2p1s0f0 > $L0 2>&1"
echo "started $TAG $(date +%T)"
