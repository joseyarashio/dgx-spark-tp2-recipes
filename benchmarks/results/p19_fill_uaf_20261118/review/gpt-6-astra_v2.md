## 1. 代碼審查

**判定：對 dossier 所述的 UAF，修補方向正確；目前未見新增的直接 UAF，但尚不足以宣稱所有路徑都已完整驗證。**

### 所有權與時序

- 原問題是暫停中的 job 保留 `job.entry`，但 cache 可以在 cut-in 的 lookup／keeps 時淘汰並釋放該 entry。這個指標並未保護 entry 的生命週期。
- 新增位置在 `addStream` 返回且 `h.core.filling == &job.stream` 時，先執行 `job.reported()`，再設定 `h.filling = job`（`lane_host.zig:418`，diff 的 `@@ -413` 區段）。因此跨輪暫停前已不再保留 entry。
- 據提供的原始碼檢查，`reported()`（L88–95）先取得 entry，再清除 `job.entry`、`job.stream.reuse.saved`，最後呼叫 `store.resumed(...)`。後續由 `kept()`（L83）、`finish()`（L243）、`prefilled()`（L446）再呼叫時會直接返回，不會再次讀取該 entry，也不會重複計算 restore。

這裡的「drop entry」應理解為**放棄 job 持有的引用**，不是由 job 釋放 cache entry。

### 是否提早回報或重複回報

- dsv41 `fillOpen`（`lanes.zig` 約 L565）在開啟時讀取 `reuse.saved`，完成 `snapCopy` 並設定 `s.cached`。因此第一段返回時，回報「已 restore」有事實依據，不必等待完整 prefill。
- `.prefilled` 仍只由 `LaneHost.prefilled()`（L448）發送；`reported()` 不發送它。不能把這個修改描述為提早發出「prefill 完成」事件。
- **內部行為確實改變**：cache 的 restore／hit 記錄及引用清除時間提前。完整 `store.resumed(...)` 實作未提供，它是否另有排序或淘汰副作用屬 **unverified**；需讀取該實作才能排除間接排程影響。

### 後續讀取、無 cut-in、取消

- `prefillPart` 開啟後只讀取 `reuse.hook`、`reuse.marks`；marks 由 job 的 gpa 管理，在 finish 釋放，不依附 entry。這支持清除 `reuse.saved` 的安全性。
- **分段填充但沒有 cut-in**也會走新分支，不只是插隊時才走。預期差異只是較早記錄 restore；現有新增測試沒有獨立覆蓋「續算、分段、無 cut-in」。
- **中途取消**：新增測試在第三段取消，確認 `Reason.cancelled` 且有 eviction。但取消分支提早返回，沒有檢查 cached 值、hit 計數或事件次數；其覆蓋範圍比正常完成分支窄。
- `Fence` 測試在 p18 發生 L94 segfault、修補後通過，是直接對應錯誤的證據。不過 allocator 忽略 `mprotect` 回傳值，測試本身應確認保護頁設定成功，否則其「必定攔截 stale read」保證有缺口。
- `evicted >= 1` 只直接證明發生淘汰；來源 entry 必然被淘汰主要依靠測試預算配置及未修版故障結果，最好增加來源 identity 的斷言。

發佈前應檢查完整來源，而不只摘錄：

```sh
git show f84acc98f:zig/src/core/lane_host.zig
git grep -n -E 'job\.entry|reuse\.saved|fn resumed|fn fillOpen|fn prefillPart|held_wait_ns' f84acc98f -- zig/src
git diff bd1802772 f84acc98f -- zig/src
```

需確認 `addStream` 返回之前的 restore、keeps、錯誤處理及取消路徑，沒有在 `reported()` 前先釋放來源、再讀取來源的情形。這部分完整控制流程目前是 **unverified**。

## 2. 回歸判定審查

| 操作者判定 | 獨立審查 |
|---|---|
| 五類輸出一致 | **同意限定結論**：五組 hash 相同。不足以推論所有正常請求均不受影響。 |
| 實機 cut-in 三輪 PASS | **同意探針的已記錄結果**：續算、同次 reference 一致、短請求成功、無重啟。但 p18 也通過；腳本明言不保證 cache 滿載淘汰，因此不是實機 UAF 重現證明。不同 run 使用 nonce，不能跨 run 直接比較 A2 hash。 |
| 取消路徑實機通過 | **僅部分同意**：socket 已關閉且當時未見首 token；這不是引擎已釋放 job／lane 的直接證據。完整腳本尾端亦未提供。 |
| 30 題 28/30、同兩題錯誤 | **unverified**：只有操作者敘述與 `full_eval_done rc=0`，沒有逐題結果及比較檔。需完整 full_eval 輸出。固定「≥28」也不能代替單一 baseline 比較。 |
| Decode gate PASS | **同意檔案自身的 PASS，不同意其 baseline 說明**。gate 使用 88.1／117.32／143.43／157.06；文字使用 87.03／115.07／146.24／157.33。已違反單一 baseline 原則。9 題 hash 相同未列於提供的 gate log，屬 **unverified**。 |
| Scenario 全過、沒有退步 | **僅同意所列安全指標**：無 engine failure、DSML leak、不可解析參數、abort；P0 無拒絕。`601/624` 是本次有效交付，不是完整無退步證明。 |
| 19 筆無效都是 S4 length，非引擎問題 | **未證實**：S4 有 19 筆無效、59 筆 length，但摘要沒有逐筆交集。即使確實是 token 上限，也不能自動排除更容易耗盡 budget 的行為變化。需 scenario 逐請求結果及 validator。 |
| S1／S5／M1／M3／M6 通過 | **同意摘要所列範圍**；M6 是 `mock loop fallback: 7/7 pass`，不能擴張為其他實機路徑通過。 |
| 記憶體無退步 | **不同意數字與推論**：scenario 最低是 Node1 **3.28 GiB**、Node2 **3.72 GiB**，不是 3.40／4.33。4.33 是 stage 開始值；重啟後 idle Node2 是 6.25。起始狀態不同不能直接豁免退步，也不應引入固定 3.0 GiB 門檻。cache 714／2048 MiB 缺原始證據，屬 **unverified**。 |
| 穩定性 | **同意已記錄時段**的零 crash／零 restart；不能外推為所有後續時段。 |
| 外部流量沒有污染 | decode 各輪 `ext 0` 有證據；整個 pipeline 只有兩筆指定來源請求是 **unverified**，需完整存取紀錄與量測時間對照。 |
| 完成數下降是工作較重 | 不應直接以 691 對 823 判定效能退步，但也不能據此證明無退步。M5 72K／42K 等原因缺逐請求證據；跨 workload 的延遲改善亦不能抵銷其他退步。 |

### 三項偏差與重測

1. **32K cut-in**  
   Part B 重測 0.94s 接近指定 p18 的 0.91s，支持先前 2.78s 並非必然重現；**不證明離群原因**。另一個 x5 探針中位數 1.481s 沒有同一 baseline 的同方法結果，不能拿 tokenmapfix／pr138 補足比較。

2. **8K cold prefill**  
   2291／1778／2265 與 Part B 2223 顯示波動；1778 發生時兩節點為 2457／2450 MHz，已否定「低時脈足以解釋所有低值」。Imprint 因果關係仍是 **unverified**。舊 binary 的單次低值不得用來豁免本階段。

3. **D1**  
   79.57 → 70.51，且後續重複出現更低吞吐與約 4 秒串行間隔，**不能再稱為單次偏差**。歷史 42–85 區間不是允許退步的依據；固定 ≥80 也不是本案判準。

### D1 是否由 f84acc98f 引起？

**答案：cannot tell。**

已提供的程式事實排除了最直接的說法：

- D1 的 27966-token prompt 在 26624 恢復，只剩 1342 tokens，一個 chunk。
- `TF_FILL_FIRST=2` 下首段就完成，`h.core.filling != &job.stream`，**該 D1 job 不執行新增那一行**。
- `held_wait_ns = 10 s` 的等待程式未變。

所以不能說「D1 因新 `reported()` 呼叫直接被串行化」。但前序 workload 的 cache／held-state 狀態可能不同，且完整 `store.resumed` 副作用尚未檢查；「程式未改」也不代表觸發頻率必然相同。現有不同狀態的量測不足以判定 **not caused by p19**。

## 3. 發佈前還缺什麼

### 最便宜的 D1 決定性實驗

做**只針對 D1 的 p18／p19 重啟 A/B**，不要先重跑整套：

1. 固定 DeepSeek、rank1 `19b96878`、proxy 設定與所有環境變數；rank0 只切換 p18／p19。
2. 每個 arm 從同樣、可重建的 cache／Imprint／proxy single-flight 初始狀態開始，再做完全相同的 prefix 暖機。**只有重啟並不保證 pool 狀態相同。**
3. 使用相同 D1 request body、seed、提交順序；分開測 same-prefix 與 fresh-prefix，兩個 arm 使用相同資料。
4. 記錄 proxy admission、restore、ContextFull／requeue、held-state 等待、首 token、完成時間及 cached 值。補上新增分支是否執行的追蹤。
5. 指定這一個 p18 A/B arm 為本實驗唯一 baseline，不把先前或歷史最佳值混入。後續完整發佈回歸也必須另有明確、單一 baseline。

**決策規則：**

- 相同初始狀態下，只有 p19 可重現約 4 秒串行與吞吐降低，且切回 p18 消失：判定 p19 回歸，**回退**。
- 兩者同樣串行，且追蹤顯示由相同 held-state／proxy 條件觸發：該條件下不是 p19 專屬回歸；仍需通過完整回歸。
- 狀態無法對齊或結果不一致：維持 **cannot tell／hold release**，不以任意固定吞吐門檻放行。

實驗入口是 `run_d1_reps.py`；其完整內容及參數目前 **unverified**，先讀檔確認，不能假造執行旗標。

### 必須補齊的檔案與檢查

- `run_cutin_resume_probe.py` 完整尾端：確認失敗會以非零退出，且驗證 HTTP 狀態、非空 hash、engine-state 查詢成功及版本。
- `run_d1_reps.py`、`run_cutin_reps.py`、full_eval、smoke、decode gate 的完整程式與原始輸出。
- 指定 baseline 的 run metadata：釐清 `so_stage_20261116` 與 `omniscenario_20261116_1230` 的關係，不靠名稱假定是同一次。
- `zig/src/core/lane_host_reuse_test.zig`：補無 cut-in、取消後計數／事件唯一性及錯誤路徑檢查。
- 完整單元測試結果：46/46、57/57、157/158 目前只有 commit 敘述；`late_system_test` 必須確認是同一失敗而非新增變體。
- 發佈來源與 binary 關聯：

```sh
git -C ~/TensorFold-p19 status --short
git -C ~/TensorFold-p19 rev-parse HEAD
git -C ~/TensorFold-p19 diff bd1802772 f84acc98f --stat
```

`fatbins/` 雖未追蹤，是否影響建置仍須查建置設定。提供的八碼 md5 是縮寫，manifest 應保存並核對完整 hash。manifest 的確切路徑未提供，屬 **unverified**。

任何新增的 production 修補都必須另開 stage、完整回歸，不能混進 p19。

### `post_reboot_verify.py` 應斷言

- 實際運行 executable 與 manifest 完整 hash 一致：rank0 p19、rank1 unchanged；不只檢查磁碟上的檔案。
- 模型確為 DeepSeek-V4.1-Flash、TP=2，兩 rank 正常。
- 有效環境為 `TF_FILL_CHUNKS=2`、`TF_FILL_CUT_IN=8192`、`TF_FILL_FIRST=2`、`MALLOC_ARENA_MAX=4`。
- 五類 exactness 與指定 baseline 一致。
- cut-in probe 確認續算、reference hash 一致、short 成功、取消在引擎端完成並能服務後續請求。
- 探針前後兩 rank 的 restart／StartedAt 不變，該區間無 crash；查詢失敗必須 fail closed。
- 不把實機 probe 通過當成 eviction-UAF 證明；另核對 fenced regression 的建置測試結果。
- dry-run 全數通過後才 tag／push，不增設固定效能或記憶體門檻。

## 4. 結論

**保留 p19，但暫緩發佈（keep but hold release）。**

決定性理由：

- 修補對應已重現的 entry UAF，提前解除引用的時序與 dsv41 restore 行為一致，現有輸出及穩定性測試未顯示必須立即回退的正確性問題。
- 操作者的「硬門檻全部守住、沒有退步」不成立：decode 混用 baseline、記憶體數字引用錯誤，且 D1 重測持續異常。
- D1 的**直接新增分支因果關係不成立**，但整體是否由 p19 引起仍是 **cannot tell**；需要同狀態 p18／p19 A/B 決定，而不是引用其他歷史 run 的低值放行。

保留目前服務狀態是暫時處置，不等於已滿足「無回歸才保留」的最終驗收。若受控 A/B 證實 p19 專屬退步，應回退，不將其歸類為可接受雜訊。