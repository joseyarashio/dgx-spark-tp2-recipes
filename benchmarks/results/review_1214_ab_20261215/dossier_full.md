# Operator's current position (challenge it)
P1. Quality: 1214 is at parity with 1017 on our tests (30-question bank 28/30 with the same two failures, tokenmap 4/5 same failure, vision 4/4, loop 0/48, M2 22->24/28). Our tests cannot detect the agentic gains the model card claims.
P2. Decode: parity. decode gate greedy +1.9%, MTP +0.9%, C2 +6.7%, C4/C8 about -1%; single-request deltas (+12.3% greedy code, -11.5% OmniBench sampling, +16.5% T=0.3 prose) are single samples and should not be read as model effects.
P3. Main-load completions -19% and higher per-scenario TTFT are mostly caused by the cold Imprint store (53 states vs ~187 GB) plus the needle actually running in the 1214 run; we cannot attribute them to the model.
P4. Memory and clocks are better in the 1214 run, but this may be a side effect of less work done per second and a colder start, not a property of 1214.
P5. The template choice (keep our 1017 template, which renders identically to the official 1214 encoding in 32 offline cases) is safe.
P6. The `--alias DeepSeek-V4.1-Flash-1017-TF` on the 1214 server is acceptable during evaluation.
P7. Proposed next step before a keep/rollback decision: no restart; after 1214's Imprint is warm, rerun the 1-hour scenario plus D1 and compare with 1017 again.


# Dossier: DeepSeek-V4.1-Flash-1214 (nixlab EXL3 2.9bpw) vs 1017 (p20) full-regression A/B on DGX Spark TP=2

## 1. What changed between the two arms (verified on disk 2026-12-15)
- Engine binary: identical, /home/joseyarashio/TensorFold-dsv41-zig/out.p20/native/bin/tensorfold-native in both rank0.sh files.
- rank0.sh diff (1017 -> 1214): model dir 1017-EXL3-2.9bpw -> 1214-EXL3-2.9bpw-nixlab; --name 1017-TF -> 1214-TF and 1214 adds `--alias DeepSeek-V4.1-Flash-1017-TF` (clients asking for 1017 now get 1214); --learn-dir dsv41-nvme-imprint -> dsv41-nvme-imprint-1214 (new empty Imprint store, required because KV from 1017 weights is invalid). All other flags/env identical: TF_DS_STREAMS=8, TF_DS_WINDOW=2097152, TF_FILL_*, MALLOC_ARENA_MAX=4, TF_LEARN_TTL_S=0, --prompt-cache-gib 2.0, --learn-gib 186.26, --loop-guard, --drop-reasoning-history --keep-last-n-reasoning 2, --temperature 0.30 --top-p 0.95 --top-k 20, --max-tokens 32768, --parallel 8, --context 1048576.
- rank1.sh diff: model dir, rank cache dir (.cache/dsv41-1214-rank-cache), kit dsv41-2m-kit -> dsv41-1214-kit, engram dsv41-engram-1017 -> dsv41-engram-1214, vision bias -> 1214 kit file.
- dsv41-1214-kit: symlinks to the 2m-kit for aot, cubins, token map, engram.json and the 2,162,688-row RoPE tables; only vision/gate_bias_vl.safetensors differs (sha 4745da4b..., 43 tensors; prepare.log: "bias_vl vs official 1214: 43 identical, mismatched []").
- Checkpoint: nixlab EXL3 2.9bpw, exllamav3 1.7.4 (1017 checkpoint: 1.6.2). prepare.log: 45 LFS files sha256 ok; tokenizer.json identical to 1017 (sha c90dfa01...); tokenizer_config.json differs only in chat_template field (no other key differs). Engram 47/48 sha256 equal on both nodes. Rank caches rebuilt on CPU (rank0 383 s, rank1 375 s, 143,770 entries each), synced to node 2.
- Chat template: the served chat_template.jinja in the 1214 dir is byte-identical to the 1017 one (sha 7d135667..., "ours.jinja"). The nixlab/official 1214 template (sha fdcec095...) is kept as chat_template.jinja.nixlab. Offline check cmp.py renders 32 cases (chat/multi-turn/tool history/tool defs x thinking on/off x effort None/high/max/50) through both templates and compares with the official 1214 encoding.py: "ours match 32 diff 0; official1214 match 32 diff 0" (re-run 2026-12-15 by the reviewer-preparer).
- Proxy (8889) sha 6003532d in both runs (env.json).
- Harness: run_omni_scenario_1h.py last committed 2026-11-15 (3593042); only uncommitted diff since the 1017 run is the swap-baseline fix (baseline taken only after both nodes report; adds a swap_baseline event). run_loop_ab.py diff adds AGENT_MAX and LOOP_CUT env knobs (defaults unchanged). Scenario RNG is fixed: rnd = random.Random(20261115), so both runs draw the same scenario/salt sequence (modulo thread timing).
- Upstream model card (1214 README): "keeps total output length comparable while using parallel tool calling to substantially reduce tool-call round trips". Recommended sampling 1.0/1.0 (we serve 0.30/0.95/top_k 20 for both).

## 2. Run conditions (not equal)
- 1017 run: 2026-12-05 22:30, Imprint store dsv41-nvme-imprint ~187 GB, 7,317 r0 files at start; built over weeks by the same harness with the same RNG seed, so many "unique" prompts in this harness are already in it.
- 1214 run: 2026-12-15 11:49, Imprint store dsv41-nvme-imprint-1214: 53 states at start (now 289 files, 13 GB). Note env.json `imprint_files` 7212 in the 1214 run is a harness bug: it counts the 1017 directory, not the served one.
- External traffic in test window (proxy audit, non-127.0.0.1): 1017 = 0 requests; 1214 = 5 requests from 100.87.189.81, 109.1 s summed wall.
- Start GPU temp 60 C (1017) vs 45 C (1214). Ambient differs.
- Needle 220K: skipped in the 1017 run ("needle_skipped: token budget / long-context cap" after waiting 240 s for budget), executed in the 1214 run (156 s TTFT, 252,336 prompt tokens, with 2 other long contexts in flight). Standalone 1017 needle afterwards: TTFT 124.53 s, prompt 252,217, cached 0, found.
- Each arm is a single run. No A/A noise band for the 1-hour scenario exists for this pair.

## 3. Raw runner logs
### 1017
```
2026-12-05 22:30:19 === p20 full regression start; live md5 f0bf180b (expect f0bf180b); n1 4.72 GiB, n2 5.55 GiB, swap n1 2.00 GiB; rank0 0 rank1 0 ===
2026-12-05 23:19:43 scenario rc=0 ([23:19:42 + 49.4m] run_done {"elapsed_min": 49.4, "abort": []}); n1 3.49 GiB, n2 3.55 GiB, swap n1 2.03 GiB
2026-12-05 23:19:43 summary rc=0
2026-12-05 23:23:43 decode gate rc=0 ({"verdict": "pass", "sweep_prompts_clean": 9, "sweep_greedy_tps": 87.7, "sweep_mtp_accept": 0.7309, "sweep_greedy_min": 78.58, "sweep_greedy_max": 95.33, "c2_agg": 113.46, "c2_streams_ok": true, "c4_agg": 147.46, "c4_streams_ok": true, "c8_)
2026-12-05 23:33:44 idle tail end: n1 3.48 GiB, n2 3.50 GiB, swap n1 2.03 GiB
2026-12-05 23:33:44 crash lines since start: 0; rank0 0 rank1 0; OOM kills since start: 0
2026-12-05 23:33:45 === done ===

```
### 1214
```
2026-12-15 11:49:14 === 1214 full regression rerun start; model DeepSeek-V4.1-Flash-1214-TF; imprint-1214 states 53; n1 4.70 GiB, n2 5.57 GiB, swap n1 1.39 GiB, swap n2 0.91 GiB; rank0 0 rank1 0 ===
2026-12-15 12:41:40 scenario rc=0 ([12:41:39 + 52.4m] run_done {"elapsed_min": 52.4, "abort": []}); n1 4.12 GiB, n2 4.18 GiB, swap n1 1.39 GiB, swap n2 0.91 GiB
2026-12-15 12:41:40 summary rc=0
2026-12-15 12:45:42 decode gate rc=0 ({"verdict": "pass", "sweep_prompts_clean": 9, "sweep_greedy_tps": 89.36, "sweep_mtp_accept": 0.7373, "sweep_greedy_min": 82.37, "sweep_greedy_max": 97.39, "c2_agg": 121.06, "c2_streams_ok": true, "c4_agg": 146.16, "c4_streams_ok": true, "c8_agg": 156.59, "c8_streams_ok": true, "checks": {"sweep_gree)
2026-12-15 12:55:43 idle tail end: n1 4.24 GiB, n2 4.16 GiB, swap n1 1.39 GiB, swap n2 0.91 GiB
2026-12-15 12:55:43 crash lines since start: 0; rank0 0 rank1 0; OOM kills since start: 0
2026-12-15 12:55:45 === done; 1214 left serving ===
2026-12-15 12:55:45 === runner exit ===
Triggered job: 1214 nixlab 全量回歸 A/B 報告（重跑） (9784f471f09c)
  Next run: 2026-12-15T14:17:31+08:00
  Ran now: succeeded.

```

## 4. Scenario summary.json (raw)
### 1017
```json
{
 "run": "/home/joseyarashio/dgx-spark-tp2-recipes/benchmarks/results/p20_fullreg_20261205_2230/scenario",
 "scenarios": {
  "BURST": {
   "n": 36,
   "status": {
    "429": 18,
    "200": 18
   },
   "valid": 18,
   "finish": {
    "null": 18,
    "stop": 18
   },
   "ttft_p50": 1.956,
   "ttft_p95": 19.102,
   "wall_p50": 0.013,
   "wall_p95": 19.195,
   "cancelled": {}
  },
  "CANCEL100K": {
   "n": 2,
   "status": {
    "200": 2
   },
   "valid": 0,
   "finish": {
    "null": 2
   },
   "ttft_p50": null,
   "ttft_p95": null,
   "wall_p50": 25.132,
   "wall_p95": 25.132,
   "cancelled": {
    "prefill": 2
   }
  },
  "CUTIN": {
   "n": 2,
   "status": {
    "200": 2
   },
   "valid": 0,
   "finish": {
    "length": 2
   },
   "ttft_p50": 0.825,
   "ttft_p95": 0.825,
   "wall_p50": 0.904,
   "wall_p95": 0.904,
   "cancelled": {}
  },
  "M1": {
   "n": 20,
   "status": {
    "200": 17,
    "400": 3
   },
   "valid": 0,
   "finish": {
    "stop": 17,
    "null": 3
   },
   "ttft_p50": 0.508,
   "ttft_p95": 1.091,
   "wall_p50": 2.652,
   "wall_p95": 3.203,
   "cancelled": {}
  },
  "M2": {
   "n": 28,
   "status": {
    "200": 28
   },
   "valid": 0,
   "finish": {
    "stop": 22,
    "length": 6
   },
   "ttft_p50": 0.439,
   "ttft_p95": 3.133,
   "wall_p50": 57.453,
   "wall_p95": 122.596,
   "cancelled": {}
  },
  "M2v": {
   "n": 2,
   "status": {
    "200": 2
   },
   "valid": 0,
   "finish": {
    "stop": 2
   },
   "ttft_p50": 0.397,
   "ttft_p95": 0.397,
   "wall_p50": 0.844,
   "wall_p95": 0.844,
   "cancelled": {}
  },
  "M3": {
   "n": 13,
   "status": {
    "200": 12,
    "400": 1
   },
   "valid": 0,
   "finish": {
    "stop": 12,
    "null": 1
   },
   "ttft_p50": 0.106,
   "ttft_p95": 0.181,
   "wall_p50": 0.144,
   "wall_p95": 0.489,
   "cancelled": {}
  },
  "M4": {
   "n": 8,
   "status": {
    "200": 8
   },
   "valid": 7,
   "finish": {
    "tool_calls": 6,
    "stop": 2
   },
   "ttft_p50": 8.396,
   "ttft_p95": 29.127,
   "wall_p50": 10.246,
   "wall_p95": 33.736,
   "cancelled": {}
  },
  "M4b": {
   "n": 4,
   "status": {
    "200": 4
   },
   "valid": 2,
   "finish": {
    "tool_calls": 2,
    "stop": 2
   },
   "ttft_p50": 34.724,
   "ttft_p95": 36.258,
   "wall_p50": 38.557,
   "wall_p95": 39.062,
   "cancelled": {}
  },
  "M5": {
   "n": 10,
   "status": {
    "200": 10
   },
   "valid": 10,
   "finish": {
    "tool_calls": 8,
    "stop": 2
   },
   "ttft_p50": 5.069,
   "ttft_p95": 19.771,
   "wall_p50": 24.986,
   "wall_p95": 36.521,
   "cancelled": {}
  },
  "P0": {
   "n": 41,
   "status": {
    "200": 41
   },
   "valid": 41,
   "finish": {
    "stop": 41
   },
   "ttft_p50": 0.517,
   "ttft_p95": 5.607,
   "wall_p50": 0.692,
   "wall_p95": 6.78,
   "cancelled": {}
  },
  "S1": {
   "n": 83,
   "status": {
    "200": 83
   },
   "valid": 81,
   "finish": {
    "tool_calls": 47,
    "stop": 34,
    "length": 2
   },
   "ttft_p50": 7.331,
   "ttft_p95": 27.383,
   "wall_p50": 47.545,
   "wall_p95": 145.359,
   "cancelled": {}
  },
  "S2": {
   "n": 104,
   "status": {
    "200": 104
   },
   "valid": 104,
   "finish": {
    "tool_calls": 104
   },
   "ttft_p50": 2.325,
   "ttft_p95": 5.62,
   "wall_p50": 6.419,
   "wall_p95": 13.442,
   "cancelled": {}
  },
  "S3a": {
   "n": 249,
   "status": {
    "200": 249
   },
   "valid": 249,
   "finish": {
    "stop": 249
   },
   "ttft_p50": 0.183,
   "ttft_p95": 3.999,
   "wall_p50": 2.017,
   "wall_p95": 9.102,
   "cancelled": {}
  },
  "S3b": {
   "n": 50,
   "status": {
    "200": 50
   },
   "valid": 50,
   "finish": {
    "tool_calls": 50
   },
   "ttft_p50": 1.716,
   "ttft_p95": 7.067,
   "wall_p50": 4.025,
   "wall_p95": 12.06,
   "cancelled": {}
  },
  "S4": {
   "n": 67,
   "status": {
    "200": 67
   },
   "valid": 42,
   "finish": {
    "length": 59,
    "stop": 8
   },
   "ttft_p50": 1.054,
   "ttft_p95": 11.845,
   "wall_p50": 28.301,
   "wall_p95": 86.426,
   "cancelled": {}
  },
  "S5": {
   "n": 70,
   "status": {
    "200": 70
   },
   "valid": 70,
   "finish": {
    "stop": 70
   },
   "ttft_p50": 4.108,
   "ttft_p95": 33.027,
   "wall_p50": 4.376,
   "wall_p95": 33.892,
   "cancelled": {}
  },
  "S6": {
   "n": 6,
   "status": {
    "200": 6
   },
   "valid": 5,
   "finish": {
    "stop": 5,
    "length": 1
   },
   "ttft_p50": 0.877,
   "ttft_p95": 5.021,
   "wall_p50": 272.835,
   "wall_p95": 378.716,
   "cancelled": {}
  },
  "S7": {
   "n": 70,
   "status": {
    "200": 70
   },
   "valid": 0,
   "finish": {
    "null": 70
   },
   "ttft_p50": 0.62,
   "ttft_p95": 2.777,
   "wall_p50": 6.712,
   "wall_p95": 34.81,
   "cancelled": {
    "thinking": 17,
    "content": 14,
    "tool_args": 21,
    "prefill": 18
   }
  },
  "pre_cancel_100k": {
   "n": 1,
   "status": {
    "200": 1
   },
   "valid": 0,
   "finish": {
    "null": 1
   },
   "ttft_p50": null,
   "ttft_p95": null,
   "wall_p50": 25.103,
   "wall_p95": 25.103,
   "cancelled": {
    "prefill": 1
   }
  },
  "pre_cancel_32k": {
   "n": 1,
   "status": {
    "200": 1
   },
   "valid": 0,
   "finish": {
    "null": 1
   },
   "ttft_p50": null,
   "ttft_p95": null,
   "wall_p50": 16.983,
   "wall_p95": 16.983,
   "cancelled": {
    "prefill": 1
   }
  },
  "pre_xhigh": {
   "n": 1,
   "status": {
    "200": 1
   },
   "valid": 0,
   "finish": {
    "stop": 1
   },
   "ttft_p50": 0.175,
   "ttft_p95": 0.175,
   "wall_p50": 0.346,
   "wall_p95": 0.346,
   "cancelled": {}
  }
 },
 "gates": {
  "main_valid_delivery_excl_429": "601/629",
  "main_429": {
   "n": 0,
   "wall": []
  },
  "engine_failures(5xx or truncated 200)": [],
  "dsml_leak_with_tools_active": [],
  "tool_args_unparsable": 0,
  "bad_log_lines": [],
  "abort": [],
  "preflight_done": [
   {
    "int_effort_400": true,
    "xhigh_200": true,
    "xhigh_engine": {
     "prompt": 40,
     "cached": 0,
     "thinking": true,
     "effort": "xhigh",
     "tokens": 15,
     "finish": "stop"
    },
    "over_context_4xx": true,
    "over_context_status": 400,
    "malformed_json_4xx": true,
    "malformed_json_status": 400,
    "cancel_32k_release_s": 13.15,
    "cancel_32k_cancelled": "prefill",
    "cancel_100k_release_s": 6.02,
    "cancel_100k_cancelled": "prefill",
    "bad_lines": 0,
    "t": 51.1
   }
  ],
  "M1_done": [
   {
    "ok": 20,
    "n": 20,
    "fails": [],
    "t": 368.3
   }
  ],
  "M3_done": [
   {
    "ok": 13,
    "n": 13,
    "fails": [],
    "t": 374.3
   }
  ],
  "M6_done": [
   {
    "rc": 0,
    "summary": "mock loop fallback: 7/7 pass",
    "t": 379.5
   }
  ],
  "burst1_done": [
   {
    "status_by_prio": {
     "p2:200": 6,
     "p2:429": 10,
     "p0:200": 2
    },
    "reject_wall_s": [
     0.004,
     0.005,
     0.006,
     0.007,
     0.007,
     0.008,
     0.01,
     0.01,
     0.013,
     0.013
    ],
    "p0_rejected": 0,
    "t": 934.9
   }
  ],
  "burst2_done": [
   {
    "status_by_prio": {
     "p0:200": 6,
     "p1:200": 4,
     "p1:429": 2,
     "p2:429": 6
    },
    "reject_wall_s": [
     0.005,
     0.005,
     0.006,
     0.007,
     0.008,
     0.008,
     0.009,
     0.01
    ],
    "p0_rejected": 0,
    "t": 2233.3
   }
  ],
  "cancel100k_done": [
   {
    "after": 20.0,
    "cancelled": "prefill",
    "status": 200,
    "eng_conn_at_cancel": 6,
    "bad_lines": 0,
    "t": 1727.8
   },
   {
    "after": 40.0,
    "cancelled": "prefill",
    "status": 200,
    "eng_conn_at_cancel": 7,
    "bad_lines": 0,
    "t": 1865.4
   }
  ],
  "revisit_done": [
   {
    "session": "sess0_30k",
    "idle_s": 1204,
    "prompt": 46908,
    "cached": 36864,
    "ttft": 27.2,
    "disk_reads": [
     [
      2129.2,
      36864
     ]
    ],
    "t": 2182.2
   },
   {
    "session": "sess1_50k",
    "idle_s": 1561,
    "prompt": 75324,
    "cached": 61440,
    "ttft": 9.39,
    "disk_reads": [
     [
      2590.8,
      61440
     ],
     [
      2611.0,
      24576
     ]
    ],
    "t": 2622.1
   }
  ],
  "final_checks": [
   {
    "close_wait_8888_8889": 0,
    "probes": [
     0.099,
     0.084,
     0.09,
     0.085,
     0.086
    ],
    "cutin_short_ttft": 0.825,
    "n1_mem": 3.42974853515625,
    "n1_swap": 2077.30859375,
    "n2_mem": 3.5468101501464844,
    "n2_swap": 270.3984375,
    "imprint_files": 7410,
    "t": 2962.4
   }
  ],
  "omni_standard_done": [
   {
    "rc": 0,
    "s": 31.6,
    "t": 82.7
   }
  ],
  "full_eval_done": [
   {
    "rc": 0,
    "s": 278.5,
    "t": 361.2
   }
  ],
  "S1_tool_ok": "93/93",
  "P0_probe": {
   "n": 41,
   "ok": 41,
   "ttft_p50": 0.517,
   "ttft_p95": 5.607,
   "ttft_max": 7.25
  },
  "mem": {
   "n1_min": 2.97,
   "n2_min": 3.36,
   "n1_swap_delta_mib": 25.2,
   "n2_swap_delta_mib": 270.4
  }
 },
 "xfail": {
  "S2_all_reasoning": "0/104",
  "S3b_empty_length": "0/50",
  "M4b_budget_cut_to_tool": [
   [
    "budget0|tools=True",
    false
   ],
   [
    "budget0|tools=False",
    false
   ],
   [
    "budget1024|tools=True",
    true
   ],
   [
    "budget1024|tools=False",
    false
   ]
  ]
 },
 "observe": {
  "clock_loaded": {
   "ticks": 2755,
   "ge2350_pct": 38.7,
   "n1_clock_p50": 2327,
   "n1_temp_max": 82
  },
  "S3a_rewritten": "249/249",
  "S5_vision_ok": "70/70",
  "S5_turn2_cached": 8192,
  "S6_correct": "5/6",
  "S7_proxy_release_s": {
   "prefill": 0.8,
   "thinking": 0.5,
   "content": 0.8,
   "tool_args": 0.8
  },
  "loop_shadow_all": "0/868",
  "thinking_requests": 318,
  "M2_reasoning_tokens_by_effort": {
   "none": 0,
   "minimal": 591,
   "low": 485,
   "medium": 618,
   "high": 707,
   "xhigh": 606,
   "max": 842
  },
  "M2_correct_by_effort": {
   "none": "4/4",
   "minimal": "4/4",
   "low": "3/4",
   "medium": "3/4",
   "high": "3/4",
   "xhigh": "3/4",
   "max": "2/4"
  },
  "main_load_completed": 699,
  "S1_cached_ratio_p50": 0.938
 }
}
```
### 1214
```json
{
 "run": "/home/joseyarashio/dgx-spark-tp2-recipes/benchmarks/results/fullreg_1214_rerun_20261215_1149/scenario",
 "scenarios": {
  "BURST": {
   "n": 36,
   "status": {
    "429": 20,
    "200": 16
   },
   "valid": 16,
   "finish": {
    "null": 20,
    "stop": 16
   },
   "ttft_p50": 6.727,
   "ttft_p95": 17.008,
   "wall_p50": 0.02,
   "wall_p95": 16.833,
   "cancelled": {}
  },
  "CANCEL100K": {
   "n": 2,
   "status": {
    "200": 2
   },
   "valid": 0,
   "finish": {
    "null": 2
   },
   "ttft_p50": null,
   "ttft_p95": null,
   "wall_p50": 25.137,
   "wall_p95": 25.137,
   "cancelled": {
    "prefill": 2
   }
  },
  "CUTIN": {
   "n": 2,
   "status": {
    "200": 2
   },
   "valid": 0,
   "finish": {
    "length": 2
   },
   "ttft_p50": 0.813,
   "ttft_p95": 0.813,
   "wall_p50": 0.97,
   "wall_p95": 0.97,
   "cancelled": {}
  },
  "M1": {
   "n": 20,
   "status": {
    "200": 17,
    "400": 3
   },
   "valid": 0,
   "finish": {
    "stop": 17,
    "null": 3
   },
   "ttft_p50": 0.381,
   "ttft_p95": 1.087,
   "wall_p50": 3.139,
   "wall_p95": 4.309,
   "cancelled": {}
  },
  "M2": {
   "n": 28,
   "status": {
    "200": 28
   },
   "valid": 0,
   "finish": {
    "stop": 24,
    "length": 4
   },
   "ttft_p50": 0.46,
   "ttft_p95": 2.91,
   "wall_p50": 58.561,
   "wall_p95": 118.943,
   "cancelled": {}
  },
  "M2v": {
   "n": 2,
   "status": {
    "200": 2
   },
   "valid": 0,
   "finish": {
    "stop": 2
   },
   "ttft_p50": 0.387,
   "ttft_p95": 0.387,
   "wall_p50": 0.725,
   "wall_p95": 0.725,
   "cancelled": {}
  },
  "M3": {
   "n": 13,
   "status": {
    "200": 12,
    "400": 1
   },
   "valid": 0,
   "finish": {
    "stop": 12,
    "null": 1
   },
   "ttft_p50": 0.098,
   "ttft_p95": 0.179,
   "wall_p50": 0.13,
   "wall_p95": 0.446,
   "cancelled": {}
  },
  "M4": {
   "n": 8,
   "status": {
    "200": 8
   },
   "valid": 6,
   "finish": {
    "tool_calls": 6,
    "stop": 2
   },
   "ttft_p50": 8.218,
   "ttft_p95": 29.293,
   "wall_p50": 10.605,
   "wall_p95": 34.034,
   "cancelled": {}
  },
  "M4b": {
   "n": 4,
   "status": {
    "200": 4
   },
   "valid": 2,
   "finish": {
    "tool_calls": 2,
    "stop": 2
   },
   "ttft_p50": 33.049,
   "ttft_p95": 33.843,
   "wall_p50": 36.549,
   "wall_p95": 39.133,
   "cancelled": {}
  },
  "M5": {
   "n": 10,
   "status": {
    "200": 10
   },
   "valid": 10,
   "finish": {
    "tool_calls": 10
   },
   "ttft_p50": 10.698,
   "ttft_p95": 17.52,
   "wall_p50": 29.896,
   "wall_p95": 42.566,
   "cancelled": {}
  },
  "NEEDLE": {
   "n": 1,
   "status": {
    "200": 1
   },
   "valid": 1,
   "finish": {
    "stop": 1
   },
   "ttft_p50": 156.099,
   "ttft_p95": 156.099,
   "wall_p50": 159.21,
   "wall_p95": 159.21,
   "cancelled": {}
  },
  "P0": {
   "n": 41,
   "status": {
    "200": 41
   },
   "valid": 41,
   "finish": {
    "stop": 41
   },
   "ttft_p50": 1.08,
   "ttft_p95": 9.638,
   "wall_p50": 1.424,
   "wall_p95": 11.602,
   "cancelled": {}
  },
  "S1": {
   "n": 72,
   "status": {
    "200": 72
   },
   "valid": 71,
   "finish": {
    "tool_calls": 57,
    "stop": 14,
    "length": 1
   },
   "ttft_p50": 11.487,
   "ttft_p95": 51.881,
   "wall_p50": 53.716,
   "wall_p95": 178.21,
   "cancelled": {}
  },
  "S2": {
   "n": 78,
   "status": {
    "200": 78
   },
   "valid": 78,
   "finish": {
    "tool_calls": 78
   },
   "ttft_p50": 3.263,
   "ttft_p95": 11.706,
   "wall_p50": 9.234,
   "wall_p95": 23.116,
   "cancelled": {}
  },
  "S3a": {
   "n": 208,
   "status": {
    "200": 208
   },
   "valid": 208,
   "finish": {
    "stop": 208
   },
   "ttft_p50": 1.026,
   "ttft_p95": 8.258,
   "wall_p50": 2.691,
   "wall_p95": 12.593,
   "cancelled": {}
  },
  "S3b": {
   "n": 39,
   "status": {
    "200": 39
   },
   "valid": 39,
   "finish": {
    "tool_calls": 39
   },
   "ttft_p50": 2.198,
   "ttft_p95": 7.449,
   "wall_p50": 8.044,
   "wall_p95": 20.537,
   "cancelled": {}
  },
  "S4": {
   "n": 52,
   "status": {
    "200": 52
   },
   "valid": 38,
   "finish": {
    "length": 52
   },
   "ttft_p50": 3.939,
   "ttft_p95": 75.14,
   "wall_p50": 51.602,
   "wall_p95": 145.684,
   "cancelled": {}
  },
  "S5": {
   "n": 55,
   "status": {
    "200": 54,
    "429": 1
   },
   "valid": 54,
   "finish": {
    "stop": 54,
    "null": 1
   },
   "ttft_p50": 4.422,
   "ttft_p95": 34.286,
   "wall_p50": 4.793,
   "wall_p95": 34.799,
   "cancelled": {}
  },
  "S6": {
   "n": 7,
   "status": {
    "200": 7
   },
   "valid": 6,
   "finish": {
    "stop": 6,
    "length": 1
   },
   "ttft_p50": 0.44,
   "ttft_p95": 5.342,
   "wall_p50": 331.806,
   "wall_p95": 420.92,
   "cancelled": {}
  },
  "S7": {
   "n": 56,
   "status": {
    "200": 56
   },
   "valid": 0,
   "finish": {
    "null": 56
   },
   "ttft_p50": 1.723,
   "ttft_p95": 5.517,
   "wall_p50": 9.898,
   "wall_p95": 36.419,
   "cancelled": {
    "content": 12,
    "prefill": 19,
    "thinking": 11,
    "tool_args": 14
   }
  },
  "pre_cancel_100k": {
   "n": 1,
   "status": {
    "200": 1
   },
   "valid": 0,
   "finish": {
    "null": 1
   },
   "ttft_p50": null,
   "ttft_p95": null,
   "wall_p50": 25.151,
   "wall_p95": 25.151,
   "cancelled": {
    "prefill": 1
   }
  },
  "pre_cancel_32k": {
   "n": 1,
   "status": {
    "200": 1
   },
   "valid": 0,
   "finish": {
    "null": 1
   },
   "ttft_p50": null,
   "ttft_p95": null,
   "wall_p50": 16.849,
   "wall_p95": 16.849,
   "cancelled": {
    "prefill": 1
   }
  },
  "pre_xhigh": {
   "n": 1,
   "status": {
    "200": 1
   },
   "valid": 0,
   "finish": {
    "stop": 1
   },
   "ttft_p50": 0.168,
   "ttft_p95": 0.168,
   "wall_p50": 0.345,
   "wall_p95": 0.345,
   "cancelled": {}
  }
 },
 "gates": {
  "main_valid_delivery_excl_429": "494/510",
  "main_429": {
   "n": 1,
   "wall": [
    0.0
   ]
  },
  "engine_failures(5xx or truncated 200)": [],
  "dsml_leak_with_tools_active": [],
  "tool_args_unparsable": 0,
  "bad_log_lines": [],
  "abort": [],
  "preflight_done": [
   {
    "int_effort_400": true,
    "xhigh_200": true,
    "xhigh_engine": {
     "prompt": 40,
     "cached": 0,
     "thinking": true,
     "effort": "xhigh",
     "tokens": 15,
     "finish": "stop"
    },
    "over_context_4xx": true,
    "over_context_status": 400,
    "malformed_json_4xx": true,
    "malformed_json_status": 400,
    "cancel_32k_release_s": 13.01,
    "cancel_32k_cancelled": "prefill",
    "cancel_100k_release_s": 5.86,
    "cancel_100k_cancelled": "prefill",
    "bad_lines": 0,
    "t": 50.7
   }
  ],
  "M1_done": [
   {
    "ok": 20,
    "n": 20,
    "fails": [],
    "t": 415.2
   }
  ],
  "M3_done": [
   {
    "ok": 13,
    "n": 13,
    "fails": [],
    "t": 419.0
   }
  ],
  "M6_done": [
   {
    "rc": 0,
    "summary": "mock loop fallback: 7/7 pass",
    "t": 424.2
   }
  ],
  "burst1_done": [
   {
    "status_by_prio": {
     "p2:200": 6,
     "p2:429": 10,
     "p0:200": 2
    },
    "reject_wall_s": [
     0.006,
     0.008,
     0.008,
     0.008,
     0.009,
     0.009,
     0.009,
     0.01,
     0.01,
     0.011
    ],
    "p0_rejected": 0,
    "t": 996.4
   }
  ],
  "burst2_done": [
   {
    "status_by_prio": {
     "p0:200": 6,
     "p1:200": 2,
     "p1:429": 4,
     "p2:429": 6
    },
    "reject_wall_s": [
     0.018,
     0.018,
     0.018,
     0.019,
     0.019,
     0.019,
     0.02,
     0.02,
     0.02,
     0.021
    ],
    "p0_rejected": 0,
    "t": 2304.5
   }
  ],
  "needle_done": [
   {
    "found": true,
    "ttft": 156.099,
    "prompt_tokens": 252336,
    "min_n1_mem": 4.13604736328125,
    "min_n2_mem": 4.530071258544922,
    "t": 1316.2
   }
  ],
  "cancel100k_done": [
   {
    "after": 20.0,
    "cancelled": "prefill",
    "status": 200,
    "eng_conn_at_cancel": 7,
    "bad_lines": 0,
    "t": 1779.9
   },
   {
    "after": 40.0,
    "cancelled": "prefill",
    "status": 200,
    "eng_conn_at_cancel": 7,
    "bad_lines": 0,
    "t": 1967.6
   }
  ],
  "revisit_done": [
   {
    "session": "sess0_30k",
    "idle_s": 1086,
    "prompt": 51290,
    "cached": 36864,
    "ttft": 11.459,
    "disk_reads": [
     [
      2178.1,
      36864
     ]
    ],
    "t": 2217.4
   },
   {
    "session": "sess1_50k",
    "idle_s": 1478,
    "prompt": 75504,
    "cached": 61440,
    "ttft": 27.909,
    "disk_reads": [
     [
      2675.9,
      61440
     ],
     [
      2751.1,
      24576
     ]
    ],
    "t": 3003.7
   }
  ],
  "final_checks": [
   {
    "close_wait_8888_8889": 0,
    "probes": [
     0.094,
     0.084,
     0.086,
     0.086,
     0.088
    ],
    "cutin_short_ttft": 0.813,
    "n1_mem": 4.071399688720703,
    "n1_swap": 1421.6328125,
    "n2_mem": 4.183269500732422,
    "n2_swap": 932.80859375,
    "imprint_files": 7212,
    "t": 3145.0
   }
  ],
  "omni_standard_done": [
   {
    "rc": 0,
    "s": 37.9,
    "t": 88.6
   }
  ],
  "full_eval_done": [
   {
    "rc": 0,
    "s": 318.1,
    "t": 406.8
   }
  ],
  "S1_tool_ok": "82/82",
  "P0_probe": {
   "n": 41,
   "ok": 41,
   "ttft_p50": 1.08,
   "ttft_p95": 9.638,
   "ttft_max": 12.314
  },
  "mem": {
   "n1_min": 3.75,
   "n2_min": 3.85,
   "n1_swap_delta_mib": -3.9,
   "n2_swap_delta_mib": 932.8
  }
 },
 "xfail": {
  "S2_all_reasoning": "0/78",
  "S3b_empty_length": "0/39",
  "M4b_budget_cut_to_tool": [
   [
    "budget0|tools=True",
    false
   ],
   [
    "budget1024|tools=True",
    true
   ],
   [
    "budget0|tools=False",
    false
   ],
   [
    "budget1024|tools=False",
    false
   ]
  ]
 },
 "observe": {
  "clock_loaded": {
   "ticks": 2950,
   "ge2350_pct": 76.1,
   "n1_clock_p50": 2379,
   "n1_temp_max": 80
  },
  "S3a_rewritten": "208/208",
  "S5_vision_ok": "54/55",
  "S5_turn2_cached": 8192,
  "S6_correct": "6/7",
  "S7_proxy_release_s": {
   "prefill": 0.5,
   "thinking": 0.8,
   "content": 0.8,
   "tool_args": 0.8
  },
  "loop_shadow_all": "0/737",
  "thinking_requests": 289,
  "M2_reasoning_tokens_by_effort": {
   "none": 0,
   "minimal": 466,
   "low": 400,
   "medium": 488,
   "high": 620,
   "xhigh": 493,
   "max": 582
  },
  "M2_correct_by_effort": {
   "none": "3/4",
   "minimal": "4/4",
   "low": "4/4",
   "medium": "4/4",
   "high": "3/4",
   "xhigh": "3/4",
   "max": "3/4"
  },
  "main_load_completed": 567,
  "S1_cached_ratio_p50": 0.909
 }
}
```

## 5. Scenario events.jsonl (raw)
### 1017
```
{"kind": "preflight_start", "t": 3.2, "wall": "22:30:23"}
{"int_effort_400": true, "xhigh_200": true, "xhigh_engine": {"prompt": 40, "cached": 0, "thinking": true, "effort": "xhigh", "tokens": 15, "finish": "stop"}, "over_context_4xx": true, "over_context_status": 400, "malformed_json_4xx": true, "malformed_json_status": 400, "cancel_32k_release_s": 13.15, "cancel_32k_cancelled": "prefill", "cancel_100k_release_s": 6.02, "cancel_100k_cancelled": "prefill", "bad_lines": 0, "kind": "preflight_done", "t": 51.1, "wall": "22:31:11"}
{"kind": "omni_standard_start", "t": 51.1, "wall": "22:31:11"}
{"rc": 0, "s": 31.6, "kind": "omni_standard_done", "t": 82.7, "wall": "22:31:42"}
{"kind": "full_eval_start", "t": 82.7, "wall": "22:31:42"}
{"rc": 0, "s": 278.5, "kind": "full_eval_done", "t": 361.2, "wall": "22:36:21"}
{"kind": "M1_start", "t": 361.2, "wall": "22:36:21"}
{"ok": 20, "n": 20, "fails": [], "kind": "M1_done", "t": 368.3, "wall": "22:36:28"}
{"kind": "M3_start", "t": 368.3, "wall": "22:36:28"}
{"ok": 13, "n": 13, "fails": [], "kind": "M3_done", "t": 374.3, "wall": "22:36:34"}
{"kind": "M6_start", "t": 374.3, "wall": "22:36:34"}
{"rc": 0, "summary": "mock loop fallback: 7/7 pass", "kind": "M6_done", "t": 379.5, "wall": "22:36:39"}
{"kind": "M245_start", "t": 379.5, "wall": "22:36:39"}
{"rows": [["auto|low", "tool_calls", 1, true, false], ["auto|high", "tool_calls", 1, true, false], ["required|low", "tool_calls", 1, true, false], ["required|high", "tool_calls", 1, true, false], ["function|low", "tool_calls", 1, true, false], ["function|high", "tool_calls", 1, true, false], ["none|low", "stop", 0, true, false], ["none|high", "stop", 0, false, true], ["budget0|tools=True", "tool_calls", 1, true, false], ["budget0|tools=False", "stop", 0, false, true], ["budget1024|tools=True", "tool_calls", 1, true, false], ["budget1024|tools=False", "stop", 0, false, true]], "kind": "M4_done", "t": 436.3, "wall": "22:37:36"}
{"turns": [[24328, 0, 2, true], [24899, 22528, 2, true], [25342, 24576, 2, true], [32913, 22528, 2, true], [33704, 22528, 2, true], [34591, 24576, 2, true], [38653, 32768, 0, true], [39510, 32768, 2, true], [40403, 32768, 0, true], [40974, 32768, 2, true]], "kind": "M5_done", "t": 659.8, "wall": "22:41:19"}
{"reasoning_tokens_by_effort": {"none": [0, 0, 0, 0], "minimal": [347, 591, 631, 1288], "low": [344, 485, 602, 2048], "medium": [282, 618, 760, 2048], "high": [379, 707, 1050, 2048], "xhigh": [476, 606, 950, 2048], "max": [644, 842, 2048, 2048]}, "correct": {"none": 4, "minimal": 4, "low": 3, "medium": 3, "high": 3, "xhigh": 3, "max": 2}, "vision": [true, true], "kind": "M2_done", "t": 670.6, "wall": "22:41:30"}
{"minutes": 37.0, "kind": "main_load_start", "t": 670.6, "wall": "22:41:30"}
{"kind": "mark_revisit_A_fire", "t": 880.7, "wall": "22:45:00"}
{"kind": "burst1_fire", "t": 910.8, "wall": "22:45:30"}
{"px_active": 7, "px_wait": 0, "kind": "burst1_start", "t": 910.8, "wall": "22:45:30"}
{"status_by_prio": {"p2:200": 6, "p2:429": 10, "p0:200": 2}, "reject_wall_s": [0.004, 0.005, 0.006, 0.007, 0.007, 0.008, 0.01, 0.01, 0.013, 0.013], "p0_rejected": 0, "kind": "burst1_done", "t": 934.9, "wall": "22:45:55"}
{"kind": "mark_revisit_B_fire", "t": 970.8, "wall": "22:46:30"}
{"kind": "needle_fire", "t": 1090.9, "wall": "22:48:30"}
{"reason": "token budget / long-context cap", "kind": "needle_skipped", "t": 1331.0, "wall": "22:52:31"}
{"kind": "cancel100k_20_fire", "t": 1631.1, "wall": "22:57:31"}
{"after": 20.0, "cancelled": "prefill", "status": 200, "wall": "22:59:07", "eng_conn_at_cancel": 6, "bad_lines": 0, "kind": "cancel100k_done", "t": 1727.8}
{"kind": "cancel100k_40_fire", "t": 1810.7, "wall": "23:00:30"}
{"after": 40.0, "cancelled": "prefill", "status": 200, "wall": "23:01:25", "eng_conn_at_cancel": 7, "bad_lines": 0, "kind": "cancel100k_done", "t": 1865.4}
{"kind": "revisit_A_fire", "t": 2110.8, "wall": "23:05:30"}
{"session": "sess0_30k", "idle_s": 1204, "prompt": 46908, "cached": 36864, "ttft": 27.2, "disk_reads": [[2129.2, 36864]], "kind": "revisit_done", "t": 2182.2, "wall": "23:06:42"}
{"kind": "burst2_fire", "t": 2230.9, "wall": "23:07:31"}
{"px_active": 4, "px_wait": 0, "kind": "burst2_start", "t": 2230.9, "wall": "23:07:31"}
{"status_by_prio": {"p0:200": 6, "p1:200": 4, "p1:429": 2, "p2:429": 6}, "reject_wall_s": [0.005, 0.005, 0.006, 0.007, 0.008, 0.008, 0.009, 0.01], "p0_rejected": 0, "kind": "burst2_done", "t": 2233.3, "wall": "23:07:33"}
{"kind": "revisit_B_fire", "t": 2590.6, "wall": "23:13:30"}
{"session": "sess1_50k", "idle_s": 1561, "prompt": 75324, "cached": 61440, "ttft": 9.39, "disk_reads": [[2590.8, 61440], [2611.0, 24576]], "kind": "revisit_done", "t": 2622.1, "wall": "23:14:02"}
{"kind": "main_load_stop_admit", "t": 2890.8, "wall": "23:18:30"}
{"kind": "main_load_done", "t": 2914.5, "wall": "23:18:54"}
{"close_wait_8888_8889": 0, "probes": [0.099, 0.084, 0.09, 0.085, 0.086], "cutin_short_ttft": 0.825, "n1_mem": 3.42974853515625, "n1_swap": 2077.30859375, "n2_mem": 3.5468101501464844, "n2_swap": 270.3984375, "imprint_files": 7410, "kind": "final_checks", "t": 2962.4, "wall": "23:19:42"}
{"elapsed_min": 49.4, "abort": [], "kind": "run_done", "t": 2962.4, "wall": "23:19:42"}

```
### 1214
```
{"n1_mib": 1425.5, "n2_mib": 932.8, "kind": "swap_baseline", "t": 1.1, "wall": "11:49:16"}
{"kind": "preflight_start", "t": 3.1, "wall": "11:49:17"}
{"int_effort_400": true, "xhigh_200": true, "xhigh_engine": {"prompt": 40, "cached": 0, "thinking": true, "effort": "xhigh", "tokens": 15, "finish": "stop"}, "over_context_4xx": true, "over_context_status": 400, "malformed_json_4xx": true, "malformed_json_status": 400, "cancel_32k_release_s": 13.01, "cancel_32k_cancelled": "prefill", "cancel_100k_release_s": 5.86, "cancel_100k_cancelled": "prefill", "bad_lines": 0, "kind": "preflight_done", "t": 50.7, "wall": "11:50:05"}
{"kind": "omni_standard_start", "t": 50.7, "wall": "11:50:05"}
{"rc": 0, "s": 37.9, "kind": "omni_standard_done", "t": 88.6, "wall": "11:50:43"}
{"kind": "full_eval_start", "t": 88.6, "wall": "11:50:43"}
{"rc": 0, "s": 318.1, "kind": "full_eval_done", "t": 406.8, "wall": "11:56:01"}
{"kind": "M1_start", "t": 406.8, "wall": "11:56:01"}
{"ok": 20, "n": 20, "fails": [], "kind": "M1_done", "t": 415.2, "wall": "11:56:10"}
{"kind": "M3_start", "t": 415.2, "wall": "11:56:10"}
{"ok": 13, "n": 13, "fails": [], "kind": "M3_done", "t": 419.0, "wall": "11:56:13"}
{"kind": "M6_start", "t": 419.0, "wall": "11:56:13"}
{"rc": 0, "summary": "mock loop fallback: 7/7 pass", "kind": "M6_done", "t": 424.2, "wall": "11:56:19"}
{"kind": "M245_start", "t": 424.2, "wall": "11:56:19"}
{"rows": [["auto|low", "tool_calls", 1, true, false], ["auto|high", "tool_calls", 1, true, false], ["required|low", "tool_calls", 1, true, false], ["required|high", "tool_calls", 2, true, false], ["function|low", "tool_calls", 1, true, false], ["function|high", "tool_calls", 2, true, false], ["none|low", "stop", 0, false, true], ["none|high", "stop", 0, false, true], ["budget0|tools=True", "tool_calls", 1, true, false], ["budget0|tools=False", "stop", 0, false, true], ["budget1024|tools=True", "tool_calls", 1, true, false], ["budget1024|tools=False", "stop", 0, false, true]], "kind": "M4_done", "t": 478.5, "wall": "11:57:13"}
{"reasoning_tokens_by_effort": {"none": [0, 0, 0, 0], "minimal": [194, 466, 486, 900], "low": [243, 400, 988, 1515], "medium": [323, 488, 589, 1184], "high": [316, 620, 755, 2048], "xhigh": [311, 493, 712, 1835], "max": [523, 582, 1071, 2048]}, "correct": {"none": 3, "minimal": 4, "low": 4, "medium": 4, "high": 3, "xhigh": 3, "max": 3}, "vision": [true, true], "kind": "M2_done", "t": 707.9, "wall": "12:01:02"}
{"turns": [[24446, 0, 2, true], [24968, 22528, 2, true], [25418, 24576, 2, true], [25869, 22528, 2, true], [32114, 24576, 4, true], [33494, 24576, 2, true], [41146, 24576, 2, true], [41935, 24576, 2, true], [50869, 30720, 2, true], [57751, 32768, 2, true]], "kind": "M5_done", "t": 736.7, "wall": "12:01:31"}
{"minutes": 37.0, "kind": "main_load_start", "t": 736.7, "wall": "12:01:31"}
{"kind": "mark_revisit_A_fire", "t": 946.8, "wall": "12:05:01"}
{"kind": "burst1_fire", "t": 976.9, "wall": "12:05:31"}
{"px_active": 7, "px_wait": 0, "kind": "burst1_start", "t": 976.9, "wall": "12:05:31"}
{"status_by_prio": {"p2:200": 6, "p2:429": 10, "p0:200": 2}, "reject_wall_s": [0.006, 0.008, 0.008, 0.008, 0.009, 0.009, 0.009, 0.01, 0.01, 0.011], "p0_rejected": 0, "kind": "burst1_done", "t": 996.4, "wall": "12:05:51"}
{"kind": "mark_revisit_B_fire", "t": 1036.9, "wall": "12:06:31"}
{"kind": "needle_fire", "t": 1156.9, "wall": "12:08:31"}
{"est_tokens": 216132, "long_inflight": 2, "kind": "needle_start", "t": 1156.9, "wall": "12:08:31"}
{"found": true, "ttft": 156.099, "prompt_tokens": 252336, "min_n1_mem": 4.13604736328125, "min_n2_mem": 4.530071258544922, "kind": "needle_done", "t": 1316.2, "wall": "12:11:11"}
{"kind": "cancel100k_20_fire", "t": 1696.7, "wall": "12:17:31"}
{"after": 20.0, "cancelled": "prefill", "status": 200, "wall": "12:18:54", "eng_conn_at_cancel": 7, "bad_lines": 0, "kind": "cancel100k_done", "t": 1779.9}
{"kind": "cancel100k_40_fire", "t": 1876.8, "wall": "12:20:31"}
{"after": 40.0, "cancelled": "prefill", "status": 200, "wall": "12:22:02", "eng_conn_at_cancel": 7, "bad_lines": 0, "kind": "cancel100k_done", "t": 1967.6}
{"kind": "revisit_A_fire", "t": 2177.0, "wall": "12:25:31"}
{"session": "sess0_30k", "idle_s": 1086, "prompt": 51290, "cached": 36864, "ttft": 11.459, "disk_reads": [[2178.1, 36864]], "kind": "revisit_done", "t": 2217.4, "wall": "12:26:12"}
{"kind": "burst2_fire", "t": 2297.1, "wall": "12:27:31"}
{"px_active": 7, "px_wait": 0, "kind": "burst2_start", "t": 2297.1, "wall": "12:27:31"}
{"status_by_prio": {"p0:200": 6, "p1:200": 2, "p1:429": 4, "p2:429": 6}, "reject_wall_s": [0.018, 0.018, 0.018, 0.019, 0.019, 0.019, 0.02, 0.02, 0.02, 0.021], "p0_rejected": 0, "kind": "burst2_done", "t": 2304.5, "wall": "12:27:39"}
{"kind": "revisit_B_fire", "t": 2656.7, "wall": "12:33:31"}
{"kind": "main_load_stop_admit", "t": 2956.9, "wall": "12:38:31"}
{"session": "sess1_50k", "idle_s": 1478, "prompt": 75504, "cached": 61440, "ttft": 27.909, "disk_reads": [[2675.9, 61440], [2751.1, 24576]], "kind": "revisit_done", "t": 3003.7, "wall": "12:39:18"}
{"kind": "main_load_done", "t": 3096.6, "wall": "12:40:51"}
{"close_wait_8888_8889": 0, "probes": [0.094, 0.084, 0.086, 0.086, 0.088], "cutin_short_ttft": 0.813, "n1_mem": 4.071399688720703, "n1_swap": 1421.6328125, "n2_mem": 4.183269500732422, "n2_swap": 932.80859375, "imprint_files": 7212, "kind": "final_checks", "t": 3145.0, "wall": "12:41:39"}
{"elapsed_min": 52.4, "abort": [], "kind": "run_done", "t": 3145.0, "wall": "12:41:39"}

```

## 6. Decode gate JSON (summary, checks, sweep rows)
### 1017
```json
{"summary": {"sweep_prompts_clean": 9, "sweep_greedy_tps": 87.7, "sweep_mtp_accept": 0.7309, "sweep_greedy_min": 78.58, "sweep_greedy_max": 95.33, "c2_agg": 113.46, "c2_streams_ok": true, "c4_agg": 147.46, "c4_streams_ok": true, "c8_agg": 158.56, "c8_streams_ok": true}, "checks": {"sweep_greedy_tps": {"value": 87.7, "need": 83.695, "baseline": 88.1, "ok": true}, "sweep_mtp_accept": {"value": 0.7309, "need": 0.6944, "baseline": 0.7309, "ok": true}, "c2_agg": {"value": 113.46, "need": 111.454, "baseline": 117.32, "ok": true}, "c4_agg": {"value": 147.46, "need": 136.2585, "baseline": 143.43, "ok": true}, "c8_agg": {"value": 158.56, "need": 149.207, "baseline": 157.06, "ok": true}}, "verdict": "pass", "sweep": [{"prompt": 0, "rep": 0, "tps": 89.8256138221418, "accepted": 279, "drafted": 377, "sha": "da1be55357e4", "clk": [2385, 2483], "external": 0}, {"prompt": 1, "rep": 0, "tps": 90.7855096566316, "accepted": 284, "drafted": 373, "sha": "a23a55be3770", "clk": [2483, 2476], "external": 0}, {"prompt": 2, "rep": 0, "tps": 84.44349818731118, "accepted": 268, "drafted": 381, "sha": "01c7bfbd078d", "clk": [2476, 2476], "external": 0}, {"prompt": 3, "rep": 0, "tps": 86.43150430516407, "accepted": 274, "drafted": 380, "sha": "9d9ab0811119", "clk": [2476, 2424], "external": 0}, {"prompt": 4, "rep": 0, "tps": 89.0623952917341, "accepted": 277, "drafted": 379, "sha": "635b97b1df78", "clk": [2470, 2424], "external": 0}, {"prompt": 5, "rep": 0, "tps": 95.34635509108587, "accepted": 287, "drafted": 358, "sha": "819d0820362a", "clk": [2424, 2424], "external": 0}, {"prompt": 6, "rep": 0, "tps": 83.53072902287785, "accepted": 270, "drafted": 397, "sha": "7e72d7079aa8", "clk": [2424, 2327], "external": 0}, {"prompt": 7, "rep": 0, "tps": 87.74555744311397, "accepted": 275, "drafted": 372, "sha": "04362bf4fa07", "clk": [2327, 2275], "external": 0}, {"prompt": 8, "rep": 0, "tps": 74.18700451532347, "accepted": 260, "drafted": 406, "sha": "067e98f62da1", "clk": [2275, 2470], "external": 0}, {"prompt": 0, "rep": 1, "tps": 90.38787560712093, "accepted": 279, "drafted": 377, "sha": "da1be55357e4", "clk": [2424, 2424], "external": 0}, {"prompt": 1, "rep": 1, "tps": 94.05954515883614, "accepted": 284, "drafted": 373, "sha": "a23a55be3770", "clk": [2424, 2379], "external": 0}, {"prompt": 2, "rep": 1, "tps": 84.49941213030917, "accepted": 268, "drafted": 381, "sha": "01c7bfbd078d", "clk": [2379, 2372], "external": 0}, {"prompt": 3, "rep": 1, "tps": 86.69334291299451, "accepted": 274, "drafted": 380, "sha": "9d9ab0811119", "clk": [2372, 2333], "external": 0}, {"prompt": 4, "rep": 1, "tps": 89.0663588515941, "accepted": 277, "drafted": 379, "sha": "635b97b1df78", "clk": [2333, 2327], "external": 0}, {"prompt": 5, "rep": 1, "tps": 94.94316406710037, "accepted": 287, "drafted": 358, "sha": "819d0820362a", "clk": [2327, 2327], "external": 0}, {"prompt": 6, "rep": 1, "tps": 81.29953641781658, "accepted": 270, "drafted": 398, "sha": "7e72d7079aa8", "clk": [2333, 2327], "external": 0}, {"prompt": 7, "rep": 1, "tps": 87.69935050992173, "accepted": 275, "drafted": 372, "sha": "04362bf4fa07", "clk": [2327, 2327], "external": 0}, {"prompt": 8, "rep": 1, "tps": 78.57650411241623, "accepted": 260, "drafted": 404, "sha": "067e98f62da1", "clk": [2327, 2476], "external": 0}, {"prompt": 0, "rep": 2, "tps": 90.41108333503487, "accepted": 279, "drafted": 377, "sha": "da1be55357e4", "clk": [2424, 2379], "external": 0}, {"prompt": 1, "rep": 2, "tps": 94.09785114859835, "accepted": 284, "drafted": 373, "sha": "a23a55be3770", "clk": [2379, 2379], "external": 0}, {"prompt": 2, "rep": 2, "tps": 84.527223163021, "accepted": 268, "drafted": 381, "sha": "01c7bfbd078d", "clk": [2372, 2372], "external": 0}, {"prompt": 3, "rep": 2, "tps": 86.57763336610448, "accepted": 274, "drafted": 380, "sha": "9d9ab0811119", "clk": [2372, 2372], "external": 0}, {"prompt": 4, "rep": 2, "tps": 85.84775620840325, "accepted": 276, "drafted": 384, "sha": "635b97b1df78", "clk": [2372, 2379], "external": 0}, {"prompt": 5, "rep": 2, "tps": 95.33480766514197, "accepted": 287, "drafted": 358, "sha": "819d0820362a", "clk": [2379, 2379], "external": 0}, {"prompt": 6, "rep": 2, "tps": 83.5800301032966, "accepted": 270, "drafted": 397, "sha": "7e72d7079aa8", "clk": [2379, 2379], "external": 0}, {"prompt": 7, "rep": 2, "tps": 87.48041736010848, "accepted": 275, "drafted": 372, "sha": "04362bf4fa07", "clk": [2379, 2372], "external": 0}, {"prompt": 8, "rep": 2, "tps": 78.5854746375448, "accepted": 260, "drafted": 404, "sha": "067e98f62da1", "clk": [2372, 2372], "external": 0}]}
```
### 1214
```json
{"summary": {"sweep_prompts_clean": 9, "sweep_greedy_tps": 89.36, "sweep_mtp_accept": 0.7373, "sweep_greedy_min": 82.37, "sweep_greedy_max": 97.39, "c2_agg": 121.06, "c2_streams_ok": true, "c4_agg": 146.16, "c4_streams_ok": true, "c8_agg": 156.59, "c8_streams_ok": true}, "checks": {"sweep_greedy_tps": {"value": 89.36, "need": 83.695, "baseline": 88.1, "ok": true}, "sweep_mtp_accept": {"value": 0.7373, "need": 0.6944, "baseline": 0.7309, "ok": true}, "c2_agg": {"value": 121.06, "need": 111.454, "baseline": 117.32, "ok": true}, "c4_agg": {"value": 146.16, "need": 136.2585, "baseline": 143.43, "ok": true}, "c8_agg": {"value": 156.59, "need": 149.207, "baseline": 157.06, "ok": true}}, "verdict": "pass", "sweep": [{"prompt": 0, "rep": 0, "tps": 97.32230227913023, "accepted": 288, "drafted": 375, "sha": "0a1d251a727f", "clk": [2398, 2476], "external": 0}, {"prompt": 1, "rep": 0, "tps": 95.50193213163072, "accepted": 282, "drafted": 356, "sha": "8ccef85446a4", "clk": [2476, 2476], "external": 0}, {"prompt": 2, "rep": 0, "tps": 93.33450981604803, "accepted": 280, "drafted": 367, "sha": "36405acbfeb9", "clk": [2476, 2476], "external": 0}, {"prompt": 3, "rep": 0, "tps": 81.41051338545508, "accepted": 276, "drafted": 377, "sha": "c1515826291e", "clk": [2476, 2483], "external": 0}, {"prompt": 4, "rep": 0, "tps": 82.82208097097718, "accepted": 265, "drafted": 401, "sha": "f0ba8cd2c95a", "clk": [2483, 2476], "external": 0}, {"prompt": 5, "rep": 0, "tps": 91.61338407531571, "accepted": 278, "drafted": 355, "sha": "fd09a757e9e6", "clk": [2476, 2476], "external": 0}, {"prompt": 6, "rep": 0, "tps": 87.22188930244486, "accepted": 274, "drafted": 390, "sha": "80ef08447dd5", "clk": [2476, 2476], "external": 0}, {"prompt": 7, "rep": 0, "tps": 82.70268180193575, "accepted": 262, "drafted": 366, "sha": "eed5c20b4c26", "clk": [2476, 2476], "external": 0}, {"prompt": 8, "rep": 0, "tps": 82.37453310913108, "accepted": 264, "drafted": 389, "sha": "f6dcc2ed15e8", "clk": [2476, 2476], "external": 0}, {"prompt": 0, "rep": 1, "tps": 97.38685414115818, "accepted": 288, "drafted": 374, "sha": "0a1d251a727f", "clk": [2476, 2457], "external": 0}, {"prompt": 1, "rep": 1, "tps": 83.79159510933724, "accepted": 282, "drafted": 363, "sha": "8ccef85446a4", "clk": [2457, 2476], "external": 0}, {"prompt": 2, "rep": 1, "tps": 93.18300605723651, "accepted": 280, "drafted": 366, "sha": "36405acbfeb9", "clk": [2476, 2476], "external": 0}, {"prompt": 3, "rep": 1, "tps": 89.36416167006284, "accepted": 275, "drafted": 373, "sha": "c1515826291e", "clk": [2476, 2476], "external": 0}, {"prompt": 4, "rep": 1, "tps": 82.23669540537279, "accepted": 265, "drafted": 401, "sha": "f0ba8cd2c95a", "clk": [2476, 2424], "external": 0}, {"prompt": 5, "rep": 1, "tps": 91.09551180890195, "accepted": 278, "drafted": 355, "sha": "fd09a757e9e6", "clk": [2424, 2424], "external": 0}, {"prompt": 6, "rep": 1, "tps": 86.96434195501121, "accepted": 274, "drafted": 390, "sha": "80ef08447dd5", "clk": [2411, 2424], "external": 0}, {"prompt": 7, "rep": 1, "tps": 82.95091124108926, "accepted": 262, "drafted": 366, "sha": "eed5c20b4c26", "clk": [2424, 2327], "external": 0}, {"prompt": 8, "rep": 1, "tps": 71.63115626811768, "accepted": 265, "drafted": 394, "sha": "f6dcc2ed15e8", "clk": [2327, 2424], "external": 0}, {"prompt": 0, "rep": 2, "tps": 97.45757401123149, "accepted": 288, "drafted": 374, "sha": "0a1d251a727f", "clk": [2418, 2424], "external": 0}, {"prompt": 1, "rep": 2, "tps": 95.23033186442153, "accepted": 282, "drafted": 356, "sha": "8ccef85446a4", "clk": [2424, 2424], "external": 0}, {"prompt": 2, "rep": 2, "tps": 92.89720915317899, "accepted": 280, "drafted": 367, "sha": "36405acbfeb9", "clk": [2424, 2424], "external": 0}, {"prompt": 3, "rep": 2, "tps": 89.73422746351311, "accepted": 275, "drafted": 373, "sha": "c1515826291e", "clk": [2424, 2372], "external": 0}, {"prompt": 4, "rep": 2, "tps": 82.67381415161735, "accepted": 265, "drafted": 401, "sha": "f0ba8cd2c95a", "clk": [2372, 2424], "external": 0}, {"prompt": 5, "rep": 2, "tps": 91.71605642757525, "accepted": 278, "drafted": 355, "sha": "fd09a757e9e6", "clk": [2411, 2372], "external": 0}, {"prompt": 6, "rep": 2, "tps": 76.88969425621725, "accepted": 276, "drafted": 396, "sha": "80ef08447dd5", "clk": [2385, 2379], "external": 0}, {"prompt": 7, "rep": 2, "tps": 82.9668296559278, "accepted": 262, "drafted": 366, "sha": "eed5c20b4c26", "clk": [2379, 2327], "external": 0}, {"prompt": 8, "rep": 2, "tps": 82.66348664017809, "accepted": 264, "drafted": 389, "sha": "f6dcc2ed15e8", "clk": [2327, 2327], "external": 0}]}
```

## 7. OmniBench standard front (dimensions)
### 1017
```json
{"quality": {"math_gsm8k": {"passed": true, "ttft": 0.1906, "wall_s": 4.876}, "mmlu_moe": {"passed": true, "ttft": 0.2913, "wall_s": 0.3442}, "ifeval_rules": {"passed": true, "interconnect_count": 2, "ends_done": true}, "python_code": {"passed": true}}, "tool_eval": {"tool_choice_required": {"passed": true, "tool_called": true, "clean_token": true}, "tool_choice_auto_plain": {"passed": true}}, "prefill": {"prefill_8k_cold": {"prompt_tokens": 5876, "prefill_s": 2.670708727, "tok_s": 2200.2}, "prefill_8k_cached": {"cached_tokens": 4096, "ttft_s": 0.8926}, "vision_scratch_arena": {"turn1_ttft": 0.6993, "turn2_ttft": 0.4435, "turn2_cached": 0}}, "decode": {"decode_greedy": {"tokens_per_second": 89.97683189844417, "mtp_acceptance": 0.7401}, "decode_sampling": {"tokens_per_second": 72.18676519388612}}, "concurrency": {"concurrency_c1": {"wall_s": 1.74, "total_tokens": 128, "aggregate_tok_s": 73.37}, "concurrency_c2": {"wall_s": 2.5, "total_tokens": 256, "aggregate_tok_s": 102.37}, "concurrency_c4": {"wall_s": 3.88, "total_tokens": 512, "aggregate_tok_s": 131.94}, "cut_in_32k": {"short_ttft_s": 0.7135, "passed": true}}, "fault_and_storage": {"cuda_graph_stability": {"engine_healthy": true}, "nvme_cold_storage": {"imprint_active": false, "snapshot_files": 0, "total_mb": 0.0}}}
```
### 1214
```json
{"quality": {"math_gsm8k": {"passed": true, "ttft": 0.1853, "wall_s": 4.5114}, "mmlu_moe": {"passed": true, "ttft": 0.2754, "wall_s": 0.3258}, "ifeval_rules": {"passed": true, "interconnect_count": 2, "ends_done": true}, "python_code": {"passed": true}}, "tool_eval": {"tool_choice_required": {"passed": true, "tool_called": true, "clean_token": true}, "tool_choice_auto_plain": {"passed": true}}, "prefill": {"prefill_8k_cold": {"prompt_tokens": 5876, "prefill_s": 2.552024385, "tok_s": 2302.5}, "prefill_8k_cached": {"cached_tokens": 4096, "ttft_s": 1.6685}, "vision_scratch_arena": {"turn1_ttft": 0.3975, "turn2_ttft": 0.4284, "turn2_cached": 0}}, "decode": {"decode_greedy": {"tokens_per_second": 92.82016639454872, "mtp_acceptance": 0.7639}, "decode_sampling": {"tokens_per_second": 63.88043068879357}}, "concurrency": {"concurrency_c1": {"wall_s": 1.67, "total_tokens": 128, "aggregate_tok_s": 76.87}, "concurrency_c2": {"wall_s": 2.46, "total_tokens": 256, "aggregate_tok_s": 104.17}, "concurrency_c4": {"wall_s": 3.15, "total_tokens": 512, "aggregate_tok_s": 162.42}, "cut_in_32k": {"short_ttft_s": 1.4577, "passed": true}}, "fault_and_storage": {"cuda_graph_stability": {"engine_healthy": true}, "nvme_cold_storage": {"imprint_active": false, "snapshot_files": 0, "total_mb": 0.0}}}
```

## 8. full_eval.log (30-question bank, Part B/C/D printout)
### 1017
```
============================================================
 Running Full Question Bank + Stress Test: omniscenario_20261205_2231
============================================================

=== PART A: 25-Item Question Bank (5 Domains) ===
  [Math][math_1_mod] pass=False | 94.9 tok/s | ans='8 ≡ 2 mod 4 ✅\n\nSo \\(x = 58\\).\n\n---\n\n**Step 3 – Final answer:**\n\n\\[\n\\boxed{58}\n\\]'
  [Math][math_2_comb] pass=True | 101.4 tok/s | ans='---\n\n### Step 5 – Conclusion\nThere are \\(126\\) such integers.\n\n\\[\n\\boxed{126}\n\\]'
  [Math][math_3_prob] pass=True | 99.3 tok/s | ans='---\n\n### Step 8 – Conclusion\nThe number of outcomes is \\(27\\).\n\n\\[\n\\boxed{27}\n\\]'
  [Math][math_4_alg] pass=True | 102.8 tok/s | ans='\\]\n\n---\n\n### Step 3: Conclusion\n\nThe exact integer value is:\n\n\\[\n\\boxed{527}\n\\]'
  [Math][math_5_seq] pass=True | 116.1 tok/s | ans='\\( a_6 = 3(122) - 1 = 366 - 1 = 365 \\)\n\n---\n\n**Final answer:**\n\\[\n\\boxed{365}\n\\]'
  [MMLU-Pro][mmlu_1_arch] pass=True (picked='B', expected='B') | raw='B'
  [MMLU-Pro][mmlu_2_algo] pass=True (picked='A', expected='A') | raw='A'
  [MMLU-Pro][mmlu_3_chem] pass=True (picked='C', expected='C') | raw='C'
  [MMLU-Pro][mmlu_4_phys] pass=True (picked='A', expected='A') | raw='A'
  [MMLU-Pro][mmlu_5_net] pass=True (picked='B', expected='B') | raw='B'
  [MMLU-Pro][mmlu_6_calc_circuit] pass=False (picked='C', expected='B') | raw='C'
  [MMLU-Pro][mmlu_7_calc_thermo] pass=True (picked='B', expected='B') | raw='B'
  [MMLU-Pro][mmlu_8_calc_cache] pass=True (picked='B', expected='B') | raw='B'
  [MMLU-Pro][mmlu_9_calc_prob] pass=True (picked='B', expected='B') | raw='B'
  [MMLU-Pro][mmlu_10_calc_linalg] pass=True (picked='B', expected='B') | raw='B'
  [Code][code_1_dijkstra] pass=True | 118.2 tok/s | err=''
  [Code][code_2_merge_intervals] pass=True | 110.2 tok/s | err=''
  [Code][code_3_edit_distance] pass=True | 103.9 tok/s | err=''
  [Code][code_4_eval_rpn] pass=True | 116.3 tok/s | err=''
  [Code][code_5_lis] pass=True | 114.1 tok/s | err=''
  [IFEval][ifeval_1_json_no_fence] pass=True | preview='{"cluster":"roce","nodes":[148,149],"roce_gbps":185}'
  [IFEval][ifeval_2_exact_bullets] pass=True | preview='- RDMA enables direct memory-to-memory data transfers between nodes, bypassing t'
  [IFEval][ifeval_3_forbidden_letter] pass=True | preview='A laptop can run programs and do math quickly.'
  [IFEval][ifeval_4_csv_strict] pass=True | preview='rank,ip,role\n1,10.0.0.1,admin\n2,10.0.0.2,user\n3,10.0.0.3,guest'
  [IFEval][ifeval_5_end_phrase] pass=True | preview="KV cache quantization compresses the stored key and value tensors from a model's"
  [Agent/Vision][tool_1_governor] pass=True | tool_calls=[{'name': 'set_gpu_clock_governor', 'arguments': '{"node_ip":"192.168.10.148","min_clk_mhz":1800,"max_clk_mhz":2500,"zone_hi_c":84}'}]
  [Agent/Vision][tool_2_roce] pass=True | tool_calls=[{'name': 'query_roce_counters', 'arguments': '{"interface":"rocep1s0f0","gid_index":3}'}]
  [Agent/Vision][tool_3_followup] pass=True | ans='Here are the RoCEv2 RDMA counters for **rocep1s0f0**, GID index **3**:\n\n| Counte'
  [Agent/Vision][vision_4_quadrants] pass=True | TTFT=5.23s | log=[tensorfold] done chatcmpl-e5924a78aba88f99d43782553eb30179 prompt=11225 cached=0 thinking=False effort=none tokens=52 sha=aa0820839631 finish=stop rounds=9 accepted=43/43
  [Agent/Vision][vision_5_cache_resume] pass=True (cached_hit=True) | TTFT=0.7378s | log=[tensorfold] done chatcmpl-26ad525791da796565104571560a909f prompt=11300 cached=10240 thinking=False effort=none tokens=29 sha=5a10bc4cd836 finish=stop rounds=7 accepted=22/26
  ==> Question Bank Overall: 28/30 (93.3%)

=== PART B: Single-Stream Decode, Cold Prefill & Cut-In ===
  [temp_0.30][code] 91.37 tok/s | accept: 0.770 | tpr: 3.80
  [temp_0.30][prose] 63.38 tok/s | accept: 0.622 | tpr: 2.18
  [temp_0.30][structured] 106.72 tok/s | accept: 0.851 | tpr: 5.12
  [temp_0.0][code] 86.37 tok/s | accept: 0.740 | tpr: 3.69
  [temp_0.0][prose] 70.22 tok/s | accept: 0.658 | tpr: 2.48
  [temp_0.0][structured] 108.88 tok/s | accept: 0.848 | tpr: 5.05
  [Cold Prefill 8k] tokens=15148 | prefill_s=7.12s | tok/s=2127.1
  [Cold Prefill 32k] tokens=61308 | prefill_s=27.73s | tok/s=2211.2
  [Cut-In] Long 32K TTFT=28.8699s | Short Prompt TTFT (+1.0s behind)=0.9177s

=== PART C: Concurrency Scaling (C1 / C2 / C4 / C6) & Port 8889 Tiered 429 Stress Test ===
  [Concurrency C1 via :8889] Wall=4.35s | Aggregate=88.37 tok/s | Per-stream mean=91.73 tok/s
  [Concurrency C2 via :8889] Wall=8.49s | Aggregate=90.51 tok/s | Per-stream mean=55.64 tok/s
  [Concurrency C4 via :8889] Wall=12.95s | Aggregate=118.64 tok/s | Per-stream mean=39.64 tok/s
  [Concurrency C6 via :8889] Wall=17.23s | Aggregate=133.69 tok/s | Per-stream mean=29.2 tok/s
  [Stress Test C14 Burst via :8889] Sending 16 concurrent requests (6 active + 8 queued + 2 immediate 429)...
    -> Status counts: {200: 16}
    -> Immediate 429 (queue_full, >8th req): []
    -> Tiered timeout 429 (escaped standby queue): []
    -> Completed 200 OK: [('worker_0', 18.1316), ('worker_1', 18.1055), ('worker_10', 9.7807), ('worker_11', 9.6711), ('worker_12', 13.5421), ('worker_13', 13.1543), ('worker_14', 17.211), ('worker_15', 17.3968), ('worker_2', 17.1588), ('worker_3', 16.7951), ('worker_4', 16.2649), ('worker_5', 17.158), ('worker_6', 3.0361), ('worker_7', 3.3648), ('worker_8', 6.3922), ('worker_9', 6.0816)]
  [Stress Test C8 Heavy Stall via :8889] 4 long active requests (900 tokens) + 4 standby queue waiters (testing tiered timeout dropout)...
    -> Heavy Stall Status counts: {200: 8}
    -> Tiered timeout 429 dropouts: []

============================================================
 PART D: Multi-Agent Concurrency & Advanced Cache-Hit Benchmark
============================================================
Generated synthetic shared codebase: 105000 chars (~30000 tokens)

  [D1: 4-Subagent Simultaneous Project Review (Burst Delay-Hit Scenario)]
    -> Wall-clock total: 12.89s | Aggregate throughput: 79.45 tok/s
    -> Leader (Worker 0) TTFT: 1.05s | Follower Mean TTFT: 2.93s
    -> Delay-Hit Penalty Gap: +1.88s
       worker_0: TTFT=1.05s, wall=12.87s, out_tok=256, cached=26624
       worker_1: TTFT=3.86s, wall=12.70s, out_tok=256, cached=26624
       worker_2: TTFT=2.01s, wall=10.03s, out_tok=256, cached=26624
       worker_3: TTFT=2.93s, wall=12.09s, out_tok=256, cached=26624

  [D2: Staggered In-Flight Arrival (Prefill Pipeline Overlap)]
    -> Staggered batch wall-clock: 12.57s
       worker_0 (offset +0s): TTFT=1.00s, wall=2.70s, cached=26624
       worker_1 (offset +3s): TTFT=0.94s, wall=2.74s, cached=26624
       worker_2 (offset +6s): TTFT=1.14s, wall=3.04s, cached=26624
       worker_3 (offset +10s): TTFT=0.93s, wall=2.55s, cached=26624

  [D3: 6-Turn Deep Autonomous Agent Tool Loop (Cache Growth & Retention)]
    -> Turn 1: prompt_tok=220, cached_tok=0 (0.0%), TTFT=0.332s, out_speed=74.1 tok/s
    -> Turn 2: prompt_tok=584, cached_tok=0 (0.0%), TTFT=0.509s, out_speed=67.8 tok/s
    -> Turn 3: prompt_tok=1013, cached_tok=0 (0.0%), TTFT=0.693s, out_speed=63.5 tok/s
    -> Turn 4: prompt_tok=1503, cached_tok=0 (0.0%), TTFT=0.887s, out_speed=63.0 tok/s
    -> Turn 5: prompt_tok=2055, cached_tok=0 (0.0%), TTFT=1.173s, out_speed=68.8 tok/s
    -> Turn 6: prompt_tok=2669, cached_tok=2048 (76.7%), TTFT=0.559s, out_speed=69.6 tok/s

  [D4: Mixed Workload Priority Slicing (2 Background + 2 Foreground Interactive)]
    -> Mixed workload total wall: 6.75s
       bg_worker_1 (low, delay=0.0s): TTFT=1.01s, wall=5.10s, sc=200
       bg_worker_2 (low, delay=0.2s): TTFT=2.11s, wall=4.79s, sc=200
       fg_user_1 (high, delay=1.5s): TTFT=3.71s, wall=5.23s, sc=200
       fg_user_2 (high, delay=2.5s): TTFT=2.83s, wall=4.17s, sc=200

=== Saved full evaluation to /home/joseyarashio/dgx-spark-tp2-recipes/benchmarks/results/full_eval_omniscenario_20261205_2231.json ===

```
### 1214
```
============================================================
 Running Full Question Bank + Stress Test: omniscenario_20261215_1150
============================================================

=== PART A: 25-Item Question Bank (5 Domains) ===
  [Math][math_1_mod] pass=False | 113.4 tok/s | ans='tep 5: Add them\n\\(49 + 9 = 58\\).\n\nSo remainder is \\(58\\).\n\n---\n\n\\[\n\\boxed{58}\n\\]'
  [Math][math_2_comb] pass=True | 93.0 tok/s | ans='y increasing 5-digit number.\n\nThus the count is \\(126\\).\n\n---\n\n\\[\n\\boxed{126}\n\\]'
  [Math][math_3_prob] pass=True | 106.4 tok/s | ans='18 = 27\n\\]\n\nSo there are 27 outcomes where the sum is 11.\n\n---\n\n\\[\n\\boxed{27}\n\\]'
  [Math][math_4_alg] pass=True | 115.4 tok/s | ans='{x^4}\n\\]\nThus:\n\\[\nx^4 + \\frac{1}{x^4} = 529 - 2 = 527\n\\]\n\n---\n\n\\[\n\\boxed{527}\n\\]'
  [Math][math_5_seq] pass=True | 128.0 tok/s | ans='- 1 = 3(122) - 1 = 366 - 1 = 365\n\\]\n\n---\n\nThe exact value is:\n\n\\[\n\\boxed{365}\n\\]'
  [MMLU-Pro][mmlu_1_arch] pass=True (picked='B', expected='B') | raw='B'
  [MMLU-Pro][mmlu_2_algo] pass=True (picked='A', expected='A') | raw='A'
  [MMLU-Pro][mmlu_3_chem] pass=True (picked='C', expected='C') | raw='C'
  [MMLU-Pro][mmlu_4_phys] pass=True (picked='A', expected='A') | raw='A'
  [MMLU-Pro][mmlu_5_net] pass=True (picked='B', expected='B') | raw='B'
  [MMLU-Pro][mmlu_6_calc_circuit] pass=False (picked='C', expected='B') | raw='C'
  [MMLU-Pro][mmlu_7_calc_thermo] pass=True (picked='B', expected='B') | raw='B'
  [MMLU-Pro][mmlu_8_calc_cache] pass=True (picked='B', expected='B') | raw='B'
  [MMLU-Pro][mmlu_9_calc_prob] pass=True (picked='B', expected='B') | raw='B'
  [MMLU-Pro][mmlu_10_calc_linalg] pass=True (picked='B', expected='B') | raw='B'
  [Code][code_1_dijkstra] pass=True | 122.0 tok/s | err=''
  [Code][code_2_merge_intervals] pass=True | 117.7 tok/s | err=''
  [Code][code_3_edit_distance] pass=True | 116.1 tok/s | err=''
  [Code][code_4_eval_rpn] pass=True | 120.6 tok/s | err=''
  [Code][code_5_lis] pass=True | 110.8 tok/s | err=''
  [IFEval][ifeval_1_json_no_fence] pass=True | preview='{"cluster":"roce","nodes":[148,149],"roce_gbps":185}'
  [IFEval][ifeval_2_exact_bullets] pass=True | preview='- RDMA bypasses the kernel and CPU, enabling direct memory-to-memory transfers t'
  [IFEval][ifeval_3_forbidden_letter] pass=True | preview='A laptop runs programs via a solid CPU chip.'
  [IFEval][ifeval_4_csv_strict] pass=True | preview='rank,ip,role\n1,192.168.1.10,gateway\n2,192.168.1.11,worker\n3,192.168.1.12,worker'
  [IFEval][ifeval_5_end_phrase] pass=True | preview='KV cache quantization compresses the stored key and value tensors from higher pr'
  [Agent/Vision][tool_1_governor] pass=True | tool_calls=[{'name': 'set_gpu_clock_governor', 'arguments': '{"node_ip":"192.168.10.148","min_clk_mhz":1800,"max_clk_mhz":2500,"zone_hi_c":84}'}]
  [Agent/Vision][tool_2_roce] pass=True | tool_calls=[{'name': 'query_roce_counters', 'arguments': '{"interface":"rocep1s0f0","gid_index":3}'}]
  [Agent/Vision][tool_3_followup] pass=True | ans='Here are the RoCEv2 RDMA counters for **rocep1s0f0** (GID index 3):\n\n| Counter |'
  [Agent/Vision][vision_4_quadrants] pass=True | TTFT=5.5799s | log=[tensorfold] done chatcmpl-2e5338e29cdb37e469656e0bd5e441f9 prompt=11225 cached=0 thinking=False effort=none tokens=42 sha=abdd9126e9bf finish=stop rounds=9 accepted=33/39
  [Agent/Vision][vision_5_cache_resume] pass=True (cached_hit=True) | TTFT=0.7074s | log=[tensorfold] done chatcmpl-214f750d2c9e54e7d4bc8cf597ea28ed prompt=11290 cached=10240 thinking=False effort=none tokens=32 sha=42c1289958b7 finish=stop rounds=10 accepted=22/36
  ==> Question Bank Overall: 28/30 (93.3%)

=== PART B: Single-Stream Decode, Cold Prefill & Cut-In ===
  [temp_0.30][code] 90.80 tok/s | accept: 0.745 | tpr: 3.66
  [temp_0.30][prose] 73.84 tok/s | accept: 0.664 | tpr: 2.61
  [temp_0.30][structured] 105.17 tok/s | accept: 0.820 | tpr: 4.86
  [temp_0.0][code] 97.02 tok/s | accept: 0.770 | tpr: 4.04
  [temp_0.0][prose] 68.04 tok/s | accept: 0.638 | tpr: 2.26
  [temp_0.0][structured] 106.24 tok/s | accept: 0.809 | tpr: 4.86
  [Cold Prefill 8k] tokens=15148 | prefill_s=7.59s | tok/s=1996.9
  [Cold Prefill 32k] tokens=61308 | prefill_s=27.40s | tok/s=2237.4
  [Cut-In] Long 32K TTFT=29.4855s | Short Prompt TTFT (+1.0s behind)=0.928s

=== PART C: Concurrency Scaling (C1 / C2 / C4 / C6) & Port 8889 Tiered 429 Stress Test ===
  [Concurrency C1 via :8889] Wall=4.36s | Aggregate=88.03 tok/s | Per-stream mean=91.46 tok/s
  [Concurrency C2 via :8889] Wall=7.92s | Aggregate=97.02 tok/s | Per-stream mean=58.46 tok/s
  [Concurrency C4 via :8889] Wall=12.49s | Aggregate=122.95 tok/s | Per-stream mean=39.62 tok/s
  [Concurrency C6 via :8889] Wall=17.00s | Aggregate=135.5 tok/s | Per-stream mean=28.56 tok/s
  [Stress Test C14 Burst via :8889] Sending 16 concurrent requests (6 active + 8 queued + 2 immediate 429)...
    -> Status counts: {200: 16}
    -> Immediate 429 (queue_full, >8th req): []
    -> Tiered timeout 429 (escaped standby queue): []
    -> Completed 200 OK: [('worker_0', 17.9198), ('worker_1', 17.7244), ('worker_10', 10.1229), ('worker_11', 9.8013), ('worker_12', 13.5508), ('worker_13', 13.6223), ('worker_14', 17.1557), ('worker_15', 17.1352), ('worker_2', 17.8929), ('worker_3', 17.5826), ('worker_4', 16.7156), ('worker_5', 16.9742), ('worker_6', 3.223), ('worker_7', 3.6292), ('worker_8', 6.4254), ('worker_9', 6.483)]
  [Stress Test C8 Heavy Stall via :8889] 4 long active requests (900 tokens) + 4 standby queue waiters (testing tiered timeout dropout)...
    -> Heavy Stall Status counts: {200: 8}
    -> Tiered timeout 429 dropouts: []

============================================================
 PART D: Multi-Agent Concurrency & Advanced Cache-Hit Benchmark
============================================================
Generated synthetic shared codebase: 105000 chars (~30000 tokens)

  [D1: 4-Subagent Simultaneous Project Review (Burst Delay-Hit Scenario)]
    -> Wall-clock total: 24.27s | Aggregate throughput: 42.19 tok/s
    -> Leader (Worker 0) TTFT: 14.03s | Follower Mean TTFT: 15.82s
    -> Delay-Hit Penalty Gap: +1.79s
       worker_0: TTFT=14.03s, wall=24.17s, out_tok=256, cached=0
       worker_1: TTFT=14.95s, wall=23.64s, out_tok=256, cached=26624
       worker_2: TTFT=16.69s, wall=24.26s, out_tok=256, cached=26624
       worker_3: TTFT=15.82s, wall=23.64s, out_tok=256, cached=26624

  [D2: Staggered In-Flight Arrival (Prefill Pipeline Overlap)]
    -> Staggered batch wall-clock: 20.46s
       worker_0 (offset +0s): TTFT=14.24s, wall=16.49s, cached=0
       worker_1 (offset +3s): TTFT=10.19s, wall=13.12s, cached=26624
       worker_2 (offset +6s): TTFT=11.36s, wall=14.44s, cached=26624
       worker_3 (offset +10s): TTFT=8.23s, wall=10.34s, cached=26624

  [D3: 6-Turn Deep Autonomous Agent Tool Loop (Cache Growth & Retention)]
    -> Turn 1: prompt_tok=220, cached_tok=0 (0.0%), TTFT=0.322s, out_speed=73.6 tok/s
    -> Turn 2: prompt_tok=584, cached_tok=0 (0.0%), TTFT=0.505s, out_speed=67.4 tok/s
    -> Turn 3: prompt_tok=1013, cached_tok=0 (0.0%), TTFT=0.678s, out_speed=77.0 tok/s
    -> Turn 4: prompt_tok=1503, cached_tok=0 (0.0%), TTFT=0.858s, out_speed=70.8 tok/s
    -> Turn 5: prompt_tok=2055, cached_tok=0 (0.0%), TTFT=1.118s, out_speed=61.5 tok/s
    -> Turn 6: prompt_tok=2669, cached_tok=0 (0.0%), TTFT=1.504s, out_speed=78.5 tok/s

  [D4: Mixed Workload Priority Slicing (2 Background + 2 Foreground Interactive)]
    -> Mixed workload total wall: 30.39s
       bg_worker_1 (low, delay=0.0s): TTFT=14.30s, wall=29.25s, sc=200
       bg_worker_2 (low, delay=0.2s): TTFT=28.09s, wall=30.17s, sc=200
       fg_user_1 (high, delay=1.5s): TTFT=0.46s, wall=10.78s, sc=200
       fg_user_2 (high, delay=2.5s): TTFT=1.59s, wall=13.81s, sc=200

=== Saved full evaluation to /home/joseyarashio/dgx-spark-tp2-recipes/benchmarks/results/full_eval_omniscenario_20261215_1150.json ===

```

## 9. Supplementary probes, same day, same prompts (tokenmap, vision probe, 48-prompt loop test at T=0.30)
### 1017 tokenmap.txt
```
PASS init_yes   loop=False bad=False | 'Yes. `__init__` is the correct spelling for the initializer method in Python, with two leading and two trailing underscores.'
PASS three_yes  loop=False bad=False | 'yes'
PASS review     loop=False bad=False | '- **Hardcoded subnet check**: `synchronize_state` rejects any `peer_ip` not starting with `10.100.`, which is a brittle validation (string prefix matching can b'
FAIL name_main  loop=False bad=False | 'It checks whether the script is being run directly (as opposed to being imported as a module), and only executes the code inside the block if so.'
PASS repr       loop=False bad=False | 'Yes'
probe 4/5

```
### 1017 vision.txt
```
=== Running Synthetic Vision Challenge Probe ===
[Challenge 1: Circle/Red]
Shape: Circle, Color: Red

[Challenge 2: Square/Green]
Shape: Square, Color: Green

[Challenge 3: Count Quadrants]
4

[Challenge 4: OCR]
INVOICE-8899


```
### 1017 loop_summary.txt
```
lowmed  t0.30        ok 48/48 loops 0 (0.0%) [content 0 / reasoning 0] finish_length 0 tok_mean 1364

```
### 1214 tokenmap.txt
```
PASS init_yes   loop=False bad=False | 'Yes. `__init__` is spelled correctly, with two leading and two trailing underscores, as required for the Python initializer method.'
PASS three_yes  loop=False bad=False | 'yes'
PASS review     loop=False bad=False | '- **Minimal class**: `ClusterCoordinator_a_0` only stores `node_id` and a `state` string; no actual coordination logic exists.\n- **Async method**: `synchronize_'
FAIL name_main  loop=False bad=False | 'It checks whether the script is being run directly (as the main program) rather than imported as a module, and only executes the code inside the block in the fo'
PASS repr       loop=False bad=False | 'Yes'
probe 4/5

```
### 1214 vision.txt
```
=== Running Synthetic Vision Challenge Probe ===
[Challenge 1: Circle/Red]
Shape: circle, Color: red

[Challenge 2: Square/Green]
Shape: square, Color: green

[Challenge 3: Count Quadrants]
4

[Challenge 4: OCR]
INVOICE-8899


```
### 1214 loop_summary.txt
```
lowmed  t0.30        ok 48/48 loops 0 (0.0%) [content 0 / reasoning 0] finish_length 0 tok_mean 1367

```

## 10. Derived analyses by the operator (computed from rows.jsonl / telemetry / csv; script outputs quoted)
- rows.jsonl invalid/non-valid breakdown (scenario, status, finish, cancelled): 1017: S4 length 21, S4 stop 4, S1 length 2, S6 length 1, BURST 429 18, S7 cancels by design 70. 1214: S4 length 14, S1 length 1, S6 length 1, S5 429 1 (wall 0.0 s), BURST 429 20, S7 cancels 56.
- Main-load totals over all main scenarios (S1..S7, P0, NEEDLE): 1017 n 740, prompt 11,875,118, cached 10,301,440, uncached 1,573,678, completion 114,539. 1214 n 609, prompt 10,465,657, cached 8,325,120, uncached 2,140,537 (+36%), completion 87,990.
- Per scenario (n, prompt/req, uncached/req, completion/req, per-request decode tok/s p50 = completion/(wall-ttft) under load):
  S1 1017 n83 118430 11095 648 13.0 | 1214 n72 121282 15269 484 9.1
  S2 1017 n104 3887 3887 64 23.5 | 1214 n78 3887 3887 65 14.1
  S3b 1017 n50 541 541 48 34.7 | 1214 n39 541 541 74 11.5
  S4 1017 n67 13536 1309 370 15.6 | 1214 n52 11745 6783 376 8.3
  S5 1017 n70 10036 1844 17 39.2 | 1214 n55 9851 1957 14 35.4
  S6 1017 n6 137 137 3711 10.0 | 1214 n7 120 120 3161 7.2
- S4 cache split: tag "hit" (shared tiers): 1017 46 req, 0 with cached==0, mean cached 13,757; 1214 28 req, 7 with cached==0, mean cached 9,216. Tag "low" (salted "unique" corpus): 1017 21 req, only 2 with cached==0, mean cached 8,874 (the fixed RNG seed means these salts recur across historical runs and were already in the 187 GB Imprint); 1214 24 req, 24 with cached==0.
- S4 TTFT top-5: 1017 [11.8, 17.2, 22.3, 32.5, 117.8]; 1214 [63.2, 75.1, 82.0, 131.0, 148.2].
- Completions per 5 min from main_load_start: 1017 [60,116,157,93,85,58,59,42]; 1214 [53,41,97,88,90,58,71,54]. Uncached prefill tokens (k) per 5 min: 1017 [438,179,204,149,166,166,188,83]; 1214 [322,504,252,237,188,226,242,172]. The 1214 second bin contains the 252K needle (fired t=1156.9, done t=1316.2).
- Tool-call fan-out per response (scenario, number of calls): 1017 S1 {1:3, 2:39, 3:5}, S3b {1:48, 2:2}, M5 {2:8}. 1214 S1 {1:14, 2:35, 3:3, 4:2, 5:1, 9:2}, S3b {1:24, 2:15}, M4 {1:4, 2:2}, M5 {2:9, 4:1}. No tool_args_unparsable and no DSML leak in either run.
- Revisit B (sess1_50k, same cached 61,440 from disk in both): 1017 fire t=2590.6, first disk read t=2590.8, done TTFT 9.39 s. 1214 fire t=2656.7, first disk read t=2675.9 (19.2 s after fire), second read t=2751.1, TTFT 27.9 s. Revisit A: 27.2 s -> 11.46 s.
- D1 (full_eval, 4 agents on a fixed ~30K synthetic codebase from run_full_eval.py, runs before main load): 1017 leader cached 26,624, TTFT 1.05 s, wall 12.89 s; 1214 leader cached 0, TTFT 14.03 s, wall 24.27 s. D3 6-turn loop: turn-6 cached 2048 (1017) vs 0 (1214), turns 1-5 cached 0 in both. The D3 turn-6 miss is within-run (not cross-run warmth) and is currently unexplained.
- full_eval Part B single decode (tok/s, MTP accept): T=0.30 code 91.37/0.770 -> 90.80/0.745; prose 63.38/0.622 -> 73.84/0.664; structured 106.72/0.851 -> 105.17/0.820. T=0 code 86.37/0.740 -> 97.02/0.770; prose 70.22/0.658 -> 68.04/0.638; structured 108.88/0.848 -> 106.24/0.809. Each is 1 request of 384 tokens.
- Cold prefill full_eval: 8K-label (15,148 tok) 2127.1 -> 1996.9 tok/s (TTFT 7.13 -> 7.60 s); 32K-label (61,308 tok) 2211.2 -> 2237.4. Cut-in short behind 32K: 0.918 -> 0.928 s.
- Concurrency via 8889 (aggregate tok/s): C1 88.37->88.03, C2 90.51->97.02, C4 118.64->122.95, C6 133.69->135.5.
- Memory (telemetry.jsonl, numeric only): min MemAvailable n1 2.969 -> 3.753 GiB, n2 3.356 -> 3.847 GiB; samples <3.0 GiB 1 -> 0. Idle 10 min after: n1 3.48 -> 4.24, n2 3.50 -> 4.16. Swap n1 +25 MiB -> -4 MiB; n2 flat both.
- Clocks: loaded ticks >=2350 MHz 38.7% -> 76.1%, n1 p50 2327 -> 2379 MHz, max temp 82 -> 80 C; whole csv n1 53.8% -> 80.3%, n2 54.3% -> 80.5%; min 2093 -> 2184/2171 MHz. Fewer tokens processed per second in the 1214 run is a plausible contributor (lower power), not established.
- Crash lines, rank restarts, OOM kills: 0 in both.
