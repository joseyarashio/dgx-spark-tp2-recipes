# DeepSeek-V4.1-Flash 1214 vs 1017 A/B 審查：P1–P7、風險、保留判斷與驗證計畫

## 1. 逐項審查 P1–P7

### P1 品質持平：部分同意

**支持的證據**
- 30 題題庫兩邊都是 28/30，失敗題相同：
  - math_1_mod 兩邊都答 58 而判錯。
  - mmlu_6 兩邊都選 C，正解為 B。
- tokenmap 兩邊都是 4/5，同樣失敗在 name_main。
- vision 4/4，loop 0/48。

**統計檢定力不足**
- 28/30 的 Clopper-Pearson 95% 區間約 78%–99%。配對比較的不一致題數為 0，等於沒有任何可檢定的訊號。這個題庫分不出 93% 和約 80% 的模型。
- loop 0/48 的 95% 上界約 7.4%。loop_shadow 的 0/737 上界約 0.50%，這個數字才有一點參考力。
- M2 22/28 → 24/28，Fisher 檢定 p≈0.7，不能解讀為進步。
- vision 4/4 的 95% 下界約 40%，等於沒有資訊。

**營運者漏看的負面或變動訊號**
- M2 的 effort=none 由 4/4 降為 3/4。
- M4 valid 由 7/8 降為 6/8。none|low 由 `[stop,0,true,false]` 變成 `[stop,0,false,true]`。
- named function 的 tool_choice（function|high、required|high）回了 2 個 call。
- S1 的 finish=stop 由 34/83 降為 14/72，tool_calls 由 47 增為 57；單一回應最多 9 個 call。
- 「工具使用持平」不成立：行為明顯改變了。

**「測不到 agentic 增益」只說對一半**
- harness 的回合數是固定的（例如 M5 固定 10 turns），所以「回合數減少」的好處無從計分。
- 但同一個 harness 已經量到了成本面：M5 第 10 turn 的 prompt 為 57,751 vs 40,974（+41%）。

### P2 decode 持平：部分同意（隔離條件下同意）

**同意的部分**
- 隔離條件下的 decode 持平可以接受：greedy 89.36 vs 87.7，MTP 0.7373 vs 0.7309，C4 −0.9%，C8 −1.2%。
- 單筆差異確實是雜訊。同一 run 內同一 prompt 的三次重複就差到 14%：
  - 1214 prompt 1：95.50 / 83.79 / 95.23
  - 1214 prompt 8：82.37 / 71.63 / 82.66
- 兩模型的 greedy 輸出 sha 不同，生成文本不同，所以逐 prompt 比較本來就不是同一工作量。

**漏看的部分**
- 1214 gate 的 sweep 時脈較高。1214 多數列在 2424–2476 MHz，1017 多數在 2327–2424 MHz，粗估高約 2%。以時脈正規化後，greedy 的 +1.9% 約等於 0。
- C2 的 +6.7% 有一部分是 1017 那次偏低：113.46 比 gate baseline 117.32 低 3.3%。
- 隔離 decode 持平，不代表負載下的 decode 持平（見 P3）。

### P3 主負載下降主要來自冷 Imprint 與 needle：部分同意，「主要」目前未驗證

**支持的證據**
- S2 與 S3b 是天然對照組。兩邊每筆 uncached 完全相同（3,887 / 541），S2 的 completion 也相同（64/65），但每請求 decode tok/s 分別掉 40% 與 67%。這是外部爭用，不是它們自身的工作變重。
- 逐 5 分鐘完成數：前 3 個 bin，1017 為 333、1214 為 191；第 4–8 個 bin，1214 為 361、1017 為 337。落差集中在前 15 分鐘，涵蓋 needle 時段。
- 粗估 prefill 佔用（以約 2,200 tok/s 計）：
  - 1017：1.574M 個 uncached token 約佔 715 s。
  - 1214：2.141M 約佔 973 s。
  - 用剩餘時間預測 1214 的 completion 約 94.9k，實際 88.0k，殘差約 −7%。
  - needle 實際 prefill 速度只有 1,617 tok/s，所以殘差應更小。這是粗模型，不能排除也不能證明回歸。

**輸出沒有變長**
- 整體 completion/req 由 154.8 降為 144.5。
- M2 各 effort 的 reasoning token 全部變少。
- 例外是 S3b，48 → 74（+54%），來自 fan-out。

**漏看或說錯的地方**
1. +567K uncached 並非都來自冷 store：
   - needle 約 252K。
   - S4 增加約 265K（冷 tier 加 low tier）。
   - S1 每請求 uncached +4,174（+38%），但每請求 prompt 相近（118K vs 121K）。S1 是多回合 session，第 2 回合以後應靠同 run 內的重用。若第 2 回合以後也上升，就是 1214 平行工具呼叫造成的模型行為成本，不是干擾因素。目前未驗證。
2. M5 是同 run 內的現象：1214 第 5–8 turn 的 cached 卡在 24,576，prompt 卻漲到 32K–42K。這不是跨 run 的冷熱問題。
3. 同 run 內前綴遺失出現在多處（見第 2 節第 1 項），用「store 是冷的」解釋不了，除非重用只走 store。
4. 1017 基線被同一 RNG 種子污染。S4 的「unique」low tier 在 1017 有 19/21 命中，所以 1017 的數字對真實新流量偏樂觀。
5. 時脈偏向 1214，1214 的劣勢反而被低估。
6. revisit B 整段 347 s vs 31.5 s 沒有被討論。
7. 逐 bin 加總與 main_load_completed 對不上：1017 為 670 vs 699，1214 為 552 vs 567，binning 定義未驗證。

**結論**：「無法歸因於模型」可以接受；「主要是冷 store 加 needle」屬未驗證。至少 S1/M5 的提示膨脹是 1214 行為造成的真實成本。

### P4 記憶體與時脈較佳不屬於 1214 的性質：結論同意，機制說錯

**機制說錯**
- 1214 run 的 uncached prefill 多 36%，而 prefill 是算力密集的工作。「每秒做的事較少所以功耗低」沒有成立的證據。
- 更直接的干擾因素是起始溫度（45 vs 60 °C）與不同的環境溫度。

**記憶體差異不是工作量造成的**
- 負載結束 10 分鐘後的閒置 MemAvailable：n1 為 4.24 vs 3.48，n2 為 4.16 vs 3.50。
- 起始值幾乎相同（4.70/4.72、5.57/5.55）。
- 閒置差距約 0.66–0.76 GiB，與負載強度無關。較可能是 Imprint 索引或常駐中繼資料隨 store 大小而變（約 7.3k vs 約 0.3k 個檔案）。
- 未驗證。驗法：兩個 server 在閒置時比對 `/proc/<pid>/status` 的 RSS，以及 engine 的 Imprint 索引統計。

### P5 模板安全：部分同意

**支持的證據**：線上服務的 jinja 與 1017 的逐位元組相同；cmp.py 的 32 個案例中，兩個模板對官方 1214 encoding.py 都是 32/32 相符。

**漏看**
- 兩個模板的 sha 不同（7d135667 vs fdcec095），代表某些分支有差異，只是 32 案例沒有走到。
- 1214 的主打功能是平行工具呼叫，最該驗的正是以下路徑，目前都未驗證：
  - assistant 歷史中一則訊息含多個 tool_calls。
  - 連續多個 tool 結果。
  - tool_choice 為 none / required / named。
  - 含圖片內容。
  - 與 `--drop-reasoning-history --keep-last-n-reasoning 2` 的交互。
- 也未驗證 native engine 是否真的用這份 jinja 渲染。若 engine 有自己的 encoder，cmp.py 驗的就是錯的對象。
- 驗法：
  - `diff -u chat_template.jinja chat_template.jinja.nixlab`，針對每個差異分支補案例。
  - 拿 1214 run 中 S1 含 9-call 的實際請求，比對 engine 實際 token 與 encoding.py 的輸出。

### P6 評估期間使用 alias 可接受：不同意

**問題**
- 要求 1017 的客戶端會被靜默改成 1214。任何以 model 名稱分群的客戶端快取、評測或 log 都會混入兩個模型，違反「不混用基線」。
- 測試窗內已有 5 筆外部請求（100.87.189.81，合計 109.1 s wall），它們請求的是哪個名稱未驗證。
- 客戶端可能在不知情下收到平行或多個 tool call。M4 的 named function 已回 2 個 call。

**可接受的前提**
- 回應的 `model` 欄位如實回報 1214。
- access log 同時記錄「請求名稱」與「實際模型」。
- 評估窗封鎖非 127.0.0.1 的流量。
- 以上目前都未驗證。驗法：`curl` 以 1017 名稱打 8888 與 8889，檢查回應的 model 欄位與 proxy audit 紀錄。

### P7 不重啟、等 1214 暖機後重跑比較：不同意

1. 一小時的暖機對上數週累積的 1017 store，仍然不對等。
2. 用同一個種子暖機，只會讓 1214 也記住 harness 的提示，量到的是 harness 記憶，不是生產表現。
3. 仍然各只有一次 run，沒有 A/A 雜訊帶。
4. 1017 的 needle 是被跳過的，條件差異還在。
5. 環境溫度與外部流量都沒有控制。
6. 重跑 D1 只會重現「固定 codebase 的跨 run 記憶」，沒有資訊量。

正確做法需要重啟：兩邊都用空 store、用新種子、以 ABBA 順序跑（見第 4 節）。

## 2. 被忽略的風險或疑點（依嚴重度排序）

**1. 同 run 內前綴快取沒有被保留或重用（未解釋）**

1214 內有多處同 run 遺失：

| 項目 | 1214 | 1017 |
|---|---|---|
| D1 算過的約 30K codebase，接著的 D2 worker_0 | cached=0，TTFT 14.24 s | cached 26,624 |
| D4 bg_1 / bg_2 | TTFT 14.30 / 28.09 s，看似兩次連續冷 prefill | 1.01 / 2.11 s |
| D3 第 6 turn | 0 | 2,048 |
| S4 hit tier（共享層） | 28 筆中有 7 筆 cached=0 | 0/46 |
| 待機時 OmniBench prefill_8k_cached（同為 cached 4096） | TTFT 1.67 s | 0.89 s |

- D2 worker_1 到 worker_3 的命中，時間上符合「從 worker_0 進行中的 prefill 共享」，不像來自 D1 的保留。
- 營運者稱 D3 是「同 run 遺失、非跨 run 冷熱」，這也未驗證。1017 第 6 turn 的 2048 可能來自 187 GB store 裡歷史 D3 的固定內容（兩邊 D3 的 prompt token 數逐 turn 完全相同）。若是如此，1017 也從未在同 run 內重用，只是被暖 store 掩蓋。這對所有真實新流量都是延遲風險，與模型無關但會在 1214 部署後立刻顯現。
- 驗法：在兩個 run 的 engine log 中，查 D2 w0、D3 t6、D4 bg 的命中來源（disk_read 或 RAM），以及 store 寫入完成時間與 evict 紀錄。

**2. P0 與短請求延遲加倍**
- P0 TTFT：p50 0.517 → 1.08 s，p95 5.61 → 9.64 s，max 7.25 → 12.31 s。
- S3a 的 p50：0.183 → 1.026 s。
- P0 是優先級路徑，影響 SLO。歸因為「負載較重」目前未驗證；需看 P0 TTFT 與同時段 uncached prefill 的相關性。

**3. revisit B 被誤讀**
- 「19 s 才開始讀盤」不是 1214 特有。1017 的 revisit A 也是 fire 後 18.4 s 才讀盤（2110.8 → 2129.2）。
- 扣掉讀盤前的等待後兩邊相當：
  - revisit B：1214 為 27.9−19.2≈8.7 s，1017 為 9.39−0.2≈9.2 s。
  - revisit A：1214 為 10.4 s，1017 為 8.8 s。1214 的 prompt 多 4,382 token，約多 2 s，相符。
- 讀盤路徑本身持平，等待是兩邊都有、間歇出現的 admission/佇列現象，屬 engine 問題。
- 真正沒解釋的是 1214 revisit B 從 fire 到 done 共 347 s（2656.7 → 3003.7），1017 只有 31.5 s。可能是輸出長度或 decode 爭用，未驗證。需看 rows.jsonl 中 sess1_50k 的 completion token 數、finish 與各段時間。
- revisit A 的 prompt 51,290 vs 46,908，代表 session 歷史變長，符合 fan-out 的推測。

**4. 工具呼叫行為改變帶來的相容性風險**
- named 或 required 的 tool_choice 回 2 個 call。
- 單一回應最多 9 個 call，是否有重複的 name+args 未驗證。
- `parallel_tool_calls:false` 是否被遵守，未驗證。
- 依賴單一 call 的客戶端可能會壞。

**5. 1017 基線受種子污染**
- 未來所有用同一 harness、同一種子對照 1017 的比較都偏向 1017，而且不代表真實流量。

**6. 部署設定的疑點**

| 疑點 | 問題 | 驗法 |
|---|---|---|
| Engram 只有 47/48 sha 相符 | 第 48 個檔案是什麼？是兩節點不一致，還是 1017/1214 不同？ | 比對該檔的 sha 與用途 |
| exllamav3 版本 1.6.2 → 1.7.4 | 量化格式版本改變，但 AOT/cubins/RoPE 沿用 2m-kit 的 symlink | 比對 config.json 與 generation_config.json 的差異；數值驗證見第 4 節第 6 項 |
| engram.json 指向 2m-kit，rank1 用 dsv41-engram-1214 | 兩者是否一致 | 檢查 engram.json 的引用內容 |
| 兩個 Imprint store 並存 | 各自上限 186.26 GiB，NVMe 剩餘空間是否足夠 | `df -h` |
| 1017 store 在 12/5 run 結束時 7,410 個檔案，到 12/15 剩 7,212 | store 已被修改或逐出，退回後的 store 狀態並不等於 12/5 的基線 | 查 12/5–12/15 間的服務與逐出紀錄 |

**7. Harness 缺陷**
- 1214 的 `imprint_files` 計到錯的目錄。
- `n2_swap_delta_mib` 在兩個 run 都等於絕對值（270.4、932.8），不是差值；1214 的 swap_baseline n2=932.8，結束值也是 932.8。
- 「states」與「r0 files」單位不一致。
- 第一次 1214 run 為何重跑、結果在哪，dossier 沒有說明。那次 run 本可當作額外的一個樣本。

**8. 沒有 A/A 雜訊帶**
- 每個 arm 只有一次 run。
- burst2 開始時的 px_active 是 4 vs 7，同一腳本時點的負載狀態已經不同。

## 3. 保留／退回判斷

**建議 rollback 到 1017，同時保留 1214 的 kit 與 store，供受控重測。**

理由：
- owner 的規則是「正向才保留」。目前沒有任何指標證明 1214 正向：
  - 品質持平，而且檢定力不足。
  - decode 在時脈正規化後約 0。
  - model card 宣稱的回合數減少，尚未用任務層級指標量到。
- 同時存在未排除的負面訊號：
  - S1/M5 的提示膨脹。
  - P0 TTFT 加倍。
  - revisit B 347 s。
  - 工具 fan-out 的相容性風險。
  - alias 掩蓋了歸因。
- 退回時移除 alias。

若 owner 把「持平」解讀為「不是負向」，最多只能「暫不決定」。前提是先移除 alias（或讓回應的 model 欄位顯示 1214），並設定第 4 節的期限。

**會改成 keep 的條件**：
1. ABBA 對稱測試中，沒有任何主要指標劣於 A/A 雜訊帶；
2. 任務層級測試顯示 1214 每完成一個任務的工具回合數顯著較少，且成功率不低；
3. 擴充品質集無顯著退步；
4. 第 2 節第 4、6 項的相容與設定檢查全部通過。

## 4. 下一步驗證計畫

### 1. 離線鑑識（不重啟，約 1–2 小時）

**做法**
- (a) 在兩個 run 的 engine log 中，查 D2 w0、D3 t6、D4 bg_1/bg_2、S4 hit tier 中 cached=0 的筆數，找出命中來源（disk_read 或 RAM）、store 寫入完成時間與 evict 紀錄。
- (b) 從 rows.jsonl 把 S1 與 M5 的 uncached/req 依回合拆成「第 1 回合」與「第 2 回合以後」。
- (c) 查 sess1_50k 所有列的 completion token 數、finish 與 wall。
- (d) 檢查 9-call 與 named-2-call 回應中是否有相同的 name+args。
- (e) 核對逐 bin 加總與 main_load_completed 對不上的原因。

**通過標準（事先固定）**
- (a) 1017 的命中若來自 disk，同 run 遺失就歸類為「engine 的 RAM tier 不保留」，另開 engine stage，不計入模型。若 1017 是 RAM 命中，而 1214 在沒有 evict 紀錄的情況下遺失，就判定為 1214 設定缺陷，構成阻擋。
- (b) 1214 第 2 回合以後的 uncached/req 中位數落在 1017 的四分位距內，才算冷 store 造成；高於則記為模型行為成本（負向，除非第 4 項證明回合數抵銷）。
- (c) 依實際落點判讀：1214 的 completion 明顯多於 1017 就記為輸出變長；兩者相近、時間花在等待，就記為排程問題。
- (d) 重複 call 必須為 0。

### 2. 靜態設定與相容性（不重啟，約 1 小時，在現役 1214 上做）

**做法**
- 模板 diff，針對每個差異分支補 cmp.py 案例：多 call 歷史、多個 tool 結果、tool_choice 為 none/required/named、圖片、reasoning 丟棄。
- config.json 與 generation_config.json 比對 1017 與 1214。
- 查明 engram 第 48 個檔案。
- `df` 檢查 NVMe 空間。
- curl 驗證 alias 下回應的 model 欄位。
- 發送 `parallel_tool_calls:false` 與 named tool_choice 的請求。
- 修正 harness 的 imprint 目錄與 n2 swap 差值計算。

**通過標準**
- 新案例全部渲染一致，差異數為 0。
- config 沒有無法解釋的差異。
- engram 不一致有明確說明。
- 剩餘空間至少等於兩個 store 上限之和，或先把舊 store 封存。
- 回應的 model 欄位為 1214。
- `parallel_tool_calls:false` 時 call 數不超過 1。

### 3. ABBA 對稱全量回歸（需重啟，約 5–5.5 小時；重啟時間未驗證）

**做法**
- 依序跑 1017 → 1214 → 1214 → 1017。
- 每次都使用全新的空 Imprint 目錄，並改用從未用過的 RNG 種子。
- needle 在四次中狀態必須一致，不一致的那一對作廢重跑。
- proxy 在測試窗封鎖非本機流量，若有外部請求該次作廢。
- 起始條件用同一程序：待機到溫度讀數穩定後才開始，並記錄起始溫度。
- 每次都跑完整套：30 題、decode gate、1 小時情境。

**通過標準**（事先宣告的主要指標：main_load_completed、main_valid_delivery、P0 ttft_p95、S1 uncached/req、decode gate greedy 與 c8）
- A/A 帶 = max(|1017a−1017b|, |1214a−1214b|)。
- 任一主要指標的 1214 平均劣於 1017 平均且超過 A/A 帶，判為負向。
- 優於 1017 且超過 A/A 帶，才計為正向。

### 4. 任務層級 agentic 測試（附在第 3 項的各 window 後跑，需重啟，每個 arm 約 1 小時）

**做法**
- 以可自動判定最終狀態的 S1/M5 型任務，配對跑約 60 個。
- 使用線上服務的取樣參數（0.30 / 0.95 / 20）。
- 記錄成功與否、每完成一個任務的工具回合數、每任務的總 token 數與 wall。

**通過標準**
- 正向：回合數配對 sign test p<0.05 且 1214 較少，成功率點估計不低於 1017，McNemar 檢定無顯著下降。
- 負向：成功率顯著下降，或每任務 token 增加而回合數沒有減少。

### 5. 品質檢定力擴充（附在第 3 項，需重啟，每個 arm 約 1–2 小時）

**做法**
- 使用 300 題以上的配對題集。是否已有這類題庫未驗證，需指定檔案。
- 加上 M4 的 tool_choice 矩陣，每格重複 10 次以上。

**通過標準**
- McNemar p<0.05 且 1214 較差，判為負向；否則判為持平。
- tool_choice=none 的「無 content」比率，以配對方式比較，不得顯著較高。

### 6. 數值正確性：新量化版本（需停服或另有記憶體；可行性未驗證；約 2 小時）

**做法**
- 準備固定文本集（例如 50 段，每段 512 token），以 teacher-forcing 方式比較：
  - native engine 對 exllamav3 1.7.4 參考實作（1214）的 logits KL 與 top-1 一致率。
  - native engine 對 exllamav3 1.6.2 參考實作（1017）的同樣指標。

**通過標準**
- 1214 的 KL 與 top-1 一致率不劣於 1017 對應的實測值，以 1017 實測值為基準，不另設固定門檻。