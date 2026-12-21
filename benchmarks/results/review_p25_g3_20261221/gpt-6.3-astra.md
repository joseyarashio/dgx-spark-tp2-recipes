RERUN_OK

Approve a main-only rerun of the unchanged p25 binaries, subject to the scoring and promotion conditions below. The original G3 failure stands. The evidence strongly supports a measurement artifact, not an ownership leak, but the amended G3 is not sufficient by itself to establish ownership correctness.

1. **[should] G3 — all seven original violations are explainable from the raw logs.**

   I independently checked the timestamps, rank 0 state counts, and cumulative eviction counters. Times below are UTC.

   - **03:23:07:** rank 1 `[35,34]`; rank 0 transitions `36→34`, evictions `1→3`. The next rank 0 line arrives 92.7 ms after the final drop. One apparent violation.
   - **03:24:30:** rank 1 `[40,39,38,37]`; rank 0 `41→37`, evictions `5→9`. The four drops span approximately 145 µs. Three apparent violations.
   - **03:28:44:** rank 1 `[59,58]`; rank 0's preceding count is 59 at `03:28:39.163489`, approximately 5.189 s before the first drop. Its next count is 59 at `03:28:49.868966`, approximately 5.516 s after the final drop. Neither falls within ±5 s. The intervening `learned` lines contain no state count. **Both violations against zero are artificial.** Rank 0's eviction counter advances `13→15`.
   - **03:30:58:** rank 1 `[70,69]`; rank 0 `71→69`, evictions `20→22`. One apparent violation.

   That accounts for all seven: five intermediate observations and two empty-window comparisons.

   The 40 supplied rank 1 observations form 29 bursts under the amended definition. Every supplied observation has `staged=0`. The final four drops `[84,83,82,81]` correspond to rank 0 `85→81`, evictions `36→40`, ending at 516 MiB on both ranks.

   **Conclusion:** high confidence that the original G3 failure is a rule artifact. No positive evidence of a persistent leak in these observations. This is not proof that no ownership defect exists.

2. **[blocker — scoring, not engine] Strengthen amended G3 before relying on it for promotion.**

   Comparing completed eviction bursts rather than intermediate drops is justified. The 0.5 s separation also has substantial empirical margin here: the observed multi-drop bursts complete within approximately 4.8 ms, while separate bursts are seconds apart. Nevertheless, this threshold was selected after seeing the data and is not an engine-defined transaction boundary.

   More importantly, the new inequality can miss a genuine leak. Suppose rank 0 drops one state and adds another before logging. Rank 1 fails to release the dropped state. Its count at the drop can still equal rank 0's next count. The amended rule passes that observation despite the retained orphan.

   The supplied logs demonstrate this ambiguity directly: at `03:28:44`, the burst ends at 58 against the next rank 0 count of 59. One retained state could consume that entire margin. Furthermore, the `03:25:31` and `03:25:36` bursts both map to the same subsequent rank 0 state line. The comparison is not one-to-one.

   Before rerunning, predeclare these additional requirements:

   - A missing subsequent state-count line is **UNVERIFIED**, never zero, skipped, or PASS.
   - Report every burst's previous/next counts, matching delay, eviction-counter delta, and whether multiple bursts share a comparator.
   - Reconcile total observed drops against rank 0 eviction-counter growth over a common interval, explicitly accounting for non-eviction cleanup drops. The supplied run is encouraging: 40 drop observations and a final cumulative eviction count of 40.
   - Require a genuinely quiescent final ownership observation, with `staged=0` and no unexplained count discrepancy. Fail closed if that observation cannot be established.
   - Test the scorer against synthetic missing-drop, retained-state, missing-comparator, and empty-log cases before the rerun.

   The stronger long-term invariant is rank-local ownership by snapshot ID at a common acknowledged boundary, not merely a count inequality. That requires instrumentation beyond the supplied diff.

   **Unverified:** implementation of amended scoring and missing-data handling. Inspect with:
   `git show af3f045 -- benchmarks/` and `git grep -nE 'rank1_held|last_staged|violations|burst' af3f045 -- benchmarks/`.

3. **[blocker — promotion evidence] The final `staged=0` observation is not demonstrably post-load.**

   The last supplied rank 1 line is at `03:35:49.842754Z`; the scenario reports completion at `03:36:05Z`, approximately 15 seconds later. `heldNote()` is called on `snap_drop`, not at load completion.

   Consequently, the dossier establishes **last observed staged count = 0**, not necessarily **post-load staged count = 0**. The cron summary's final rank 0 count of 82 also differs from the supplied final raw count of 81.

   For the rerun, obtain a final observation after workload drain, for example through a controlled cleanup that generates a final drop, followed by the corresponding rank 0 state report. Do not silently substitute a pre-drain observation.

   **Unverified:** actual drain boundary and any subsequent state changes. Inspect complete timestamped rank logs and the scenario event log under `benchmarks/results/p25_stage_20261221_1052/`, using:
   `grep -rEn 'run_done|rank1_held| states,|snap_drop' benchmarks/results/p25_stage_20261221_1052/`.

4. **[should] Carrying G1 and G2 forward is acceptable, with explicit qualifications.**

   There is no technical reason to repeat the ablation or all four injected failures solely because the ownership scoring rule changed.

   - G1: two valid standalone repro runs were GREEN. The first returned `PRECONDITION NOT MET`, not GREEN. The DSKV version bump provides a credible explanation, but exclusion was not specified in the original gate. Record this as **two valid passes plus one invalid attempt**, not three passes. A fresh standalone repro after restart would cheaply remove the ambiguity.
   - The four fault scenarios report correct recovery, fail-closed logging, and unchanged restart counts.
   - G2: candidate verification produced `8/8` equal in dedicated tests and `70/70` equal in main; nostate produced `2/8` unequal. Sensitivity is demonstrated.
   - Preserve binary identity `9ea34149/4a6ef180` and ablation provenance `9489355b/9feb4e76`. Record the carried evidence separately from the new run.

   Repeat S8, S4, main-load verification, ownership, memory, and latency measurements. Require nonempty cached and cold correctness samples, actual recalled restores, and nonempty verification coverage. Do not permit a vacuous PASS.

   **Unverified:** detailed fault-request assertions beyond the supplied summaries. Inspect `benchmarks/results/p25_stage_20261221_1052/f_*.log` and `benchmarks/run_p25_stage.sh`.

5. **[should] ACK handling and `linkLost` are materially improved; bounded failure detection remains unverified.**

   Setting `answered=true` before `peerAcks()` is correct. An interrupted or malformed read must not cause `errdefer` to consume another primitive's response. The updated drain test, malformed-frame test, and peer-down test support the intended distinction.

   Negative follower answers and local restore errors remain recoverable. Transport failures terminate with exit 70 rather than continuing with uncertain distributed state. I see no demonstrated path in the supplied changes that converts an ordinary negative ACK into an unnecessary exit.

   `sendDrop()` also correctly treats frame construction or transmission failure after protocol advancement as fatal. This can include a local allocation failure, but once the step has advanced, continuing without protocol recovery would be unsafe.

   The remaining concern is **a silent peer that never closes or answers**. `linkLost()` handles returned errors; it does not itself impose a deadline. The same applies to handshake reads.

   **Unverified:** receive/send deadlines, partial-frame behavior, `begin()`/`flush()` failure semantics, and paired restart guarantees. Inspect:
   - `git grep -nE 'fn (recv|send|begin|flush|peerAcks)|SO_RCVTIMEO|SO_SNDTIMEO|poll\\(' 668e255858 -- zig/src`
   - `docker inspect --format '{{json .HostConfig.RestartPolicy}}' dsv41-rank0`
   - The equivalent rank 1 inspection and paired-watchdog configuration.

   Exit 70 alone is not evidence that both ranks restart in step.

6. **[should] DSKV v2 correctly invalidates legacy files; size validation needs a representability check.**

   Both `snapReadFn()` and `loadHalf()` now check magic, version, token position, and both part sizes before accepting a file. Invalidating v1 files is appropriate given the possibility of previously persisted clobbered rows.

   However:

   ```zig
   @as(u32, @truncate(b_bytes))
   ```

   checks only the low 32 bits. The same applies to `a_bytes`. If either expected size can exceed `u32` range, the header does not establish the actual expected size.

   Prefer checked conversion on both read and write paths, rejecting unrepresentable sizes, or document and enforce the maximum legal geometry. I see no evidence of an actual overflow in this run.

   **Unverified:** maximum supported extent, exact file-length validation, and write-side header construction. Inspect:
   `git grep -nE 'planeBBytes|snapBytes|header\\[5\\]|header\\[6\\]|DSKV_VERSION' 668e255858 -- zig/src/families/dsv41/`.

7. **[blocker — production configuration] Do not leave VERIFY enabled for normal serving.**

   `verifyRestored()` is not performance-neutral instrumentation. It allocates a device buffer and two host buffers, copies the slot state, synchronizes the model stream, performs two device-to-host transfers, and compares the results before sending the affirmative ACK.

   This affects follower wait, scheduling, and memory pressure. In particular, the observed follower maxima of 115.5 ms in-place and 109.5 ms copied cannot be attributed solely to production restore behavior.

   There is also a coverage defect: every allocation, copy, or synchronization failure silently returns from verification, after which the caller ACKs success. A clean `same=true` record set is therefore not sufficient without coverage reconciliation. The supplied `55+9+6=70` restore observations matching 70 verification records is reassuring for this run.

   Require the rerun to reconcile successful restores to verification records and report skipped checks as UNVERIFIED. Longer term, emit explicit `verify_error` records.

   After validation, restart into the unchanged p25 binaries with **both test variables absent**, then perform a production-mode health and warm-recall smoke test. `TF_DS_RECALL_VERIFY=0` is insufficient because the code tests environment-variable presence.

   **Unverified:** production environment after promotion. Check on each respective node:
   `docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' dsv41-rank0 | grep '^TF_DS_RECALL_'`
   and the corresponding rank 1 command.

8. **[should] Fault hooks cover meaningful partial restores, but not transport failure or every cleanup path.**

   `restore_late` and `r0restore` are well placed: both fail after row import and before restoring the rank-local slot part. These are stronger tests than rejecting the operation before mutation. The four successful recovery scenarios are substantive evidence.

   They do not establish that a transport failure during an ACK or partial drop recovers through the real container/watchdog topology. Nor does G2 independently validate the recalled row contents: it compares the restored rank-local part against the kept part.

   The proposed shared-recall, two-recall, live-writer, cut-in, and pool-pressure scenarios are the right next tests. Add a controlled transport-loss/restart integration case before treating distributed restart behavior as validated.

   **Unverified:** complete stale-marking and resource cleanup following partial restore. Inspect `git show 668e255858:zig/src/families/dsv41/lanes.zig`, particularly `fillOpen`, `restoreKept`, `restoreHalf`, and `snapReadFn`.

9. **[nit] Preserve gate provenance and distinguish validation latency from serving latency.**

   Keep the original `febab91` result as FAIL and label the 29-burst rescoring exploratory. The amended document's heading still claims it was committed before any p25 run; correct that provenance. The dossier also gives 11:40 and 11:45 for the amendment. Resolve with `git show -s --format=fuller af3f045`.

   G4 is an unambiguous PASS on the supplied measurements: 3.258 GiB minimum, zero seconds below 3 GiB, swap growth −1 MiB. G5 is reporting-only; supply the missing recall p90 using a declared percentile convention and explicitly label all VERIFY-on measurements.

**Promotion decision:** retain p24-ack until the prospective main rerun passes, the amended scorer handles incomplete evidence correctly, final ownership is observed at a defensible drain boundary, and p25 is returned to a test-hook-free serving configuration. I find no demonstrated engine defect in the supplied diff that warrants rebuilding p25 or repeating the entire stage. I would not, however, authorize automatic promotion based solely on `af3f045` reporting zero burst violations.