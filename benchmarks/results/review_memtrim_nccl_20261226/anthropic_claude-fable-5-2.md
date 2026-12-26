ADOPT_WITH_CONDITIONS

**Findings**

1. **(blocker for window start, not for the decision) The production window has no predeclared gates.** It has no concurrent base arm and its reference, p26_fullreg_20261221_1925, is 4 days old. Commit thresholds and rollback criteria before the restart, as was done for c3274fc.

2. **(nit) The A/B gates were predeclared and applied as written.** The gate commit is 13:58:16 and the runner started 13:58:44. I compared memtrim_verdict.py with the gate text rule by rule (gain, COSTS_MEMORY, cold "not attributed", decode single-level, capacity 85%) and they match.
   - Unverified: that the verdict and runner scripts were not edited after that commit. Settle with `git log --format='%h %ci' -- benchmarks/memtrim_verdict.py benchmarks/run_memtrim_abccba.sh` and `git status --short benchmarks/`.
   - The runner has an exactness-rerun path that is not in the gates. Snapshot-to-exactness took 32–33 s in all six arms, same as A0, so it probably never fired. Unverified: `ls results/memtrim_abccba_20261225_1358/r*/exact_rerun.json` must be empty.

3. **(should) The mechanism explains about 70% of the gain.** RssShmem drops 1.094 GiB per rank and RssAnon 0.06 GiB, against a MemAvailable effect of +1.617 / +1.593 GiB. The remaining 0.46 / 0.44 GiB is reproducible (A/A 0.038 / 0.016) but unattributed.
   - Kernel QP/MR slab or GPU-side NCCL buffers on unified memory are plausible causes, but the snapshot records neither.
   - Unverified: `grep -E 'Slab|SUnreclaim|PageTables' /proc/meminfo` and `nvidia-smi --query-compute-apps=pid,used_memory --format=csv`, base vs trimmed.

4. **(should) Nearly all the shmem gain comes from NCCL_MAX_NCHANNELS.** zero_maps goes 149 to 29, and 120 × 9.19 MiB = 1.077 GiB of the 1.093 GiB zero_rss drop. The other ~16 MiB fits the 2 MiB buffer on the 8 surviving maps. NCCL_PROTO=Simple shows no shmem contribution.
   - Unverified: `/proc/<pid>/smaps` of a trimmed rank.
   - Only the bundle was tested, so adopt the bundle unchanged. A channels-only arm is a follow-up.

5. **(should) PROTO=Simple rests on a premise that does not hold in this fork.** MiaAI enables it because their RoCE path carries collectives of 1 MiB or less. Here prompt.zig:1081, 1360 and 1476 call `e.comm.allGather` directly, so small prompt-pass gathers always use NCCL. That covers short uncached tails (about 20 KiB per row) and the 258,560-byte head gather.
   - Bytes are covered: exactness was 5/5 in all arms, S8 wrong was 0/37, and the 1-byte and Info startup gathers passed in 4 trimmed starts.
   - Latency is not covered: no gate measures short-prompt TTFT, and cold reps are 8K/32K only.
   - Unverified: TTFT by uncached-token bucket per arm from `r{1,2,5,6}_*/scenario/rows.jsonl` and `decode_gate.json`.

6. **(should) Long prefills (64K–250K) are probably unaffected but were not measured.** The largest collective is 2048 × 5120 × 4 = 41.9 MB, already reached at 8K, so longer prompts add repetitions rather than size. Cold ratios of 1.005 and 1.014 sit inside A/A spread (54 / 70 tok/s).
   - ~252K prompts completed in every arm, but neither their speed nor their bytes were compared.
   - Unverified: tok/s by size from the done lines in `r*/rank0.log`; prompt lengths in `run_cutin_resume_probe.py`; the chunk-row cap (TF_FILL_* handling in prompt.zig).

7. **(nit) The decode fallback to NCCL looks unreachable for the main gathers.** R×5120 and R×64640 are always divisible by 4. The head gather exceeds the 5,941,952-byte slot only at R ≥ 23, and round_rows defaults to 16 (4,136,960 bytes).
   - Unverified: TF_DS_ROUND_ROWS in /proc environ; `ew.n % 4` for the Engram gather (`grep -n engramWidth families/dsv41/*.zig`); any `.exchange(` callers (`grep -rn '\.exchange(' families/dsv41/`).
   - If it does fire, it uses the same allGather call already exercised from 1 byte to 40 MiB, so the risk is latency, not bytes.

8. **(nit) Rail usage under 4 channels is unverified.** NCCL_IB_HCA and TF_RDMA_DEVICES name the same two HCAs, so NCCL and the decode ring share rails. Check `/sys/class/infiniband/{rocep1s0f0,roceP2p1s0f0}/ports/1/counters/port_xmit_data` around a 32K prefill. Rail-loss behaviour was not tested in either state.

9. **(should) "No NCCL WARN lines" is weak evidence.** NCCL_DEBUG appears in none of the shown docker or rank env, so NCCL may not log warnings at all. Unverified: `docker exec dsv41-rank0 sh -c 'tr "\0" "\n" </proc/$(pgrep -f tensorfold-native|head -1)/environ | grep ^NCCL'`.

10. **(should) Two of the four vision checks are vacuous.** The regexes `circle.*red` and `square.*green` match the probe's own headers ("[Challenge 1: Circle/Red]"). The runner.log excerpts show correct answers for challenges 1–3; challenge 4 is cut off. S5 at 48/48 corroborates independently. Read `r{2,5}_nccl/vision.log` directly.

11. **(should) Power is ample for memory and thin for everything else.**
    - Memory: the effect is about 40× A/A, and all 4 trimmed starts (r2–r5) show 29 maps and 0.135 GiB.
    - Speed: only regressions above roughly 3% are excluded. The +1.2–1.6% at C2–C8 is not a gain.
    - Capacity: the 0.94 ratio is uninterpretable. Reference arms were 247 and 306, and completed counts drift with arm order (247, 239, 313, 284, 281, 306). External load per arm is unverified (proxy :8889 log per arm window).
    - Correctness rates: S6 at 5/5 and S8 at 0/37 cannot see rare failures.

12. **(should) The gain is durable for 20–25 minutes under load, but a day is unverified.** It is a level shift: n1 min +1.58 and median +1.60 GiB; n2 min +1.85 and median +1.65 GiB. The idle-to-min drawdown is unchanged (n1 2.18 vs 2.22 GiB).
    - The day-long drift is untouched: A0 showed heap 1.346 and RssAnon 2.26 GiB.
    - All arms used empty learn dirs. The base final snapshot with the served learn dir is n1 5.338 (heap 0.968) and n2 6.912 GiB. Expect about 6.9 / 8.5 GiB in production, not 7.6.

13. **(should) Item 2 (malloc) stays out.** It failed its own gate (−0.223 / −0.005 GiB), had S6 at 3/4 and C4 at 0.971, and would confound the window.
    - NO_GAIN was reached too quickly as a judgement of the idea. The r4 n1 idle value is an outlier (A/A 0.421), and n1 scenario min/median were higher in both malloc arms.
    - The test also started from a 0.26 GiB heap, while the served heap is 0.97 to 1.35 GiB. Retest separately with a served-like learn dir and a long soak.

**Conditions for the production window**

Before the restart:
- Commit the window gates and rollback criteria below.
- Run the three checks from finding 2 and record the output of the command in finding 9.
- From existing A/B data, compare short-prompt TTFT (finding 5) and prefill tok/s at 64K and above (finding 6), trimmed vs base arms.
- Run the A0 exactness probe on the served pair.
- Keep rank0.sh.served (md5 c4bf7ff0) and rank1.sh.served.
- Change both ranks together, using the same three export lines before `exec`. No malloc change, and no change to memguard floors or the admission barrier.

At 60 s after the restart:
- Binaries are 2534a882 / 79a3e243.
- Env is exactly the three NCCL vars on both ranks, plus MALLOC_ARENA_MAX=4 on rank0 only.
- zero_maps is 29 and RssShmem is at most 0.2 GiB on both ranks.
- MemAvailable is at least 6.5 GiB on n1 and 8.0 GiB on n2.
- Exactness is 5/5 against A0 (c3ad3e5253a0, a5c88d7bef40, 37b7b4308cd3, e1b812065df7, 4d0e81d04e86), with no rerun.
- Vision is 4/4, read by eye.

During the hour:
- Engine failures 0, S8 wrong 0, DSML leaks 0, no aborts, 0 crash-regex lines, 0 container restarts.
- S5, S6, the 30-question bank and the thinking matrix are judged by the pooled-rate rule against the reference.
- Cold medians: 8K at least 2295 tok/s and 32K at least 2313 tok/s. Add one or two reps at 64K, 128K and about 250K, each at least 95% of the size-matched base.
- Decode ×3: greedy at least 83.7 tok/s, MTP acceptance at least 0.70, C2 / C4 / C8 at least 109.4 / 140.0 / 146.8, streams ok.
- Short-prompt TTFT p50 and p95 are no worse than the reference by more than 10%.
- Main-load completed is at least 85% of the reference.
- mem_sampler runs at 1 s on both nodes; min and median are not below the reference by more than 0.3 GiB.

Idle tail and follow-up:
- Re-snapshot: RssShmem still at most 0.2 GiB and 29 maps.
- At +24 h, snapshot against A0 (n1 4.24, n2 5.95 GiB). RssShmem must still be at most 0.2 GiB; report heap and RssAnon drift.

Rollback (restore both served scripts, run start-dsv41.sh, restart the proxy, verify md5, env absent and exactness 5/5) on any of:
- start or ring-open failure;
- any exactness mismatch;
- S8 wrong or engine failures above 0;
- any crash line;
- a speed gate failing twice in a row;
- RssShmem above 0.2 GiB, or a MemAvailable gain below 1.0 GiB against final_snapshot.json.