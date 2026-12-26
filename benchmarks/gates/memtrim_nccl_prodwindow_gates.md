# Memory trim stage 1, item 1 (NCCL trim) — production window gates

Written and committed before `benchmarks/run_memtrim_prodwindow.sh` runs. Verdict: `benchmarks/memtrim_window_verdict.py`.
Basis: ABCCBA `results/memtrim_abccba_20261225_1358` (item 1 KEEP_CANDIDATE, item 2 NO_GAIN) and dual review
`results/review_memtrim_nccl_20261226` (Fable 5.2 and Astra 6.3: both ADOPT_WITH_CONDITIONS). The conditions below
take both reviews' window conditions; the reviewer claims were checked against the run before writing this (see end).

## Change (and nothing else)
Both ranks: `export NCCL_MAX_NCHANNELS=4`, `export NCCL_BUFFSIZE=2097152`, `export NCCL_PROTO=Simple` before `exec`.
Same p26 binaries (2534a882 / 79a3e243), same served learn dir (`~/.cache/dsv41-nvme-imprint-1214`), rank0 keeps
`MALLOC_ARENA_MAX=4`, rank1 no malloc env. No malloc, proxy, memguard, admission barrier, watchdog or start-script change.
Backups: `rank0.sh.bak.before-memtrim-nccl` (node 1) and `rank1.sh.bak.before-memtrim-nccl` (node 2).

## Flow (one production restart)
P0 pre (served p26, no restart): quiet -> idle snapshot (meminfo + Slab/SUnreclaim + rank smaps + `rdma resource`)
-> exactness A0 (5 types) -> long cold prefill 64K/128K/250K x2 through :8888 (quiet before each size).
P1 switch: write scripts (diff = the 3 exports on each rank, checked), `start-dsv41.sh`, proxy restart.
P2 at +60 s: snapshot, live md5, /proc environ, rdma qp/mr counts. P3: exactness, vision probe (answers read per
challenge, not header regex), rail counters (`port_xmit_data` of both HCAs, both nodes) around cold reps 8K x5 /
32K x3, long cold 64K/128K/250K x2. P4: 5 min idle -> 1 s mem_sampler both nodes + 2 s clocks -> full
OmniScenario-1h (standard front + 30-question bank + thinking matrix + main load, S8 on, served learn dir) -> summary
-> decode gate --reps 3 (one rerun if it fails) -> 10 min idle tail -> tail snapshot -> crash/restart/OOM counts.
Reference for the hour: `results/p26_fullreg_20261221_1925` (same flow, same binary, single run).

## Automatic rollback (restore both backups, `start-dsv41.sh`, proxy restart, verify md5 + env absent + exactness 5/5)
Any of: start failure; md5 not 2534a882/79a3e243; env not exactly as above on either rank; learn dir not the served
one; at P2 RssShmem > 0.2 GiB on either rank; at P2 MemAvailable gain < 1.0 GiB over the served-state base
(`memtrim_abccba_20261225_1358/final_snapshot.json`: n1 5.338, n2 6.912 -> need n1 >= 6.338, n2 >= 7.912);
exactness != 5/5 vs P0 A0 (no rerun); vision < 4/4; during the hour any S8 wrong, engine failure, DSML leak with
tools, scenario abort, crash-regex line, container restart or OOM kill; decode gate failing twice.
The runner applies these itself and logs `ROLLBACK <reason>`.

## Retain gates (failure -> HOLD: NCCL trim keeps serving, owner decides keep or rollback)
- Bank >= 28/30 (reference 28/30). Thinking matrix (M2) pooled correct rate >= reference rate - 1/n (ref 23/28).
- S5, S6 rate rule vs reference (X rate >= ref rate - 1/min(n)). S1 tool ok rate same rule.
- Main load completed >= 85% of reference (562 -> 478).
- Short prompts: P0 probe TTFT p50 <= max(1.10 x ref, ref + 0.3 s) (ref 1.873 s); S3a TTFT p50 same rule (ref 0.507 s).
- Cold reps: 8K median >= 2295 tok/s, 32K median >= 2313 tok/s (95% of the ABCCBA base-arm means 2415 / 2435).
- Long cold (64K/128K/250K): per size post mean >= 95% of P0 pre mean; below that but not both post reps below both
  pre reps = "not attributed" (reported, not a fail).
- Decode gate: greedy >= 83.7 tok/s, MTP acceptance >= 0.70, C2/C4/C8 >= 109.4 / 140.0 / 146.8 (95% of ABCCBA base
  means), streams ok; a single concurrency level below with the rest passing = "not attributed".
- Memory (the purpose): scenario-window mem_sampler min AND median on each node >= reference min/median + 0.8 GiB
  (reference mem from `p26_fullreg_20261221_1925/mem/mem.jsonl` in its scenario window); tail snapshot RssShmem
  <= 0.2 GiB both ranks. A miss here is NO_GAIN (HOLD), not a rollback.
- Rails: both HCAs on both nodes show `port_xmit_data` growth across the cold reps (reported; a rail at 0 = HOLD).

## Verdict
ADOPT if no rollback and every retain gate passes -> commit the rank scripts to the recipes repo, tag
`v2b2-p26-nccltrim`, README note; +24 h read-only follow-up snapshot vs P0 A0 (n1 4.24 / n2 5.95 GiB, heap 1.346 GiB):
RssShmem still <= 0.2 GiB both ranks, heap/RssAnon drift reported. HOLD = report the failing items. ROLLBACK = as above.

## Reviewer claims checked before writing this
- Gate/verdict scripts unchanged after c3274fc (`git log` shows only c3274fc; `git status` clean): correct.
- No exactness rerun fired in any ABCCBA arm (no `exact_rerun.json`): correct, all 5/5 on the first try.
- Vision regexes for challenges 1-2 match the probe's own headers (Fable 10): correct. Read by hand: all 6 arms
  answer circle/red, square/green, 4, INVOICE-8899. The window parses the answer lines instead.
- Decode verdict read as null (Astra 9): correct, `memtrim_verdict.py` read `summary.verdict`; the top-level
  `verdict` is "pass" in all 6 arms and streams ok. ABCCBA verdict unaffected.
- NCCL_DEBUG unset (Fable 9): correct; "no NCCL WARN lines" is weak evidence. The window checks transport by rdma qp/mr
  counts and per-rail byte counters instead of adding NCCL_DEBUG to the treatment.
- TF_DS_ROUND_ROWS unset -> round_rows 16, head gather 4,136,960 B < ring slot 5,941,952 B (Fable 7): correct.
- Base rdma resources on the live pair (before window): rank HCAs qp 98, mr 386, cq 69 each; SUnreclaim 1.22 GiB n1.
