# Predeclared gates for p25 (first version febab91 committed before the first p25 run; amendments below are dated and
# committed before the run they apply to; reviewers Fable 5.2 + Astra 6.3)

Applies to every run from p25 on. Thresholds are relative to the run's own measurements or to the engine's own
state counts; no slot counts.

## G1 correctness (hard)
- repro_recall_clobber.py: GREEN on every run (restart before each).
- S8 fingerprint: 0 wrong among rows with cached_tokens > 0, and 0 wrong among cold rows.
- S4 no-tools DSML among valid rows: 0 (finish=length rows without content are reported separately, not counted).
- Fault injection (TF_DS_RECALL_FAULT = load | restore | restore_late on rank 1, r0restore on rank 0): the faulted
  request's answer equals truth, the next request on the same prefix is warm and correct, both containers'
  RestartCount unchanged, a fail-closed line logged by rank 0.

## G2 rank-local state round trip (hard)
- TF_DS_RECALL_VERIFY on rank 1: every restore_verify line of a recalled state on the candidate has same=true.
- Sensitivity: the same test on the nostate ablation must produce at least one same=false (else the check is blind
  and G2 is reported as UNVERIFIED, not PASS).

## G3 ownership / leak (hard) — amendment 1 (af3f045, 11:40), superseded by amendment 2 below
Original rule (first p25 stage, p25_stage_20261221_1052): every rank1_held line <= max rank 0 state count within
+-5 s. It FAILED there (7 lines) and that result stands for that run. Why the rule was wrong: rank 0 evicts several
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
