# Operator position (challenge it)
B1. Root cause of the no-tools raw-DSML leaks and of cross-request context contamination is the Imprint recall placement bug (recalled state imported at a placeholder extent 0 over another kept state). Evidence: deterministic repro RED->GREEN; leak replay 9/180 -> 0/180 under tools traffic; S4 leaks 0 across 4 p23 runs vs 1-18 on p22/x3gm.
B2. The bug predates x3gm (p8-nvme), so p20 production served contaminated contexts too; the fix is binary-independent and should go upstream.
B3. Memory: the fix does not cost memory (ABBA NO_BINARY_EFFECT). The 08:50 ABORT was system state (no restart, rank0 swap residue, concurrent agent/browser/cron work). Clean run passes with min 3.006 GiB, swap +56.6 MiB (both near the 3.0 GiB / 64 MiB gates).
B4. Release p23-recallfix: tag v2b2-p23-recallfix, update README/report, submit fix upstream. Keep x3gm (cold prefill ~9-13% faster, decode no effect).
B5. Follow-ups, not blockers: memory headroom is thin under the 1 h scenario (gates nearly touched; Imprint learn writes cause 1 s dips); clock share 92% (<95% marathon gate); P0 p50 1.35 s vs 0.61 s in run 1 unexplained.
