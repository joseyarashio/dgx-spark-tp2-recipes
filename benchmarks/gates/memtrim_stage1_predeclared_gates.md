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
