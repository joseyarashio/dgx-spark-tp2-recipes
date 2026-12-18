# Phase A (round 3) local.sh for the MiaAI-Lab v1.4.5 recipe on our pair. NOT RUN YET (Phase B only).
# Head = Node1 10.100.184.2 (rank 0), worker = Node2 10.100.184.1 (rank 1). Lossless profile: see PHASE_A_REPORT.md §3.
# Every knob here is listed in the report with its lossless/lossy status per Mia's docs + engine source.

# ---------------------------------------------------------------- the two Sparks
WORKER=joseyarashio@10.100.184.1
FABRIC_PEER=10.100.184.1          # worker's CX7 address on rail 0 (enP2p1s0f1np1 on Node2 <-> enp1s0f0np0 on Node1)
MASTER_PORT=29571                 # differs from prod TF_PORT 29620; both stacks never run together anyway

# ---------------------------------------------------------------- checkpoint (see report §1: arm choice)
# Arm M-mia (Mia's own pack, required for a like-for-like reproduction of their numbers):
# MODEL_DIR=/home/joseyarashio/models/DeepSeek-V4.1-Flash-1214-EXL3-v3-2.9bpw
# WORKER_MODEL_DIR=/home/joseyarashio/models/DeepSeek-V4.1-Flash-1214-EXL3-v3-2.9bpw
# Arm M-nix (Mia engine on OUR nixlab pack; isolates engine vs weights). Needs the 43 shards copied to Node2 first.
MODEL_DIR=/home/joseyarashio/models/DeepSeek-V4.1-Flash-1214-EXL3-2.9bpw-nixlab   # B1: nix arm active
WORKER_MODEL_DIR=/home/joseyarashio/mia-ab/models/nixlab   # NEVER the prod Node2 dir (prepare.sh rsync --delete)

# Engram 47/48: same deepseek-ai revision 1589ebaa as ours (sha-checked); prepare.sh packs from the HF cache layout,
# so point HF_CACHE at a dir where hub/models--deepseek-ai--DeepSeek-V4.1-Flash-1214/snapshots/1589ebaa... holds
# hardlinks/symlinks to /home/joseyarashio/dsv41-engram-1214 (made by mia-ab/prep_engram_cache.sh; no download).
HF_CACHE=/home/joseyarashio/mia-ab/hf-cache
CACHE_ROOT=/home/joseyarashio/mia-ab/cache         # engram packs (~94 GiB/rank), assets, /prepared, sessions, logs
STATE_DIR=/home/joseyarashio/mia-ab/state
# B1: base = our local tensorfold-glm53:v0.6.0 (= nvcr pytorch:26.07, CUDA 13.3; no pull). IMAGE is derived from
# image_hash() (which includes BASE_IMAGE) -> tensorfold-dsv41:dsv41-mul1-tp2-d65763efadaf
BASE_IMAGE=tensorfold-glm53:v0.6.0

# ---------------------------------------------------------------- serving (match prod where the engine allows)
PORT=8888
SERVED_NAME=DeepSeek-V4.1-Flash-1214-TF            # + --alias DeepSeek-V4.1-Flash-TF --alias current via start-mia.sh
CONTEXT=1048576
POOL_TOKENS=2097152          # prod TF_DS_WINDOW 2097152; Mia default 1572864 (lower it if PoolDoesNotFit)
PARALLEL=8                   # prod --parallel 8 (Mia default 4; PARALLEL<=16 allowed by start.sh:198)
MAX_TOKENS=32768
THINKING=1
REASONING_EFFORT=high
LOOP_GUARD=1                 # prod --loop-guard
API_KEY=0                    # prod has no key; /health must stay detailed for the proxy/watchdog
VISION=1
VISION_ON_WORKER=0

# ---------------------------------------------------------------- lossless profile
EXPERT_TOPP=                 # empty = no backbone MoE top-p pruning (Mia default 0.85 is lossy: README.md:150)
DS_EXPERT_TOPP=              # unset: no DSpark MoE pruning (draft-only anyway)
PF_DENSE_FP8=0               # 0 = no FP8 E4M3 re-quantisation of activations in prefill dense GEMMs (0026 cvt.rn.satfinite.e4m3)
PF_DENSE=fused               # fused EXL3 dense prefill, f16 MMA path (0019/0032 "bit-exact")
EMC=0                        # exact-maximal-coupling sampler off (Mia default 0)
MARKOV_FP8=0                 # draft-head FP8 W2: draft proposals only; target sampling still verifies -> kept 0 for a clean lossless arm
GM_V2=1
GM_V3=1                      # x3gm fused EXL3 experts (the main prefill gain); differs in fp summation order vs our grouped_mma
PF_4K=0                      # step 2 option (4096-row passes, lossless claim) - only after the base arm passes
GM_GU2=0                     # step 2 option
PF_WS_SHARE=0
PREFILL_PIECES=1
SESSIONS=1
SESSION_SLOTS=1
SPARK_ATTIC=0                # atticd not installed on either node (/run/spark-attic missing)
MIN_AVAIL_GIB=110
MEMGUARD_GIB=2.0
