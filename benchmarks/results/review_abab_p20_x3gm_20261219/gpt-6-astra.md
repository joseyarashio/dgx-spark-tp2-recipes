## 1. 逐項審查 A1–A5

### A1：部分同意——舊有 C4/C8 證據已被削弱，但「release-relevant decode 已定案」過頭

**關鍵證據**

逐次比較單次 run，不組合基準：

| 比較 | C4：x3gm 對 p20 | C8：x3gm 對 p20 |
|---|---:|---:|
| r2 對 r1 | 146.13 對 143.01，約 +2.18% | 158.19 對 157.31，約 +0.56% |
| r4 對 r3 | 148.34 對 148.99，約 −0.44% | 157.57 對 158.18，約 −0.39% |

- 四次均為 reps 3、重啟、冷卻、quiet window、ext 0，且 gate 均 pass。這確實補上早先「in-run reps 3 對 idle reps 2」的不對稱。
- 新資料否定「x3gm C8 必然低於 p20」；先前四個值都低於同一個 158.86，不能推成穩定的二進位差異。
- 但第二對 C4/C8 均為負，不能稱為兩次均正向。

**漏看或說錯之處**

1. **141.97 不在 142.1–143.3 內。** 而且前者是 run 聚合值，後者是單次 repetition，不能直接以此消除舊 fail。
2. **Greedy 不相同。** 四次為 89.23、89.14、88.90、89.45；MTP 僅能說報告精度下均為 0.7373。逐 token 輸出相同是 **unverified**；須查四次 `run_decode_gate.py` 完整輸出及逐 prompt 結果。
3. `abab_verdict.py` 用 x3gm 平均對 p20 最小值，是寬鬆的跨 run 基準，不是非劣性證明，也不符合「只比較單次 JSON、不用 composite baseline」的通常解讀。業主已批准這次規則，應承認其 **KEEP 結果有效於本次決策範圍**，但不能擴張成 release 通行證。
4. 聚合算法仍是 **unverified**：例如 r4 C4 reps 為 151.6、148.2、148.3，`c4_agg` 卻是 148.34，並非這三個數字的算術平均。須檢查 `run_decode_gate.py` 聚合程式與原始 JSON，而非自行認定資料錯誤。

**對早先 HOLD 的處理：** quiet decode 的程序不對稱已補正；C8 的「一律較差」理由不再成立。但混合負載下的舊 C4 fail 未被同條件重測，穩定正向改善也未證實。

### A2：部分同意——兩次冷 needle 均較快且找到答案，不能擴張成完整長上下文驗證

- r2 對 r1：TTFT 119.663 對 128.189 秒，降低約 **6.65%**。
- r4 對 r3：120.194 對 135.291 秒，降低約 **11.16%**。
- 四次 `cached=0`，prompt 約 252K tokens；兩次 x3gm 均 `found=true`。

方向與先前所稱 cold-prefill gain 一致，但 **TTFT 降幅與 prefill throughput 增幅不是同一指標**。round3「+10–13%」的原始配對數據未附，屬 **unverified**；須提供 round3 A/B 各自的 cold-prefill 單次 JSON。

兩次測試都找同一個 `ZEBRA-040639`，只支持此 needle 的成功，不證明長上下文一般正確性、混合負載 TTFT 或取消後的資源回收。

### A3：同意核心判斷，但須修正歷史敘述與歸因

- probe 每個 binary 為 0/240，其中 warm 192；它確實沒有重現目標故障。
- 「每次 OmniScenario 都外洩」不正確：歷史含 0/12、0/11、0/52；拆開 loop-variable bug 後還有 0/54。
- 28/134 對 10/220 是值得追查的歷史關聯，不能當同時段隨機對照。checkpoint、Imprint、負載、時間與 run 內相關性都可能混雜；Fisher 小 p 值不會消除這些問題。
- 10/220 的來源還需核對：摘要稱其中 5/58 為 p20，歷史表卻列 `round1_p21pred_20261218_2005/b_p21/scenario`。其實際 binary 是 **unverified**；須查該 run 的啟動紀錄、md5 與原始 scenario JSON。
- 0/0 不是完全沒有資訊：它表示**此 probe 條件下**未見外洩；但不能支持目標混合情境下的非劣性。

### A4：部分同意——沒有穩定 binary 模式，不等於排除 binary 因果

- x3gm 兩次 clock share 一高一低，沒有一致下降模式。
- **r4 並非最高 C4**：r3 p20 為 148.99，高於 r4 的 148.34；r4 只是兩個 x3gm run 中最高。
- clock share 涵蓋整個 arm，包括 probe、needle、等待；C4 是其中一小段。工作階段耗時不同即可改變整體 share，不能拿整臂統計直接解釋 C4。
- 舊 PANIC 用的是所有 thermal zone 的最大值，不是 GPU 溫度。較低 GPU 溫度不能排除其他感測器觸發降頻。

「clock-share drop 不是 x3gm」是 **unverified**。須做按 decode／probe／needle 分段、對齊時間戳的 `nvidia-smi`、thermal-zone 與 governor 事件重測，並保留單次 JSON。

### A5：部分同意——需要重現器；不接受無條件繼續對正式 agent 流量服務

- streaming、無 seed、混合 tools 流量是正確方向，但只加入 S1/S3b 與 N=7 仍不等於原始 OmniScenario。
- 還須匹配 priority、重複 salted corpora、快取來源、取消流量、完整場景比例及代理改寫。
- **N=7 可作原始故障重現點，不得變成引擎硬編碼條件。** 正式測試矩陣應按實際容量與負載比例縮放。
- KEEP 是不觸發此次自動回退，不代表已證明 production 安全。

維持 no release／不更新為已發布版本合理；可以在隔離驗證環境保留 x3gm。是否已有保護措施足以繼續承接正式 agent 流量是 **unverified**；須通過下述無工具輸出邊界測試。

## 2. 外洩重現測試設計

### 條件與可觀測性

**第一階段直接重播原始 OmniScenario，不先簡化。**

1. 僅用 dossier 中的 DeepSeek checkpoint，固定 proxy、設定與 binary hash。
2. 每個 period 從同一份 Imprint 快照及相同快取初始條件開始，保留 period 內自然 churn；不可讓前一 arm 的學習無紀錄地流入下一 arm。
3. S4 使用 streaming SSE、`include_usage`、無 request seed、原 server sampling defaults；保留原 priority 分布及完整混合流量。
4. 重播原 RNG 產生的 shared **及 salted** corpora。原場景的 `low` 並不代表冷：p22 的 26 個 `low` 中只有 3 個冷。
5. 保存 request ID、完整送入 engine 的 messages/tools、有效 effort、快取來源、cached tokens、排程與取消事件，以及代理前後 SSE。
6. 拼接完整 content 後再掃描 DSML，避免標記跨 SSE chunk 漏檢；分別記錄 content 與結構化 `tool_calls`。非 200、timeout、截斷不可當無外洩成功。

**目前 0 與非 0 的確切原因是 unverified。** 可確定的差異包括：

- non-stream 對 streaming；
- 固定 request seed 對無 seed；
- 單一無工具流量對混合 tools、長上下文與取消流量；
- priority 固定 1 對 1/2 混合；
- probe 80% warm 對場景幾乎全 warm，且 probe 冷 corpus 不重複；
- probe 大多 `finish=length`，實際洩漏全部 `stop`，完成長度 56–216 tokens。不能只用「token cap 太低」解釋零外洩。

17/18 洩漏與 49/49 不洩漏請求起始時都有 tools 流量，故「有 tools 並行」本身不是區分因素；洩漏工具名稱與 TOOLS 相同也尚不能證明跨請求污染。

完整重現後，再逐項切換 streaming、seed、背景流量與快取來源，避免一次改多項卻歸因單一因素。

### 每臂樣本數與預先規則

**建議 ABAB 每個 period 收集 160 個有效 S4 回覆：每個 binary 共 320 個，總計 640 個。** 背景場景請求另計。

- 固定比較 **r2 對 r1、r4 對 r3**，各自輸出單次 JSON；不把兩個 p20 合成基準。
- 規劃效應為 28/134 ≈ 20.9% 對 10/220 ≈ 4.55%，差約 16.35 個百分點。
- 在獨立 Bernoulli 假設下，每次比較 160/arm、單側 α=0.025，常態近似 power 約 99%。這是**規劃估算，不是混合負載下的已驗證 power**。
- 實際相關性及精確 Fisher power 是 **unverified**；新增 `s4_power_check.py`，以二項分布枚舉驗證上述 Fisher 決策的 power，並用完整場景 pilot 評估按時間區塊聚集的影響。有相關性時增加獨立區塊與樣本數，不把同一快取狀態下的重複請求當完全獨立。

**預先判定：**

1. 任一配對 x3gm 外洩率較高且單側 Fisher `p≤0.025`：明確負向，**revert**。
2. 外洩率較高但未顯著：不能宣稱 KEEP；依業主負向即回退規則處置，不以「不顯著」解釋成安全。
3. 兩邊再次 0：若仍未重現歷史故障，結果為 **inconclusive／hold**，不是 release。
4. 重現器成功重現後，x3gm 不增加外洩仍只是比較門檻；**若 x3gm 的 no-tools content 持續出現 raw DSML，agent endpoint 的發布安全門檻仍未通過。**
5. 不事後改分母、排除失敗請求或挑選有利 period。錯誤率與有效樣本不足獨立判定。

### 預估時間

probe 120 次約 582–600 秒，線性換算 640 次約 **52–53 分鐘純 probe 時間**，但這不是完整混合負載的可信排程。

完整場景重播時間為 **unverified**：dossier 沒有 S4 實際到達率、完整 run 時長與背景流量成本。須查 `run_omni_scenario_1h` 的排程及原始 scenario 時間戳，先量測一個完整混合負載 pilot，再以 S4 有效率估算四個 period，另加重啟、快照還原、冷卻與診斷時間。

## 3. 被忽略的風險（依嚴重度排序）

1. **無工具輸出邊界失守。**  
   raw DSML 出現在 content 已是已知協定／行為缺陷。若確認由 x3gm 增加，對 agent-serving endpoint 是 release blocker，且符合負向回退條件。是否真的執行了工具或洩漏其他請求資料是 **unverified**；新增 `no_tools_content_boundary` 測試，驗證下游不把 content 當工具指令，並測試跨 chunk、取消、重試與重用後的隔離。不能把未證實的資料外洩當成既定事實。

2. **共享 Imprint 污染因果比較與發布後狀態。**  
   各 arm 共用持續變動的 2498-state 起始庫，重啟不等於狀態還原。必須測試舊狀態遷移、自產狀態與乾淨狀態；不能只歸咎於 sampling 或 prefill numerics。

3. **驗收規則可通過但未回答發布問題。**  
   平均對最小基準、0/0 DSML gate、以及不覆蓋 no-tools 的舊 gate，均可能讓真實回歸被放過。未來按單次 JSON、相對比率及容量縮放，勿新增 slot-count 特判或硬編碼效能門檻。

4. **過載、取消與 governor 風險未清除。**  
   舊 Burst1 有 5 次 15–25 秒才回應的 429；本次 quiet ABAB 未測該路徑。PANIC 曾在 N=0 發生，也未因 GPU 較冷而被解釋。須重跑 Burst1 與混合取消測試，並保留完整 thermal-zone／governor trace。

5. **功能與資料完整性覆蓋不足。**  
   30 題為 28/30，缺少對應 p20 單次結果，是否新增退化為 **unverified**；須配對重跑 `full_eval_omniscenario_20261219_1237.json` 的題組。另須拆開 loop-variable bug 合併的兩次 1214 run，修正歷史 binary 身分與分母後再分析。

## 4. 判斷：**hold**

- **不 release：** no-tools DSML 問題未重現、未歸因、未封住輸出邊界；ABAB KEEP 沒有涵蓋這個發布阻擋項。
- **目前不因歷史關聯直接判整個 build revert：** 本次經批准規則確實回傳 KEEP，且 decode 舊理由已有實質補正。歷史外洩差異尚不足以確定 x3gm 因果。
- **不接受無保護的正式 agent 持續曝險：** x3gm 可留在隔離驗證環境。若必須立即二選一承接正式流量，採 p20 作保守回退，但須明言 p20 也有既有外洩，不能把回退稱為修復。

**改為 release 所需證據：**

1. 完整混合場景重現成功，按預先規則、單次 JSON 配對完成有足夠 power 的比較。
2. no-tools raw DSML 的根因或輸出邊界修復通過端到端回歸；僅「不比有缺陷的 p20 更差」不夠。
3. 單次配對確認 decode、cold-prefill、功能、過載及取消行為沒有新增負向結果。
4. 核對 gate 聚合算法、歷史 binary 身分與共享狀態來源。

**改為 revert 所需證據：** 受控配對顯示 x3gm 增加外洩，或依事先規則確認其他負向回歸；不能再用 cold-prefill 的正收益抵銷 agent 輸出邊界缺陷。