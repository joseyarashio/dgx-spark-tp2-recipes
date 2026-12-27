#!/bin/bash
set -euo pipefail
export TF_DS_PROMPT_ALIAS=1
export TF_DS_STREAMS=8
export TF_DS_X3GM=1  # round3 x3gm (rank1 runs prompt chunks too: same env on both ranks)
export MALLOC_ARENA_MAX=4  # parity with rank0 (glibc per-thread arena cap)
export NCCL_MAX_NCHANNELS=4  # memtrim stage 1 (MiaAI v1.5.2 ENGINE_NCCL_TRIM): 128 -> 29 NCCL shm maps, +1.6 GiB a node
export NCCL_BUFFSIZE=2097152
export NCCL_PROTO=Simple
exec /home/joseyarashio/TensorFold-dsv41-zig/out.p26/bin/tf-dsv41-lanes \
  /home/joseyarashio/models/DeepSeek-V4.1-Flash-1214-EXL3-2.9bpw-nixlab \
  /home/joseyarashio/.cache/dsv41-1214-rank-cache/tf-ds-rank \
  1 2 10.100.184.2 29620 \
  /home/joseyarashio/dsv41-1214-kit \
  --engram /home/joseyarashio/dsv41-engram-1214 \
  --token-map /home/joseyarashio/.cache/dsv41-1017-rank-cache/dsv41_token_map.json \
  --vision-bias /home/joseyarashio/dsv41-1214-kit/vision/gate_bias_vl.safetensors \
  --pool 2097152 --rdma rocep1s0f1,roceP2p1s0f1 \
  --graphs 1 --side 1 --prefetch 1 --aio 1 \
  --streams 8
