## 1. 逐項審查 P1–P7

### P1 品質相當、現有測試無法測出 agentic 增益：部分同意

**關鍵證據**
- §8：題庫皆為 28/30，且同樣錯在 `math_1_mod`、`mmlu_6_calc_circuit`。
- §9：tokenmap 皆為 4/5、vision 皆為 4/4；48 題 loop 測試皆為 0 次循環，平均輸出 1364→1367 tokens。
- §4、§5：M2 正確數 22→24/28，但 `none` effort 從 4/4 降到 3/4。
- §4：M4 valid 7/8→6/8；主負載有效交付 601/629→494/510。

**漏看或說錯**
- 「這批題目結果接近」成立；「品質等價」尚未證明。相同總分不代表所有能力、失敗率或實際任務成本相當。
- M2 有改善，也有局部退步；需逐題配對，不能只報淨增兩題。`finish=stop` 也不等於答案正確。
- 測試不是完全看不到 agentic 行為：§10 已測到 fan-out 改變。但尚未測得實際任務成功率、總工具次數、往返次數及端到端成本的改善。M6 更明確是 **mock loop fallback**，不能當作真實工具工作流收益。
- S5 的 54/55 包含一個 429，不能直接說是視覺答錯；同樣不能忽略其交付退步。

**統計能力**
以下由 dossier 樣本數計算，採單側 95% 精確二項界限，且只在樣本獨立、同分布的假設下成立：
- 0/48 循環：真實循環率上界約 **6.05%**，不是「循環問題已排除」。
- 30 題沒有新增配對失敗：新退步事件率上界約 **9.50%**，仍不能證明一般品質等價。
- vision 4/4：成功率下界僅約 **47.3%**。
- scenario 的 0/737 loop shadow，若勉強視為獨立樣本，上界約 **0.41%**；但重複情境、共享歷史與同一場負載存在相依性，不能當作 737 個獨立能力測試。

一般化品質與 agentic 增益均為 **unverified**；需逐題配對品質測試，以及具真實工具結果、可驗證任務終點的多輪測試。

### P2 Decode 相當，單請求差異不應當模型效果：部分同意

**關鍵證據**
- §6：greedy 87.70→89.36 tok/s；MTP acceptance 0.7309→0.7373；C2 113.46→121.06；C4 147.46→146.16；C8 158.56→156.59。
- §8：不同內容、溫度的單請求差異方向不一致；每項僅一筆 384-token 請求。
- §10：負載下 S2 每請求 decode 中位數 23.5→14.1，S3b 34.7→11.5，S4 15.6→8.3 tok/s。

**漏看或說錯**
- 同意單樣本不能建立 checkpoint 因果效果；但同樣不能以單次 gate 小幅正增益證明等價。
- MTP 的 +0.9% 是接受率的相對變化，不是直接測得 MTP 吞吐提升；絕對變化為 **0.64 個百分點**。
- 負載下的 `completion/(wall-ttft)` 包含 decode 期間的停頓、資源競爭，不是純 decode kernel 速度。較冷快取可以透過額外 prefill 間接降低它，但仍須量化，不能直接免責。
- 1214 gate 的時脈條件較有利；greedy 各題 SHA 也與 1017 不同。因此整體 +1.9% 不能解讀為同樣工作量的純執行成本改善。
- §6 的 gate `baseline` 為 88.1、117.32、143.43、157.06 等，**不是本次指定 1017 run 的數值**。來源為 **unverified**；需查產生 decode gate JSON 的程式及 baseline 設定。`pass` 不能取代對單一基準的直接比較，也不能斷言這些來源一定是混合峰值。

### P3 主負載下降主要是冷 Imprint 與 needle，不能歸因模型：部分同意

**關鍵證據**
- §2：1017 使用歷史約 187 GB store；1214 起始僅 53 states。只有 1214 執行 needle，且多了五筆外部流量。
- §10：未快取 prefill 總量 1,573,678→2,140,537，增加約 36%。
- S4「low」：1017 僅 2/21 無快取；1214 為 24/24。固定 RNG 使 1017 的所謂 unique corpus 並不真正冷。
- 相同 37 分鐘收件窗口內，main-load completed 699→567，下降 **18.9%**。

**漏看或說錯**
- 「不能單獨歸因權重」正確；「主要由這幾項完全解釋」則是 **unverified**。
- 1214 多出的未快取量約 567K；252K needle 並非全部差額。第二個五分鐘區間下降最明顯，符合 needle 干擾，但其餘時段也不能因此略過。
- 1214 收件停止後排空耗時約 **139.7 秒**，1017 約 **23.7 秒**。這是服務行為變差的觀察，不只是總執行時間較長。
- S2 每請求 prompt 與 uncached 皆相同、輸出約 64→65，速度仍下降。這不證明純 decode 退步，卻要求解釋全域資源競爭。
- 輸出變長不是全面現象：S1 completion/req 648→484，S6 3711→3161；但 S3b 48→74，且雙工具回應由 2/50→15/39。不能以總輸出量下降排除局部工作量膨脹。
- S1 的 `tool_calls` 結束比例 47/83→57/72，且 1214 出現單回應九個 calls。M5 最後一輪 prompt 40,974→57,751。模型行為可能增加工具結果回填與後續 prefill。
- 平行工具呼叫若由 checkpoint 引起，就是部署效果的一部分，不是可從決策中扣除的外部混淆。模型卡宣稱減少往返，不代表此 harness 已實現該收益。
- 冷 prefill 資料也不一致：15,148-token 測試 2127.1→1996.9 tok/s；61,308-token 測試 2211.2→2237.4。兩者都只是單樣本。

完整歸因為 **unverified**；需對兩臂 `scenario/rows.jsonl`、`events.jsonl`、`telemetry.jsonl` 做逐請求時間線對齊，補測排隊、restore、prefill、decode 與工具工作量。

### P4 記憶體與時脈較好，但未必是模型特性：同意

**關鍵證據**
- §10：MemAvailable 最低值 n1 2.969→3.753 GiB、n2 3.356→3.847 GiB；十分鐘 idle 後也較高。
- loaded clock ≥2350 MHz 比例 38.7%→76.1%；最高溫 82→80°C。
- §2：起始 GPU 溫度 60→45°C，環境不同；兩次工作量與 store 熱度不同。

**漏看或應補充**
- 不能由記憶體可用量推論 checkpoint 本身更省記憶體，也不能把較高時脈當作效能提升證明。
- §4 的 n2 swap delta 932.8 MiB 與 §5 的起始 baseline 932.8 MiB 相矛盾；§10 原始 telemetry 指出兩臂 n2 都持平。應報原始起訖差，不使用錯誤 summary delta。
- 是否因較低功耗、較少工作量而改善，為 **unverified**；需同工作量、同熱條件的 telemetry 比較及功耗量測測試。

### P5 沿用舊 template 安全：部分同意

**關鍵證據**
- §1：`ours.jinja` 與 1017 byte-identical。
- `cmp.py` 對 32 個離線案例與官方 1214 `encoding.py` 比對，兩個 template 均為 32 match、0 diff。
- tokenizer.json 相同；tokenizer_config.json 僅 chat_template 不同。

**漏看或說錯**
- 這支持「已測的 32 種輸入編碼相容」，不支持無條件安全。
- 線上套用 `--drop-reasoning-history --keep-last-n-reasoning 2` 後，多輪、平行 calls 與工具結果歷史是否仍同碼，為 **unverified**。
- D3 cache miss 不是 template 出錯的證據，但使 token-prefix 實測更重要。不能只用 prompt 長度相同推論 prefix 相同。
- 應擴充 `cmp.py`，重播實際 D3、M4、M5 與 S1 fan-out 歷史，並測試線上送進引擎的 token IDs 是否與官方編碼一致。

### P6 評估時保留 1017 alias 可接受：不同意目前做法

**關鍵證據**
- §1：請求 `DeepSeek-V4.1-Flash-1017-TF` 實際取得 1214。
- §2：1214 測試期間有五筆外部請求。
- §3：測試後「1214 left serving」。

**漏看或說錯**
- 這不是完全隔離的評估；既有客戶端可在名稱不變的情況下被切到新 checkpoint。
- alias 混淆請求歸屬、服務版本與 rollback 驗證。沒有證據顯示五筆流量一定使用 alias，但其實際路由為 **unverified**；需查 proxy audit 的 requested model，並以 checkpoint manifest 核對 served model。
- alias 沒有被證明造成吞吐下降；風險在版本識別與評估污染，而不是名稱本身的運算成本。
- 只有隔離流量、逐請求記錄 requested/served model、明確告知映射的評估環境，才可考慮暫時保留。

### P7 不重啟，暖機後重跑一小時與 D1：部分同意

**關鍵證據**
- D1 leader cached 26,624→0；TTFT 1.05→14.03 秒，暖機重測有診斷價值。
- 目前 1214 store 為 289 files、13 GB，仍不能視為與歷史 187 GB store 等效。
- D3 turn-6 miss 發生於同一 run 內；revisit B 兩臂均命中 61,440 tokens。

**漏看或說錯**
- 不重啟的 warm rerun 可以回答「現有 1214 暖起來是否改善」，不能單獨回答「checkpoint 是否值得保留」。
- 必須先修正 harness 計數錯誤；`env.json` 的 7212 是 1017 目錄，不是 served store。
- 只重跑 scenario+D1 不符合每個變更階段都做「30 題＋decode gate＋一小時 scenario」的規則。
- D1 不能取代 D3、revisit B 的釐清；同時只把 1214 越跑越熱，再對照歷史 1017，仍是條件不等的比較。

## 2. 被忽略的風險或疑點（依嚴重度排序）

### 1. 尚無正收益證據，卻已讓 1214 持續對外服務

交付量下降、P0 p95 TTFT 5.607→9.638 秒、S5 新增一筆 429，品質增益尚未建立。沒有 crash/OOM 不等於符合「正向才保留」。alias 又使版本變更不透明。

### 2. Revisit B 的 +197% 不能用該請求「冷快取」解釋

- cached 相同：61,440。
- prompt 僅 75,324→75,504。
- TTFT：9.39→27.909 秒，增加 18.519 秒。
- fire 到首次 disk read：0.2→19.2 秒，增加 **19.0 秒**，接近全部 TTFT 差額。

這強烈指向首次讀取之前的延遲，而不是 cached tokens 不足。若兩種時間戳可直接相減，讀取事件之後到首 token 約為 9.19→8.71 秒，並未呈現相同幅度退步。

但 fire 是否等於實際送出、disk-read log 是開始還是完成、是否精確屬於該請求，均為 **unverified**。須查 `run_omni_scenario_1h.py` 事件定義，並做 request-ID 串接的 proxy admission／engine restore trace。第二次 read 發生在首 token 之後，不能直接當作 TTFT 原因。

A 則在相同 cached 36,864 下由 27.2→11.459 秒改善，進一步顯示不能用一個固定 checkpoint restore 成本解釋兩者。

### 3. D3 同 run 的 cache retention 疑點尚未解釋

兩臂 turn 1–6 的 prompt token 數完全相同；turn 6 卻是 cached 2048→0、TTFT 0.559→1.504 秒。不能只說「1214 新 store 冷」。

也不能倒過來認定 1017 的 2048 一定在本 run 產生；它可能來自歷史 store。實際 token prefix、儲存時點、restore 來源及淘汰原因皆為 **unverified**。需在各自獨立空 store 中重播 D3，記錄逐輪 prefix hash、cache lookup/save/evict 事件。

### 4. 工作量生成改變可能掩蓋真實部署退步

工具 fan-out、輸出長度、後續 prompt 成長與完成請求數互相影響。要同時看：
- 固定工作量下的執行成本；
- 自由生成下每個成功任務的總 tokens、總 calls、總往返與耗時。

只報 request/s 可能懲罰一次完成較多工作的模型；只報「平行呼叫更多」也可能掩蓋冗餘工作。現有資料無法決定是哪一種。

### 5. 評估與配置來源仍有缺口

- checkpoint 使用的 exllamav3 版本 1.6.2→1.7.4，因此觀察的是整個部署 artifact 差異，不能把效果單獨歸因上游模型訓練。
- vision bias 的 43 tensors 與官方相同，是正面完整性證據；不是需立即改回的異常。
- Engram 47/48 相同，剩下一項的身分與預期差異為 **unverified**；需對兩節點 `dsv41-engram-1017`、`dsv41-engram-1214` 做逐檔 SHA manifest diff。
- 不可共用 1017 KV；獨立 1214 Imprint 是必要配置。但 store 成長至歷史規模後的資源表現為 **unverified**，需長期容量／壓力測試。
- `full_eval.log` 仍印出固定「6 active + 8 queued」敘述，實際 16 筆全部 200。不能把這段文字當成服務 admission 規則；需查 `run_full_eval.py`，移除以固定 slot 數判斷對錯的假設。
- 生產採樣與模型卡建議不同；本輪應維持相同設定以隔離比較。若調採樣，須另立階段完整回歸。

## 3. 保留／退回判斷

**建議：rollback 至 1017。**

這是營運決策，不是宣判 1214 權重已被證明較差：

1. 目前部署的交付量與多項負載延遲實際變差。
2. 品質與 agentic 收益尚未建立，不能符合「正向才保留」。
3. 冷 store、needle、外部流量與熱條件使因果判定不成立，但也不能把負面結果自動轉成通過。
4. 1214 已持續服務，且 alias 會把要求 1017 的流量導向 1214；不宜以無限暖機延後決策。

退回時必須恢復 1017 對應 weights、vision bias、rank cache／kit／engram 與原本 Imprint，確認版本映射；不得將 1214 KV 帶回 1017。

**改變判斷所需證據：**
- 對預先指定的單一 1017 baseline，在可比 cache、負載與熱條件下完成全回歸；
- 有明確且可重現的品質、任務完成效率或吞吐正收益，且其他必要指標不退步；
- D3 miss 與 revisit B 首讀前延遲有可驗證解釋；
- template、served-model 身分及實際 Imprint 監測通過驗證。

若只能得到相當、或仍無法區分雜訊，依「正向才保留」規則，仍不改成 keep。

## 4. 下一步驗證計畫

以下不調整 slot 數、admission 門檻或採樣設定。每項服務配置變更都獨立成 stage，包含完整回歸。時間以既有完整 runner 約一小時多為依據；新增診斷工時均為估計，實際耗時 **unverified**。

### 1. 退回並驗證版本與資產對應
- **做法：**保存本輪 artifact；恢復 1017 配置，核對 `rank0.sh`、`rank1.sh`、weights、vision bias、Engram、rank cache、learn-dir 與 proxy 路由；跑完整回歸。
- **重啟：**需要。
- **約略時間：**一小時多，加部署與核對時間。
- **通過標準：**要求 1017 的請求確實由 1017 處理；資產與指定 baseline manifest 一致；無跨模型 KV；30 題無新增失敗、decode 與 scenario 通過原有功能檢查。任何例外均阻止宣告退回完成。

### 2. 修正量測並鎖定比較規則
- **做法：**修正 `run_omni_scenario_1h.py` 的 Imprint 目錄及 swap 摘要；查 decode baseline 來源；固定一份兩臂共用 harness、工作負載與唯一 1017 baseline run ID；禁止外部流量。
- **重啟：**引擎不需要；啟動新測試 run。
- **約略時間：**檢查工時未定，驗證完整回歸約一小時多。
- **通過標準：**harness 計數與 served learn-dir 一致；swap 起訖與 telemetry 一致；比較表所有 baseline 欄位均來自同一 run，沒有挑選峰值。未通過前不接受後續效能結論。

### 3. 隔離 1214，驗證配置與 D3 cache 行為
- **做法：**獨立 1214 stage，不冒用 1017 身分；擴充 `cmp.py` 重播實際工具歷史；各模型以自身空 store 執行 D3，記錄 token-prefix、save、lookup、restore、evict；完成全回歸。
- **重啟：**切模型／store 配置需要。
- **約略時間：**每臂約一小時多，另加 trace 檢查。
- **通過標準：**線上 token IDs 與官方編碼一致；每個 cache miss 都能對應明確 prefix 差異或生命週期事件；相同可重用 prefix 不得出現無法解釋的 1214 獨有 miss。否則不進入 keep 審核。

### 4. 做可比的冷／暖完整負載測試
- **做法：**兩模型各用獨立 store，以相同預熱請求建立暖狀態，另保留冷狀態測試；兩臂 needle 均執行同一安排；隔離外部流量並記錄熱條件。暖、冷各指定唯一對應 baseline，不跨狀態挑值。
- **重啟：**模型切換及狀態重設需要。
- **約略時間：**每個模型、每個狀態約一小時多，另加預熱。
- **通過標準：**預先固定：同收件窗口的有效交付量不減、各主要情境 TTFT p50/p95 不增、主負載拒絕不增、品質無新增失敗；至少一項主要效益嚴格改善。若條件不匹配，該次比較無效，不事後扣除不利時段。

### 5. 分解 revisit B 與負載下 decode 成本
- **做法：**對固定請求記錄 client send、proxy admission、engine admission、restore 起迄、prefill、首 token、decode 完成；重播 D1、D3、revisit B，並用固定輸出長度與實際自由生成兩種測試拆開成本。
- **重啟：**純日誌分析不需要；若需更改引擎量測，另立 stage、重啟並全回歸。
- **約略時間：**診斷時間未定；新 stage 另需一小時多。
- **通過標準：**19.2 秒延遲能完整定位到具 request ID 的時間區段；固定工作量下不得仍有未解釋的 1214 成本增加；不能以 cache coldness 或 parallel calls 作未量測的剩餘解釋。

### 6. 補做具任務終點的配對品質／agentic 驗證
- **做法：**保留原 30 題，加入可驗證結果的多輪工具任務；逐題記錄成功、錯誤工具、總 calls、往返、總 tokens、耗時及循環。事先固定樣本與分析方式，不能測到有利結果才停止。
- **重啟：**換模型需要；同模型加測不需要。
- **約略時間：**完整回歸每臂約一小時多；新增任務時間 **unverified**，先以試跑量測後登記。
- **通過標準：**原題庫無新增失敗；配對任務成功率不得下降；以預先登記的配對信賴區間確認至少一項任務效率改善。無法排除持平或退步，就不宣告 agentic 正收益，也不據此 keep。