# DeepSeek-V4.1-Flash-1214 · 雙節點 DGX Spark TP=2 生產配方與基準追蹤庫 (`dgx-spark-tp2-recipes`)

<div align="center">

[![語言：繁體中文](https://img.shields.io/badge/%E8%AA%9E%E8%A8%80-%E7%B9%81%E9%AB%94%E4%B8%AD%E6%96%87-059669?style=for-the-badge)](README.zh-TW.md)
[![Language: English](https://img.shields.io/badge/Language-English-2563eb?style=for-the-badge)](README.md)
[![發行版本 v2b2-p26-recallfix](https://img.shields.io/badge/Release-v2b2--p26--recallfix-10b981?style=for-the-badge)](https://github.com/joseyarashio/TensorFold/releases/tag/dgx-spark-tp2-p26-recallfix)
[![引擎 TensorFold p26](https://img.shields.io/badge/Engine-TensorFold_p26_(5e2053e7)-0891b2?style=for-the-badge)](https://github.com/joseyarashio/TensorFold/tree/p23-recallfix)
[![權重 nixlab 1214 EXL3 2.9bpw](https://img.shields.io/badge/Weights-nixlab_1214_EXL3_2.9bpw-d97706?style=for-the-badge)](https://huggingface.co/nixlab/DeepSeek-V4.1-Flash-1214-EXL3-2.9bpw)

</div>

![DeepSeek-V4.1-Flash on Dual NVIDIA DGX Spark TP2 with TensorFold Native Zig](assets/hero.png)

> **🌍 中英雙語導覽 / Bilingual Documentation**：
> - **繁體中文版**（本頁：`README.zh-TW.md`）
> - **[English Edition (`README.md`)](README.md)**（完整技術細節：Imprint 讀回修正、證據與已知限制）

---

## 專案概述

在 **兩台 NVIDIA DGX Spark（GB10，每台 128 GB 統一記憶體）**、以 **ConnectX-7 200G RoCEv2（實測 185 Gbps）** 直連的叢集上，用原生 Zig TensorFold 引擎以 TP=2 服務 **DeepSeek-V4.1-Flash-1214（1M context）** 的生產配方。

### 目前生產版本（2026-12-21 起）：p26 讀回修正版

- **模型：** DeepSeek-V4.1-Flash-1214，[nixlab EXL3 2.9bpw](https://huggingface.co/nixlab/DeepSeek-V4.1-Flash-1214-EXL3-2.9bpw) @ `307f7d7c`，Engram 用官方 1214 第 47/48 分片。
- **引擎：** fork [joseyarashio/TensorFold](https://github.com/joseyarashio/TensorFold) branch `p23-recallfix` @ `5e2053e74a`（x3gm + Imprint 讀回修正）。
- **Binary：** rank0 `tensorfold-native` sha256 `355bf51f…`（md5 `2534a882`）、rank1 `tf-dsv41-lanes` sha256 `725e765a…`（md5 `79a3e243`）；release [`dgx-spark-tp2-p26-recallfix`](https://github.com/joseyarashio/TensorFold/releases/tag/dgx-spark-tp2-p26-recallfix)。
- **啟動：** `~/start-dsv41.sh`；`--parallel 8 --context 1048576 --prompt-cache-gib 2.0 --learn-gib 186.26`，`TF_DS_X3GM=1`、`TF_DS_STREAMS=8`、`TF_FILL_CUT_IN=8192`；2026-12-26 起雙 rank 加 NCCL 瘦身（`NCCL_MAX_NCHANNELS=4`、`NCCL_BUFFSIZE=2097152`、`NCCL_PROTO=Simple`，配方 tag `v2b2-p26-nccltrim`）；雙 rank 皆 `MALLOC_ARENA_MAX=4`（rank1 自 2026-12-27 起，見下方「rank1 MALLOC_ARENA_MAX=4」）。
- **服務名稱：** `DeepSeek-V4.1-Flash-1214-TF`、`DeepSeek-V4.1-Flash-TF`、`current`（port 8888；優先權代理 8889）。
- **配方 tag：** [`v2b2-p26-recallfix`](https://github.com/joseyarashio/dgx-spark-tp2-recipes/releases/tag/v2b2-p26-recallfix)。

**p26 修了什麼：** 從 NVMe Imprint 讀回的快取，rank0 會放到另一份快取所在的位置並蓋掉它，rank1 也沒有還原自己那份狀態，後續請求可能用別人的快取內容回答。p26 修正放置位置、補上 rank1 還原、每台都要回覆確認，任何一台做不到就從頭算。用確定性重現、能抓到污染的對照組、按快取 ID 比對持有都驗證過。

### 全量回歸：p26 vs p24 vs p23（各一次乾淨執行）

三個版本跑同一套流程：乾淨重啟 → OmniScenario-1h（30 題題庫、思考強度矩陣、約 50 分鐘混合主負載：工具、看圖、250K 大海撈針、長對話重訪、優先權爆量、取消、S8 快取指紋）→ 解碼門檻（3 次）→ 閒置 10 分鐘。每個版本只用一次執行，不合併。p26 結果：`benchmarks/results/p26_fullreg_20261221_1925`（對照 JSON `compare_p26_p24_p23.json`）。

| 指標 | **p26（服務中）** | p24-ack | p23-recallfix |
| :--- | :---: | :---: | :---: |
| 30 題題庫 | **28/30** | 28/30 | 28/30 |
| 各思考強度答對（M2） | 23/28 | 23/28 | 23/28 |
| 快取指紋答錯（S8） | **0/60**（35 筆用快取） | 0/58（34 筆） | 未測 |
| 不帶工具時假工具呼叫（S4） | 0/39 | 0/37 | 0/44 |
| 工具呼叫有效（S1） | 102/102 | 101/101 | 108/108 |
| 看圖（S5） | 50/50 | 48/48 | 52/53 |
| 長文任務（S6） | 10/10 | 4/6 | 4/6 |
| 重複迴圈 | 0/792 | 0/786 | 0/839 |
| 引擎錯誤（5xx／截斷） | 0 | 0 | 0 |
| 主負載有效交付（不含 429） | 477/496 | 479/503 | 578/598 |
| 主負載完成數 | 562 | 558 | 669 |
| S1 首字延遲 p50 | 8.54 s | 10.12 s | 9.24 s |
| S3a 首字延遲 p50 | 0.51 s | 1.14 s | 0.19 s |
| P0 探針成功／首字 p50 | 39/41（滿載 8/8 時 2 筆 429）／1.87 s | 41/41／0.83 s | 41/41／1.35 s |
| 爆量時 P0 被拒 | 0／0 | 0／1 | 0／0 |
| 250K 大海撈針 | 找到，首字 188.8 s | 找到，155.2 s | 找到，157.0 s |
| 30K／50K 對話重訪首字 | 17.7 s／11.8 s | 20.3 s／16.3 s | 13.6 s／10.4 s |
| 單流解碼 | 86.27 tok/s，MTP 0.732 | 88.61，0.737 | 87.56，0.737 |
| C2／C4／C8 總吞吐 | 107.0／145.0／153.9 | 109.9／144.7／154.7 | 112.8／145.0／155.2 |
| Node1 可用記憶體最低 | 2.84 GiB（低於 3.0 共 43 秒） | 2.90 GiB | 3.01 GiB |
| Node1 swap 增量 | +11.9 MiB | +2.9 MiB | +56.6 MiB |
| 負載中 ≥2350 MHz 時間 | 81.7 % | 64.2 % | 92.1 % |
| 崩潰／rank 重啟／OOM | 0／0／0 | 0／0／0 | 0／0／0 |

**怎麼看：**
- **正確性持平或更好：** 題庫、思考強度分數相同；快取指紋 0 錯、假工具呼叫 0、迴圈 0、引擎錯誤 0。
- **吞吐：** 主負載完成數 p26 與 p24 相當（562 vs 558）。p23 較多（669），但 p23 有快取覆蓋 bug（可能回錯答案）且沒有回覆確認。專門的容量 ABBA（p23 251/275、p26 254/225，同版本差 29）判定無版本差異；本表每格都只有一次執行。
- **C2 107.0** 低於門檻 111.4（三次 106.0／107.0／117.8），p24 也一樣；歷來 C2 落在 106–118，未歸因到版本。單流與 C4／C8 通過。
- **待觀察（單次）：** 大海撈針首字 188.8 s（先前約 156 s）；8 個槽滿載時 2 筆 P0 探針收到 429；Node1 最低 2.84 GiB（低於 3.0 共 43 秒），沒有 OOM，swap 只多 11.9 MiB。

### 架構重點

1. **TensorFold 原生 Zig 引擎（TP=2 lane 後端）：** rank0 負責 HTTP 與調度，rank1 透過有版本號的 lane 協定（`wire_version` 2）與 RoCE 上的 NCCL 跟隨。每個請求 1M context，共用 2M token 池（`TF_DS_WINDOW=2097152`），MLA 壓縮每 token 每 rank 890 bytes。
2. **三層快取：** 裝置 KV 池 → 2 GiB 主機快取（`--prompt-cache-gib 2.0`）→ NVMe Imprint（`--learn-gib 186.26`，兩台 DSKV v2 檔案），重啟後可讀回。每次讀回兩台都要回覆確認，任何一台做不到就從頭算。
3. **優先權快速失敗代理（port 8889）：** 8 個引擎槽位、分級佇列、階梯逾時；保護 P0 互動流量，池滿時背景工作快速回 429。
4. **MS-DTC 溫控：** 兩台時脈 1800–2500 MHz，待機 2400，89 °C 降到 2200 MHz。
5. **自我修復：** `spark-dsv41-cluster.timer` 每 5 分鐘檢查，rank0 健康檢查失敗或 rank1 掛掉時重啟兩台；重開機後 `post_reboot_verify.py` 檢查 binary 雜湊與 Engram token map。

### 版本歷程

| 版本 | 日期 | 變更 |
| :--- | :--- | :--- |
| **p26 + NCCL 瘦身** `v2b2-p26-nccltrim` | 2026-12-26 | 只改環境變數、binary 不變：NCCL 連線 128 → 8，每台閒置可用記憶體約 +1.6 GiB；見下方「NCCL 瘦身」 |
| p26 `v2b2-p26-recallfix` | 2026-12-21 | Imprint 讀回修正（放置、rank1 狀態、回覆確認、fail closed、協定版本、DSKV v2）；上表全量回歸 |
| p24-ack | 2026-12-20 | 第一版回覆確認（已取代） |
| p22-x3gm | 2026-12-19 | prompt chunk 用 x3gm 專家（`TF_DS_X3GM=1`） |
| p21 | 2026-12-15 | 模型 1017 → 1214（nixlab EXL3 2.9bpw） |
| p18 | 2026-11-16 | 結構化輸出 |
| p17 | 2026-11-15 | 長迴圈防護 + 代理回退 |
| p15 `v2b2-p15-transcending-champion` | 2026-11-09 | 1017 時期生產冠軍（1 小時 OmniBench 833/833）；[報告](reports/DGX_Spark_TP2_Production_Champion_Milestone_Report_20261109.pdf) |

### 快速啟動與運維

```bash
# 啟動雙機 TP=2（p26）
~/start-dsv41.sh
# 健康與代理狀態
curl -s http://127.0.0.1:8888/health; curl -s http://127.0.0.1:8889/proxy/status | python3 -m json.tool
# 全量回歸（乾淨重啟 + OmniScenario-1h + 解碼門檻 + 閒置尾段）
bash benchmarks/run_p26_fullreg.sh
# 多版本對照
python3 benchmarks/compare_fullreg.py --json out.json p26=p26_fullreg_20261221_1925:p26_fullreg p24=p24ack_fullreg_20261221_0150:p24ack_fullreg
```

---

## 參與貢獻與致謝

- **[BertholomusAI / TensorFold](https://github.com/bertholomus/TensorFold)**：原生 Zig TP=2 推論引擎、AOT CUDA 內核與 DSpark 投機解碼。
- **[Plus-Ten](https://huggingface.co/Plus-Ten/DeepSeek-V4.1-Flash-1017-TensorFold-EXL3-2.9bpw)**：序列校準 2.9bpw 骨幹與 6-bit LM Head / MTP 草稿頭。
- **[DeepSeek](https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash-1017)**：官方開源檢查點與 43 層 FP32 路由偏置權重。
- **[MiaAI-Lab](https://github.com/MiaAI-Lab/DeepSeek-v4.1-Flash-1017-2x-DGX-Sparks)**：上游參考修補 Patch 0048 原生工具串流。

## rank1 MALLOC_ARENA_MAX=4（2026-12-27）

**狀態：** 2026-12-27 16:37 起服務中（rank1 重啟一次，RestartCount 0）。binary 仍是 p26，唯一改動是 `scripts/rank1.sh` 多一行 `export MALLOC_ARENA_MAX=4`（commit `7b5c333`），讓 rank1 跟 rank0 設定一致。判定 **HOLD_NO_GAIN**（所有門檻通過、記憶體中性），擁有者決定保留（commit `92a8cba`）。

**機制（Node2 rank1 實測）：** 非主 glibc arena 8 → 3 塊（RSS 5.1 → 4.4 MiB）。這個設定管不到主 `[heap]`：一小時負載中仍從 0.147 漲到 1.406 GiB（對照收尾 1.401 GiB）。預期收益本來就只有幾 MiB，這階段記錄的是實測的「無收益」。

**證據**（`results/arena_r1_window_20261227_1628`，門檻在執行前已 commit 於 `5ca25e4`；對照 `results/memtrim_prodwindow_20261226_1307`，各一次）：
- 場景可用記憶體最低／中位：Node1 4.40／4.98 GiB（對照 4.38／4.90），Node2 5.74／6.43 GiB（對照 5.67／6.08）。收尾：rank1 heap 1.373 GiB（對照 1.401），Node2 可用記憶體 6.49 GiB（對照 5.89，多出的 0.6 GiB 未歸因）。
- 題庫 28/30（對照 28/30）、M2 23/28（23/28）、S1 工具 106/106、S5 看圖 68/68、S6 needle 7/8（對照 10/10；依比率門檻通過，少的一題未歸因）。主負載完成數 683（對照 639）；P0 TTFT p50 1.77 秒（1.65）、S3a 0.265 秒（0.243），都在門檻內。
- 切換前後輸出指紋 5/5、看圖 4/4。冷 prefill 8K 中位 2375 tok/s、32K 2471 tok/s；長 prefill 前 → 後 64K ×1.033、128K ×1.029、250K ×1.009。
- decode gate 通過：greedy 88.52、MTP 0.737、C2 117.33、C4 143.72、C8 157.64。崩潰、重啟、OOM 皆 0；無 `NCCL WARN`。
- 第一次時段（`results/arena_r1_window_20261227_1606`）沒有真正測到：rank1.sh 被寫成 0664，容器 exit 126，runner 自動回退。runner 已改為設 0775 並檢查 `test -x`（`91865b5`）。

**未結：** rank1 主 heap 每小時負載約漲 1.2 GiB，原因未明，由唯讀快照追查。

**回滾：** Node2 `~/.cache/dsv41-1214-logs/rank1.sh.bak.before-arena`（或刪掉該行 export），再跑 `~/start-dsv41.sh`。

## NCCL 瘦身（p26，2026-12-25/26）

**狀態：** 2026-12-26 13:15 起服務中（雙 rank 各重啟一次，RestartCount 0）。binary 仍是 p26（md5 `2534a882` / `79a3e243`），唯一改動是 `scripts/rank0.sh`、`scripts/rank1.sh` 在 `exec` 前多 3 行 export。來源是 MiaAI-Lab 1214 配方 v1.5.2 的 `ENGINE_NCCL_TRIM`。配方 tag `v2b2-p26-nccltrim`。

```
export NCCL_MAX_NCHANNELS=4
export NCCL_BUFFSIZE=2097152
export NCCL_PROTO=Simple
```

**機制（實測）：** 每個 rank 的 NCCL `/dev/zero` 共享記憶體映射 149 → 29，RssShmem 1.23 → 0.14 GiB；各 rank 使用的 HCA 上 RDMA qp 98 → 8、mr 386 → 26、cq 69 → 9。SUnreclaim 只少約 0.035 GiB，閒置增益中約 0.45 GiB 尚未歸因。

**證據**（每次執行前先 commit 門檻）：
- 服務中 binary 的 ABCCBA（`results/memtrim_abccba_20261225_1358`，門檻 `gates/memtrim_stage1_predeclared_gates.md`）：NCCL 瘦身 KEEP_CANDIDATE（閒置可用記憶體 +1.62 / +1.59 GiB，A/A 0.04；各臂輸出指紋 5/5；冷 prefill、decode、容量通過）。第二項 malloc 門檻（`MALLOC_ARENA_MAX=2`、MMAP/TRIM 131072）NO_GAIN（heap −0.2 GiB，在 A/A 內），不採用。
- 雙審查（`results/review_memtrim_nccl_20261226`）：Fable 5.2、Astra 6.3 皆 ADOPT_WITH_CONDITIONS，條件已寫入正式時段門檻。
- 正式時段（`results/memtrim_prodwindow_20261226_1307`，門檻 `gates/memtrim_nccl_prodwindow_gates.md`，判定 **ADOPT**，未觸發回滾）。對照 `results/p26_fullreg_20261221_1925`（同流程、同 binary，各一次）：
  - 切換前 → 切換後 60 秒閒置可用記憶體：Node1 4.89 → 6.80 GiB，Node2 6.80 → 8.44 GiB。
  - 一小時場景可用記憶體最低／中位：Node1 4.38／4.90 GiB（對照 2.82／3.54），Node2 5.67／6.08 GiB（對照 3.85／4.55）；兩台 swap 增量 0（對照 Node1 +11.9 MiB）。
  - 題庫 28/30（對照 28/30）、M2 23/28（23/28）、S1 工具 93/93、S5 看圖 54/54、S6 needle 10/10、S8 指紋 59/59；無 DSML 洩漏、無引擎錯誤。
  - 冷 prefill 8K 中位 2445 tok/s、32K 2431 tok/s；長 prefill 切換前 → 後 64K 2441 → 2449、128K 2344 → 2342、250K 2181 → 2196 tok/s。兩條 RoCE 線流量平均。
  - decode gate：第一次 C2 110.09 低於 111.36（其他項通過），重跑通過（greedy 88.1、MTP 0.737、C2 118.2、C4 148.7、C8 156.0）。對照組第一次 C2 也只有 107.0，屬已知 C2 波動，未歸因到本改動。
  - 崩潰、rank 重啟、OOM 皆 0；無 `NCCL WARN`。

**限制：** 正式時段數字都是單次對單次。主負載完成數較高（639 vs 562）與 TTFT 較低未歸因到瘦身。一小時後 Node1 heap 0.97 → 1.84 GiB、Node2 heap 0.27 → 1.40 GiB（收尾可用記憶體 4.86／5.89 GiB，仍比對照收尾高約 1.6 GiB）；是否屬正常工作集成長由 24 小時唯讀快照確認。負載中 ≥2350 MHz 時間 72.7 %（對照 81.7 %），未歸因。

**回滾：** Node1 `rank0.sh.bak.before-memtrim-nccl`、Node2 `rank1.sh.bak.before-memtrim-nccl`（或刪掉這 3 行 export），再跑 `~/start-dsv41.sh`。

## Engram token map 修正與解碼門檻（2026-11-11）

**映射檔修正。** 從 2026-10-27 起，啟動腳本傳給雙 rank 的是 `$KIT_DIR/dsv41_token_map.json`。這個檔是恆等映射（sha `d33e73ff…`），但 `engram.json` 是用壓縮映射建的（`token_map_sha256` = `de40bcdd…`），所以每次 Engram n-gram 查表都讀錯列。結果模型會把正確的程式碼（`__init__`、`async def`、`startswith`）當成錯字，反覆「更正」而陷入迴圈。現在雙 rank 都改讀 `~/.cache/dsv41-1017-rank-cache/dsv41_token_map.json`。`start-dsv41.sh` 啟動前會比對兩台的 sha，與 `engram.json` 不符，或 Node 2 的 `rank1.sh` 指向別的檔，就拒絕啟動。`post_reboot_verify.py` 開機後也會檢查同一個 sha。錯映射下學到的 NVMe Imprint 已移到 `~/.cache/dsv41-nvme-imprint.badmap_*`（兩台都是）。

**同引擎、同權重、冷磁碟快取，對照同樣冷快取的 learnfix 長跑：**

- 1 小時標準長跑：迴圈回覆 0/718（原 5/727）；把正確程式碼說成錯字的回覆 0（原 194）；HTTP 200 為 718/720（2 筆 429，原 727/728）；產出 243K tokens（原 247K）；TTFT p50 12.8 秒（原 13.2 秒）。
- 5 次中位數：取樣 61 → 67 tok/s；C2 總吞吐 102–107 → 115；C4 132–137 → 142；C8 150–153 → 157。
- 89 筆可配對請求（30 題題庫加壓測）合計 MTP 接受率 0.772 → 0.786。
- 冷快取 32K 插隊中位數 1.49 秒。以前的 0.64 秒是快取命中造成的，因為這項測試的 32K 長文沒有加 nonce。
- 單一 LRU 程式碼題 95 → 91 tok/s，MTP 接受率 0.80 → 0.74。原因是輸出從第 89 字元起就不同了：自適應深度多猜了（350 → 377），猜中的數量卻不變（281 → 279）。這不是引擎退步，MTP 草稿路徑也不讀 Engram。

**解碼門檻。** 不要只用一道題當門檻，單題速度跟著輸出內容走：9 道程式碼題的 greedy 在 79–96 tok/s、接受率在 0.64–0.80 之間。`benchmarks/run_decode_gate.py` 改取 9 題程式碼掃描的中位數，加上 C2/C4/C8 併發。測試走 8889、先等空檔，有外部流量的樣本直接剔除。達到 `benchmarks/gates/decode_gate_baseline.json` 的 95% 才算通過。目前基準（3 輪，每題波動 < 1 tok/s）是 greedy 中位數 88.10 tok/s、MTP 0.731、C2 117.3、C4 143.4、C8 157.1。只有在刻意的變更通過完整回歸後，才用 `--write-baseline` 重設基準。

## 歷程：切換到 DeepSeek-V4.1-Flash-1214（p21，2026-12-15）

自 2026-12-15 起改服務 **DeepSeek-V4.1-Flash-1214**。引擎仍是 p20（`out.p20`，engine 0d2b0be1b），啟動參數不變，只換資料。

- **權重：** [nixlab/DeepSeek-V4.1-Flash-1214-EXL3-2.9bpw](https://huggingface.co/nixlab/DeepSeek-V4.1-Flash-1214-EXL3-2.9bpw) @ `307f7d7c`（exllamav3 1.7.4、`mul1`、2.90 bpw、43 個 shard）。tensor 名稱與 1017 EXL3 相同，p20 引擎與 `tf-dsv41-rank-cache` 不需修改。與 1017 版的差異：多 4 個 `attn.compressor.ape`（引擎忽略）、MTP dense 為 4 bpw（1017 版 6 bpw）、MTP `gate.bias` 為 F16。
- **不用 Mia-AiLab v3 / LibertAIDAI 的原因：** 兩者把 `indexer.wk`、`engram.wkv`（Mia 另含 compressor）存成 F16，p20 預期 EXL3 trellis，載入時報 `MissingTensor`；Mia 的 74 個 patch 套不上 p20。
- **Engram：** `deepseek-ai/DeepSeek-V4.1-Flash-1214` @ `1589ebaa` 的 shard 47、48（sha256 `d2f2b00b…`、`56f2a0e3…`，兩台一致）。1214 的 Engram 表與 1017 不同。
- **Kit：** `~/dsv41-1214-kit` 以 symlink 共用 `dsv41-2m-kit` 的 kernel、RoPE、token map、`engram.json`；`vision/gate_bias_vl.safetensors` 是從 nixlab shard 抽出的 43 個 1214 `ffn.gate.bias_vl`。
- **Chat template：** 線上 template 與 1214 `encoding/encoding.py` 在 32 種組合下逐字相同；tokenizer 與 1017 相同。檢查腳本：`scripts/dsv41-1214/template_parity_check.py`。
- **Imprint：** 新目錄 `~/.cache/dsv41-nvme-imprint-1214`；1017 的快取保留供回退。
- **啟動：** `~/start-dsv41.sh` 現在啟動 1214（rank 腳本在 `~/.cache/dsv41-1214-logs/`）。對外 id：`DeepSeek-V4.1-Flash-1214-TF`、`DeepSeek-V4.1-Flash-TF`、`current`，OpenCodex 不用改。回退：`~/start-dsv41-1017.sh`。

### 1214 對 1017：ABBA 全量回歸

2026-12-15 依 1017、1214、1214、1017 順序跑四輪，每輪從空 Imprint 起跑（OmniScenario-1h、decode gate reps 3、10 分鐘閒置）。差異超過 A/A 帶 max(|r1−r4|, |r2−r3|) 才算數。資料：`benchmarks/results/abba_1214_20261215_1332/`。

- **1214 較好：** decode gate greedy 87.0 → 89.5 tok/s（+2.9%）、MTP 0.7309 → 0.7373、C2 +3.3%、C8 +1.4%；M2 依 effort 答對 22 → 24；主負載有效交付 +1.6%；S3a/S3b TTFT p50 −81% / −68%；S5 看圖 p95 −38%；負載中 ≥2350 MHz 時間 54% → 72%。
- **持平：** 30 題庫四輪都 28/30（同兩題錯）、tokenmap 4/5、看圖 4/4、迴圈率、完成數、429、記憶體下限（無樣本低於 3.0 GiB）、無崩潰／重啟／OOM。
- **較差或待觀察：** 需重算的 prefill +8.9%（1214 平行 tool call 較多，對話長得較快）。只在單一輪出現一次：1 次 DSML 外洩加 1 次 tool 參數無法解析（該回覆在 3000 token 截斷）、1 次單回覆 20 個 tool call、1 次 burst 中 P0 被拒。
- **注意：** runner 的 `quiet()` 重用了迴圈變數 `i`，第 3 輪沿用了第 2 輪的 Imprint，D1–D4 與 revisit 等快取相關項目不納入判定。
