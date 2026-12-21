**結論：release p24-ack（附條件）。不 hold、不 revert。** 目前證據下，p24 在每個量到的面向都不比 p23 差，而 p20／p22 已實測會污染。打 tag 前有三件事要先做（見第 4 節），README 不能寫「污染已全部根除」或「記憶體閘門通過」。

## 1. 逐項審查

### P1(a) rank 1 失敗路徑 fail closed：部分同意

設計成立，測試覆蓋不足。

- **證據**：`loadHalf`／`restoreHalf` 失敗都回 ack=0 並 `continue`，rank 1 不再因 `UnknownSnapshot` 離開 `follow`。重複 id 回 `DuplicateSnapshot`。fault_load 與 fault_restore 各 1 次拒絕、1 行 fail-closed、答案正確、重啟 0。21.8 分鐘主負載 `fail_closed 0`、`rank1_refused 0`。
- **每種故障只跑 1 次，注入點都在副作用之前。** load 在任何讀檔與配置之前返回，restore 在 `importExtent` 之前返回。讀檔後 device alloc 失敗、HtoD 失敗、import 寫到一半，都沒走過。
- **rank 0 自己的 `restoreKept` 失敗沒有注入點。** 這條路會產生新的狀態組合（`staged_a != null`、`staged_b == null`、`stale`）。drop 路徑是否釋放 `staged_a` 而不去 free 未設定的 `buf`：unverified（d420189a99 的 `lanes.zig` 中 rank 0 釋放 Snap 的函式，diff 未含）。
- **故障後 rank 1 的 `buf_a` 是否被收回：unverified。** fault 測試用的是 d420189a99，沒有 `rank1_held` log。要用 a790c572f6 build 重跑 fault_restore，看 kept 計數回到基線。

### P1(b) 歸因：部分同意

同意「放置錯誤是充分原因，p20 受影響且可修」，不同意延伸成「全部污染的根因」。

- **證據**：p20 RED 5/5、p20fix GREEN 5/5、base0 RED 5/5、nostate GREEN 5/5、p24 GREEN 5/5，每次 RED 都是同一個 434。前次「p20 只是推論」與「只在 x3gm 測過」兩點關閉。
- **仍只有一種排列**：重啟後 pool 空、A 在 base 0、B 從磁碟讀回。第一次 stage 因「未重啟就沒有磁碟 recall」而停，證實 repro 只測這條路。前次要求的變體都沒跑：pool 滿、兩個磁碟狀態、live stream、cut_in、A 不在 base 0。
- **x3gm 那 9 筆洩漏與 disk-read 的逐筆對照仍未提供。**
- **ctl_base0 臂的 S4 DSML 是 0/24**，同場 p22 臂是 4/33、1/29。以 p22 約 8% 的比率，0/24 的機率約 13%，不算矛盾。但「DSML 來自放置錯誤」仍只靠跨版本比較，消融沒有重現 DSML。
- 歸因的結論 job 顯示 `Ran now: failed`，結論只來自 runner log。

### P1(c) 污染閘門：部分同意

- **證據**：ctl 2/32，p24 0/31 與 0/58。M4 的 DSML 是 cached 0、prompt 60 tokens、系統提示要求用工具卻沒送工具，與快取無關，此項關閉。
- **陽性對照的靈敏度低。** 兩筆失敗是同一個 corpus（fp_…_1，cached 2048），相隔 122 秒，可能只是一次污染事件。也就是已知有 bug 時，21.5 分鐘只抓到 1–2 次。
- **p24 的 0 有多強**：p24 曝露 71.4 分鐘，若 bug 還在，預期 3.3–6.6 次，看到 0 的機率約 0.13%–3.7%。這排除「與對照同等級」的殘留，對更低頻的路徑沒有檢定力。以 warm 請求計是 0/68，95% 上界約 4.4%。
- **只有一個順序**（ctl→p24），沒有 p22 的 S8 對照。
- **S8 沒有按 restore 種類拆開**（原地、copied、recalled），失敗樣本都是 2048 tokens 的小狀態。30K／50K revisit 與 252K needle 沒有指紋檢查。in-RAM copyExtent 與淘汰／staleness 路徑各自的污染率：unverified（用 694a2c416a build 跑 S8，把每筆 S8 與 restore log 的種類 join）。
- S4 有效分母仍只有 37/59。

### P1(d) 記憶體：同意「看不到 binary 效應」，不同意「閘門誠實通過」

- **證據**：n2（rank 1 所在）效應 −0.030／+0.065 GiB，在 A/A 0.106 之內。n1 是 p24 較高（−0.255）。6 個 held 樣本 staged 都是 0。第 5 項 recalls 19 等於 recalled restores 19。`loadHalf` 直接讀進 `rows`，p23 的 host_b 加 dupe 雙份已消失。
- **n1 的 A/A spread 0.377 GiB 太大。** 它由 r1_p22（2.911、pswpout 7935，且是第一臂）主導，可能有首臂效應。n1 只能說「0.4 GiB 以下沒有解析度」。
- **p22 臂自己也跌到 2.911。** 餘裕薄是平台層問題，hold p24 不會改善。
- **完整回歸最低 2.896，低於 3.0 共 2 秒。** p23 的 2.977 當時被判定未過。這次的「predeclared rule」（2.8 下限加秒數容忍）沒有附條文與訂定時間：unverified（runner 的 gate 設定檔，以及它早於 12-21 01:50 的 commit 時間）。拿不出來，就應寫成「記憶體閘門未過」。
- **寫入只解釋 0.15 GiB。** 扣掉後當時水位約 3.05，本來就貼著門檻。完整回歸單次對單次是 3.35（p22）→ 3.006（p23）→ 2.896（p24）。
- **leak 規則是事後改的。** 原規則用絕對值 64，本身違反 owner 規則。r2 的 `vs_rank0` 有 6 筆，其中 4 筆是 r3 的時間戳，分臂切窗有 bug。樣本只跨 6–8 分鐘，每臂計數都只增不減（48→85、46→64）。rank 0 同步增加，所以像是快取填充，但沒看到平台期。1 小時完整回歸沒有 held log。
- 開跑時 n1 仍有 1.20 GiB swap 殘留。

### P1(e) P0：部分同意

- **證據**：restore 是毫秒級（recalled rank 0 p50 1.1 ms、max 6 ms）。沒有 recall 的 P0 p90 也是 4.67 s，尾端不是 recall 造成。完整回歸 p50 0.833，低於 p22 的 1.153。
- **near-recall 只有 2 筆。** 「同時有長 prefill」沒有任何數據：unverified（p0_restore_20261221_0112 中，每筆 P0 當下的 active stream 與 prefill 長度）。
- **只量了 restore，沒量 snap_load。** rank 0 現在要同步等 rank 1 讀檔、配置、HtoD 完才繼續，這是新的耦合。recalled 樣本最大只到 61440 tokens。unverified：在 `snapLoadFn` 加 log，記 rank 0 讀檔時間與等 ack 時間。
- 每次 in-RAM restore 也多一趟同步往返（p50 1.1 ms、max 4.7 ms）。量小，但屬於行為改變，要寫進說明。
- **基準數字前後不一。** 前次審查引用 P0 p50 0.61、完成 862；本次寫 p22 是 1.153、689。各是哪一次 run：unverified。

### P2：同意 release，但 README 用語與 PR 內容要改

見第 4 節與第 2 節。

### P3：部分同意，歸因有誤且清單有漏

- **C2 不擋**：同場 ABAB 無順序（p24 113.25／118.76，p23 115.74／116.94），同意。
- **「時脈 64%」解釋不了 C2 與 −17%。** ABAB 中 r3 時脈只有 70.1%，C2 反而最高（118.76）。p22 完整回歸時脈 68.0%，C2 是 118.9／116.9／122.3，完成 689。p24 對 p22 是 −19%，時脈卻相近。
- **較好的證據是 ABBA 同場的 main_valid**：p24 398／344，p22 353／329，沒有吞吐退化。完整回歸的差異更可能來自 S8 開啟（多 58 筆）與 Imprint 狀態數 4533 對 4003。unverified：比對 p23 與 p24 的 scenario_summary 各情境 n，或關掉 S8 重跑。
- **C2 閘門本身噪音大於餘裕。** 同一臂的 rep 是 109.7–122.0，門檻只比基準低 5%，會隨機失敗。
- **P3 漏列三項**：
  - revisit 變慢：20.3／16.3 s，p23 是 13.6／10.4。這正是被改動的 recall 路徑，兩筆同方向。
  - burst2 有 1 筆 P0 被 429，p22、p23 都是 0。
  - P0 p95 9.50，p22 是 5.45。

### P4：同意陳述，補兩點

- nostate GREEN 5/5 也表示：p20–p22 的每次磁碟 recall，rank 1 都沿用 slot 內前一個使用者的 state part。它是否無害只在這一個 repro 成立。unverified：用 p24-ablate 的 nostate 開關跑 20 分鐘 S8。
- rank 1 的磁碟 state part 在 p23 之前從未被讀回使用，寫入端沒被任何讀取端驗證過。p24 寫的檔案有 28 次以上 recall 且指紋全對。p20／p22 寫的舊檔：unverified（挑 mtime 早於 p23 部署的狀態，在 p24 讀回後與冷跑答案比對）。

## 2. 修正程式碼審查

**做對的部分**

- `loadHalf` 的 errdefer 順序正確，兩個 map 先 `ensureUnusedCapacity` 再放入，不會半套。
- `restoreKept` 的 `errdefer buf.free()` 只在該區塊內有效，`sn.buf = buf` 之後沒有可失敗步驟，不會 double free。
- rank 0 先送 snap_restore 再做自己的部分，不論自己成敗都讀 ack，link 不會錯位。
- 失敗後 `staleOver` 加 `stale`，從 0 重寫同一個 extent，兩個 rank 一致。
- 舊碼遇 `ptr == 0` 會靜默跳過還原，現在改為拒絕。
- 兩個請求恢復同一個 staged 狀態：restore 區塊內沒有讓出點。第二個請求看到的是已放置的狀態，走既有的 copied 路徑，送出的 `from` 是更新後的 `sn.base`。
- staged 狀態一旦放置，就等同一般 kept 狀態。

**疑點與缺陷**

1. **封包沒有帶「這是 recalled 狀態」這件事。** rank 1 靠自己的 `staged` map 判斷。若它沒有 rows 而 rank 0 認為是 recalled，rank 1 會執行 `copyExtent(from=0, to)` 並回 ack=1，等於把 base 0 的別人資料複製進來還回報成功。以 dossier 內的控制流我構造不出這個情況，但不變量是隱含的。建議：`from` 用哨兵值或加旗標，rank 1 對不上就拒絕。
2. **ack 只有 1 bit，分不出暫時性失敗與檔案壞掉。** d420189a99 在 follower 失敗時保留檔案。若 rank 1 那半永久損壞，每個同前綴請求都會讀一次 rank 0 的磁碟、再冷跑，沒有退避。冷跑後是否重寫檔案而自癒：unverified（cache 層 learn 時機的呼叫端）。
3. **`!held` 時回傳的 stale Snap 仍握著 `staged_a` 與 `staged_b`**，要等 cache 丟棄才釋放。丟棄時會對同一 id 再送一次 snap_drop，rank 1 對未知 id 是否無動作：unverified（`follow` 的 `.snap_drop` 分支）。
4. **`snapLoadFn` 的 `held = try peerAcks(...)` 若丟錯，errdefer 會再讀一次 ack。** link 已壞時可能阻塞或錯位。應在呼叫前就設 `answered = true`。
5. **`peerAcks` 沒有看到逾時。** rank 1 卡在 NVMe 或 GPU 時，rank 0 的所有 stream 會一起停。unverified：`link.recv` 的逾時行為。
6. **`host_a_dupe` 在 `snaps.append` 失敗時是否釋放：unverified**（中間行未含在 diff）。
7. **placeKept 與 restore 區塊之間是否有 cut_in／FillBusy 的提前返回：仍 unverified**（完整 `fillOpen`）。前次的疑點沒有被回答。
8. **檔頭只驗 magic、version、at，不驗 `a_bytes`。** rank 1 現在真的使用 host_a，檔頭應帶各段長度。
9. `refused` 的註解已不符合這兩個新用法。`TF_DS_RECALL_FAULT` 測試開關留在上線 binary 裡。

**建議測試**

- **故障注入補點**：rank 0 的 `restoreKept`；`loadHalf` 讀檔後的 alloc 與 HtoD；import 中途失敗。每點至少 5 次，用 held-log build 確認計數歸零。
- **同前綴併發**：重啟後狀態只在磁碟時，同時送 2–4 個同前綴請求並做指紋檢查，確認 log 出現同一 id 的 recalled 加 copied。
- **雙 rank 模擬**：不需 GPU，用 socketpair 加假 Model、`testing.allocator`。走 load 後 drop、load 後 restore 失敗再 drop、重複 drop。
- **S8 三種變體**：nostate 開關；pool 滿；大狀態 revisit 加指紋。
- **長時間 leak**：2 小時以上的 held log，看 kept 是否進入平台期。
- 現有單元測試的 `Model = undefined` 只因提前返回才安全，應換成假 Model。

## 3. 被忽略的風險（依嚴重度）

1. **磁碟上的 Imprint 檔可能已被污染並持續被讀回。** 舊 bug 覆寫 A 的 rows 時不會把 A 標為 stale。若 A 之後才被寫入磁碟，檔案內容就是別人的 rows，p24 會正確放置一份錯的資料。`snapSaveFn` 有 stale 檢查，表示寫入可以晚於建立。目前 store 有 4533 個狀態，包含 p20、p22 與消融 build 在 12-20 寫入的。S8 用新 corpus，抓不到這種情況。unverified：`snapSaveFn` 的呼叫時機；測試是用 base0 build 讓 A 被覆寫，促成 A 寫入磁碟，再換 p24 重啟問 A。
2. **p20 生產版已實測會跨請求洩漏（RED 5/5），仍沒有影響評估與是否通報的決定。**
3. **殘留污染路徑只被統計上界約束**（每個 warm 請求約 4.4% 以下）。in-RAM、淘汰、cut_in、大狀態都沒有專門測試。
4. **Node1 餘裕約 2.9–3.0 GiB，與版本無關**（p22 也到 2.911）。recall 風暴時 staged 記憶體沒有上界測試，例如重啟後多個大 session 同時 revisit。
5. **ack 是不相容的協定變更。** 新舊 rank 混用會死等或錯位，目前只靠 runner 的 md5 配對防護。
6. **持續性 follower 失敗會靜默退化成冷跑**，只有 log，沒有計數器或告警。
7. **snap_load 的同步等待與 revisit 變慢未量測。**
8. **閘門規則在結果之後才出現或修改**（leak 規則、記憶體條件通過）。

## 4. 判斷：release（附條件）

**理由**

- p24 相對 p23 的增量是正向的：失敗路徑改為 fail closed 並有 GPU 證據，decode 與記憶體都沒有 binary 效應。依逐步保留規則應保留。
- 替代方案更差：p23 的 rank 1 會因失敗離線，p20／p22 會污染。

**打 tag 前要完成**

1. 查清第 3 節第 1 項。查不清就清掉 p24 之前與測試 build 寫入的狀態，或提升 `DSKV_VERSION` 使舊檔失效。
2. 拿出記憶體規則的預先宣告證據。拿不出來，報告就寫「記憶體閘門未過（平台層，p22 同樣）」。
3. README 用語限定為：「已修正一條經實測的磁碟讀回放置污染路徑；指紋閘門 0/89；其他路徑未專測」。並列出 C2 單次未過加 ABAB 結果、P0 429、revisit 變慢。

**上游 PR 需要**

- 分 commit：rank 0 放置；rank 1 暫存 rows；rank 1 state part（註明沒有會因它失敗的測試，nostate GREEN 5/5）；ack 協定；follower 失敗時保留檔案。
- 協定版本握手，移除或說明 snap_load 的佔位欄位。ack 帶原因碼，restore 帶 recalled 旗標。
- 測試開關改為編譯期。
- 附固定 corpus 的 repro 與 S8 情境。
- 受影響版本說明：p20 已實測；引入點 262249bf38 為 unverified（`git show 262249bf38 -- zig/src/families/dsv41/lanes.zig`）。附安全性說明。

**會改成 HOLD 的證據**

- p24 上任何一筆 S8 指紋失敗。
- nostate 或併發變體出現失敗。
- 第 1 項證實寫入可晚於覆寫，而 store 未清。
- 長跑中 rank 1 的 kept 超過 rank 0，或 staged 不歸零。
- rank 0 故障注入出現錯答或 crash。

**會改成 REVERT 的證據**

- 目前沒有。需要同場 ABBA 顯示 p24 相對 p23 有正確性退化才成立。