## 1. 逐項審查 P1–P4 與前次 blocker

### P1：五項 blocker 已全部關閉——**部分同意，尚未全部關閉**

| 前次 blocker | 結論 | 新證據與仍未解決的問題 |
|---|---|---|
| **① rank 1 失敗時 fail closed** | **部分關閉** | `snap_load`、`snap_restore` 現在回 ack；rank 0 只在所有 restore 成功後設定 `start=sn.at`。GPU load／restore 注入各一次，答案正確、cold fallback、無重啟，足以關閉「一般拒絕會直接造成 UnknownSnapshot 退出」這個已知問題。但注入點不是真正的 alloc、HtoD、import 部分寫入、snapCopy 或傳輸故障；不能擴張成所有失敗路徑皆安全。 |
| **② placement／state-part 歸因及 p20 驗證** | **主要關閉，但限於已測重現** | p20 RED 5/5、p20fix GREEN 5/5，已證明問題不需要 x3gm 才發生。base0 RED 5/5、nostate GREEN 5/5，支持 placement 足以解釋這個重現，且 rank 1 state-part 恢復不是該測試成功的必要條件。但 base0 同時讓兩個 rank 在 base 0 import，不是單獨隔離 rank 0／rank 1 placement。不能據此證明所有歷史污染都來自同一路徑。 |
| **③ 直接污染 gate 與正控制** | **測試能力關閉；完整隔離正確性未關閉** | S8 正控制 2/32 錯、p24 0/31；完整回歸另有 0/58。這比只找 DSML 更直接。可是正控制的錯答尚未逐一對上另一 corpus 的 truth，其中 `20261221` 也可能是格式／擷取錯誤；它證明 gate 能抓錯答，不等於兩筆都已證明跨請求洩漏。full run 43 筆標為 warm，只有 34 筆 `cached>0`，不能把 43 筆全當成實際 cache resume 覆蓋。 |
| **④ 雙節點記憶體與 leak** | **部分關閉** | Node2 已補量；新 ABBA 沒有重現先前一致的低餘裕方向。但 `NO_BINARY_EFFECT`、`LEAK_OK` 都比證據強。短測、稀疏計數、事後改判準，不能證明長期無 leak；完整回歸 Node1 仍跌到 2.896 GiB。 |
| **⑤ restore 耗時與 P0 退化** | **直接 restore 阻塞疑慮大幅縮小；整體歸因未關閉** | 19 次 recalled restore 的 rank 0 最大 6052 µs，follower wait 最大 2484 µs，支持這批 restore 本身是毫秒級，難以直接解釋秒級 P0 延遲。但 near-recall P0 只有兩筆；沒有提供 concurrent long prefill 的逐請求時間線，也沒量完整 disk load、排程等待。不能把「長 prefill 是原因」當作已證明。 |

#### 對前次 B1–B5 的補充核對

- **B1：根因與所有污染**
  - 已找到、修復並重複驗證一條 placement 污染路徑。
  - x3gm replay 的九筆洩漏與 disk recall 的逐筆關聯仍 **unverified**：需對照 `run_s4_leak_replay.py` 原始結果及該次 `dsv41-rank0` disk-read／snapshot／extent 紀錄。
  - in-RAM kept、`copyExtent`、staleness、共享 staged snapshot 仍未有針對性隔離測試。
  - M4 兩筆 `cached=0`、短 prompt、system 要求用工具但沒有 tools，已提供比「既有行為」更具體的替代解釋。然而完整回歸是 **三筆** M4/M4b，第三筆是否同樣條件 **unverified**：需檢查 `results/p24ack_fullreg_20261221_0150/scenario` 的三筆原始 request／response／cached 欄位。`cached=0` 本身也不是所有殘留狀態問題的排除證明。

- **B2：早於 x3gm**
  - p20 實測缺口已關閉。
  - x3gm 是否改變實際觸發頻率仍 **unverified**：需同一 corpus、相同起始 Imprint 的 p20 與 p22 單次對單次 S4/S8 對照。
  - 前次將「p20 有 bug」直接寫成「p20 生產環境已發生資料外洩」過度。歷史生產事故需當時 request／response／recall 紀錄，不能由現在重現倒推。

- **B3：記憶體不花成本**
  - 仍不同意這個說法。rank 1 新增 device state-part 及 staged rows 的實際持有成本，程式碼明確存在。
  - p24 已移除 p23 `host_b` 再 `dupe` 的暫時雙份 rows，因此新 ABBA 與舊 p22/p23 ABBA 不同，不能單純解讀為舊結果錯誤。

- **B4：release 與保留 x3gm**
  - 不 revert 到已知污染版本。
  - decode 重測縮小了 p24 相對 p23 的退化疑慮，但不替代狀態隔離及失敗生命週期驗證。

- **B5：全部列 follow-up**
  - 不同意。正式 gate 定義、共享 staged state、部分失敗後的雙 rank 一致性仍屬 release 條件。
  - clock share 可列觀察，但不能拿來自動解釋完成量下降。

### P2：立即 release、tag、README、upstream PR——**部分同意**

- **同意先送 upstream review；不同意現在標正式 release。**
- 上游應拆開：
  1. placement／staged rows 不占 pool 的修正，包含必要的雙 rank rows 行為；
  2. rank 1 state-part 恢復；
  3. ack／fail-closed／生命週期清理；
  4. 測試與量測。
- 不宜只按「rank 0 commit／rank 1 commit」機械拆分，使中間 commit 形成雙 rank 語義不一致。
- README 必須區分：
  - 已修復的可重現 placement 污染；
  - 尚未驗證的其他路徑；
  - 正式 served `d420189a99` 與 log-only build；
  - conditional memory 結果、原始 C2 fail、後續 ABAB pass。
- state-part 變更目前只有程式碼不變量的理由，缺少能在移除此變更後失敗的測試，不足以滿足完整的 stepwise keep-if-positive 證據。

### P3：剩餘問題皆非 blocker——**部分同意**

**記憶體：應保留「條件通過」，不能寫成無條件 PASS。**

按 owner 規則逐次比較，不混合兩個 arm：

| 配對 | Node1 min：p22 → p24 | Node2 min：p22 → p24 |
|---|---:|---:|
| r1 → r2 | 2.911 → 3.305 | 4.746 → 4.879 |
| r4 → r3 | 3.288 → 3.404 | 4.852 → 4.780 |

Node1 兩對最低值都改善；Node2 方向不同。另一方面，Node2 median 兩對都是 p24 較低：5.327→5.325、5.303→5.174。合理結論是「這次未重現一致的最低值退化」，不是「證明零成本」。用兩個 p22 arm 合成 A/A band 或平均 effect，不符合指定的單次對單次決策方式。

- 完整回歸 2.896 GiB、低於 3.0 共兩秒、swap +2.9 MiB，數字沒有被掩蓋。
- 「2.8–3.0 短暫低谷可條件通過」是否確實預先宣告，**unverified**：需提供此次 full-regression runner、版本化 gate 設定及開跑前的規則紀錄。
- 與 202752-token learn write 同秒、RssAnon +0.15 GiB，是合理機制線索，不是完整因果證明。
- scenario 只有 **49.7 分鐘**；整個 runner 超過一小時，不等於一小時持續主負載。
- leak 判準由固定 64 改成相對 rank 0 的關係，方向符合 scale-invariant 要求，但屬**事後重新分析**。`+1` 容差需由在途狀態生命週期解釋，不能只是另一個任意門檻。

**效能：C2 可縮小為非阻擋疑慮，主負載不能結案。**

- C2：r1 p24 113.25 對 r2 p23 115.74；r3 p24 118.76 對 r4 p23 116.94，方向不同，四個 arm 都過門檻。支持沒有重複出現的 C2 退化，不是統計上的等效證明。
- C4 的「no binary order」標籤不正確：兩個 p24 都高於兩個 p23。這不構成退化，但顯示 verdict 文案／演算法需檢查。
- full-run C2 原始 fail 不能被刪除；後續是在 restart、較冷起點下通過。
- dossier 已聲明 C2 baseline 117.22 來自單一 run，但 run ID、其他層級 baseline 來源仍 **unverified**：需 ABAB 各 arm 的 `decode_gate.log`、baseline 原始檔與產生腳本。
- 完成量 669→558，且本次增加 S8、Imprint 起始 states 4003→4533、clock share 不同。這些都是混雜因素，不是已證明的原因。
- 另有 **burst2 P0 429 一筆**、主負載 429 等待 **25 秒**、burst1 三筆拒絕等待 15.01／18.008／21.008 秒。不能只引用 P0 probes 41/41 便說所有優先請求都通過。

### P4：rank 1 state-part 恢復沒有可區辨測試——**同意，限於 dossier**

nostate GREEN 5/5 表示目前重現沒有檢驗這項變更的必要性，不表示它不必要。

應新增雙 rank 測試：讓目標 slot 先持有不同請求的 state part，再恢復磁碟 snapshot；比對 slot state、rows 與 cold 執行結果，並要求 nostate 版本失敗、完整版本通過。這項正確性仍 **unverified**，不能只靠註解結案。

## 2. 修正程式碼審查

### 已可由 diff 確認的改善

- `restoreKept` 的暫存 device buffer 使用 `errdefer`，HtoD 失敗不再直接遺失該 allocation。
- `loadHalf` 先拒絕 duplicate ID，再完成兩個 map 的 capacity 配置，最後才一起插入，避免此次 load 路徑覆蓋舊資源或留下半插入狀態。
- rows 直接讀入最終 staged buffer，移除 p23 的額外複本。
- `restoreHalf` 不論成功、UnknownSnapshot 或注入失敗，都用 `defer` 釋放取出的 rows。
- `deinit` 補上 rank 0 staged host parts 清理；未配置 device buffer 時避免釋放未設定的 `sn.buf`。
- rank 0 在所有 restore 成功之前不宣告 cache resume；失敗後設 stale、`reuse_failed` 並從零開始。
- 尚未放置的 snapshot 不可 `snapWrite`，符合其沒有有效 pool rows 的語義。

### 尚需封口的缺陷與測試

| 項目 | 審查結果及所需證據 |
|---|---|
| **雙請求恢復同一 staged snapshot** | shown restore 區段沒有明顯 pause，但完整 `fillOpen`、`cut_in`、reservation／排程不在 diff。是否序列化 **unverified**。需讀完整 `zig/src/families/dsv41/lanes.zig`，新增兩請求共用 snapshot、其中一個 cut-in／取消的 TP=2 測試，核對 snapshot ID、兩 rank 的 from/to、rows 與 state part。 |
| **placeKept 與 import 間生命週期** | staged 排除 placement／overlap 概念合理；但 victim 何時失效、提前返回是否再次選 victim、pool 滿時 ContextFull 是否 cold fallback，仍 **unverified**。新增 pool-full＋recall、live writer＋recall、兩個 disk snapshots、非 base-0 A 的測試。一般 CUTIN scenario 不足以證明走過這些組合。 |
| **部分 GPU 寫入後失敗** | 現有 `.restore` 注入在 import 前拒絕，不涵蓋已寫部分 rows 或 snapCopy 失敗。cold prefill 是否完整重設 slot／rows、cache 是否確實丟棄失敗 snapshot，**unverified**。需在雙 rank 各自的 alloc、HtoD、import、copyExtent、snapCopy 注入錯誤，驗證後續兩個請求都正確。 |
| **失敗後 staged 判定改變** | rank 0 restore 失敗會清除 `staged_b`，但可能仍有 `staged_a`、placeholder base/end。這會改變以 `staged_b` 排除的 placement／staleness 行為。是否只造成保守失效，或能被再次選用，**unverified**：需完整 stale snapshot 選取、drop、`keptOver`／`staleOver` 程式與測試。 |
| **傳輸錯誤與 ack 同步** | `peerAcks` 對正常 negative ack 會讀完，但 recv error／BadFrame 會提前 return。load 的 `answered` 只在成功返回後設 true，因此錯誤時 errdefer 可能再讀 ack；是否等待不存在的 frame，取決於 Link 語義。另 `flush` 成功前尚未安裝該 errdefer。需檢查 Link 的 `recv`／`flush` 實作，測試斷線、短 frame、已送出但回報失敗，要求明確有界退出或重建 TP，不能宣稱所有情況都 cold fallback。 |
| **dropOnPeers 不保證送達** | `begin` 失敗被吞掉；編碼 ID 失敗後仍會嘗試 flush；drop 無 ack。可能留下 peer state，或只能由 connection teardown 清理。需傳輸／allocator 故障測試，證明不繼續使用失同步協定，並核對兩 rank 最終 ID 集合。 |
| **長期 staged／device leak** | 「每 16 次 drop」取樣不能覆蓋沒有 drop 的期間；staged 取樣為零也不是 peak 為零。counts 接近不能排除等量但不同 ID 的孤兒。需 recall→取消／未 restore→drop、restore 失敗→drop、重複 load 的 soak test，記錄每次轉移的 ID 集合、host/device bytes，確認清空後回到基線。 |

目前 `Model = undefined` 的新增測試在碰到 Model 前就返回，不能僅因使用 `undefined` 便判定它們有 UB；但也不能把這些 early-return 測試當成 GPU restore 覆蓋。原 placement 測試是否只讀已初始化欄位，仍需完整函式確認。

## 3. 被忽略的風險，依嚴重度排序

1. **隔離仍有未覆蓋路徑。**  
   未證明所有污染根因，不應要求無限範圍的「證明沒有 bug」；但共享 staged state、partial restore、in-RAM copy／stale 正是本次修改直接相鄰的狀態轉移，應有明確測試。

2. **fail closed 被過度擴張。**  
   現有證據證明協定仍健康時的明確拒絕能 fallback；沒有證明 GPU 部分失敗、失聯、壞 frame 都能安全恢復。對不可恢復錯誤，停止服務也可以是正確行為，不能強求繼續執行。

3. **記憶體低餘裕與 leak 判定仍不足。**  
   新 ABBA 有利，但不抵銷完整回歸的低谷；稀疏 held 計數不等於 leak-free，事後判準也不能冒充預先通過。

4. **測試執行互斥與資料歸屬。**  
   `fp_gate_20261220_2149` 的執行時間延伸到 22:40，而 memory 結果目錄名為 `abba_mem2_p22_p24_20261220_2155`。目錄名不足以證明重疊，但兩套測試都會切換同一服務 binary。是否互斥 **unverified**：需該 ABBA 的逐 arm runner log、時間戳、live MD5，以及 orchestration lock 紀錄。歸因 job 另顯示 `Ran now: failed`，需該 job 的 exit／失敗紀錄，區分測試失敗與後處理失敗。

5. **效能與優先權可用性沒有完整歸因。**  
   decode ABAB 不能解釋主負載 −17%、revisit 變慢或新增 P0 rejection；低 clocks 與吞吐下降的因果關係仍未證明。

6. **報告口徑可能誤導。**  
   S4 59/59 都 `finish=length`，只有 37 valid；「引擎截斷 0」不是「沒有輸出長度截斷」。S1 101/101 與 scenario 的 91 筆、90 valid 也需區分統計單位；由 gate 產生腳本及原始工具呼叫紀錄核對，不能混用。

## 4. 判斷：**hold**

**保留 p24-ack 作為受監控的暫時服務版本，不回退 p20／p22；暫不打正式 release tag。** p23 也缺少這次補上的 ack 保護，沒有證據支持為了審查 HOLD 而退回 p23。

改為 **release** 所需的最小證據：

1. **補狀態轉移測試**：共享 staged snapshot＋cut-in／取消、pool-full＋recall、in-RAM copy／stale、雙 rank partial restore failure；核對兩 rank 實際內容及後續請求，不只 health。
2. **補 rank 1 state-part 區辨測試**：完整版本通過、nostate 失敗，落實逐步保留有正面效果的變更。
3. **補生命週期與傳輸失敗驗證**：drop／cancel 後 ID 集合及 bytes 回到基線；ack 傳輸錯誤不得無限等待或帶著失同步狀態繼續服務。
4. **核實 gate 與實驗來源**：提供開跑前規則、單一 baseline run、ABBA／S8 互斥紀錄，保留原始 fail 與事後重分析，不能改寫歷史結果。
5. **釐清主負載與 P0 rejection 的 release 契約**：以固定起始 Imprint、相同 workload（兩邊均含 S8）、完整 clocks／排程紀錄，做 p23 對 p24 單次對單次比較；若 P0 不得被拒絕是既定硬門檻，必須實際通過，不能由 41/41 probes 代替。

上游 PR 現在即可提交為待審版本。結論應寫「修復已重現的 recall placement 污染，新增 follower ack 與 cold fallback」，不要寫「所有污染已根除」「零記憶體成本」或「所有 gate 無條件通過」。