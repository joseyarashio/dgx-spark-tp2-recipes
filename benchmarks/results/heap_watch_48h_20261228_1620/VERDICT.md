# Heap watch 48 h (2026-12-28 16:20) — VERDICT: INCONCLUSIVE

Read-only analysis, 2026-12-30 17:21 CST. No service, rank script or restart was touched.

## Run status
- Planned 96 samples / 48 h. Got **40 samples / 19.5 h** (12-28 16:20 → 12-29 11:51). **No `DONE`.**
- Cause: the transient unit `spark-heap-watch-48h` was stopped at 12-29 12:16:11 by the host reboot of the k1028 kernel upgrade (`results/k1028_upgrade_20261229_1212`; `last -x`: shutdown 12:16, boot 12:17, both nodes). The unit no longer exists. The watched PIDs (rank0 1946459, rank1 163948) ended with that reboot.
- RestartCount stayed [0, 0] for all 40 samples; PIDs never changed inside the window.

## Numbers (computed from heap.jsonl)
- Requests in window (audit_rows delta): **118 total** (first 6 h: 112; 6–18 h: 0; last 1.5 h: 6). The cluster was essentially idle.
- rank0 (Node 1) main heap: start 1.934, end 1.824, max 1.934, min 1.824 GiB. Per 6 h slopes: 0.000 / 0.000 / 0.000 GiB/h, last 1.5 h −0.073 GiB/h (one drop of −0.110 GiB at sample 40). arena heap_mib 1980.8 → 1868.0.
- rank1 (Node 2) main heap: start = end = max = **1.373 GiB**, slope 0.000 GiB/h in every segment. arena heap_mib 1405.8 throughout; arenas 3, threads 76.
- Last 12 h heap delta: rank0 −0.110, rank1 0.000 GiB (6 requests).
- MemAvailable min: Node 1 5.01 GiB, Node 2 6.085 GiB.
- SwapUsed: Node 1 1.039 → 1.465 GiB (+0.43, not attributed); Node 2 1.087 → 1.086 GiB.

## Why INCONCLUSIVE
The question is whether rank1 heap keeps growing with request volume. This window had 118 requests in 19.5 h, so a flat heap only shows that the heap does not grow at idle and does not give memory back to the OS. It cannot separate a capped working set from a load-proportional leak. Heap-vs-request correlation is undefined (no load variation).

## Side evidence (not from this run; inference, lean BOUNDED)
- rank1 heap after load, three separate process lifetimes:
  - 12-26 memtrim window, 1 h load: tail ~1.40 GiB; 24 h follow-up 1.553 GiB (`memtrim_prodwindow_20261226_1307/followup_24h_snapshot.json`, before MALLOC_ARENA_MAX=4).
  - 12-27 arena window, 1 h load: 0.144 → 1.373 GiB (`arena_r1_window_20261227_1628`).
  - Current lifetime (boot 12-29 12:17, ~29 h): ~2,470 proxy requests / 36.8 M prompt tokens, mostly 12-29 12:00–16:00 (k1028 full regression + burst2 retests, ≈3.5 h of load). Spot check now: rank1 heap **1.409 GiB**, RssAnon 2.239; rank0 heap 1.868 GiB; Node 1/2 MemAvailable 5.05 / 5.16 GiB, RestartCount 0/0.
- ≈3.5 h of load in this lifetime gives about the same heap as 1 h in earlier ones (1.37–1.41), which looks like a plateau near 1.4–1.55 GiB. This is an inference: there is no heap sample after hour 1 of the current lifetime, so growth could still have stopped for another reason.

## Next step (proposed, not executed)
Relaunch the same read-only watcher (`run_heap_watch_48h.sh`, new OUT dir) on the current PIDs and add 2–3 one-hour standard scenarios spaced ≥ 12 h apart, so heap is sampled after cumulative load hours 1, 2, 3+ in one lifetime. Rule: rank1 heap rise ≤ 0.05 GiB from the 2nd to the 3rd loaded hour → BOUNDED; ≥ 0.3 GiB per loaded hour with no flattening → LEAK_SUSPECT, then read-only heap sampling.

## Owner decision (2026-12-31)
Option 2: close on side evidence as **presumed BOUNDED (~1.4–1.55 GiB)**. The same-lifetime relaunch with 2–3 loaded hours was not run. README Open note records that this is not yet verified within one process lifetime. Node 1 swap +0.43 GiB at idle is left unattributed (no follow-up opened).
