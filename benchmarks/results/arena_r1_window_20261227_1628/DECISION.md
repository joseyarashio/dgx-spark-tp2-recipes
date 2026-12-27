# Owner decision — 2026-12-27 19:20 CST

Verdict HOLD_NO_GAIN (no gate fail; memory NEUTRAL: tail rank1 main heap 1.373 vs ref 1.401 GiB).
Owner (Johnny): KEEP `MALLOC_ARENA_MAX=4` on rank1 (parity with rank0).
Served rank1.sh md5 4ac075c6 on both nodes (= scripts/rank1.sh, commit 7b5c333).
Rollback file kept: ~/.cache/dsv41-1214-logs/rank1.sh.bak.before-arena (md5 18117a61).
Note: the knob does not cap the main [heap]; rank1 main-heap growth (0.144 -> ~1.4 GiB per 1 h load) remains open.
19:12 read-only check: n1 MemAvailable 5.14 GiB / rank0 heap 1.934; n2 6.50 GiB / rank1 heap 1.373; RestartCount 0; NCCL WARN 0.
