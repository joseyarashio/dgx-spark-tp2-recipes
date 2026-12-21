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