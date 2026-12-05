# p20：DeepSeek 思考區塊依 close token 切分（2026-12-05）

## 變更
- 引擎：`dgx-spark-tp2-p20-thinksplit` @ `0d2b0be1b`（worktree `~/TensorFold-p20`），= p19 `f84acc98f`
  + ashhart `23b943cb5`（reasoning split 以模型的 close token 為界）
  + ashhart `cf6541ade`（decoder 在 close token 前插入分隔字元時，答案不被吞掉）
  + 測試檔依 p19 server API 調整（`render` 回傳 `[]u8`、`Out.open` 無 size、無 `token_bytes`）。
  Patch：`patches/0072-think-split-at-close-token-ashhart-23b943cb5-cf6541ade.patch`。
- rank0 執行 `out.p20`（md5 `f0bf180b`，sha256 `1f5b5ca0…`）；rank1 沒有變更。回退方式：`~/.cache/dsv41-1017-logs/rank0.sh.bak.p19` 換回後執行 `start-dsv41.sh`。
- Proxy 8889：audit 新增 `response_format` / `structured_valid_json` / `structured_leak`（patch 0073）。
- 兩節點新增 apt 凍結：`apt/99-spark-tp2-freeze` → `/etc/apt/preferences.d/`。

## 為什麼修
12-05 結構化輸出探測（`scripts/probe_structured_output.py`，共 20 個 case：json_object/json_schema × T0/T0.3 × thinking 開/關）：
- p19：合法 JSON 16/20。4 個失敗的 case 都是 thinking 開啟、且推理中照字面寫出 `</think>`。
- 從 token 層看（`scripts/probe_think_token_ids.py`）：模型真正的 special `</think>`（id 128822）出現在第 210 個 token。server 卻用文字比對，在推理中第一次出現 `</think>` 字樣時就切開，後面的推理全部漏進 `content`，結果是 HTTP 200 + stop 但 JSON 壞掉。沒有 `response_format` 的一般 chat 也會受影響。
- nuk3s 在 #48 所說的「json_object mask 允許 added token」缺口，本機不存在：`vocab.zig` 依 id 把所有 added token 標為 special 並拒絕。不支援的 schema keyword（如 `uniqueItems`）會回 400。

## 驗證
- 單元測試：`think_split_test` 7/7。server 全套 162/163；唯一失敗的 `late_system_test` 在 p19 基線同樣失敗（157/158），屬既有問題。
- 上線探測：20/20 合法 JSON；非串流與串流的 reasoning 都保留引用的 `</think>`，content 為完整 JSON。

## 全量回歸 p20 vs p19（同一腳本，不重啟）
| 項目 | p19 11-22 | p20 12-05 |
|---|---|---|
| 題庫 30 題 | 28/30 | 28/30 |
| Decode gate greedy / MTP | 88.0 / 0.7309 | 87.7 / 0.7309 |
| C2 / C4 / C8 tok/s | 115.09 / 146.79 / 159.16 | 113.46 / 147.46 / 158.56 |
| Gate 判定 | pass | pass |
| M1 / M3 / M6 | 20/20 / 13/13 / 7/7 | 20/20 / 13/13 / 7/7 |
| 主負載有效交付（排除 429） | 653/681 | 601/629 |
| 主負載 429 | 2 | 0 |
| 引擎失敗、DSML 外洩、工具參數無法解析 | 0 / 0 / 0 | 0 / 0 / 0 |
| S1 工具 OK | 79/79 | 93/93 |
| P0 探測 / TTFT p50 / p95 | 41/41 / 0.687 / 6.572 s | 41/41 / 0.517 / 5.607 s |
| S5 vision | 72/73 | 70/70 |
| S6 正確 | 4/6 | 5/6 |
| 220K needle | found，TTFT 183.3 s（情境內） | 情境內因 token 預算被略過；單獨重跑 found，TTFT 124.5 s，252,217 tokens |
| 記憶體最低 N1 / N2 | 3.22 / 3.59 GiB | 2.97 / 3.36 GiB |
| N1 swap 增量 | −29 MiB | +25 MiB |
| Crash / 重啟 / OOM | 0 / 0 / 0 | 0 / 0 / 0 |
| 負載下時脈 p50 / ≥2350 MHz 比例 / 最高溫 | 2372 / 60.9% / 78 °C | 2327 / 38.7% / 82 °C |

注意事項：
- 主負載完成數較少（699 vs 758），且 needle 在情境內被略過。原因是這次的 S1 長請求較多（83 vs 69），佔用了情境的 in-flight token 預算；12-05 晚間時脈也較低（p50 2327 vs 2372）。單獨重跑 needle 可通過。
- 開始前 Node1 swap 已用 2.0 GiB（11-22 為 0.62 GiB），這是長時間運行累積的，整場測試幾乎沒有增加（+25 MiB）；N1 最低可用記憶體 2.97 GiB 比 p19 低 0.25 GiB。
- Decode 數字落在 p19 的單次波動範圍內（C2 單次 110.5–114.8，p19 為 111.9–118.7），gate 判定 pass。
