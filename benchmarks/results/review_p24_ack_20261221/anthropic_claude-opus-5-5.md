# p24-ack 獨立審查

## 1. 逐項審查 P1–P4 與前次 blocker

### P1(a)：rank 1 失敗路徑 fail closed — **部分同意**

**成立的部分**

- snap_load 與 snap_restore 都改成「follower 回 1 byte ack，rank 0 讀完所有 ack 才決定」。
  - 任一 rank 失敗時，狀態標成 stale，prompt 從 0 開始跑。
  - 這直接處理了前次的致命路徑：rank 1 load 失敗後，restore 回 `UnknownSnapshot`，follow 因此離開主迴圈。
- rank 1 現在用 `restoreHalf(...) catch { refused; ack(false); continue }`，不會再因 `kept.get` 失敗而結束。
- loadHalf 先做 `ensureUnusedCapacity`，再 `putAssumeCapacity`，失敗時不會留下半套狀態。重複 id 回 `DuplicateSnapshot`，前次指出的「put 覆蓋造成 leak」已關閉。
- GPU 故障注入：fault_load 與 fault_restore 各有 1 次 refused、1 行 fail-closed、答案正確，兩個 rank 都沒有重啟。
  - 這也間接證明 rank 1 收到一個自己沒持有的 id 的 snap_drop 時不會結束（fault_load 之後立刻 dropOnPeers）。

**漏看或說錯之處**

1. **每種注入各只跑 1 次，每次約 20 秒。** 只驗證了「第一次失敗」。以下情況沒有測：
   - 被 fail-closed 的狀態之後被 cache 淘汰時，是否會送出第二次 snap_drop。
   - 若會，rank 1 收到同一 unknown id 兩次是否仍能容忍。
2. **rank 0 自身的失敗路徑沒有 GPU 測試。** 注入點只在 follower。rank 0 的 `restoreKept` 失敗分支（alloc、HtoD、importExtent、copyExtent、snapCopy）只有程式碼，沒有執行證據。
3. **完整回歸沒有報 `fail_closed` 與 `rank1_refused`。** stage main 有報（皆為 0），完整回歸摘要沒有。生產負載下是否發生過 fail-closed：**unverified**。
   - 解法：對 p24ack_fullreg_20261221_0150 的 rank0、rank1 log，grep `could not restore`、`could not read back`、`follow_refused`。
4. **rank 0 端 never-placed 狀態的釋放路徑不在 diff 中**（詳見第 2 節第 1 點）。這是 fail-closed 之後的資源問題，不能說已關閉。

### P1(b)：歸因分離，且 p20 也受影響 — **大致同意，但結論範圍要收窄**

**成立的部分**

- 每臂 5 次、每次前重啟，結果完全分離：
  - p20 RED 5/5，p20fix GREEN 5/5；
  - base0 RED 5/5，nostate GREEN 5/5，p24 GREEN 5/5。
- base0 與 nostate 用同一個 binary（9d66561e），只切換 env，排除了 build 差異。
- p20 是未修改的生產 binary，且不含 x3gm。這同時關閉兩件事：
  - 前次 B2「p20 受影響只是推論」；
  - Astra「修正只在 x3gm 上測過」。

**範圍限制**

1. **base0 同時回退兩個 rank 的放置**（「both ranks import at base 0」）。它證明的是「放置錯誤」是原因，不能區分 rank 0 與 rank 1 各自的貢獻。這不影響修正的正當性，但上游說明不能寫成「rank 0 放置是原因」。
2. **重現仍只有一種排列**：A 在 base 0、B 從磁碟讀回、pool 有空位。前次要求的變體都沒有做：
   - pool 已滿；
   - 兩個狀態連續讀回；
   - 讀回時有 live stream；
   - 讀回加 cut_in；
   - A 不在 base 0。
   
   fp gate 的混合流量只能部分代替，因為它沒有逐筆標示每次命中屬於哪一種排列。
3. **p20 RED 5/5 把「生產 p20 曾送出被污染的上下文」從推論升級為高度可能。** 跨請求資料外洩的影響評估（前次風險第 1 項）P1–P4 完全沒有回應。
4. 前次的「x3gm 9 筆洩漏 vs 磁碟讀回時間戳」對照沒有做。因為 p20 RED 與 base0 RED 已取代它，可以不再追。但「x3gm 是否改變觸發機率」仍是 **unverified**；這只影響事故評估，不影響修正本身。

### P1(c)：直接污染閘門，有正對照 — **部分同意**

**成立的部分**

- 指紋閘門直接比對答案與 truth，比 DSML 更接近「上下文隔離」本身。
- 有正對照：ctl_base0 為 2/32 失敗，兩筆都是 warm，`fp_cached=2048`，答案錯成其他值。
- 以每次 recall 計：
  - ctl 的失敗率約 2/12；
  - p24 共 28 次 recall、0 失敗。
  - 若真實率等於 ctl 的 1/6，0/28 的機率約 0.83^28 ≈ 0.6%。這對「放置路徑」有統計支持。

**漏看或說錯之處**

1. **以請求計，證據很弱。** ctl 的失敗率為 2/32 ≈ 6%，在此率下 p24 出現 0/31 的機率約 0.94^31 ≈ 15%。單獨看 fp gate 的請求數不足以下結論，必須以 recall 為分母，而且要報告每次 recall 的結果。
2. **「0/58」的有效分母比 58 小。**
   - 58 筆中 cold 15、warm 43，其中只有 34 筆 cached>0；另外 9 筆「warm」實際是 cold。
   - 34 筆中有多少是磁碟 recall、多少是 in-RAM、多少走 copyExtent，沒有分開：**unverified**。
3. **ctl 的 `warm|cold|ok`=9 而 p24 為 0，沒有解釋。** 這代表兩臂的快取行為不同（recall 12 vs 28），暴露量不對稱。
4. **正對照只驗證了偵測 base0 放置錯誤的能力。** in-RAM kept、copyExtent、staleness 路徑沒有正對照，所以「閘門對這些路徑有靈敏度」本身 **unverified**。
5. 指紋只問一個 k 值。污染若發生在其他位置，可能讀不出來。
6. **S4 的 DSML 分母。** 完整回歸 S4 是 59/59 finish=length，valid 37/59，DSML 0 只基於 37 筆有效正文。
7. **M4 no-tools DSML** 以 cached 0 加上 system prompt 矛盾解釋，合理，可以結案。但數字前後不一致：
   - 說明寫「每次完整回歸 2 筆」；
   - 完整回歸摘要寫 p24 有 3 筆、p22 有 3 筆。

### P1(d)：記憶體，雙節點 ABBA 無 binary 效應，rank 1 無 leak — **部分同意，但 gate 不能稱為「通過」**

**成立的部分**

- Node1 min：p22 為 2.911 / 3.288，p24 為 3.305 / 3.404。兩個 p24 都高於兩個 p22，方向對 p24 有利。
- Node2（rank 1 節點）min：4.746 / 4.852 vs 4.879 / 4.780，無序。前次「rank 1 節點沒量」已關閉。
- 新的 leak 規則「rank1 kept ≤ rank0 state 數 +1，staged 0」是相對規則，符合 scale-invariant 原則。vs_rank0 的各點都滿足。

**漏看或說錯之處**

1. **A/A spread 0.377 GiB，表示這個 ABBA 偵測不到小於約 0.38 GiB 的效應。**
   - 「NO_BINARY_EFFECT」只能寫成「此功率下未偵測到」。
   - 前次 COSTS_MEMORY 的 0.06–0.2 GiB 也落在這個噪音內，所以「not reproduced」不等於否證。
2. **p22 臂自己就跌到 2.911。** 這表示 3.0 GiB 這條線在現有噪音下不具鑑別力。這對 p24 有利，但也表示 gate 本身需要重新設計。
3. **leak 規則是跑完後才改的。** 原規則判 LEAK_SUSPECT。新規則較合理，但屬事後判準，應以新規則預先宣告後重跑一次。
4. **資料歸屬有問題。** r2_p24 的 `vs_rank0` 有 6 點，其中最後 4 點（1797782015…1797782483）和 r3_p24 的完全相同。r2 的 held 分析讀到了 r3 的 log，表示 log 視窗切分有 bug。r2 的 leak 判定因此不可信。
   - 解法：檢查 abba_mem2 分析腳本的時間窗與 rank1 log 來源。
5. **取樣太粗。** held 每 16 次 drop 才記一次（r2 只有 n=2、r3 只有 n=4），`staged_mib_max=0` 只代表取樣點上為 0。staged 的峰值與殘留不能由此排除。
6. **ABBA 的「p24」臂用的是哪個 binary 沒寫。** held log 需要 a790c572f6，而服務中的 binary 是 d420189a99（a044c5b4）。所以 ABBA 量的是 log build，不是 release binary：**unverified**（需列出 ABBA 各臂的 live md5）。
7. **rank 0 的 staged host 記憶體完全沒有監測。** `rank0_anon` 只有範圍值。
8. **完整回歸 Node1 min 2.896 GiB 低於 3.0。** cron 自己寫「記憶體只差一點」。
   - 若前次 review 時用的閘門是 min ≥3.0 GiB，這次就是**未通過**。
   - P3 說「依預先宣告的規則條件通過」，但規則文字（例如 <3.0 最多 N 秒、不得 <2.8）不在 dossier：**unverified**。需要 gate 設定檔及其早於 01:50 的 commit 時間。
   - 另外，3.0 / 2.8 GiB、64 MiB 都是絕對值閾值。

### P1(e)：restore 只耗毫秒，P0 慢是並行的長 prefill — **前半同意，後半 unverified**

**成立的部分**

- restore 耗時：recalled rank0 p50 1.1 ms、max 6 ms；follower wait p50 12 µs。in-place 與 copied 的 follower wait p50 約 1.1–1.2 ms。
- 前次懷疑的「snap_restore 同步 import 拖慢 P0」可以排除。
- 完整回歸 P0 p50 為 0.833 s（p23 1.352、p22 1.153），前次的 P0 退化已不存在。

**漏看或說錯之處**

1. **「near recall」只有 n=2。** p50 3.43 vs 0.21 不能支持任何歸因。「並行長 prefill」在 dossier 中沒有任何數據。
2. **新增的同步點沒有量。** snap_load 現在 rank 0 會等 follower 讀完 NVMe 並 HtoD 之後才回覆（peerAcks）。這是 p24 新增的同步阻塞點，694a2c416a 只記錄 restore，沒有記錄 snap_load 的等待時間。
3. **revisit 變慢沒有被處理，而且它正好走這條路徑。**
   - 30K：20.3 s vs p23 13.6 s；50K：16.3 s vs p23 10.4 s。
   - 兩者都有 disk_reads。sess1 還有兩次讀回（61440 與 24576），原因不明。
   - 單一樣本，有負載干擾，但這是修正所改的路徑，不能略過。
4. **burst2 出現 1 筆 P0 429**（p23、p22 都是 0），沒有說明。

### P2：release、tag、README、上游 PR — **不同意現在全部執行**（理由見第 3、4 節）

- 5ac7943105 把 rank 0 放置與 rank 1 staging（含 state part 行為改變）放在同一個 commit。P2 承諾「分開 commit」，代表必須改寫 commit 歷史，目前尚未完成。
- wire 協定已改變（snap_load、snap_restore 需要 ack），但沒有版本協商（詳見第 3 節）。

### P3：其餘非 blocker — **部分同意**

- **C2**：同 session ABAB 中，p24 為 113.25 / 118.76，p23 為 115.74 / 116.94，無序。r1_p24 各 rep 從 109.7 到 122.0，單次 C2 的噪音約 12 tok/s。「無 binary 效應」可以接受。
  - 但 ABAB 是冷機、空載下的 decode。它沒有重現「49.7 分鐘負載後」的條件，所以完整回歸那次 C2 為何低於門檻只解釋了一半。
- **主負載完成數 −17%，不能歸因於時脈。**
  - p22 完整回歸時脈 68%，完成 689；p24 時脈 64%，完成 558。時脈相近，完成數差 19%。
  - 較可能的混雜因素：**完整回歸新增了 S8**（58 筆，wall p95 33 s），而 p22、p23 的回歸沒有 S8；開跑時 Imprint 為 4533 vs 4003。
  - 也就是說，p24 與 p23 的完整回歸不是同一個 scenario，「−17%」不是有效的單次對單次比較。
  - 反證：ABBA 中 main_valid 為 p22 302 / 291，p24 347 / 298，p24 沒有比較低。
- **Node1 2.896**：見 P1(d) 第 8 點。應如實寫成「未達 3.0 硬閾值，時間點對應 202,752-token learn 寫入；同條件的 p22 臂也跌到 2.911」，不要寫成通過。

### P4：rank 1 state part 還原沒有測試能驗出 — **同意其誠實陳述，但不同意就此結案**

- nostate GREEN 5/5，表示 repro 對這條路徑沒有靈敏度。其中一個可能是 slot 原有內容恰好無害。原因：**unverified**。
- 修正前，rank 1 的 recalled 狀態 `ptr=0`，等於從來沒有還原 state part。依程式碼推理，這是第二條潛在污染路徑。P4 的方向正確，但需要一個「沒有它就會失敗」的測試，例如：
  1. 讓 B 恢復進入的 slot 事先跑過一個內容完全不同的長對話；
  2. 用 greedy 比對 warm 與 cold 的前 N 個 token 的 logits 或 logprob，要求位元級或容差內相等；
  3. 或在 rank 1 restore 後 dump slot state，與 host_a 做 checksum 比對。

### 前次其他 blocker 與問題逐項

| 前次項目 | 狀態 | 依據 |
|---|---|---|
| rank1 alloc 失敗 → UnknownSnapshot → TP 失聯 | 關閉 | ack + fail closed，fault_load 實測 |
| 重複 id leak | 關閉 | DuplicateSnapshot 加 ensureUnusedCapacity，有單元測試 |
| staged 從未 restore 也未 drop 而長期殘留（rank1） | 部分 | held log 方向正確，但取樣粗、事後改規則、r2/r3 資料重疊 |
| staged 殘留（rank0） | 未處理 | 見第 2 節第 1 點 |
| refused 後 rank0 仍視為有效 | 關閉 | restore 失敗時 rank0 標 stale 並 staleOver |
| cut_in 在放置與 import 之間 | 部分 | import 已移入同一個 `if (kept)` 區塊；placeKept 與此區塊之間有沒有提前 return，diff 看不到 |
| 兩個請求同時恢復同一個 staged 狀態 | 部分 | from 在 restoreKept 前送出，對 staged 狀態無害；第二個請求用更新後的 sn.base。依程式碼推理正確，但沒有雙請求測試 |
| placeKept 回 ContextFull | 未處理 | 沒有 pool 滿加讀回的測試 |
| 洩漏事故評估 | 未處理 | p20 RED 5/5 使其更迫切 |
| P0 退化 | 大致關閉 | p50 0.833 |
| 記憶體只勉強通過 | 未關閉 | 本次低於 3.0 |
| decode baseline 是否 composite | 關閉 | 寫明 117.22 為單次 |
| 兩項行為改變同一個 commit | 未處理 | 只有承諾 |
| 單元測試 `Model = undefined` UB | 新測試已避開 | 各路徑都在觸碰 m 之前返回；但因此只測到「拒絕」分支，沒有測到成功分支 |

## 2. 修正程式碼審查

### 缺陷與疑點（依重要度）

1. **rank 0 never-placed 狀態在執行期的釋放路徑不在 diff 中（可能 leak 或 UB）。**
   - ada7675791 只修了 `deinit`。以下三種 Snap 會帶著 `staged_a` / `staged_b`（host 上 a_bytes + b_bytes，b 隨 token 數成長）進入 cache：
     - `!held` 的 stale Snap；
     - restoreKept 在 alloc 或 HtoD 失敗後 staged_a 未釋放的 Snap（失敗分支只釋放 staged_b）；
     - 讀回後尚未使用就被淘汰的 Snap。
   - cache 淘汰時呼叫的 drop 函式（未顯示）若只做 `sn.buf.free()`，有兩個後果：
     - host 端會 leak；
     - 對尚未設定的 buf 呼叫 free 是 UB。
   - 驗證：
     - 貼出 lanes.zig 的 snap drop/forget 函式；
     - 寫單元測試：建立一個 staged Snap，走 drop，用 testing.allocator 檢查 leak；
     - GPU 測試：fault_load 連續 50 次以上，追蹤 rank0 RssAnon 的趨勢。
2. **wire 協定不相容，而且沒有版本保護。**
   - 新 rank 0 配上舊 rank 1，peerAcks 的 recv 會永久阻塞。
   - 舊 rank 0 配上新 rank 1，多出的 ack byte 會讓 framing 錯位。
   - 部署時必須保證雙節點原子切換。上游應在握手時加入協定版本。
3. **dropOnPeers 吞掉 flush 錯誤。** 若 `begin` 已寫入部分 frame 而 `flush` 失敗，只記一行 log 就繼續，之後的 frame 可能錯位。修正前同樣的 pattern 也存在於 snapForget，但新程式碼增加了使用頻率。
4. **snap_load 的等待點。** rank 0 現在要等 rank 1 讀完自己那一半並完成 HtoD。若 rank 1 讀得比 rank 0 慢，差值會直接加在主迴圈上，所有 stream 的 decode 都會停頓。這段時間沒有量（對應 revisit 變慢）。
   - 建議在 snapLoad 的 peerAcks 前後加計時 log，並做 idle revisit 30K/50K 的 ABAB（p23/p24）。
5. **`restoreHalf` 中 `b.ptr == 0` 的意義改變了。**
   - 修正前，rank 1 對 `ptr=0` 的 in-RAM kept 狀態會略過 copy 與 snapCopy，靜默沿用錯誤的 slot 內容，這本身是一條污染路徑。
   - 現在改為拒絕並 fail closed，這是正向改變。
   - 但「in-RAM 狀態在 rank 1 什麼時候會是 `ptr=0`」（例如 snap_save 的 alloc 失敗）沒有說明，也沒寫入 commit 訊息。需查 rank 1 的 snap_save 分支。
6. **fail-closed 後 stale Snap 的位置欄位。** 失敗時若 staged_b 已被清掉，但 base=0、end=0 的 stale Snap 仍在清單中，placeKept/keptOver 的排除條件是否涵蓋 stale：**unverified**。依前次的修改看似以 staged_b 判斷，應確認 stale 也被排除。
7. **`TF_DS_RECALL_FAULT` 編進了服務 binary。** env 誤設就會讓每一次 recall 都 fail closed，表現為靜默的效能退化。上游建議改為 build option，或至少在啟動 log 中大聲標示（目前是 stdout 印一行 JSON）。
8. a790c572f6 的「每 16 次 drop 記一次」是寫死的常數。若隨上游提交，違反 scale-invariant 原則，建議改成依 kept 數變化觸發。

### 建議測試

1. rank 0 staged Snap 的 drop / forget / 淘汰 leak 測試（單元測試加 GPU 長跑）。
2. rank 0 的 fault injection：restoreKept 的 alloc、importExtent、copyExtent 分別失敗，確認雙 rank 一致並從 0 跑。
3. 雙請求在同一窗口恢復同一個 recalled 狀態，比對兩個 rank 該 extent 的 checksum。
4. pool 滿時讀回（ContextFull 應降級為 cold，而不是 5xx）。
5. P4 的 state part 靈敏度測試（logits 或 checksum）。
6. fp gate 逐筆輸出命中類型（disk recall / in-RAM in place / copyExtent），並為 copyExtent 與 staleness 各設計一個正對照（例如 ablation：copyExtent 改成 no-op、staleOver 改成 no-op）。

## 3. 被忽略的風險（依嚴重度）

1. **跨請求資料外洩事故評估仍未進行。** p20 RED 5/5 是在未修改的生產 binary 上重現的。缺陷自 262249bf38 起存在，需要決定通報範圍。README 與上游需要附 advisory 層級的說明。
2. **rank 0 staged 狀態的執行期釋放路徑未審**，可能造成 host leak 或 UB，而且 fail closed 會讓這類 Snap 變多。1 小時的測試，加上只監測 rank 1，看不出來。
3. **協定變更沒有版本保護**，混用 binary 會 deadlock。
4. **「所有污染已根除」仍未證明。** 放置路徑證據充分；in-RAM、copyExtent、staleness 路徑沒有正對照；rank 1 state part 沒有靈敏測試。
5. **記憶體 gate 在噪音內，事後改判準。**
   - 本次 2.896 低於 3.0；
   - ABBA 的 A/A 為 0.38 GiB；
   - leak 規則事後才改；
   - r2/r3 held 資料重疊；
   - ABBA 跑的 binary 不是 release md5（待確認）。
6. **disk recall 路徑的延遲**：revisit +50–60%（單次）、snap_load 新同步點未量、burst2 有 1 筆 P0 429。
7. **完整回歸與 p23 不是同一個 scenario（新增 S8）。** 吞吐比較失效，−17% 被錯誤歸因到時脈。

## 4. 判斷：**HOLD release tag、README 宣稱與上游 PR；p24-ack 取代 p23 繼續服務；不 revert**

**理由**

- p24-ack 在放置路徑上的證據明確優於 p23：
  - 5×5 歸因，含 p20；
  - 正對照閘門；
  - rank 1 的 fail closed 有實測。
- 依 keep-if-positive 原則應保留，回退只會回到已知會污染的版本。
- 不打 release tag 的原因是成本低、但可能嚴重的未查項：
  - rank 0 staged 釋放路徑；
  - 協定版本；
  - 事故評估；
  - recall 路徑延遲。

**改為 release 所需證據**

1. 貼出 rank 0 snap drop/forget 程式碼，並附 staged Snap 的 drop leak 單元測試；另做 fault_load 50 次以上的長跑，rank0 RssAnon 不得單調成長。
2. 完整回歸 log 中 fail-closed / refused 的計數。
3. idle revisit 30K/50K 的 ABAB（p23/p24，單次對單次），加上 snapLoad 等待時間 log。結論須為無 binary 順序。
4. 以預先宣告的 scale-invariant 規則（例如 kept ≤ rank0+1、staged 峰值）在 release md5 上重跑一次 ABBA，修正 log 視窗 bug。另外寫明記憶體 gate 的正式定義，以及本次「未達 3.0」的處理方式。
5. 跨請求外洩影響評估的書面決定。

**上游 PR 另需**

- 拆成獨立 commit：
  1. rank 0 放置與 staged 排除；
  2. rank 1 延後 import 與 state part 還原（行為改變需單獨說明，並附 P4 的靈敏測試，或明寫「untested by an answer-level test」）；
  3. ack / fail-closed 協定，含版本欄位；
  4. deinit 與 follower load 失敗保留檔案。
- 附上 repro_recall_clobber.py、fp gate、ablation 結果，以及 p20 RED → p20fix GREEN。
- fault env 改為測試編譯選項。
- 拿掉寫死的 16。

**改判 revert 的條件**

出現 p24 特有的錯誤答案（fp gate 在 p24 上有失敗），或第 1 點證實 rank 0 有會造成崩潰的 UB，且無法在 1–2 天內修正。