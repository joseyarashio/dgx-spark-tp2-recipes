# 1. 逐項審查 P1–P4 與前次各 blocker 是否關閉

## P1：前次五項 HOLD blocker 都已關閉 — **部分同意**

五項都有新增證據，但「已驗證主要失敗模式」、「沒有重現先前的退化」及「已證明不存在其他問題」是不同程度的結論。

| 前次 blocker | 判斷 | 關閉狀態 |
|---|---|---|
| B1：rank 1 失敗造成 TP 失聯或不一致恢復 | 部分同意 | 主要失敗模式已關閉；協定異常及部分恢復仍需確認 |
| B2：placement、rank 1 state part、p20 根因歸屬 | 同意限定範圍內的結論 | 已關閉已知重現案例的歸因問題 |
| B3：缺少直接污染判定器 | 部分同意 | 判定器已建立；隔離正確性的涵蓋範圍仍不足 |
| B4：雙節點記憶體成本及 rank 1 leak | 部分同意 | 大幅退化未重現；leak 與長時間餘裕尚未完全關閉 |
| B5：同步 restore 導致 P0 秒級延遲 | 部分同意 | 直接 restore 耗時問題已關閉；P0 延遲及主負載退化的完整歸因未關閉 |

### B1：rank 1 失敗路徑 — **主要問題已修正，但不能寫成所有失敗均 fail closed**

**支持關閉的證據**

`3b049d8764` 改變了原本最危險的協定行為：

- `snap_load` 不再失敗後直接 `continue`、讓 rank 0 誤以為成功。
- `snap_restore` 遇到 `UnknownSnapshot` 不再直接退出 `follow`。
- rank 0 只有在自身恢復成功且收到所有 follower 的正面 ack 後，才設定 `start = sn.at` 和 `s.cached`。
- 任一方恢復失敗，rank 0 將 snapshot 標為 stale、設定 `reuse_failed`，保留 `start = 0`。
- `d420189a99` 將 follower 拒絕載入與 rank 0 讀檔失敗區分，避免 follower 暫時性失敗就直接遺忘已學習的檔案。

實機故障注入結果：

| 測試 | rank 1 refusal | rank 0 fallback | 答案 | 雙 rank restart |
|---|---:|---:|---|---:|
| `TF_DS_RECALL_FAULT=load` | 1 | 1 | 正確 | 0 |
| `TF_DS_RECALL_FAULT=restore` | 1 | 1 | 正確 | 0 |

原本「rank 1 無法持有 snapshot，之後因 UnknownSnapshot 離開主迴圈」的問題，已有程式碼及實機證據支持關閉。

**漏看或說錯之處**

1. **故障注入是提前拒絕，不是實際 CUDA 配置或複製失敗。**

   `loadHalf` 的 `.load` 在任何配置前返回；`restoreHalf` 的 `.restore` 在 `importExtent` 前返回。

   因此已驗證的是拒絕協定及 fallback，而不是：

   - `DeviceBuffer.alloc` 成功、HtoD 失敗；
   - `importExtent` 已部分寫入後失敗；
   - `snapCopy` 失敗；
   - rank 0 自己配置或恢復失敗；
   - CUDA 錯誤後 context 是否仍可執行 cold prefill。

   這些情況是 **unverified**。需要在 `lanes.zig` 的 `loadHalf`、`restoreHalf`、`restoreKept` 各操作後增加單次 fault point，重跑 `benchmarks/repro_recall_clobber.py`，並在故障後追加下一次正常 recall。

2. **負面 ack 與通訊失敗是不同問題。**

   `peerAcks` 能處理正常收到的 `0`，但 `recv` 失敗、frame 長度錯誤、連線中斷會直接傳回 error。這不必然是錯誤設計；通訊失效時停止服務可能比繼續執行更安全。但不能把它描述為一律 cold fallback、TP 不失聯。

3. **每個故障模式只有一次實機觸發。**

   已足以支持基本功能，但不足以排除反覆失敗後的 staged 殘留、協定錯位或下一筆請求使用錯誤 snapshot。

**判斷：**前次最具體的致命錯誤已修正。剩餘的部分寫入與協定錯誤，需依第 2 節處理，尤其是 rank 0 讀 ack 的錯誤清理。

---

### B2：placement 是根因，且 p20 也受影響 — **同意，但限於已重現的污染路徑**

此次 attribution 是前次缺少的必要證據。

| Arm | Placement | rank 1 state part | 結果 |
|---|---|---|---|
| 原始 p20 | 舊行為 | 舊行為 | RED 5/5 |
| p20 + 四項修正 | 修正 | 修正 | GREEN 5/5 |
| `base0` | 故意恢復錯誤放置 | 修正 | RED 5/5 |
| `nostate` | 修正 | 跳過恢復 | GREEN 5/5 |
| p24-ack | 修正 | 修正 | GREEN 5/5 |

而且每一個 RED 都是 A 的 warm 答案變成 B 的 `434`，不是單純回答品質下降。

可以成立的結論：

- 原始 p20 確實可以觸發這條污染路徑，不再只是 commit 歷史推論。
- x3gm 不是觸發這個錯誤的必要條件。
- 在其餘修正存在的情況下，恢復 base 0 錯誤放置足以重現污染。
- 在本重現案例中，即使跳過 rank 1 state part 恢復，修正 placement 後仍可避免 A 被 B 覆寫。

**不能延伸的結論**

1. `base0` 讓兩個 rank 都 import 到 base 0，沒有分別測量 rank 0 單獨錯放與 rank 1 單獨錯放。不能把全部污染精確歸因於其中一個 rank。

2. `p20fix` 套用了四個 commits，不是 placement-only 的 p20 binary。證明的是完整 backport 有效。

3. `nostate` 只通過特定重現案例，沒有該 arm 的 S8、leak replay 或 rank-local state checksum 結果。

4. 原始 p20 存在可重現缺陷，不代表已證明歷史生產請求發生資料外洩。

5. x3gm 是否改變錯誤的觸發頻率仍是 **unverified**。需要相同起始 Imprint、相同 corpus、相同流量的 p20／p22 S8 對照，而不是只用 deterministic repro。

另有一項紀錄問題：attribution runner 已寫出 `ATTRIB_OK` 並成功恢復 p24，但後續 `Triggered job ... Ran now: failed`。該失敗是否只是結論通知工作失敗，屬 **unverified**；應核對 job `719c3e584259` 的執行紀錄。現有資料不足以因此否定前面的 25 次重現結果。

**判斷：**已知 base-0 clobber 的根因與受影響版本，這一項可以關閉。不應再使用「所有污染都由 placement 造成」的措辭。

---

### B3：直接污染 fingerprint gate — **判定器已建立，但不能當成完整隔離證明**

**支持關閉的證據**

S8 直接從 corpus 計算 truth，檢查請求回答，而不是依靠 DSML 作為替代指標。

| 測試 | 全部 S8 錯誤 | 實際 warm／cached 的錯誤 |
|---|---:|---:|
| `ctl_base0` | 2/32 | 2/17 |
| p24 20 分鐘 | 0/31 | 0/25 |
| p24 完整回歸 | 0/58 | 0/34 |

正控制的兩筆錯誤都有 `cached=2048`。同一個正控制的 S4 DSML 卻是 `0/24`。

這直接證明前次只看 DSML 的不足：**有回答錯誤時，DSML 仍然可以是零。**

**仍需限定的部分**

1. **2/32 與 0/31 不足以單靠統計差異證明污染率已大幅下降。**

   在兩組錯誤率相同、固定總共兩筆錯誤的假設下，兩筆都落入 32 筆 control 的單側 Fisher 機率約為 0.254。

   此測試的價值是正控制確實能讓 detector 報錯。主要因果證據仍是前面的 RED/GREEN ablation。

2. **不能把 0/58 當成 58 次已確認的 warm 隔離測試。**

   完整回歸雖有 43 筆 warm-tagged，但實際 `cached>0` 只有 34 筆。

   即使假設每筆獨立且錯誤率固定，0/34 的單側 95% 錯誤率上界仍約為 8.4%；而這些請求又來自有限的 shared corpora，獨立性未必成立。

3. **正控制兩筆都是同一 corpus。**

   `fp_20261221_2000_1` 的兩題分別答成 `20261221`、`290`。dossier 沒有證明這兩個值來自哪一個其他請求，也沒有給出同一 corpus 的 cold 對照。

   可以稱為 fingerprint mismatch，不能逐筆認定為已確認的跨請求資料外洩。

4. **相同 seed 不等於相同 cache exposure。**

   `ctl_base0` recalled 12 次，p24 recalled 28 次；control 有 9 筆 warm-tagged 實際為 cold，p24 為 0 筆。這可能是錯誤放置本身造成的快取行為差異，也可能有磁碟起始狀態差異。

   `results/fp_gate_20261220_2149` 各 arm 開跑前的 Imprint manifest 是否一致：**unverified**。

5. **S8 沒有按 restore 類型分層。**

   尚缺以下直接驗證：

   - in-RAM in-place restore；
   - in-RAM `copyExtent`；
   - stale／eviction 後重用；
   - 同一 staged snapshot 的兩次恢復；
   - 同時有 live stream、cut-in、pool pressure 時的 recall。

   需將 S8 request ID 與 `lanes.zig` 各次 `snap_restore` 的 snapshot ID、`from`、`to`、staged／copied／in-place 分類聯結。

**M4 的判斷**

前次未解釋的兩筆 M4 現在有 `cached=0`、60-token prompt、system prompt 要求使用工具但沒有送工具等資訊。這使「與一般 warm recall 污染無關」成為合理判斷。

但完整回歸報告有 3 筆 M4/M4b no-tools DSML，不是 2 筆。第三筆是否同樣 `cached=0`、相同 prompt 契約，仍為 **unverified**。需核對 `p24ack_fullreg_20261221_0150/scenario` 的三筆原始 request／response。

**判斷：**前次「沒有直接污染 gate」可以關閉；「所有 cache 路徑均有隔離保證」不能關閉。

---

### B4：雙節點記憶體與 rank 1 leak — **部分同意**

#### 雙節點 ABBA 確實推翻了「p24 必然比 p22 少數百 MiB」的強結論

依 owner 規則，以單次對單次、相鄰反向配對比較，不採 composite baseline。

下表為 p24 減 p22，正值表示 p24 有較多可用記憶體。

| 指標 | r2 p24 − r1 p22 | r3 p24 − r4 p22 |
|---|---:|---:|
| Node1 min | +0.394 GiB | +0.116 GiB |
| Node1 p1 | +0.252 GiB | +0.104 GiB |
| Node1 median | −0.014 GiB | −0.104 GiB |
| Node2 min | +0.133 GiB | −0.072 GiB |
| Node2 p1 | +0.118 GiB | −0.077 GiB |
| Node2 median | −0.002 GiB | −0.129 GiB |

可以得出的結論：

- Node1 的 min、p1 在兩組比較均優於 p22。
- Node2 尾端指標沒有一致方向。
- 兩節點 median 在兩組比較均略低於 p22，其中第二組下降約 0.10–0.13 GiB。
- 本次 p24 沒有重現先前 p23 ABBA 的一致低水位下降。

**因此我接受「沒有重現明確的記憶體退化」，不接受「證明沒有 binary effect」。**

尤其程式碼仍有可辨認的新增成本：rank 1 的 device state part 與未 restore 前的 host rows。p24 移除了 p23 的 `host_b` 再 `dupe` 的暫時性重複配置，可能改善尖峰，但這項改善的獨立效果沒有量測。

#### 前次 COSTS_MEMORY 不能由本次 ABBA 直接取消

前次比較是 p22／p23，本次是 p22／p24。p24 已經改變配置流程、錯誤處理及雙 rank 同步方式。

所以前後結果不同可以來自：

- 測量噪音；
- 不同 Imprint 狀態；
- 各 arm 完成量不同；
- p24 相對 p23 的真實記憶體改善。

哪一種解釋成立是 **unverified**。若要回答 p24 相對 p23 是否改善，應另做 p23／p24 的雙節點單次配對，而不是拿兩組不同版本 ABBA 互相抵銷。

#### rank 1 leak：新的規則合理，但資料不足以稱為已證明無 leak

原來 `>64 states` 的判斷違反 scale-invariant 原則。改為和 rank 0 prompt-cache state count 對照，比絕對門檻合理。

但本次存在四個問題：

1. **規則是看到資料後才修改。**原 verdict `LEAK_SUSPECT` 有保留是必要的，但新規則首次應用於同一批資料，屬探索性重判，不是獨立驗證。

2. **只有六個樣本。**

   - r2：48 → 85。
   - r3：46 → 56 → 61 → 64。

   兩個 arm 的記錄都只有上升，沒有觀察到穩態、回落或清空後回到基線。

3. **紀錄每 16 次 drop 才產生。**`staged=0` 只代表六個取樣點都是零，不代表兩次取樣間沒有長時間或大量 staged 持有。

4. **count 相近不能證明 ID 與 bytes 一致。**一個遺留的 device buffer 和一個缺少的合法 buffer，在 count 上可以互相抵銷。

另外，r2 摘要的 `held.n=2`，但 `vs_rank0` 有六筆，後四筆又出現在 r3。這表示至少摘要的資料範圍與 arm 邊界不一致，需核對 `results/abba_mem2_p22_p24_20261220_2155` 的原始 rank 1 log 與 verdict 產生器。

**建議的 scale-invariant leak gate：**

- 在協定完成、ไม่มี in-flight primitive 的同步點，對照雙 rank 應持有的 snapshot ID 集合。
- 每個完整 `load → restore/drop` 或 `load → cancel/drop` 循環後，核對 staged ownership、device ownership 與可歸屬 bytes。
- 清空相同測試所建立的 snapshots 後，確認該批資源回到測試前基線。
- 不以固定 slot 數、固定 kept count 或任意容許多一筆來代替 ownership invariant。

**判斷：**雙節點記憶體缺測問題已關閉。重大 leak 沒有觀察到，但「rank 1 無 leak」仍未被充分證明。

---

### B5：restore 成本及 P0 延遲 — **直接同步 restore 的疑慮已大致排除**

19 次 recalled restore：

| 指標 | rank 0 自身操作 | 等待 follower ack |
|---|---:|---:|
| p50 | 1.111 ms | 0.012 ms |
| p90 | 1.681 ms | 0.019 ms |
| max | 6.052 ms | 2.484 ms |

即使將兩個最大值相加，這兩段已測量的操作也只有 8.536 ms。不能用它們直接解釋數秒的 P0 TTFT。

前次提出的「把 rank 1 import 移到同步 restore，造成秒級主迴圈阻塞」假說，在此次取樣範圍內不成立。

**但 P1 把其他原因說得太確定。**

1. 只有兩筆 near-recall P0，不能以 `p50=3.43s` 和其餘 20 筆的 `0.21s` 建立因果關係。

2. 新增 instrumentation 是 rank 0 自身 restore 和等待 follower ack，不是完整 recall 關鍵路徑。

   尚未涵蓋：

   - `snap_load` 的磁碟讀取；
   - rank 1 HtoD 與 load ack；
   - placement／eviction；
   - scheduler 排隊；
   - recall 前後其他同步操作。

3. 最長實測 recalled restore 是 61,440 tokens。155,648 tokens 是 in-place／copied 的上限，不可混為 recalled restore 的上限。

4. 「P0 慢是同時存在長 prefill」的逐請求時間線未提供，是 **unverified**。需要 `results/p0_restore_20261221_0112` 的 P0 arrival、queue、prefill start/end、snap_load、snap_restore、first-token timestamps 聯結。

完整回歸 P0 p50 已降至 0.833s，優於 p23 的 1.352s，也優於 p22 的 1.153s，可以降低前次 median regression 的嚴重度。但 p95 仍為 9.504s，接近 p23 的 9.78s，高於 p22 的 5.45s。

**判斷：**不再以同步 restore 耗時作為獨立 release blocker。其他排程與負載退化仍須保留。

---

## P2：現在 release p24-ack、打 tag、寫 README、提交 upstream — **部分同意**

同意：

- 保留 placement 修正。
- 保留 ack 協定。
- 保留 x3gm，沒有理由為此回到已確認會污染的 p20。
- 可以開始準備 upstream PR，甚至先送出供審查。
- 將 placement 與 rank 1 state part 分開說明。

不同意現在直接以正式 production release 名義打 `v2b2-p24-ack`。

理由不是要求證明所有可能的污染都不存在，而是尚有三個可以具體驗證、且與本次改動直接相關的問題：

1. ack 接收失敗的清理路徑可能重讀答案或失去協定同步。
2. 新增 rank 1 state part 恢復缺少能判斷其正確性的測試。
3. staged snapshot 共享使用及失敗後 ownership 尚未有整合測試，現有 leak 證據又是事後改規則的六個取樣點。

另外，完整回歸本身是條件通過，不是無條件 PASS。

---

## P3：記憶體、吞吐量、C2、先前 ABBA 都是非 blocker — **部分同意**

### 3.1 Node1 記憶體：可接受條件通過，但不能寫成通過原始 3.0 GiB 閘門

| 指標 | p24 完整回歸 |
|---|---:|
| Node1 min | 2.896 GiB |
| Node1 median | 3.535 GiB |
| Node1 <3.0 GiB | 2 秒 |
| Node1 <2.8 GiB | 0 秒 |
| Node1 swap growth | +2.9 MiB |
| Node2 min | 4.038 GiB |
| Node2 swap growth | 0 |
| OOM／crash／restart | 0 |

正面證據是這次的 swap 成長明顯低於前次 p23 clean run，並且沒有持續低於 3.0 GiB。

但有以下限制：

- 最低值確實低於 3.0 GiB，約差 106 MiB。
- 距離 2.8 GiB 只有約 98 MiB，不算充裕。
- 202,752-token learn write 與 rank 0 RssAnon 增加 0.15 GiB 在同一秒，支持有關聯，但尚未做有／無 write 的因果對照。
- `conditional pass` 是否確實依照開跑前已宣告的完整規則判定，是 **unverified**。dossier 有 operator 說明與 cron 結論，沒有提供該次 runner 的原始 gate predicate、允許低於 3.0 的時間限制與 swap 判定實作。

應提供 `results/p24ack_fullreg_20261221_0150` 對應 runner 的版本及開跑前 gate 設定，並以其原始 `mem.jsonl` 重算。

**若條件規則確實預先存在，我不把這次 2 秒低谷單獨列為 blocker。**若是看到 2.896 GiB 後才加入例外，則不能判為通過。

### 3.2 主負載完成量下降 17%：目前不能歸因於時脈

| 指標 | p23 clean | p24 clean |
|---|---:|---:|
| 主負載完成量 | 669 | 558 |
| valid | 578/598 | 479/503 |
| valid 比率 | 96.7% | 95.2% |
| 主負載 429 | 7 | 1 |
| 初始 Imprint states | 4003 | 4533 |
| ≥2350 MHz | 93.9% | 64.2% |

完成量下降約 16.6%，valid 完成量下降約 17.1%。

但有一個比時脈更直接的混雜因素：**p24 增加了 S8，而 p23、p22 沒有。**

依本次 scenario summary：

```text
S1 + S2 + S3a + S3b + S4 + S5 + S6 + S7
= 91 + 86 + 181 + 33 + 59 + 48 + 6 + 54
= 558
```

這正好是 reported main completions。額外 58 筆 S8 不在 558 內，但會使用服務資源。

如果只把 S8 加回，請求數變成 616，與 669 的差距約 7.9%。**這不是等效吞吐量計算**，因為 S8 和其他 scenario 的 token、prefill、decode 成本不同；它只說明目前的 −17% 不是相同工作負載的直接比較。

其他混雜因素：

- 初始 Imprint states 多 530 筆。
- 時脈比例只表示超過指定 MHz 的時間比例，不是平均運算能力。
- p22 時脈比例 68.0%，卻完成 689 筆；時脈比例接近 p24 並沒有對應相近完成量。
- p24 的短測 ABBA r2 在時脈資料未提供的情況下就有 347/398，r3 則是 298/344，存在明顯 arm 間變動。
- P0 median 改善，不代表主負載容量沒有退化。

**不能將 −17% 直接認定為 binary regression，也不能以低時脈解釋掉。**

需要 p23／p24 各自單次、相同 S8 設定、相同 Imprint 起始 manifest、相同 seed 和負載時間的對照。另記錄：

- input／cached／generated tokens；
- cold prefill tokens；
- 完成及取消的工作量；
- `snap_load` 次數與總等待時間；
- clock、溫度、queue depth。

這項目前是重要的 release qualification 缺口，而不是已歸因完成的非 blocker。

### 3.3 C2：同時段重測足以解除持續性 regression 的疑慮

完整回歸：

```text
109.92 < 111.36
```

低於 gate 約 1.29%，`decode gate rc=1` 是事實。

同時段 ABAB 依單次比較：

| 比較 | p24 C2 | p23 C2 | 差異 |
|---|---:|---:|---:|
| r1 對 r2 | 113.25 | 115.74 | −2.15% |
| r3 對 r4 | 118.76 | 116.94 | +1.56% |

兩次 p24 都超過原本單一 baseline 117.22 所產生的 111.359 門檻，而且兩組差異方向相反。

這足以支持：

- C2 持續性 binary regression 未重現。
- 依「單層未過則同時段重測」的規則，可以解除這一項。

但原始完整回歸仍是 C2 FAIL，不能改寫為原始 gate PASS。同時段測試也沒有重現主負載跑完 49.7 分鐘後的狀態。

另有一項摘要錯誤：C4 的 p24 為 147.04、147.69，兩個都高於 p23 的 145.02、145.48。verdict 的 `no binary order` 若字面意思是「兩版本沒有數值排序」，則與資料不符。這是有利於 p24 的方向，不構成阻擋，但應核對 `results/decode_abab_p24_p23_20261221_0710` 的 verdict 產生器，確認它實際使用的是排序還是 tolerance。

### 3.4 被低估的其他 gate 問題

- `P0 41/41` 只涵蓋獨立 P0 probes；burst2 另有 1 筆 P0 429。兩者不矛盾，但不能宣稱所有高優先級請求都成功。
- 主負載唯一 429 等了 25 秒。burst1 另有 15.010、18.008、21.008 秒才拒絕的請求。不能寫成拒絕延遲正常或全部快速拒絕。
- S4 是 59/59 `finish=length`，只有 37/59 valid。`engine_failures` 為零不代表沒有輸出長度截斷。
- cron 說 `S1 工具 101/101`，scenario summary 卻有 91 筆、90 valid、88 筆 `finish=tool_calls`。可能是 tool-call 級別與 request 級別統計不同，但定義是 **unverified**。需提供對應工具計數器與原始事件。
- runner 雖執行超過一小時，scenario 本身仍只有 49.7 分鐘，不能標為一小時持續主負載 marathon。

其中 burst P0 是否屬於硬 gate，需要原始 runner 契約判定。若契約要求 `p0_rejected == 0`，這次就是 FAIL，不能用普通 P0 的 41/41 抵銷。

---

## P4：rank 1 state part 沒有能抓到其缺失的測試，但依正確性保留 — **同意保留，不同意長期只靠 code reading**

`nostate GREEN 5/5` 說明：

> 這個 clobber 重現主要依賴錯誤的 rows placement，不足以驗證 rank 1 自身 state part 的恢復。

這並不證明 rank 1 state part 不需要恢復。

依 `restoreHalf` 與 `restoreKept` 的結構，恢復 prompt state 包含兩個部分：

1. 指定 extent 的 compressed rows。
2. 指定 slot 的 rank-local state part。

只恢復 rows、保留 slot 原有 state，除非模型能證明該部分不會被讀取或會在讀取前完整重建，否則不能認為正確。

我支持保留此改動，但應要求一個直接檢查 state 的 regression test，而不是繼續擴大同一個回答重現案例的次數。

**建議測試 `rank1_recall_state_roundtrip`：**

1. 在 rank 1 保存 A 的合法 snapshot state part 與 rows。
2. 用另一個狀態 B 改變目的 slot 內容，確認測試所比較的有效 state bytes 確實不同。
3. 將 A 存入磁碟並經正常 `snap_load`／`snap_restore` 路徑恢復。
4. 在下一個會修改 state 的模型操作之前，核對 rank 1 slot 的有效 state bytes 與 A 保存時的內容。
5. 同時核對 rows 位於 rank 0 指定的 extent。
6. 使用相同測試跑 `nostate`，必須失敗；跑 p24，必須通過。

若 state 含有不具語意的 padding 或非確定性欄位，應只比較 `snapCopy` 契約定義的有效部分。該契約需查閱模型的 `snapBytes`、`snapCopy` 和 slot state layout 實作，目前是 **unverified**。

這是一個明確、範圍有限，而且應可比整輪回歸更直接回答 P4 的測試。

# 2. 修正程式碼審查

## 2.1 Rank 0 placement 與 staged-state lifecycle

### 正確的部分

依原修正說明及本次 diff：

- staged snapshot 尚未持有 pool rows，不應因 placeholder `base=0` 而被視為 resident extent。
- `placeKept` 對 staged state 使用無來源的配置邏輯是合理的。
- `keptOver`、`staleOver` 和 victim selection 排除 staged state，與此 ownership 模型一致。
- staged rows import 後更新 `sn.base`、`sn.end`，避免繼續保留 placeholder。
- `restoreKept` 將 rank 0 device buffer 的配置與 HtoD 放到同一 scope，使用 `errdefer buf.free()`。在 HtoD 失敗時，比原本直接先賦值給 `sn.buf` 的作法安全。
- `snapWriteFn` 對未放置狀態返回 `SnapshotNotPlaced`，避免將 placeholder 當成有效 extent 寫回磁碟。
- `deinit` 補上未放置 host parts 的釋放。

### 疑點一：新增 ack 後的非正常退出可能留下雙 rank 不一致

現在的順序是：

```zig
const asked = try self.begin(.snap_restore);
// send frame
self.restoreKept(...) catch {
    restored = false;
};
if (asked and !try peerAcks(m.followers())) {
    restored = false;
}
```

如果 `restoreKept` 已成功，但 `peerAcks` 本身返回 error，而不是正常返回 `false`，會直接經 `try` 退出。

此時可能已發生：

- rank 0 的 `staged_a`／`staged_b` 被釋放；
- rank 0 的 `sn.base` 和 `sn.end` 已更新；
- rank 0 已在新 extent 寫入 rows；
- rank 1 的實際恢復結果未知。

後面的 `staleOver`、`sn.stale = true`、`s.reuse_failed = true` 都不會執行。

**這條控制流程由 diff 可以確認。**是否能在相同 TP session 中繼續接受下一筆請求，則是 **unverified**。

需檢查：

```bash
git grep -nE 'fillOpen|reuse_failed|peerAcks|BadFrame' d420189a99 -- zig/src/
```

以及 link 的錯誤處理與 engine 上層退出策略。

若任何 transport error 都會使 TP session 確定被銷毀並重建，此風險主要是 availability；若錯誤只是傳回單筆 request，而 session 繼續使用，則是隔離正確性問題。

### 疑點二：restore 失敗後 mixed staged state 的 ownership

以下狀態需要分別確認：

| rank 0 失敗位置 | `staged_a` | `staged_b` 在 fallback 後 | 可能持有資源 |
|---|---|---|---|
| device alloc | 保留 | null | host A |
| HtoD | 保留 | null | host A |
| importExtent | null | null | device A |
| snapCopy | null | null | device A、已寫入 rows |
| follower 拒絕、rank 0 成功 | null | null | device A、已寫入 rows |

`deinit` 根據 `staged_a == null` 決定是否釋放 `sn.buf`，在目前可見的建立順序下有邏輯依據。

但正常 `snapDropFn` 是否也能處理 `staged_a != null && staged_b == null`，本次 diff 沒有提供完整實作。

此外，若其他程式只以 `staged_b != null` 判定 staged，則 alloc／HtoD 失敗後的 stale snapshot 可能不再被辨認為未放置；還需看各函式是否先排除 stale。

**unverified：**

```bash
git show d420189a99:zig/src/families/dsv41/lanes.zig
```

逐一檢查 `snapDropFn`、`deinit`、`placeKept`、`keptOver`、`staleOver`、snapshot removal 和 eviction predicates。

建議加入測試：

```text
rank0_alloc_fail_then_drop
rank0_htod_fail_then_drop
rank0_import_fail_then_drop
rank0_snapcopy_fail_then_drop
rank1_nack_after_rank0_success_then_drop
```

每條都應驗證 host/device ownership 最終歸零，且下次 cache lookup 不會恢復該 stale state。

### 疑點三：失敗後 `start = 0` 不等於所有模型狀態已重置

`start` 保持零、`reuse_failed=true` 是必要條件，但不能單靠這兩個欄位證明冷啟動完全忽略部分恢復過的 slot state。

例如，rank 0 已 `snapCopy` 成功，rank 1 在 import 前拒絕，兩邊 slot 的初始內容不同。

現有 restore injection 能得到正確答案，支持一般 fixture 的 fallback 正確。但部分寫入後的冷啟動是否會完整初始化所有可讀 state，仍是 **unverified**。

需查：

```bash
git grep -nE 'reuse_failed|snapCopy|importExtent|copyExtent' d420189a99 -- zig/src/
```

再以 post-import、post-snapCopy 的故障測試，核對下一個 cold prefill 與真正 cold baseline 的有效 state 或輸出。

---

## 2.2 Rank 1：load、restore、drop 與資源管理

### `loadHalf` 的配置順序基本合理

新的流程：

1. 拒絕重複 ID。
2. 讀取 host A 與 rows。
3. 配置 device A。
4. HtoD。
5. 分別為 kept、staged 預留容量。
6. 兩個 `putAssumeCapacity`。

這避免 p23 先插入其中一個 map、再處理另一個 map 配置失敗的複雜回滾問題，也避免原本額外的 host rows 複製。

`defer`／`errdefer` 在可見成功與錯誤出口的責任分配合理。

### `restoreHalf` 的主要失敗行為已改善

```zig
const rows = if (staged.fetchRemove(id)) ...;
defer if (rows) |b| gpa.free(b);
```

無論 `UnknownSnapshot`、`importExtent` 或 `snapCopy` 失敗，都會釋放已取出的 staged rows。

保留 `kept` 中的 device A 到 `snap_drop`，在所有失敗狀態最終都收到 drop 的前提下合理。

但此處有三項後續風險。

#### 風險一：drop 是必要的協定操作，卻採 best effort

```zig
if (self.begin(.snap_drop) catch false) {
    self.wire.int(self.gpa, u64, id) catch {};
    self.flush() catch |err| ...;
}
```

這裡直接吞掉 `begin` 或 `wire.int` 的錯誤。

特別是 `wire.int` 失敗後仍然執行 `flush()`，有可能送出不含完整 ID 的 frame。是否必然如此取決於 `begin`、`wire.int` 和 `flush` 實作，為 **unverified**。

但至少可以確定：這段程式沒有保證失敗後 peer snapshot 一定被清除。

應改為：

- frame 完整建立後才送出；
- 若無法送出必要的 cleanup，明確標記 session 不再安全，或者保留可追蹤的待清理 ownership；
- 不可在協定內容組裝失敗後無條件 flush。

測試 `snap_drop_frame_build_failure`，用受控 allocator failure 驗證 rank 1 不會收到缺少 ID 的 frame。

#### 風險二：重複 ID 拒絕與清理的組合

`loadHalf` 已避免直接覆寫舊 buffer。但若 follower 因 `DuplicateSnapshot` 回覆 false，rank 0 會對這個 ID 發送 `dropOnPeers(id)`。

這可能移除 follower 原本已存在的合法 snapshot，而不是只移除此次 recall 新建的資源。

正常情況下 `next_snap` 單調遞增，這條路徑應不常見；是否實際可達是 **unverified**。現有 duplicate test 只測函式拒絕，不測完整協定。

需要 `duplicate_load_preserves_or_invalidates_existing_owner` 整合測試，確認重複 ID 不是被當成一般 allocation failure 靜默處理。

#### 風險三：相同 key、相同 token 數不代表雙 rank 檔案一定屬於同一份 snapshot

可見的 follower header 驗證只有 magic、version、`at`。

是否另有跨 rank 一致的 generation、內容識別或完整寫入保證，必須檢查 `snapWriteFn`、`snapPath`、`snapForgetFn` 和 file publish 流程，現有 diff 不足，為 **unverified**。

這不是本次新增缺陷的證明，但 ack 只證明 `loadHalf` 成功，不證明兩個 rank 讀的是同一代 snapshot。

可用 `paired_snapshot_generation_consistency` 測試驗證中斷寫入後的 recall 是否拒絕不一致的檔案組合。

---

## 2.3 Ack protocol：有一條需要在 release 前釐清的具體錯誤路徑

### `snap_load` 的 `errdefer` 可能重讀 ack

程式：

```zig
var answered = false;
errdefer if (asked) {
    if (!answered) _ = peerAcks(self.m.followers()) catch false;
    self.dropOnPeers(id);
};

// ...

if (asked) {
    held = try peerAcks(self.m.followers());
    answered = true;
}
```

`answered` 只在 `peerAcks` 正常完成後才變成 true。

假設第一次 `peerAcks`：

- 已經消耗一個 frame；
- 但因 `got.len != 1` 返回 `error.BadFrame`。

此時 `answered` 仍是 false，`errdefer` 會再呼叫一次 `peerAcks`。

在本次 TP=2 架構下，rank 1 對每個 primitive 只送一次 ack；若連線仍開著而沒有下一個 frame，第二次接收可能等待一個根本不會出現的回答。

多 follower 環境還可能涉及已消耗部分 follower 答案後從第一個 link 重新讀取，但本次不需要依賴多 follower 才能產生疑慮。

是否實際永久阻塞，取決於 `link.Link.recv` 的 frame 驗證與 timeout，為 **unverified**。

**必須補的測試：**

```text
snap_load_ack_bad_frame_does_not_reread
snap_load_ack_disconnect_terminates_session
snap_load_rank0_local_error_drains_one_ack
```

建議把「尚未開始接收」、「已經嘗試接收」、「已成功完成接收」分成明確狀態。通訊錯誤不得當成尚未讀過 ack 再無條件重試。

這是本次 diff 新增、而且可以用 socketpair 獨立驗證的問題。

### 現有 socketpair 測試沒有充分驗證 drain

目前的測試順序：

```text
第一輪：true, true
第二輪：false, true
第三輪：true, true
```

如果某個錯誤的 `peerAcks` 實作在第二輪讀到第一個 `false` 就提前返回，第二個 follower 的舊 `true` 仍留在 socket。

第三輪讀到舊 `true`，測試仍可能成功。

目前實作確實會迴圈讀完正常的所有回答，但該 unit test 沒有能力可靠捕捉未來的 early-return regression。

可改為：

```text
第一輪：true, true  → true
第二輪：false, false → false
第三輪：true, true  → true
```

若第二輪沒有 drain，第三輪就會讀到遺留的 `false`。

再加入 malformed frame 與 bounded-time completion 測試，涵蓋正常 NACK 以外的異常。

---

## 2.4 `placeKept`、`keptOver`、`staleOver`、`copyExtent` 與同時恢復

這部分是前次提出、此次仍未完整回答的隔離問題。

### 同一 staged snapshot 被兩個請求使用

本次 diff 顯示，一旦進入 `restoreKept`，沒有可見的 scheduler yield，且 rank 1 的 `follow` 是依 frame 順序處理。

因此，不應在沒有證據的情況下直接宣稱存在兩個執行緒同時 `fetchRemove` 的 race。

但仍需確認更外層的 scheduler 語意：

- 第一個請求可否在 placement 後、restore 前因 cut-in 或 FillBusy 返回？
- 第二個請求是否可持有同一個 `Snap*`？
- 第一個請求恢復或失敗後，第二個已選定的 `kept` 是否重新檢查 stale 和更新後的 base？
- `self.fill` 是否保證同一時間只有一個未提交的 placement？
- 第一個請求 active 時，第二個 `copyExtent` 是否可能把第一個的 live rows 當成可移動或可淘汰的來源？

完整 `fillOpen`、scheduler 及 snapshot pinning 實作不在 diff，為 **unverified**。

需要以下整合測試：

| 測試 | 必須成立的 invariant |
|---|---|
| `shared_staged_snapshot_two_requests` | 同一 snapshot 僅消耗一次 staged rows；第二次使用正確 resident source |
| `shared_staged_snapshot_first_restore_nack` | 第一筆 fallback 後，第二筆不能恢復已 stale 的 snapshot |
| `staged_recall_with_cutin` | 中斷與重入不造成未追蹤的 placement 或重複不必要淘汰 |
| `recall_with_active_extent` | 不覆寫任何仍在讀取的 live extent |
| `recall_pool_full` | 沒有合法 extent 時走已定義的拒絕或 fallback，不錯用 base 0 |
| `two_distinct_disk_recalls` | 兩份 staged states 都 import 到各自指定的 extent |
| `resident_copy_then_stale` | 已移動／失效的 snapshot 不再被當成有效來源 |

測試中的 pool 壓力應依實際 `pool_cap`、extent size 和 active ownership 建立，不應硬編碼 slot 數量。

### `copyExtent` 正確性仍缺少直接證據

restore timing test 記錄到 14 次 copied restore，證明該路徑在負載中執行過，但沒有提供這 14 次的內容指紋或雙 rank checksum。

因此只能說：

> `copyExtent` 路徑曾執行，未在該次 scenario 的一般錯誤指標中產生已知失敗。

不能說該路徑的隔離正確性已獨立驗證。

至少應在上述整合測試中對 `from`、`to`、有效 rows、slot state 與鄰接 kept state 做直接核對。

---

## 2.5 上游提交需要的內容

建議按語意拆成可獨立審查的 commits，而不是單純依現有歷史切割。

| Commit | 內容 |
|---|---|
| 1. Recall placement | rank 0 staged placement、placeholder 排除、rank 1 rows 延後至確定目的 extent 才 import |
| 2. Follower state restoration | rank 1 state part device ownership、HtoD、snapCopy，以及可被 `nostate` 打紅的測試 |
| 3. Failure protocol | `snap_load`／`snap_restore` ack、rank 0 recoverable failure fallback、transport failure policy |
| 4. Ownership cleanup | staged deinit、drop、duplicate ID、配置失敗、未 restore 的回收測試 |
| 5. Integration tests | deterministic repro、S8 positive control、shared staged／copy／fault cases |

第一個 commit 必須包含 rank 1 rows 的正確目的 extent 語意。不能只改 rank 0 placement，卻讓 rank 1 仍在 `snap_load` 時 import 到 placeholder base。

另外：

1. **協定相容性**

   新 rank 0 會等 ack，舊 rank 1 不會送；新 rank 1 會送舊 rank 0 未預期的 frame。

   混版是否會在 handshake 被拒絕是 **unverified**。需檢查：

   ```bash
   git grep -nE 'handshake|protocol|version|snap_load|snap_restore' d420189a99 -- zig/src/
   ```

   若沒有版本協商，至少必須明確規定兩個 rank 同批更新、同批回退，不能 rolling mixed deployment。

2. **fault injection 開關**

   `TF_DS_RECALL_FAULT` 雖註解為 tests only，實作是 runtime `getenv`，而且 stage 顯示 served binary 可以使用該開關。不能說這是只存在 test build 的程式。

   建議 upstream 將其放在測試建置選項下，或明確定義其 production 行為與啟動時告警。

3. **受影響範圍**

   明確寫出 p20 已實測 RED、p20 backport GREEN、x3gm 不是必要條件。最早引入 commit 若要宣稱為 `262249bf38`，需附：

   ```bash
   git show 262249bf38 -- zig/src/families/dsv41/lanes.zig
   ```

4. **不要把儀器版等同 release binary**

   實際候選：

   ```text
   d420189a99
   rank0 a044c5b4
   rank1 1693ce9e
   ```

   `a790c572f6`、`694a2c416a` 是 log-only 測試版本；`a31c99e33e` 是 ablation 版本。報告應逐項標明證據來自哪個 binary。

5. **安全性處理**

   已知錯誤屬於跨請求 context isolation 問題，應先與 upstream 確認適當的安全回報程序，再決定公開 PR 中的披露範圍。

# 3. 被忽略的風險（依嚴重度排序）

| 排序 | 風險 | 嚴重度 | 理由 |
|---:|---|---|---|
| 1 | 部分 restore 或通訊異常後，雙 rank 狀態可能不一致 | 高 | `try peerAcks` 的 error 路徑繞過 fallback invalidation；若 session 可繼續，可能影響後續請求 |
| 2 | 已確認舊版具有跨請求污染能力，歷史生產影響未評估 | 高 | p20 實機 RED 5/5；需區分有缺陷、測試觸發及歷史生產實際外洩 |
| 3 | rank 1 state part 恢復及共享 staged snapshot 缺少直接驗證 | 高 | 屬模型狀態正確性，不是純效能修改；`nostate` 仍通過所有該重現案例 |
| 4 | `snap_load` ack 重讀及 mixed-version 協定失配 | 高 | 新增同步協定可能造成阻塞或非預期 frame；目前只有正常 ACK/NACK 測試 |
| 5 | rank 1 殘留資源與 Node1 長時間記憶體餘裕 | 中高 | 六個 held 樣本、事後修改規則、無清空回基線證據；完整回歸 min 2.896 GiB |
| 6 | 主負載容量下降、P0 burst 拒絕、延後 429 | 中高 | 完成量比較混入 S8 和不同 cache 狀態；已有 25 秒拒絕及一筆 P0 burst 429 |
| 7 | S8 與 S4 被過度解讀 | 中 | S8 實際 cached exposure 有限，S4 只有 37/59 valid；仍不能覆蓋所有污染類型 |
| 8 | 報告與 gate 判定的可重建性 | 中 | ABBA leak 規則事後調整、arm 資料範圍疑點、C4 verdict 文字及 S1 計數需核對 |

## 歷史生產影響應獨立處理

前次最高風險的描述需要更精確。

現在可以確定：

- 原始 p20 有跨請求污染的可重現缺陷。
- 受控測試可讓 A 的答案成為 B 的答案。
- p22 及先前版本有其他污染症狀。

現在仍不能確定：

- 哪些歷史生產請求受影響；
- 是否跨越不同使用者或租戶；
- 是否有敏感內容實際送達錯誤的請求方；
- 是否所有先前 S4 DSML 都由同一個錯誤造成。

這些是 **unverified**。需要原始生產 request ID、cache hit、disk recall、snapshot／extent、response 的對照紀錄，以及先前 x3gm leak replay 九筆事件與 rank 0 recall log 的逐筆時間聯結。

若歷史紀錄不足，應明確記為無法追溯，不可記為沒有事故。是否需要通知使用者或 upstream，應由實際影響評估決定。

這項調查不應成為回退到已知有缺陷版本的理由，也不應阻止必要的修補部署。

# 4. 判斷：**HOLD，不 revert**

## 4.1 操作決策

| 操作 | 判斷 |
|---|---|
| 保留目前 p24-ack 作為暫時服務版本 | **同意**，在現有候選中較合理 |
| 回退 p23 | **不同意**，會恢復已確認的 follower failure 缺口 |
| 回退 p22／p20 | **不同意**，會回到已知可污染的版本 |
| 保留 x3gm | **同意**，沒有新證據支持因這次問題移除 |
| 現在打正式 `v2b2-p24-ack` tag | **HOLD** |
| README／報告記錄實測結果 | **同意**，標示 conditional、未驗證項目及 binary 身分 |
| 準備 upstream PR | **同意**，先處理安全回報與協定相容性 |
| 宣稱所有污染已根除、沒有 memory cost、沒有 leak | **不同意** |

此次 HOLD 的理由已不同於 p23。原本最明確的 rank 1 `UnknownSnapshot` 致命路徑已經改善，placement 根因也已有足夠歸因證據。

現在主要阻擋的是新增協定的錯誤處理，以及尚未直接驗證的狀態一致性。

## 4.2 改為 RELEASE 所需的最低證據

以下按優先順序逐步執行，符合 stepwise keep-if-positive；不需要重新做全部既有基準。

### R1：封閉 ack 與部分恢復失敗路徑 — **必要**

- 以 socketpair 測試正常 NACK、malformed ack、disconnect、rank 0 本地錯誤。
- 修正或證明 `answered`／`errdefer` 不會重讀已消耗的 ack。
- 確認 restore transport error 後，該 snapshot 不會再被使用，或整個 TP session 必定被重建。
- 確認 `dropOnPeers` 不會送出未完整組裝的 frame。
- 驗證一次 post-import 或 post-snapCopy 的故障，之後再執行正常 recall，確認沒有污染與資源殘留。

**通過條件：**可恢復的 operation failure 正確 cold fallback；不可恢復的 transport failure 明確停止該 session，不得帶著未知雙 rank 狀態繼續服務。

### R2：直接驗證 rank-local state 與 shared staged lifecycle — **必要**

- `rank1_recall_state_roundtrip`：`nostate` RED、正式候選 GREEN。
- 同一 staged snapshot 兩次使用，包含第一次成功、第一次 NACK 兩種情況。
- 強制 resident `copyExtent` 與 stale／eviction，核對來源、目的及其他 kept state 的內容。
- 至少一個實際與 staged recall 重疊的 cut-in／pool-pressure 測試。

若完整 scheduler 程式能證明某種交錯在架構上不可達，可以用控制流程證明取代該交錯的實機測試，但不能只依正常 scenario 未出錯推定。

### R3：驗證 ownership 與既定 gate — **必要**

- 使用開跑前定義的 scale-invariant ID／bytes ownership 規則，執行重複 load、restore、cancel、drop，確認回到基線。
- 核對 `snapDropFn` 對 mixed staged state 的處理。
- 提供原始 memory conditional gate 與 burst P0 gate 定義。
- 如果目前 2.896 GiB／2 秒符合預先規則，而且 burst P0 429 不違反硬條件，可以沿用本次完整回歸的條件通過結論。

不要求為了 release 證明新增 state part 的配置成本恰好為零。

### R4：完成可比較的容量檢查 — **必要，但不需要大規模重跑**

以 p23 與候選版各一次匹配的主負載測試：

- 同一 DeepSeek 模型、TP=2、x3gm 設定及 scheduler 配置。
- 同一份起始 Imprint manifest。
- 兩邊都啟用 S8。
- 相同 seed、相同負載時間。
- 分別報告完成量、有效 token 工作量、cold prefill、P0、429、雙節點記憶體。
- 每次直接對應單一 baseline，不組合多次最佳結果。

如果在可比較的條件下沒有重現重大容量退化，原先 −17% 即可降為 follow-up。若仍有明顯退化，再拆 `snap_load` 等待與 scheduler 排隊，不先歸因於時脈。

現有 C2 ABAB 已足以解除該項持續性 regression 疑慮，不需要單純為了取得更多 PASS 重跑 decode。

### R5：候選 binary 一致性 — **有程式碼改動時必要**

若 R1–R3 造成實際程式碼變更，應對新候選重新執行：

- deterministic recall repro；
- load／restore fault injection；
- S8 gate；
- 對應的記憶體、服務健康及完整回歸 gate。

不能將 `d420189a99` 的通過紀錄直接轉移到新的 commit hash。

---

**最終結論：p24-ack 已有充分理由取代 p23 作為暫時服務修補版本，但尚不足以作為正式 production release。**

不再要求重新證明 base-0 placement 根因、不要求移除 x3gm、不要求 C2 重複測到沒有任何低值，也不要求所有污染形式都以統計方式證明為零。

正式 release 前，應集中完成 ack error cleanup、rank 1 state roundtrip、共享 snapshot ownership，以及一次工作負載真正可比的容量檢查。這些是與本次修改直接相關、可明確判定通過或失敗的剩餘條件。