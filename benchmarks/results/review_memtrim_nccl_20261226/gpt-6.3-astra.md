ADOPT_WITH_CONDITIONS

**Approve item 1 for the production regression window, not yet for unconditional permanent adoption.** The memory improvement is substantial, reproducible, and supported by a directly observed mechanism. The A/B satisfies the material predeclared gates. The remaining uncertainty concerns long-prefill performance, sustained serving with the production learn directory, and communication-path coverage—not evidence of an existing correctness regression.

## Numbered findings

### 1. [should] The gates were predeclared, and item 1 passes on the supplied evidence.

Commit `c3274fc` is timestamped 13:58:16 +0800; the runner started at 13:58:44, **28 seconds later**. The runner records that commit before the first experimental restart. The ABCCBA ordering, treatment comparisons, scratch learn directories, and served binary identifiers match the declared protocol.

Independent recalculation supports `KEEP_CANDIDATE`:

- Both ranks exceed the 0.8 GiB mechanism threshold.
- Both nodes exceed the 0.2 GiB idle gain threshold with complete separation.
- Neither node triggers scenario memory cost.
- Correctness, cold prefill, decode, and capacity satisfy their numerical gates.
- No speed exemption is needed for item 1.

However, the implementation is less fail-closed than the written protocol:

- `C["hard"]` relies on the absence of `gates.txt` failures rather than independently validating all hard-gate artifacts.
- Exactness permits a retry after a mismatch, without explicitly distinguishing first-attempt success in the final verdict.
- Missing S5/S6 denominators can silently omit those checks.
- Missing or zero completed counts can silently omit the capacity check.
- Scenario aborts are collected but not enforced.
- The first two vision regexes can match the challenge descriptions themselves rather than model answers.
- The script does not enforce the decode gate's own verdict or stream-cleanliness flags.

The supplied runner evidence substantially mitigates these deficiencies for this run. They are not grounds to reverse the decision, but the verdict JSON alone is insufficient as a production acceptance certificate.

**Unverified:** whether any arm required an exactness retry, and whether all vision responses independently satisfy the expected answers. Check:

```bash
cd /home/joseyarashio/dgx-spark-tp2-recipes/benchmarks
T=results/memtrim_abccba_20261225_1358
find "$T" -name exact_rerun.json -print
cat "$T"/r*/vision.log
cat "$T"/r*/exact.json
```

### 2. [should] The memory mechanism is convincing, but approximately 0.45 GiB per node remains unattributed.

The strongest evidence is the treatment-linked reversal of shared-memory usage:

- Rank0 RssShmem: 1.229 → 0.135 GiB, **−1.094 GiB**.
- Rank1 RssShmem: 1.229 → 0.136 GiB, **−1.093 GiB**.
- Both ranks' `/dev/zero` resident memory: 1.197 → 0.104 GiB.
- Both ranks' zero-map counts: 149 → 29.
- Host Shmem falls by approximately the same amount.
- RssAnon falls by another approximately 0.06 GiB per rank.

Against the measured idle `MemAvailable` gains of **+1.617 GiB and +1.593 GiB**, the directly observed shared and anonymous resident-memory reductions account for approximately 1.15 GiB per node.

The remaining approximately 0.44–0.46 GiB is plausible additional memory relief, but **not demonstrated to be IB QP/MR slab savings**. `MemAvailable` is not a simple process-RSS accounting identity, particularly on this unified-memory system. RssShmem, `/dev/zero` RSS, and host Shmem must not be added together; they substantially describe the same memory.

The result is valid without assigning the residual to a specific allocator.

**Unverified:** exact NCCL connection counts, QP/MR allocations, and kernel-memory attribution. Establish with matched baseline/treatment captures on both nodes:

```bash
grep -E '^(MemAvailable|Shmem|Slab|SReclaimable|SUnreclaim|KernelStack|PageTables|Unevictable|Mlocked|Cached):' /proc/meminfo
sudo -n rdma resource show qp
sudo -n rdma resource show mr
sudo -n cat /proc/slabinfo
```

Do not advertise the borrowed recipe's specific 128→8 connection claim as independently measured on this fork.

### 3. [should] The gain survives the measured load, not just startup.

Recalculating the scenario-window effects from the individual arms:

- Node 1 mean minimum: 3.788 → 5.370 GiB, **+1.582 GiB**.
- Node 1 mean median: 4.235 → 5.839 GiB, **+1.604 GiB**.
- Node 2 mean minimum: 4.500 → 6.354 GiB, **+1.855 GiB**.
- Node 2 mean median: 5.185 → 6.836 GiB, **+1.651 GiB**.

Every candidate arm beats every baseline arm on both minimum and median, on both nodes. This is particularly persuasive because the operational objective is host memory headroom during service, rather than an isolated reduction in process RSS.

The result also reverses when returning to baseline in r6. That substantially weakens a simple time-drift explanation.

**Limitation:** durability is demonstrated over approximately 22–24 minutes of scenario activity per NCCL arm, not a day of production serving. The original A0 rank0 heap was 1.346 GiB, versus approximately 0.26 GiB in fresh scratch arms and 0.968 GiB after restoring the served configuration. This is direct evidence that the fresh-arm memory state does not fully represent mature production.

Do not project the fresh 7.59 GiB candidate idle headroom onto a day-old production process.

### 4. [should] Correctness risk is low for the demonstrated TP2 path, but NCCL is not absent from decode or startup.

The supplied engine source supports the intended reasoning:

- `Comm.allGather` transfers data in rank order.
- Model reductions add the gathered fp32 partials in rank order rather than delegating floating-point reduction ordering to NCCL.
- Changing NCCL protocol, channels, or buffer size should therefore not change the intended arithmetic or gathered bytes.
- All six arms matched A0's five token fingerprints, including sampled-seed and tool-call cases.

The important message sizes are:

- Prompt attention gather: `2048 × 5120 × 4` = **40 MiB per rank**.
- Prompt head gather: `64640 × 4` = **258,560 bytes per rank**.
- Decode head gather at 16 rows: `16 × 64640 × 4` = **4,136,960 bytes**, below the 5,941,952-byte ring slot.

The 2 MiB NCCL buffer is not a 2 MiB collective-size ceiling. Larger gathers must be transported through multiple chunks. The relevant concern is throughput or a transport implementation defect, not inherent truncation from the configured buffer size.

There are two material qualifications:

1. `gatherF32` falls back to NCCL when the ring is absent, a slice exceeds the slot, or `count % 4 != 0`. For the stated head width, **23 rows** would exceed the slot. The supplied default `round_rows=16` fits, but the dossier does not prove every production gather shape and runtime bound.
2. Ring initialization itself performs **two** NCCL all-gathers: the queue-pair information exchange and a one-byte readiness barrier. Successful starts in r2/r5 are meaningful direct coverage of these operations.

**Unverified:** actual fallback frequency and maximum runtime gather shapes. Inspect:

```bash
cd /home/joseyarashio/TensorFold-dsv41-zig
rg -n 'TF_DS_ROUND_ROWS|round_rows|max_rows|ring_bytes|gatherF32\(' .
```

Definitive runtime fallback coverage would require branch counters or tracing around `families/dsv41/prompt.zig:174–176`. It is not necessary to modify the served binaries for this production window.

### 5. [should] The two-rail RoCE and Spectrum-X configuration was exercised, but transport selection is not fully demonstrated.

The experiment preserved the served binaries and network configuration. Both NCCL arms started successfully, completed substantial workloads, and recorded zero NCCL warnings or errors and zero container restarts.

That is strong deployment-specific evidence. It is more relevant than the borrowed recipe's results on a different TensorFold fork.

It does not independently establish:

- Both NCCL RoCE rails carried traffic.
- The `spcx` plugin was selected for every communicator.
- The effective channel count and protocol matched the requested settings.
- No alternate transport was selected.

The `/proc` environment and memory-map changes establish that the treatment reached the processes and materially changed resource consumption. They do not prove every transport detail.

**Unverified:** inspect existing logs first:

```bash
grep -Ei 'NCCL.*(NET/|plugin|channel|proto|BUFFSIZE|Using network|IB/)' \
  results/memtrim_abccba_20261225_1358/r{2,5}_nccl/rank{0,1}.log
```

If those logs lack initialization detail, a separate diagnostic restart with `NCCL_DEBUG=INFO` and `NCCL_DEBUG_SUBSYS=INIT,NET,GRAPH,ENV,TUNING` would settle much of this. Do not silently add debug settings to the production acceptance treatment.

### 6. [should] No material measured speed regression; long-prefill throughput remains the principal performance uncertainty.

Measured candidate/reference ratios:

- Cold 8K: **1.005**, approximately +0.5%.
- Cold 32K: **1.014**, approximately +1.4%.
- Greedy decode: **0.999**, approximately −0.1%.
- MTP acceptance: **1.000**, unchanged.
- C2 aggregate: **1.016**.
- C4 aggregate: **1.012**.
- C8 aggregate: **1.015**.

The cold-prefill mean differences are substantially smaller than the respective observed within-state spreads of 54.2 and 70.0 tok/s. The greedy decode difference is similarly negligible relative to arm-to-arm variation.

The concurrency numbers are encouraging, but insufficient to claim a speed improvement.

Long prompts were not absent: the candidate arms recorded 45 and 38 prefills with at least 8K uncached tokens, versus 45 and 51 in baseline, with maximum prompts around 252K in every arm. This provides meaningful functional and stability coverage.

However, **maximum prompt length is not evidence of equal long-prefill speed**. A 250K prompt can also contain substantial cached context. The dossier does not provide controlled 64K–250K uncached throughput, TTFT, or concurrent decode interference.

Because the prompt pass directly uses NCCL for large gathers, reducing available channels could degrade bandwidth or overlap. Conversely, the fixed 2048-row chunk size means a longer prompt does not automatically produce proportionally larger individual NCCL messages. The risk is cumulative and workload-dependent.

**Unverified:** inspect actual uncached-token and elapsed-time records:

```bash
grep -h 'done' results/memtrim_abccba_20261225_1358/r{1_base,2_nccl,5_nccl,6_base}/rank0.log
```

A matched 64K/128K/approximately 250K comparison should be part of acceptance, using existing comparable baseline data where available.

### 7. [should] Capacity passes, but the observed decrease should not be dismissed as noise.

Mean main-load completions:

- Baseline: `(247 + 306) / 2 = 276.5`.
- NCCL: `(239 + 281) / 2 = 260`.
- Ratio: **94.03%**, a **5.97% decrease**.

This comfortably passes the predeclared 85% threshold. Nevertheless, both corresponding outer-pair comparisons favor baseline: 239 versus 247, and 281 versus 306.

External production traffic, differing request mixes, and differing scenario completion times make a causal interpretation unreliable. Those factors explain why the observed difference is inconclusive; they do not establish that it is harmless.

There are only two independent restarted arms per state, in a single session. Thousands of one-second memory samples are not thousands of independent treatment repetitions. Likewise, repeated decode calls do not eliminate arm-level variation.

The memory effect is large relative to the observed variation. The statistical evidence for performance equivalence is much weaker.

The production window should explicitly examine offered load, completion rate, request mix, TTFT, tail latency, 429s, and external traffic where recorded.

### 8. [should] Correctness evidence is favorable but sparse for some scenarios.

The NCCL comparison gives:

- S5: 48/48 candidate versus 38/38 reference.
- S6: 5/5 candidate versus 7/7 reference.
- S8: 0 wrong out of 37 successful candidate responses versus 0 out of 41 reference responses.
- Engine failures and active-tools DSML leaks: zero.
- Supplied vision verdict: 4/4 every arm.

These satisfy the declared rules. S6 in particular has too little exposure to exclude a meaningful low-frequency failure rate. The five exactness probes also demonstrate reproducibility of those cases, not universal byte identity for arbitrary prompt lengths or batch shapes.

The full question bank, thinking matrix, vision checks, and longer mixed workload are therefore necessary, rather than ceremonial confirmation.

### 9. [nit] The verdict and runner have reporting ambiguities worth fixing separately.

- The extracted decode `verdict` is null despite every logged decode invocation reporting `"pass"`. Read the correct JSON level and require both the verdict and clean-stream flags.
- `NO_GAIN` currently includes memory-cost failures, whereas the written protocol distinguishes an explicit memory regression from merely failing to gain. That distinction does not affect these observed arms.
- The runner's final paused cron-job message is not evidence that the ABCCBA failed. The restore, snapshot, verdict, and runner exit were recorded beforehand.
- The runner is not generally fail-closed on remote copy, snapshot, probe, and log-collection failures. Production acceptance must require complete artifacts, not merely a successful wrapper exit.

These should be addressed without retrospectively changing the experiment's numerical thresholds.

### 10. [should] Keep item 2 out of production.

The incremental malloc treatment produces:

- Node 1 idle effect: **−0.223 GiB**.
- Node 2 idle effect: **−0.005 GiB**.
- Rank0 heap reduction from approximately 0.26 to 0.058 GiB, but RssAnon decreases by only approximately 0.019 GiB.

The smaller heap is not equivalent to reclaimed system memory. The target metric did not improve.

The S6 result also falls from 5/5 to 3/4. It passes the permissive predeclared pooled rule, but does not provide a reason to adopt an otherwise unnecessary change.

The result establishes `NO_GAIN` under this experimental horizon, not that allocator tuning could never help after substantially longer uptime.

**Preserve rank0's existing `MALLOC_ARENA_MAX=4`. Preserve rank1's existing absence of malloc overrides. Do not introduce either threshold variable or change either arena setting.**

## Exact conditions for the production window

The following are acceptance conditions for the proposed production deployment. Any additional thresholds below are prospective production criteria, not retroactive changes to the ABCCBA verdict.

### A. Before restart

1. Save both current production rank scripts, including the worker's actual rank1 script, their checksums, and a verified restoration procedure.
2. Add exactly these exports immediately before `exec` in **both** production rank scripts:

   ```bash
   export NCCL_MAX_NCHANNELS=4
   export NCCL_BUFFSIZE=2097152
   export NCCL_PROTO=Simple
   ```

3. Require a reviewed diff containing only those exports, plus optional explanatory comments. No binary, malloc, RDMA, HCA, graph, KV-pool, parallelism, proxy, watchdog, or model configuration changes.
4. Preserve the served learn directory exactly:

   ```text
   /home/joseyarashio/.cache/dsv41-nvme-imprint-1214
   ```

   Do not substitute, clear, or recreate it.
5. Validate both scripts with `bash -n`, and verify the worker copy matches the intended rank1 script.
6. Inspect the production runner and historical reference before restarting:

   ```bash
   cd /home/joseyarashio/dgx-spark-tp2-recipes/benchmarks
   cat run_p26_fullreg.sh
   find results/p26_fullreg_20261221_1925 -type f | sort
   ```

   **Unverified:** the full-regression runner's restart behavior, exact scenario parameters, baseline metrics, and historical acceptance thresholds are not included in the dossier. Confirm them and record the comparison criteria before starting. Ensure the runner does not perform a second restart or replace the served learn directory.

### B. Restart and live verification

7. Perform **one coordinated production restart** using the existing cluster procedure. Restore normal proxy and watchdog operation after startup.
8. Verify live binary identifiers `2534a882` and `79a3e243`, and preferably record full executable checksums.
9. Verify the actual engine processes' `/proc/<pid>/environ`, not merely shell files or Docker configuration:
   - Rank0: the three new NCCL variables and existing `MALLOC_ARENA_MAX=4`.
   - Rank1: the three new NCCL variables and no malloc overrides.
10. Verify the live rank0 command line uses the served learn directory. Confirm healthy endpoints, expected rank connectivity, and unchanged RDMA configuration.
11. After the same 60-second settle interval, capture both nodes' memory snapshots. Require the shared-memory mechanism to reproduce: at least **0.8 GiB lower rank RssShmem on each node** relative to the approximately 1.229 GiB baseline.
12. Capture startup logs and inspect both ranks for NCCL warnings/errors, RDMA failures, unexpected fallback, and restarts.

### C. Regression workload

13. Run the complete `run_p26_fullreg.sh` flow against the production configuration:
   - OmniScenario-1h standard, not `SCN_MAIN_ONLY=1`.
   - Full 30-question bank.
   - Thinking matrix.
   - Standard main load.
   - S8 fingerprint coverage.
   - Existing vision and tool-call correctness checks.
   - Decode gate with three repetitions.
   - Ten-minute idle tail.
14. Run the five A0 exactness probes and independently verify their token hashes. Require a documented explanation of any mismatch rather than silently accepting a successful retry.
15. Sample both nodes' memory at one-second intervals throughout the workload and idle tail. Record `MemAvailable`, Shmem, rank RssShmem, RssAnon, heap, swap activity, and proxy/memguard events.
16. Compare long-prefill performance at 64K, 128K, and approximately 250K uncached tokens where matched reference data exist. Record effective uncached tokens, prefill tok/s, TTFT, and concurrent decode impact. If corresponding baseline data are missing, mark that comparison **unverified** and obtain a matched comparison before claiming long-prefill neutrality.
17. Record external traffic and 429s separately from benchmark failures wherever the existing logs permit. Apply the same historical workload settings and comparison methodology.

### D. Acceptance and rollback

18. **Immediate rollback** on any of the following:
   - Rank startup failure, unexpected restart, crash, panic, collective hang, CUDA/RDMA failure, or NCCL transport error.
   - Incorrect production configuration, binary identity, or learn directory.
   - Confirmed token corruption, S8 fingerprint error, active-tools DSML leak, or new engine-originated 5xx/truncated response.
   - New memory-pressure instability, repeated memguard emergency action, or material service availability degradation.

19. **Do not retain the change as accepted** unless all of the following hold:
   - All established `p26_fullreg_20261221_1925` correctness and regression gates pass.
   - All required artifacts are present, no scenario abort occurs, and decode reports an explicit pass with clean streams.
   - Five exactness hashes match A0 and vision responses independently pass 4/4.
   - Greedy decode, MTP acceptance, and aggregate concurrency performance remain within the predeclared 95% comparison framework.
   - Comparable cold-prefill measurements remain at least 95% of reference; a repeatable greater-than-5% long-prefill slowdown requires investigation before retention.
   - Main-load completions remain at least 85% of comparable reference, with no material unexplained deterioration in tail latency, admission behavior, or external-client service.
   - Both ranks retain the shared-memory reduction throughout the run.
   - Scenario minimum and median `MemAvailable`, and the ten-minute idle tail, show that the benefit survives the served learn-directory workload without a compensating memory cost.

20. If a hard gate fails, restore the saved scripts on both hosts and perform a coordinated rollback restart using the same production learn directory. Verify original process environments, binary identifiers, health, proxy, and watchdog. Preserve all failed-run artifacts.

21. After a passing window, perform a **24-hour read-only follow-up** on both nodes' headroom, heap/RssAnon growth, swap activity, admission behavior, NCCL logs, and restart counts. This is necessary to distinguish the demonstrated shared-memory saving from unrelated long-uptime allocator growth.

**Bottom line:** The ABCCBA provides unusually strong evidence for a real, operationally useful NCCL memory reduction of approximately 1.6 GiB per Spark under the tested workload. There is no demonstrated correctness or material speed regression that justifies blocking the production window. Proceed with the three NCCL exports only, retain the original malloc configuration, and make permanent acceptance contingent on the served-directory regression and the explicit rollback criteria above.