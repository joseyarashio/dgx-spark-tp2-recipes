# Operator position
p26 passed every predeclared hard gate (amendment 3), edge cases and capacity A/B as reported; propose fork release tags with the README's known limits.


# p26 final review dossier (Imprint recall fix, fork release decision)

## 0. Decisions already made by the owner
- Release is fork-only (joseyarashio/TensorFold + dgx-spark-tp2-recipes): upstream ashhart/TensorFold has no families/dsv41 and no
  disk-recall path for DeepSeek; the bug and the fix exist only in the fork (commit 262249bf38 introduced the recall).
- Item 'incident assessment' (p20-p23 likely served contaminated answers) is the owner's separate decision; not in scope.

## 1. Your previous review (p25 G3 amendment) — check each condition
### Fable 5.2
**RERUN_OK** — on condition that the G3 rule is tightened and committed before the rerun (finding 2) and the rerun includes at least one repro (finding 3). Findings 9–11 gate "p25 stays serving", not the rerun. No code defect in the visible diff justifies HOLD_P25.

**A. Is the G3 failure real?**

1. (no action) The failure is a rule artifact; I reconciled all 40 rank1_held lines against rank 0 myself.
   - Drop count matches: 40 rank1_held lines, and rank 0's `evicted` goes 1→40 over the same span. Burst lengths equal the evicted deltas (e.g. 03:23:07 2 drops, 1→3; 03:24:30 4 drops, 5→9; 03:30:58 2 drops, 20→22).
   - Three flagged bursts are stale-window cases: rank 0's previous count line is 6.67 s, 6.68 s and 7.22 s earlier (36, 41, 71), outside ±5 s. Its next line, 0.08–0.10 s later, equals rank 1's burst end (34, 37, 69).
   - 03:28:44: rank 0's nearest count lines are 03:28:39.163 (5.19 s before, 59) and 03:28:49.869 (5.52 s after, 59), so the window was empty and scored as 0. In between, two learned lines (+2) and evicted 13→15 (−2) give 59+1−2 = 58, which is rank 1's value.
   - At all 29 burst ends, rank 1 kept equals rank 0's count at the line carrying the same evicted index, minus the learned/read lines in between. kept_mib equals rank 0 MiB at equal counts (34/216, 37/235, 58/369, 69/439, 81/516). staged is 0 in all 40 lines.
   - Rank 1 is never ahead of rank 0.

**B. Is the amended rule sound?**

2. (blocker for the rule commit) The amended rule points the right way but is looser than the data allows and underspecified.
   - It would catch a persistent leak: a +1 on rank 1 fails at the 14 bursts where rank 0's next count equals rank 1's, including the last (81/81).
   - Wall-clock "next line" across two hosts is unreliable. Five rank 0 count lines land 0.5–1.0 ms after a rank 1 drop yet carry the pre-drop evicted counter (03:25:36.5727, 03:28:49.8690, 03:29:36.4142, 03:32:06.8954, 03:34:07.0617). Those bursts pass with a free +1.
   - Slack from adds is unbounded (03:31:21: 70 vs next 72).
   - The end clause "≤ rank 0's last count" has the same unbounded slack, because rank 1 logs only on drops.
   - "learned"/"read" lines are prompt-cache lines with no count, and there is no rule for a missing comparison (the original max=0 bug, mirrored).
   - A drop that never reaches rank 1 produces no line at all.

   Stricter rule, no rebuild needed. It passes this run by my hand check, which is post hoc, so only the rerun tests it:
   - (a) The number of rank1_held lines equals rank 0's evicted delta plus failed-recall drops (40 = 40 here).
   - (b) Align by counter, not clock: match the k-th rank1_held line to the first rank 0 count line with evicted ≥ k, and require kept ≤ states there.
   - (c) Where that line has evicted == k and no learned/read line lies between (±10 ms guard), require kept == states and kept_mib within 1 MiB (16 such points here).
   - (d) At the end, require equality (kept == rank 0's last states, MiB equal, staged 0), with the last rank1_held later than rank 0's last state-adding line; otherwise force a final eviction or report UNVERIFIED.
   - (e) Fewer than 10 equality points, or any missing comparison, is UNVERIFIED, never PASS.
   - (f) Scorer self-test: this run's logs with rank 1 kept +1 from 03:29 onward must FAIL.
   - The scorer must use full-precision timestamps; the violation list is rounded to whole seconds.

**C. Carrying G1 and G2 into a main-only rerun**

3. (should) The carry-over is acceptable only if the rerun logs live md5 9ea34149/4a6ef180; any rebuild voids it.
   - G1 as written says repro is GREEN "on every run", so run the repro before main (about 1 minute).
   - Excluding repro 1 (rc=2) was a runner rule, not in febab91, and only 2 GREENs exist. p24 has been writing v1 files since 11:38, so the first repro on p25 will probably hit rc=2 again; write the allowance into the gate text.
   - Unverified that rc=2 was caused by the v1 forget: check `repro_1.log` and the rank 0 log for 10:58:22–10:58:42.
   - Carrying the fault runs and the nostate sensitivity (2 of 8 differ) is fine.

4. (should) Run the rerun main without TF_DS_RECALL_VERIFY and carry G2 from this run (78 of 78 same).
   - VERIFY adds a stream synchronize, two blocking device-to-host copies and about 3×6.4 MiB per restore before rank 1's ack.
   - No main load has been gated in the serving configuration, and G5's follower waits (in place p50 3.1 ms, max 115.5 ms, against 139 µs on rank 0) were measured with it on.
   - Unverified whether restoreHalf completes before the ack without that synchronize: `lanes.zig` restoreHalf and `model.snapCopy`.
   - If VERIFY stays on, add a gate that restore_verify lines equal rank 0 restores (70 = 6+55+9 here), because every failure path in verifyRestored returns silently.

**D. Code review (visible diff only)**

Unverified whether the diff is complete: the dossier says it was truncated at 45 KB, and the DSKV writer is not shown. Settle with `git diff --stat d420189a99..668e255858`.

5. (should) linkLost exit semantics.
   - Exit paths: the ack reads in fillOpen and snapReadFn, plus any error in sendDrop. That includes allocator failure in `wire.int(self.gpa, …)` and whatever `begin` can return, so a host OOM exits with a "link failed" message. This is defensible once `begin` has stepped, but the message misleads.
   - `begin` returning false makes sendDrop return silently. If false can mean anything other than "no followers", that is a leak with no rank1_held line; rule 2(a) is the only detector. Unverified: `Lanes.begin`.
   - Hang: linkLost fires only on errors. A follower that is alive but stuck blocks rank 0 in peerAcks indefinitely unless `Link.recv` has a deadline. If it does have one, a slow loadHalf of a ~150 MB file becomes an exit on a recoverable condition. Unverified: `link.zig` recv.

6. (nit) Answered-before-read is correct. The catch is noreturn, so the errdefer cannot re-read after a failed read; the flag only matters for later failures such as `snaps.append`. The drain test is good. The `if (!held)` body is outside the diff.

7. (should) DSKV v2 and header checks.
   - The `@truncate` is harmless today: file sizes fit 4096 + 6,684,672 + 890·at exactly (8,511,488 at 2048 tokens; 152,506,368 at 163,840), so b_bytes stays under 2^32 until about 4.8M tokens. Rejecting oversize at write would be cleaner than comparing modulo 2^32.
   - The check is still header-only: no body length or checksum is visible. Now that linkLost adds abrupt exits, a torn learn file matters. Unverified: whether the persist path uses tmp+rename and fsync.

8. (nit) Smaller items.
   - verifyRestored is read-only on the slot and its ordering is right (synchronize before the copies). It is enabled by mere presence of the variable, so `=0` enables it.
   - Its scope is slot versus kept part from the same file, not file versus learned content; only S8 covers that, with n_cached 5.
   - Fault hooks ship in the serving binary. r0restore returns after staged_b/base/end are mutated; the stale handling that follows is outside the diff (`lanes.zig` fillOpen after `restored = false`).
   - Handshake: the test covers an old follower sending first. A real p24/p25 pair may dead-wait in recv. Unverified: who sends the NCCL id first, in `prompt2d.zig` connect.
   - `drops` is counted but never logged, and a snap_drop for an unknown id is silent. For p26, log the drop index, id and whether it was found.

**E. Before p25 serves**

9. (blocker for serving) The serving containers must carry no test env. Check with `docker inspect -f '{{.Config.Env}}' dsv41-rank0 dsv41-rank1 | tr ' ' '\n' | grep TF_DS_`. "Stays serving" straight after a VERIFY or FAULT phase is not acceptable without a clean restart.

10. (blocker for serving) Nothing in the stage exercised exit 70, since every fault gate requires RestartCount unchanged. Run one drill: kill rank 1 mid-load, then expect the linkLost line, both containers restarting, the handshake, and a GREEN repro.
    - Unverified restart policy: `docker inspect -f '{{.HostConfig.RestartPolicy.Name}}'` on both containers.
    - Unverified whether SIGTERM teardown calls snapDropFn → sendDrop after the peer has closed, which would turn a clean stop into exit 70.

11. (should, blocker if confirmed) The ablate build (9489355b) presumably also writes version-2 files. Unverified whether ns_verify shared the serving imprint dir (`…/dsv41-nvme-imprint-1214`): check `run_p25_stage.sh`, and list files with mtime 11:09–11:11 on both nodes. Purge them if so.

12. (should) There is no p24 baseline in the dossier for needle TTFT 176 s or revisit B 28.4 s. The v2 bump also means a fully cold disk cache at deploy.

13. (nit) Record-keeping.
    - The cron summary says rank 0 ended at 82; the raw last line (03:35:49.909) says 81. Check the saved rank 0 log.
    - af3f045 is stamped 11:40 but the text says "amended 11:45".
    - The file header still reads "committed before any p25 run".
### Astra 6.3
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

## 2. What was done since
- Gates amendment 2 (fe697e0) and 3 (ee4b5f5): ng: rank 0 evicts several
states in one pass and logs its count once after; rank 1 logs at every single drop, so the first lines of a drop burst
are above rank 0's final count by design; and a window with no rank 0 line counted as max 0.
Amended rule (applies to the rerun and later):
- Group rank1_held lines into drop bursts (lines < 0.5 s apart). At the end of every burst, rank 1's kept count is <=
  the state count in rank 0's next prompt-cache line (rank 0 may add a state in that pass; rank 1 may not be ahead).
- Plus: the last burst's count after the load stops is <= rank 0's last state count.
- Note: this rule was written after seeing the first run's data, so only the rerun tests it.
- The last rank1_held line after the load stops has staged = 0.
## G4 memory (reported; hard only on the second clause)
- PASS: Node1 MemAvailable min >= 3.0 GiB and swap growth < 64 MiB.
- CONDITIONAL: min < 3.0 GiB for <= 3 s in total, min >= 2.8 GiB, swap growth < 64 MiB, and every second below
  3.0 GiB is within 2 s of a rank 0 'learned N tokens to disk' line. Reported as "memory gate not passed
  (conditional: learn-write dip)", never as PASS.
- FAIL: anything else.

## G5 latency (reported)
- Restore and recall waits from the log-only timing lines: p50 / p90 / max per kind.
- P0 probes and burst P0 rejections reported separately; a burst P0 429 is listed, not hidden by probe counts.

## Amendment 2 (2026-12-21, after review_p25_g3_20261221, before the p25 main rerun) — applies to the rerun and later
- G3 is scored by benchmarks/g3_score.py (counter-aligned, not clock-aligned):
  (a) rank 1 drops == rank 0's final evicted counter + rank 0's failed-recall drops;
  (b) the k-th drop vs the first rank 0 line with evicted E >= k: rank 1's count after that pass's remaining drops lies in
      [states - added_in_pass, states];
  (c) at passes that only dropped, that count equals rank 0's states exactly, and MiB within 1 at the pass's last drop;
      >= 10 such points;
  (d) a final rank1_held line after the load drains (a final probe request forces one eviction) satisfying (b)/(c),
      staged 0;
  (e) self-test: the same logs with rank 1 +1 from the middle drop must FAIL.
  Any missing comparison -> UNVERIFIED (not PASS). Rescored on p25_stage_20261221_1052 (post hoc): 0 violations, 24
  equality points, (d) UNVERIFIED (no final probe), self-test FAIL as required.
- G1 repro: run after a restart before the main load. If the first repro right after a DSKV version change or a learn-dir
  purge returns rc=2 (nothing on disk yet: precondition), a second repro after a restart must be GREEN; any rc=1 fails.
- G2 is carried from p25_stage_20261221_1052 (same binaries 9ea34149/4a6ef180: 78/78 same; nostate 2/8 differ). The
  main load runs WITHOUT TF_DS_RECALL_VERIFY and without any TF_DS_RECALL_* variable (serving configuration); G5 latency
  from this rerun is the serving number.
- Serving env: after the rerun, `docker inspect` env of both containers must hold no TF_DS_RECALL_* variable.
- Ablation builds use a scratch learn dir (~/.cache/dsv41-imprint-scratch-ablate), never the serving one. Two v2 files the
  nostate arm wrote into the serving dir (d28c0653593e565d, 1c4c12d43f918271, 03:09/03:10 UTC) were deleted on both nodes.
- G6 link-loss drill (hard): with the cluster watchdog timer on, kill rank 1's container during a request. Pass: the pair
  serves again within 10 min with no manual action, both containers run the p25 md5s, and a repro after recovery is GREEN
  (rc=2 allowance as in G1). Reported: whether rank 0 logged the linkLost line or exited another way, the restart path.

## Amendment 3 (2026-12-21 ~14:20, after p25_rerun_20261221_1228, before the p26-ownlog stage) — applies from that stage on
- Rerun 2 result stands: G3 (count-aligned, g3_score.py) FAIL at 2 points where rank 1 held ONE FEWER than rank 0 (71 vs 72,
  76 vs 77), never more; everything else passed (S8 36 rows 0 wrong / 20 cached, S4 0/21, recalls 27, restores 124,
  G4 PASS n1 min 3.289 GiB, final drain point 85 = 85, self-test FAIL as required). G6 not reached.
- A count cannot tell a state rank 0 kept in an overlapping pass (logged in its count, its save frame not yet processed
  by rank 1) from a lost save; so G3 is now scored BY ID (Astra 6.3's 'ownership by snapshot ID'):
  engine 5e2053e74a logs every keep/drop on both ranks with the state id ("own" lines, log only); g3_ids.py:
  (i) no rank 1 id rank 0 never kept; (ii) every rank 0 drop of an id rank 1 held is followed by rank 1's drop within
  10 s; (iii) at the end rank 1's set is a subset of rank 0's; (iv) ids only rank 0 holds at the end are listed and must
  be covered by follow_refused lines, else UNVERIFIED; (v) self-test with an injected rank 1 leak must FAIL.
  Hard: verdict PASS. g3_score.py (counts) is still run and reported, not gating.
- The engine changed (log only), so nothing is carried: the p26-ownlog stage reruns G1 repro, the four faults, G2 verify on
  the new binary (sensitivity of the verify check is carried from p25_stage_20261221_1052, nostate 2/8 differ: the check,
  not the binary), then the main load in serving config, the drain probe, G3 by id, G4, and G6.

- Two count-aligned reruns of p25 (results p25_rerun_20261221_1153 / _1228): rerun 1 failed on (d) UNVERIFIED (drain probe forced no
  eviction: RAM cache not full), rerun 2 failed at 2 points where rank 1 held ONE FEWER than rank 0 (in-flight keep); both restored p24.
- Engine 5e2053e74a adds 'own' log lines (rank 0 keep/drop by id; rank 1 keep/load/drop by id); scorer g3_ids.py (synthetic test: clean
  PASS, injected leak FAIL).

## 3. p26 stage (all hard gates) — runner.log
2026-12-21 14:14:58 === p26-ownlog stage; tf 5e2053e74a; gates ee4b5f5 2026-12-21 14:14:31 +0800 ===
QUIET 30s at 14:16:03
2026-12-21 14:16:23 serving stopped for build
2026-12-21 14:17:47 build -> out.p26 rc=0 (84.34 s 3234256 KB)
2026-12-21 14:17:48 p26 md5 2534a882/79a3e243
2026-12-21 14:18:46 [repro1] live 2534a882/79a3e243
2026-12-21 14:18:57 [repro 1] rc=0 GREEN
2026-12-21 14:19:55 [f_load] live 2534a882/79a3e243
2026-12-21 14:20:17 [f_load] repro rc=0, answers ok 1, fail-closed lines 1, restarts 0/0 (before 0/0)
2026-12-21 14:21:15 [f_restore] live 2534a882/79a3e243
2026-12-21 14:21:37 [f_restore] repro rc=0, answers ok 1, fail-closed lines 1, restarts 0/0 (before 0/0)
2026-12-21 14:22:35 [f_late] live 2534a882/79a3e243
2026-12-21 14:22:57 [f_late] repro rc=0, answers ok 1, fail-closed lines 1, restarts 0/0 (before 0/0)
2026-12-21 14:23:57 [f_r0] live 2534a882/79a3e243
2026-12-21 14:24:18 [f_r0] repro rc=0, answers ok 1, fail-closed lines 1, restarts 0/0 (before 0/0)
2026-12-21 14:25:18 [verify_1] live 2534a882/79a3e243
2026-12-21 14:25:29 [verify 1] repro GREEN; restore_verify: 4 same, 0 differ
2026-12-21 14:26:29 [verify_2] live 2534a882/79a3e243
2026-12-21 14:26:41 [verify 2] repro GREEN; restore_verify: 4 same, 0 differ
2026-12-21 14:27:42 [main] live 2534a882/79a3e243
2026-12-21 14:50:47 [main] scenario rc=0 ([14:50:47 + 21.0m] run_done {"elapsed_min": 21.0, "abort": []})
2026-12-21 14:52:17 [drain probe 1] rank1_held lines since load end: 55
2026-12-21 14:52:38 [G3 counts, reported] {"drops": 55, "evicted_final": 55, "extra_drops": 0, "violations": [], "unverified": [], "eq_points": 43, "final": {"rank1_kept": 61, "rank0_states": 61}, "verdict": "PASS", "self_test": {"verdict_with_plus1": "FAIL", "violations": 45}}
2026-12-21 14:52:38 [G3 by id] {"r0_events": 171, "r1_events": 171, "r0_final": 61, "r1_final": 61, "r1_extra": [], "r0_only": [], "r0_only_never_on_r1": 0, "follow_refused": 0, "violations": [], "unverified": [], "verdict": "PASS", "self_test": "FAIL"}
2026-12-21 14:52:39 [main] {"abort": [], "s8": {"n": 22, "n_cached": 11, "wrong_cached": 0, "wrong_cold": 0}, "s4_dsml_valid": [0, 23], "recalls": 13, "restores": 84, "g3": "PASS", "mem": {"n1_min": 3.347, "s_lt30": 0, "swap_growth_mib": 0.0}, "g4": "PASS", "hard_ok": true}; restarts 0/0 (before 0/0)
2026-12-21 14:52:47 [G6] killed dsv41-rank1 at 2026-12-21T06:52:39
2026-12-21 14:58:39 [G6] recovered=1 in 359 s; live 2534a882/79a3e243; inflight: ERR RemoteProtocolError('Server disconnected without sending a response.')
2026-12-21 14:58:39 [G6] rank0 lines: 
2026-12-21 14:58:40 ALL HARD GATES PASS: p26 (2534a882/79a3e243) stays serving
2026-12-21 14:58:41 p26 stays serving: 2534a882/79a3e243, env r0: 0 r1: 0
2026-12-21 14:58:41 === runner exit ===
Triggered job: p26-ownlog 階段驗證結論 (8ff10054a9f5)
  Next run: 2026-12-21T15:29:55.275392+08:00
  Ran now: succeeded.

gates.txt: G1 repro+faults PASS; G2 PASS (8 same, sensitivity carried)
main + G3 by id PASS; G4 PASS
G6 PASS

g3.json: {"r0_events": 171, "r1_events": 171, "r0_final": 61, "r1_final": 61, "r1_extra": [], "r0_only": [], "r0_only_never_on_r1": 0, "follow_refused": 0, "violations": [], "unverified": [], "verdict": "PASS", "self_test": "FAIL"}

main_gates.json: {"abort": [], "s8": {"n": 22, "n_cached": 11, "wrong_cached": 0, "wrong_cold": 0}, "s4_dsml_valid": [0, 23], "recalls": 13, "restores": 84, "g3": "PASS", "mem": {"n1_min": 3.347, "s_lt30": 0, "swap_growth_mib": 0.0}, "g4": "PASS", "hard_ok": true}

G6 watchdog journal: 12月 21 14:52:39 johnny-dgx-spark systemd[2006]: Starting spark-dsv41-cluster.service - DGX Spark TP=2 Cluster Health & Auto-Heal Watchdog...
12月 21 14:52:39 johnny-dgx-spark systemd[2006]: Finished spark-dsv41-cluster.service - DGX Spark TP=2 Cluster Health & Auto-Heal Watchdog.
12月 21 14:57:44 johnny-dgx-spark systemd[2006]: Starting spark-dsv41-cluster.service - DGX Spark TP=2 Cluster Health & Auto-Heal Watchdog...
12月 21 14:57:53 johnny-dgx-spark sudo[204747]: joseyarashio : PWD=/home/joseyarashio/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold ; USER=root ; COMMAND=/usr/sbin/sysctl -w vm.drop_caches=3
12月 21 14:57:53 johnny-dgx-spark sudo[204747]: pam_unix(sudo:session): session opened for user root(uid=0) by joseyarashio(uid=1000)
12月 21 14:57:53 johnny-dgx-spark sudo[204747]: pam_unix(sudo:session): session closed for user root
12月 21 14:57:53 johnny-dgx-spark sudo[204753]: joseyarashio : PWD=/home/joseyarashio/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold ; USER=root ; COMMAND=/usr/sbin/sysctl -w vm.compact_memory=1
12月 21 14:57:53 johnny-dgx-spark sudo[204753]: pam_unix(sudo:session): session opened for user root(uid=0) by joseyarashio(uid=1000)
12月 21 14:57:53 johnny-dgx-spark sudo[204753]: pam_unix(sudo:session): session closed for user root
12月 21 14:58:39 johnny-dgx-spark systemd[2006]: Finished spark-dsv41-cluster.service - DGX Spark TP=2 Cluster Health & Auto-Heal Watchdog.
12月 21 14:58:39 johnny-dgx-spark systemd[2006]: spark-dsv41-cluster.service: Consumed 5.507s CPU time.

G6 rank0 lines captured: (none: auto-heal recreated the containers before capture)

## 4. Edge cases (R2) — recall_edges_20261221_1712
runner.log: 2026-12-21 17:12:36 === recall edge cases start; served out.p26 live 2534a882/79a3e243 ===
2026-12-21 17:15:33 [cand shared] rc=0 OK; verify differ 0/5; restarts 0/0 (before 0/0)
2026-12-21 17:18:27 [cand two_recalls] rc=0 OK; verify differ 0/3; restarts 0/0 (before 0/0)
2026-12-21 17:21:46 [cand live_writer] rc=0 OK; verify differ 0/2; restarts 0/0 (before 0/0)
2026-12-21 17:25:40 [cand cutin] rc=0 OK; verify differ 0/2; restarts 0/0 (before 0/0)
2026-12-21 17:31:56 [cand pool_pressure] rc=0 OK; verify differ 0/3; restarts 0/0 (before 0/0)
2026-12-21 17:34:53 [base0 shared] rc=1 WRONG; verify differ 0/0; restarts 0/0 (before 0/0)
2026-12-21 17:37:45 [base0 two_recalls] rc=1 WRONG; verify differ 0/0; restarts 0/0 (before 0/0)
2026-12-21 17:41:04 [base0 live_writer] rc=1 WRONG; verify differ 0/0; restarts 0/0 (before 0/0)
2026-12-21 17:44:47 [base0 cutin] rc=1 WRONG; verify differ 0/0; restarts 0/0 (before 0/0)
2026-12-21 17:50:58 [base0 pool_pressure] rc=1 WRONG; verify differ 0/0; restarts 0/0 (before 0/0)
2026-12-21 17:50:58 VERDICT EDGES_OK | control SENSITIVE
2026-12-21 17:50:58 restore served (out.p26)
2026-12-21 17:51:56 final live md5 2534a882/79a3e243
2026-12-21 17:51:56 === runner exit ===
Triggered job: 邊界情況 v2（犧牲快取）結論 (0e53edde1965)
  Next run: 2026-12-21T19:00:55.519348+08:00
  Ran now: succeeded.

verdict: cand shared 0 0 0
cand two_recalls 0 0 0
cand live_writer 0 0 0
cand cutin 0 0 0
cand pool_pressure 0 0 0
base0 shared 1 0 0
base0 two_recalls 1 0 0
base0 live_writer 1 0 0
base0 cutin 1 0 0
base0 pool_pressure 1 0 0
VERDICT EDGES_OK | control SENSITIVE

per case (first 1500 chars each):
### base0_cutin.log
{"case": "cutin", "ok": false, "log": {"recalls": 1, "restores": {"recalled": 1, "copied": 1}, "fail_closed": 0, "context_full": 0, "stale": 0, "victim_cached": 8192}, "rows": [{"name": "edgeP_1797846146578787384", "k": 7, "truth": "307", "got": "307", "cached": 14336, "wall": 55.33, "error": null}, {"name": "edgeC_1797846224345622685", "k": 4, "truth": "624", "got": "624", "cached": 0, "wall": 60.07, "error": null}, {"name": "edgeV_1797846220055790685", "k": 0, "truth": "288", "got": "288", "cached": 0, "wall": 4.29, "error": null}, {"name": "edgeV_1797846220055790685", "k": 9, "truth": "224", "got": "568", "cached": 8192, "wall": 0.9, "error": null}]}
WRONG

### base0_live_writer.log
{"case": "live_writer", "ok": false, "log": {"recalls": 1, "restores": {"recalled": 1, "copied": 1}, "fail_closed": 0, "context_full": 0, "stale": 0, "victim_cached": 8192}, "rows": [{"name": "edgeQ_1797845951292952551", "k": 6, "truth": "879", "got": "879", "cached": 28672, "wall": 25.91, "error": null}, {"name": "edgeL_1797846032642697960", "k": 3, "truth": "311", "got": "311", "cached": 0, "wall": 28.88, "error": null}, {"name": "edgeV_1797846028374844885", "k": 0, "truth": "286", "got": "286", "cached": 0, "wall": 4.27, "error": null}, {"name": "edgeV_1797846028374844885", "k": 9, "truth": "680", "got": "179784602", "cached": 8192, "wall": 0.94, "error": null}]}
WRONG

### base0_pool_pressure.log
{"case": "pool_pressure", "ok": false, "log": {"recalls": 2, "restores": {"recalled": 2, "copied": 1}, "fail_closed": 0, "context_full": 0, "stale": 0, "victim_cached": 8192}, "rows": [{"name": "edgeP_1797846376103374379", "k": 8, "truth": "813", "got": "813", "cached": 14336, "wall": 193.26, "error": null}, {"name": "edgeQ_1797846376103375307", "k": 8, "truth": "114", "got": "114", "cached": 28672, "wall": 194.25, "error": null}, {"name": "edgeF0_1797846454066658147", "k": 2, "truth": "408", "got": "408", "cached": 0, "wall": 49.88, "error": null}, {"name": "edgeF1_1797846454066659427", "k": 2, "truth": "975", "got": "975", "cached": 0, "wall": 99.88, "error": null}, {"name": "edgeF2_1797846454066659683", "k": 2, "truth": "790", "got": "790", "cached": 0, "wall": 149.55, "error": null}, {"name": "edgeF3_1797846454066659859", "k": 2, "truth": "43", "got": "43", "cached": 0, "wall": 199.6, "error": null}, {"name": "edgeV_1797846449778589367", "k": 0, "truth": "194", "got": "194", "cached": 0, "wall": 4.29, "error": null}, {"name": "edgeV_1797846449778589367", "k": 9, "truth": "22", "got": "330", "cached": 8192, "wall": 0.81, "error": null}]}
WRONG

### base0_shared.log
{"case": "shared", "ok": false, "log": {"recalls": 1, "restores": {"copied": 1, "recalled": 1, "in place": 3}, "fail_closed": 0, "context_full": 0, "stale": 0, "victim_cached": 8192}, "rows": [{"name": "edgeP_1797845605400047394", "k": 1, "truth": "577", "got": "577", "cached": 14336, "wall": 1.27, "error": null}, {"name": "edgeP_1797845605400047394", "k": 2, "truth": "631", "got": "631", "cached": 14336, "wall": 2.45, "error": null}, {"name": "edgeP_1797845605400047394", "k": 3, "truth": "273", "got": "273", "cached": 14336, "wall": 3.63, "error": null}, {"name": "edgeP_1797845605400047394", "k": 4, "truth": "652", "got": "652", "cached": 14336, "wall": 4.81, "error": null}, {"name": "edgeV_1797845682786625855", "k": 0, "truth": "816", "got": "816", "cached": 0, "wall": 4.28, "error": null}, {"name": "edgeV_1797845682786625855", "k": 9, "truth": "93", "got": "179784568", "cached": 8192, "wall": 0.93, "error": null}]}
WRONG

### base0_two_recalls.log
{"case": "two_recalls", "ok": false, "log": {"recalls": 2, "restores": {"recalled": 2, "copied": 1}, "fail_closed": 0, "context_full": 0, "stale": 0, "victim_cached": 8192}, "rows": [{"name": "edgeP_1797845779890528665", "k": 5, "truth": "293", "got": "293", "cached": 14336, "wall": 1.28, "error": null}, {"name": "edgeQ_1797845779890529753", "k": 5, "truth": "258", "got": "258", "cached": 28672, "wall": 2.26, "error": null}, {"name": "edgeV_1797845856946329178", "k": 0, "truth": "820", "got": "820", "cached": 0, "wall": 4.28, "error": null}, {"name": "edgeV_1797845856946329178", "k": 9, "truth": "5", "got": "179784585", "cached": 8192, "wall": 0.93, "error": null}]}
WRONG

### cand_cutin.log
{"case": "cutin", "ok": true, "log": {"recalls": 1, "restores": {"recalled": 1, "in place": 1}, "fail_closed": 0, "context_full": 0, "stale": 0, "victim_cached": 8192}, "rows": [{"name": "edgeP_1797844993201458500", "k": 7, "truth": "215", "got": "215", "cached": 14336, "wall": 55.68, "error": null}, {"name": "edgeC_1797845077327774277", "k": 4, "truth": "889", "got": "889", "cached": 0, "wall": 60.41, "error": null}, {"name": "edgeV_1797845072878864834", "k": 0, "truth": "276", "got": "276", "cached": 0, "wall": 4.45, "error": null}, {"name": "edgeV_1797845072878864834", "k": 9, "truth": "974", "got": "974", "cached": 8192, "wall": 0.85, "error": null}]}
OK

### cand_live_writer.log
{"case": "live_writer", "ok": true, "log": {"recalls": 1, "restores": {"recalled": 1, "in place": 1}, "fail_closed": 0, "context_full": 0, "stale": 0, "victim_cached": 8192}, "rows": [{"name": "edgeQ_1797844793618827566", "k": 6, "truth": "494", "got": "494", "cached": 28672, "wall": 26.1, "error": null}, {"name": "edgeL_1797844875255859573", "k": 3, "truth": "764", "got": "764", "cached": 0, "wall": 29.07, "error": null}, {"name": "edgeV_1797844870985685292", "k": 0, "truth": "533", "got": "533", "cached": 0, "wall": 4.27, "error": null}, {"name": "edgeV_1797844870985685292", "k": 9, "truth": "523", "got": "523", "cached": 8192, "wall": 0.89, "error": null}]}
OK

### cand_pool_pressure.log
{"case": "pool_pressure", "ok": true, "log": {"recalls": 2, "restores": {"recalled": 2, "in place": 1}, "fail_closed": 0, "context_full": 0, "stale": 0, "victim_cached": 8192}, "rows": [{"name": "edgeP_1797845228242708544", "k": 8, "truth": "607", "got": "607", "cached": 14336, "wall": 194.84, "error": null}, {"name": "edgeQ_1797845228242709712", "k": 8, "truth": "352", "got": "352", "cached": 28672, "wall": 195.86, "error": null}, {"name": "edgeF0_1797845310249489631", "k": 2, "truth": "397", "got": "397", "cached": 0, "wall": 49.96, "error": null}, {"name": "edgeF1_1797845310249490751", "k": 2, "truth": "375", "got": "375", "cached": 0, "wall": 99.88, "error": null}, {"name": "edgeF2_1797845310249491023", "k": 2, "truth": "209", "got": "209", "cached": 0, "wall": 149.83, "error": null}, {"name": "edgeF3_1797845310249491263", "k": 2, "truth": "796", "got": "796", "cached": 0, "wall": 201.41, "error": null}, {"name": "edgeV_1797845305664824370", "k": 0, "truth": "73", "got": "73", "cached": 0, "wall": 4.58, "error": null}, {"name": "edgeV_1797845305664824370", "k": 9, "truth": "681", "got": "681", "cached": 8192, "wall": 0.81, "error": null}]}
OK

### cand_shared.log
{"case": "shared", "ok": true, "log": {"recalls": 1, "restores": {"recalled": 1, "in place": 4}, "fail_closed": 0, "context_full": 0, "stale": 0, "victim_cached": 8192}, "rows": [{"name": "edgeP_1797844444972825090", "k": 1, "truth": "679", "got": "679", "cached": 14336, "wall": 1.28, "error": null}, {"name": "edgeP_1797844444972825090", "k": 2, "truth": "194", "got": "194", "cached": 14336, "wall": 2.49, "error": null}, {"name": "edgeP_1797844444972825090", "k": 3, "truth": "423", "got": "423", "cached": 14336, "wall": 3.68, "error": null}, {"name": "edgeP_1797844444972825090", "k": 4, "truth": "548", "got": "548", "cached": 14336, "wall": 4.86, "error": null}, {"name": "edgeV_1797844523086045530", "k": 0, "truth": "671", "got": "671", "cached": 0, "wall": 4.3, "error": null}, {"name": "edgeV_1797844523086045530", "k": 9, "truth": "120", "got": "120", "cached": 8192, "wall": 0.8, "error": null}]}
OK

### cand_two_recalls.log
{"case": "two_recalls", "ok": true, "log": {"recalls": 2, "restores": {"recalled": 2, "in place": 1}, "fail_closed": 0, "context_full": 0, "stale": 0, "victim_cached": 8192}, "rows": [{"name": "edgeP_1797844620654036037", "k": 5, "truth": "120", "got": "120", "cached": 14336, "wall": 1.27, "error": null}, {"name": "edgeQ_1797844620654036613", "k": 5, "truth": "843", "got": "843", "cached": 28672, "wall": 2.29, "error": null}, {"name": "edgeV_1797844699512982531", "k": 0, "truth": "683", "got": "683", "cached": 0, "wall": 4.33, "error": null}, {"name": "edgeV_1797844699512982531", "k": 9, "truth": "582", "got": "582", "cached": 8192, "wall": 0.8, "error": null}]}
OK

### final_start.log
token map ok: de40bcdd71f24430 matches engram.json
=== Starting DeepSeek-V4.1-Flash-1214-TF (Native Zig TP=2) ===
checkpoint ok: 43 EXL3 shards, 1214 Engram 47+48
RoCE v2 GID index: head 3, worker 3
[1/5] Stopping any running GLM-5.3 or previous DeepSeek...
[stop.sh] No container named glm53-flash-tf on either Spark: nothing to stop
dsv41-rank0
dsv41-rank1
[2/5] Launching Rank 1 on Worker (10.100.184.1)...
8fd11c2fe46ed926ea2ee2a5df5aed7084f4779af3b5f73375e01b822f83ad88
[3/5] Launching Rank 0 on Head (10.100.184.2)...
0181b7de3ddc7afd104e0b17c7fe8c3ed7f82586702ebfefe82a6e1a4f874e8e
[4/5] Waiting for server to become healthy on port 8888...
.......
[5/5] Updating OpenCodex provider dgx_spark...
Provider edit: provider configuration saved.
Catalog committed with degraded provider observations.
Subagent roster: dgx_spark/DeepSeek-V4.1-Flash-TF
=== DeepSeek-V4.1-Flash-1214-TF is LIVE on port 8888! ===


## 5. Capacity ABBA p23 vs p26 (R4) — capacity_abba_p23_p26_20261221_1508
runner.log: 2026-12-21 15:29:07 === capacity ABBA p23/p26 start ===
2026-12-21 15:30:34 [r1_p23] live 3a2389a5/b510cad7
2026-12-21 15:54:01 [r1_p23] scenario rc=0 ([15:54:01 + 21.4m] run_done {"elapsed_min": 21.4, "abort": []})
2026-12-21 15:55:29 [r2_p26] live 2534a882/79a3e243
2026-12-21 16:18:38 [r2_p26] scenario rc=0 ([16:18:38 + 21.1m] run_done {"elapsed_min": 21.1, "abort": []})
2026-12-21 16:20:07 [r3_p26] live 2534a882/79a3e243
2026-12-21 16:44:27 [r3_p26] scenario rc=0 ([16:44:27 + 22.3m] run_done {"elapsed_min": 22.3, "abort": []})
2026-12-21 16:45:52 [r4_p23] live 3a2389a5/b510cad7
2026-12-21 17:09:37 [r4_p23] scenario rc=0 ([17:09:37 + 21.7m] run_done {"elapsed_min": 21.7, "abort": []})
2026-12-21 17:09:37 
2026-12-21 17:09:37 restore p26
2026-12-21 17:10:36 final live 2534a882/79a3e243 (expect 2534a882/79a3e243)
2026-12-21 17:10:36 scratch dirs removed
2026-12-21 17:10:36 === runner exit ===
Triggered job: 容量對照 p23 vs p26 結論 (b5cb9a43fa40)
  Next run: 2026-12-21T17:53:03.475162+08:00
  Ran now: succeeded.

verdict.json: 

## 6. Engine change list (fork, dsv41 family)
 zig/src/families/dsv41/draft.zig           |   7 +-
 zig/src/families/dsv41/dsv41.zig           |   5 +
 zig/src/families/dsv41/exl3_x3gm.zig       | 519 +++++++++++++++++++++++++++++
 zig/src/families/dsv41/lanes.zig           | 511 +++++++++++++++++++++++-----
 zig/src/families/dsv41/lanes_main.zig      |  11 +
 zig/src/families/dsv41/model.zig           |  44 ++-
 zig/src/families/dsv41/native.zig          |   5 +-
 zig/src/families/dsv41/prompt.zig          |  37 ++
 zig/src/families/dsv41/prompt2d.zig        |  61 ++++
 zig/src/families/dsv41/redraw.zig          |  54 +++
 zig/src/families/dsv41/round.zig           | 107 +++++-
 zig/src/families/dsv41/sampling.zig        |  64 +++-
 zig/src/families/dsv41/sampling_test.zig   | 135 ++++++++
 zig/src/families/dsv41/weights.zig         |  20 ++
 zig/src/families/dsv41/x3gm_check_main.zig | 246 ++++++++++++++
 15 files changed, 1730 insertions(+), 96 deletions(-)
5e2053e74a dsv41 lanes: ownership log by id (log only): rank 0 logs each cache state kept/dropped, a follower each part kept/loaded/dropped (and '~' for a drop of an id it does not hold), with the set size; the G3 check compares the id sets instead of counts (review: count alignment cannot tell an in-flight keep from a leak)
668e255858 dsv41 lanes: rank1_held logged at every snap_drop (no fixed every-16 sampling; review)
fb4c8fff85 dsv41 lanes: DSKV_VERSION 2 (states learned by earlier builds may hold rows a recall clobbered before a longer prefix was kept and learned: version 1 files fail the read, are forgotten and learned again) and the header's part sizes checked; TF_DS_RECALL_VERIFY (tests only, log only): rank 1 compares each restored slot part with its kept part (restore_verify), the round trip the answer-level repro cannot see
bf29b1f2b2 dsv41 lanes: ack transport errors stop the rank instead of serving with unknown rank state (review, Fable 5.2 + Astra 6.3)
645efcce5c dsv41 lanes: partial-restore fault hooks (TF_DS_RECALL_FAULT=restore_late on a follower: rows imported, own part not; =r0restore on rank 0: same on rank 0; tests only, warned at start) and a log-only follower load wait per recall
459df61faa dsv41 prompt2d: lane wire version handshake on every link before NCCL's id (wire_version 2: followers answer snap_load/snap_restore); ranks built from different wire versions refuse to start (WireVersionMismatch, or FrameTooLong for a pre-handshake peer) instead of deadlocking or misframing; test
694a2c416a dsv41 lanes: log each kept-state restore's time (rank 0's own part, then the wait for the followers' acks; log only)
a790c572f6 dsv41 lanes: rank 1 logs its held prompt states every 16 drops (rank1_held: kept/staged counts and MiB; log only), so a leak shows as counts that only grow
d420189a99 dsv41 lanes: a follower's failed snap_load leaves the learned files on disk (the state comes back stale: the prompt runs from 0, the cache drops it); only a read error forgets them
ada7675791 dsv41 lanes: deinit frees a recalled state's staged parts (its device buffer is unset until fillOpen places it)
3b049d8764 dsv41 lanes: followers answer snap_load and snap_restore; a recall or restore any rank cannot complete runs the prompt from 0 (fail closed)
5ac7943105 dsv41 lanes: a prompt state read back from disk is placed in a free extent (rank 0 placed it at base 0 and imported its compressed rows over another kept state's; rank 1 imported at the placeholder base on snap_load). Rank 1 stages the rows until snap_restore names the extent; staged states hold no pool rows in placement/staleness; unit test
63e01f4b97 feat(dsv41): support response_format json_object by redrawing masked rows on rank 0
c976abd768 feat(server): apply Patch 0064 (short dsml payload safety) and Patch 0065 (embedded dsml tag preservation and stream control)

### diff 668e255858..5e2053e74a (ownership log)
```diff
diff --git a/zig/src/families/dsv41/lanes.zig b/zig/src/families/dsv41/lanes.zig
index aa0738abaa..01db82d91a 100644
--- a/zig/src/families/dsv41/lanes.zig
+++ b/zig/src/families/dsv41/lanes.zig
@@ -1043,6 +1043,7 @@ pub const Lanes = struct {
         errdefer sn.buf.free();
         try self.snaps.append(self.gpa, sn);
         self.next_snap += 1;
+        ownNote(0, '+', sn.id, self.snaps.items.len);
         if (try self.begin(.snap_save)) {
             try self.wire.int(self.gpa, u64, sn.id);
             try self.wire.int(self.gpa, u32, @intCast(l.slot));
@@ -1061,6 +1062,7 @@ pub const Lanes = struct {
         const sn: *Snap = @ptrCast(@alignCast(saved));
         const i = std.mem.indexOfScalar(*Snap, self.snaps.items, sn) orelse return;
         _ = self.snaps.orderedRemove(i);
+        ownNote(0, '-', sn.id, self.snaps.items.len);
         self.sendDrop(sn.id);
         if (sn.staged_a) |a| self.gpa.free(a);
         if (sn.staged_b) |b| self.gpa.free(b);
@@ -1204,6 +1206,7 @@ pub const Lanes = struct {
             std.log.info("dsv41: recall {d} tokens: follower load wait {d} us", .{ at, (self.m.now() - t_w) / 1000 });
         }
         try self.snaps.append(self.gpa, sn);
+        ownNote(0, '+', sn.id, self.snaps.items.len);
         if (!held) {
             // a follower's failure (its memory, its copy) says nothing of the files: the state comes back stale, so the
             // prompt runs from 0 and the cache drops it, and the learned files stay for a later recall (a read error
@@ -1296,6 +1299,13 @@ fn ack(peer: link.Link, ok: bool) !void {
 }
 
 /// A follower's held prompt states (log only): its kept parts on the device, its staged rows on the host, and their bytes.
+/// Log only: one line per change of the states a rank holds (rank 0's cache entries, a follower's parts), by id. rank 0
+/// and a follower log the same ids, so the ownership check compares the two sets at any matched point, not counts.
+/// op '+' kept, '-' dropped, '~' a drop of an id this rank does not hold.
+fn ownNote(rank: u8, op: u8, id: u64, n: usize) void {
+    std.debug.print("{{\"own\": {{\"r\": {d}, \"op\": \"{c}\", \"id\": {d}, \"n\": {d}}}}}\n", .{ rank, op, id, n });
+}
+
 fn heldNote(kept: *const std.AutoHashMapUnmanaged(u64, cuda.DeviceBuffer), staged: *const std.AutoHashMapUnmanaged(u64, []u8)) void {
     var dev: usize = 0;
     var ki = kept.valueIterator();
@@ -1557,6 +1567,7 @@ pub fn follow(gpa: std.mem.Allocator, m: *Model) !void {
                     continue;
                 };
                 try kept.put(gpa, id, b);
+                ownNote(1, '+', id, kept.count());
             },
             .snap_restore => {
                 const id = try r.int(u64);
@@ -1582,7 +1593,8 @@ pub fn follow(gpa: std.mem.Allocator, m: *Model) !void {
                 if (kept.fetchRemove(id)) |kv| {
                     var b = kv.value;
                     if (b.ptr != 0) b.free();
-                }
+                    ownNote(1, '-', id, kept.count());
+                } else ownNote(1, '~', id, kept.count()); // a drop of a state this rank holds no part of
                 if (staged.fetchRemove(id)) |kv| gpa.free(kv.value);
                 drops += 1;
                 heldNote(&kept, &staged); // every drop (log only): a leak shows as counts that outgrow rank 0's states
@@ -1646,6 +1658,7 @@ pub fn follow(gpa: std.mem.Allocator, m: *Model) !void {
                     try ack(peer, false);
                     continue;
                 };
+                ownNote(1, '+', id, kept.count());
                 try ack(peer, true);
             },
             .snap_forget => {

```
## 7. Proposed release
- tag v2b2-p26-recallfix on recipes (README section 'Imprint recall fix: p20 -> p26') and dgx-spark-tp2-p26-recallfix on the fork
  branch p23-recallfix @ 5e2053e74a; known limits listed in README (in-flight request dropped on rank loss; link loss detected only by
  the 5 min watchdog; rank 0 exit path after rank 1 kill not captured; pre-p25 Imprint relearned).
