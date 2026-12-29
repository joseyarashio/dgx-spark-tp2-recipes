# k1028 burst2 retest — predeclared gates (2026-12-29, committed before the run)

Context: k1028 full regression (results/k1028_upgrade_20261229_1212) failed one hard gate:
burst2 P0 rejected = 1 (1 x 429 queue_full, running 8/8, queue 8/8, prio 0). Johnny chose option 2:
keep k1028 (kernel 7.0.0-1028-nvidia + driver 580.196.11) serving and rerun burst2 at least 3 times on k1028.

## Runs
- 3 reps, no restart, served config (p26 md5 2534a882, proxy unchanged).
- Each rep: `SCN_MAIN_ONLY=1 SCN_ML_MIN=20 SCN_FP=1 SCN_MODEL=current`, seeds 20261229 / 20261230 / 20261231,
  `IMPRINT_DIR=~/.cache/dsv41-nvme-imprint-1214`, `NEEDLE_WAIT=240`. burst2 fires at main-load minute 26*20/37 = 14.05
  with the same mix as the full regression (6 P0 + 6 P1 + 6 P2, open loop, while the main load holds the slots).
- Same main-only shape (ML 20 min) as memtrim_abccba_20261225_1358 r1..r6 on the old driver (k1019 + 580.178.04).

## Decision rule (Johnny option 2)
- KEEP k1028 if every rep has burst2 `p0_rejected == 0` AND no rep has a scenario ABORT, rank crash line, restart, OOM kill or Xid.
- Any rep with burst2 `p0_rejected >= 1` -> rule says roll back (1019 + 580.178.04 per ROLLBACK.md). The runner does NOT
  roll back on its own; Johnny decides.
- A rep whose burst2 did not fire (ABORT before minute 14) is UNVERIFIED, not PASS; it blocks KEEP.
- burst1 P0 rejected is reported too (gate 0, same rule).

## Known limits, stated before the run
- Historical base rate with the same proxy (sha 6003532d): burst2 p0_rejected=1 in 7 of 48 earlier scenario runs on the
  old driver (~15%); 0 of 6 in the ML-20 main-only arms. Three clean reps do not exclude a ~15% rate (0.85^3 = 0.61),
  so a pass means "not reproduced", not "proven fixed"; a failure means the rule says roll back, but the driver is not
  thereby proven to be the cause.
- Mechanism of the k1028 reject (proxy journal 13:05:41): queue = 1 main-load P2 + 5 burst P0 + 2 burst P1 -> 8/8, then the
  6th P0 got queue_full. The per-rep proxy journal around burst2 is saved to attribute each reject the same way.
