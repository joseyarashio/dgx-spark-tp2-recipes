**HOLD**

Hold the tags only: p26 keeps serving and nothing here justifies a revert. No defect is shown; the hold is for evidence gaps (items 1, 2, 4, 5) that roughly an hour of work closes. The operator's claim "passed every predeclared hard gate … capacity A/B as reported" is not supported for G6 or for the capacity A/B.

## Previous conditions

**Fable 5.2**
- **F2 (G3 rule): met.** Amendment 2 adopted the counter-aligned rule. p26 shows 55 drops = 55 evicted + 0, 43 equality points, final 61 = 61, and the +1 self-test FAILs (45 violations). The final `staged` value is not printed.
- **F3 (repro before main, md5 logged): met.** Repro 1 rc=0, live md5 logged at every step, nothing carried.
- **F4 (main without VERIFY): partly.** Main ran in serving config. G5 serving latency is absent from the dossier: unverified, `grep 'follower load wait'` in the p26 stage rank 0 log. Verify coverage for verify_1/2 ("4 same") is not reconciled against rank 0 restores.
- **F5 (linkLost, `begin` false, recv deadline): not met.** Nothing new; `Lanes.begin` and `link.zig` recv remain unverified.
- **F7 (DSKV truncate, torn file): not met.** No commit in the list addresses it; tmp+rename/fsync in the persist path is unverified.
- **F8 (drop logged by id, unknown id): met** by 5e2053e74a ('-' and '~'). Fault hooks and presence-enabled VERIFY still ship.
- **F9 (no test env): met at 14:58:41, stale now** (item 5).
- **F10 (exit-70 drill): partly** (items 1–3).
- **F11 (scratch learn dir): met for ablation.** Unverified for the base0 edge arms (item 7).
- **F12 (baseline): not met** (item 4).
- **F13 (record nits): not addressed.** New one: ee4b5f5 is stamped 14:14:31, the text says "~14:20", and the stage started 14:14:58.

**Astra 6.3**
- **A2 (scorer): mostly met.** By-id scoring adopted. Scorer tests for missing-drop and empty-log cases are unverified: `benchmarks/g3_ids.py`, `g3_score.py`.
- **A3 (post-drain observation): partly.** 61 = 61, but "rank1_held lines since load end: 55" equals the whole run's drop count. It does not show the probe forced a drop after 14:50:47. Settle with `grep rank1_held <rank1 log> | tail -2`.
- **A4 (non-vacuous samples): met.** S8 22 rows / 11 cached, 13 recalls, 84 restores.
- **A5 (deadlines), A6 (size representability): not met.**
- **A7 (VERIFY off in serving): met at 14:58:41, stale now.** No `verify_error` records added; no production-mode recall smoke after the 17:51 restart.
- **A8 (edge cases, transport loss): edge cases done;** transport loss only partly (G6).
- **A9 (G5 p90, provenance): not met.**

## Findings

1. **(blocker) G6 is not shown to pass as written.**
   - Its pass text requires a GREEN repro after recovery. The runner goes from "recovered=1 in 359 s" (14:58:39) to "ALL HARD GATES PASS" (14:58:40), with no repro line. A repro takes about 11 s (14:18:46 → 14:18:57).
   - Unverified whether "recovered=1" embeds a repro: check the G6 block of the stage runner script and the result dir for a G6 repro log.
   - The mandated report (linkLost line or other exit, restart path) is empty.

2. **(blocker) Rank 0's behaviour on rank loss is unobserved.**
   - bf29b1f's exit path has never been seen in any stage; every fault gate requires restarts unchanged.
   - The dossier cannot tell whether rank 0 exited at once or hung until the watchdog recreated it at 14:57:44. The in-flight error has no timestamp.
   - A kill at a random point in a request may land outside the snap ack reads, so a captured drill may still not show linkLost.
   - This is a missing observation, not a "known limit". Rerun the drill (about 7 min) with:
     - `docker logs -f dsv41-rank0` streaming to a file before the kill, plus `docker events`;
     - `docker inspect -f '{{.State.ExitCode}} {{.State.FinishedAt}} {{.HostConfig.RestartPolicy.Name}}'` on both containers;
     - a 5 s probe client, then the repro.

3. **(should) 359 s is acceptable for release, with accurate wording.**
   - It is inside the predeclared 10 min. It breaks down as 305 s to the next watchdog tick (14:52:39 → 14:57:44) plus about 55 s of heal.
   - The kill landed on a tick, so this is near the worst case for a dead follower. It is n=1.
   - A hung-but-alive follower is untested.
   - The README's "detected only by the 5 min watchdog" is unproven in both directions. Detection may be immediate with only recovery waiting. What clients saw during the gap (refused, hang, 5xx) is unrecorded.

4. **(blocker for the claim) The capacity A/B has no result.**
   - `verdict.json` is empty, and runner.log has a blank line at 17:09:37 where the summary belongs.
   - The only numbers are elapsed minutes: p23 21.4 / 21.7, p26 21.1 / 22.3. The p26 pair differs by 1.2 min, against an arm-mean gap of 0.15 min. Elapsed time is not a capacity metric.
   - Confounders once numbers exist:
     - Empty scratch Imprint means a cold regime, with few recalls through the changed path.
     - Unverified whether scratch was wiped between runs; if not, r3 and r4 start warmer than r1 and r2.
     - There is no A/A; the noise floor comes only from n=2 within-arm pairs.
     - ABBA cancels only linear drift.
     - p23 can be fast by answering wrong unless correctness is scored per arm.
   - Settle with the per-run summaries in `benchmarks/results/capacity_abba_p23_p26_20261221_1508/` and the verdict script's stderr.

5. **(blocker for serving, one command) The current containers are unchecked.**
   - Two stages restarted them after the 14:58:41 env check. The candidate edge arms ran with VERIFY on, and the 17:51:56 restore logs only the md5.
   - Run `docker inspect -f '{{.Config.Env}}' dsv41-rank0 dsv41-rank1 | tr ' ' '\n' | grep TF_DS_` and `docker inspect -f '{{json .Mounts}}'` to confirm the serving learn dir, then one repro.
   - `final_start.log` says "Catalog committed with degraded provider observations": unverified what that means.

6. **(should) The id gate is sound for what it checks, but narrow.**
   - It is internally consistent. 171 events with a final set of 61 means 116 keeps and 55 drops on each rank, assuming both started empty after the 14:27 restart. That matches the count scorer's 55 and implies no '~' and no missing keep on rank 1.
   - The diff is log-only as claimed.
   - What it can miss:
     - The `staged` map: own lines cover only `kept`, and the staged-0 check now sits in the non-gating scorer and is not printed.
     - A save rank 1 never received that is evicted before the end: rule (ii) exempts ids rank 1 never held. Handling of '~' in `g3_ids.py` is unverified.
     - Log completeness: unverified whether the scorer checks the `n` field against the rebuilt set.
     - The leak-prone paths: main had follow_refused 0 and extra_drops 0, and the four fault runs were not id-scored.
   - Run `g3_ids.py` and the last `rank1_held` line over the f_load/f_restore/f_late/f_r0 and cand edge logs. This is offline; no rerun is needed.

7. **(should) Edge cases: the candidate is clean, but the control is narrower than "SENSITIVE" suggests.**
   - All five base0 failures are the same row: the victim revisit (k=9, cached 8192). The control proves the harness detects the original base-0 clobber. It does not show each case's own stressor is detectable.
   - The cand arms ran with VERIFY on. Coverage is complete (5/3/2/2/3 verify lines equal recalled + in-place restores), but the synchronize before the ack can mask an ordering defect (open since F4). The base0 arms had no verify lines, so the arms differ in configuration.
   - cand never took a "copied" restore after a recall (base0 always did). The p26 main restore breakdown is not in the dossier.
   - cand pool_pressure shows fail_closed 0, stale 0, context_full 0, so there is no evidence the no-free-extent branch ran.
   - Each case is n=1, and the arms ran in blocks.
   - Unverified: the base0 binary md5, the per-arm live md5, and base0's learn dir. Settle with the edge runner script and file mtimes 17:12–17:51 in the serving Imprint dir on both nodes. v2-header files written there by base0 would be accepted by p26.

8. **(should) The gate change was not tested on the case that motivated it.**
   - p26's main was lighter than rerun 2: S8 22 vs 36 rows, 13 vs 27 recalls, 84 vs 124 restores.
   - The count scorer passed too, so the "one fewer" overlap never recurred. "In-flight keep" for rerun 2 remains a hypothesis.
   - With item 4 empty, lower throughput on p26 is not excluded. Compare the scenario logs of `p25_rerun_20261221_1228` and the p26 main.

9. **(should) README limits.**
   - Reword the watchdog limit with the measured 305 + 55 s, n=1.
   - Remove "exit path not captured" by closing item 2.
   - Add: test hooks ship in the binary and VERIFY is enabled by mere presence (`=0` enables it).
   - Add: the DSKV check is header-only, and the recv deadline is unverified.
   - Add: ownership is id-checked only on the no-refusal path.
   - Add the capacity status.

10. **(nit) Record-keeping.**
    - The tag sits on branch "p23-recallfix"; record md5 2534a882/79a3e243 and gates ee4b5f5 in the tag message.
    - `ownNote` writes to stderr before rank 1's ack.
    - The dossier does not say whether users could reach p23 during the capacity arms.

## To release

- Rerun G6 with capture and the post-recovery repro (items 1–2).
- Produce the capacity verdict, or state "not measured" in the README (item 4).
- Run the env/mount check and one repro on the live pair (item 5).
- Rescore the fault and edge logs by id (item 6).

If all are clean, tag with the README edits in item 9.