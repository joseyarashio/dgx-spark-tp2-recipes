# rank1 MALLOC_ARENA_MAX=4 — production window gates (independent stage)

Written and committed before `benchmarks/run_arena_r1_window.sh` runs. Verdict: `benchmarks/arena_window_verdict.py`.
Owner request 2026-12-27 (after the 24 h follow-up `memtrim_prodwindow_20261226_1307/followup_24h_snapshot.json`:
Node 2 MemAvailable 5.70-5.75 GiB, below its pre-switch A0 5.954; rank1 heap 1.401 -> 1.553 GiB since the tail).

## Change (and nothing else)
rank1.sh only: `export MALLOC_ARENA_MAX=4  # parity with rank0` (one added line, commit 7b5c333; served file
`rank1.sh.bak.before-arena` md5 18117a61 -> candidate 4ac075c6). rank0.sh unchanged (c7e0a4d2, already has
MALLOC_ARENA_MAX=4). Same p26 binaries 2534a882 / 79a3e243, NCCL trim kept, served learn dir
`~/.cache/dsv41-nvme-imprint-1214`. No proxy, watchdog, start-script or engine change.

## What we expect (measured before the run, read-only, 2026-12-27 15:55)
- rank1 now (no cap): main [heap] 1.553 GiB RSS; 11 non-main arena heaps, 6.1 MiB RSS total.
- rank0 (cap 4): main [heap] 1.853 GiB; 3 non-main arena heaps, 125.5 MiB.
- MALLOC_ARENA_MAX caps only the non-main arenas. The rank1 growth is in the main heap, so the expected idle gain is
  <= ~6 MiB. Risk: with fewer arenas, more threads allocate from the main arena, so the main heap may grow more.
  The stage exists to measure this, not to assume it.

## Flow (one production restart; same as memtrim_nccl_prodwindow except the change)
P0 (served, no restart): quiet -> snapshot (memtrim_snapshot + arena_probe both ranks) -> exactness A0 (5 types)
-> long cold 64K/128K/250K x2. P1: write scripts (rank1 diff = the one export line, checked; rank0 byte-identical),
`start-dsv41.sh`, proxy restart. P2 +60 s: snapshot + arena probe, md5, env, learn dir. P3: exactness, vision,
rails around cold reps 8K x5 / 32K x3, long cold x2. P4: 5 min idle -> 1 s mem_sampler + 2 s clocks -> full
OmniScenario-1h -> summary -> decode gate --reps 3 (one rerun if it fails) -> 10 min idle tail -> tail snapshot +
arena probe -> crash/restart/OOM.
Reference: `results/memtrim_prodwindow_20261226_1307` (same binaries, same flow, NCCL trim, rank1 without malloc env).

## Automatic rollback (restore rank1.sh.bak.before-arena on both nodes, start-dsv41.sh, verify)
Start failure; md5 not 2534a882/79a3e243; env not exactly [MALLOC_ARENA_MAX=4, NCCL_BUFFSIZE=2097152,
NCCL_MAX_NCHANNELS=4, NCCL_PROTO=Simple] on both ranks; learn dir not served; P2 RssShmem > 0.2 GiB either rank;
exactness != 5/5 vs A0; vision < 4/4; during the hour any S8 wrong, engine failure, DSML leak with tools, scenario
abort, crash-regex line, container restart or OOM kill; decode gate failing twice.

## Retain gates (fail -> HOLD: candidate keeps serving, owner decides)
- Bank >= 28/30. M2, S1 tool ok, S5, S6: rate >= ref rate - 1/min(n). Main load completed >= 85% of ref (639 -> 543).
- P0 probe / S3a TTFT p50 <= max(1.10 x ref, ref + 0.3 s) (ref 1.646 / 0.243 s).
- Cold reps: 8K median >= 2295, 32K median >= 2313 tok/s. Long cold per size: post mean >= 95% of P0 pre mean
  (below that but not both post reps below both pre reps = "not attributed").
- Decode: greedy >= 83.7, MTP >= 0.70, C2/C4/C8 >= 109.4 / 140.0 / 146.8, streams ok; one concurrency level below
  with the rest passing = "not attributed".
- Rails: port_xmit_data growth on both HCAs, both nodes, across the cold reps. Tail RssShmem <= 0.2 GiB both ranks.
- Mechanism: tail arena probe on rank1 shows <= 3 non-main arena heaps (cap in effect). Fail = HOLD.

## Memory (the purpose; Node 2), vs reference window and tail
- COSTS_MEMORY (HOLD, recommend rollback): scenario-window n2 MemAvailable median < ref - 0.3 GiB or min < ref -
  0.5 GiB, or tail rank1 heap > ref tail heap (1.401) + 0.3 GiB. Margins sit above the largest ABCCBA same-config
  spread on n2 (base arms: min 0.18 / median 0.06; nccl arms: min 0.47 / median 0.26 GiB).
- GAIN: scenario n2 median >= ref median + 0.2 GiB AND tail rank1 heap <= ref tail heap - 0.1 GiB.
- Otherwise NEUTRAL.

## Verdict
ROLLBACK (automatic) > HOLD (a retain gate failed) > HOLD_COSTS_MEMORY > ADOPT (GAIN) / HOLD_NO_GAIN (NEUTRAL).
HOLD_NO_GAIN keeps the candidate serving; the owner chooses keep (config parity) or revert to 18117a61.
ADOPT / keep -> README note, manifest regen, `post_reboot_verify.py arm`, dry-run. Revert -> restore + restart in a
quiet window. The 1 h window cannot show 24 h heap drift; a follow-up read-only snapshot is offered separately.
