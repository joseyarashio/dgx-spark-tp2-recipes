# dgx-spark-tp2-p26-recallfix

Fork-only fix for DSV41 Imprint (NVMe prompt-state) recall on the TP=2 lane backend. Upstream ashhart/TensorFold has no
`families/dsv41` and no disk recall for DeepSeek; the bug exists only in this fork (recall added in `262249bf38`).

## Bug
A prompt state read back from disk was placed at pool base 0 on rank 0 and its compressed rows were imported over another
kept state's rows; rank 1 imported its half at a placeholder base and never restored its own state part. A later request
resuming the overwritten state answered from another request's rows. Deterministic repro: p20 RED 5/5.

## Fix (branch `p23-recallfix`, oldest first)
- `5ac7943105` recalled state placed in a free extent; rank 1 stages rows until `snap_restore` names the extent and restores its own part
- `3b049d8764` `ada7675791` `d420189a99` follower acks for `snap_load` / `snap_restore`; any rank that cannot complete runs the prompt from 0; staged buffers freed on every path
- `459df61faa` lane wire version handshake (`wire_version` 2)
- `645efcce5c` partial-restore fault hooks (tests only) and follower load wait log
- `bf29b1f2b2` ack transport errors stop the rank (exit 70) instead of serving with unknown state
- `fb4c8fff85` DSKV file version 2 (pre-fix learned states are relearned) + header part sizes; `TF_DS_RECALL_VERIFY` (tests only)
- `668e255858` `5e2053e74a` log-only: rank1_held per drop, ownership by state id

## Binaries (sm_121, built with fatbins.x3gm)
- `tensorfold-native` (rank 0) sha256 `355bf51f873a312a…`
- `tf-dsv41-lanes` (rank 1) sha256 `725e765af5492291…`

## Evidence
See joseyarashio/dgx-spark-tp2-recipes README section "Imprint recall fix: p20 → p26" and `benchmarks/results/` (p26_stage_20261221_1414,
recall_edges_*, capacity_abba_p23_p26_*, review_p26_final_*). All gates predeclared in `benchmarks/gates/p25_predeclared_gates.md`.

## Known limits
- The in-flight request is dropped when a rank is lost; loss is detected only by the cluster watchdog (5 min tick).
- Rank 0's exit path after a rank 1 kill was not captured in the drill.
- Imprint states learned before p25 (DSKV v1) are not read; they are relearned on use.
