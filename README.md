# DeepSeek V4.1 Flash 1017 · Dual DGX Spark TP=2 (TensorFold Native Zig)

<div align="center">

[![Language: English](https://img.shields.io/badge/Language-English-2563eb?style=for-the-badge)](#english-edition)
[![語言：繁體中文](https://img.shields.io/badge/%E8%AA%9E%E8%A8%80-%E7%B9%81%E9%AB%94%E4%B8%AD%E6%96%87-059669?style=for-the-badge)](README.zh-TW.md)
[![Milestone: Production Champion P15](https://img.shields.io/badge/Release-v2b2--p15--transcending--champion-10b981?style=for-the-badge)](https://github.com/bertholomus/TensorFold)
[![Engine: TensorFold Native Zig](https://img.shields.io/badge/Engine-TensorFold_Native_Zig-0891b2?style=for-the-badge)](https://github.com/bertholomus/TensorFold)
[![Weights: Plus-Ten 2.9bpw](https://img.shields.io/badge/Weights-Plus--Ten_2.9bpw_6--bit_MTP-d97706?style=for-the-badge)](https://huggingface.co/Plus-Ten/DeepSeek-V4.1-Flash-1017-TensorFold-EXL3-2.9bpw)
[![PDF Report](https://img.shields.io/badge/PDF-Production_Champion_Milestone_Report-dc2626?style=for-the-badge)](reports/DGX_Spark_TP2_Production_Champion_Milestone_Report_20261109.pdf)

</div>

![DeepSeek-V4.1-Flash-1017 on Dual NVIDIA DGX Spark TP2 with TensorFold Native Zig](assets/hero.png)

> **🌍 Bilingual Documentation / 中英雙語文件導覽**：
> - **[English Edition](#english-edition)** (Below)
> - **[繁體中文完整版 (Traditional Chinese Edition)](README.zh-TW.md)** (Or jump directly to [繁體中文章節](#繁體中文完整版))

---

<a id="english-edition"></a>

## English Edition

A battle-tested production deployment recipe for **DeepSeek-V4.1-Flash-1017 (763B MoE, 1M Context)** across **two NVIDIA DGX Spark (GB10, 2× 128 GB Unified LPDDR5X Memory)** nodes linked via **Twin ConnectX-7 200G RoCEv2 (185 Gbps line rate)**.

This repository documents the end-to-end evolution from early baseline stages to the **Transcending Production Champion (`v2b2-p15-transcending-champion`)**, achieving **100.00% HTTP 200 delivery (833/833 requests, 0 drops)**, **9,566,208 cached tokens/h** (all-time record), **279,583 generated tokens/h**, and **30.63s mean duration** (-0.47s faster than baseline).

### Key Architectural Highlights
1. **TensorFold Native Zig Engine (`out.p11b` / `out.2m`)**: Decoupled single-request context window (1M) from shared multi-stream pool capacity (`TF_DS_WINDOW=2097152`, Patch 0063). MLA compression yields 890 bytes/token/rank, reducing the entire 2M token KV footprint to just 1.74 GiB per node.
2. **Strata 3-Tier Storage Hierarchy & NVMe Maximization**:
   - **Tier L1 (Hot - UMA RAM)**: 256 GB aggregate LPDDR5X @ 546 GB/s, 2M shared token pool, 2.5 GiB host RAM snapshot cache pool (`--prompt-cache-gib 2.5`).
   - **Tier L2 (Warm - High-Throughput NVMe Imprint)**: **32 GiB persistent learn imprint** (`--learn --learn-gib 32`), **126.9 GB raw store across 3,433+ active chunk snapshots**, **zero host RAM overhead** for radix tree indices, sub-second DMA stream re-hydration across node restarts.
   - **Tier L3 (Cold - Asynchronous Disk Offload)**: 50 GB hard quota manager with background gzip compression, zero main-thread inference stall.
3. **Erlang Safe Work-Stealing Arbiter & Priority Scheduler (Port 8889)**:
   - 8 physical concurrency execution slots: Slots 1~6 standard access, **Slot 7 safe work-stealing** (borrowable by Priority 2 background batch when no runnable urgent tasks exist), **Slot 8 sacred reservation** (guarantees sub-second interactive response under heavy load).
   - Stepped anti-convoy timeout matrix: `[25s, 22s, 19s, 16s, 13s, 10s, 7s, 4s]`.
   - Adaptive P0 window (`max(14.0, min(base_t, 16.0))`) and +8.0s heavy root extension for >12K token session contexts.
4. **Proactive Dynamic Prefill Barrier (3.05G Ladder)**:
   - Evaluates host RAM headroom before admitting large prefills (>20K tokens): RAM ≥ 3.05 GiB authorizes up to 3 concurrent large prefills; throttles to 2 when RAM < 3.05 GiB.
   - Warm prefix exemption (clamped to 512B) prevents false blocking on heavy session resumes.
   - Overlapping prefill counter decrements immediately upon emission of first token delta.
5. **MS-DTC Adaptive Thermal Governor (`scripts/ms_dtc_governor.py`)**:
   - 50 MHz smooth frequency stepping eliminates discrete 150 MHz oscillation penalties.
   - 2400 MHz idle/standby clock (9.4W low power), sweet-zone dynamic burst to 2500 MHz (<84°C), soft-clamped to 2200 MHz at 89°C thermal panic (eliminating 1800 MHz catastrophic clock collapse).

---

### System Architecture & Storage Blueprint

![Dual NVIDIA DGX Spark TP=2 System Architecture and Strata Tiered Storage](assets/architecture.png)

---

### Empirical Benchmark Marathon: Milestone Progression

All benchmarks were evaluated under identical 1-hour sustained stress conditions (`benchmarks/run_omni_eval.py --profile standard --duration 3600`) using the full 30-item multi-domain evaluation harness (Competition Math, MMLU-Pro Hard Calculation, Executed Python with assertions, Strict IFEval Formatting, and Multi-Turn Vision/Tools).

| Evaluation Metric | P11 Baseline | P12 v1 (Initial) | P12 v4 (De-Guillotine) | P13 (Prefix-Aware) | P14 (Regressed) | P15 Transcending Champion ⭐ |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **Total Requests Attempted** | 839 | 711 | 725 | 757 | 778 | **833** |
| **Successful 200 OK Delivery** | 836 (99.64%) | 647 (91.00%) | 713 (98.34%) | 745 (98.41%) | 694 (89.20%) | **833 (100.00% PERFECT)** |
| **HTTP 429 Shed / Drops** | 3 (0.36%) | 64 (9.00%) | 12 (1.66%) | 12 (1.59%) | 84 (10.80%) | **0 (0.00% ZERO DROPS)** |
| **Prompt Cache Tokens Reused** | 9,259,008 | 5,027,840 | 5,701,632 | 7,018,496 | 5,793,792 | **9,566,208 (+307K record)** |
| **Generated Tokens Count** | 273,847 | 211,262 | 228,633 | 239,951 | 226,285 | **279,583 (+5,736 record)** |
| **Mean Wall Clock Latency** | 31.10 s | 37.84 s | 35.22 s | 32.58 s | 41.93 s | **30.63 s (-0.47s faster)** |
| **P0 Interactive Delivery** | 100.0% | 100.0% | 100.0% | 98.2% (3 drops) | 99.4% (1 drop) | **100.0% (163/163)** |
| **P1 Vision Arena Delivery** | 100.0% | 100.0% | 100.0% | 100.0% | 100.0% | **100.0% (499/499)** |
| **P2 Background Batch Delivery** | 98.2% | 63.2% (60 drops) | 92.9% (12 drops) | 94.7% (9 drops) | 54.0% (80 drops) | **100.0% (171/171)** |
| **Single-Stream Greedy Decode** | 91.56 tok/s | 91.80 tok/s | 92.10 tok/s | 92.38 tok/s | 92.10 tok/s | **92.14 tok/s (MTP 81.7%)** |
| **Multi-Stream Saturation (C8)** | 168.0 tok/s | 162.0 tok/s | 170.5 tok/s | 172.0 tok/s | 169.0 tok/s | **175.0 tok/s** |
| **Total Ingestion Velocity** | 2,648 tok/s | 1,455 tok/s | 1,647 tok/s | 2,016 tok/s | 1,672 tok/s | **2,735 tok/s (35.2x over decode)** |
| **Cold 8K Prefill Rate** | 2,135 tok/s | 2,097 tok/s | 2,145 tok/s | 2,210 tok/s | 2,180 tok/s | **2,221 tok/s (TTFT 2.64s)** |
| **32K Cut-In Latency** | 0.94 s | 1.13 s | 0.88 s | 0.79 s | 0.82 s | **0.783 s** |
| **Vision Turn-2 Cache TTFT** | 0.71 s | 0.73 s | 0.54 s | 0.48 s | 0.49 s | **0.475 s (100% cache hit)** |
| **Node 1 Steady RAM Cushion** | 3.80 GiB | 4.10 GiB | 3.50 GiB | 3.50 GiB | 3.48 GiB | **3.20 ~ 3.50 GiB (>2.80G floor)** |
| **Node 1 Swap Leakage** | 0 MB | 0 MB | 473 MB flat | 473 MB flat | 473 MB flat | **473 MB flat (0 activity / 0 OOM)** |

---

### Latency Waterfall Breakdown (P15 Transcending Champion)

```
Total Request Wall Clock: 30.63s (100.0%)
│
├── [TTFE] Priority Arbiter Queue & Lock Wait: 0.82s (2.7%)
│   └── Little's Law Equilibrium L = 7.09; 0ms bufferbloat under 8-slot concurrency
│
├── [TTFT] Context Ingestion & Dynamic Prefill: 10.45s (34.1%)
│   ├── Cold 8K Prefill Rate: 2,221.0 tok/s
│   ├── 32K Background Cut-In Latency: 0.783s
│   └── Vision Turn-2 Cache Follower: 0.475s (Turn-2 8,192 tokens 100% reused)
│
└── [TTET] Autoregressive Token Generation: 20.18s (63.2%)
    ├── Single-Stream Greedy Decode: 92.14 tok/s
    ├── DSpark Speculative Drafting (MTP): 81.7% Acceptance Rate
    └── First DSML Tool-Call Delta Emission: +0.694s
```

---

<a id="繁體中文完整版"></a>

## 繁體中文完整版 (Traditional Chinese Edition)

> 📘 獨立繁體中文專頁：[**`README.zh-TW.md`**](README.zh-TW.md)

本儲存庫記錄了在 **兩台 NVIDIA DGX Spark（GB10，2× 128 GB Unified LPDDR5X Memory）** 透過 **ConnectX-7 200G RoCEv2 雙軌直連（實測 185 Gbps）** 叢集架構下，將 **DeepSeek-V4.1-Flash-1017（763B MoE，1M Context）** 調優至超越 P11 極限指標的 **超越級生產冠軍配方（`v2b2-p15-transcending-champion`）**。

### 核心調優與重大革新
1. **解耦 2M 多流共享 KV 池（Patch 0063 / `out.p11b`）**：
   * 將單一請求上下文長度（1M）與多流共享緩衝池（`TF_DS_WINDOW=2097152`）解耦。
   * 透過 MLA 壓縮（890 bytes/token/rank），2M 完整 Token KV 池於每節點僅佔用 **1.74 GiB** 物理空間。
2. **Strata 三層存儲分級與 NVMe 快取最大化**：
   * **L1 熱池（UMA LPDDR5X）**：546 GB/s 聚合帶寬，常駐 2M KV 池與 2.5 GiB 主機顯存快照池。
   * **L2 溫池（PCIe 4.0 NVMe Learn Imprint 最大化）**：**32 GiB 持久化學習印記（`--learn --learn-gib 32`）**，**126.9 GB 快照存儲（3,433+ 份活躍塊文件）**，**零宿主實體顯存索引佔用**，重啟時毫秒級熱 Radix 樹還原。
   * **L3 冷池（異步落盤冷存儲）**：50 GB 硬配額管理，背景 gzip 異步落盤，主推論線程 0ms 阻塞。
3. **8 槽位 Erlang 安全工作竊取排程器（Port 8889 Proxy）**：
   * 1~6 號槽位標準全開放，**7 號槽位支援安全工作竊取（Safe Work-Stealing）**（在無可運行之 P0/P1 緊急任務時開放 P2 背景長文本借調），**8 號槽位神聖保留**（專屬 P0 前景互動與 P1 視覺跟隨）。
   * 階梯式超時矩陣 `[25s, 22s, 19s, 16s, 13s, 10s, 7s, 4s]`，P0 自適應 16s 視窗，>12K 根節點主動展延 +8s 防驚群。
4. **3.05 GiB 主動預填流水線屏障**：
   * 根據主機剩餘可用 RAM 階梯動態調控大預填並發（>20K tokens）：RAM ≥ 3.05G 允許 3 路並發；< 3.05G 壓制為 2 路。
   * 暖前綴完全豁免（標記為 512B），大預填計數器於首字 Delta 發出時立即遞減釋放，徹底根除虛假阻擋。
5. **MS-DTC 動態溫控變速箱**：
   * 50 MHz 平滑調頻消除 150MHz 離散震盪；2400 MHz 待機（9.4W），2500 MHz 甜區爆發，89°C 軟夾持於 2200 MHz（杜絕 1800MHz 崩潰斷崖）。

---

### 快速啟動與運維指令

```bash
# 1. 啟動生產冠軍叢集（雙機 TP=2 + Strata 2M 池 + 2.5G 快照）
/home/joseyarashio/start-dsv41.sh

# 2. 檢查 Port 8889 快速失敗代理狀態與 POSIX 共享記憶體健康
curl -s http://127.0.0.1:8889/proxy/status | python3 -m json.tool

# 3. 執行 1 小時全維度標準壓力測試（OmniBench Marathon）
python3 benchmarks/run_omni_eval.py --profile standard --duration 3600

# 4. 檢視即時硬體溫度、GPU 時脈與 MS-DTC 變速箱日誌
sudo journalctl -u spark-ms-dtc -f
```

---

## 參與貢獻與致謝

- **[BertholomusAI / TensorFold](https://github.com/bertholomus/TensorFold)**：原生 Zig TP=2 推論引擎、AOT CUDA 內核與 DSpark 投機解碼。
- **[Plus-Ten](https://huggingface.co/Plus-Ten/DeepSeek-V4.1-Flash-1017-TensorFold-EXL3-2.9bpw)**：序列校準 2.9bpw 骨幹與 6-bit LM Head / MTP 草稿頭。
- **[DeepSeek](https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash-1017)**：官方開源檢查點與 43 層 FP32 路由偏置權重。
- **[MiaAI-Lab](https://github.com/MiaAI-Lab/DeepSeek-v4.1-Flash-1017-2x-DGX-Sparks)**：上游參考修補 Patch 0048 原生工具串流。

## Current serving checkpoint: DeepSeek-V4.1-Flash-1214 (p21, 2026-12-15)

Since 2026-12-15 the pair serves **DeepSeek-V4.1-Flash-1214** on the same p20 engine (`out.p20`, engine 0d2b0be1b) and the same launch flags; only the data changed.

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

## Imprint recall fix: p20 → p26 (2026-12-20/21)

**Status:** p26 serves since 2026-12-21 14:58 (rank 0 `out.p26` md5 `2534a882`, rank 1 `79a3e243`; engine fork branch `p23-recallfix` @ `5e2053e74a`). Binaries: fork pre-release [`dgx-spark-tp2-p26-recallfix-rc1`](https://github.com/joseyarashio/TensorFold/releases/tag/dgx-spark-tp2-p26-recallfix-rc1) (sha256 native `355bf51f…`, lanes `725e765a…`). Released as fork tag `dgx-spark-tp2-p26-recallfix` / recipes tag `v2b2-p26-recallfix` after the final review (Fable 5.2: hold pending evidence, Astra 6.3: release with conditions; every listed condition closed: G6 capture with post-recovery repro, capacity verdict, serving env/mount check, README wording; `results/review_p26_final_20261221`).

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
