## 1. 逐項審查 B1–B5

### B1：**部分同意**
**已找到且修正一條具體的跨請求污染路徑；尚未證明所有污染及所有 raw-DSML 都來自這條路徑。**

關鍵證據：
- 舊程式將磁碟讀回的狀態視為已占用 base 0，rank 0 與 rank 1 都有覆寫其他 kept state 的路徑。
- 決定性重現中，x3gm 的 A 答案由 653 變成 B 的 434；p23 的 A 維持 527。這比單純 DSML 次數下降更直接支持根因。
- 加入 tools 背景流量的 replay，由 9/180 降為 0/180；ABBA 中兩個 p22 arm 各有 S4 DSML，兩個 p23 arm 沒有。結果一致支持修正有效。

漏看或說錯之處：
- **DSML 是症狀，不是上下文隔離的完整判定器。** 沒有 DSML，仍可能回答其他請求的資料。
- replay 無 seed，且重複的是原本挑出的 18 筆漏出請求；不能把 180 筆當成完整流量覆蓋。canary 未被點名也不能排除污染。
- repro 的 disk-read 前提只檢查時間窗內「有任一磁碟 recall」，未核對 snapshot ID、B 的身分或實際目的 extent；也未檢查第 1 步確實 cold。程式可以重現這個序列，但 A 使用時間 nonce，前後版本不是完全相同的輸入。
- clean run 的 S4 是 0/62，但只有 44/62 有效；18 筆只有推理、沒有正文，不能算完整回答正確。M4 另有兩筆 no-tools DSML，不能只因「既有」就視為已解釋。
- in-RAM kept states、`copyExtent`、staleness、同一 snapshot 多請求恢復的隔離正確性：**unverified**。

需要補證：
- 擴充 `benchmarks/repro_recall_clobber.py`：固定並記錄 corpus、驗證 cold 前提，將 B 的 snapshot ID、雙 rank import 目的 extent 與 disk-read 綁定。
- 新增隔離測試，分別停用磁碟 recall、強迫 `copyExtent`、製造 stale／eviction，直接核對各 corpus 的內容指紋。
- 在 `run_s4_leak_replay.py` 加入正文正確性與跨請求指紋檢查，而非只搜尋 DSML／類別名稱。

### B2：**部分同意**
**同意受影響版本早於 x3gm，也同意應提交上游；不同意直接宣稱 p20 生產請求已經遭污染，或所有 binary 組合都已驗證。**

關鍵證據：
- dossier 指出缺陷始於 `262249bf38`，p20 與 p22-x3gm 都含有受影響路徑。
- 修正位於 `families/dsv41/lanes.zig` 的狀態管理，不是 x3gm kernel。

漏看或說錯之處：
- 「p20 存在缺陷」不等於「已證明 p20 生產流量實際觸發污染」。後者 **unverified**；需要 p20 當時的 request／recall／extent 紀錄及可核對的錯誤回答。
- 修正邏輯不依賴 x3gm，不代表測試已涵蓋非 x3gm binary。提供的修正版使用 x3gm fatbins，`TF_DS_X3GM=1`。
- rank 1 不只延後 compressed rows 的 import，也新增 `host_a` 對應的 device buffer 與恢復流程。上游說明必須交代這項行為變更。

需要補證：
- 用 `git show 262249bf38 -- zig/src/families/dsv41/lanes.zig` 核實引入點與受影響版本。
- 以 p20 對應建置套用同一修正，執行 `benchmarks/repro_recall_clobber.py`；這可證明非 x3gm 路徑，不可倒推歷史生產事故。

### B3：**不同意「不花記憶體」及 ABORT 已被完整歸因；同意 clean run 的列出數值在既定門檻內。**

關鍵證據：
- clean run Node1 最低 3.006 GiB、swap 增量 56.6 MiB，分別符合 3.0 GiB／64 MiB 的既有門檻。
- 03:27 最低 2.977 GiB，是實際未過記憶體門檻；08:50 swap +528 MiB 是實際 ABORT。
- ABBA 四個 arm 沒有低於 3.0 GiB，swap 成長約零，但這只能支持該組短測沒有重現大幅 swap 成長。

漏看或說錯之處：
- diff 明確新增 rank 1 的 `buf_a` device allocation，以及持有到 restore／drop 的 host `rows`。**不能宣稱修正沒有新增記憶體成本。**
- `NO_BINARY_EFFECT` 的文字結論不能由列出的摘要直接重建：
  - p22 最低值為 3.231／3.205；p23 為 3.153／3.048。
  - p23 最低值都低於兩個 p22；「落在 A/A band 內」至少不符合最低值的直接比較。
  - 這也不足以反向證明 regression：arm 長度、完成量、recall 次數及狀態不同，沒有給出該 verdict 的計算定義。
- 同 seed、每 arm restart，不等於相同磁碟 Imprint 狀態。各 arm learned／recalled 數不同，是否重設磁碟快取 **unverified**。
- 08:50 的共用系統工作與未重啟是混雜因素，不是排除 binary 影響的因果證明。ABBA 也沒有重現那個長時間、未重啟條件。
- 最低點與 Imprint write 相差不到一秒，只證明時間接近；不足以證明全部低谷都由 write 引起。
- 一秒取樣只能說沒有「取樣到」低於門檻，不能排除更短低谷。

需要補證：
- 提供 ABBA verdict 產生器、各 arm 的 `mem.jsonl`、磁碟快取起始清單及雙 rank allocation 紀錄。
- 對 clean run 的 `mem.jsonl`、`events.jsonl` 核對 56.6、頭尾差 36.9、最高 58.4 MiB 的基準與時間窗。
- 新增「recall 後不 restore，接著 drop／cancel」記憶體測試，量測雙 rank staged bytes 與 device bytes 是否回到基線。

### B4：**部分同意保留修正與暫不撤回 x3gm；不同意現在正式 release。**

關鍵證據：
- 修正對已知污染路徑有直接正面效果；回到 p22／p20 會回到 dossier 已知受影響程式。
- earlier ABAB 支持 x3gm 在該次 cold needle 測試較快：119.7／120.2 秒，p20 為 128.2／135.3 秒。
- 既有 ABAB 說明 decode 沒有觀察到 binary effect；不能擴張為所有工作負載都完全無影響。

漏看或說錯之處：
- 若按列出順序逐對比較，cold needle 改善約為 6.6% 與 11.2%，不能直接從這四個數字推出通用的「9–13%」。
- clean run 的 decode gate 數值確實通過；但 baseline 89.58、117.22、149.83、157.72 是否來自**同一個指定 run**，**unverified**。必須提供 `decode_gate.log` 的產生腳本、baseline 原始結果與 run ID，排除 composite baseline。
- production release 尚缺雙 rank 失敗路徑及共享 staged state 的隔離證據。
- 上游可以先送 review，不必等正式 release；README 不應先寫「所有污染已解決」。

### B5：**部分同意**
**P0 變慢與 clock share 可先列觀察項；記憶體餘裕及 gate 範圍不能一概降為非阻擋項。**

關鍵證據：
- P0 41/41 成功、兩次 burst 未拒絕 P0，但 p50 由 0.61 秒變成 1.35 秒，原因仍未查。
- clock share 92.1% 低於 marathon 95% 門檻，但 dossier 明確說不在本次 PASS 條件內。
- runner 總長超過一小時，**scenario 本身只有 49.7 分鐘**；之後包含 decode gate 與 idle tail。不能稱為已通過一小時持續主負載 marathon。

漏看或說錯之處：
- 95% 若原本就是此次 release 必要條件，不能事後排除；若原本不是，則本次 PASS 與 marathon 未達標可以同時成立。預先制定的 release gate 定義 **unverified**；需提供本次 runner 與 gate 設定檔。
- 「截斷 0」只適用 `engine_failures(5xx or truncated 200)`，不能寫成沒有輸出長度截斷：S4 有 61/62 `finish=length`。
- 「429 都快速拒絕」只適用主負載七筆；burst2 有一筆 7.933 秒拒絕。
- 「既有 M4 DSML」是否屬於可接受行為 **unverified**；需要 M4 的完整 request／response 與測試契約。

## 2. 修正程式碼審查

### 正向判斷：主要 placement 修正符合根因

- staged snapshot 強制 `moved=true`，且向 `placeKept` 傳入 `source=null`，避免 placeholder base 被當成可原地擴張的來源。
- placement、victim selection、`keptOver`、`staleOver` 排除 staged snapshot，符合「尚未占用 pool rows」的狀態。
- rank 0 import 後更新 `base`、`end` 並清除 `staged_b`。
- rank 1 將 rows 保留到 `snap_restore`，依 rank 0 指定的 `to` import；即使 `from==to` 也會執行 staged import，這點必要。
- rank 1 的正常 restore、drop、`follow` 結束均有 staged buffer 釋放路徑。
- 新增 unit test 驗證了 placeholder 不應影響 placement／staleness；但沒有執行真正的 `fillOpen`、GPU import 或 TP=2 恢復。

### 仍需封口的缺陷與測試

| 項目 | 審查結果與所需測試 |
|---|---|
| **rank 1 restore 失敗** | `staged.fetchRemove(id)` 在 import 前移除資料，錯誤交給 `refused(err)`。`refused` 是否終止、回報或繼續，**unverified**。若繼續，可能丟失唯一 staged 副本；若直接終止，後續 free 不會執行。檢查其定義與完整 peer 協定，注入 import／snapCopy 失敗，驗證不會成功回覆不一致狀態。 |
| **rank 0 部分成功／rank 1 失敗** | diff 不足以確認兩邊 restore 的順序、確認機制及失敗後失效處理。**unverified**：檢查 `lanes.zig` 完整 `fillOpen`、peer restore 呼叫及 `follow`。測試 peer disconnect、單 rank import 失敗，確保 fail closed。 |
| **snap_load 的 `catch continue`** | allocation、copy、map insertion 失敗會跳過本次 load。rank 0 如何得知 rank 1 未持有狀態，**unverified**。故障注入必須涵蓋每個分配點、短讀及 peer 中斷。 |
| **重複 snapshot ID** | `staged.put`／`kept.put` 前未見舊值清理。若同 ID 可重複 load，存在替換後遺失舊 allocation 的風險；是否可達 **unverified**。檢查 ID 唯一性生命週期，加入 duplicate-load／drop／reload 測試。 |
| **rank 0 staged buffer 所有權** | 只看得到成功 import 後 free；cancel、`cut_in` 返回、`ContextFull`、eviction、load 失敗後如何釋放，**unverified**。檢查 `Snap` 銷毀、`snapReadFn` 與完整 `fillOpen`，用 allocator leak 檢查逐一路徑。 |
| **同一 staged state 被兩請求恢復** | 第一個請求會清掉 staged 標記並改寫 `base/end`，第二個會轉走 in-RAM／copy 路徑。需要證明排程序列化、snapshot 存活及 `taken` 的更新時點；目前 **unverified**，不能直接稱為 race，也不能假設安全。加入兩請求共享 snapshot、一個取消、另一個繼續的 TP=2 測試。 |
| **`placeKept`／`keptOver`／`staleOver`** | staged 排除合理，但一般 RAM snapshot 的 sibling 判斷仍未驗證。尤其同 base、較短 sibling 被豁免，必須證明確實共享相同 prefix。測試不同 prefix、長短 sibling、pool 壓力及來源原地擴張。 |
| **`copyExtent`** | 實作與重疊區間語意未提供，**unverified**。找到 `copyExtent` 定義，測試相同 extent、雙向移動、重疊區間及移動後原 kept state 的指紋；雙 rank 都要核對。 |
| **staged 期間 persist** | diff 未展示完整 `.snap_persist`。若尚未 restore 就 persist，是否錯把 placeholder pool rows 寫回磁碟，**unverified**。加入 load→persist→drop→reload 的內容一致性測試。 |

新增測試應以 pool 容量、snapshot 長度及實際資源占比參數化，不以新增固定 slot 數或固定門檻規避問題。

## 3. 被忽略的風險（依嚴重度排序）

1. **跨請求隔離未完整驗證。**  
   已知路徑已修，但共享 snapshot、in-RAM copy／stale 路徑及雙 rank 部分失敗仍可能造成錯誤內容。這是正式 release 的首要阻擋項。

2. **rank 1 新增狀態生命週期沒有完整錯誤路徑證據。**  
   包括 load 失敗、restore 前移除 staged、重複 ID、drop／cancel；不能由「沒有 crash」推論沒有資料損壞或 buffer 留存。

3. **記憶體成本被過度否定，乾淨條件與生產條件不等價。**  
   修正有新增配置；clean PASS 的餘裕很薄，未重啟與背景工作條件曾 ABORT。若 release 必須依賴重啟與排除其他工作，這些必須成為可執行的部署條件，而不是事後說明。

4. **PASS 的適用範圍與 baseline 來源未封存。**  
   49.7 分鐘 scenario 不是一小時主負載 marathon；decode baseline 是否單一 run 尚未驗證。不能把不同測試的最佳結果合成 release 基準。

5. **品質與拒絕延遲被摘要掩蓋。**  
   S4 多數以 length 結束、18 筆沒有正文；burst 有慢拒絕；M6 是 `mock loop fallback: 7/7 pass`，不能等同真實工具迴圈整合驗證。P0 變慢仍需查，但不能由單次比較歸因於修正。

## 4. 判斷：**hold**

**保留 p23 修正及目前 x3gm 組合供驗證；暫不打正式 release tag，不 revert 到已知受影響的 p22／p20。** HOLD 也不代表已證明目前持續 serving 安全，正式流量處置仍須由 owner 明確決定。

改變為 release 所需證據：

1. **隔離與失敗路徑封口**
   - 完成上述 TP=2 共享 snapshot、RAM-only、copy／stale、persist-before-restore 與故障注入測試。
   - 同時核對兩個 rank 的 extent／snapshot 內容，不只看模型是否輸出 DSML。
   - 證明失敗不會回覆成功且混用狀態，staged/device buffers 最終釋放。

2. **重新界定並驗證記憶體結論**
   - 撤回「不花記憶體」的絕對說法，報告新增 staged/device 配置與實測峰值。
   - 提供 ABBA verdict 的可重建定義、相同起始快取條件及原始 telemetry。
   - 依實際允許的部署條件完成測試；若要求一小時 marathon，就不能以含 idle tail 的總時間替代。

3. **稽核 gate 與比較規則**
   - 提供事前 gate 定義與 decode 的單一 baseline run。
   - 每個候選 run 分別對指定單一 run 比較，不合成 baseline。
   - 明確分開 transport truncation、`finish=length`、無正文、主負載 429 與 burst 429；解釋 M4 殘留 DSML 的契約。

4. **上游提交內容**
   - 提供最小重現、引入 commit、受影響版本、完整修正與 regression tests。
   - 說明 rank 0／rank 1 狀態轉換、buffer 所有權、錯誤處理、ID 唯一性與序列化假設。
   - 明列新增 rank 1 device／host 配置及記憶體結果。
   - 以 DeepSeek 對應路徑獨立提交 correctness fix；不要把 x3gm 效能主張與修正正確性綁在一起。
   - README／報告使用「修復已重現的 recall placement 污染」，不要寫成「證明所有污染均已消除」。