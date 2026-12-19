## 1. 逐項審查 A1–A5

### A1（decode 問題已定案）：部分同意

**結論**：這次 ABAB 是在閒置、已冷卻、無外部流量的條件下跑的。在這個條件下，可以說 x3gm 的 decode 沒有大於約 2% 的退化，也沒有可測到的增益。它無法推論到負載中的狀態，所以不能稱為「已定案」。

**關鍵證據**
- C4 各 rep：p20 r1 [143.3, 143.0, 142.1]、r3 [147.9, 150.1, 149.0]；x3gm r2 [146.1, 143.4, 148.2]、r4 [151.6, 148.2, 148.3]。
- 同一個 binary 在兩個時段之間差了 5.98（r1→r3，約 4.2%）。這個差距大於兩個 binary 之間的差距，所以時段或順序效應比 binary 效應大。
- 粗略效應估計：(146.13 + 148.34 − 143.01 − 148.99) / 2 = +1.24（+0.8%）。
  - 若假設線性漂移，ABAB 中 B 臂會多吃一個時間步。以 r1→r3 估出每步約 +2.99，校正後約 −1.75（−1.2%）。
  - 只有 4 個點，無法區分「線性漂移」和「r1 首臂效應」。合理的表述是 C4 效應落在約 −1.2% 到 +0.8% 之間，與 0 無法區分。
- C8：x3gm 平均 157.88，p20 平均 157.745，差 +0.09%，線性校正後約 −0.3%。可視為相同。
- greedy 89.14/89.45 vs 89.23/88.9；MTP accept 四臂都是 0.7373。

**漏看或說錯之處**
1. 「141.97 落在 r1 的 rep 範圍 142.1–143.3 內」不正確。141.97 低於 r1 的最小值 142.1。差距只有 0.13，實務上可以說「與 r1 相當」，但不能說「在範圍內」。
2. 原 HOLD 的 C4 理由是「in-run（滿載回歸中）FAIL，idle 重測 PASS，狀態不對稱」。本次 ABAB 四臂全在 idle 冷卻狀態下測，等於只補齊了 idle 這一側。x3gm 在 in-run 狀態下的 C4 141.97 和 C8 150.92–156.89，至今沒有同狀態的 p20 對照。C8「低於 p20」那條，現在只能說「單一 p20 樣本 158.86 的比較不成立」，不能說 x3gm 在負載下不比 p20 低。
3. 判定規則用 mean(x3gm) ≥ min(p20)，偏向 KEEP。以本次數據為例，x3gm 即使比 r3 慢約 4%，只要不低於 r1 的 143.01 仍會通過。所以規則通過的意義僅是「沒有大於 p20 自身時段變異的退化」。
4. MTP accept 四臂完全相同到第 4 位小數，暗示 9 個 sweep prompt 的 greedy token 序列可能逐 token 相同。這對判斷 x3gm 的數值影響很有用，但 sweep prompt 是短 prompt，不涵蓋 S4 的 2K–22K 前綴。是否逐 token 相同屬 unverified：比對四臂 run_decode_gate.py 輸出 JSON 的每 prompt 輸出文字或 hash 即可確認。

### A2（220K needle 冷 prefill 增益）：部分同意

**結論**：方向成立，幅度比 operator 說的略小。
- x3gm 平均 TTFT 119.93 s，p20 平均 131.74 s，x3gm 快 9.0%。各配對範圍 6.2%（r1 vs r4）到 11.5%（r3 vs r2）。說「符合 +10–13%」偏樂觀，應寫「約 6–12%，落在 round3 範圍下緣」。
- 兩個 x3gm 值都小於兩個 p20 值，但每臂 n=2，排列檢定最小 p = 1/6，統計上不顯著。支持這個結論的主要是它與 round3 A/B 方向一致。

**漏看之處**
1. p20 兩次 TTFT 相差 7.1 s。r3 的時脈佔比最高（77.7%）卻最慢，表示 needle TTFT 不是時脈主導，原因未解釋。
2. 只測了冷 prefill。暖 prefill（Imprint 命中）和混合負載下 prefill 與 decode 交錯的情況都沒有數據。
3. r4 needle 期間 n2 最低可用記憶體 5.1 GiB，是四臂最低（其他為 5.35/5.42/5.46）。單一樣本無法判斷是否與 x3gm 有關。但在正式負載（100K–200K 的 S1 session 同時在跑）下，252K 冷請求的記憶體餘裕沒有測過。

### A3（DSML 規則是空泛通過，外洩問題未解）：同意，但 operator 低估了這個結果的含義

**結論**：同意 ABAB 對外洩率沒有任何鑑別力。不過「0 外洩」本身就是重要證據：p20 在探針上也是 0。這表示探針條件和 OmniScenario 條件之間存在決定性差異，而這個差異是兩個 binary 共有的。

**證據**
- 每個 binary 有 192 個暖請求（imprint_old + own_arm，各 48 × 2 臂）。
  - 若探針條件與 x3gm 情境的 20.9% 相同：P(0/192) = 0.791^192 ≈ e^−45。
  - 若與 p20 歷史 ~4.5% 相同：0.955^192 ≈ 1.4e−4。
- 所以探針條件下兩個 binary 的外洩率都顯著低於情境。重點是找出條件差異，不是比較 binary。

**漏看或說錯之處**
1. 探針可能測不到外洩。它只檢查 `content` 是否含 DSML 字串。`tool_calls` 欄位有記錄在 rows 裡，但 summary 沒有彙總。若非串流路徑在無 tools 請求時仍把 DSML 解析成 tool_calls，或將其剝除，探針會漏計。finish 分佈只有 stop/length、沒有 tool_calls，是反面跡象，但不足以排除（伺服器可能仍回報 stop）。
   - 驗證：`jq '[.rows[]|select(.tool_calls>0)]|length'` 對四個 probe JSON；並列出所有 `finish=="stop"` 且 `completion_tokens<250` 的 rows 的 content 開頭。情境中外洩的 rows 全是 stop，長度 56–216 tokens。
2. operator 比較的對照組是挑過的。歷史上 x3gm 以前的全部 S4 run 合計 57/951 = 6.0%，不是 10/220。結論方向不變，但對照組應使用全部歷史。
3. Fisher p = 2.3e−06 假設每個 request 獨立，不成立：情境 RNG 種子固定為 20261115，每 run 的 S4 prompt 序列大致重複，同一 Imprint state 被反覆命中。獨立單位應接近「run」。
   - run 層級看：兩個 x3gm run（10/67、18/67）是 19 個 run 中最高的兩個，排列 p ≈ 1/C(19,2) ≈ 0.006，仍顯著。
   - 但它們也是時間上最新的兩個 run，與 Imprint 累積和時間趨勢完全混淆。x3gm 自身也從 10/67 升到 18/67。
4. 探針的 imprint_old 和 own_arm 使用同一組 48 個 spec 與 seed，四臂也相同。有效獨立樣本數低於 192。

### A4（時脈佔比下降不是 x3gm 造成）：部分同意，引用的證據有誤

**結論**：「無 binary 規律」可以接受；「r4 佔比最低但 C4 最高」是錯的。
- C4 平均最高的是 r3_p20（148.99），r4 是 148.34。r4 只有單一 rep 最高（151.6）。
- 時脈統計涵蓋整臂（約 17–19 分鐘，含 probe 和 needle），不是 decode gate 的時窗，不能用來解釋 C4。

**漏看之處**
- 平均功耗有一致的 binary 規律：x3gm 兩臂在兩個節點都較低（n1 52.9/50.4 vs 54.1/57.2；n2 52.8/49.4 vs 53.3/55.9）。可能只是 needle 較短（少約 10–15 s 高功耗）和取樣數較少（511/514 vs 521/528）造成，但 operator 沒有提到。
- 每個 binary 只有 2 個樣本，佔比範圍 51–78%，只能說「變異大到無法看出 binary 效應」，不能說「排除 x3gm」。
- 原 HOLD 所指的 governor 以 board thermal_zone 最大值觸發 PANIC 89 °C（當時 GPU 只有 80 °C），這次沒有處理，也不在 ABAB 範圍內。

### A5（建 S4 條件重現器，期間 x3gm 繼續服務、不 release）：方向同意，順序和服務決策需修正

1. 在花約 4 小時跑重現 ABAB 前，有幾個只需數分鐘到 30 分鐘的檢查，可能直接定位原因或改變設計（見第 2 節第 0 階段）。
2. operator 列出的差異漏了以下幾項：
   - **X-Priority**：探針固定 1。情境中 priority 2 的外洩率是 9/22 = 41%，priority 1 是 9/45 = 20%。
   - **proxy 和 client 連線共用**：情境中 S4 與帶 tools 的 S1/S3b 可能共用同一個 client。
   - **prompt_tokens 比對**：外洩 rows 是否與同 prompt 的非外洩 rows 不同，可直接檢查請求層級是否被注入了 tools schema。
   - **slot 重用**：前一個佔用 slot 的是否為帶 tools 的請求。
3. 「co-running tools traffic 無法區分」只在情境內部成立：49/49 的非外洩 row 也有 tools 在途。但在情境與探針之間，它是最強的候選差異，因為探針中完全沒有 tools 流量。operator 太快排除了這一項。
4. 外洩出的工具名稱（bash 22、read_file 7、grep 4）全部來自 S1/S3b 的 TOOLS 清單，而 S4 請求從未送過這些 tools。這與「跨請求污染」（KV/prefix cache 錯配、batch 內 attention mask、proxy 注入）相容。也可能是模型對常見工具名的幻覺。這個區分決定問題的嚴重度，必須用 canary 測試（見第 2 節）。
5. 在證據指向 x3gm 可能將外洩率提高 3–4 倍的情況下，維持 x3gm 服務需要附加條件。可直接從正式流量量測，見第 4 節。

---

## 2. 外洩重現測試設計

### 第 0 階段：低成本定位（合計約 1–1.5 小時，不需重啟換 binary）

| # | 檢查 | 指令/方法 | 判讀 |
|---|---|---|---|
| 0a | 探針是否漏計 | `jq` 對 r1–r4 probe JSON 計數 `tool_calls>0`；列出短 stop rows 的 content | 若有非零值：探針判定方式錯誤，ABAB 的 DSML 結論作廢需重算 |
| 0b | 請求層級是否被注入 | 從 p22_x3gm_fullreg_20261219_1236 的 scenario JSON，依 (corpus, effort) 分組比較外洩與非外洩 rows 的 `prompt_tokens` | 外洩 rows 的 prompt_tokens 若較多：有東西（如 tools schema）被注入，與 binary 無關 |
| 0c | 兩個 binary 長前綴數值是否相同 | 在 x3gm 與 p20 上，以 greedy（temperature 0）對 shared_2000/12000/22000 的 S4 prompt 輸出 top-k logprob 或前 N token，逐一比對 | 若逐位元或逐 token 相同：x3gm 在單請求下不可能改變分佈，嫌疑只剩 batch/併發路徑 |
| 0d | 正式流量實測 | 從 proxy log 統計無 tools 請求回應中的 DSML，分為 x3gm 上線前後兩段 | 直接取得正式環境比率（目前 unverified，視 log 是否保留 content） |
| 0e | 單獨重放外洩請求 | 在 x3gm idle 下，以串流、無 seed 重放 p22 fullreg 的 18 個外洩 S4 請求（相同 messages/effort/max_tokens/priority），每個 20 次，共 360 次，conc 4 約 30 分鐘 | 若仍為 0：外洩需要併發負載，下一步做因子拆解；若重現：直接進入單因子比對 |

### 第 1 階段：條件拆解（只在 x3gm 上跑，因為外洩率較高、所需樣本較少）

這個階段以 OmniScenario 本身作為背景負載，而不是用探針模擬，以保留「N=7、~30% 帶 tools、100K–200K session」的真實條件。額外加一條只送 S4 的 closed loop（conc 1，兩臂相同），用來提高 S4 樣本數。

依序關閉單一因子，各跑約 40 分鐘：
- (i) S4 改為非串流
- (ii) S4 帶 seed
- (iii) S4 固定 priority 1
- (iv) 背景負載移除所有帶 tools 的場景（S1/S2/S3b）

**Canary**：在 S1/S3b 的 TOOLS 清單中加入一個唯一、不可能出現在訓練資料中的工具名（例如 `zq_canary_7f3a`）。若 S4 外洩內容出現這個名稱，即證實跨請求污染。此時問題的嚴重度從「格式錯誤」升為「請求隔離失效」，且與 binary 無關。

### 第 2 階段：binary 比較 ABAB（p20 / x3gm / p20 / x3gm）

**條件**
- 第 1 階段找到的可重現條件；若第 1 階段未完成，用完整情境加 S4 注入 loop。
- 串流、無 seed，priority 依情境分佈。
- 每臂開始前，從同一份 snapshot 還原 Imprint，避免前一臂學到的 state 帶入下一臂。
- 情境 RNG 種子四臂相同，形成成對的 prompt 序列。
- 外洩定義：content 含 DSML 字串，或無 tools 請求回傳 `tool_calls>0`。

**每臂樣本數**
- 要偵測 20.9% vs 4.5%，單尾 α=0.05、power 0.9，在獨立假設下每臂約需 70；雙尾則約 85。
- 考慮同一 run 內 prompt 重複和 Imprint 共用的叢集效應，設計效應取 2，每個 binary 約需 170 個暖 S4 樣本，即每個 arm-rep 約 85。
- 若要偵測 2 倍差異（例如 6% vs 12%），每個 binary 需約 400，此設計不足以偵測這麼小的差異，需事先聲明。

**事先判定規則**（全部以比率表示，不寫死絕對數）
1. **有效性**：兩個 p20 臂合計外洩率必須大於 0，且不低於 p20 歷史比率的 1/4（6.0% / 4 = 1.5%）。否則判定「條件未重現，測試無效」，不得作為 KEEP 的依據。
2. **x3gm 判為負面**：以兩個 AB 配對分層的 CMH 檢定，單尾 p < 0.05，且兩個配對中 x3gm 的比率都高於同配對的 p20。結果：revert 到 p20（依 owner 規則，負面即 revert）。
3. **x3gm 判為中性**：p ≥ 0.05，且 x3gm/p20 比率比的 95% 上界 < 2。結果：外洩不歸因於 x3gm，x3gm 可進入 release 評估。外洩缺陷本身另案處理。
4. **其他情況**：判定不確定，預先宣告最多追加一組 AB 配對，之後依相同規則判定；若仍不確定，視為 HOLD 並維持 p20 對外。

**預估時間**
- 每個 arm-rep：S4 注入後約每 20 秒一個，加上情境本身的 S4，約 40–50 分鐘取得約 85 個樣本；另加重啟、md5 驗證、冷卻約 5 分鐘。
- ABAB 合計約 3.5–4 小時。
- 第 0 階段約 1–1.5 小時，第 1 階段約 3 小時（4 個因子），整體約 8 小時。

---

## 3. 被忽略的風險（依嚴重度排序）

1. **跨請求污染**（與 binary 無關，可能最嚴重）。無 tools 請求輸出了其他請求才有的工具名。在 p20 和更舊的 binary 上也有約 6% 的外洩率。若 canary 證實，代表 KV/prefix cache 或 batch 隔離失效，屬資料隔離問題，影響整個服務，不只是格式問題。
2. **正式環境目前正以 x3gm 服務，外洩率可能約為 3–4 倍**，且尚未歸因。對 agent 端點而言：
   - 無 tools 請求在 content 中收到原始 DSML，client 會把它當作最終答案顯示或解析。
   - 有些 agent 框架會從文字中解析工具呼叫，可能誤執行例如 `bash` 指令（`ls -la; find ...`）。
   - 情境中 effort=none 的外洩率是 14/40 = 35%。
   - 若證實由 x3gm 造成，它是 release blocker：decode 沒有增益，只換到約 9% 的冷 prefill，不足以抵消這個退化。即使與 x3gm 無關，這個缺陷本身也應該在 release 前加上伺服器端防護：無 tools 請求時遮罩 DSML 特殊 token，或攔截並改寫輸出，使其在 log 中可見。
3. **負載下的效能沒有同條件對照**。x3gm 在 in-run 狀態的 C4 141.97、C8 150.92–156.89，沒有對應的 p20 數據。
4. **252K 冷請求在負載下的記憶體餘裕**。r4 needle 時 n2 最低 5.1 GiB，已在 idle 條件。加上 100K–200K 的 S1 session 後未測。
5. **Imprint 跨 binary 混用**。正式 Imprint 從未清除，裡面混有兩個 binary 學到的 state，ABAB 的 own_arm prime 也寫入了正式 Imprint。結束後的 state 數未回報。若兩個 binary 的 prefill 數值不同，restore 另一個 binary 產生的 state 的影響未知。外洩率隨時間上升（x3gm 10/67 → 18/67）可能與此有關。
6. **自動判定器偏向 KEEP**：mean 對 min 的比較、DSML 判準空泛，卻以 KEEP 結束並保留 x3gm 服務。日誌末尾有「Triggered job ... Next run 21:13」，這個排程 job 會做什麼是 unverified，需查該 job 定義（21a0a9e9a69a），確認不會自動重跑 ABAB 或切換 binary。
7. **Governor 觸發邏輯**：以 board thermal_zone 最大值觸發 PANIC 89 °C，與 GPU 溫度脫鉤。這個問題未解決，可能在負載下造成誤降頻，進而混淆所有效能比較。
8. **30 題品質 28/30（錯 math_1_mod、mmlu_6_calc_circuit）**，沒有同 session 的 p20 對照。是否為 x3gm 的退化屬 unverified：需以同 session 的 p20 跑 full_eval 30 題並比對單次 JSON。
9. **Burst1 有 5 次慢速 429（15–25 s）**，B 臂沒有，原因未解釋，ABAB 也未覆蓋。

---

## 4. 判斷

**HOLD**：不 release，不更新 README。ABAB 只清除了 idle 狀態下的 decode 疑慮，加上 needle 的方向證據。DSML 判準是空泛通過；原 HOLD 中的負載下 C4/C8 不對稱和外洩問題都還沒處理。

**服務選擇**：建議以第 0 階段的 0d（正式流量 DSML 比率）作為事先宣告的觸發條件。若 x3gm 上線期間的無 tools 外洩率在 run 層級或 CMH 檢定下顯著高於 p20 時期，立即 revert 到 p20。在 0d 有結果之前，只有在加上無 tools 時的 DSML 遮罩或攔截後，才繼續以 x3gm 服務；否則以 p20 對外較穩妥，因為外洩的證據強度（run 層級 p ≈ 0.006）高於 x3gm 的效能證據（decode 無增益，needle n=2）。

**改變判斷所需的證據**
- **改為 release**：
  - 第 2 階段在有效條件下得到「中性」判定，即比率比的上界 < 2；
  - 負載狀態下 C4/C8 有同 session 的 p20 對照，且未退化；
  - 第 1 階段的 canary 排除跨請求污染，或者污染已修復且與 binary 無關；
  - 30 題同 session 對照未退化。
- **改為 revert**：
  - 第 2 階段判定為負面；或
  - 0d 顯示正式流量中 x3gm 的外洩率顯著較高；或
  - 0c 顯示 x3gm 在長前綴下 logits 與 p20 不同，且第 1 階段證實外洩與 prefill 數值有關。
- **維持 HOLD 但問題轉移**：canary 證實跨請求污染時，binary 的比較應暫停，先修復隔離問題；兩個 binary 都不應 release。