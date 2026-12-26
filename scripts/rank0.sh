#!/bin/bash
set -euo pipefail
export TF_SEED_RANDOM=1
export TF_TOP_K_MAX=56
export TF_DS_PROMPT_ALIAS=1
export TF_FILL_CHUNKS=2
export TF_FILL_FIRST=2
export TF_FILL_CUT_IN=8192
export TF_DS_STREAMS=8
export TF_DS_WINDOW=2097152
export MALLOC_ARENA_MAX=4  # glibc kept 49 x 64 MiB per-thread arenas (1.6 GiB RSS) on rank0 after a day of requests; rank1 uses 75 MiB
export TF_LEARN_TTL_S=0  # no time expiry; the 200 GB (--learn-gib 186.26) LRU cap is the only eviction
DROP_REASONING_FLAG=""
if [ "${DROP_REASONING_HISTORY:-1}" = "1" ]; then
    DROP_REASONING_FLAG="--drop-reasoning-history --keep-last-n-reasoning 2"
fi
export TF_DS_X3GM=1  # round3 x3gm (TF_DS_X3GM: x3gm routed experts in prompt chunks)
export NCCL_MAX_NCHANNELS=4  # memtrim stage 1 (MiaAI v1.5.2 ENGINE_NCCL_TRIM): 128 -> 29 NCCL shm maps, +1.6 GiB a node
export NCCL_BUFFSIZE=2097152
export NCCL_PROTO=Simple
exec /home/joseyarashio/TensorFold-dsv41-zig/out.p26/native/bin/tensorfold-native serve \
  /home/joseyarashio/models/DeepSeek-V4.1-Flash-1214-EXL3-2.9bpw-nixlab \
  --host 0.0.0.0 --port 8888 --name DeepSeek-V4.1-Flash-1214-TF \
  --alias DeepSeek-V4.1-Flash-TF \
  --alias current \
  --context 1048576 --parallel 8 --thinking --max-tokens 32768 --loop-guard \
  $DROP_REASONING_FLAG \
  --prompt-cache-gib 2.0 \
  --learn --learn-dir /home/joseyarashio/.cache/dsv41-nvme-imprint-1214 --learn-gib 186.26 \
  --temperature 0.30 --top-p 0.95 --top-k 20 --backend cuda
