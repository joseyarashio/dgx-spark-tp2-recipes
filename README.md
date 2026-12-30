# DeepSeek-V4.1-Flash-1214 · Dual DGX Spark TP=2 (TensorFold Native Zig)

<div align="center">

[![Language: English](https://img.shields.io/badge/Language-English-2563eb?style=for-the-badge)](#english-edition)
[![語言：繁體中文](https://img.shields.io/badge/%E8%AA%9E%E8%A8%80-%E7%B9%81%E9%AB%94%E4%B8%AD%E6%96%87-059669?style=for-the-badge)](README.zh-TW.md)
[![Release: v2b2-p26-recallfix](https://img.shields.io/badge/Release-v2b2--p26--recallfix-10b981?style=for-the-badge)](https://github.com/joseyarashio/TensorFold/releases/tag/dgx-spark-tp2-p26-recallfix)
[![Engine: TensorFold Native Zig p26](https://img.shields.io/badge/Engine-TensorFold_p26_(5e2053e7)-0891b2?style=for-the-badge)](https://github.com/joseyarashio/TensorFold/tree/p23-recallfix)
[![Weights: nixlab 1214 EXL3 2.9bpw](https://img.shields.io/badge/Weights-nixlab_1214_EXL3_2.9bpw-d97706?style=for-the-badge)](https://huggingface.co/nixlab/DeepSeek-V4.1-Flash-1214-EXL3-2.9bpw)

</div>

![DeepSeek-V4.1-Flash on Dual NVIDIA DGX Spark TP2 with TensorFold Native Zig](assets/hero.png)

> **🌍 Bilingual Documentation / 中英雙語文件導覽**：
> - **[English Edition](#english-edition)** (Below)
> - **[繁體中文完整版 (Traditional Chinese Edition)](README.zh-TW.md)**

---

<a id="english-edition"></a>

## English Edition

Production recipe for **DeepSeek-V4.1-Flash-1214 (1M context)** on **two NVIDIA DGX Spark (GB10, 128 GB unified memory each)** linked by **ConnectX-7 200G RoCEv2 (185 Gbps measured)**, served by the native Zig TensorFold engine at TP=2.

### Current production (2026-12-21 →): p26 recall fix

| Item | Value |
| :--- | :--- |
| Model | DeepSeek-V4.1-Flash-1214, [nixlab EXL3 2.9bpw](https://huggingface.co/nixlab/DeepSeek-V4.1-Flash-1214-EXL3-2.9bpw) @ `307f7d7c`, Engram shards 47/48 of the official 1214 checkpoint |
| Engine | fork [joseyarashio/TensorFold](https://github.com/joseyarashio/TensorFold) branch `p23-recallfix` @ `5e2053e74a` (x3gm prompt-chunk experts + Imprint recall fix) |
| Binaries | rank 0 `tensorfold-native` sha256 `355bf51f…` (md5 `2534a882`), rank 1 `tf-dsv41-lanes` sha256 `725e765a…` (md5 `79a3e243`); release [`dgx-spark-tp2-p26-recallfix`](https://github.com/joseyarashio/TensorFold/releases/tag/dgx-spark-tp2-p26-recallfix) |
| Launch | `~/start-dsv41.sh`, `scripts/rank0.sh` / `scripts/rank1.sh`: `--parallel 8 --context 1048576 --prompt-cache-gib 2.0 --learn-gib 186.26`, `TF_DS_X3GM=1`, `TF_DS_STREAMS=8`, `TF_FILL_CUT_IN=8192`; NCCL trim on both ranks since 2026-12-26 (`NCCL_MAX_NCHANNELS=4`, `NCCL_BUFFSIZE=2097152`, `NCCL_PROTO=Simple`, recipes tag `v2b2-p26-nccltrim`); `MALLOC_ARENA_MAX=4` on both ranks (rank1 since 2026-12-27, [details](#rank1-malloc_arena_max4-2026-12-27)) |
| Served ids | `DeepSeek-V4.1-Flash-1214-TF`, `DeepSeek-V4.1-Flash-TF`, `current` (port 8888; priority proxy 8889) |
| Recipe tag | [`v2b2-p26-recallfix`](https://github.com/joseyarashio/dgx-spark-tp2-recipes/releases/tag/v2b2-p26-recallfix) |

**What p26 fixes:** a prompt state read back from the NVMe Imprint was placed over another kept state's rows (rank 0) and rank 1 never restored its own part, so a later request could answer from another request's cache. Fixed, fail-closed on every rank, verified with a deterministic repro, a sensitive positive control and an id-level ownership check. Details: [Imprint recall fix: p20 → p26](#imprint-recall-fix-p20--p26-2026-12-2021).

### Full regression: p26 vs p24 vs p23 (one clean run each)

Same flow for every build: clean restart, OmniScenario-1h (30-question bank, thinking matrix, ~50 min mixed main load with tools, vision, 250K needle, revisits, priority bursts, cancels, S8 cache fingerprints), decode gate (3 reps), 10 min idle tail. One run per build, no pooling. p26: `benchmarks/results/p26_fullreg_20261221_1925` (comparison JSON `compare_p26_p24_p23.json`, script `benchmarks/compare_fullreg.py`).

| Metric | **p26 (serving)** | p24-ack | p23-recallfix |
| :--- | :---: | :---: | :---: |
| 30-question bank | **28/30** | 28/30 | 28/30 |
| M2 thinking efforts correct | 23/28 | 23/28 | 23/28 |
| Cached-answer fingerprints (S8) wrong | **0/60** (35 cached) | 0/58 (34 cached) | not run |
| S4 no-tool DSML leaks | 0/39 | 0/37 | 0/44 |
| Tool calls valid (S1) | 102/102 | 101/101 | 108/108 |
| Vision (S5) | 50/50 | 48/48 | 52/53 |
| Long-context task (S6) | 10/10 | 4/6 | 4/6 |
| Repetition loops | 0/792 | 0/786 | 0/839 |
| Engine failures (5xx / truncated) | 0 | 0 | 0 |
| Main load: valid deliveries excl. 429 | 477/496 | 479/503 | 578/598 |
| Main load: completed | 562 | 558 | 669 |
| S1 TTFT p50 | 8.54 s | 10.12 s | 9.24 s |
| S3a TTFT p50 | 0.51 s | 1.14 s | 0.19 s |
| P0 probes ok / TTFT p50 | 39/41 (2 × 429 under 8/8 load) / 1.87 s | 41/41 / 0.83 s | 41/41 / 1.35 s |
| Burst P0 rejected | 0 / 0 | 0 / 1 | 0 / 0 |
| 250K needle | found, TTFT 188.8 s | found, 155.2 s | found, 157.0 s |
| Revisit 30K / 50K TTFT | 17.7 s / 11.8 s | 20.3 s / 16.3 s | 13.6 s / 10.4 s |
| Decode greedy (1 stream) | 86.27 tok/s, MTP 0.732 | 88.61, 0.737 | 87.56, 0.737 |
| Decode C2 / C4 / C8 aggregate | 107.0 / 145.0 / 153.9 | 109.9 / 144.7 / 154.7 | 112.8 / 145.0 / 155.2 |
| Node 1 MemAvailable min | 2.84 GiB (43 s < 3.0) | 2.90 GiB | 3.01 GiB |
| Swap growth Node 1 | +11.9 MiB | +2.9 MiB | +56.6 MiB |
| Loaded time ≥ 2350 MHz | 81.7 % | 64.2 % | 92.1 % |
| Crash / rank restart / OOM | 0 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 |

**Reading the table:**
- **Correctness is unchanged or better** on p26: same bank and effort scores, 0 wrong cached fingerprints, 0 DSML leaks, 0 loops, 0 engine failures.
- **Throughput:** p26 ≈ p24 on main-load completions (562 vs 558). p23 completed more (669), but p23 has the recall clobber (wrong cached answers are possible) and no follower acks. A dedicated ABBA (`results/capacity_abba_p23_p26_20261221_1508`, p23 251/275 vs p26 254/225, A/A spread 29) found no binary effect; each run here is n=1.
- **Decode C2 107.0** is under the gate floor 111.4 (per-rep 106.0 / 107.0 / 117.8), as were p24 (109.9) and other runs: historical C2 spread is 106–118 and not attributed to the build. Single-stream greedy and C4/C8 pass.
- **Watch items (single run):** needle TTFT 188.8 s (vs ~156 s), two P0 probes got 429 while all 8 slots were busy, Node 1 dipped to 2.84 GiB (43 s under 3.0 GiB) with no OOM and +11.9 MiB swap.

### Key architecture

1. **TensorFold native Zig engine, TP=2 lane backend:** rank 0 serves HTTP and drives the lanes; rank 1 follows over a versioned lane wire (`wire_version` 2) plus NCCL over RoCE. 1M context per request, 2M-token shared pool (`TF_DS_WINDOW=2097152`); MLA compression stores 890 bytes/token/rank.
2. **Three cache tiers:** device KV pool → 2 GiB host prompt-state cache (`--prompt-cache-gib 2.0`) → NVMe Imprint (`--learn-gib 186.26`, DSKV v2 files on both nodes) read back across restarts. Every recall is acknowledged by each rank; any rank that cannot complete makes the prompt run from 0.
3. **Priority fast-fail proxy (port 8889):** 8 engine slots, tiered queue and stepped timeouts; P0 interactive traffic is protected, background work gets 429 fast when the pool is full.
4. **MS-DTC thermal governor:** sets clocks on both nodes (1800–2500 MHz, standby 2400, 89 °C → 2200 MHz).
5. **Self-healing:** `spark-dsv41-cluster.timer` checks every 5 min and restarts the pair when rank 0 health fails or rank 1 is down; `post_reboot_verify.py` checks binary hashes and the Engram token map after a reboot.

### System architecture

![Dual NVIDIA DGX Spark TP=2 System Architecture and Strata Tiered Storage](assets/architecture.png)

### Version history (milestones)

| Version | Date | Change |
| :--- | :--- | :--- |
| **p26 + NCCL trim** `v2b2-p26-nccltrim` | 2026-12-26 | env only, same binaries: NCCL 128 → 8 connections, idle MemAvailable +1.6 GiB per node; see [NCCL trim](#nccl-trim-on-p26-2026-12-2526) |
| p26 `v2b2-p26-recallfix` | 2026-12-21 | Imprint recall fix (placement, rank 1 state part, follower acks, fail closed, wire handshake, DSKV v2); full regression above |
| p24-ack | 2026-12-20 | first ack/fail-closed build (superseded) |
| p22-x3gm | 2026-12-19 | x3gm routed experts in prompt chunks (`TF_DS_X3GM=1`) |
| p21 | 2026-12-15 | model 1017 → 1214 (nixlab EXL3 2.9bpw) |
| p18 | 2026-11-16 | structured output |
| p17 | 2026-11-15 | long-loop guard + proxy fallback |
| p15 `v2b2-p15-transcending-champion` | 2026-11-09 | 1017 era production champion (1 h OmniBench 833/833); [report](reports/DGX_Spark_TP2_Production_Champion_Milestone_Report_20261109.pdf) |

---

<a id="繁體中文完整版"></a>

## 繁體中文完整版 (Traditional Chinese Edition)

> 📘 獨立繁體中文專頁：[**`README.zh-TW.md`**](README.zh-TW.md)（含目前生產版本 p26、全量回歸數據與版本歷程）

---

## 參與貢獻與致謝

- **[BertholomusAI / TensorFold](https://github.com/bertholomus/TensorFold)**：原生 Zig TP=2 推論引擎、AOT CUDA 內核與 DSpark 投機解碼。
- **[Plus-Ten](https://huggingface.co/Plus-Ten/DeepSeek-V4.1-Flash-1017-TensorFold-EXL3-2.9bpw)**：序列校準 2.9bpw 骨幹與 6-bit LM Head / MTP 草稿頭。
- **[DeepSeek](https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash-1017)**：官方開源檢查點與 43 層 FP32 路由偏置權重。
- **[MiaAI-Lab](https://github.com/MiaAI-Lab/DeepSeek-v4.1-Flash-1017-2x-DGX-Sparks)**：上游參考修補 Patch 0048 原生工具串流。

## History: DeepSeek-V4.1-Flash-1214 switch (p21, 2026-12-15)

On 2026-12-15 the pair switched to **DeepSeek-V4.1-Flash-1214** on the same p20 engine (now p26, see top) (`out.p20`, engine 0d2b0be1b) and the same launch flags; only the data changed.

- **Weights:** [nixlab/DeepSeek-V4.1-Flash-1214-EXL3-2.9bpw](https://huggingface.co/nixlab/DeepSeek-V4.1-Flash-1214-EXL3-2.9bpw) @ `307f7d7c` (exllamav3 1.7.4, `mul1`, 2.90 bpw, 43 shards). Its tensor names match the 1017 EXL3 layout, so `tf-dsv41-rank-cache` and the p20 loader read it unchanged. Differences from the 1017 pack: 4 extra `attn.compressor.ape` tensors (ignored), MTP dense matrices at 4 bpw instead of 6, F16 MTP `gate.bias`.
- **Why not Mia-AiLab v3 or LibertAIDAI:** both store `indexer.wk` / `engram.wkv` (and Mia also the compressor) as plain F16. The p20 plan expects EXL3 trellises there and stops with `MissingTensor`; Mia's 74-patch engine is not applicable to p20.
- **Engram:** shards 47 and 48 of `deepseek-ai/DeepSeek-V4.1-Flash-1214` @ `1589ebaa` (sha256 `d2f2b00b…`, `56f2a0e3…`, identical on both nodes). The 1214 tables differ from 1017's.
- **Kit:** `~/dsv41-1214-kit` symlinks the shared kernels, RoPE tables, token map and `engram.json` from `dsv41-2m-kit`; `vision/gate_bias_vl.safetensors` holds the 43 1214 `ffn.gate.bias_vl` tensors extracted from the nixlab shards.
- **Chat template:** the served template renders byte-identical to the 1214 `encoding/encoding.py` in 32/32 cases (chat, multi-turn, tools, thinking on/off, efforts); the tokenizer is unchanged from 1017. Check: `scripts/dsv41-1214/template_parity_check.py`.
- **Imprint:** a fresh store at `~/.cache/dsv41-nvme-imprint-1214`. States learned on 1017 are not reused; the 1017 store stays for rollback.
- **Launch:** `~/start-dsv41.sh` (= `scripts/start-dsv41.sh`) now starts 1214 from `~/.cache/dsv41-1214-logs/rank{0,1}.sh`. Served ids: `DeepSeek-V4.1-Flash-1214-TF`, `DeepSeek-V4.1-Flash-TF`, `current`, so OpenCodex `dgx_spark` needs no change. Rollback: `~/start-dsv41-1017.sh` (rank scripts in `scripts/rank-1017/`).
- **Preparation:** `scripts/dsv41-1214/prepare.sh` (download check against `nixlab_expected_sha256.json`, CPU rank caches, kit, Node 2 sync) runs beside the live server.

### 1214 vs 1017: ABBA full regression

Four runs on 2026-12-15 (1017, 1214, 1214, 1017), each from an empty Imprint: OmniScenario-1h, decode gate (reps 3), 10 min idle tail. A result counts only when the 1214−1017 difference exceeds the A/A band, max(|r1−r4|, |r2−r3|). Results: `benchmarks/results/abba_1214_20261215_1332/` (split per run in `_split_by_run/`).

- **Better on 1214:** decode-gate greedy 87.0 → 89.5 tok/s (+2.9%), MTP acceptance 0.7309 → 0.7373, C2 +3.3%, C8 +1.4%; M2 answers by effort 22 → 24; valid delivery in the main load +1.6%; S3a/S3b TTFT p50 −81% / −68%; S5 (vision) p95 −38%; loaded time at ≥2350 MHz 54% → 72%.
- **Same:** 30-question bank 28/30 in all four runs (same two misses), tokenmap probe 4/5, vision probe 4/4, loop rate (0/739 and 0/771 on 1214), completions, 429s, memory floor (no sample under 3.0 GiB), no crash, rank restart or OOM.
- **Worse or to watch:** uncached prefill +8.9% (1214 makes more parallel tool calls, so conversations grow faster). Seen once, in one run only: one DSML leak with one unparsable tool argument (a reply cut at 3000 tokens), one reply with 20 tool calls, one P0 rejected in a burst.
- **Caveat:** a runner bug (`quiet()` reused the loop variable `i`) made run 3 reuse run 2's Imprint, so cache-dependent items (D1–D4, revisit) are excluded from the verdict.

## rank1 MALLOC_ARENA_MAX=4 (2026-12-27)

**Status:** serving since 2026-12-27 16:37 (rank1 restarted once, RestartCount 0). Same p26 binaries; the only change is `export MALLOC_ARENA_MAX=4` in `scripts/rank1.sh` (commit `7b5c333`), for parity with rank0, which has had it since earlier. Owner decision KEEP (commit `92a8cba`), verdict **HOLD_NO_GAIN**: no gate failed, memory NEUTRAL.

**Mechanism (measured on Node 2 rank1):** non-main glibc arenas 8 → 3 (RSS 5.1 → 4.4 MiB). The knob does not cap the main `[heap]`: it still grew from 0.147 to 1.406 GiB during the 1 h load (reference tail 1.401 GiB). Expected gain was therefore a few MiB; this stage records that measured null.

**Evidence** (`results/arena_r1_window_20261227_1628`, gates committed in `5ca25e4` before the run; reference `results/memtrim_prodwindow_20261226_1307`, one run each):
- Scenario MemAvailable min / median: Node 1 4.40 / 4.98 GiB (ref 4.38 / 4.90), Node 2 5.74 / 6.43 GiB (ref 5.67 / 6.08). Tail: rank1 heap 1.373 GiB (ref 1.401), Node 2 MemAvailable 6.49 GiB (ref 5.89, the +0.6 GiB is not attributed).
- Bank 28/30 (ref 28/30), M2 23/28 (23/28), S1 tools 106/106, S5 vision 68/68, S6 needle 7/8 (ref 10/10; passes the rate gate, the miss is not attributed). Main-load completions 683 (ref 639); P0 TTFT p50 1.77 s (1.65), S3a 0.265 s (0.243), inside the gates.
- Exactness 5/5 before vs after, vision 4/4. Cold prefill 8K median 2375 tok/s, 32K 2471 tok/s; long cold pre → post 64K ×1.033, 128K ×1.029, 250K ×1.009.
- Decode gate pass: greedy 88.52, MTP 0.737, C2 117.33, C4 143.72, C8 157.64. 0 crashes, restarts or OOM; no `NCCL WARN`.
- The first window (`results/arena_r1_window_20261227_1606`) never tested the change: rank1.sh was written with mode 0664, the container exited 126, and the runner rolled back. The runner now sets 0775 and checks `test -x` (`91865b5`).

**Open:** rank1 main heap is **presumed bounded at ~1.4–1.55 GiB** (owner decision 2026-12-31, closed on side evidence; `results/heap_watch_48h_20261228_1620/VERDICT.md`). It reaches ~1.37–1.41 GiB after the first loaded hour and stayed there after ≈3.5 h of load in a later lifetime (1.409 GiB), and was flat at idle for 19.5 h. **Not yet verified within one process lifetime**: the 48 h watch was cut at 40/96 samples by the k1028 reboot and saw only 118 requests, so no heap sample exists after loaded hours 2 and 3 of the same PIDs. Reopen if rank1 heap exceeds ~1.6 GiB or Node 2 MemAvailable trends down across loaded windows.

**Rollback:** `~/.cache/dsv41-1214-logs/rank1.sh.bak.before-arena` on Node 2 (or remove the export), then `~/start-dsv41.sh`.

## NCCL trim on p26 (2026-12-25/26)

**Status:** serving since 2026-12-26 13:15 (both ranks restarted once, RestartCount 0). Same p26 binaries (md5 `2534a882` / `79a3e243`); the only change is three exports before `exec` in `scripts/rank0.sh` and `scripts/rank1.sh`. Taken from MiaAI-Lab 1214 recipe v1.5.2 `ENGINE_NCCL_TRIM`. Recipes tag `v2b2-p26-nccltrim`.

```
export NCCL_MAX_NCHANNELS=4
export NCCL_BUFFSIZE=2097152
export NCCL_PROTO=Simple
```

**Mechanism (measured):** per rank, NCCL's `/dev/zero` shared-memory maps drop from 149 to 29 and RssShmem from 1.23 to 0.14 GiB; on the HCA each rank uses, RDMA qp 98 → 8, mr 386 → 26, cq 69 → 9. SUnreclaim falls only ~0.035 GiB, so about 0.45 GiB of the idle gain is not yet attributed.

**Evidence** (gates predeclared and committed before each run):
- ABCCBA on the served binary (`results/memtrim_abccba_20261225_1358`, gates `gates/memtrim_stage1_predeclared_gates.md`): NCCL trim KEEP_CANDIDATE (idle MemAvailable +1.62 / +1.59 GiB, A/A 0.04; exactness 5/5 every arm; cold, decode, capacity pass). The second MiaAI item, malloc thresholds (`MALLOC_ARENA_MAX=2`, MMAP/TRIM 131072), was NO_GAIN (heap −0.2 GiB, inside A/A) and is not shipped.
- Dual review (`results/review_memtrim_nccl_20261226`): Fable 5.2 and Astra 6.3 both ADOPT_WITH_CONDITIONS; their conditions are in the window gates.
- Production window (`results/memtrim_prodwindow_20261226_1307`, gates `gates/memtrim_nccl_prodwindow_gates.md`, verdict **ADOPT**, no rollback trigger). Reference: `results/p26_fullreg_20261221_1925` (same flow, same binaries, one run each):
  - Idle MemAvailable before → 60 s after the switch: Node 1 4.89 → 6.80 GiB, Node 2 6.80 → 8.44 GiB.
  - Scenario MemAvailable min / median: Node 1 4.38 / 4.90 GiB (ref 2.82 / 3.54), Node 2 5.67 / 6.08 GiB (ref 3.85 / 4.55); swap growth 0 on both (ref Node 1 +11.9 MiB).
  - Bank 28/30 (ref 28/30), M2 23/28 (23/28), S1 tools 93/93, S5 vision 54/54, S6 needle 10/10, S8 fingerprints 59/59, no DSML leak, no engine failure.
  - Cold prefill 8K median 2445 tok/s, 32K 2431 tok/s; long cold pre → post 64K 2441 → 2449, 128K 2344 → 2342, 250K 2181 → 2196 tok/s. Both RoCE rails carried equal traffic.
  - Decode gate: first run C2 110.09 under the 111.36 floor (other items pass); rerun pass (greedy 88.1, MTP 0.737, C2 118.2, C4 148.7, C8 156.0). The reference run's first C2 was 107.0, so this is the known C2 spread, not attributed to the change.
  - 0 crashes, rank restarts or OOM kills; no `NCCL WARN`.

**Limits:** every window number is one run against one reference run. Higher main-load completions (639 vs 562) and lower TTFT are not attributed to the trim. After the hour, Node 1 heap grew 0.97 → 1.84 GiB and Node 2 heap 0.27 → 1.40 GiB (idle tail MemAvailable 4.86 / 5.89 GiB, still ~1.6 GiB above the reference tail); whether that is normal working-set growth was followed up by a read-only heap watch (INCONCLUSIVE, closed as presumed bounded; see the MALLOC_ARENA_MAX section's Open note). Loaded time ≥ 2350 MHz was 72.7 % (ref 81.7 %), not attributed.

**Rollback:** `rank0.sh.bak.before-memtrim-nccl` (Node 1) and `rank1.sh.bak.before-memtrim-nccl` (Node 2), or remove the three exports, then `~/start-dsv41.sh`.

## Imprint recall fix: p20 → p26 (2026-12-20/21)

**Status:** p26 serves since 2026-12-21 14:58 (rank 0 `out.p26` md5 `2534a882`, rank 1 `79a3e243`; engine fork branch `p23-recallfix` @ `5e2053e74a`). Binaries: fork release [`dgx-spark-tp2-p26-recallfix`](https://github.com/joseyarashio/TensorFold/releases/tag/dgx-spark-tp2-p26-recallfix) (sha256 native `355bf51f…`, lanes `725e765a…`). Released as fork tag `dgx-spark-tp2-p26-recallfix` / recipes tag `v2b2-p26-recallfix` after the final review (Fable 5.2: hold pending evidence, Astra 6.3: release with conditions; every listed condition closed: G6 capture with post-recovery repro, capacity verdict, serving env/mount check, README wording; `results/review_p26_final_20261221`).

**The bug (present since the NVMe Imprint port, fork commit `262249bf38`, i.e. p20 and later; not in upstream TensorFold, which has no `families/dsv41`).** A prompt state read back from disk (`snapReadFn`) was placed at pool base 0 on rank 0, and its compressed rows were imported over whatever kept state already held those rows; rank 1 imported its half at a placeholder base on `snap_load` and never restored its own state part. A later request resuming the overwritten state answered from another request's rows. Deterministic repro (`benchmarks/repro_recall_clobber.py`): p20 RED 5/5.

**Fix (fork commits, oldest first):**
- `5ac7943105` recalled state placed in a free extent; rank 1 stages rows until `snap_restore` names the extent, then restores its own part
- `3b049d8764`, `ada7675791`, `d420189a99` followers answer `snap_load` / `snap_restore`; any rank that cannot complete makes the prompt run from 0 (fail closed); staged buffers freed on every path
- `459df61faa` lane wire version handshake (mixed old/new ranks refuse to start)
- `bf29b1f2b2` an ack transport error stops the rank (exit 70, the watchdog restarts the pair) instead of serving with unknown rank state
- `fb4c8fff85` DSKV file version 2: states learned by earlier builds are not read back (they may hold clobbered rows); header part sizes checked
- `645efcce5c`, `668e255858`, `5e2053e74a` test hooks and log-only lines (fault injection, restore timing, ownership by state id)

**Evidence** (all gates predeclared in `benchmarks/gates/p25_predeclared_gates.md`, amendments dated and committed before the run they apply to):
- Attribution (`results/recall_attrib_20261220_2112`): p20 RED 5/5, fix GREEN 5/5; undoing the placement half RED 5/5.
- Rank 1 state part: a byte-for-byte check of the restored slot (`TF_DS_RECALL_VERIFY`) is 8/8 same on the fix and differs on 2 of 8 restores with rank 1's restore removed (`results/p25_stage_20261221_1052`). An answer-level test could not see this (`results/statepart_20261221_1019`).
- Fingerprint gate (`results/fp_gate_20261220_2149`): the positive control (placement undone) answers 2 of 32 wrong from cached state; the fix 0 of 31.
- p26 stage (`results/p26_stage_20261221_1414`), serving configuration: repro GREEN; four injected faults (rank 1 load, restore, partial restore; rank 0 partial restore) all answer correctly from 0 with no restart; 20 min main load S8 fingerprints 0/22 wrong (11 cached), S4 0/23; ownership by id 171/171 events matched, final 61/61; Node 1 MemAvailable min 3.347 GiB, no swap growth; link-loss drill: rank 1 killed, the watchdog restored the pair in 359 s.

**Edge cases** (`results/recall_edges_20261221_1712`): five targeted recall scenarios (one recalled state shared by 4 concurrent requests, two concurrent recalls, recall while a long prompt writes, recall cutting into a 120K fill, recall under pool pressure), each with a victim corpus kept in RAM before the case. p26: every answer right in all five, restore verify 15/15 same, no restart. Old placement (positive control, scratch learn dir): the victim's cached answer is wrong in all five. Each case is n=1 and the control proves the base-0 clobber is detected, not that every case's own stressor is.

**Capacity** (`results/capacity_abba_p23_p26_20261221_1508`, ABBA p23 p26 p26 p23, empty scratch Imprint per run, rule predeclared): main-load completions p23 251 / 275, p26 254 / 225; mean difference −23.5 against a same-build spread of 29 → no binary effect under the rule. With n=2 per build this shows no gross regression; it does not establish equal capacity.

**Scope and limits:**
- Fork-only DeepSeek-V4.1 TP=2 Imprint disk-recall fix; not an upstream TensorFold release or an upstream issue.
- Upgrade both ranks together: the lane protocol (wire version 2) and the DSKV file format changed. DSKV v1 Imprint files are rejected and learned again (cold-cache performance during relearning). The DSKV check is header-only (magic, version, length, part sizes); there is no body checksum.
- Recoverable recall or restore failures fall back to recomputing the prompt. Losing a rank disconnects in-flight requests; there is no transparent replay.
- Recovery depends on the cluster watchdog. Two rank-loss drills (rank 1 container killed during a decode): 359 s (`results/p26_stage_20261221_1414`, killed right after a watchdog tick) and 136 s (`results/g6_capture_20261221_1837`, killed ~50 s before a tick); repro GREEN after both. The capture shows **rank 0 does not exit**: it keeps running and `/health` stays 200 while requests hang (client probes time out, the in-flight request is dropped after 104 s), and no `linkLost` line is logged because the kill landed in a decode collective, not in a recall/restore ack read. The watchdog detects the dead rank 1 container at its next 5 min tick and restarts the pair. Worst case is therefore about 5 min + ~80 s restart. A silent (alive but stuck) peer is untested, and the lane link has no receive deadline.
- Test hooks ship in the binary: `TF_DS_RECALL_FAULT`, `TF_DS_RECALL_ABLATE` and `TF_DS_RECALL_VERIFY` (enabled by mere presence, `=0` also enables it) must be absent in serving; the serving scripts set none of them.
- Ownership is checked by state id on the paths the tests reached (no follower refusals in the main load); the fault runs were checked by answers and restarts, not by id.
- Imprint states learned before p25 are relearned on use. Responses served by p20–p23 before the fix may have used another request's cached rows; per the owner's decision (2026-12-21) they are not retroactively investigated.

## Host services (P16 consolidated, 2026-11-09)

User units live in `systemd/` and are installed to `~/.config/systemd/user/` (linger enabled):

- `spark-fastfail-proxy.service` (in `proxy/`): port 8889 → 8888, `Restart=always`.
- `spark-ms-dtc-governor.service`: MS-DTC clock governor for both nodes, `Restart=always`. It replaces the older system `gpu-thermal-governor.service`, which is disabled on both nodes so only one process sets clocks.
- `spark-dsv41-cluster.timer` → `spark-dsv41-cluster.service`: runs `scripts/cluster_watchdog.sh` 3 min after boot and every 5 min; restarts the pair with `~/start-dsv41.sh` only after 60 s of non-200 `/health` and only if no start is already running.

Both nodes persist `vm.swappiness = 1` in `/etc/sysctl.d/99-ai-swappiness.conf`. `deployments/manifest.json` is generated by `scripts/generate_deployment_manifest.py` and records the binary hashes on both nodes.

## Engine source

The serving engine is pinned in the fork [joseyarashio/TensorFold](https://github.com/joseyarashio/TensorFold), branch `dgx-spark-tp2-p17`, tag `dgx-spark-tp2-p17-loop-fallback` (commit `e772dec6`; p16 base `c976abd7`, upstream base `bertholomus/TensorFold@fbbc9713`). The p17 rank0 binary is attached to that release. Rebuild:

```bash
git clone -b dgx-spark-tp2-p17 https://github.com/joseyarashio/TensorFold.git TensorFold-dsv41-zig
cd TensorFold-dsv41-zig
zig build native -Doptimize=fast -Dfatbins=$PWD/fatbins -p out   # tensorfold-native (rank 0)
zig build        -Doptimize=fast -Dfatbins=$PWD/fatbins -p out   # tf-dsv41-lanes (rank 1)
```

`-Dfatbins` is required: without it the binary has no CUDA kernels and fails at start with `NoKernelImages`. The 21 SM121 fatbins (CUDA 13.0, `sm_121` cubin only) are not in git. They are attached to the fork release [`dgx-spark-tp2-p16-consolidated`](https://github.com/joseyarashio/TensorFold/releases/tag/dgx-spark-tp2-p16-consolidated):

```bash
gh release download dgx-spark-tp2-p16-consolidated -R joseyarashio/TensorFold -p 'tensorfold-dsv41-sm121-fatbins-*'
sha256sum -c tensorfold-dsv41-sm121-fatbins-c976abd7.tar.gz.sha256 && tar xzf tensorfold-dsv41-sm121-fatbins-c976abd7.tar.gz
```

The same release also has the exact production binaries (`tensorfold-dsv41-p16-production-binaries-arm64.tar.gz`, built 2026-11-09 11:33). A source rebuild of `c976abd7` builds and includes Patches 0064/0065, but zig 0.17 builds are not deterministic: rebuilds have the same symbol set but can differ in code layout (one of three rebuilds matched production byte for byte, likely a zig cache hit). If a rebuild must match production byte for byte, use the release binaries.

## Engram token map and decode gate (2026-11-11)

**Token map fix.** From 2026-10-27 the launch scripts passed `$KIT_DIR/dsv41_token_map.json` to both ranks. That file is an identity map (sha `d33e73ff…`), but `engram.json` was built with the compressed map (`token_map_sha256` = `de40bcdd…`). Every Engram n-gram lookup therefore read the wrong rows. The model then treated correct code (`__init__`, `async def`, `startswith`) as typos and often looped while "correcting" them. Both ranks now read `~/.cache/dsv41-1017-rank-cache/dsv41_token_map.json`. `start-dsv41.sh` refuses to start if either node's map sha differs from `engram.json` or if Node 2's `rank1.sh` points elsewhere. `post_reboot_verify.py` checks the same sha after a reboot. NVMe Imprint states learned under the wrong map were moved aside (`~/.cache/dsv41-nvme-imprint.badmap_*`, both nodes).

**Measured on the same engine and weights, cold disk cache, versus the cold-cache learnfix run:**

- 1 h standard marathon: looped replies 0/718 (was 5/727); replies calling correct code a typo 0 (was 194); 718/720 HTTP 200 (two 429s, was 727/728); generated 243K tokens (was 247K); TTFT p50 12.8 s (was 13.2 s).
- 5-rep medians: sampling 61 → 67 tok/s; C2 aggregate 102–107 → 115; C4 132–137 → 142; C8 150–153 → 157.
- Pooled MTP acceptance over 89 paired requests (30-question bank plus stress) 0.772 → 0.786.
- Cold 32K cut-in median 1.49 s. The 0.64 s in older runs came from cache hits: the probe's 32K corpus has no nonce.
- The single LRU code prompt went 95 → 91 tok/s and its MTP acceptance 0.80 → 0.74. Its output now differs from character 89, and the adaptive depth drafted more (350 → 377) while accepting the same count (281 → 279). It is not an engine regression. The MTP draft path does not read Engram.

**Decode gate.** Do not gate decode on one prompt. Its speed follows its text: across 9 code prompts, greedy spans 79–96 tok/s and acceptance spans 0.64–0.80. `benchmarks/run_decode_gate.py` takes the median over a 9-prompt code sweep plus the C2/C4/C8 ladder. It runs through 8889, waits for an idle window, and drops samples that overlap external traffic. A run passes at ≥ 95% of `benchmarks/gates/decode_gate_baseline.json`. The current baseline (3 reps, per-prompt spread < 1 tok/s) is 88.10 tok/s median greedy, MTP 0.731, C2 117.3, C4 143.4, C8 157.1. Re-baseline with `--write-baseline` only after an intended change that has passed the full regression.

## Reasoning loops: long-loop guard and proxy fallback (p17, 2026-11-15)

**Problem.** The engine's `--loop-guard` only caught cycles of at most 8 tokens. On 85K-token agent turns with tools, DeepSeek-V4.1 also repeats whole passages (periods of 14 to 2,846 tokens). Those replies ran to 32,768 tokens with no answer.

**Engine (fork branch `dgx-spark-tp2-p17`, patches `0066`, `0067`).**
- `0066` backports the long-loop guard (MiaAI-Lab PR #138 = upstream `ashhart/TensorFold` `e9ba70f4b` + `0ce409c75`). A passage of 9 or more tokens repeated verbatim for at least 1,024 tokens closes the think block. On the four loops the old guard missed, it fired at token 1,772 to 6,220 and saved 13K to 31K tokens each. Replies without a loop are byte-identical (same `token_sha`).
- `0067` ports `--loop-guard-stop` (upstream `af36c7447`) and adds a per-request `"loop_guard_stop": true`. With it, a reply that loops ends at the fire with `finish_reason: "content_filter"` and `error.code: "reasoning_loop"`, instead of a forced close.

**Why not force the close and let the model answer.** Under long context with tools, the forced close made the model call `read_file` instead of answering. Two fixes were measured on 12 paired cases and rejected:
- A "write the final answer now" hint at the close: 6/12 vs 6/12 answers.
- `--loop-guard-stop` with a retry on another seed: the retries looped again (3/3).

**Proxy fallback (`proxy/proxy.py`).** For thinking requests on `/v1/chat/completions`, the proxy adds `loop_guard_stop`. When the engine stops a loop, the proxy re-sends the same request once with `reasoning_effort: "none"` in the same slot and splices that answer into the client's stream or reply. Clients see one normal reply. Disable it with `SPARK_PROXY_LOOP_FALLBACK=0`. Audit records carry `loop_fallback`, `loop_fallback_ok` and `loop_fallback_s`.

**Evidence.**
- Effort probe on the five cases that looped (two seeds each): `high` answered 3/13 (10 loops), `medium` 6/10, `low` 8/10, `none` 10/10 with no loops.
- Blind judging (Claude Fable 5.2 and GPT-6 Astra, answers anonymized as X/Y): `none` preferred in 4 of 6 verdicts; mean score 4.0 vs 3.6 for `high`. The sample is small, so read this as "not worse".
- End to end through 8889 on 8 real looping cases: 7/8 answered. The fallback fired 4 times and succeeded 4 times, adding 38 to 89 s. No DSML leaked into content. The one miss hit `thinking_budget` 8192 and called `read_file`; budget cuts are not covered.

**Regression (rank0 `tensorfold-native` md5 `af133ae9`, proxy md5 `07defdb3`).**
- 30-question bank 28/30, same two misses.
- Decode gate passes: median 87.0 tok/s (needs 83.7), MTP 0.726, C2 118.6, C4 141.8, C8 156.8.
- 1 h standard marathon: 893 requests, 882 × 200 and 11 × 429 (queue timeouts), TTFT p50 10.3 s.
- During that run, external clients sent 16 requests holding the GPU for 805 s, versus 357 s in the p16 run.

`scripts/post_reboot_verify.py` now also checks the proxy hash against `deployments/manifest.json`, checks that `--loop-guard` is set, and runs one looping prompt to confirm the fallback fires and succeeds after boot.
