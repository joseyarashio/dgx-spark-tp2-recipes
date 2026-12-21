# Predeclared gates (committed before any p25 run; reviewers Fable 5.2 + Astra 6.3 asked for rules fixed in advance)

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

## G3 ownership / leak (hard) — amended 2026-12-21 11:45, before the p25 main rerun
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
