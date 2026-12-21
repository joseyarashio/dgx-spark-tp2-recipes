RELEASE_WITH_CONDITIONS

Approve the fork-only p26 release at `5e2053e74a`, subject to closing the evidence and documentation conditions below. The supplied results support the recall fix, including a sensitive answer-level control and a prospective ownership gate. I find no demonstrated engine defect requiring a rebuild, HOLD, or REVERT. I would not, however, publish an unconditional claim that every release assertion has been independently verified.

## 1. Release conditions

1. **[blocker — release evidence] Establish that G6 completed its required post-recovery repro.**

   Amendment 2 requires automatic recovery within ten minutes, correct binaries, **and a GREEN repro after recovery**. Amendment 3 retains G6.

   The supplied evidence establishes:

   - Rank 1 killed during a request.
   - In-flight request disconnected.
   - Automatic recovery in 359 seconds, below the 600-second limit.
   - Correct live binaries `2534a882/79a3e243`.
   - Watchdog activity consistent with automatic recovery.
   - Runner and `gates.txt` declaring PASS.

   It does **not** show the post-recovery repro result. The runner proceeds from `recovered=1` at 14:58:39 to `ALL HARD GATES PASS` at 14:58:40. That is insufficient evidence to distinguish a real warm-recall repro from a health check.

   **Unverified:** whether `recovered=1` incorporates a GREEN repro or merely service readiness. Settle with:

   ```sh
   git grep -nE 'recovered=|G6|repro' -- 'benchmarks/*p26*.sh'
   find benchmarks/results -path '*p26*' -type f \
     | grep -Ei 'g6|repro|recover'
   ```

   If the runner already requires the repro, archive its result. Otherwise perform the missing recovery validation; repeat the drill if the original recovery boundary cannot be established. This is not grounds to rebuild p26.

2. **[blocker — release claims] Do not publish a capacity-equivalence conclusion from the supplied ABBA evidence.**

   Section 5 has an empty `verdict.json` field. The runner establishes four completed scenarios, not their capacity results. A successful scenario exit is not evidence of unchanged admission capacity, throughput, latency, or rejection rates.

   **Unverified:** the actual comparison, its metrics, and any pass criterion. Settle with:

   ```sh
   d=benchmarks/results/capacity_abba_p23_p26_20261221_1508
   cat "$d/verdict.json"
   find "$d" -type f | sort
   git grep -nEi 'abba|capacity.*p23|p23.*p26' -- benchmarks/
   ```

   Either supply and review the comparison or explicitly label capacity parity **unestablished** in the release notes. Capacity was not a predeclared p26 hard gate; missing comparative evidence need not block a correctness release that makes no capacity claim.

3. **[blocker — release hygiene] Verify the final serving environment and exact tag contents.**

   The stage establishes clean environments at 14:58:41. Subsequently, ABBA switched binaries four times and R2 ran verification-enabled candidates and old controls. The final R2 restart establishes the correct binaries, but not the final environment or serving-directory isolation.

   **Unverified:** final environment after 17:51:56. On each respective host:

   ```sh
   docker inspect --format \
     '{{range .Config.Env}}{{println .}}{{end}}' dsv41-rank0 \
     | grep '^TF_DS_RECALL_'
   ```

   Repeat for `dsv41-rank1`. Require no output on either. Verify R2's learn-directory isolation and final launch configuration:

   ```sh
   git grep -nE 'TF_DS_RECALL_|[Ll][Ee][Aa][Rr][Nn]|scratch|[Ii]mprint' \
     -- 'benchmarks/*edge*.sh' 'benchmarks/*abba*.sh'
   ```

   The proposed recipes README text and recipes commit are also **unverified**. Settle with:

   ```sh
   git status --short
   git rev-parse HEAD
   git grep -n -A100 'Imprint recall fix' HEAD -- README.md
   ```

   Tag the reviewed recipes commit, not an unspecified moving HEAD. In the engine repository, verify `git rev-parse p23-recallfix` resolves to the full commit beginning `5e2053e74a`.

## 2. Previous review conditions

4. **[should — met] Prospective gate amendment and preservation of earlier failures.**  
   Previous Fable 1–2, 13; Astra 1–2, 9.

   The original p25 failure was not retroactively converted into a pass. The two count-aligned reruns also remain failures. Amendment 3 is recorded at `ee4b5f5`, 14:14:31, before the p26 stage began at 14:14:58 and before the build.

   The approximate `~14:20` prose conflicts with the commit timestamp but does not, on the supplied evidence, invalidate prospective scoring. Correct the prose. The gate evolution is technically justified: overlapping operations make counts an imperfect proxy for distributed ownership.

5. **[should — met] Stronger ownership gate, final reconciliation, and scorer sensitivity.**  
   Previous Fable 2; Astra 2–3.

   The p26 result is materially stronger than either proposed p25 amendment:

   - 171 ownership events on each rank.
   - Final sets of 61 on each rank.
   - Zero rank 1 extras, zero rank 0-only IDs, zero refusals.
   - No violations or unverified comparisons.
   - Injected leak rejected.
   - Independent count diagnostic: 55 drops against 55 evictions, 43 equality points, zero violations, final 61/61.
   - Count scorer rejects the injected +1 with 45 violations.

   These are convincing positive results. They do not establish that the scorer rejects every malformed or incomplete trace; see findings 15–16.

6. **[should — met] Fresh binary-specific repro and fault evidence.**  
   Previous Fable 3; Astra 4, 8.

   p26 was rebuilt, so p25 correctness results were not simply carried over. The standalone repro was GREEN on its first attempt. All four fault cases reported correct answers, one fail-closed event each, and unchanged restart counts on the new binary pair.

   The earlier rc=2 ambiguity does not affect the p26 result. The predeclared allowance was not needed.

7. **[should — partly met] Verification coverage and production-mode main load.**  
   Previous Fable 4, 8; Astra 4, 7.

   The main load ran in the declared serving configuration, with 13 recalls and 84 restores. Dedicated verification produced 8 same, zero different. The five edge cases add 15 same, zero different. The p25 nostate sensitivity result was explicitly carried as a test of the check, not as p26 correctness evidence. That distinction is acceptable.

   The main load correctly did not use VERIFY. The dedicated verification summaries do not independently establish that every eligible restore emitted a verification record.

   **Unverified:** skipped verification paths and exact coverage in the dedicated runs. Settle with:

   ```sh
   find benchmarks/results -path '*p26*' -type f \
     | grep -Ei 'verify|rank0|rank1'
   git grep -n -A80 'fn verifyRestored' 5e2053e74a \
     -- zig/src/families/dsv41/lanes.zig
   ```

   Reconcile successful restores against verification lines for each VERIFY-enabled phase. Do not describe the 84 serving-mode restores as byte-verified.

8. **[should — partly met] ACK handling, link loss, and restart semantics.**  
   Previous Fable 5–6, 10; Astra 5, 8.

   The earlier answered-before-read and drain assessment stands. The supplied p26 diff adds ownership logging rather than changing that protocol behavior.

   G6 now exercises real peer loss and watchdog recovery. It does not establish exit 70, bounded transport detection, or clean SIGTERM behavior. Those are separate claims from automatic cluster recovery.

   **Unverified:** underlying deadlines and `begin()` semantics:

   ```sh
   git grep -nE 'fn (recv|send|begin|flush|peerAcks)|SO_RCVTIMEO|SO_SNDTIMEO|poll\(' \
     5e2053e74a -- zig/src
   ```

   Check the deployed restart policy on both hosts:

   ```sh
   docker inspect --format '{{json .HostConfig.RestartPolicy}}' dsv41-rank0
   ```

   Repeat for rank 1. The observed watchdog recovery is stronger evidence of the actual deployment path than an assumed Docker restart policy.

9. **[should — partly met] DSKV invalidation and persistence integrity.**  
   Previous Fable 7; Astra 6.

   Version 2 invalidation and part-size checks address the demonstrated legacy-cache risk. The operational consequence—old Imprints must be learned again—is appropriate.

   The dossier does not close the earlier questions about checked size conversion, exact body length, torn writes, or atomic persistence. No new evidence demonstrates that any of these caused the recall defect or failed at the tested geometry.

   **Unverified:** inspect:

   ```sh
   git grep -nE 'DSKV_VERSION|planeBBytes|snapBytes|@truncate|rename|fsync|sync\(' \
     5e2053e74a -- zig/src/families/dsv41/
   ```

   Treat these as follow-up hardening, not as evidence that the tested recall fix is defective. Do not advertise v2 as comprehensive corruption detection.

10. **[should — partly met] Test hooks, handshake, and ownership instrumentation.**  
    Previous Fable 8.

    The commit history establishes a versioned handshake and the p26 diff establishes per-ID ownership logging, including a `~` event for dropping an unknown ID. This materially improves observability.

    **Unverified:** real mixed-version connection behavior, both send/receive orderings, and complete stale cleanup:

    ```sh
    git show 5e2053e74a:zig/src/families/dsv41/prompt2d.zig
    git show 5e2053e74a:zig/src/families/dsv41/lanes.zig
    ```

    Require coordinated upgrades of both ranks. Do not promise that every old/new pairing immediately refuses startup without a real mixed-version check.

11. **[blocker — partly met] Clean serving environment.**  
    Previous Fable 9; Astra 7.

    Explicitly met at the end of the p26 stage; not demonstrated after the subsequent R2 restore. Close as described in finding 3. Presence-based test hooks must be absent, not set to `0`.

12. **[should — partly met] Ablation isolation and cache hygiene.**  
    Previous Fable 11.

    The two identified nostate-written v2 files were deleted on both nodes and the amendment specifies a scratch directory. ABBA reports scratch cleanup. Those address the original concern.

    R2's old control was run later; the supplied logs do not identify its directories or file-format provenance. Verify isolation under finding 3 rather than assuming the earlier cleanup covers every subsequent experiment.

13. **[should — not met in dossier] Serving latency and comparative baseline.**  
    Previous Fable 12; Astra 9.

    The main load ran without VERIFY, satisfying the measurement configuration prerequisite. The prescribed G5 p50/p90/max breakdown and separate P0 rejection reporting are absent. No usable p24 comparison is supplied.

    **Unverified:** inspect:

    ```sh
    git grep -nE 'p90|follower load wait|burst.*429|G5' -- benchmarks/
    find benchmarks/results -path '*p26*' -type f \
      | grep -Ei 'latency|timing|main|scenario'
    ```

    G5 is reporting-only. Missing numbers constrain performance claims, not the correctness verdict.

14. **[nit — partly met] Provenance and diff completeness.**  
    Previous Fable 13 and the earlier truncated-diff concern.

    The p26 delta is visible and consistent with a logging-only change. The larger 15-file change list contains additional work unrelated to recall. It is not a substitute for the precise release-range review.

    **Unverified:** exact release boundary and complete recall-related diff:

    ```sh
    git diff --stat d420189a99..5e2053e74a
    git diff d420189a99..5e2053e74a -- zig/src/families/dsv41/
    git show -s --format=fuller ee4b5f5
    ```

    Run the last command in the recipes repository. Preserve earlier failed results and distinguish the p26 logging change from the underlying fix commits.

## 3. Technical assessment of the new evidence

15. **[should] G3 by ID is the right invariant for this defect class, but not a complete ownership proof.**

    The new instrumentation avoids the p25 count ambiguity. A follower can legitimately hold one fewer state while a save is in flight. Conversely, equal counts can conceal different IDs. Comparing sets directly is the correct improvement.

    Important limitations:

    - “Rank 0 ever kept this ID” is weaker than validating the full lifecycle of that ID.
    - A rank 0 keep and drop both omitted by rank 1 can escape an end-set comparison if the state is gone before drain.
    - Duplicate keeps, duplicate drops, premature follower drops, and ID reuse require explicit transition checks.
    - `~` is useful evidence but must not be silently treated as a successful release of a previously held ID.
    - `ownNote` on rank 1 measures membership in `kept`; it does not independently prove staged-buffer cleanup, correct device contents, or physical non-overlap.
    - The ten-second drop rule needs an explicit treatment of timestamp skew, truncated tails, and incomplete capture.

    The visible diff also logs a successful follower load before its affirmative ACK, whereas rank 0 logs the corresponding keep after the load exchange. Therefore, a naive rule requiring the rank 0 keep timestamp to precede the rank 1 keep would itself reject legitimate operations.

    **Unverified:** exact scorer implementation:

    ```sh
    cat benchmarks/g3_ids.py
    cat benchmarks/g3_score.py
    ```

    Add synthetic tests for empty/truncated logs, missing follower save, missing drop, premature drop, duplicate transitions, unknown-ID drops, and inconsistent logged set sizes. Replay the recorded `n` field against the reconstructed set after each event.

    I would not invalidate this p26 PASS merely because a more exhaustive checker is possible. The independent count reconciliation and answer-level evidence substantially reduce the residual concern.

16. **[should] Verify the drain boundary rather than relying on the runner's wording.**

    The runner reports:

    > `[drain probe 1] rank1_held lines since load end: 55`

    The entire count analysis also reports exactly 55 drops. That is suspicious: either all drops occurred after the load ended, the message describes cumulative lines rather than new lines, or the timestamp/filtering logic is wrong.

    This does not demonstrate a leak. It does weaken the claim that a new post-drain observation was definitely obtained. The supplied JSON also omits the actual final staged value.

    **Unverified:** inspect the runner's filtering and raw event timestamps:

    ```sh
    git grep -nE 'since load end|drain probe|run_done|rank1_held' \
      -- 'benchmarks/*p26*.sh' benchmarks/g3_score.py
    find benchmarks/results -path '*p26*' -type f \
      | grep -Ei 'rank0|rank1|scenario|drain'
    ```

    Establish the last workload event, probe start, final ownership changes, final `rank1_held` with `staged=0`, and the corresponding rank 0 observation. If the message is merely mislabeled, fix the runner output. If no post-drain observation exists, obtain a controlled one before claiming that property.

17. **[should] R2 is strong, sensitive answer-level evidence.**

    All five candidate cases pass; all five controls fail:

    - Shared recall.
    - Two recalls.
    - Live writer.
    - Cut-in.
    - Pool pressure.

    More importantly, the controls fail in the relevant way. In each control, the victim's initial cold answer is correct, the subsequent victim request reports `cached=8192`, and its answer is wrong. The surrounding requests shown are correct. These are not generic runner errors, timeouts, or cold-cache precondition failures.

    The candidate victim also receives `cached=8192` and is correct in every case. All five candidates have actual recalls, zero reported fail-closed events, zero context-full events, zero stale events, and unchanged restart counts. The verification counts sum to 15 comparisons with zero differences.

    This is a **sensitive positive control for reproducing the answer-level defect**. It is materially stronger than five candidate-only GREEN results.

    Qualifications:

    - Candidate and control prompts have different generated values and names; these are structurally matched scenarios, not identical-input paired trials.
    - The control reports `copied` where the candidate reports `in place` for the relevant additional restore. That is consistent with a placement change but means the execution paths are not identical.
    - Control verification is `0/0`, not evidence of successful byte verification.
    - Candidate R2 ran with VERIFY; the main stage provides the complementary serving-mode evidence.
    - Five cases establish demonstrated coverage, not exhaustive concurrency correctness.

    **Unverified:** exact `base0` binary provenance and case construction:

    ```sh
    git grep -nE 'base0|victim_cached|two_recalls|pool_pressure|live_writer' \
      -- benchmarks/
    ```

    Identify the control commit and binary hashes in the published report. Do not silently equate `base0` with p23 without that mapping.

18. **[should] ABBA is a useful design, but the visible elapsed times do not establish capacity.**

    The scenario durations are:

    - p23: 21.4 and 21.7 minutes; mean 21.55.
    - p26: 21.1 and 22.3 minutes; mean 21.70.

    The mean difference is approximately **+0.7% elapsed time**. The p26 same-build spread is 1.2 minutes, substantially larger than the 0.15-minute difference between build means. The p23 spread is 0.3 minutes.

    This supports a narrow statement: no gross scenario-duration regression is apparent in these four runs. It does **not** establish equivalent capacity.

    Specific confounders:

    - **Empty scratch Imprint:** if each arm starts empty, the comparison measures cold learning and subsequent within-run reuse, not an established warm serving cache. If scratch is shared or reused, order and DSKV incompatibility can bias the comparison.
    - **Ordering:** ABBA balances a simple linear time trend. It does not eliminate nonlinear thermal, memory-pressure, filesystem-cache, or workload drift.
    - **A/A:** the adjacent p26 repetitions and separated p23 repetitions give limited same-build variability evidence. They do not constitute a calibrated A/A noise floor or an equivalence test.
    - **Correctness:** a known-bad control can complete requests quickly while returning wrong answers. Raw completion rate and correct-answer capacity must be distinguished.
    - **Workload:** fixed scenario duration, client pacing, admission limits, request/token mix, and cache-hit opportunity can obscure a capacity change.

    **Unverified:** inspect the ABBA script and verdict artifacts identified in finding 2, including per-arm learn-directory initialization, offered and completed work, token counts, 429s, latency, memory, and recall frequency.

    A full additional capacity campaign is unnecessary for a narrowly described recall-correctness release. It is necessary before making stronger performance-equivalence claims.

19. **[should] G6's recovery time is acceptable against the declared gate; its diagnostic coverage is incomplete.**

    The watchdog ran at 14:52:39, immediately around the kill, and next started at 14:57:44. It finished at 14:58:39. That timing plausibly explains approximately five minutes of detection delay plus restart time. The observed six-minute outage is within the ten-minute predeclared limit.

    The failed in-flight request is expected under this recovery design. It must be disclosed, not counted as successful transparent recovery.

    The absent rank 0 log is **not** by itself a reason to reject p26. Amendment 2 explicitly makes the rank 0 exit path reporting-only. Conversely, container recreation does not prove that rank 0 exited with 70, saw `linkLost`, or even exited independently before watchdog intervention.

    Archive both ranks' logs outside the containers before the next destructive drill. Test a silent or stalled rank separately; killing a container exercises connection loss, not every form of peer failure.

    **Unverified:** rank 0's actual exit path in this drill. If retained, inspect historical events on the head:

    ```sh
    docker events \
      --since 2026-12-21T06:52:30Z \
      --until 2026-12-21T06:59:00Z \
      --filter container=dsv41-rank0
    ```

    If neither events nor external logs survive, the historical exit path remains unverified. Do not infer it from recovery alone.

20. **[should] Main-load correctness and memory evidence support release within the tested envelope.**

    The serving-mode stage supplies:

    - S8: 22 observations, 11 cached and 11 cold, zero wrong in either group.
    - 13 recalls and 84 restores.
    - No aborts or unexpected restarts.
    - Node 1 minimum available memory 3.347 GiB.
    - Zero seconds below 3 GiB.
    - Zero swap growth.

    G4 is an unambiguous PASS, not a conditional learn-write dip. The observed headroom above the threshold is 0.347 GiB; avoid describing this as ample memory margin.

    **Unverified:** the literal meaning of `s4_dsml_valid: [0,23]`. The runner treats it as passing, but the field name could be misread as zero valid outputs rather than zero failures. Settle with:

    ```sh
    git grep -n 's4_dsml_valid' -- benchmarks/
    ```

    Publish the result with explicit numerator and denominator labels.

## 4. README and tag disposition

21. **[should] Tighten the known limits before tagging.**

    The proposed README limits are directionally correct. I recommend the following wording:

    > **Scope:** Fork-only DeepSeek-V4.1 TP=2 Imprint disk-recall fix. This is not an upstream TensorFold release or an upstream vulnerability claim.
    >
    > **Upgrade:** Upgrade both ranks together. The lane protocol and DSKV cache format have changed. Legacy DSKV v1 Imprints are rejected and learned again; expect cold-cache performance during relearning.
    >
    > **Failure behavior:** Recoverable recall or restore failures fall back to prompt recomputation. Loss of a rank can disconnect in-flight requests. Clients must handle request failure; transparent replay is not provided.
    >
    > **Recovery:** Automatic recovery depends on the configured cluster watchdog. A rank-loss drill recovered service in 359 seconds with the approximately five-minute watchdog schedule. This is one observed recovery, not a maximum outage guarantee. Rank 0's exact exit path was not captured. Silent-peer detection latency has not been established.
    >
    > **Validation:** The tested two-node configuration passed the recall correctness, injected-failure, ownership-by-ID, and memory checks. Five targeted edge scenarios passed on the candidate and reproduced wrong cached answers on the old control. Test-only recall verification and fault variables must be absent during normal serving.

    Add the capacity qualification from finding 2 unless the missing comparison supports a narrower quantified statement.

    In particular, replace **“link loss detected only by the 5 min watchdog”** with **“automatic recovery was observed through the approximately 5 min watchdog; rank-local detection and exit were not captured.”** The former asserts an engine-level fact that the drill did not establish.

22. **[nit] Preserve an immutable release evidence bundle.**

    Record the full engine and recipes commit IDs, rank-specific binary hashes, gate commit `ee4b5f5`, runner versions, raw gate artifacts, R2 control identity, and G6 recovery evidence. Prefer full SHA-256 artifact hashes alongside the existing abbreviated MD5 identifiers.

    Retain the p25 failures and the distinction between post-hoc diagnostics and prospective p26 gates. That history strengthens rather than weakens the release rationale.

## Final disposition

Authorize these tags once findings 1–3 are closed and the README reflects finding 21:

- **`joseyarashio/TensorFold`** — `dgx-spark-tp2-p26-recallfix` at `5e2053e74a`.
- **`dgx-spark-tp2-recipes`** — `v2b2-p26-recallfix` at the reviewed, explicitly recorded recipes commit.

**Keep p26 as the serving candidate.** The old control reproducibly corrupts cached answers in the targeted scenarios; reverting to that behavior is not justified by a missing capacity report or incomplete rank-exit diagnostics. The remaining release conditions concern recovery evidence, final deployment hygiene, and the accuracy of published claims—not a demonstrated failure of the recall fix itself.