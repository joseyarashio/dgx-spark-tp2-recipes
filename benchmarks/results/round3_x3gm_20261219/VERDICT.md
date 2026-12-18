# Round 3 / Track B: TF_DS_X3GM (x3gm v3 routed experts in prompt chunks) vs p20: KEEP

Engine: TensorFold-p20 branch `p21-x3gm` (binaries built from 8f2f60b009; harness fix 4e437af779, tag `v2b2-p22-x3gm`).
Rank0 `out.p21x3gm/native/bin/tensorfold-native` (sha256 fafc2eae…, md5 72f543f2), rank1 `out.p21x3gm/bin/tf-dsv41-lanes`
(sha256 8b94e008…, md5 b28e5e08), `export TF_DS_X3GM=1` in both rank0.sh and rank1.sh. Same weights, Imprint, proxy.

## S1 kernel parity (s1/check.jsonl, s1/gate.txt; tf-dsv41-x3gm-check, rank-0 experts, 5 reps)
- Harness verdict `{"all_ok": true}`, exit 0. Served-path layers 0/18/23 (routed K2 6/4/6 + shared 10/8/8), v3 and v2:
  9/9 cases each: cos min 0.999999996, bad 0, nonfinite 0, deterministic true.
- v3 speedup vs served (rows 512 / 2048 / 4096): L0 0.998 / 1.068 / 1.172; L18 1.160 / 1.146 / 1.317; L23 0.980 / 1.051 / 1.158.
  v2: L0 1.008 / 1.065 / 1.181; L18 1.158 / 1.130 / 1.316; L23 0.978 / 1.009 / 1.154.
- mtp.0 (K2 8, 4 slots): cos 0.999999996, finite, deterministic, but bad 901 / 3579 / 7332 (max_abs 4.6e-3 to 5.9e-3) for
  v2 and v3 alike. My runner's strict gate (bad == 0 over every case) first failed on this and ended window 1. mtp.0 never
  goes through x3gm when serving: `prompt.moe` is the only x3gm call site, and the MTP drafter (`draft.zig:624 moe`) calls
  `exl3_experts.prompt/decode`. So I scoped the gate to the served-path layers. This is a deviation, stated here.

## S2 end-to-end cold prefill, lanes --profile 2, both ranks (s2/analysis.txt, s2/summary.json, s2/raw)
- Rank0 PhaseTimer ms/1K, ctl -> x3gm (v3):
  - 50K (2 x 49,859): moe 245.7 -> 207.1 (+18.6%), total 470.0 -> 430.3 (+9.2%), tok/s 2117/2125 -> 2308/2324.
  - 100K (2 x 99,973): moe 244.9 -> 205.7 (+19.1%), total 489.9 -> 442.3 (+10.8%), tok/s 2032/2039 -> 2262/2245.
  - Other stages unchanged: attn 109.8 -> 109.6 (50K), 124.5 -> 123.5 (100K); engram 21.0/21.1; gathers within ±2.
  - Rank1 moe 248.6 -> 208.3 (50K) and 252.6 -> 205.6 (100K).
- x3gm0 (new binary, env 0) vs ctl, 50K: token_sha 00bebc5be79d = ctl, moe 246.5 vs 245.7, total 472.1 vs 470.0 (-0.4%, noise).
- x3gm2 (v2), 50K: moe 208.2, total 431.3 (+9.0%), so v3 and v2 are equal within noise. v3 was kept.
- token_sha equal to ctl on every request: p50k/p100k `00bebc5be79d`; needles n50k `52a43e9acee0`, n100k `47e0fb651a5c`.
- Needles (lanes without --profile; with --profile 2 both ctl and x3gm die at the first decode step with
  `cuEventSynchronize: CUDA_ERROR_INVALID_VALUE`): n50k 3/3 on both arms; n100k "2/3" on both arms, because the 48-token
  cap truncated the reply at "AMBER-f5c381c3". Same sha, so not a miss. Prefill 26.52 -> 23.53 s (n50k), 57.70 -> 54.53 s (n100k).

## S3 production A/B (s3/runner.log; arm A p20 04:42, arm B x3gm 04:54; same session)
- Cold prefill, unique nonce, server prefill_seconds, mean of 2 (s3/*/cold_prefill.json):
  8K 2070.6 -> 2332.1 (+12.6%); 32K 2258.2 -> 2491.6 (+10.3%); 50K 2244.6 -> 2480.1 (+10.5%); 100K 2101.0 -> 2381.1 (+13.3%).
- Toolkit: prefill_32k_cold 2073.6 -> 2260.6 (+9.0%); 50k_3needle cold 2065.8 -> 2240.0 (+8.4%), 3/3 needles;
  103k_3needle 1970.7 -> 2301.5 (+16.8%), 3/3; stress_100k 2113.7 -> 2379.4 (+12.6%), needles (True,True,True), warm ok;
  quality_gate PASS on both arms (needle_32k ok, math 5/5).
- Decode (perf_intel_bench): greedy_prose 66.94 -> 66.72; prose_t1_ru 68.74 -> 74.07; code_new_t0 105.3 -> 105.16;
  history_edit 117.01 -> 117.33; pred_edit 122.31 -> 119.29.
- Decode gate reps 3 (stored baseline 1214_nixlab 2026-12-15; c4 floor 142.34, c8 floor 149.83):
  - A p20: greedy 88.52, c2 119.43, c4 145.94, c8 158.86, pass.
  - B x3gm, run right after OmniScenario: greedy 88.61, c2 117.84, c4 146.65, c8 152.62, pass.
  - B idle confirm (06:10): greedy 88.55, c2 114.94, c4 144.57, c8 156.89, pass.
  - c8 is 1.2% below the same-session A on the idle run and 3.9% below it on the post-load run; both runs are above the
    floor. Decode-only paths have no x3gm code (rows < EXACT_ROWS take exl3_experts.decode).
- 30-q bank (OmniScenario full_eval, results/full_eval_omniscenario_20261219_0503.json): 28/30. Misses math_1_mod and
  mmlu_6_calc_circuit, the same two as every 1214 run.
- OmniScenario-1h on B (52.7 min, rc 0): abort [], engine failures (5xx or truncated) [], DSML leak 0, tool args bad 0,
  bad log lines 0, S1 tools 77/77, P0 probes 41/41 (ttft p50 1.465, p95 7.175 s), needle 252,215 tok found (ttft 156.2 s;
  round 1 p21: 195.9 s), main valid 659/690, main 429 n 2. Burst2 had p0_rejected 1 (p0:429 1). The proxy allows this
  when the P2 share of the queue is full (omni-scenario-1h.md "pre-check burst admission"), and the P0 probe gate is 41/41.
- Stability: crash lines rank0 0 / rank1 0, RestartCount 0/0, OOM kills n1 0 / n2 0.
- Memory: MemAvailable minimum n1 3.19 GiB / n2 4.03 GiB (scenario); 3.129 / 3.972 GiB (mem_sampler over the whole arm,
  5 s). Swap delta n1 +4.5 MiB, n2 0. Idle tail end n1 3.48 GiB, n2 4.16 GiB.

## Verdict: KEEP (x3gm v3 left serving)
- Cold prefill at 32K-100K: +10.3% to +13.3% vs same-session A (need >= +5%). All needles found. 30-q 28/30 with the same
  misses. OmniScenario hard gates pass. Decode gate pass (twice). MemAvailable minimum 3.13 GiB (need >= 3.0).
- Lossless: an fp32 summation reordering inside the expert GEMMs. Needles and the 30-q bank pass, and every lanes
  token_sha I compared was identical to p20.
- decode_gate_baseline.json was NOT updated. `--write-baseline` ran (06:15, GPU at 63 C, after 3 back-to-back gates) and
  gave greedy 86.98 / c8 152.41. Every floor would have dropped about 3% from a hot-GPU run, so I restored the 2026-12-15
  baseline byte-for-byte and kept the written file as `s3/b_x3gm/decode_gate_baseline.written_0615_not_adopted.json`.
  Re-baseline on a cool, idle cluster if wanted.

## Downtime (prod stopped)
- S1 04:10:54 -> 04:12:14 (1 m 20 s). S2 04:15:25 -> 04:27:49 (12 m 24 s). S2 needles 04:31:00 -> 04:35:52 (4 m 52 s).
- S3 restarts: 04:37:47 (A, aborted runner, see below), 04:41:24 (A), 04:53:42 (B): about 50 s each.
- Aborted S3 attempt (s3.aborted_0437): the runner's x3gm-on check grepped `v1)`, but model.zig logs the mode enum
  (`TF_DS_X3GM v3`). I stopped the runner after arm A's restart, before any change to the rank scripts. Prod stayed on p20,
  and both scripts compared equal to their backups.
