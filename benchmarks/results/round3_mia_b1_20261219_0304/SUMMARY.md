# Round 3 / Track A / B1: Mia v1.4.5 (ashhart 83b5b7f1 + 109 patches) on OUR nixlab 1214 checkpoint, lossless profile

## Window
- 00:30:18-01:15:05: prod was down for ANOTHER agent's scheduled job (warpgrid-ab.service, /home/joseyarashio/warpgrid-eval/run_wg_ab.sh).
  Its runner was deadlocked at 00:31 on `ssh N2 "... setsid ... &"` (remote child held the ssh stdout pipe); killed only the
  local ssh client (pid 3581754) at ~00:44 so its run + TF-restore trap could continue. Mia work waited for its DONE.
- Mia B1 downtime: 01:22:33 (rank0 docker stop, quiet_ok=1) -> 03:24:54 (p20 verified) = 2 h 02 min.

## Build / prepare
- Image tensorfold-dsv41:dsv41-mul1-tp2-d65763efadaf (BASE_IMAGE=tensorfold-glm53:v0.6.0; hash differs from Phase A's b8fada8cbca9
  because image_hash() includes BASE_IMAGE). docker build rc=0, zig/nvcc step #11 811.7 s, total ~17 min; Id sha256:46ed4d82e8e4...
  Loaded on Node2 by docker save | ssh docker load (same Id).
- nixlab -> Node2 ~/mia-ab/models/nixlab: rsync 8m13s, 43 shards, 210,676,219,443 bytes both sides.
- Engram pack: r0 on Node1, r1 on Node2 (local hardlinked HF cache), each "PASS: 200004 rows read back through engram_rows, 0 differ".
- Assets: 527M; Triton AOT compiled 134 cubins (rank0), 0 more for rank1; prepare.sh "Preparation complete!".
- First boot (writes /prepared, 87G Node1 / 92G Node2): "Server answered after 458s"; weights 98.3 GiB/rank.
- Config: PARALLEL=8, POOL_TOKENS=2097152 fit (no PoolDoesNotFit; "worst serving point 3.41 GiB" predicted). No knob deviations
  from local.sh (EXPERT_TOPP empty, PF_DENSE_FP8=0, EMC=0, MARKOV_FP8=0, GM_V3=1, PF_DENSE=fused).

## Smoke (smoke/smoke.json, smoke.log) - all PASS
- /v1/models ids [DeepSeek-V4.1-Flash-1214-TF, DeepSeek-V4.1-Flash-TF, current]; /health model + live.connections present.
- greedy 17*23 -> "391", token_sha present, repeat gives same sha. tool calls 5/5 strict JSON; json_schema OK; vision "Red" (3.86 s);
  Anthropic /v1/messages thinking+text blocks; reasoning_effort int -> 400; xhigh -> 200; 4 concurrent streams OK
  (3 of 4 prompts answer one word by prompt semantics; identical seq vs concurrent outputs, conc_check.json).
- Cold prefill (server prefill_seconds): 8.8K 2,593; 35K 2,749; 55K 2,119; 110K 2,524 tok/s.

## npushkarev toolkit (npushkarev/)
- quality_gate PASS (needle_32k, code_exec, math 5/5, ru_ablit). perf: greedy_prose 62.8 (p20 67.7), prose_t1_ru 66.5 (62.6),
  code 102.2 (102.8), history_edit 165.5 (121.3), pred_edit 194.7 (123.1), prefill_32k_cold 2,682 (2,163), warm ttft 0.375 s (1.062).
- prefill_ab: 50K cold 2,573 (p20 2,077) 3/3 needles; 103K cold 2,429 (2,059) 3/3. WARM variants cached=0 (p20: 61,440 / 124,928):
  Mia's session cache only reuses exact-prefix sessions, not a same-prefix new request with a different tail -> parity gap.
- stress_100k: 100K cold 2,558 tok/s (p20 2,140), needles 3/3, warm cached 103,040/103,088 ttft 0.493 s.

## run_full_eval round3_mia_b1_smoke (full_eval_round3_mia_b1_smoke.json)
- 30-q bank 28/30 (misses math_1_mod, mmlu_6_calc_circuit = same two as p20). C1 74.0 / C2 90.5 / C4 118.1 / C6 131.8 agg tok/s via :8889;
  C14 burst 16/16 200.

## decode gate reps 1 (decode_gate.log) - verdict FAIL vs p20 baseline
- greedy sweep 74.44 tok/s (baseline 89.58, need 85.1), c2 108.4 (117.2), c4 141.4 (149.8), c8 157.1 (157.7, ok), MTP accept 0.730 (ok).

## Memory / stability
- memwatch.txt (2 s, 467 samples): min MemAvailable n1 3.08 GiB (03:22:09), n2 3.17 GiB (03:18:45). n1 swap 2.13->2.65 GiB.
- 0 panic/segfault/BadSlot/OOM lines in either rank log; RestartCount 0 both; memguard never fired.

## Verdict
- Smoke GO criteria met (30-q 28, needles all found, tool/json/vision pass, mem >= 3.0, no crash) -> GO for ABBA.
- Caveat: decode greedy -17% / c2 -7.5% / c4 -5.7% vs p20 baseline in a single rep; prefill +15-27%. ABBA decides.
