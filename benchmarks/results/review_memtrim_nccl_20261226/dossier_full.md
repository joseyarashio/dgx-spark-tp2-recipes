# Operator position
Adopt item 1 (NCCL trim: NCCL_MAX_NCHANNELS=4, NCCL_BUFFSIZE=2097152, NCCL_PROTO=Simple on both ranks, env only, served p26 binaries unchanged) into production rank0.sh/rank1.sh, then a production window: restart once with the served --learn-dir, 1 h full regression (run_p26_fullreg.sh flow: OmniScenario-1h standard + 30-q bank + thinking matrix + main load, decode gate x3, 10 min idle tail) compared with p26_fullreg_20261221_1925. Do not adopt item 2 (malloc thresholds; NO_GAIN in a 40 min arm). Do NOT also apply MALLOC changes.

# Context
- Cluster: two DGX Spark GB10 (128 GB unified LPDDR5X each, ~121 GiB visible), TP=2 DeepSeek-V4.1-Flash-1214 EXL3 2.9bpw, native Zig engine fork (p26), rank0 tensorfold-native serve on node 1, rank1 tf-dsv41-lanes on node 2, inside tensorfold-glm53:v0.6.0 (NCCL 2.30.7, NCCL_NET_PLUGIN=spcx HPC-X Spectrum-X plugin), 2 RoCE rails per node (NCCL_IB_HCA two HCAs), --parallel 8, KV pool 2,097,152 tokens, --context 1M.
- Idea source: MiaAI-Lab DeepSeek-V4.1-Flash-1214-2x-DGX-Sparks recipe v1.5.2 'ENGINE_NCCL_TRIM=1' (their claim: 128 NET/IB connections, 1,177 MiB /dev/zero shmem + IB QP/MR slab per Spark, capped to 8; NCCL_PROTO=Simple only when COMM_BACKEND=roce since RoCE handles decode and <=1 MiB collectives). Their engine is TensorFold @83b5b7f1 + their patches; ours is a different fork; only the env idea is borrowed.
- Unified memory: host MemAvailable is the headroom metric for the engine (GPU allocations come from the same RAM). Before this run the head node sat at 4.2 GiB MemAvailable after a day of serving; proxy prefill admission barrier and memguard floors key on it.
- Production clients kept using :8889 during the A/B (as in previous ABBAs), so main-load completed counts include external load noise.
- Known served path facts (source below): NCCL is used for prompt-pass all-gathers (attention partial gather n*hidden fp32 per chunk, Engram/kv gathers, head logits gather) and for decode-size gathers only when a slice does not fit the RDMA ring slot (ring_bytes 5,941,952) or count%4!=0; decode gathers go over the RDMA ring (TF_RDMA_DEVICES). Ring setup itself exchanges infos via NCCL allGather once at start. Engine reductions are all-gather + rank-ordered add, so NCCL protocol/channel choice should not change bytes (exactness test confirmed 5/5 shas in every arm).
- Prefills per arm with >=8K uncached tokens (rank0 done lines): r1_base 45, r2_nccl 45, r5_nccl 38, r6_base 51; max prompt per arm ~252K tokens in all arms. No NCCL WARN/error lines in any arm's rank logs.


# Predeclared gates (commit c3274fc 2026-12-25 13:58:16 +0800; runner started 13:58:44)
# Memory trim stage 1 (MiaAI v1.5.2 env-only items) — predeclared gates

Written and committed before `benchmarks/run_memtrim_abccba.sh` runs. Verdict script: `benchmarks/memtrim_verdict.py`.

## What is tested (env only, no rebuild; served binaries p26 2534a882 / 79a3e243 in every arm)
- Item 1 `nccl` (MiaAI `ENGINE_NCCL_TRIM=1`): both ranks `NCCL_MAX_NCHANNELS=4`, `NCCL_BUFFSIZE=2097152`,
  `NCCL_PROTO=Simple`. Mechanism checked on the live pair before the run: each rank maps 128 x 9.19 MiB `/dev/zero`
  (RssShmem 1.23 GiB rank0, 1.23 GiB rank1). In this engine NCCL carries only the prompt pass all-gathers
  (`comm.zig` allGather of fp32 partials, added in rank order on every rank), decode gathers use the RDMA ring
  (`TF_RDMA_DEVICES`), so output bytes should not change; prefill bandwidth may.
- Item 2 `malloc` (MiaAI `ENGINE_MALLOC_TUNING=1`), on top of item 1: both ranks `MALLOC_ARENA_MAX=2` (rank0 was 4,
  rank1 unset), `MALLOC_MMAP_THRESHOLD_=131072`, `MALLOC_TRIM_THRESHOLD_=131072`. Live heap before: rank0 1.35 GiB,
  rank1 0.52 GiB.

Not in this stage: `TF_DSV41_ARENA=pack`, `EX_STACKS`, `STREAM_LAZY` (engine code not in our fork; stage 2 port).

## Protocol (ABCCBA, one session)
r1 base -> r2 nccl -> r3 nccl+malloc -> r4 nccl+malloc -> r5 nccl -> r6 base. Item 1 = arms {r2,r5} vs {r1,r6};
item 2 = {r3,r4} vs {r2,r5}. Every arm: restart both ranks, own EMPTY scratch learn dir, same seeds.
Per arm: env + md5 check -> 60 s settle -> idle snapshot (MemAvailable, Shmem, rank RssShmem/RssAnon/heap) ->
quiet -> exactness (5 types) -> vision probe (4) -> cold prefill reps (8K x5, 32K x3, :8888, idle-gated) ->
3 min idle -> mem_sampler 1 s both nodes + OmniScenario main load only (20 min, SCN_SEED 20261226, S8 on) -> 60 s
tail -> decode gate --reps 3 -> rank logs. A0 = exactness on the served pair before the first restart.
Production clients keep using :8889 during the run (as in every previous ABBA). Served scripts restored at the end.

## Gates per item (X = candidate arms, Y = reference arms; "mean" = mean of the two arms)
- Hard: every arm exactness 5/5 == A0; live md5 == p26 on both ranks; candidate env present in both ranks'
  /proc environ and absent in reference arms; crash lines 0; start ok.
- Mechanism (item 1 only): candidate rank RssShmem mean at least 0.8 GiB lower than reference on BOTH ranks.
- Memory gain (the target): idle MemAvailable per node, effect = mean X - mean Y.
  GAIN on a node if effect > 0.2 GiB and both X arms above both Y arms. Item 1 needs GAIN on both nodes.
  Item 2 needs GAIN on at least one node and no node with COSTS_MEMORY.
  Scenario window (mem_sampler min and median): COSTS_MEMORY on a node if both X arms' min AND median are below both
  Y arms' and (mean Y min - mean X min) > 0.3 GiB -> fail.
- Correctness every arm: S8 fingerprint wrong 0, engine failures 0, DSML leak with tools 0; vision probe 4/4;
  S5/S6 pooled rate rule (X rate >= Y rate - 1/min(n)).
- Cold prefill: X mean of per-arm medians >= 95% of Y for 8K and 32K; inside A/A spread and not both X arms below both
  Y arms = "not attributed" (not a fail).
- Decode gate: X mean >= 95% of Y on greedy tok/s and MTP acceptance; C2/C4/C8 same, a single concurrency level below
  with the rest passing = "not attributed".
- Capacity: main-load completed X mean >= 85% of Y.

## Verdict per item
KEEP_CANDIDATE if hard + mechanism + memory gain + correctness + speed + capacity pass. NO_GAIN if everything else
passes but the memory gain rule does not (not adopted: no gain, no change). Otherwise HOLD with the failing items.
Item 2 is only read if item 1 is KEEP_CANDIDATE (it is measured on top of item 1).
Next step after KEEP_CANDIDATE: Fable 5.2 + Astra 6.3 dual review, then owner decision and a production window
(served learn dir, 1 h full regression). Serving: original scripts restored at the end in every case.


# Verdict output (memtrim_verdict.py on results/memtrim_abccba_20261225_1358)
### item nccl: verdict KEEP_CANDIDATE fails []
correctness {'S8_engine_dsml_zero': True, 'S5': True, 'S6': True, 'vision_4of4': True} speed {'cold_8k': True, 'cold_32k': True, 'decode': True, 'capacity': True}
- RssShmem n1: ref 1.229 cand 0.135 GiB
- RssShmem n2: ref 1.229 cand 0.136 GiB
- idle MemAvailable n1: ref [5.989, 5.951] cand [7.578, 7.596] effect +1.617 GiB A/A 0.038 -> GAIN
-   n1 RssAnon: ref [1.057, 1.057] cand [0.996, 0.996]
-   n1 heap: ref [0.262, 0.262] cand [0.26, 0.26]
-   n1 zero_rss: ref [1.197, 1.197] cand [0.104, 0.104]
-   n1 Shmem: ref [1.23, 1.23] cand [0.136, 0.136]
- idle MemAvailable n2: ref [6.897, 6.908] cand [8.488, 8.504] effect +1.593 GiB A/A 0.016 -> GAIN
-   n2 RssAnon: ref [0.969, 0.968] cand [0.909, 0.909]
-   n2 heap: ref [0.145, 0.145] cand [0.144, 0.144]
-   n2 zero_rss: ref [1.197, 1.197] cand [0.104, 0.104]
-   n2 Shmem: ref [1.283, 1.283] cand [0.19, 0.19]
- scenario mem n1: ref min/med [(3.766, 4.276), (3.81, 4.194)] cand [(5.33, 5.905), (5.41, 5.773)]
- scenario mem n2: ref min/med [(4.588, 5.216), (4.411, 5.154)] cand [(6.118, 6.706), (6.59, 6.965)]
- S5 pooled ref 38/38 cand 48/48
- S6 pooled ref 7/7 cand 5/5
- cold 8k: ref [2393.9, 2436.7] cand [2455.2, 2401.0] ratio 1.005 A/A 54.2
- cold 32k: ref [2470.0, 2400.0] cand [2469.0, 2468.1] ratio 1.014 A/A 70.0
- decode sweep_greedy_tps: ref 88.09 cand 87.98 (0.999)
- decode sweep_mtp_accept: ref 0.7373 cand 0.7373 (1.000)
- decode c2_agg: ref 115.17500000000001 cand 117.07499999999999 (1.016)
- decode c4_agg: ref 147.325 cand 149.10500000000002 (1.012)
- decode c8_agg: ref 154.51 cand 156.89999999999998 (1.015)
- main completed ref [247, 306] cand [239, 281]
### item malloc: verdict NO_GAIN fails ['memory_gain']
correctness {'S8_engine_dsml_zero': True, 'S5': True, 'S6': True, 'vision_4of4': True} speed {'cold_8k': True, 'cold_32k': True, 'decode': True, 'capacity': True}
- idle MemAvailable n1: ref [7.578, 7.596] cand [7.574, 7.153] effect -0.223 GiB A/A 0.421 -> no gain
-   n1 RssAnon: ref [0.996, 0.996] cand [0.976, 0.977]
-   n1 heap: ref [0.26, 0.26] cand [0.058, 0.059]
-   n1 zero_rss: ref [0.104, 0.104] cand [0.104, 0.104]
-   n1 Shmem: ref [0.136, 0.136] cand [0.136, 0.136]
- idle MemAvailable n2: ref [8.488, 8.504] cand [8.449, 8.532] effect -0.005 GiB A/A 0.083 -> no gain
-   n2 RssAnon: ref [0.909, 0.909] cand [0.897, 0.897]
-   n2 heap: ref [0.144, 0.144] cand [0.058, 0.058]
-   n2 zero_rss: ref [0.104, 0.104] cand [0.104, 0.104]
-   n2 Shmem: ref [0.19, 0.19] cand [0.19, 0.19]
- scenario mem n1: ref min/med [(5.33, 5.905), (5.41, 5.773)] cand [(5.6, 5.997), (5.697, 5.98)]
- scenario mem n2: ref min/med [(6.118, 6.706), (6.59, 6.965)] cand [(6.071, 6.514), (6.213, 6.564)]
- S5 pooled ref 48/48 cand 52/52
- S6 pooled ref 5/5 cand 3/4
- cold 8k: ref [2455.2, 2401.0] cand [2387.3, 2396.8] ratio 0.985 A/A 54.2
- cold 32k: ref [2469.0, 2468.1] cand [2461.2, 2455.6] ratio 0.996 A/A 5.6
- decode sweep_greedy_tps: ref 87.98 cand 89.125 (1.013)
- decode sweep_mtp_accept: ref 0.7373 cand 0.7373 (1.000)
- decode c2_agg: ref 117.07499999999999 cand 116.055 (0.991)
- decode c4_agg: ref 149.10500000000002 cand 144.71499999999997 (0.971)
- decode c8_agg: ref 156.89999999999998 cand 157.73000000000002 (1.005)
- main completed ref [239, 281] cand [313, 284]
- arm r1_base: idle n1 {"MemAvailable": 5.989, "Shmem": 1.23, "RssShmem": 1.229, "RssAnon": 1.057, "heap": 0.262, "zero_maps": 149, "env": ["MALLOC_ARENA_MAX=4"]} n2 {"MemAvailable": 6.897, "Shmem": 1.283, "RssShmem": 1.229, "RssAnon": 0.969, "heap": 0.145, "zero_maps": 149, "env": []}; cold {'8k': {'n': 5, 'median': 2393.9, 'min': 2273.7, 'max': 2464.2}, '32k': {'n': 3, 'median': 2470.0, 'min': 2406.0, 'max': 2477.6}}; decode {"verdict": null, "sweep_greedy_tps": 87.18, "sweep_mtp_accept": 0.7373, "c2_agg": 115.43, "c4_agg": 147.67, "c8_agg": 152.54}; scenario {'main_completed': 247, 'main_429': 1, 'engine_failures': 0, 'dsml_tools': 0, 'abort': [], 'S5': '16/16', 'S6': '3/3', 'S8_wrong': [0, 19]}; scen mem {'n1': {'n': 1290, 'min': 3.766, 'median': 4.276}, 'n2': {'n': 1289, 'min': 4.588, 'median': 5.216}}
- arm r2_nccl: idle n1 {"MemAvailable": 7.578, "Shmem": 0.136, "RssShmem": 0.135, "RssAnon": 0.996, "heap": 0.26, "zero_maps": 29, "env": ["MALLOC_ARENA_MAX=4", "NCCL_BUFFSIZE=2097152", "NCCL_MAX_NCHANNELS=4", "NCCL_PROTO=Simple"]} n2 {"MemAvailable": 8.488, "Shmem": 0.19, "RssShmem": 0.136, "RssAnon": 0.909, "heap": 0.144, "zero_maps": 29, "env": ["NCCL_BUFFSIZE=2097152", "NCCL_MAX_NCHANNELS=4", "NCCL_PROTO=Simple"]}; cold {'8k': {'n': 5, 'median': 2455.2, 'min': 2392.7, 'max': 2461.9}, '32k': {'n': 3, 'median': 2469.0, 'min': 2459.5, 'max': 2471.1}}; decode {"verdict": null, "sweep_greedy_tps": 87.42, "sweep_mtp_accept": 0.7373, "c2_agg": 116.35, "c4_agg": 148.06, "c8_agg": 157.32}; scenario {'main_completed': 239, 'main_429': 0, 'engine_failures': 0, 'dsml_tools': 0, 'abort': [], 'S5': '20/20', 'S6': '3/3', 'S8_wrong': [0, 15]}; scen mem {'n1': {'n': 1298, 'min': 5.33, 'median': 5.905}, 'n2': {'n': 1297, 'min': 6.118, 'median': 6.706}}
- arm r3_nm: idle n1 {"MemAvailable": 7.574, "Shmem": 0.136, "RssShmem": 0.135, "RssAnon": 0.976, "heap": 0.058, "zero_maps": 29, "env": ["MALLOC_ARENA_MAX=2", "MALLOC_MMAP_THRESHOLD_=131072", "MALLOC_TRIM_THRESHOLD_=131072", "NCCL_BUFFSIZE=2097152", "NCCL_MAX_NCHANNELS=4", "NCCL_PROTO=Simple"]} n2 {"MemAvailable": 8.449, "Shmem": 0.19, "RssShmem": 0.135, "RssAnon": 0.897, "heap": 0.058, "zero_maps": 29, "env": ["MALLOC_ARENA_MAX=2", "MALLOC_MMAP_THRESHOLD_=131072", "MALLOC_TRIM_THRESHOLD_=131072", "NCCL_BUFFSIZE=2097152", "NCCL_MAX_NCHANNELS=4", "NCCL_PROTO=Simple"]}; cold {'8k': {'n': 5, 'median': 2387.3, 'min': 2246.6, 'max': 2393.4}, '32k': {'n': 3, 'median': 2461.2, 'min': 2460.8, 'max': 2465.1}}; decode {"verdict": null, "sweep_greedy_tps": 89.12, "sweep_mtp_accept": 0.7373, "c2_agg": 119.19, "c4_agg": 143.67, "c8_agg": 159.61}; scenario {'main_completed': 313, 'main_429': 0, 'engine_failures': 0, 'dsml_tools': 0, 'abort': [], 'S5': '26/26', 'S6': '1/2', 'S8_wrong': [0, 25]}; scen mem {'n1': {'n': 1446, 'min': 5.6, 'median': 5.997}, 'n2': {'n': 1445, 'min': 6.071, 'median': 6.514}}
- arm r4_nm: idle n1 {"MemAvailable": 7.153, "Shmem": 0.136, "RssShmem": 0.135, "RssAnon": 0.977, "heap": 0.059, "zero_maps": 29, "env": ["MALLOC_ARENA_MAX=2", "MALLOC_MMAP_THRESHOLD_=131072", "MALLOC_TRIM_THRESHOLD_=131072", "NCCL_BUFFSIZE=2097152", "NCCL_MAX_NCHANNELS=4", "NCCL_PROTO=Simple"]} n2 {"MemAvailable": 8.532, "Shmem": 0.19, "RssShmem": 0.135, "RssAnon": 0.897, "heap": 0.058, "zero_maps": 29, "env": ["MALLOC_ARENA_MAX=2", "MALLOC_MMAP_THRESHOLD_=131072", "MALLOC_TRIM_THRESHOLD_=131072", "NCCL_BUFFSIZE=2097152", "NCCL_MAX_NCHANNELS=4", "NCCL_PROTO=Simple"]}; cold {'8k': {'n': 5, 'median': 2396.8, 'min': 2372.0, 'max': 2397.3}, '32k': {'n': 3, 'median': 2455.6, 'min': 2454.0, 'max': 2458.3}}; decode {"verdict": null, "sweep_greedy_tps": 89.13, "sweep_mtp_accept": 0.7373, "c2_agg": 112.92, "c4_agg": 145.76, "c8_agg": 155.85}; scenario {'main_completed': 284, 'main_429': 1, 'engine_failures': 0, 'dsml_tools': 0, 'abort': [], 'S5': '26/26', 'S6': '2/2', 'S8_wrong': [0, 19]}; scen mem {'n1': {'n': 1459, 'min': 5.697, 'median': 5.98}, 'n2': {'n': 1458, 'min': 6.213, 'median': 6.564}}
- arm r5_nccl: idle n1 {"MemAvailable": 7.596, "Shmem": 0.136, "RssShmem": 0.135, "RssAnon": 0.996, "heap": 0.26, "zero_maps": 29, "env": ["MALLOC_ARENA_MAX=4", "NCCL_BUFFSIZE=2097152", "NCCL_MAX_NCHANNELS=4", "NCCL_PROTO=Simple"]} n2 {"MemAvailable": 8.504, "Shmem": 0.19, "RssShmem": 0.136, "RssAnon": 0.909, "heap": 0.144, "zero_maps": 29, "env": ["NCCL_BUFFSIZE=2097152", "NCCL_MAX_NCHANNELS=4", "NCCL_PROTO=Simple"]}; cold {'8k': {'n': 5, 'median': 2401.0, 'min': 2214.6, 'max': 2460.0}, '32k': {'n': 3, 'median': 2468.1, 'min': 2465.1, 'max': 2468.2}}; decode {"verdict": null, "sweep_greedy_tps": 88.54, "sweep_mtp_accept": 0.7373, "c2_agg": 117.8, "c4_agg": 150.15, "c8_agg": 156.48}; scenario {'main_completed': 281, 'main_429': 0, 'engine_failures': 0, 'dsml_tools': 0, 'abort': [], 'S5': '28/28', 'S6': '2/2', 'S8_wrong': [0, 22]}; scen mem {'n1': {'n': 1430, 'min': 5.41, 'median': 5.773}, 'n2': {'n': 1429, 'min': 6.59, 'median': 6.965}}
- arm r6_base: idle n1 {"MemAvailable": 5.951, "Shmem": 1.23, "RssShmem": 1.229, "RssAnon": 1.057, "heap": 0.262, "zero_maps": 149, "env": ["MALLOC_ARENA_MAX=4"]} n2 {"MemAvailable": 6.908, "Shmem": 1.283, "RssShmem": 1.229, "RssAnon": 0.968, "heap": 0.145, "zero_maps": 149, "env": []}; cold {'8k': {'n': 5, 'median': 2436.7, 'min': 2388.5, 'max': 2458.0}, '32k': {'n': 3, 'median': 2400.0, 'min': 2347.0, 'max': 2452.5}}; decode {"verdict": null, "sweep_greedy_tps": 89.0, "sweep_mtp_accept": 0.7373, "c2_agg": 114.92, "c4_agg": 146.98, "c8_agg": 156.48}; scenario {'main_completed': 306, 'main_429': 0, 'engine_failures': 0, 'dsml_tools': 0, 'abort': [], 'S5': '22/22', 'S6': '4/4', 'S8_wrong': [0, 22]}; scen mem {'n1': {'n': 1490, 'min': 3.81, 'median': 4.194}, 'n2': {'n': 1489, 'min': 4.411, 'median': 5.154}}

# runner.log (QUIET lines removed, lines cut at 420 chars)
```
2026-12-25 13:58:44 === memtrim ABCCBA start; gates c3274fc 2026-12-25 13:58:16 +0800; n1 4.24 GiB, n2 5.95 GiB ===
2026-12-25 13:58:45 A0 snapshot (served, up since last start) {"n1": {"MemAvailable": 4.24, "Shmem": 1.23, "AnonPages": 3.669, "Cached": 4.403, "SwapUsed": 1.068, "VmRSS": 3.73, "RssAnon": 2.26, "RssShmem": 1.229, "heap": 1.346, "zero_rss": 1.197, "zero_maps": 149, "env": ["MALLOC_ARENA_MAX=4"]}, "n2": {"MemAvailable": 5.954, "Shmem": 1.283, "AnonPages": 2.378, "Cached": 6.168, "SwapUsed": 1.091, "VmRSS": 2.894, "Rss
2026-12-25 13:59:17 A0 exact rc=0 greedy_chat_nothink 200 stop c3ad3e5253a0 greedy_code_nothink 200 stop a5c88d7bef40 greedy_think 200 stop 37b7b4308cd3 sampled_seed_nothink 200 stop e1b812065df7 greedy_tools 200 tool_calls 4d0e81d04e86 
2026-12-25 14:00:52 [r1_base] live 2534a882/79a3e243 (expect 2534a882/79a3e243); n1 5.50 GiB, n2 6.81 GiB
2026-12-25 14:01:53 [r1_base] idle snapshot {"n1": {"MemAvailable": 5.989, "Shmem": 1.23, "AnonPages": 2.454, "Cached": 5.842, "SwapUsed": 1.068, "VmRSS": 2.52, "RssAnon": 1.057, "RssShmem": 1.229, "heap": 0.262, "zero_rss": 1.197, "zero_maps": 149, "env": ["MALLOC_ARENA_MAX=4"]}, "n2": {"MemAvailable": 6.897, "Shmem": 1.283, "AnonPages": 1.948, "Cached": 6.811, "SwapUsed": 1.091, "VmRSS": 2.433, "RssAnon": 0.969, "R
2026-12-25 14:02:25 [r1_base] exactness vs A0: 5/5
2026-12-25 14:02:34 [r1_base] vision rc=0 === Running Synthetic Vision Challenge Probe === [Challenge 1: Circle/Red] Shape: circle, Color: red  [Challenge 2: Square/Green] Shape: square, Color: green  [Challenge 3: Count Quadrants] 4  [Challe
2026-12-25 14:04:44 [r1_base] cold rc=0 SUMMARY {"8k": {"n": 5, "median": 2393.9, "min": 2273.7, "max": 2464.2}, "32k": {"n": 3, "median": 2470.0, "min": 2406.0, "max": 2477.6}}
2026-12-25 14:07:44 [r1_base] idle 3 min done; n1 5.33 GiB, n2 6.17 GiB
2026-12-25 14:29:15 [r1_base] scenario rc=0 ([14:29:14 + 21.5m] run_done {"elapsed_min": 21.5, "abort": []}); n1 4.09 GiB, n2 4.58 GiB
2026-12-25 14:30:16 [r1_base] summary rc=0
2026-12-25 14:34:15 [r1_base] decode gate rc=0 ({"verdict": "pass", "sweep_prompts_clean": 9, "sweep_greedy_tps": 87.18, "sweep_mtp_accept": 0.7373, "sweep_greedy_min": 81.68, "sweep_greedy_max": 96.23, "c2_agg": 115.43, "c2_streams_ok": true, "c4_agg": 147.67, "c4_streams_ok": true, "c8_agg": 152.54, "c8_s)
2026-12-25 14:34:16 [r1_base] crash lines rank0 0 rank1 0; restarts rank0 0 rank1 0
2026-12-25 14:35:40 [r2_nccl] live 2534a882/79a3e243 (expect 2534a882/79a3e243); n1 7.43 GiB, n2 8.29 GiB
2026-12-25 14:36:41 [r2_nccl] idle snapshot {"n1": {"MemAvailable": 7.578, "Shmem": 0.136, "AnonPages": 2.364, "Cached": 5.571, "SwapUsed": 1.071, "VmRSS": 1.353, "RssAnon": 0.996, "RssShmem": 0.135, "heap": 0.26, "zero_rss": 0.104, "zero_maps": 29, "env": ["MALLOC_ARENA_MAX=4", "NCCL_BUFFSIZE=2097152", "NCCL_MAX_NCHANNELS=4", "NCCL_PROTO=Simple"]}, "n2": {"MemAvailable": 8.488, "Shmem": 0.19, "AnonPages": 1.88, "Cac
2026-12-25 14:37:14 [r2_nccl] exactness vs A0: 5/5
2026-12-25 14:37:22 [r2_nccl] vision rc=0 === Running Synthetic Vision Challenge Probe === [Challenge 1: Circle/Red] Shape: circle, Color: red  [Challenge 2: Square/Green] Shape: square, Color: green  [Challenge 3: Count Quadrants] 4  [Challe
2026-12-25 14:39:31 [r2_nccl] cold rc=0 SUMMARY {"8k": {"n": 5, "median": 2455.2, "min": 2392.7, "max": 2461.9}, "32k": {"n": 3, "median": 2469.0, "min": 2459.5, "max": 2471.1}}
2026-12-25 14:42:31 [r2_nccl] idle 3 min done; n1 6.90 GiB, n2 8.13 GiB
2026-12-25 15:04:11 [r2_nccl] scenario rc=0 ([15:04:10 + 21.6m] run_done {"elapsed_min": 21.6, "abort": []}); n1 5.62 GiB, n2 6.21 GiB
2026-12-25 15:05:12 [r2_nccl] summary rc=0
2026-12-25 15:09:09 [r2_nccl] decode gate rc=0 ({"verdict": "pass", "sweep_prompts_clean": 9, "sweep_greedy_tps": 87.42, "sweep_mtp_accept": 0.7373, "sweep_greedy_min": 80.78, "sweep_greedy_max": 95.75, "c2_agg": 116.35, "c2_streams_ok": true, "c4_agg": 148.06, "c4_streams_ok": true, "c8_agg": 157.32, "c8_s)
2026-12-25 15:09:10 [r2_nccl] crash lines rank0 0 rank1 0; restarts rank0 0 rank1 0
2026-12-25 15:10:35 [r3_nm] live 2534a882/79a3e243 (expect 2534a882/79a3e243); n1 7.25 GiB, n2 8.38 GiB
2026-12-25 15:11:36 [r3_nm] idle snapshot {"n1": {"MemAvailable": 7.574, "Shmem": 0.136, "AnonPages": 2.371, "Cached": 5.921, "SwapUsed": 1.071, "VmRSS": 1.347, "RssAnon": 0.976, "RssShmem": 0.135, "heap": 0.058, "zero_rss": 0.104, "zero_maps": 29, "env": ["MALLOC_ARENA_MAX=2", "MALLOC_MMAP_THRESHOLD_=131072", "MALLOC_TRIM_THRESHOLD_=131072", "NCCL_BUFFSIZE=2097152", "NCCL_MAX_NCHANNELS=4", "NCCL_PROTO=Simple"]}, "n2
2026-12-25 15:12:09 [r3_nm] exactness vs A0: 5/5
2026-12-25 15:12:17 [r3_nm] vision rc=0 === Running Synthetic Vision Challenge Probe === [Challenge 1: Circle/Red] Shape: circle, Color: red  [Challenge 2: Square/Green] Shape: square, Color: green  [Challenge 3: Count Quadrants] 4  [Challe
2026-12-25 15:14:27 [r3_nm] cold rc=0 SUMMARY {"8k": {"n": 5, "median": 2387.3, "min": 2246.6, "max": 2393.4}, "32k": {"n": 3, "median": 2461.2, "min": 2460.8, "max": 2465.1}}
2026-12-25 15:17:27 [r3_nm] idle 3 min done; n1 6.98 GiB, n2 8.14 GiB
2026-12-25 15:41:34 [r3_nm] scenario rc=0 ([15:41:34 + 24.1m] run_done {"elapsed_min": 24.1, "abort": []}); n1 6.11 GiB, n2 6.41 GiB
2026-12-25 15:42:35 [r3_nm] summary rc=0
2026-12-25 15:46:30 [r3_nm] decode gate rc=0 ({"verdict": "pass", "sweep_prompts_clean": 9, "sweep_greedy_tps": 89.12, "sweep_mtp_accept": 0.7373, "sweep_greedy_min": 82.17, "sweep_greedy_max": 96.4, "c2_agg": 119.19, "c2_streams_ok": true, "c4_agg": 143.67, "c4_streams_ok": true, "c8_agg": 159.61, "c8_st)
2026-12-25 15:46:31 [r3_nm] crash lines rank0 0 rank1 0; restarts rank0 0 rank1 0
2026-12-25 15:47:56 [r4_nm] live 2534a882/79a3e243 (expect 2534a882/79a3e243); n1 6.89 GiB, n2 8.48 GiB
2026-12-25 15:48:57 [r4_nm] idle snapshot {"n1": {"MemAvailable": 7.153, "Shmem": 0.136, "AnonPages": 2.357, "Cached": 6.013, "SwapUsed": 1.071, "VmRSS": 1.346, "RssAnon": 0.977, "RssShmem": 0.135, "heap": 0.059, "zero_rss": 0.104, "zero_maps": 29, "env": ["MALLOC_ARENA_MAX=2", "MALLOC_MMAP_THRESHOLD_=131072", "MALLOC_TRIM_THRESHOLD_=131072", "NCCL_BUFFSIZE=2097152", "NCCL_MAX_NCHANNELS=4", "NCCL_PROTO=Simple"]}, "n2
2026-12-25 15:49:30 [r4_nm] exactness vs A0: 5/5
2026-12-25 15:49:38 [r4_nm] vision rc=0 === Running Synthetic Vision Challenge Probe === [Challenge 1: Circle/Red] Shape: circle, Color: red  [Challenge 2: Square/Green] Shape: square, Color: green  [Challenge 3: Count Quadrants] 4  [Challe
2026-12-25 15:51:48 [r4_nm] cold rc=0 SUMMARY {"8k": {"n": 5, "median": 2396.8, "min": 2372.0, "max": 2397.3}, "32k": {"n": 3, "median": 2455.6, "min": 2454.0, "max": 2458.3}}
2026-12-25 15:54:48 [r4_nm] idle 3 min done; n1 7.02 GiB, n2 8.12 GiB
2026-12-25 16:19:09 [r4_nm] scenario rc=0 ([16:19:08 + 24.3m] run_done {"elapsed_min": 24.3, "abort": []}); n1 6.04 GiB, n2 6.36 GiB
2026-12-25 16:20:10 [r4_nm] summary rc=0
2026-12-25 16:24:07 [r4_nm] decode gate rc=0 ({"verdict": "pass", "sweep_prompts_clean": 9, "sweep_greedy_tps": 89.13, "sweep_mtp_accept": 0.7373, "sweep_greedy_min": 81.78, "sweep_greedy_max": 96.8, "c2_agg": 112.92, "c2_streams_ok": true, "c4_agg": 145.76, "c4_streams_ok": true, "c8_agg": 155.85, "c8_st)
2026-12-25 16:24:08 [r4_nm] crash lines rank0 0 rank1 0; restarts rank0 0 rank1 0
2026-12-25 16:25:33 [r5_nccl] live 2534a882/79a3e243 (expect 2534a882/79a3e243); n1 7.40 GiB, n2 8.48 GiB
2026-12-25 16:26:34 [r5_nccl] idle snapshot {"n1": {"MemAvailable": 7.596, "Shmem": 0.136, "AnonPages": 2.369, "Cached": 6.482, "SwapUsed": 1.071, "VmRSS": 1.368, "RssAnon": 0.996, "RssShmem": 0.135, "heap": 0.26, "zero_rss": 0.104, "zero_maps": 29, "env": ["MALLOC_ARENA_MAX=4", "NCCL_BUFFSIZE=2097152", "NCCL_MAX_NCHANNELS=4", "NCCL_PROTO=Simple"]}, "n2": {"MemAvailable": 8.504, "Shmem": 0.19, "AnonPages": 1.878, "Ca
2026-12-25 16:27:06 [r5_nccl] exactness vs A0: 5/5
2026-12-25 16:27:15 [r5_nccl] vision rc=0 === Running Synthetic Vision Challenge Probe === [Challenge 1: Circle/Red] Shape: circle, Color: red  [Challenge 2: Square/Green] Shape: square, Color: green  [Challenge 3: Count Quadrants] 4  [Challe
2026-12-25 16:29:24 [r5_nccl] cold rc=0 SUMMARY {"8k": {"n": 5, "median": 2401.0, "min": 2214.6, "max": 2460.0}, "32k": {"n": 3, "median": 2468.1, "min": 2465.1, "max": 2468.2}}
2026-12-25 16:32:24 [r5_nccl] idle 3 min done; n1 6.92 GiB, n2 7.94 GiB
2026-12-25 16:56:15 [r5_nccl] scenario rc=0 ([16:56:14 + 23.8m] run_done {"elapsed_min": 23.8, "abort": []}); n1 5.60 GiB, n2 6.71 GiB
2026-12-25 16:57:16 [r5_nccl] summary rc=0
2026-12-25 17:01:11 [r5_nccl] decode gate rc=0 ({"verdict": "pass", "sweep_prompts_clean": 9, "sweep_greedy_tps": 88.54, "sweep_mtp_accept": 0.7373, "sweep_greedy_min": 81.82, "sweep_greedy_max": 96.92, "c2_agg": 117.8, "c2_streams_ok": true, "c4_agg": 150.15, "c4_streams_ok": true, "c8_agg": 156.48, "c8_st)
2026-12-25 17:01:12 [r5_nccl] crash lines rank0 0 rank1 0; restarts rank0 0 rank1 0
2026-12-25 17:02:40 [r6_base] live 2534a882/79a3e243 (expect 2534a882/79a3e243); n1 5.56 GiB, n2 6.75 GiB
2026-12-25 17:03:41 [r6_base] idle snapshot {"n1": {"MemAvailable": 5.951, "Shmem": 1.23, "AnonPages": 2.511, "Cached": 6.143, "SwapUsed": 1.071, "VmRSS": 2.522, "RssAnon": 1.057, "RssShmem": 1.229, "heap": 0.262, "zero_rss": 1.197, "zero_maps": 149, "env": ["MALLOC_ARENA_MAX=4"]}, "n2": {"MemAvailable": 6.908, "Shmem": 1.283, "AnonPages": 1.939, "Cached": 6.809, "SwapUsed": 1.091, "VmRSS": 2.432, "RssAnon": 0.968, "
2026-12-25 17:04:13 [r6_base] exactness vs A0: 5/5
2026-12-25 17:04:22 [r6_base] vision rc=0 === Running Synthetic Vision Challenge Probe === [Challenge 1: Circle/Red] Shape: circle, Color: red  [Challenge 2: Square/Green] Shape: square, Color: green  [Challenge 3: Count Quadrants] 4  [Challe
2026-12-25 17:06:33 [r6_base] cold rc=0 SUMMARY {"8k": {"n": 5, "median": 2436.7, "min": 2388.5, "max": 2458.0}, "32k": {"n": 3, "median": 2400.0, "min": 2347.0, "max": 2452.5}}
2026-12-25 17:09:33 [r6_base] idle 3 min done; n1 5.32 GiB, n2 6.33 GiB
2026-12-25 17:34:24 [r6_base] scenario rc=0 ([17:34:24 + 24.8m] run_done {"elapsed_min": 24.8, "abort": []}); n1 3.95 GiB, n2 4.56 GiB
2026-12-25 17:35:25 [r6_base] summary rc=0
2026-12-25 17:39:21 [r6_base] decode gate rc=0 ({"verdict": "pass", "sweep_prompts_clean": 9, "sweep_greedy_tps": 89.0, "sweep_mtp_accept": 0.7373, "sweep_greedy_min": 82.37, "sweep_greedy_max": 97.21, "c2_agg": 114.92, "c2_streams_ok": true, "c4_agg": 146.98, "c4_streams_ok": true, "c8_agg": 156.48, "c8_st)
2026-12-25 17:39:22 [r6_base] crash lines rank0 0 rank1 0; restarts rank0 0 rank1 0
2026-12-25 17:39:22 === all arms done ===
2026-12-25 17:39:22 restore served scripts
2026-12-25 17:40:21 final live 2534a882/79a3e243 (expect 2534a882/79a3e243); r0 sha c4bf7ff0 served c4bf7ff0; n1 5.01 GiB, n2 6.82 GiB
2026-12-25 17:41:22 final snapshot {"n1": {"MemAvailable": 5.338, "Shmem": 1.23, "AnonPages": 3.125, "Cached": 5.618, "SwapUsed": 1.071, "VmRSS": 3.229, "RssAnon": 1.763, "RssShmem": 1.229, "heap": 0.968, "zero_rss": 1.197, "zero_maps": 149, "env": ["MALLOC_ARENA_MAX=4"]}, "n2": {"MemAvailable": 6.912, "Shmem": 1.283, "AnonPages": 1.939, "Cached": 6.811, "SwapUsed": 1.091, "VmRSS": 2.433, "RssAnon": 0.969, "RssShmem"
2026-12-25 17:41:22 scratch dirs removed
2026-12-25 17:41:22 verdict rc=0 {'nccl': ('KEEP_CANDIDATE', []), 'malloc': ('NO_GAIN', ['memory_gain'])}
2026-12-25 17:41:22 === runner exit ===
Triggered job: memtrim 第1步 ABCCBA 結論 (3a2745dac3b9)
  Job is paused/disabled; resume it before running.
```

# Runner run_memtrim_abccba.sh
```bash
#!/bin/bash
# Memory trim stage 1 ABCCBA (gates: gates/memtrim_stage1_predeclared_gates.md, committed before this run).
# Env only on the served p26 binaries: base (served) / nccl (NCCL_MAX_NCHANNELS=4, BUFFSIZE 2 MiB, PROTO Simple) /
# nccl+malloc (+ MALLOC_ARENA_MAX=2, MMAP/TRIM threshold 128 KiB), both ranks. Order r1 base -> r2 nccl -> r3 nm ->
# r4 nm -> r5 nccl -> r6 base. Every arm restarted with its own EMPTY scratch learn dir.
# Always ends with the served scripts restored and serving.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1
SSH="ssh -o BatchMode=yes"
PY=$H/spark-fastfail-proxy/.venv/bin/python
R0=$H/.cache/dsv41-1214-logs/rank0.sh
R1=$H/.cache/dsv41-1214-logs/rank1.sh
SCR=$H/.cache/dsv41-imprint-scratch-memtrim
E0=2534a882; E1=79a3e243
TOP=$B/results/memtrim_abccba_$(date +%Y%m%d_%H%M)
mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB, n2 $($SSH $W "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo" < /dev/null) GiB"; }
snap() {  # $1 = out file: one JSON object {n1:{...}, n2:{...}}
  local a b; a=$(sudo -n python3 $B/memtrim_snapshot.py '[t]ensorfold-native serve'); b=$($SSH $W "sudo -n python3 /home/joseyarashio/memtrim_snapshot.py '[t]f-dsv41-lanes'" < /dev/null)
  echo "{\"n1\": $a, \"n2\": $b}" > "$1"; }
cp -p "$R0" "$TOP/rank0.sh.served"; $SSH $W "cat $R1" < /dev/null > "$TOP/rank1.sh.served"
grep -q out.p26 "$TOP/rank0.sh.served" && grep -q out.p26 "$TOP/rank1.sh.served" || { echo "ABORT: served scripts are not p26" >> "$TOP/runner.log"; exit 1; }
scp -q $B/memtrim_snapshot.py $W:/home/joseyarashio/memtrim_snapshot.py || exit 1
NC='export NCCL_MAX_NCHANNELS=4\nexport NCCL_BUFFSIZE=2097152\nexport NCCL_PROTO=Simple\n'
ML='export MALLOC_ARENA_MAX=2\nexport MALLOC_MMAP_THRESHOLD_=131072\nexport MALLOC_TRIM_THRESHOLD_=131072\n'
for a in base nccl nm; do
  e=""; [ $a = nccl ] && e="$NC"; [ $a = nm ] && e="$NC$ML"
  sed "s#--learn-dir [^ ]*#--learn-dir $SCR/$a#; s#^exec #${e}exec #" "$TOP/rank0.sh.served" > "$TOP/rank0.sh.$a"
  sed "s#^exec #${e}exec #" "$TOP/rank1.sh.served" > "$TOP/rank1.sh.$a"
  bash -n "$TOP/rank0.sh.$a" && bash -n "$TOP/rank1.sh.$a" || { echo "ABORT: bad script $a" >> "$TOP/runner.log"; exit 1; }
done
put() { cp "$TOP/rank0.sh.$1" "$R0"; cat "$TOP/rank1.sh.$1" | $SSH $W "cat > $R1"; cp "$TOP/rank1.sh.$1" "$R1"; bash -n "$R0" && $SSH $W "bash -n $R1" < /dev/null; }
put_served() { cp -p "$TOP/rank0.sh.served" "$R0"; cat "$TOP/rank1.sh.served" | $SSH $W "cat > $R1"; cp "$TOP/rank1.sh.served" "$R1"; }
restart() {
  $H/start-dsv41.sh > "$1" 2>&1 < /dev/null; local rc=$?
  systemctl --user restart spark-fastfail-proxy
  $SSH $W "docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null < /dev/null
  sleep 8; return $rc
}
wipe() { sudo -n rm -rf "$SCR"; $SSH $W "sudo -n rm -rf $SCR" < /dev/null; }
finish() {
  log "restore served scripts"; put_served; restart "$TOP/final_start.log"
  log "final live $(live_md5)/$(live_md5_1) (expect $E0/$E1); r0 sha $(md5sum < $R0 | cut -c1-8) served $(md5sum < $TOP/rank0.sh.served | cut -c1-8); $(memline)"
  sleep 60; snap "$TOP/final_snapshot.json"; log "final snapshot $(cat $TOP/final_snapshot.json | cut -c1-400)"
  wipe; log "scratch dirs removed"
  systemctl --user start spark-dsv41-cluster.timer
  "$PY" "$B/memtrim_verdict.py" "$TOP" > "$TOP/verdict.json" 2> "$TOP/verdict.err"; log "verdict rc=$? $(python3 -c "import json;d=json.load(open('$TOP/verdict.json'));print({k:(v['verdict'],v['fails']) for k,v in d['items'].items()})" 2>&1)"
  log "=== runner exit ==="; touch "$TOP/DONE"
  [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1; }
trap finish EXIT
systemctl --user stop spark-dsv41-cluster.timer
log "=== memtrim ABCCBA start; gates $(git -C $H/dgx-spark-tp2-recipes log -1 --format='%h %ci' -- benchmarks/gates/memtrim_stage1_predeclared_gates.md); $(memline) ==="
snap "$TOP/a0_snapshot.json"; log "A0 snapshot (served, up since last start) $(cut -c1-400 $TOP/a0_snapshot.json)"
bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
"$PY" run_cutin_resume_probe.py exact "$TOP/a0_exact.json" > "$TOP/a0_exact.log" 2>&1; log "A0 exact rc=$? $(tr '\n' ' ' < $TOP/a0_exact.log | cut -c1-300)"
n=0
for a in base nccl nm nm nccl base; do
  n=$((n+1)); tag=r${n}_$a; D="$TOP/$tag"; mkdir -p "$D"; T0=$(date +%Y-%m-%dT%H:%M:%S)
  bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
  wipe; mkdir -p $SCR/$a; $SSH $W "mkdir -p $SCR/$a" < /dev/null
  put $a || exit 1
  restart "$D/start.log" || { log "[$tag] start failed"; echo "FAIL start $tag" >> "$TOP/gates.txt"; exit 1; }
  log "[$tag] live $(live_md5)/$(live_md5_1) (expect $E0/$E1); $(memline)"
  [ "$(live_md5)/$(live_md5_1)" = "$E0/$E1" ] || { echo "FAIL md5 $tag" >> "$TOP/gates.txt"; exit 1; }
  sleep 60; snap "$D/idle_snapshot.json"; log "[$tag] idle snapshot $(cut -c1-500 $D/idle_snapshot.json)"
  bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$TOP/runner.log"
  "$PY" run_cutin_resume_probe.py exact "$D/exact.json" > "$D/exact.log" 2>&1
  same=$(python3 -c "import json;a={x['name']:x.get('token_sha') for x in json.load(open('$TOP/a0_exact.json'))};b={x['name']:x.get('token_sha') for x in json.load(open('$D/exact.json'))};print(sum(a[k]==b.get(k) for k in a))" 2>/dev/null)
  if [ "$same" != 5 ]; then
    "$PY" run_cutin_resume_probe.py exact "$D/exact_rerun.json" > "$D/exact_rerun.log" 2>&1
    same=$(python3 -c "import json;a={x['name']:x.get('token_sha') for x in json.load(open('$TOP/a0_exact.json'))};b={x['name']:x.get('token_sha') for x in json.load(open('$D/exact_rerun.json'))};print(sum(a[k]==b.get(k) for k in a))" 2>/dev/null)
  fi
  log "[$tag] exactness vs A0: $same/5"; [ "$same" = 5 ] || { echo "FAIL exactness $tag $same/5" >> "$TOP/gates.txt"; exit 1; }
  "$PY" $H/dgx-spark-tp2-recipes/scripts/vision_probe.py > "$D/vision.log" 2>&1; log "[$tag] vision rc=$? $(tr '\n' ' ' < $D/vision.log | cut -c1-200)"
  "$PY" run_cold_prefill_reps.py "$D/cold.json" 5 3 > "$D/cold.log" 2>&1; log "[$tag] cold rc=$? $(grep SUMMARY $D/cold.log)"
  sleep 180; log "[$tag] idle 3 min done; $(memline)"
  "$PY" mem_sampler.py "$D/mem" 3000 1 > "$D/mem_sampler.log" 2>&1 & MS=$!
  SCN_FP=1 SCN_MAIN_ONLY=1 SCN_ML_MIN=20 SCN_SEED=20261226 SCN_MODEL=current IMPRINT_DIR=$SCR/$a NEEDLE_WAIT=240 \
    "$PY" run_omni_scenario_1h.py "$D/scenario" > "$D/scenario.log" 2>&1
  log "[$tag] scenario rc=$? ($(tail -n 1 $D/scenario.log | cut -c1-160)); $(memline)"
  sleep 60; touch "$D/mem/STOP"; wait $MS
  "$PY" summarize_omni_scenario.py "$D/scenario" > "$D/scenario_summary.log" 2>&1; log "[$tag] summary rc=$?"
  "$PY" run_decode_gate.py --reps 3 --label memtrim_$tag > "$D/decode_gate.log" 2>&1; log "[$tag] decode gate rc=$? ($(tail -n 1 $D/decode_gate.log | cut -c1-260))"
  cp "$B/results/decode_gate_memtrim_$tag.json" "$D/decode_gate.json" 2>/dev/null
  docker logs --since "$T0" dsv41-rank0 > "$D/rank0.log" 2>&1; $SSH $W "docker logs --since $T0 dsv41-rank1" > "$D/rank1.log" 2>&1 < /dev/null
  c0=$(grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused|NCCL (WARN|error)' $D/rank0.log); c1=$(grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused|NCCL (WARN|error)' $D/rank1.log)
  log "[$tag] crash lines rank0 $c0 rank1 $c1; restarts rank0 $(docker inspect dsv41-rank0 --format '{{.RestartCount}}') rank1 $($SSH $W "docker inspect dsv41-rank1 --format '{{.RestartCount}}'" < /dev/null)"
  [ "$c0" = 0 ] && [ "$c1" = 0 ] || echo "FAIL crash lines $tag $c0/$c1" >> "$TOP/gates.txt"
done
log "=== all arms done ==="
```

# Verdict script memtrim_verdict.py
```python
#!/usr/bin/env python3
"""Verdict for run_memtrim_abccba.sh (rules: gates/memtrim_stage1_predeclared_gates.md). usage: memtrim_verdict.py TOP"""
import json, os, re, statistics, sys
from datetime import datetime

T = sys.argv[1]
ARMS = ["r1_base", "r2_nccl", "r3_nm", "r4_nm", "r5_nccl", "r6_base"]
ITEMS = {"nccl": (["r2_nccl", "r5_nccl"], ["r1_base", "r6_base"]), "malloc": (["r3_nm", "r4_nm"], ["r2_nccl", "r5_nccl"])}
_NC = ["NCCL_BUFFSIZE=2097152", "NCCL_MAX_NCHANNELS=4", "NCCL_PROTO=Simple"]
_ML = ["MALLOC_ARENA_MAX=2", "MALLOC_MMAP_THRESHOLD_=131072", "MALLOC_TRIM_THRESHOLD_=131072"]
# served rank0.sh already exports MALLOC_ARENA_MAX=4 (rank1 nothing); the nm arm's later export overrides it
WANT = {"base": {"n1": ["MALLOC_ARENA_MAX=4"], "n2": []},
        "nccl": {"n1": sorted(["MALLOC_ARENA_MAX=4"] + _NC), "n2": sorted(_NC)},
        "nm": {"n1": sorted(_NC + _ML), "n2": sorted(_NC + _ML)}}
mean = lambda xs: statistics.mean(xs) if xs and None not in xs else None


def load(p):
    try:
        return json.load(open(p))
    except Exception:
        return None


def frac(v):
    a, b = v.split("/")
    return int(a), int(b)


def arm(tag):
    d = os.path.join(T, tag)
    r = {"kind": tag.split("_", 1)[1]}
    r["snap"] = load(f"{d}/idle_snapshot.json")
    vl = open(f"{d}/vision.log").read() if os.path.exists(f"{d}/vision.log") else ""
    ok = [bool(re.search(r"circle.*red", vl.split("[Challenge 2")[0].split("[Challenge 1")[-1], re.I | re.S)),
          bool(re.search(r"square.*green", vl.split("[Challenge 3")[0].split("[Challenge 2")[-1], re.I | re.S)),
          bool(re.search(r"\b4\b|four", vl.split("[Challenge 4")[0].split("[Challenge 3")[-1], re.I)),
          "INVOICE-8899" in vl.split("[Challenge 4")[-1]] if "[Challenge 4" in vl else [False] * 4
    r["vision_probe"] = sum(ok)
    cd = load(f"{d}/cold.json")
    if cd:
        r["cold"] = cd["summary"]
    dg = load(f"{d}/decode_gate.json")
    if dg:
        r["decode"] = dg.get("summary")
    s = load(f"{d}/scenario/summary.json")
    t0 = t1 = None
    if s:
        g, o = s["gates"], s["observe"]
        rows = [json.loads(l) for l in open(f"{d}/scenario/rows.jsonl")]
        s8 = [x for x in rows if x.get("scenario") == "S8" and x.get("status") == 200]
        r["scenario"] = {"main_completed": o.get("main_load_completed"), "main_429": (g.get("main_429") or {}).get("n"),
                         "engine_failures": len(g.get("engine_failures(5xx or truncated 200)") or []),
                         "dsml_tools": len(g.get("dsml_leak_with_tools_active") or []), "abort": g.get("abort"),
                         "S5": o.get("S5_vision_ok"), "S6": o.get("S6_correct"),
                         "S8_wrong": [sum(1 for x in s8 if not x.get("fp_ok")), len(s8)]}
        env = load(f"{d}/scenario/env.json") or {}
        ev = [json.loads(l) for l in open(f"{d}/scenario/events.jsonl")]
        if env.get("start"):
            t0 = datetime.strptime(env["start"], "%Y-%m-%d %H:%M:%S").timestamp()
            t1 = t0 + max(e.get("t", 0) for e in ev)
    mp = f"{d}/mem/mem.jsonl"
    if os.path.exists(mp) and t0:
        rows = [json.loads(l) for l in open(mp)]
        rows = [x for x in rows if t0 <= x["ts"] <= t1]
        m = {}
        for node in ("n1", "n2"):
            av = sorted(x[node]["MemAvailable"] for x in rows if x.get(node) and x[node].get("MemAvailable") is not None)
            m[node] = {"n": len(av), "min": round(av[0], 3) if av else None, "median": round(av[len(av) // 2], 3) if av else None}
        r["mem"] = m
    return r


A = {t: arm(t) for t in ARMS}
gates_txt = open(f"{T}/gates.txt").read().strip() if os.path.exists(f"{T}/gates.txt") else None
env_ok = {t: bool(A[t]["snap"]) and all(A[t]["snap"][n].get("env") == WANT[A[t]["kind"]][n] for n in ("n1", "n2")) for t in ARMS}


def item(name):
    X, Y = ITEMS[name]
    xa, ya = [A[t] for t in X], [A[t] for t in Y]
    C, notes = {}, []
    C["hard"] = not gates_txt and all(env_ok[t] for t in X + Y)
    # mechanism (nccl): rank RssShmem
    if name == "nccl":
        mech = {}
        for n in ("n1", "n2"):
            ex = mean([a["snap"][n]["RssShmem"] for a in xa]); ey = mean([a["snap"][n]["RssShmem"] for a in ya])
            mech[n] = (ey - ex) >= 0.8
            notes.append(f"RssShmem {n}: ref {ey:.3f} cand {ex:.3f} GiB")
        C["mechanism"] = all(mech.values())
    # idle MemAvailable gain
    gain = {}
    for n in ("n1", "n2"):
        vx = [a["snap"][n]["MemAvailable"] for a in xa]; vy = [a["snap"][n]["MemAvailable"] for a in ya]
        eff = mean(vx) - mean(vy)
        gain[n] = eff > 0.2 and min(vx) > max(vy)
        aa = max(abs(vx[0] - vx[1]), abs(vy[0] - vy[1]))
        notes.append(f"idle MemAvailable {n}: ref {vy} cand {vx} effect {eff:+.3f} GiB A/A {aa:.3f} -> {'GAIN' if gain[n] else 'no gain'}")
        for k in ("RssAnon", "heap", "zero_rss", "Shmem"):
            notes.append(f"  {n} {k}: ref {[a['snap'][n].get(k) for a in ya]} cand {[a['snap'][n].get(k) for a in xa]}")
    # scenario-window memory cost
    cost = {}
    if all(a.get("mem") for a in xa + ya):
        for n in ("n1", "n2"):
            lower = all(b["mem"][n]["min"] < a["mem"][n]["min"] and b["mem"][n]["median"] < a["mem"][n]["median"] for a in ya for b in xa)
            eff_min = mean([a["mem"][n]["min"] for a in ya]) - mean([b["mem"][n]["min"] for b in xa])
            cost[n] = lower and eff_min > 0.3
            notes.append(f"scenario mem {n}: ref min/med {[(a['mem'][n]['min'], a['mem'][n]['median']) for a in ya]} cand {[(b['mem'][n]['min'], b['mem'][n]['median']) for b in xa]}"
                         f"{' COSTS_MEMORY' if lower else ''}")
    C["memory_gain"] = (all(gain.values()) if name == "nccl" else any(gain.values())) and not any(cost.values()) and bool(cost)
    # correctness
    q = {}
    if all(a.get("scenario") for a in xa + ya):
        q["S8_engine_dsml_zero"] = all(a["scenario"]["S8_wrong"][0] == 0 and a["scenario"]["engine_failures"] == 0 and a["scenario"]["dsml_tools"] == 0 for a in xa + ya)
        for k in ("S5", "S6"):
            po = [frac(a["scenario"][k]) for a in ya if a["scenario"].get(k)]
            pn = [frac(a["scenario"][k]) for a in xa if a["scenario"].get(k)]
            if po and pn and sum(b for _, b in po) and sum(b for _, b in pn):
                ok_o, n_o = sum(a for a, _ in po), sum(b for _, b in po)
                ok_n, n_n = sum(a for a, _ in pn), sum(b for _, b in pn)
                q[k] = ok_n / n_n >= ok_o / n_o - 1 / min(n_o, n_n)
                notes.append(f"{k} pooled ref {ok_o}/{n_o} cand {ok_n}/{n_n}")
    q["vision_4of4"] = all(a["vision_probe"] == 4 for a in xa + ya)
    C["correctness"] = bool(q) and all(q.values())
    C["correctness_items"] = q
    # speed
    sp = {}
    for size in ("8k", "32k"):
        vy = [a.get("cold", {}).get(size, {}).get("median") for a in ya]
        vx = [a.get("cold", {}).get(size, {}).get("median") for a in xa]
        if None in vx + vy:
            sp[f"cold_{size}"] = False
            continue
        my, mx = mean(vy), mean(vx)
        aa = max(abs(vy[0] - vy[1]), abs(vx[0] - vx[1]))
        okk = mx >= 0.95 * my or (my - mx <= aa and not max(vx) < min(vy))
        sp[f"cold_{size}"] = okk
        notes.append(f"cold {size}: ref {vy} cand {vx} ratio {mx / my:.3f} A/A {aa:.1f}" + ("" if mx >= 0.95 * my else (" not attributed" if okk else "")))
    if all(a.get("decode") for a in xa + ya):
        low = []
        for k in ("sweep_greedy_tps", "sweep_mtp_accept", "c2_agg", "c4_agg", "c8_agg"):
            my, mx = mean([a["decode"].get(k) for a in ya]), mean([a["decode"].get(k) for a in xa])
            if my is None or mx is None or mx < 0.95 * my:
                low.append(k)
            notes.append(f"decode {k}: ref {my} cand {mx}" + (f" ({mx / my:.3f})" if my and mx else ""))
        conc = [k for k in low if k.startswith("c")]
        sp["decode"] = not [k for k in low if not k.startswith("c")] and len(conc) <= 1
    else:
        sp["decode"] = False
    if all(a.get("scenario") and a["scenario"].get("main_completed") for a in xa + ya):
        cy, cx = mean([a["scenario"]["main_completed"] for a in ya]), mean([a["scenario"]["main_completed"] for a in xa])
        sp["capacity"] = cx >= 0.85 * cy
        notes.append(f"main completed ref {[a['scenario']['main_completed'] for a in ya]} cand {[a['scenario']['main_completed'] for a in xa]}")
    C["speed"] = all(sp.values()) and bool(sp)
    C["speed_items"] = sp
    need = ["hard", "correctness", "speed"] + (["mechanism"] if name == "nccl" else [])
    fails = [k for k in need if C.get(k) is not True]
    verdict = "HOLD" if fails else ("KEEP_CANDIDATE" if C["memory_gain"] else "NO_GAIN")
    return {"verdict": verdict, "fails": fails + ([] if C["memory_gain"] else ["memory_gain"]), "checks": C, "notes": notes}


out = {"gates_txt": gates_txt, "env_ok": env_ok, "items": {k: item(k) for k in ITEMS}, "arms": A}
if out["items"]["nccl"]["verdict"] != "KEEP_CANDIDATE":
    out["items"]["malloc"]["note"] = "item 1 not KEEP_CANDIDATE: item 2 is measured on top of it and is not read"
print(json.dumps(out, ensure_ascii=False, indent=1, default=str))
```

# Engine: comm.zig (NCCL wrapper)
```zig
//! The TP ranks' collectives: NCCL opened at run time, its unique id passed from rank 0 over the link. Every model
//! reduction is an all-gather of fp32 partials that each rank then adds in rank order (DESIGN.md section 3), so the
//! ranks hold the same bits without a broadcast.
const std = @import("std");
const cuda = @import("cuda");
const Link = @import("link.zig").Link;

const nccl = cuda.nccl;

pub const Comm = struct {
    lib: nccl.Library,
    comm: nccl.Comm,
    rank: u32,
    world: u32,

    /// Rank 0 makes the id and sends it; the others take it from the link. Needs the CUDA context current.
    pub fn init(link: Link, rank: u32, world: u32) !Comm {
        var lib = try nccl.Library.open();
        errdefer lib.close();
        var id: nccl.UniqueId = undefined;
        if (rank == 0) {
            try lib.check(lib.api.ncclGetUniqueId(&id), "ncclGetUniqueId");
            try link.send(std.mem.asBytes(&id));
        } else {
            var buf: [@sizeOf(nccl.UniqueId)]u8 = undefined;
            const got = try link.recv(&buf);
            if (got.len != buf.len) return error.BadUniqueId;
            id = std.mem.bytesToValue(nccl.UniqueId, got);
        }
        var comm: nccl.Comm = null;
        try lib.check(lib.api.ncclCommInitRank(&comm, @intCast(world), id, @intCast(rank)), "ncclCommInitRank");
        return .{ .lib = lib, .comm = comm, .rank = rank, .world = world };
    }

    pub fn deinit(c: *Comm) void {
        _ = c.lib.api.ncclCommDestroy(c.comm);
        c.lib.close();
        c.* = undefined;
    }

    /// `count` elements of `dtype` from every rank into `recv`, rank after rank.
    pub fn allGather(c: Comm, send: u64, recv: u64, count: usize, dtype: nccl.DataType, stream: cuda.Stream) !void {
        try c.lib.check(c.lib.api.ncclAllGather(send, recv, count, dtype, c.comm, stream.handle), "ncclAllGather");
    }

    /// `count` elements of `dtype` to rank `peer` and `rcount` from it, in one NCCL group (point to point).
    pub fn exchange(c: Comm, send: u64, count: usize, recv: u64, rcount: usize, dtype: nccl.DataType, peer: u32, stream: cuda.Stream) !void {
        try c.lib.check(c.lib.api.ncclGroupStart(), "ncclGroupStart");
        const s = c.lib.api.ncclSend(send, count, dtype, @intCast(peer), c.comm, stream.handle);
        const r = c.lib.api.ncclRecv(recv, rcount, dtype, @intCast(peer), c.comm, stream.handle);
        try c.lib.check(c.lib.api.ncclGroupEnd(), "ncclGroupEnd");
        try c.lib.check(s, "ncclSend");
        try c.lib.check(r, "ncclRecv");
    }
};
```

# Engine: prompt.zig gatherF32 + prompt-pass NCCL gathers
```zig
    c: *const Config,
    w: *const weights.Weights,
    world: usize,
    plain: Rope,
    compressed: Rope,
    round_rows: usize = 16, // a concurrent round's rows at most (TF_DS_ROUND_ROWS; round.max_rows at most)
    two: ?*const prompt2d.Two = null, // a node of the four-node 2D split (prompt2d.zig); `world` stays TP2's
    ring: ?*rdma.Ring = null, // TP2: the decode-size all-gathers over the RDMA ring (the served lane's), else NCCL
    // TF_DS_X3GM (exl3_x3gm.zig): a prompt chunk's routed experts through x3gm; null: the served path, untouched
    x3: ?*const exl3_x3gm.Kernels = null,
    x3_mode: exl3_x3gm.Mode = .off,

    /// A decode-size all-gather of `count` fp32 a rank into `dst`, rank after rank: the RDMA ring when the engine has
    /// one and the slice fits a slot (whole float4s), else NCCL. The same bytes either way.
    pub fn gatherF32(e: *const Engine, src: u64, dst: u64, count: usize) !void {
        if (e.ring) |r| if (count % 4 == 0 and count * 4 <= r.s.max_bytes) return r.gather(e.s, src, @intCast(count / 4), dst);
        return e.comm.allGather(src, dst, count, .f32, e.s);
    }

    pub fn heads(e: *const Engine) usize {
        if (e.two) |t| return t.heads;
...
}

/// Comm.gather: [world, n, D] fp32 of every rank's partial, in rank order.
pub fn gather(e: *const Engine, ch: *const Chunk, src: u64, dst: u64) !void {
    if (e.two) |t| return t.quarters(e, src, dst, ch.n, t.ow, 4); // 2D: the same [2, n, D] from the four quarters
    try e.comm.allGather(src, dst, ch.n * e.c.hidden, .f32, e.s);
}
...
    // 2D (model.py esum): this node's columns of its rank's projection; the quarters give both ranks' whole ones
    const en = if (e.two) |two| two.engramWidth() else ew.n;
    // 2D chunks past the rings: the pair's sum then the pairs' bf16 halves (Two.engramSum), the same bits
    const psum = if (e.two) |two| two.rings == null or n >= 64 else false;
    if (psum) {
        try e.two.?.engramSum(e, ch.ek, ch.ekg, ch.kv, n);
        if (prof) eh.p_x += lap(e, eh, &tq);
    } else {
        if (e.two) |two| try two.quarters(e, ch.ek, ch.ekg, n, two.ew, 4) else try e.comm.allGather(ch.ek, ch.ekg, n * ew.n, .f32, e.s);
        if (prof) eh.p_x += lap(e, eh, &tq);
        if (e.world != 2) return notPorted(@src()); // Comm.sum of more ranks: acc += g[r]
...
        ch.pending = false;
    }
    const last_h = ch.h + (n - 1) * c.hc * c.hidden * 2;
    const last_pre = ch.pre + (n - 1) * c.hc * 4;
    try tri_basic.collapseNorm(e.t, last_h, last_pre, e.w.norm, ch.head_x, c.eps, 1, c.hidden);
    const hl = e.w.head;
    try mmRows(e, ch, 1, hl, ch.head_x, c.hidden, ch.head_l, .fp32, hl.n);
    if (e.two) |t| return t.quarters(e, ch.head_l, ch.head_g, 1, t.hw, 4); // 2D: the vocabulary quarters, TP2's layout
    try e.comm.allGather(ch.head_l, ch.head_g, hl.n, .f32, e.s);
}

```

# Engine: model.zig RDMA ring setup (uses NCCL allGather for info exchange)
```zig
        m.comm = try m.fan.comm(o.rank, o.world);
        errdefer m.comm.deinit();
        // TP2: the decode gathers' RDMA ring (both ranks connect before either returns)
        if (sp.pair == null and o.rdma_devices != null) {
            const list = o.rdma_devices.?;
            if (!cuda.kernels.available) return error.NoKernelImages;
            m.rdma_mod = try cuda.Module.load(d, cuda.kernels.dsv41_rdma);
            var devices: std.ArrayList([]const u8) = .empty;
            var it = std.mem.splitScalar(u8, list, ',');
            while (it.next()) |dev| try devices.append(a, dev);
            m.ring = try openRing(gpa, d, try rdma.Kernels.load(m.rdma_mod.?), devices.items, o.rank, &m.comm, m.stream);
        }
        errdefer if (m.ring) |r| r.destroy(gpa);
        errdefer if (m.rdma_mod) |*x| x.unload();

...
    /// TP2's RDMA ring for the decode gathers: created on both ranks, the queue-pair infos exchanged over NCCL,
    /// connected, and started once both are (an all-gather as the barrier).
    pub fn openRing(gpa: std.mem.Allocator, d: *const cuda.Driver, k: rdma.Kernels, devices: []const []const u8, rank: u32, comm: *const comm_mod.Comm, stream: cuda.Stream) !*rdma.Ring {
        if (comm.world != 2) return error.NotTwoRanks;
        const r = try rdma.Ring.create(gpa, d, k, devices, rank, 2, .{ .slots = 8, .max_bytes = ring_bytes, .gid_index = try rdma_env.servedGidIndex(), .ack_timeout = try rdma_env.servedAckTimeout() });
        errdefer r.destroy(gpa);
        const per = @sizeOf(rdma.Info);
        const mine = [2]rdma.Info{ r.info(0), r.info(1) };
        var dev = try cuda.DeviceBuffer.alloc(d, 3 * 2 * per);
        defer dev.free();
        try dev.upload(0, std.mem.sliceAsBytes(&mine));
        try comm.allGather(dev.ptr, dev.ptr + 2 * per, 2 * per, .u8, stream);
        try stream.synchronize();
        var all: [2][2]rdma.Info = undefined;
        try dev.download(2 * per, std.mem.sliceAsBytes(&all));
        try r.connect(&.{ all[0][rank], all[1][rank] });
        // every queue pair ready on both ranks before either sends
        try comm.allGather(dev.ptr, dev.ptr + 2 * per, 1, .u8, stream);
        try stream.synchronize();
        try r.start();
        return r;
    }

```

# All NCCL/gather call sites in the dsv41 family (TP2 path)
```
families/dsv41/prompt.zig:174:    pub fn gatherF32(e: *const Engine, src: u64, dst: u64, count: usize) !void {
families/dsv41/prompt.zig:176:        return e.comm.allGather(src, dst, count, .f32, e.s);
families/dsv41/prompt.zig:1081:    try e.comm.allGather(src, dst, ch.n * e.c.hidden, .f32, e.s);
families/dsv41/prompt.zig:1360:        if (e.two) |two| try two.quarters(e, ch.ek, ch.ekg, n, two.ew, 4) else try e.comm.allGather(ch.ek, ch.ekg, n * ew.n, .f32, e.s);
families/dsv41/prompt.zig:1476:    try e.comm.allGather(ch.head_l, ch.head_g, hl.n, .f32, e.s);
families/dsv41/draft.zig:108:        try g.e.gatherF32(send, g.dst, rows * 4);
families/dsv41/draft.zig:507:            if (e.two) |tw| try tw.pairGather(e, dr.pa, dr.ga, R, d, 4) else try e.gatherF32(dr.pa, dr.ga, R * d);
families/dsv41/draft.zig:514:            if (e.two) |tw| try tw.pairGather(e, dr.pm, dr.gm, R, d, 4) else try e.gatherF32(dr.pm, dr.gm, R * d);
families/dsv41/comm.zig:42:    pub fn allGather(c: Comm, send: u64, recv: u64, count: usize, dtype: nccl.DataType, stream: cuda.Stream) !void {
families/dsv41/model.zig:447:        try comm.allGather(dev.ptr, dev.ptr + 2 * per, 2 * per, .u8, stream);
families/dsv41/model.zig:453:        try comm.allGather(dev.ptr, dev.ptr + 2 * per, 1, .u8, stream);
families/dsv41/round.zig:1019:            if (e.two) |tw| try tw.quarters(e, rd.ek, rd.ekg, R, tw.ew, 4) else try e.gatherF32(rd.ek, rd.ekg, R * ew.n);
families/dsv41/round.zig:1039:        if (e.two) |tw| try tw.quarters(e, rd.pa, rd.ga, R, tw.ow, 4) else try e.gatherF32(rd.pa, rd.ga, R * d);
families/dsv41/round.zig:1049:        if (e.two) |tw| try tw.quarters(e, rd.pm, rd.gm, R, tw.dw, 4) else try e.gatherF32(rd.pm, rd.gm, R * d);
families/dsv41/round.zig:1068:    if (e.two) |tw| try tw.quarters(e, rd.hl, rd.hg, R, tw.hw, 4) else try e.gatherF32(rd.hl, rd.hg, R * hn);
```

# start-dsv41.sh docker run lines (served)
```bash
echo "[2/5] Launching Rank 1 on Worker ($WORKER_IP)..."
ssh -o BatchMode=yes joseyarashio@"$WORKER_IP" "
  docker run -d --restart unless-stopped --name dsv41-rank1 \
    --cpuset-cpus='5-9,15-19' \
    --gpus all --network host --ipc host --ulimit memlock=-1 --ulimit stack=67108864 \
    --cap-add IPC_LOCK --device /dev/infiniband \
    -v /home/joseyarashio:/home/joseyarashio \
    -e TF_DS_REPLAY_FLOOR=1 \
    -e TF_DS_STREAMS=8 \
    -e NCCL_IB_HCA=rocep1s0f1,roceP2p1s0f1 \
    -e NCCL_IB_GID_INDEX=$GID_INDEX \
    -e NCCL_SOCKET_IFNAME=enp1s0f1np1 \
    -e TF_RDMA_GID_INDEX=$GID_INDEX \
    --entrypoint /opt/nvidia/nvidia_entrypoint.sh \
    $IMAGE \
    /bin/bash -lc /home/joseyarashio/.cache/dsv41-1214-logs/rank1.sh
"
sleep 2

# 3. Launch Rank 0 on Head
echo "[3/5] Launching Rank 0 on Head ($HEAD_IP)..."
docker run -d --restart unless-stopped --name dsv41-rank0 \
  --cpuset-cpus='5-9,15-19' \
  --gpus all --network host --ipc host --ulimit memlock=-1 --ulimit stack=67108864 \
  --cap-add IPC_LOCK --device /dev/infiniband \
  -v /home/joseyarashio:/home/joseyarashio \
  -e TF_DS_REPLAY_FLOOR=1 \
  -e TF_DS_STREAMS=8 \
  -e TF_TP_WORLD=2 \
  -e TF_TP_MASTER=$HEAD_IP \
  -e TF_TP_PORT=$TF_PORT \
  -e TF_DS_RANK_CACHE=$CACHE_DIR \
  -e TF_DS_KIT=$KIT_DIR \
  -e TENSORFOLD_CUDA_KERNELS=$KIT_DIR/aot \
  -e TF_DS_ENGRAM=$ENGRAM_DIR \
  -e TF_DS_TOKEN_MAP=$TOKEN_MAP \
  -e TF_RDMA_DEVICES=rocep1s0f0,roceP2p1s0f0 \
  -e TF_RDMA_GID_INDEX=$GID_INDEX \
  -e TF_DS_GRAPHS=1 \
  -e TF_DS_HC_SIDE=1 \
  -e TF_DS_L2_PREFETCH=1 \
  -e TF_DS_ENGRAM_AIO=1 \
  -e TF_SEED_RANDOM=1 \
  -e TF_TOP_K_MAX=56 \
  -e NCCL_IB_HCA=rocep1s0f0,roceP2p1s0f0 \
  -e NCCL_IB_GID_INDEX=$GID_INDEX \
  -e NCCL_SOCKET_IFNAME=enp1s0f0np0 \
  --entrypoint /opt/nvidia/nvidia_entrypoint.sh \
  $IMAGE \
  /bin/bash -lc /home/joseyarashio/.cache/dsv41-1214-logs/rank0.sh

echo "[4/5] Waiting for server to become healthy on port $PORT..."
COUNT=0
```

# served rank0.sh
```bash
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
```

# served rank1.sh
```bash
#!/bin/bash
set -euo pipefail
export TF_DS_PROMPT_ALIAS=1
export TF_DS_STREAMS=8
export TF_DS_X3GM=1  # round3 x3gm (rank1 runs prompt chunks too: same env on both ranks)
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
```