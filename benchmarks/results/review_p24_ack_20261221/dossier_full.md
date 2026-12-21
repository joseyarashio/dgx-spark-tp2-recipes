# Operator position (challenge it)
P1. The HOLD blockers of the p23-recallfix review are closed: (a) rank1 failure paths fail closed (acks; GPU fault injection on load and restore: cold fallback, correct answer, no TP loss); (b) attribution split: placement is the cause (base0 RED 5/5, nostate GREEN 5/5), and the bug is shown on unmodified p20 (RED 5/5) and fixed there (GREEN 5/5); (c) direct contamination gate with a positive control (ctl 2/32 wrong, p24 0/31 and 0/58 in the full run); (d) memory: two-node ABBA shows no binary effect, rank1 holds no leak; (e) restore costs milliseconds, P0 slowness near recalls is concurrent long prefill.
P2. Release p24-ack: tag v2b2-p24-ack, README/report, upstream PR (rank0 placement + rank1 state part as separate commits, plus the ack protocol and tests).
P3. Remaining non-blockers: Node1 min 2.896 GiB for 2 s at a 202752-token Imprint learn write (conditional pass per the predeclared rule); main-load completions -17% vs p23 clean run with clocks 64% vs 94%; C2 below gate in the full run but no binary effect in the same-session ABAB; the earlier ABBA COSTS_MEMORY reading not reproduced.
P4. The nostate result means rank1's state-part restore is unverified by any test that would fail without it; it stays as a correctness change justified by code reading (the restored slot state must match the extent's rows on every rank).


# Dossier: p24-ack release (2026-12-21) — answers to the p23-recallfix dual review (HOLD)

## Previous review (p23-recallfix, both HOLD) — Opus 5.5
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
## Previous review — Astra (head)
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
| **rank 0 部分成功／rank 1 失敗** | diff 不足以確認兩邊 restore 的順序、確認機制及失敗後失效處理。**unverified**：檢查 `lanes.zig` 完整 `fillOpen`、peer restore 呼叫及 `fol

## Engine commits since the reviewed fix (branch p23-recallfix on TensorFold-p20)
```
694a2c416a dsv41 lanes: log each kept-state restore's time (rank 0's own part, then the wait for the followers' acks; log only)
a790c572f6 dsv41 lanes: rank 1 logs its held prompt states every 16 drops (rank1_held: kept/staged counts and MiB; log only), so a leak shows as counts that only grow
d420189a99 dsv41 lanes: a follower's failed snap_load leaves the learned files on disk (the state comes back stale: the prompt runs from 0, the cache drops it); only a read error forgets them
ada7675791 dsv41 lanes: deinit frees a recalled state's staged parts (its device buffer is unset until fillOpen places it)
3b049d8764 dsv41 lanes: followers answer snap_load and snap_restore; a recall or restore any rank cannot complete runs the prompt from 0 (fail closed)
5ac7943105 dsv41 lanes: a prompt state read back from disk is placed in a free extent (rank 0 placed it at base 0 and imported its compressed rows over another kept state's; rank 1 imported at the placeholder base on snap_load). Rank 1 stages the rows until snap_restore names the extent; staged states hold no pool rows in placement/staleness; unit test
```
Served p24-ack = d420189a99 (rank0 a044c5b4 / rank1 1693ce9e). a790c572f6 and 694a2c416a are log-only (used in test builds, not served). Ablation branch p24-ablate a31c99e33e (test-only env switch). p20 backport branch p24-ack-p20.

## Item 1 code: diff 5ac7943105..d420189a99 (followers ack, fail closed)
```diff
diff --git a/zig/src/families/dsv41/lanes.zig b/zig/src/families/dsv41/lanes.zig
index bcbfe59028..6939a39848 100644
--- a/zig/src/families/dsv41/lanes.zig
+++ b/zig/src/families/dsv41/lanes.zig
@@ -363,7 +363,10 @@ pub const Lanes = struct {
     /// Tells rank 1 to stop, then frees the host state (the model is the caller's).
     pub fn deinit(self: *Lanes) void {
         for (self.snaps.items) |sn| {
-            sn.buf.free();
+            // a state read back from disk and never placed has its parts on the host (its device buffer is unset)
+            if (sn.staged_a) |a| self.gpa.free(a);
+            if (sn.staged_b) |b| self.gpa.free(b);
+            if (sn.staged_a == null) sn.buf.free();
             self.gpa.destroy(sn);
         }
         self.snaps.deinit(self.gpa);
@@ -666,22 +669,10 @@ pub const Lanes = struct {
         const replay = len -| m.cfg.window;
         var start: usize = 0;
         if (kept) |sn| {
-            if (sn.staged_a) |staged_a_bytes| {
-                sn.buf = try cuda.DeviceBuffer.alloc(m.ctx.d, staged_a_bytes.len);
-                try m.ctx.d.check(m.ctx.d.api.cuMemcpyHtoD_v2(sn.buf.ptr, staged_a_bytes.ptr, staged_a_bytes.len), "cuMemcpyHtoD");
-                gpa.free(staged_a_bytes);
-                sn.staged_a = null;
-            }
-            if (sn.staged_b) |staged| {
-                try m.importExtent(base, sn.at, staged);
-                gpa.free(staged);
-                sn.staged_b = null;
-                sn.base = base;
-                sn.end = base + size;
-            } else if (base != sn.base) {
-                try m.copyExtent(sn.base, base, sn.at);
-            }
-            if (try self.begin(.snap_restore)) {
+            // the followers restore their parts while this rank restores its own; each answers whether it did, and a
+            // state any rank could not restore is not resumed: the prompt runs from 0 on every rank (fail closed)
+            const asked = try self.begin(.snap_restore);
+            if (asked) {
                 try self.wire.int(gpa, u64, sn.id);
                 try self.wire.int(gpa, u32, @intCast(slot));
                 try self.wire.int(gpa, u64, sn.base);
@@ -689,9 +680,26 @@ pub const Lanes = struct {
                 try self.wire.int(gpa, u64, sn.at);
                 try self.flush();
             }
-            try m.snapCopy(slot, sn.buf.ptr, false);
-            start = sn.at;
-            s.cached = @intCast(sn.at);
+            var restored = true;
+            self.restoreKept(sn, slot, base, size) catch |err| {
+                std.log.warn("dsv41: restoring a kept state of {d} tokens failed on rank 0 ({s}); the prompt runs from 0", .{ sn.at, @errorName(err) });
+                restored = false;
+            };
+            if (asked and !try peerAcks(m.followers())) {
+                std.log.warn("dsv41: a follower could not restore a kept state of {d} tokens; the prompt runs from 0", .{sn.at});
+                restored = false;
+            }
+            if (restored) {
+                start = sn.at;
+                s.cached = @intCast(sn.at);
+            } else {
+                // its rows are not whole on every rank: the state goes stale, and the pass writes this extent from 0
+                if (sn.staged_b) |b| gpa.free(b);
+                sn.staged_b = null;
+                self.staleOver(base, base + size, null);
+                sn.stale = true;
+                s.reuse_failed = true;
+            }
         }
         // where this pass keeps states: the cache's marks and its last chunk end before the replay (the served lane's
         // kept prompt), each at the chunk end at or before it
@@ -699,6 +707,31 @@ pub const Lanes = struct {
         self.fill = .{ .s = s, .slot = slot, .len = len, .replay = replay, .last_end = last_end, .start = start };
     }
 
+    /// This rank's part of a kept state restored into slot `slot` and the extent at `base`: a state read back from disk
+    /// has its own part and compressed rows on the host until now; a kept one moves its rows when `base` is elsewhere.
+    fn restoreKept(self: *Lanes, sn: *Snap, slot: usize, base: usize, size: usize) !void {
+        const m = self.m;
+        const gpa = self.gpa;
+        if (sn.staged_a) |staged_a_bytes| {
+            var buf = try cuda.DeviceBuffer.alloc(m.ctx.d, staged_a_bytes.len);
+            errdefer buf.free();
+            try m.ctx.d.check(m.ctx.d.api.cuMemcpyHtoD_v2(buf.ptr, staged_a_bytes.ptr, staged_a_bytes.len), "cuMemcpyHtoD");
+            sn.buf = buf;
+            gpa.free(staged_a_bytes);
+            sn.staged_a = null;
+        }
+        if (sn.staged_b) |staged| {
+            try m.importExtent(base, sn.at, staged);
+            gpa.free(staged);
+            sn.staged_b = null;
+            sn.base = base;
+            sn.end = base + size;
+        } else if (base != sn.base) {
+            try m.copyExtent(sn.base, base, sn.at);
+        }
+        try m.snapCopy(slot, sn.buf.ptr, false);
+    }
+
     fn firstFn(ptr: *anyopaque, s: *lanes.Stream, position: u64) anyerror!u64 {
         const self = of(ptr);
         const l = self.streams.getPtr(s) orelse return error.UnknownStream;
@@ -1031,6 +1064,8 @@ pub const Lanes = struct {
         const self = of(ptr);
         const sn: *Snap = @ptrCast(@alignCast(saved));
         if (sn.stale) return error.SnapshotStale;
+        // a state read back from disk and not yet placed holds no rows in the pool (and is on disk already)
+        if (sn.staged_b != null or sn.staged_a != null) return error.SnapshotNotPlaced;
         try self.m.ctx.makeCurrent();
 
         // 1. Tell Rank 1 to write its local NVMe half
@@ -1104,6 +1139,27 @@ pub const Lanes = struct {
         var n = std.c.pread(fd, std.mem.sliceAsBytes(&header).ptr, 4096, 0);
         if (n != 4096 or header[0] != DSKV_MAGIC or header[1] != DSKV_VERSION or header[4] != at) return error.SnapshotRead;
 
+        // the followers read their halves while this rank reads its own; each answers whether it holds its half, and
+        // a state a rank does not hold is not recalled (rank 0 resumes only states every rank keeps)
+        const id = self.next_snap;
+        self.next_snap += 1;
+        const asked = try self.begin(.snap_load);
+        if (asked) {
+            try self.wire.int(self.gpa, u64, id);
+            try self.wire.int(self.gpa, u64, key);
+            try self.wire.int(self.gpa, u32, at);
+            try self.wire.int(self.gpa, u64, 0);
+            try self.wire.int(self.gpa, u32, @intCast(dir.len));
+            try self.wire.buf.appendSlice(self.gpa, dir);
+            try self.flush();
+        }
+        var answered = false;
+        errdefer if (asked) {
+            // every follower answers once, held or not; then any half one holds goes
+            if (!answered) _ = peerAcks(self.m.followers()) catch false;
+            self.dropOnPeers(id);
+        };
+
         const staged_b = try self.gpa.alloc(u8, b_bytes);
         errdefer self.gpa.free(staged_b);
 
@@ -1121,7 +1177,7 @@ pub const Lanes = struct {
         const sn = try self.gpa.create(Snap);
         errdefer self.gpa.destroy(sn);
         sn.* = .{
-            .id = self.next_snap,
+            .id = id,
             .at = at,
             .base = 0,
             .end = 0,
@@ -1129,22 +1185,31 @@ pub const Lanes = struct {
             .staged_a = host_a_dupe,
             .staged_b = staged_b,
         };
+        var held = true;
+        if (asked) {
+            held = try peerAcks(self.m.followers());
+            answered = true;
+        }
         try self.snaps.append(self.gpa, sn);
-        self.next_snap += 1;
-
-        // Tell Rank 1 to load its half into its matching snap id
-        if (try self.begin(.snap_load)) {
-            try self.wire.int(self.gpa, u64, sn.id);
-            try self.wire.int(self.gpa, u64, key);
-            try self.wire.int(self.gpa, u32, at);
-            try self.wire.int(self.gpa, u64, sn.base);
-            try self.wire.int(self.gpa, u32, @intCast(dir.len));
-            try self.wire.buf.appendSlice(self.gpa, dir);
-            try self.flush();
+        if (!held) {
+            // a follower's failure (its memory, its copy) says nothing of the files: the state comes back stale, so the
+            // prompt runs from 0 and the cache drops it, and the learned files stay for a later recall (a read error
+            // would forget them)
+            std.log.warn("dsv41: a follower could not read back the learned {d} tokens; the prompt runs from 0", .{at});
+            sn.stale = true;
+            self.dropOnPeers(id);
         }
         return sn;
     }
 
+    /// The followers free what they hold of state `id` (a recall that did not complete on every rank).
+    fn dropOnPeers(self: *Lanes, id: u64) void {
+        if (self.begin(.snap_drop) catch false) {
+            self.wire.int(self.gpa, u64, id) catch {};
+            self.flush() catch |err| std.log.err("dsv41: rank 1 kept a dropped prompt state: {s}", .{@errorName(err)});
+        }
+    }
+
     pub fn snapForgetFn(ptr: *anyopaque, dir: [:0]const u8, key: u64) void {
         const self = of(ptr);
         if (self.begin(.snap_forget) catch false) {
@@ -1181,6 +1246,79 @@ pub fn survivals(conf: []const f32, out: []f64) void {
     }
 }
 
+/// Each follower's answer to a primitive every rank must complete (snap_load, snap_restore): one frame of one byte,
+/// 1 when it did. True when all did; every follower's answer is read either way (the links stay in step).
+fn peerAcks(links: []const ?link.Link) !bool {
+    var all = true;
+    for (links) |l| {
+        var b: [1]u8 = undefined;
+        const got = try l.?.recv(&b);
+        if (got.len != 1) return error.BadFrame;
+        if (got[0] != 1) all = false;
+    }
+    return all;
+}
+
+/// A follower's answer to rank 0 (peerAcks).
+fn ack(peer: link.Link, ok: bool) !void {
+    try peer.send(&[_]u8{@intFromBool(ok)});
+}
+
+/// TF_DS_RECALL_FAULT (tests only): a follower refuses every snap_load ("load") or every restore of a state read back
+/// from disk ("restore"), as a failed allocation or copy would; rank 0 then prefills those prompts from 0.
+const RecallFault = enum { none, load, restore };
+
+fn recallFault() RecallFault {
+    const v = std.mem.span(std.c.getenv("TF_DS_RECALL_FAULT") orelse return .none);
+    if (std.mem.eql(u8, v, "load")) return .load;
+    if (std.mem.eql(u8, v, "restore")) return .restore;
+    return .none;
+}
+
+/// A follower's half of a state rank 0 read back from disk: its own part on the device (kept, as snap_save's) and
+/// its compressed rows staged on the host until snap_restore names their extent.
+fn loadHalf(gpa: std.mem.Allocator, m: *Model, kept: *std.AutoHashMapUnmanaged(u64, cuda.DeviceBuffer), staged: *std.AutoHashMapUnmanaged(u64, []u8), id: u64, key: u64, at: u32, dir: []const u8, fault: RecallFault) !void {
+    if (fault == .load) return error.InjectedFault;
+    if (kept.contains(id) or staged.contains(id)) return error.DuplicateSnapshot;
+    try m.ctx.makeCurrent();
+    var p_buf: [1100]u8 = undefined;
+    const file = try snapPath(&p_buf, dir, key, 1);
+    const fd = std.c.open(file, .{ .ACCMODE = .RDONLY }, @as(std.c.mode_t, 0));
+    if (fd < 0) return error.SnapshotRead;
+    defer _ = std.c.close(fd);
+    const a_bytes = m.snapBytes();
+    const b_bytes = model.Model.planeBBytes(at);
+    var header: [1024]u32 = undefined;
+    if (std.c.pread(fd, std.mem.sliceAsBytes(&header).ptr, 4096, 0) != 4096 or header[0] != DSKV_MAGIC or header[1] != DSKV_VERSION or header[4] != at) return error.SnapshotRead;
+    const host_a = try gpa.alloc(u8, a_bytes);
+    defer gpa.free(host_a);
+    const rows = try gpa.alloc(u8, b_bytes);
+    errdefer gpa.free(rows);
+    if (std.c.pread(fd, host_a.ptr, a_bytes, 4096) != a_bytes) return error.SnapshotRead;
+    if (std.c.pread(fd, rows.ptr, b_bytes, @intCast(4096 + a_bytes)) != b_bytes) return error.SnapshotRead;
+    var buf_a = try cuda.DeviceBuffer.alloc(m.ctx.d, a_bytes);
+    errdefer buf_a.free();
+    try m.ctx.d.check(m.ctx.d.api.cuMemcpyHtoD_v2(buf_a.ptr, host_a.ptr, a_bytes), "cuMemcpyHtoD");
+    try kept.ensureUnusedCapacity(gpa, 1);
+    try staged.ensureUnusedCapacity(gpa, 1);
+    kept.putAssumeCapacity(id, buf_a);
+    staged.putAssumeCapacity(id, rows);
+}
+
+/// A follower's part of kept state `id` into slot `s`: a state read back from disk imports its staged rows at `to`
+/// (where rank 0 placed it); a kept one copies its rows there when it moved. Its staged rows go either way.
+fn restoreHalf(gpa: std.mem.Allocator, m: *Model, kept: *std.AutoHashMapUnmanaged(u64, cuda.DeviceBuffer), staged: *std.AutoHashMapUnmanaged(u64, []u8), id: u64, s: usize, from: usize, to: usize, at: usize, fault: RecallFault) !void {
+    const rows: ?[]u8 = if (staged.fetchRemove(id)) |kv| kv.value else null;
+    defer if (rows) |b| gpa.free(b);
+    const b = kept.get(id) orelse return error.UnknownSnapshot;
+    if (b.ptr == 0) return error.UnknownSnapshot; // no part of its own on this rank: not restorable
+    if (rows) |r| {
+        if (fault == .restore) return error.InjectedFault;
+        try m.importExtent(to, at, r);
+    } else if (from != to) try m.copyExtent(from, to, at);
+    try m.snapCopy(s, b.ptr, false);
+}
+
 /// A primitive this rank refused: rank 0 runs the same one on the same inputs and refuses it at the same step (its
 /// request ends with the error), so the follower reports it and takes the next frame instead of ending.
 fn refused(err: anyerror) void {
@@ -1217,6 +1355,8 @@ pub fn follow(gpa: std.mem.Allocator, m: *Model) !void {
         while (si.next()) |b| gpa.free(b.*);
         staged.deinit(gpa);
     }
+    const fault = recallFault();
+    if (fault != .none) std.debug.print("{{\"recall_fault\": \"{s}\"}}\n", .{@tagName(fault)});
     while (true) {
         // the next primitive, polled for 20 ms before the read blocks (rank 0 sends it a fraction of a millisecond
         // after this rank's GPU goes idle in a decode; a sleeping thread would add its core's wake-up to every frame)
@@ -1356,12 +1496,13 @@ pub fn follow(gpa: std.mem.Allocator, m: *Model) !void {
                 const from: usize = @intCast(try r.int(u64));
                 const to: usize = @intCast(try r.int(u64));
                 const at: usize = @intCast(try r.int(u64));
-                const b = kept.get(id) orelse return error.UnknownSnapshot; // rank 0 restores only states both ranks keep
-                if (staged.fetchRemove(id)) |kv| { // read back from disk: its rows go where rank 0 placed them
-                    m.importExtent(to, at, kv.value) catch |err| refused(err);
-                    gpa.free(kv.value);
-                } else if (from != to and b.ptr != 0) m.copyExtent(from, to, at) catch |err| refused(err);
-                if (b.ptr != 0) m.snapCopy(s, b.ptr, false) catch |err| refused(err);
+                // rank 0 resumes the state only when every rank restored its part (else every rank prefills from 0)
+                restoreHalf(gpa, m, &kept, &staged, id, s, from, to, at, fault) catch |err| {
+                    refused(err);
+                    try ack(peer, false);
+                    continue;
+                };
+                try ack(peer, true);
             },
             .snap_drop => {
                 const id = try r.int(u64);
@@ -1421,56 +1562,16 @@ pub fn follow(gpa: std.mem.Allocator, m: *Model) !void {
                 const id = try r.int(u64);
                 const key = try r.int(u64);
                 const at = try r.int(u32);
-                const base: usize = @intCast(try r.int(u64));
+                _ = try r.int(u64); // a placeholder: rank 0 places a recalled state in fillOpen (snap_restore's `to`)
                 const dir_len = try r.int(u32);
                 const dir = r.rest()[0..dir_len];
-                m.ctx.makeCurrent() catch continue;
-
-                var p_buf: [1100]u8 = undefined;
-                const file = snapPath(&p_buf, dir, key, 1) catch continue;
-                const fd = std.c.open(file, .{ .ACCMODE = .RDONLY }, @as(std.c.mode_t, 0));
-                if (fd >= 0) {
-                    defer _ = std.c.close(fd);
-                    const a_bytes = m.snapBytes();
-                    const b_bytes = model.Model.planeBBytes(at);
-                    var header: [1024]u32 = undefined;
-                    var n = std.c.pread(fd, std.mem.sliceAsBytes(&header).ptr, 4096, 0);
-                    if (n == 4096 and header[0] == DSKV_MAGIC and header[1] == DSKV_VERSION and header[4] == at) {
-                        const host_a = gpa.alloc(u8, a_bytes) catch continue;
-                        defer gpa.free(host_a);
-                        const host_b = gpa.alloc(u8, b_bytes) catch continue;
-                        defer gpa.free(host_b);
-
-                        n = std.c.pread(fd, host_a.ptr, a_bytes, 4096);
-                        const n_b = std.c.pread(fd, host_b.ptr, b_bytes, @intCast(4096 + a_bytes));
-                        if (n == a_bytes and n_b == b_bytes) {
-                            m.ctx.makeCurrent() catch continue;
-                            // this rank's own state part on the device (restored by snap_restore as for a kept state);
-                            // the compressed rows stay staged: `base` is not where rank 0 places them (it places a
-                            // recalled state in fillOpen), so importing here wrote over other rows
-                            _ = base;
-                            var buf_a = cuda.DeviceBuffer.alloc(m.ctx.d, a_bytes) catch continue;
-                            m.ctx.d.check(m.ctx.d.api.cuMemcpyHtoD_v2(buf_a.ptr, host_a.ptr, a_bytes), "cuMemcpyHtoD") catch {
-                                buf_a.free();
-                                continue;
-                            };
-                            const rows = gpa.dupe(u8, host_b) catch {
-                                buf_a.free();
-                                continue;
-                            };
-                            staged.put(gpa, id, rows) catch {
-                                gpa.free(rows);
-                                buf_a.free();
-                                continue;
-                            };
-                            kept.put(gpa, id, buf_a) catch {
-                                if (staged.fetchRemove(id)) |kv| gpa.free(kv.value);
-                                buf_a.free();
-                                continue;
-                            };
-                        }
-                    }
-                }
+                // rank 0 recalls the state only when every rank holds its half (it waits for this answer)
+                loadHalf(gpa, m, &kept, &staged, id, key, at, dir, fault) catch |err| {
+                    refused(err);
+                    try ack(peer, false);
+                    continue;
+                };
+                try ack(peer, true);
             },
             .snap_forget => {
                 const key = try r.int(u64);
@@ -1626,3 +1727,59 @@ test "a state read back from disk holds no rows until placed: placement keeps cl
     try std.testing.expect(base >= a.base + a.at);
     try std.testing.expect(!a.stale);
 }
+
+test "followers answer a recall or a restore: one refusal makes rank 0 run the prompt from 0, every answer is read" {
+    var a: [2]c_int = undefined;
+    var b: [2]c_int = undefined;
+    try std.testing.expectEqual(@as(c_int, 0), std.c.socketpair(std.c.AF.UNIX, std.c.SOCK.STREAM, 0, &a));
+    try std.testing.expectEqual(@as(c_int, 0), std.c.socketpair(std.c.AF.UNIX, std.c.SOCK.STREAM, 0, &b));
+    defer for ([_]c_int{ a[0], a[1], b[0], b[1] }) |fd| {
+        _ = std.c.close(fd);
+    };
+    const r0 = [_]?link.Link{ .{ .fd = a[0] }, .{ .fd = b[0] } }; // rank 0's ends
+    try ack(.{ .fd = a[1] }, true);
+    try ack(.{ .fd = b[1] }, true);
+    try std.testing.expect(try peerAcks(&r0));
+    try ack(.{ .fd = a[1] }, false);
+    try ack(.{ .fd = b[1] }, true);
+    try std.testing.expect(!try peerAcks(&r0));
+    // both answers were read: the next ones are the next primitive's
+    try ack(.{ .fd = a[1] }, true);
+    try ack(.{ .fd = b[1] }, true);
+    try std.testing.expect(try peerAcks(&r0));
+}
+
+test "a follower refuses a recalled half it cannot hold (injected fault, duplicate id) and keeps nothing of it" {
+    const gpa = std.testing.allocator;
+    var m: Model = undefined;
+    var kept: std.AutoHashMapUnmanaged(u64, cuda.DeviceBuffer) = .empty;
+    defer kept.deinit(gpa);
+    var staged: std.AutoHashMapUnmanaged(u64, []u8) = .empty;
+    defer staged.deinit(gpa);
+    try std.testing.expectError(error.InjectedFault, loadHalf(gpa, &m, &kept, &staged, 7, 1, 2048, "/nonexistent", .load));
+    try std.testing.expectEqual(@as(u32, 0), kept.count() + staged.count());
+    try kept.put(gpa, 7, .{ .d = undefined, .ptr = 0, .len = 0 });
+    try std.testing.expectError(error.DuplicateSnapshot, loadHalf(gpa, &m, &kept, &staged, 7, 1, 2048, "/nonexistent", .none));
+    try std.testing.expectEqual(@as(u32, 0), staged.count());
+}
+
+test "a follower's restore of a state it holds no part of is refused, and its staged rows go" {
+    const gpa = std.testing.allocator;
+    var m: Model = undefined;
+    var kept: std.AutoHashMapUnmanaged(u64, cuda.DeviceBuffer) = .empty;
+    defer kept.deinit(gpa);
+    var staged: std.AutoHashMapUnmanaged(u64, []u8) = .empty;
+    defer staged.deinit(gpa);
+    // unknown id
+    try std.testing.expectError(error.UnknownSnapshot, restoreHalf(gpa, &m, &kept, &staged, 3, 0, 0, 0, 2048, .none));
+    // staged rows of an id with no device part of its own: refused, rows freed (testing.allocator checks the leak)
+    try staged.put(gpa, 4, try gpa.alloc(u8, 16));
+    try std.testing.expectError(error.UnknownSnapshot, restoreHalf(gpa, &m, &kept, &staged, 4, 0, 0, 4096, 2048, .none));
+    try std.testing.expectEqual(@as(u32, 0), staged.count());
+    // an injected restore fault on a recalled state: refused, rows freed, its part stays kept until snap_drop
+    try kept.put(gpa, 5, .{ .d = undefined, .ptr = 1, .len = 0 });
+    try staged.put(gpa, 5, try gpa.alloc(u8, 16));
+    try std.testing.expectError(error.InjectedFault, restoreHalf(gpa, &m, &kept, &staged, 5, 0, 0, 4096, 2048, .restore));
+    try std.testing.expectEqual(@as(u32, 0), staged.count());
+    try std.testing.expect(kept.contains(5));
+}

```

## Item 1 GPU stage (results/p24ack_stage_20261220_2025)
```
2026-12-20 20:25:58 === p24-ack stage start; live 3a2389a5/b510cad7; tf d420189a99 ===
QUIET 30s at 20:26:27
2026-12-20 20:26:27 native build skipped (SKIP_BUILD=1, built from d420189a99)
2026-12-20 20:26:28 built rank0 a044c5b4 rank1 1693ce9e
2026-12-20 20:27:27 [base1] live md5 a044c5b4/1693ce9e (expect a044c5b4/1693ce9e); rank0 restarts 0, rank1 0
2026-12-20 20:27:37 repro 1 rc=0 (GREEN)
2026-12-20 20:28:38 [base2] live md5 a044c5b4/1693ce9e (expect a044c5b4/1693ce9e); rank0 restarts 0, rank1 0
2026-12-20 20:28:49 repro 2 rc=0 (GREEN)
2026-12-20 20:29:47 [base3] live md5 a044c5b4/1693ce9e (expect a044c5b4/1693ce9e); rank0 restarts 0, rank1 0
2026-12-20 20:29:58 repro 3 rc=0 (GREEN)
2026-12-20 20:30:56 [fault_load] live md5 a044c5b4/1693ce9e (expect a044c5b4/1693ce9e); rank0 restarts 0, rank1 0
1
2026-12-20 20:31:18 [fault_load] repro rc=0 (GREEN)
2026-12-20 20:31:18 [fault_load] rank1 refused:       1 follow_refused": "InjectedFault" ; rank0: 1 fail-closed lines, 1 recalls
2026-12-20 20:31:19 [fault_load] health 1, answers correct 1, restarts rank0 0 rank1 0
2026-12-20 20:32:18 [fault_restore] live md5 a044c5b4/1693ce9e (expect a044c5b4/1693ce9e); rank0 restarts 0, rank1 0
1
2026-12-20 20:32:39 [fault_restore] repro rc=0 (GREEN)
2026-12-20 20:32:39 [fault_restore] rank1 refused:       1 follow_refused": "InjectedFault" ; rank0: 1 fail-closed lines, 1 recalls
2026-12-20 20:32:40 [fault_restore] health 1, answers correct 1, restarts rank0 0 rank1 0
2026-12-20 20:33:41 [main] live md5 a044c5b4/1693ce9e (expect a044c5b4/1693ce9e); rank0 restarts 0, rank1 0
2026-12-20 20:58:29 [main] scenario rc=0 ([20:58:29 + 21.8m] run_done {"elapsed_min": 21.8, "abort": []})
2026-12-20 20:59:31 [main] {"abort": [], "main_valid": [298, 341], "s4_dsml": [0, 33], "n1_min": 3.229, "n1_lt30_s": 0, "swap_growth": -0.001, "learned": 127, "recalled": 23, "fail_closed": 0, "rank1_refused": 0, "crash": 0}; restarts rank0 0 rank1 0
2026-12-20 20:59:31 PASS: p24-ack stays serving (a044c5b4/1693ce9e)
2026-12-20 20:59:31 timer started; live md5 a044c5b4/1693ce9e
2026-12-20 20:59:31 === runner exit ===
Triggered job: p24-ack 階段驗證結論 (62254e8989ae)
  Next run: 2026-12-20T21:35:29.414397+08:00
  Ran now: succeeded.

```
main_check: {"abort": [], "main_valid": [298, 341], "s4_dsml": [0, 33], "n1_min": 3.229, "n1_lt30_s": 0, "swap_growth": -0.001, "learned": 127, "recalled": 23, "fail_closed": 0, "rank1_refused": 0, "crash": 0}
MAIN_OK

Note: the first stage run (p24ack_stage_20261220_2020) stopped on a test precondition (repro run twice without restart -> no disk recall, exit 2) and auto-restored p23; runner fixed to restart before each repro.

## Item 2 attribution (results/recall_attrib_20261220_2112), repro x5 per arm, restart before each
```
2026-12-20 21:12:08 === recall attribution start; N=5; live a044c5b4/1693ce9e ===
QUIET 30s at 21:12:36
2026-12-20 21:12:57 serving stopped for builds; n1 116.30 GiB
2026-12-20 21:14:25 build p24-ack-p20 -> out.p24p20 rc=0 (88.06 s 3184828 KB) md5 89ff5a78
2026-12-20 21:15:51 build p24-ablate -> out.p24ablate rc=0 (84.82 s 3221372 KB) md5 9d66561e
2026-12-20 21:17:02 [p20 1] live f0bf180b/19b96878 rc=1 RED
2026-12-20 21:18:13 [p20 2] live f0bf180b/19b96878 rc=1 RED
2026-12-20 21:19:22 [p20 3] live f0bf180b/19b96878 rc=1 RED
2026-12-20 21:20:32 [p20 4] live f0bf180b/19b96878 rc=1 RED
2026-12-20 21:21:41 [p20 5] live f0bf180b/19b96878 rc=1 RED
2026-12-20 21:22:51 [p20fix 1] live 89ff5a78/ef3f22e4 rc=0 GREEN
2026-12-20 21:24:00 [p20fix 2] live 89ff5a78/ef3f22e4 rc=0 GREEN
2026-12-20 21:25:09 [p20fix 3] live 89ff5a78/ef3f22e4 rc=0 GREEN
2026-12-20 21:26:19 [p20fix 4] live 89ff5a78/ef3f22e4 rc=0 GREEN
2026-12-20 21:27:28 [p20fix 5] live 89ff5a78/ef3f22e4 rc=0 GREEN
2026-12-20 21:28:37 [base0 1] live 9d66561e/6180e0b8 rc=1 RED
2026-12-20 21:29:46 [base0 2] live 9d66561e/6180e0b8 rc=1 RED
2026-12-20 21:30:54 [base0 3] live 9d66561e/6180e0b8 rc=1 RED
2026-12-20 21:32:03 [base0 4] live 9d66561e/6180e0b8 rc=1 RED
2026-12-20 21:33:15 [base0 5] live 9d66561e/6180e0b8 rc=1 RED
2026-12-20 21:34:24 [nostate 1] live 9d66561e/6180e0b8 rc=0 GREEN
2026-12-20 21:35:32 [nostate 2] live 9d66561e/6180e0b8 rc=0 GREEN
2026-12-20 21:36:41 [nostate 3] live 9d66561e/6180e0b8 rc=0 GREEN
2026-12-20 21:37:50 [nostate 4] live 9d66561e/6180e0b8 rc=0 GREEN
2026-12-20 21:38:58 [nostate 5] live 9d66561e/6180e0b8 rc=0 GREEN
2026-12-20 21:40:06 [p24 1] live a044c5b4/1693ce9e rc=0 GREEN
2026-12-20 21:41:15 [p24 2] live a044c5b4/1693ce9e rc=0 GREEN
2026-12-20 21:42:24 [p24 3] live a044c5b4/1693ce9e rc=0 GREEN
2026-12-20 21:43:33 [p24 4] live a044c5b4/1693ce9e rc=0 GREEN
2026-12-20 21:44:42 [p24 5] live a044c5b4/1693ce9e rc=0 GREEN
2026-12-20 21:44:42 p20 {'RED': 5};p20fix {'GREEN': 5};base0 {'RED': 5};nostate {'GREEN': 5};p24 {'GREEN': 5};ATTRIB_OK;
2026-12-20 21:44:42 restore p24
2026-12-20 21:45:40 final live md5 a044c5b4/1693ce9e (expect a044c5b4/1693ce9e)
2026-12-20 21:45:40 === runner exit ===
Triggered job: 719c3e584259 (719c3e584259)
  Ran now: failed.

```
Every RED: A's warm answer became B's 434 (shared_22000). base0 = TF_DS_RECALL_ABLATE=base0 (rank0 placement undone, both ranks import at base 0). nostate = rank1 skips restoring its own state part of a recalled state (as before 5ac7943105). p20 = unmodified production p20 (no x3gm); p20fix = p20 + the 4 commits.

## Item 3 contamination fingerprint gate (results/fp_gate_20261220_2149)
S8 scenario: each request asks the default cap of class k in its own corpus (truth computed from the corpus); ~70% from 9 shared corpora (warm hits, disk recalls), 30% fresh (cold). 20 min each, same seed.
```
2026-12-20 21:49:25 === fp gate start; live a044c5b4/1693ce9e ===
QUIET 30s at 21:49:54
2026-12-20 21:50:53 [ctl_base0] live 9d66561e/6180e0b8
2026-12-20 22:14:25 [ctl_base0] scenario rc=0 ([22:14:25 + 21.5m] run_done {"elapsed_min": 21.5, "abort": []})
2026-12-20 22:14:25 [ctl_base0] {'s8_n': 32, 's8_fail': 2, 'by': {'cold|cold|ok': 6, 'warm|cold|ok': 9, 'warm|warm|ok': 15, 'warm|warm|FAIL': 2}, 's4_dsml': [0, 24], 'recalled': 12, 'learned': 115, 'abort': []}
QUIET 30s at 22:14:53
2026-12-20 22:15:53 [p24] live a044c5b4/1693ce9e
2026-12-20 22:39:38 [p24] scenario rc=0 ([22:39:38 + 21.7m] run_done {"elapsed_min": 21.7, "abort": []})
2026-12-20 22:39:38 [p24] {'s8_n': 31, 's8_fail': 0, 'by': {'cold|cold|ok': 6, 'warm|warm|ok': 25}, 's4_dsml': [0, 29], 'recalled': 28, 'learned': 116, 'abort': []}
2026-12-20 22:39:38 verdict: GATE_VALID;P24_CLEAN;
2026-12-20 22:39:38 restore p24
2026-12-20 22:40:36 final live md5 a044c5b4/1693ce9e (expect a044c5b4/1693ce9e)
2026-12-20 22:40:36 === runner exit ===
Triggered job: 第 3 項：指紋污染閘門結論 (f47353ef6839)
  Next run: 2026-12-20T23:04:22.066741+08:00
  Ran now: succeeded.

```
ctl_base0 fails: [{"tag": "warm", "fp_name": "fp_20261221_2000_1", "fp_k": 6, "fp_truth": "452", "fp_got": "20261221", "fp_cached": 2048, "t_end": 960.6}, {"tag": "warm", "fp_name": "fp_20261221_2000_1", "fp_k": 4, "fp_truth": "15", "fp_got": "290", "fp_cached": 2048, "t_end": 1082.9}]
M4 no-tools DSML rows (2 per full run on p22/p23/p24): tool_choice none, cached 0, prompt 60 tokens, system prompt says use tools while no tools are sent -> model writes DSML itself; not cache related.

## Item 4 two-node memory ABBA p22/p24/p24/p22 (results/abba_mem2_p22_p24_20261220_2155)
```
r1_p22 {"kind": "p22", "n1": {"min": 2.911, "p1": 3.123, "median": 3.614, "swap_growth": 0.006}, "n2": {"min": 4.746, "p1": 4.808, "median": 5.327, "swap_growth": 0.0}, "lanes_anon": [0.969, 2.083, 2.101], "rank0_anon": [1.774, 2.845], "vm_n1": {"pswpout": 7935, "pgscan_direct": 66202, "allocstall_normal": 0}, "main_valid": [302, 353], "s4_dsml": [4, 33], "abort": [], "learned": 112, "recalled": 21, "held": {"n": 0, "kept": [], "staged": [], "kept_mib_last": null, "staged_mib_max": null}}
r2_p24 {"kind": "p24", "n1": {"min": 3.305, "p1": 3.375, "median": 3.6, "swap_growth": 0.0}, "n2": {"min": 4.879, "p1": 4.926, "median": 5.325, "swap_growth": 0.0}, "lanes_anon": [0.969, 1.859, 1.947], "rank0_anon": [1.773, 2.843], "vm_n1": {"pswpout": 9, "pgscan_direct": 22758, "allocstall_normal": 0}, "main_valid": [347, 398], "s4_dsml": [0, 29], "abort": [], "learned": 113, "recalled": 21, "held": {"n": 2, "kept": [48, 85], "staged": [0, 0], "kept_mib_last": 541, "staged_mib_max": 0, "vs_rank0": [[1797780263, 48, 49], [1797780640, 85, 89], [1797782015, 46, 48], [1797782175, 56, 58], [1797782344, 61, 64], [1797782483, 64, 68]], "leak_suspect": false}}
r3_p24 {"kind": "p24", "n1": {"min": 3.404, "p1": 3.447, "median": 3.605, "swap_growth": -0.002}, "n2": {"min": 4.78, "p1": 4.802, "median": 5.174, "swap_growth": 0.0}, "lanes_anon": [0.969, 2.061, 2.098], "rank0_anon": [1.77, 2.855], "vm_n1": {"pswpout": 1, "pgscan_direct": 29172, "allocstall_normal": 1}, "main_valid": [298, 344], "s4_dsml": [0, 31], "abort": [], "learned": 115, "recalled": 23, "held": {"n": 4, "kept": [46, 56, 61, 64], "staged": [0, 0, 0, 0], "kept_mib_last": 408, "staged_mib_max": 0, "vs_rank0": [[1797782015, 46, 48], [1797782175, 56, 58], [1797782344, 61, 64], [1797782483, 64, 68]], "leak_suspect": false}}
r4_p22 {"kind": "p22", "n1": {"min": 3.288, "p1": 3.343, "median": 3.709, "swap_growth": 0.0}, "n2": {"min": 4.852, "p1": 4.879, "median": 5.303, "swap_growth": 0.0}, "lanes_anon": [0.969, 2.007, 2.082], "rank0_anon": [1.768, 2.866], "vm_n1": {"pswpout": 0, "pgscan_direct": 46074, "allocstall_normal": 0}, "main_valid": [291, 329], "s4_dsml": [1, 29], "abort": [], "learned": 107, "recalled": 21, "held": {"n": 0, "kept": [], "staged": [], "kept_mib_last": null, "staged_mib_max": null}}
VERDICT n1 NO_BINARY_EFFECT effect min -0.255 GiB, median +0.059 GiB (p22 - p24); A/A spread of min 0.377 GiB
VERDICT n2 NO_BINARY_EFFECT effect min -0.030 GiB, median +0.065 GiB (p22 - p24); A/A spread of min 0.106 GiB
LEAK_OK

```
Leak rule changed after the run from an absolute count (>64 states flagged a normal 85) to a scale-invariant rule (rank1 kept count <= rank0 prompt-cache state count at the same moment +1, staged 0); first verdict kept as verdict_v1_absolute_leak_rule.log (it said LEAK_SUSPECT). Earlier p22/p23 ABBA re-read with this rule: COSTS_MEMORY n1 0.117/0.062, n2 0.215/0.153 GiB (min/median) — not reproduced here.

## Item 5 P0 vs restore time (results/p0_restore_20261221_0112, log-only build 694a2c416a)
```
2026-12-21 01:12:57 === P0 / restore time start; live a044c5b4/1693ce9e; tf 694a2c416a ===
QUIET 30s at 01:13:26
2026-12-21 01:14:16 serving stopped for the native build
2026-12-21 01:15:36 native build rc=0 (80.25 s 3226424 KB)
2026-12-21 01:16:34 live 16a8c79b/d1564bf1 (expect 16a8c79b/d1564bf1)
2026-12-21 01:41:51 scenario rc=0 ([01:41:51 + 22.3m] run_done {"elapsed_min": 22.3, "abort": []})
2026-12-21 01:42:21 restore times: {"in place": {"rank0_us": {"n": 62, "p50": 143, "p90": 154, "max": 178}, "follower_wait_us": {"n": 62, "p50": 1137, "p90": 2921, "max": 4666}, "tokens_max": 155648}, "copied": {"rank0_us": {"n": 14, "p50": 286, "p90": 368, "max": 370}, "follower_wait_us": {"n": 14, "p50": 1235, "p90": 2620, "max": 2731}, "tokens_max": 155648}, "recalled": {"rank0_us": {"n": 19, "p50": 1111, "p90": 1681, "max": 6052}, "follower_wait_us": {"n": 19, "p50": 12, "p90": 19, "max": 2484}, "tokens_max": 61440}}
2026-12-21 01:42:22 P0: {"arm": "r1_p24rt", "recalls": 19, "p0_all": {"n": 22, "p50": 0.22, "p90": 4.67}, "p0_near_recall": {"n": 2, "p50": 3.43, "p90": 4.83}, "p0_no_recall": {"n": 20, "p50": 0.21, "p90": 4.67}}
2026-12-21 01:42:22 verdict: recalled restores {'n': 19, 'p50': 12, 'p90': 19, 'max': 2484} ; P0 near {'n': 2, 'p50': 3.43, 'p90': 4.83} vs no-recall {'n': 20, 'p50': 0.21, 'p90': 4.67};P0_OK;
2026-12-21 01:42:22 restore served p24
2026-12-21 01:43:20 final live md5 a044c5b4/1693ce9e (expect a044c5b4/1693ce9e)
2026-12-21 01:43:20 === runner exit ===
Triggered job: 第 5 項：P0 延遲與 restore 耗時結論 (3fcf8f9ece03)
  Next run: 2026-12-21T01:57:54.219924+08:00
  Ran now: succeeded.

```

## Clean 1 h full regression on p24-ack (results/p24ack_fullreg_20261221_0150; restart 01:44, 5 min idle, S8 on)
Cron verdict:
## Response

☑️ **條件通過**：記憶體只差一點；decode gate 只有 C2 一個層級低於門檻，依規則標「需同時段對照重測」。其餘硬性門檻全部達標。

p24-ack（rank0 a044c5b4 / rank1 1693ce9e）在 01:44 重啟雙機，01:50:34 開跑，02:54:21 跑完（`=== done`）。`events.jsonl` 沒有 ABORT。

- **S8 指紋**：共 58 筆，warm 43、cold 15，失敗 0。其中 34 筆 cached>0。p23 與 p22 沒有 S8，無法對照。
- **S4**：n=59，DSML 0 筆（p23 0/62，p22 18/67）。valid 37/59，沒過的都是推理用完 384 tokens 被截斷。不帶工具的 DSML 共 3 筆，都在 M4/M4b，與 p22 的 3、p23 的 2 同一水準。
- **30 題**：28/30，錯題就是 math_1_mod 和 mmlu_6_calc_circuit，與 p23、p22 相同。
- **錯誤計數**：引擎 5xx/截斷 0、帶工具 DSML 0、工具參數錯 0；S1 工具 101/101。
- **P0 探針**：41/41 全過。p50 0.833s（p23 1.352、p22 1.153），p95 9.50s（p23 9.78、p22 5.45），max 16.75s。burst2 有 1 筆 P0 回 429；p23、p22 都是 0。
- **needle**：252K 找到，TTFT 155.2s（p23 157.0、p22 172.3）。
- **revisit**：30K 20.3s、50K 16.3s，比 p23 的 13.6 / 10.4 慢。
- **主負載**：valid 479/503，429 1 筆，完成 558。p23 是 578/598、429 7 筆、完成 669；p22 是 581/620、429 1 筆、完成 689。完成數比 p23 少 17%，原因還沒查出來。開跑時 Imprint 有 4533 states，p23 是 4003，可能有快取狀態干擾，加上這次時脈偏低。
- **decode gate rc=1**：只有 C2 未達，109.92 < 門檻 111.36。
  - C2 每 rep：116.2 / 109.5 / 109.9（p23 111.3 / 112.8 / 117.1；p22 118.9 / 116.9 / 122.3）
  - C4：142.0 / 144.7 / 147.0，中位 144.69，達標
  - C8：154.7 / 156.5 / 153.2，中位 154.68，達標
  - greedy 中位 88.61（p23 87.56），MTP 0.737；外部流量 0
- **Node1 記憶體**：最低 2.896 GiB，中位 3.535，低於 3.0 共 2 秒，沒有低於 2.8，swap 只多 2.9 MiB。
  - 低點落在 02:39:00 的 1 秒內：rank0 RssAnon 同時多了 0.15 GiB，rank0 log 同一秒寫入 Imprint 202,752 tokens（learned to disk），屬於已知的寫入瞬間低點。
  - p23：最低 3.006 / 中位 3.388 / swap +36 MiB。
- **Node2 記憶體**：最低 4.038，中位 4.558，低於 3.0 共 0 秒，swap +0。
- **時脈 ≥2350 MHz**：clk csv 兩節點都是 73.7%；負載期間 64.2%，p50 2372 MHz，最高溫 78°C。p23 是 93.9%，p22 68.0%。這項不在判定條件裡，但比 p23 明顯低。
- **crash / 重啟 / OOM**：rank0、rank1 crash 0；RestartCount 兩邊都是 0，自重啟後沒變；兩節點 OOM 0。

下一步：送 Opus 5.5 + Astra 雙審查（含第 1–5 項證據），並附上 C2 同時段對照重測（`--reps 2`，p24 與 p23 對照）、主負載完成數 −17% 與時脈 64% 的歸因。

```
2026-12-21 01:50:34 === p24-ack full regression start; model DeepSeek-V4.1-Flash-1214-TF; live md5 a044c5b4 (expect a044c5b4); X3GM env rank0=1 rank1=1; imprint-1214 states 4533; n1 5.31 GiB, n2 6.73 GiB, swap n1 1.20 GiB, swap n2 0.85 GiB; rank0 0 rank1 0 ===
2026-12-21 02:40:17 scenario rc=0 ([02:40:16 + 49.7m] run_done {"elapsed_min": 49.7, "abort": []}); n1 3.25 GiB, n2 4.14 GiB, swap n1 1.20 GiB, swap n2 0.85 GiB
2026-12-21 02:40:17 summary rc=0
2026-12-21 02:44:18 decode gate rc=1 ({"verdict": "fail", "sweep_prompts_clean": 9, "sweep_greedy_tps": 88.61, "sweep_mtp_accept": 0.7373, "sweep_greedy_min": 81.56, "sweep_greedy_max": 96.84, "c2_agg": 109.92, "c2_streams_ok": true, "c4_agg": 144.69, "c4_streams_ok": true, "c8_agg": 154.68, "c8_streams_ok": true, "checks": {"sweep_gree)
2026-12-21 02:54:19 idle tail end: n1 3.28 GiB, n2 4.20 GiB, swap n1 1.20 GiB, swap n2 0.85 GiB
2026-12-21 02:54:20 crash lines since start: rank0 0 rank1 0; rank0 0 rank1 0; OOM kills n1 0 n2 0
2026-12-21 02:54:21 === done; p24-ack left serving ===
2026-12-21 02:54:21 === runner exit ===
Triggered job: p24-ack 乾淨完整回歸結論 (c39621929165)
  Next run: 2026-12-21T03:24:11.550341+08:00
  Ran now: succeeded.

```
## scenario_summary.log
```
{
 "run": "/home/joseyarashio/dgx-spark-tp2-recipes/benchmarks/results/p24ack_fullreg_20261221_0150/scenario",
 "scenarios": {
  "BURST": {
   "n": 36,
   "status": {
    "429": 23,
    "200": 13
   },
   "valid": 13,
   "finish": {
    "null": 23,
    "stop": 13
   },
   "ttft_p50": 5.607,
   "ttft_p95": 27.491,
   "wall_p50": 0.01,
   "wall_p95": 25.39,
   "cancelled": {}
  },
  "CANCEL100K": {
   "n": 2,
   "status": {
    "200": 2
   },
   "valid": 0,
   "finish": {
    "null": 2
   },
   "ttft_p50": null,
   "ttft_p95": null,
   "wall_p50": 25.138,
   "wall_p95": 25.138,
   "cancelled": {
    "prefill": 2
   }
  },
  "CUTIN": {
   "n": 2,
   "status": {
    "200": 2
   },
   "valid": 0,
   "finish": {
    "length": 2
   },
   "ttft_p50": 0.664,
   "ttft_p95": 0.664,
   "wall_p50": 0.773,
   "wall_p95": 0.773,
   "cancelled": {}
  },
  "M1": {
   "n": 20,
   "status": {
    "200": 17,
    "400": 3
   },
   "valid": 0,
   "finish": {
    "stop": 17,
    "null": 3
   },
   "ttft_p50": 0.307,
   "ttft_p95": 1.093,
   "wall_p50": 3.18,
   "wall_p95": 4.35,
   "cancelled": {}
  },
  "M2": {
   "n": 28,
   "status": {
    "200": 28
   },
   "valid": 0,
   "finish": {
    "stop": 23,
    "length": 5
   },
   "ttft_p50": 0.626,
   "ttft_p95": 4.694,
   "wall_p50": 51.868,
   "wall_p95": 129.392,
   "cancelled": {}
  },
  "M2v": {
   "n": 2,
   "status": {
    "200": 2
   },
   "valid": 0,
   "finish": {
    "stop": 2
   },
   "ttft_p50": 0.42,
   "ttft_p95": 0.42,
   "wall_p50": 0.743,
   "wall_p95": 0.743,
   "cancelled": {}
  },
  "M3": {
   "n": 13,
   "status": {
    "200": 12,
    "400": 1
   },
   "valid": 0,
   "finish": {
    "stop": 12,
    "null": 1
   },
   "ttft_p50": 0.1,
   "ttft_p95": 0.179,
   "wall_p50": 0.135,
   "wall_p95": 0.442,
   "cancelled": {}
  },
  "M4": {
   "n": 8,
   "status": {
    "200": 8
   },
   "valid": 6,
   "finish": {
    "tool_calls": 6,
    "stop": 2
   },
   "ttft_p50": 9.376,
   "ttft_p95": 24.314,
   "wall_p50": 10.237,
   "wall_p95": 29.034,
   "cancelled": {}
  },
  "M4b": {
   "n": 4,
   "status": {
    "200": 4
   },
   "valid": 3,
   "finish": {
    "tool_calls": 2,
    "stop": 2
   },
   "ttft_p50": 30.718,
   "ttft_p95": 34.272,
   "wall_p50": 35.696,
   "wall_p95": 36.239,
   "cancelled": {}
  },
  "M5": {
   "n": 10,
   "status": {
    "200": 10
   },
   "valid": 10,
   "finish": {
    "tool_calls": 9,
    "stop": 1
   },
   "ttft_p50": 7.529,
   "ttft_p95": 25.139,
   "wall_p50": 19.322,
   "wall_p95": 56.742,
   "cancelled": {}
  },
  "NEEDLE": {
   "n": 1,
   "status": {
    "200": 1
   },
   "valid": 1,
   "finish": {
    "stop": 1
   },
   "ttft_p50": 155.201,
   "ttft_p95": 155.201,
   "wall_p50": 155.388,
   "wall_p95": 155.388,
   "cancelled": {}
  },
  "P0": {
   "n": 41,
   "status": {
    "200": 41
   },
   "valid": 41,
   "finish": {
    "stop": 41
   },
   "ttft_p50": 0.833,
   "ttft_p95": 9.504,
   "wall_p50": 1.2,
   "wall_p95": 11.501,
   "cancelled": {}
  },
  "S1": {
   "n": 91,
   "status": {
    "200": 91
   },
   "valid": 90,
   "finish": {
    "tool_calls": 88,
    "stop": 2,
    "length": 1
   },
   "ttft_p50": 10.122,
   "ttft_p95": 28.506,
   "wall_p50": 46.055,
   "wall_p95": 143.349,
   "cancelled": {}
  },
  "S2": {
   "n": 86,
   "status": {
    "200": 86
   },
   "valid": 86,
   "finish": {
    "tool_calls": 86
   },
   "ttft_p50": 2.538,
   "ttft_p95": 6.643,
   "wall_p50": 8.213,
   "wall_p95": 18.521,
   "cancelled": {}
  },
  "S3a": {
   "n": 181,
   "status": {
    "200": 181
   },
   "valid": 181,
   "finish": {
    "stop": 181
   },
   "ttft_p50": 1.137,
   "ttft_p95": 5.035,
   "wall_p50": 2.251,
   "wall_p95": 9.626,
   "cancelled": {}
  },
  "S3b": {
   "n": 33,
   "status": {
    "200": 32,
    "429": 1
   },
   "valid": 32,
   "finish": {
    "tool_calls": 32,
    "null": 1
   },
   "ttft_p50": 1.9,
   "ttft_p95": 6.116,
   "wall_p50": 9.082,
   "wall_p95": 21.445,
   "cancelled": {}
  },
  "S4": {
   "n": 59,
   "status": {
    "200": 59
   },
   "valid": 37,
   "finish": {
    "length": 59
   },
   "ttft_p50": 5.818,
   "ttft_p95": 44.287,
   "wall_p50": 52.72,
   "wall_p95": 101.798,
   "cancelled": {}
  },
  "S5": {
   "n": 48,
   "status": {
    "200": 48
   },
   "valid": 48,
   "finish": {
    "stop": 48
   },
   "ttft_p50": 2.426,
   "ttft_p95": 19.823,
   "wall_p50": 4.48,
   "wall_p95": 22.49,
   "cancelled": {}
  },
  "S6": {
   "n": 6,
   "status": {
    "200": 6
   },
   "valid": 5,
   "finish": {
    "stop": 4,
    "length": 2
   },
   "ttft_p50": 2.325,
   "ttft_p95": 8.707,
   "wall_p50": 293.391,
   "wall_p95": 652.223,
   "cancelled": {}
  },
  "S7": {
   "n": 54,
   "status": {
    "200": 54
   },
   "valid": 0,
   "finish": {
    "null": 54
   },
   "ttft_p50": 0.961,
   "ttft_p95": 4.791,
   "wall_p50": 8.087,
   "wall_p95": 49.884,
   "cancelled": {
    "thinking": 14,
    "content": 9,
    "prefill": 18,
    "tool_args": 13
   }
  },
  "S8": {
   "n": 58,
   "status": {
    "200": 58
   },
   "valid": 58,
   "finish": {
    "stop": 58
   },
   "ttft_p50": null,
   "ttft_p95": null,
   "wall_p50": 3.368,
   "wall_p95": 33.403,
   "cancelled": {}
  },
  "pre_cancel_100k": {
   "n": 1,
   "status": {
    "200": 1
   },
   "valid": 0,
   "finish": {
    "null": 1
   },
   "ttft_p50": null,
   "ttft_p95": null,
   "wall_p50": 25.123,
   "wall_p95": 25.123,
   "cancelled": {
    "prefill": 1
   }
  },
  "pre_cancel_32k": {
   "n": 1,
   "status": {
    "200": 1
   },
   "valid": 0,
   "finish": {
    "null": 1
   },
   "ttft_p50": null,
   "ttft_p95": null,
   "wall_p50": 15.135,
   "wall_p95": 15.135,
   "cancelled": {
    "prefill": 1
   }
  },
  "pre_xhigh": {
   "n": 1,
   "status": {
    "200": 1
   },
   "valid": 0,
   "finish": {
    "stop": 1
   },
   "ttft_p50": 0.196,
   "ttft_p95": 0.196,
   "wall_p50": 0.367,
   "wall_p95": 0.367,
   "cancelled": {}
  }
 },
 "gates": {
  "main_valid_delivery_excl_429": "479/503",
  "main_429": {
   "n": 1,
   "wall": [
    25.0
   ]
  },
  "engine_failures(5xx or truncated 200)": [],
  "dsml_leak_with_tools_active": [],
  "tool_args_unparsable": 0,
  "bad_log_lines": [],
  "abort": [],
  "preflight_done": [
   {
    "int_effort_400": true,
    "xhigh_200": true,
    "xhigh_engine": {
     "prompt": 40,
     "cached": 0,
     "thinking": true,
     "effort": "xhigh",
     "tokens": 15,
     "finish": "stop"
    },
    "over_context_4xx": true,
    "over_context_status": 400,
    "malformed_json_4xx": true,
    "malformed_json_status": 400,
    "cancel_32k_release_s": 11.31,
    "cancel_32k_cancelled": "prefill",
    "cancel_100k_release_s": 6.05,
    "cancel_100k_cancelled": "prefill",
    "bad_lines": 0,
    "t": 49.2
   }
  ],
  "M1_done": [
   {
    "ok": 20,
    "n": 20,
    "fails": [],
    "t": 361.9
   }
  ],
  "M3_done": [
   {
    "ok": 13,
    "n": 13,
    "fails": [],
    "t": 365.5
   }
  ],
  "M6_done": [
   {
    "rc": 0,
    "summary": "mock loop fallback: 7/7 pass",
    "t": 370.6
   }
  ],
  "burst1_done": [
   {
    "status_by_prio": {
     "p2:200": 3,
     "p2:429": 13,
     "p0:200": 2
    },
    "reject_wall_s": [
     0.005,
     0.006,
     0.007,
     0.007,
     0.007,
     0.008,
     0.008,
     0.009,
     0.009,
     0.014,
     15.01,
     18.008,
     21.008
    ],
    "p0_rejected": 0,
    "t": 942.9
   }
  ],
  "burst2_done": [
   {
    "status_by_prio": {
     "p0:200": 5,
     "p0:429": 1,
     "p1:429": 3,
     "p1:200": 3,
     "p2:429": 6
    },
    "reject_wall_s": [
     0.004,
     0.005,
     0.005,
     0.005,
     0.006,
     0.006,
     0.007,
     0.008,
     0.01,
     0.012
    ],
    "p0_rejected": 1,
    "t": 2239.3
   }
  ],
  "needle_done": [
   {
    "found": true,
    "ttft": 155.201,
    "prompt_tokens": 252338,
    "min_n1_mem": 3.4730491638183594,
    "min_n2_mem": 4.549964904785156,
    "t": 1368.3
   }
  ],
  "cancel100k_done": [
   {
    "after": 20.0,
    "cancelled": "prefill",
    "status": 200,
    "eng_conn_at_cancel": 7,
    "bad_lines": 0,
    "t": 1669.2
   },
   {
    "after": 40.0,
    "cancelled": "prefill",
    "status": 200,
    "eng_conn_at_cancel": 7,
    "bad_lines": 0,
    "t": 1884.4
   }
  ],
  "revisit_done": [
   {
    "session": "sess0_30k",
    "idle_s": 1191,
    "prompt": 50317,
    "cached": 36864,
    "ttft": 20.337,
    "disk_reads": [
     [
      2123.0,
      36864
     ]
    ],
    "t": 2180.8
   },
   {
    "session": "sess1_50k",
    "idle_s": 1618,
    "prompt": 71137,
    "cached": 61440,
    "ttft": 16.34,
    "disk_reads": [
     [
      2602.2,
      61440
     ],
     [
      2653.7,
      24576
     ]
    ],
    "t": 2669.8
   }
  ],
  "final_checks": [
   {
    "close_wait_8888_8889": 0,
    "probes": [
     0.099,
     0.084,
     0.086,
     0.084,
     0.088
    ],
    "cutin_short_ttft": 0.664,
    "n1_mem": 3.2037696838378906,
    "n1_swap": 1228.6953125,
    "n2_mem": 4.1923675537109375,
    "n2_swap": 867.85546875,
    "imprint_files": 4622,
    "t": 2981.4
   }
  ],
  "
```

## Decode gate same-session ABAB p24/p23/p24/p23 (results/decode_abab_p24_p23_20261221_0710)
```
r1_p24 {'c2_agg': 113.25, 'c4_agg': 147.04, 'c8_agg': 156.26, 'sweep_greedy_tps': 89.39, 'c2_need': 111.359}
r2_p23 {'c2_agg': 115.74, 'c4_agg': 145.02, 'c8_agg': 157.73, 'sweep_greedy_tps': 89.14, 'c2_need': 111.359}
r3_p24 {'c2_agg': 118.76, 'c4_agg': 147.69, 'c8_agg': 157.0, 'sweep_greedy_tps': 88.85, 'c2_need': 111.359}
r4_p23 {'c2_agg': 116.94, 'c4_agg': 145.48, 'c8_agg': 156.83, 'sweep_greedy_tps': 89.18, 'c2_need': 111.359}
c2_agg: p24 [113.25, 118.76] p23 [115.74, 116.94] -> no binary order
c4_agg: p24 [147.04, 147.69] p23 [145.02, 145.48] -> no binary order
c8_agg: p24 [156.26, 157.0] p23 [157.73, 156.83] -> no binary order
sweep_greedy_tps: p24 [89.39, 88.85] p23 [89.14, 89.18] -> no binary order
VERDICT NO_BINARY_EFFECT

2026-12-21 07:10:14 === decode ABAB p24/p23 start; live a044c5b4/1693ce9e ===
QUIET 30s at 07:10:43
2026-12-21 07:11:42 [r1_p24] live a044c5b4/1693ce9e; cool 44/44 C
2026-12-21 07:15:37 [r1_p24] gate rc=0; "sweep_greedy_tps":  "c2_agg":  "c4_agg":  "c8_agg":  ; c2 reps 113.2/122.0/109.7/; n1 >=2350 MHz 100.0%
QUIET 30s at 07:16:06
2026-12-21 07:17:05 [r2_p23] live 3a2389a5/b510cad7; cool 49/50 C
2026-12-21 07:21:00 [r2_p23] gate rc=0; "sweep_greedy_tps":  "c2_agg":  "c4_agg":  "c8_agg":  ; c2 reps 116.3/115.7/114.8/; n1 >=2350 MHz 100.0%
QUIET 30s at 07:21:29
2026-12-21 07:22:27 [r3_p24] live a044c5b4/1693ce9e; cool 50/50 C
2026-12-21 07:26:22 [r3_p24] gate rc=0; "sweep_greedy_tps":  "c2_agg":  "c4_agg":  "c8_agg":  ; c2 reps 113.4/118.8/118.8/; n1 >=2350 MHz 70.1%
QUIET 30s at 07:26:51
2026-12-21 07:27:50 [r4_p23] live 3a2389a5/b510cad7; cool 49/50 C
2026-12-21 07:31:45 [r4_p23] gate rc=0; "sweep_greedy_tps":  "c2_agg":  "c4_agg":  "c8_agg":  ; c2 reps 116.9/117.9/114.6/; n1 >=2350 MHz 88.1%
2026-12-21 07:31:45 verdict: VERDICT NO_BINARY_EFFECT
2026-12-21 07:31:45 restore p24
2026-12-21 07:32:43 final live md5 a044c5b4/1693ce9e (expect a044c5b4/1693ce9e)
2026-12-21 07:32:43 === runner exit ===

```
Gate need C2 111.36 (baseline 117.22 single run). Full-regression C2 109.92 (reps 116.2/109.5/109.9) ran after 49.7 min of scenario with clocks >=2350 MHz 64% (p23 clean run 94%).
