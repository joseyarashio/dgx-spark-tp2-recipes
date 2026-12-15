# 1214 vs 1017 雙外部審查彙整（2026-12-15）

審查者：anthropic/claude-opus-5-5（finish=stop，377 s）、gpt-6-astra（finish=stop，128 s）。
原文：anthropic_claude-opus-5-5.md、gpt-6-astra.md。資料包：dossier_full.md（72K 字元）。

## 共識
- 兩位都建議退回 1017。理由是依「正向才保留」規則，目前沒有證據證明 1214 較好；不是證明 1214 較差。
- P1 品質「持平」只是沒有測出差異。這個題庫的檢定力不足以判定兩版相同。
- P3「主負載下降主要來自冷快取與 needle」尚未證實。1214 的平行工具呼叫讓 prompt 變長，這是模型本身的成本（M5 第 10 輪 40,974→57,751）。
- P6 不應讓 1214 冒用 1017 的名稱（alias）。
- P7 只在 1214 暖機後重跑不夠。需要兩邊都用空 Imprint、新的 RNG 種子，以 ABBA 順序比較。

## 營運者實查，更正審查意見
- Opus 第 2 節第 1 項的「同 run 內前綴快取遺失」不成立。依引擎 log：D2、D4 的 prompt 開頭與 D1 不同（system 與 user 前綴不同），未命中是測試設計造成。D1 的 followers 從進行中的 leader 共享，resumed at 26624，運作正常。1017 會命中，是因為 187 GB 歷史 store 裡已有同樣的固定文字。
- D3 turn 6 未命中：1214 的 turn 5（2055 tokens）kept 0，turn 6 kept 1，是第一次存入。1017 的 2048 應來自歷史 store。dossier 原本寫「同 run 內、未解釋」，這是錯的，已更正。Opus 的推測正確。
- Revisit B 不可比：1017 那筆是 effort=low，430 tok，以 tool_calls 結束；1214 那筆是 effort=high，3000 tok，以 length 結束。兩邊共用的 rnd 被執行緒以不同順序消耗。讀盤前約 19 s 的等待，1017 的 revisit A 也有（18.4 s）。
- Engram「47/48」是誤讀。原文是 shard 47 與 48 兩個檔案在兩節點 sha 都相同。
- Alias 實際影響：切到 1214 後，外部請求 32 筆全部是 model=current，沒有人用 1017 的名稱。目前風險是理論上的。
- NVMe 空間：/ 已用 1.8T／3.7T，兩個 Imprint 上限合計約 400 GB，容量足夠。

## 確認為真
- 1214 的工具 fan-out 變多：S1 單回應最多 9 個 call；M4 named/required 的 high 回 2 個 call。
- P0 TTFT p95 5.61→9.64 s，max 7.25→12.31 s。
- 收件停止後排空：23.7→139.7 s（主要是一筆 241K 的 S1 與 revisit B 的 3000 tok）。
- harness 的 imprint_files 數的是錯誤目錄；n2_swap_delta 顯示的是絕對值。兩者都要修。
