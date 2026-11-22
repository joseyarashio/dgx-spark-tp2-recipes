# p19 審查意見

## 1. 代碼審查

**修正的方向與 commit 訊息一致。**
- `addStream` 回傳時，如果 `h.core.filling == &job.stream`（分段填充中、已跑完第一段），先呼叫 `job.reported()`，再設 `h.filling = job`。
- 這樣暫停中的 job 在 cut-in 的 lookup／keeps 之前就不再持有 entry，消除了原本「暫停的 pass 在 `Job.reported` 讀已釋放的 entry」的路徑。
- fake 把 restore 從 `pieces()` 結尾移到 open，對應 commit 所說「dsv41 fillOpen 在第一段前 restore」。
- 新測試用 Fence allocator（free 後 PROT_NONE），能讓 stale read 直接 fault。
- 測試涵蓋兩種情況：cut-in 逐出來源後 pass 正常完成，以及在第 3 段取消。斷言包含 `evicted >= 1`、`cached == 8`、`hits == 1`，以及 token 逐一等於 `fake.next`。

**不能從 dossier 確認完整性的地方（都是 unverified）：**

1. **`Job.reported()` 本體沒有出現在 diff 裡。**
   - 修正成立需要兩個前提：
     - (a) `reported()` 會把 `job.entry` 設為 null，或至少不再保留指標；
     - (b) `reported()` 可重入，或是 fill 結束／cancel／error 路徑不會再呼叫一次。
   - 測試的 `Box` 對 `.prefilled` 只做覆寫（`b.cached = c`），重複回報同一個值不會被抓到。
   - `hits == 1` 計的是 store 的 lookup，不是事件次數。
   - 需要：`sed -n '60,130p' zig/src/core/lane_host.zig`，以及 `grep -n "reported()\|\.entry" zig/src/core/lane_host.zig`，列出所有呼叫點與所有 `job.entry` 讀取點，逐一確認在 L416 之後沒有路徑再讀 entry（fillOne 完成、cancel、backend error、`h.drop(job, h.words(e))` 類的 fallback）。
   - 建議在測試的 `Box` 加上 `.prefilled` 計數，斷言恰好 1 次。

2. **生產 backend 的 restore 時機。**
   - commit 宣稱「backend restores before its first chunk (dsv41 fillOpen)」，但 dossier 沒有 dsv41 代碼。
   - 如果本 fork 的 dsv41 backend 在 open 之後（某一段或結尾）才讀 `s.reuse.saved`，提早放掉 entry 會讓 cut-in 的 eviction 呼叫 `drop(saved)`。結果是把 UAF 從 host 端的 entry 換到 backend 的 saved state，而 fake 測試完全看不到這件事（fake 已被改成 open 時 restore）。
   - 需要：`grep -n "fillOpen\|reuse.saved\|reuse.at\|restore" zig/src/**/dsv41*.zig`，確認 open 之後沒有任何讀取 `reuse.saved`。

3. **`s.reuse.marks` / `s.reuse.hook` 在之後各段仍會被讀**（fake 的 `pieces()` 仍讀 `s.reuse.marks`、`s.reuse.hook`）。
   - 這兩者的記憶體如果屬於 entry 或 store，同樣是殘留 UAF。
   - 需要確認 marks 的所有權（`grep -n "marks" zig/src/core/lane_host.zig zig/src/core/prompt_cache*.zig`）。

4. **行為改變：所有分段填充的 job 都會提早觸發 `.prefilled`。**
   - 不只是 resume 的 job，cold fill 也一樣，在第一段後就送出 `.prefilled`（cached=0 或 N）。
   - 如果 server 端拿 `.prefilled` 做狀態判斷（prefill 完成、TTFT 起點、cancel 分類、送 role chunk），語意就變了。
   - 現有旁證顯示看起來未變，但不是證明：
     - probe 的 `bytes_before_close` p18／p19 都是 392；
     - S7／CANCEL100K 的取消仍分類為 `prefill`。
   - 需要：`grep -rn "prefilled" zig/src/server/` 確認消費端。

5. **其他時機變化。**
   - 提早 report 可能改變 store 的 LRU touch 或 hit 記帳時機，影響 eviction 順序。屬於 unverified，影響應該很小，但要在 `reported()` 本體中確認。
   - 如果 fill 之後失敗（backend error），已經回報 cached=N、entry 也已放掉。需確認錯誤路徑不依賴 entry 重試。

6. **測試與生產設定不一致。**
   - 測試用 `fill_chunks=1, cut_in=64`，生產是 `TF_FILL_CHUNKS=2 TF_FILL_CUT_IN=8192 TF_FILL_FIRST=2`。
   - `TF_FILL_FIRST` 在 commit 和測試中都沒有提到。需確認它是否改變「第一段在 addStream 內完成」這個前提。

7. **與上游的比對。**
   - commit 宣稱是 StrixFold 8b644ed7e 的 backport。需要用 `git -C <StrixFold> show --stat 8b644ed7e` 與 `git show --stat f84acc98f` 比對，確認沒有漏掉上游同一 commit 裡的其他改動。

8. **測試結果與 binary 來源沒有證據。**
   - commit 訊息中的 engine_api 46/46、lanes 57/57、server 157/158，以及「無修正時在 lane_host.zig:94 segfault」，在 dossier 中都沒有輸出，屬於 unverified。
   - 另外，沒有證據顯示 `out.p19` 的 binary（md5 4947e2a4）確實是從 f84acc98f 建出來的。

**live probe 的限制。** probe 腳本自己寫明「The UAF itself needs the prompt cache at its budget; it is proven by lane_host_reuse_test」。所以 live PASS 只證明服務路徑沒有退化，不證明修正路徑在生產上被執行過。probe 沒有記錄 store 的 evicted 計數，無法知道 cut-in 期間是否真的逐出了來源 entry。

**判斷：** 在 host 層面，修正方向正確，測試設計有效。但「本 fork 上完整」這個結論取決於第 1–3 點，目前 dossier 無法證明。

## 2. 回歸判定審查

**基準混用：違反「單一基準 run」規則。**
- operator 說「基準一律用 p18 回歸那一次（so_stage_20261116）」，但以下兩處對不上：
  - **cut-in probe 的 p18 資料**：容器 StartedAt 是 2026-11-17T17:42Z（本地 11-18 01:42），晚於 20261116。不是同一個 run，或至少需要說明。
- **decode gate 的 baseline** 與 operator 引用的 p18 數字不同：

| 項目 | gate 內 baseline | operator 引用 p18 |
|---|---|---|
| greedy | 88.1 | 87.03 |
| C2 | 117.32 | 115.07 |
| C4 | 143.43 | 146.24 |
| C8 | 157.06 | 157.33 |

  同一份判定裡出現兩套 p18 基準。

**固定門檻：違反「no hardcoded thresholds」。**
- 所有 `need` 都等於 baseline×0.95（例如 88.1×0.95=83.695、117.32×0.95=111.454），是固定比例。
- 「30 題 ≥28」「D1 ≥80」「Node1 不低於 3.0 GiB」「C2 已知雜訊範圍 106–118」也都是固定數值。
- 應改為由同一個基準 run 的重複量測離散度導出。

**逐項判定：**

| 項目 | 判定 | 說明 |
|---|---|---|
| 輸出一致性 5/5 | 同意 | exact_compare.log 五組 sha 相同。前提是 tuple 第一個值確實來自那個單一 p18 基準（需在檔案中標明來源）。 |
| cut-in probe 3/3 PASS | 同意「通過」，不同意把它當修正證明 | 數字我已核對：short TTFT 中位 5.875 對 6.055、a2 TTFT 30.66–31.51 對 30.88–31.75，都正確。但 short TTFT 呈雙峰（約 3.7–4.8 s 與約 7.4–8.8 s），中位數落在兩群之間，比較意義很低。`shorts_ok` 只檢查 status 200，不檢查內容。 |
| 30 題 28/30 | 無法判定 | dossier 只有 `full_eval_done rc=0`。需要 full_eval 結果檔（results 目錄下 full_eval 輸出）。 |
| decode gate | 同意 PASS | 數字核對正確：C2／C4／C8 為三輪中位數，C2 最低一輪 112.0。但門檻來源問題見上。 |
| OmniScenario | 同意無硬門檻失敗，但解釋有誤 | 601/624 核對正確（S1 84＋S2 117＋S3a 229＋S3b 48＋S4 74＋S5 66＋S6 6＝624）。23 筆無效中 S4 有 19 筆，另外 S1 2 筆、S6 2 筆，operator 沒有交代（finish 皆含 length，推測同類，但需確認）。p18 的 730/757 不在 dossier 中。 |
| 記憶體 | 不同意 | operator 的數字與 dossier 不符，詳見下方。 |
| 穩定性 | 同意 | runner.log：crash lines 0、rank0／rank1 為 0。 |
| 外部流量 | 部分可核 | 19:32:56 晚於 decode gate 結束（19:29:18），時間上一致。但來源 IP 與筆數不在 dossier（unverified，需 proxy access log）。 |

記憶體不符的細節：
- operator 寫 Node1 最低 3.40 GiB，scenario `mem.n1_min` 是 3.28。
- operator 寫 Node2 最低 4.33 GiB，scenario `mem.n2_min` 是 3.72。4.33 其實是 stage start 時的值。
- 「p18 開跑時 8.11」、「prompt cache 714 MiB」都不在 dossier（unverified）。
- n1_swap 392.96 MiB 沒有對應的 p18 值。

**3 個偏差的解釋：**

1. **32K short_behind_1s 2.78 s（p18 0.91，歷史 14 次 0.91–1.82）。不同意當成離群值。**
   - 這是 cut-in 時延，正好是被修改的程式區域（分段填充＋cut-in）。2.78 s 是歷史最大值的 1.5 倍。
   - 「補丁理論上不影響插隊時機」不成立：新加的 `reported()` 在每個分段 job（包括 cold）第一段後、在 host 執行緒上執行。它做了什麼（事件 callback、store 記帳、可能的 drop／LRU）未經驗證。
   - 需要 rank0 log 中 10:38:17–10:38:20 的 fill piece／cut-in 決策時間軸，以及重測。

2. **8K cold −13.6%：時脈歸因 unverified。**
   - 需要 p18 基準 run 同一量測點的時脈 telemetry 做對照。
   - 8K 剛好落在 `TF_FILL_CUT_IN=8192` 邊界附近，是否走分段路徑也需要確認。

3. **D1 79.57 對 84.56（−5.9%）：單次量測，不能判定。** ≥80 是固定門檻，不應作為判準。

**operator 的其他論述：**
- 「主負載 691 不可跨 run 比較」：同意。
- 但用 needle 164 對 175、重訪 6.5／1.3 對 12.4／25.1 主張「延遲改善」，同樣是跨 run、工作組合不同（重訪的 cached 與 disk_reads 都不同），應該刪除，不應作為佐證。

## 3. 發佈前還缺什麼

**代碼與 binary：**

1. `sed -n '60,130p;400,430p' zig/src/core/lane_host.zig`，以及 `grep -n "\.entry\|reported()" zig/src/core/lane_host.zig`。確認：
   - `reported()` 會清除 entry 且可重入；
   - L416 之後沒有任何 entry 讀取；
   - cancel／error／完成路徑不會重複回報。
2. `grep -n "fillOpen\|reuse\.saved\|reuse\.marks" zig/src/**/dsv41*.zig zig/src/core/*.zig`。確認 open 之後不讀 saved，並確認 marks 的所有權。
3. `grep -rn "prefilled" zig/src/server/`。確認提早送出的 `.prefilled` 沒有改變 server 語意。
4. 確認 `TF_FILL_FIRST` 的語意，以及它是否影響「第一段在 addStream 內完成」的前提。
5. 測試存檔：
   - `zig build test` 全套輸出存入 results 目錄；
   - 在 bd1802772 上單獨跑 lane_host_reuse_test，保存 segfault 證據；
   - 在 `Box` 加 `.prefilled` 次數斷言。
6. 與上游比對：`git show --stat 8b644ed7e` 對 `git show --stat f84acc98f`。
7. binary 來源：
   - `git -C ~/TensorFold-dsv41-zig status --porcelain` 必須乾淨；
   - `git log --oneline bd1802772..HEAD` 只應有 f84acc98f；
   - 記錄 `out.p19` 的建置指令與 log，並用 `md5sum out.p19/native/bin/tensorfold-native` 確認是 4947e2a4。
8. rank1 md5：在 Node2 執行 `docker exec dsv41-rank1 md5sum ...`，確認與 p18 相同。

**回歸資料：**

9. 指定唯一的 p18 基準 run（目錄名），並把以下全部改為對照這個 run：
   - decode gate 的 baseline 值；
   - probe 的 p18 資料；
   - full_eval；
   - D1；
   - 記憶體。
10. 移除固定門檻，改用該 run 重複量測的離散度。
11. 修正記憶體數字，以 scenario `mem` 為準：n1_min 3.28、n2_min 3.72。
12. 正在跑的重測必須有結果，並且同樣對照第 9 點的單一基準：
    - cut-in ×5；
    - smoke ×3；
    - full_eval Part B／C／D。

    特別是 32K short_behind_1s：如果重測仍超出基準分佈，就是回歸。要用 rank0 log 的 piece／cut-in 時間軸判斷是否與 `reported()` 有關。
13. 在 probe 中加入 prompt-cache 計數（evicted、hits）記錄，證明 cut-in 期間發生過逐出，也就是修正路徑在生產上確實被執行過。

**post_reboot_verify.py 的 p19 檢查（數值全部從 manifest 讀，不寫死在腳本內）：**

- rank0 執行檔路徑等於 manifest 路徑（目前是 `out.p19/...`，建議改成不依賴臨時目錄名），md5 等於 manifest 值（4947e2a4）。
- rank1 md5 等於 manifest 中 p18 的 rank1 值。
- rank0 env 中的 `TF_FILL_CHUNKS`、`TF_FILL_CUT_IN`、`TF_FILL_FIRST`、`MALLOC_ARENA_MAX` 等於 manifest 值。
- exact 5 種請求的 token_sha 等於 manifest 記錄值。
- 一輪 cut-in 功能檢查：
  - a2 sha 等於 ref；
  - a2 的 cached 大於 0；
  - cancel 後 short 完成；
  - 檢查前後 RestartCount 不變；
  - crash 類 log 行數為 0；
  - 只做功能斷言，不設時延門檻。
- dry-run 不得重啟服務，並保存 dry-run 輸出。

## 4. 結論

**保留 p19 在服務中，但暫緩發佈**（不做 commit、tag、push，不更新 manifest）。

保留的依據：
- token_sha 5/5 相同；
- decode 9 個 prompt 的輸出一致；
- live cut-in probe 3/3 通過；
- 50.4 分鐘 scenario 沒有 5xx 或截斷，crash 0、restart 0；
- 回退會把生產設定（chunks 2／cut-in 8192）下已知的 UAF 放回來。

暫緩發佈的依據：
1. 修正在本 fork 上是否完整，取決於 `reported()` 本體與 dsv41 fillOpen 的 restore 時機，dossier 中沒有這兩段代碼（第 3 節第 1–3 項）。
2. 32K short_behind_1s 2.78 s 超出歷史範圍，而且落在被修改的路徑上，目前只有臆測性解釋。
3. 判定混用了不同的 p18 基準、使用了固定門檻，記憶體數字也與 log 不符，不符合 owner 規則。

以上三項都清除、重測結果對照單一基準沒有回歸之後，才進行 tag、push，以及 post_reboot_verify 的 dry-run。