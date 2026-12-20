# p23-recallfix 獨立審查

## 1. 逐項審查 B1–B5

### B1：根因是 Imprint recall 放置錯誤 — **部分同意**

**支持的證據**

- **確定性重現**：x3gm 為 RED（A 答案 653 變成 434，434 正是 shared_22000 的值）；p23 為 GREEN（527 維持 527）。
- **leak replay**：x3gm 在有工具流量時 9/180，p23 為 0/180。若 p23 的真實洩漏率仍是 5%，出現 0/180 的機率約 e^-9.2 ≈ 1e-4。所以「洩漏率大幅下降」有統計支持。
- **S4 合計**：p23 四次為 0/62、0/63、0/24、0/28，共 0/177。p22 為 18/67、10/67、2/33、1/30，共 31/197。

**漏看或說錯之處**

1. **重現各只跑一次。** RED 與 GREEN 都是單次結果。重現只涵蓋一種排列：A 在 base 0、B 從磁碟讀回、pool 有空位。以下情況都沒測：
   - pool 已滿，placeKept 要使某個 victim 失效；
   - 兩個磁碟狀態同時被讀回；
   - 讀回時有 live stream 正在寫；
   - 讀回時遇到 cut_in 分段。
2. **diff 其實修了兩件事，RED→GREEN 分不開是哪一件生效。**
   - 修正前，rank 1 的 snap_load 放入 `DeviceBuffer{ptr=0}`，host_a 讀了但沒用。
   - 因此 snap_restore 時 `b.ptr != 0` 不成立，不會 snapCopy。也就是說，rank 1 恢復磁碟狀態時從不還原自己那份 state part，沿用 slot 裡原有的內容。
   - 修正後，rank 1 會配置 buf_a 並 HtoD。這是第二條獨立的污染路徑，commit 訊息的主旨與 B1 都沒有提。
   - 這會影響根因敘述與上游說明。是否真的造成污染：**unverified**。驗證方式：只套 rank 0 的修改（rank 1 維持 ptr=0），跑 repro_recall_clobber.py 與 leak replay 各 ≥5 次。
3. **洩漏和磁碟讀回的時間關聯沒有被證明。**
   - x3gm 的 9 筆洩漏，dossier 沒有列出每筆之前是否有 `read ... learned tokens from disk`。
   - 如果有洩漏發生在沒有磁碟讀回的時段，根因就不是或不只是 recall，p23 的 0/180 可能另有原因（例如 keptOver/staleOver 改了排除條件）。
   - **unverified**。驗證方式：對 x3gm 的 leak replay 結果，把 9 筆洩漏的時間戳和 dsv41-rank0 log 的 disk-read 行逐筆對照。
4. **「所有污染」的說法過度。**
   - DSML 只是污染的一種表現。被換進來的上下文若同樣是程式碼，結果是答錯，不會出現 DSML。
   - 主負載裡沒有逐請求的 warm-vs-truth 指紋檢查。M2 正確率 3/4 屬於這類，但沒被分析。
   - S4 本次 18/62 只有推理、沒有正文（length 截斷），這些請求根本不可能出現 DSML。有效分母只有 44。
   - in-RAM kept 狀態經 copyExtent 的路徑、staleness 判斷都沒有改，也沒有獨立的污染測試。
5. **M4 的 2 筆非工具 DSML 被歸為「既有情況」，太快。**
   - p22、第一次 p23、本次都有，表示修正沒有消除它。
   - 若它們是 warm hit，可能是另一條污染路徑。
   - **unverified**。驗證方式：查這 2 筆的 cached_tokens 和前後的 disk-read log，用 cold 與 warm 各重放 10 次。

### B2：錯誤早於 x3gm，p20 也受影響；修正與 x3gm 無關 — **部分同意**

- **程式碼層面成立**：修改只在 lanes.zig，與 fatbin 無關。
- **p20 受影響只是從 commit 歷史推論，沒有實測。** dossier 的重現只在 x3gm 上跑。
  - 要定案：在 p20 binary 上跑 repro_recall_clobber.py 應為 RED；再把 5ac7943105 cherry-pick 到 p20 上跑，應為 GREEN。各跑多次。
- **有一個未處理的矛盾。** 先前的 HOLD 是因為 p22 洩漏原因不明。如果 p20 的 S4 洩漏率明顯較低，那 x3gm 很可能改變了觸發這個錯誤的機率（例如時序或 extent 分配不同），不能說「x3gm 完全無關」。
  - dossier 沒有 p20 的 S4 DSML 數字：**unverified**。
- **「p20 生產環境曾送出被污染的上下文」若成立，就是跨請求資料外洩。** leak replay 中有一筆洩漏點名了背景請求的 class。這需要評估是否要通報使用者，而不只是一條工程上的 follow-up。

### B3：修正不耗記憶體；08:50 ABORT 是系統狀態造成 — **不同意（證據不足以下此結論）**

1. **ABBA 依 owner 規則做單次對單次比較，兩組 p23 都比 p22 低。**

   | 配對 | min（p22 → p23） | p1（p22 → p23） |
   |---|---|---|
   | r1 → r2 | 3.231 → 3.153 | 3.314 → 3.221 |
   | r4 → r3 | 3.205 → 3.048 | 3.286 → 3.175 |

   - median 也是兩組都較低。
   - 「A/A band」怎麼定義沒有寫。若以同版本兩臂的最大差（p23 兩臂 0.105）當作 band，那麼 p22 → r3 的差距 0.157–0.183 超出 band。
   - 四個值的排序剛好是「兩個 B 都低於兩個 A」。在無效應假設下，這種排序的機率約 1/6，而三個統計量方向一致。
   - 各臂負載不同（main_valid 277–328），r2 負載最低。
   - **結論應是「不確定，p23 傾向低 0.06–0.18 GiB」，不是 NO_BINARY_EFFECT。**
2. **單次對比明顯偏低。** p22 完整回歸 min 3.35、swap −3.3 MiB；p23 三次完整回歸為 2.977（失敗）、ABORT（+528 MiB）、3.006（餘裕 6 MiB）。
   - 本次 p23 完成 669 筆，少於 p22 的 689 筆，記憶體卻更低。這無法用負載解釋。
3. **修正本身有可識別的記憶體成本（rank 1）。**
   - 每個從磁碟讀回、尚未 restore 的狀態，rank 1 會持有：device buf_a（a_bytes）、host 端 rows 的完整複本（gpa.dupe），讀取時另有 host_b 暫時佔用兩份。
   - 恢復後 buf_a 一直留到 snap_drop。修正前這些都不存在（ptr=0）。
   - GB10 是統一記憶體，device 配置就是系統 RAM。
   - ABBA 的 min 看來只量 Node1（r0_anon 是 rank0）。rank 1 所在節點的記憶體在 ABBA 中沒有被比較。
   - 本次 Node2 min 3.92 GiB，但沒有 p22 的 Node2 數字可比：**unverified**。
4. **08:50 的 ABORT 有合理的干擾因素**（Chromium 加 3 個 cron 同時重疊）。但它是在 22 分鐘時以 swap +528 MiB 中止，只歸因於外部工作而沒有做重測分離。
   - 03:27 那次也沒有重啟。三次裡兩次觸發記憶體閘門，不能只說是系統狀態。
5. **閘門「誠實通過」：數字上成立，但沒有餘裕。**
   - min 3.006 只比 3.0 多 6 MiB；summary 四捨五入成 3.01，看起來比實際寬。
   - swap 有三個數字：telemetry 56.6、mem.jsonl 最高 58.4、pswpout 約 58 MiB，離 64 MiB 都只差約 6–7 MiB。
   - 開跑時 Node1 已有 1.16 GiB swap 殘留，重啟只重啟了容器。
   - 只有一次通過，在這種噪音水準下，下一次跑同樣可能失敗。

### B4：release p23，保留 x3gm — **部分同意**

- **不 revert 是對的**：p20 與 p22 依程式碼推論同樣有這個 bug，回退不會更安全。
- **但目前不應以 release 名義打 tag。** 原因見第 2、3 節：rank 1 有新的失敗路徑、可能的 leak、記憶體沒有量到 rank 1 節點、記憶體只有一次勉強通過。
- **x3gm 的證據偏薄。**
  - 冷 prefill 加速的依據是 idle needle 各 2 次：119.7/120.2 vs 128.2/135.3。
  - 負載下 needle 157.0 vs p22 172.3，是單次比較，且快取狀態不同。
  - 「decode 無影響」有 ABAB 支持。
  - 保留 x3gm 可接受，但前提是 B2 的 p20 洩漏率問題要釐清。

### B5：三項都列為 follow-up，不擋 release — **不同意其中兩項**

1. **記憶體餘裕：應列為 blocker 或 release 條件**（見 B3）。
   - 「Imprint 寫入造成 1 秒低谷」只有時間相關（相差 0.5 秒），沒有因果測試。
   - p22 同樣有 learn 寫入，卻沒有跌到 3.0 附近。
2. **P0 p50 從 0.61 升到 1.35 s（約 2.2 倍）：不能放著不解釋。**
   - 修正把 rank 1 的 importExtent 從 snap_load 移到 snap_restore。snap_restore 在 follow 主迴圈內同步執行，會落在請求的關鍵路徑上，也會延後其他 stream 的 decode frame。
   - 這是修正可能導致 P0 變慢的機制，必須排除。
   - 同時主負載完成數 669 vs 862，429 有 7 vs 0，BURST TTFT p50 10.5 s。只以「快取狀態不同」帶過。
3. **時脈 92.1%：可以是 follow-up。**
   - 本次時脈比前兩次高（63.9%、55.8%），吞吐量反而較低，這點反而支持「吞吐下降另有原因」。

## 2. 修正程式碼審查

### rank 0（fillOpen / placeKept / keptOver / staleOver）

**做對的部分**

- staged 狀態一律 moved，並以 source=null 呼叫 placeKept，不會再「原地增長」一個不存在的 extent。
- 這幾處排除 staged 是一致的：placeKept 的 kept/rows 清單、victim 選擇、keptOver、staleOver。
- 補上 `sn.end = base + size`。修正前，從磁碟讀回的狀態 end 一直是 0（測試中也是 end=0）。

**疑點**

1. **resume_at 與 cut_in 的關係。**
   - staged 狀態不會 stale，所以 `resume_at = sn.at`。
   - 若 cut_in 讓本次 fillOpen 提前返回（分段、FillBusy、paused），而且返回點在第 674 行的 import 之前：placeKept 可能已經讓 victim 失效，但 staged 狀態仍未放置。
   - 下一次重新放置時又會挑一個 extent，可能再讓另一個 victim 失效。
   - diff 沒有顯示 import 與 cut_in 返回的先後順序：**unverified**。
   - 驗證：在 Zig 測試中讓 staged 狀態走 cut_in 分段路徑，斷言 victim 只失效一次、最後 base 一致。
2. **rank 0 import 失敗的路徑。**
   - 第 674 行前的 import 若以 `try` 失敗，staged_b 仍保留，但 victim 已失效、placeKept 的選擇已被丟棄。
   - 這不會污染，但會無聲地損失快取。需要確認 import 失敗時是否有送 snap_restore 給 rank 1；若有，rank 1 會在不同的 extent import，兩個 rank 就不一致。
3. **兩個請求同時恢復同一個 staged 狀態。**
   - 若第二個請求在第一個請求 import 前（例如第一個被 cut_in 暫停時）進入 fillOpen，它也看到 staged_b != null，會另選 extent。
   - 第一個 import 完後 staged_b=null、base 已更新；第二個走 else 分支，執行 `copyExtent(sn.base, base, sn.at)`，來源是第一個的新 extent。這要求第一個的 import 已完成。
   - rank 1 端：第一個 snap_restore 會 fetchRemove 掉 staged；第二個走 copyExtent(from, to)，`from` 必須等於 rank 0 更新後的 sn.base。
   - 正確性取決於 rank 0 在送出 snap_restore 時用的 from 是更新前還是更新後的值，diff 看不出來：**unverified**。
   - 驗證：雙 rank 整合測試，兩個相同前綴的請求在同一個 decode 窗口內送出，其中一個人為觸發 cut_in；比對兩 rank 該 extent 的 checksum。
4. **placeKept 可能回傳 ContextFull。** 修正前 staged 一律放在 base 0，不會失敗；現在 pool 滿時可能 ContextFull。
   - 需確認呼叫端是降級為 cold prefill 而不是回 5xx。本次 5xx 為 0，但沒有刻意製造 pool 滿加讀回的情境。

### rank 1（follow：snap_load / snap_restore / snap_drop）

**新的缺陷或風險**

1. **配置失敗會讓 rank 1 結束（可能致命）。**
   - snap_load 的 `DeviceBuffer.alloc ... catch continue` 會使該 id 不進入 kept，但 rank 0 不知道。
   - 之後 snap_restore 執行 `kept.get(id) orelse return error.UnknownSnapshot`，follow 回傳錯誤，rank 1 離開主迴圈。
   - 修正前這條路只有 makeCurrent、importExtent、put 會失敗；現在多了一次 a_bytes 的 device 配置，以及 HtoD、dupe、put 等步驟。
   - 在記憶體已經只剩 3.0 GiB 的系統上，配置失敗的機率實際存在。
   - 驗證：fault-injection 測試，讓 alloc 失敗一次，確認 rank 0 的行為（應該降級，而不是讓 TP 失聯）。
2. **重複 id 會造成 leak。**
   - `staged.put` 與 `kept.put` 遇到已存在的 id 會直接覆蓋值，舊的 `[]u8` 與舊的 DeviceBuffer 都會 leak。
   - 修正前 kept 值是 ptr=0，覆蓋無害；現在有實際成本。
   - rank 0 是否可能對同一個 id 再次 snap_load（例如讀回後未 restore 就被淘汰，又再讀回）：**unverified**。
   - 驗證：測試連續兩次 snap_load 同一 id，再 snap_drop，用 testing.allocator 檢查 leak。也可以在 put 前改用 `fetchPut` 並釋放舊值。
3. **staged 若從未被 restore 也從未被 drop，會一直留在 host RAM。**
   - 這取決於 rank 0 對「讀回後放棄使用」的狀態是否一定送 snap_drop：**unverified**。
   - 驗證：長時間情境中定期 dump rank 1 的 staged.count() 與 kept.count()，和 rank 0 的 snaps.items.len 比對。
4. **snap_restore 的 import 失敗。**
   - 會走 `refused(err)` 後照樣 free，staged 已被移除，但 rank 0 端仍認為該 extent 有效。後續若有 copyExtent 以此為來源，rank 1 的內容會是錯的。
   - 需確認 `refused` 是否會讓 rank 0 把該狀態標為 stale。
5. **延遲。** import 移到 snap_restore 後，同步阻塞 follow 主迴圈的時間沒有量（見 B5 第 2 點）。
6. **state part 的行為改變沒有記錄。** host_a 現在真的被還原，屬於行為改變（見 B1 第 2 點），commit 訊息與測試都沒有涵蓋。

### 單元測試

- 只測 keptOver、staleOver、placeKept 三個純函式。沒有涵蓋 fillOpen 的 import、rank 1、cut_in、併發、失敗路徑。
- `var m: Model = undefined` 只設定了 pool_cap。若 placeKept 讀到 m 的其他欄位就是 UB，測試只是碰巧通過。

### 建議補的測試

1. repro_recall_clobber.py 對 p20、p20+fix、p22、p23 各跑 ≥5 次。
2. 重現變體：
   - pool 滿時讀回；
   - 兩個磁碟狀態連續讀回；
   - 讀回時有 live stream；
   - 讀回加 cut_in；
   - A 不在 base 0。
3. 主負載中加入逐請求的 nonce 指紋 canary（warm 答案必須等於 truth），把「污染」直接當成閘門，而不是只看 DSML。
4. rank 1 的 fault-injection（alloc 失敗）、重複 id、staged 長期殘留計數。
5. 用 Zig 的 testing.allocator 跑雙 rank 協定的模擬測試，檢查 leak。

## 3. 被忽略的風險（依嚴重度排序）

1. **跨請求資料外洩已在生產發生（p20、p22），沒有影響評估。** 依 B2，這不是 release 細節，而是資安或隱私事件，需要決定是否通報。
2. **rank 1 新增的配置失敗路徑可能導致 TP 失聯**（UnknownSnapshot）。記憶體越緊越容易觸發，和第 4 點互相加重。
3. **「所有污染都已根除」沒有被證明**：
   - in-RAM 與 copyExtent 路徑沒有獨立測試；
   - M4 的 2 筆 DSML 沒查；
   - x3gm 洩漏與磁碟讀回的時間關聯沒對照；
   - DSML 指標的有效分母只有 44/62。
4. **記憶體**：三次完整回歸中兩次觸發閘門，唯一的 PASS 餘裕只有 6 MiB。ABBA 方向一致偏低卻被判定為無效應。rank 1 節點沒有被量。
5. **可能的 host 與 device leak**（重複 id、未 drop 的 staged），會隨運行時間累積，1 小時的測試看不出來。
6. **P0 TTFT 退化 2.2 倍、主負載完成數下降 22%**，沒有排除與 snap_restore 同步 import 的關係。
7. **兩項行為改變共用同一個 commit 與說明**，上游審查與日後 bisect 不易釐清。

## 4. 判斷：**HOLD**（不 release，也不 revert）

### 理由

- **不 revert**：依程式碼推論，p20 與 p22 都有同樣的污染錯誤，回退只會換回已知會污染的版本。p23 可以作為暫時服務版本繼續運行，但不應冠上 release tag，也不應以「已通過」寫進 README。
- **不 release**：記憶體閘門只是勉強通過、rank 1 有新的失敗與 leak 路徑、rank 1 節點記憶體沒有量、P0 退化未解釋、「根除所有污染」證據不足。

### 改判為 release 所需的證據

1. **協定修正與測試**：修正 rank 1 重複 id 的 put（改用 fetchPut 並釋放舊值）。為 alloc 失敗加上通知 rank 0 的降級路徑，或證明 rank 0 能容忍這種情況。補上第 2 節的測試，全部通過。
2. **根因歸屬**：
   - repro 在 p20 上 RED、p20+fix 上 GREEN，各 ≥5 次；
   - 分別只套 rank 0 修改、只套 rank 1 修改的對照結果；
   - x3gm 的 9 筆洩漏與 disk-read log 逐筆對照。
3. **污染閘門**：主負載加入 nonce canary，p23 結果為 0；M4 的 2 筆 DSML 查明。
4. **記憶體**：
   - 再做一組 p22/p23 單次對單次比較，兩個節點都量（含 rank 1 節點），並記錄 rank 1 的 staged/kept 計數。
   - 再跑至少一次乾淨的完整回歸，在同樣的 3.0 GiB / 64 MiB 閘門下通過，且不是只差幾 MiB。
   - 或者明確說明記憶體成本並調整部署上限，但不能寫死門檻。
5. **P0**：量測 rank 1 snap_restore 的耗時，並把 P0 TTFT 依附近是否發生磁碟讀回分組比較，排除修正造成的延遲。

### 若證據指向修正確實增加記憶體或延遲

那就由 owner 以 stepwise keep-if-positive 的原則，決定是否接受這個代價來換取正確性。正確性優先時，仍應 release，但要同時降低負載上限。

### 上游提交需要

- 以上游主線為基底的獨立 commit，不含 x3gm；最好把 rank 0 放置修正與 rank 1 state part 還原拆成兩個 commit。
- commit 訊息寫明兩項行為改變。
- 雙 rank 整合重現測試（不依賴 docker log 或既有的 shared_22000 檔案）。
- 失敗路徑與重複 id 的測試。
- p20 基底上的 RED→GREEN 證據。
- rank 1 每個讀回狀態的記憶體成本說明（a_bytes 加 rows 的 host 複本）。