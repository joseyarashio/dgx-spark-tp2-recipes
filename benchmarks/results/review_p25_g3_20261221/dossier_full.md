# Operator position
G3 failed by rule artifact; amended rule committed af3f045 before rerun; propose main-only rerun on p25.


# p25 stage result and G3 rule amendment — review dossier

## 1. Context
p24-ack serves (rank0 a044c5b4 / rank1 1693ce9e). After the Fable 5.2 + Astra 6.3 review of p24-ack, p25 adds (engine branch p23-recallfix, d420189a99..668e255858):
- 459df61faa lane wire version handshake (wire_version 2) before NCCL id; mismatch -> refuse start; unit test
- 645efcce5c fault hooks restore_late (rank1: rows imported, own part not) / r0restore (rank0 same); follower load wait log
- bf29b1f2b2 ack transport errors -> linkLost (log + exit 70, container restarts): snapReadFn sets answered before reading acks (no re-read in errdefer); fillOpen peerAcks error no longer bypasses stale marking; snap_drop sent whole or linkLost; tests (drain all answers; malformed answer / peer down are errors)
- fb4c8fff85 DSKV_VERSION 2 (pre-p24 Imprint files fail read -> forgotten -> relearned) + header part sizes checked; TF_DS_RECALL_VERIFY (tests only): rank 1 compares restored slot part with its kept part byte for byte
- 668e255858 rank1_held logged at every snap_drop

## 2. Gates as predeclared (committed febab91, 10:50, before the run)
# Predeclared gates (committed before any p25 run; reviewers Fable 5.2 + Astra 6.3 asked for rules fixed in advance)

Applies to every run from p25 on. Thresholds are relative to the run's own measurements or to the engine's own
state counts; no slot counts.

## G1 correctness (hard)
- repro_recall_clobber.py: GREEN on every run (restart before each).
- S8 fingerprint: 0 wrong among rows with cached_tokens > 0, and 0 wrong among cold rows.
- S4 no-tools DSML among valid rows: 0 (finish=length rows without content are reported separately, not counted).
- Fault injection (TF_DS_RECALL_FAULT = load | restore | restore_late on rank 1, r0restore on rank 0): the faulted
  request's answer equals truth, the next request on the same prefix is warm and correct, both containers'
  RestartCount unchanged, a fail-closed line logged by rank 0.

## G2 rank-local state round trip (hard)
- TF_DS_RECALL_VERIFY on rank 1: every restore_verify line of a recalled state on the candidate has same=true.
- Sensitivity: the same test on the nostate ablation must produce at least one same=false (else the check is blind
  and G2 is reported as UNVERIFIED, not PASS).

## G3 ownership / leak (hard)
- At every rank1_held line (logged at every snap_drop): rank 1 kept count <= the largest rank 0 prompt-cache state
  count logged within +-5 s (rank 0 logs after a pass; a save in flight can lead it briefly).
- The last rank1_held line after the load stops has staged = 0.

## G4 memory (reported; hard only on the second clause)
- PASS: Node1 MemAvailable min >= 3.0 GiB and swap growth < 64 MiB.
- CONDITIONAL: min < 3.0 GiB for <= 3 s in total, min >= 2.8 GiB, swap growth < 64 MiB, and every second below
  3.0 GiB is within 2 s of a rank 0 'learned N tokens to disk' line. Reported as "memory gate not passed
  (conditional: learn-write dip)", never as PASS.
- FAIL: anything else.

## G5 latency (reported)
- Restore and recall waits from the log-only timing lines: p50 / p90 / max per kind.
- P0 probes and burst P0 rejections reported separately; a burst P0 429 is listed, not hidden by probe counts.


## 3. Run p25_stage_20261221_1052 — runner.log
2026-12-21 10:52:42 === p25 stage start; tf 668e255858 / ablate 88856dc161; gates febab91 ===
QUIET 30s at 10:54:18
2026-12-21 10:54:39 serving stopped for builds
2026-12-21 10:55:59 build p23-recallfix -> out.p25 rc=0 (79.80 s 3200728 KB) md5 9ea34149/4a6ef180
2026-12-21 10:57:24 build p25-ablate -> out.p25ablate rc=0 (84.19 s 3194856 KB) md5 9489355b/9feb4e76
2026-12-21 10:58:22 [repro1] live 9ea34149/4a6ef180
2026-12-21 10:58:42 [repro 1] rc=2 PRECONDITION NOT MET
2026-12-21 10:58:42 [repro 1] precondition expected after the DSKV version bump (v1 files forgotten); not counted
2026-12-21 10:59:41 [repro2] live 9ea34149/4a6ef180
2026-12-21 10:59:51 [repro 2] rc=0 GREEN
2026-12-21 11:00:49 [repro3] live 9ea34149/4a6ef180
2026-12-21 11:01:01 [repro 3] rc=0 GREEN
2026-12-21 11:02:00 [f_load] live 9ea34149/4a6ef180
2026-12-21 11:02:21 [f_load] repro rc=0, answers ok 1, fail-closed lines 1, restarts 0/0 (before 0/0)
2026-12-21 11:03:20 [f_restore] live 9ea34149/4a6ef180
2026-12-21 11:03:40 [f_restore] repro rc=0, answers ok 1, fail-closed lines 1, restarts 0/0 (before 0/0)
2026-12-21 11:04:39 [f_late] live 9ea34149/4a6ef180
2026-12-21 11:04:59 [f_late] repro rc=0, answers ok 1, fail-closed lines 1, restarts 0/0 (before 0/0)
2026-12-21 11:05:58 [f_r0] live 9ea34149/4a6ef180
2026-12-21 11:06:19 [f_r0] repro rc=0, answers ok 1, fail-closed lines 1, restarts 0/0 (before 0/0)
2026-12-21 11:07:19 [verify_1] live 9ea34149/4a6ef180
2026-12-21 11:07:30 [verify 1] repro GREEN; restore_verify: 4 same, 0 differ
2026-12-21 11:08:28 [verify_2] live 9ea34149/4a6ef180
2026-12-21 11:08:39 [verify 2] repro GREEN; restore_verify: 4 same, 0 differ
2026-12-21 11:09:37 [ns_verify_1] live 9489355b/9feb4e76
2026-12-21 11:09:49 [ns_verify 1] repro GREEN; restore_verify: 3 same, 1 differ
2026-12-21 11:10:47 [ns_verify_2] live 9489355b/9feb4e76
2026-12-21 11:10:58 [ns_verify 2] repro GREEN; restore_verify: 3 same, 1 differ
2026-12-21 11:11:56 [main] live 9ea34149/4a6ef180
2026-12-21 11:36:05 [main] scenario rc=0 ([11:36:05 + 22.1m] run_done {"elapsed_min": 22.1, "abort": []})
2026-12-21 11:37:07 [main] {"abort": [], "s8": {"n": 18, "wrong_cached": 0, "n_cached": 5, "wrong_cold": 0}, "s4_dsml_valid": [0, 19], "verify": {"n": 70, "differ": 0}, "held": {"n": 40, "violations": [[1797823388, 35, 34], [1797823471, 40, 37], [1797823471, 39, 37], [1797823471, 38, 37], [1797823724, 59, 0], [1797823724, 58, 0], [1797823859, 70, 69]], "last_staged": 0}, "mem": {"n1_min": 3.258, "s_lt30": 0, "swap_growth_mib": -1.0}, "recalls": 6, "hard_ok": false}; restarts 0/0 (before 0/0)
2026-12-21 11:37:07 HARD GATE FAIL: main load gates
2026-12-21 11:37:07 restore p24
2026-12-21 11:38:05 p24 restored: a044c5b4/1693ce9e (expect a044c5b4/1693ce9e)
2026-12-21 11:38:05 === runner exit ===
Triggered job: p25 階段驗證結論（依預先宣告閘門） (a5e668d61ea9)
  Next run: 2026-12-21T11:52:36.862307+08:00
  Ran now: succeeded.


main_gates.json (scored with the ORIGINAL G3):
{"abort": [], "s8": {"n": 18, "wrong_cached": 0, "n_cached": 5, "wrong_cold": 0}, "s4_dsml_valid": [0, 19], "verify": {"n": 70, "differ": 0}, "held": {"n": 40, "violations": [[1797823388, 35, 34], [1797823471, 40, 37], [1797823471, 39, 37], [1797823471, 38, 37], [1797823724, 59, 0], [1797823724, 58, 0], [1797823859, 70, 69]], "last_staged": 0}, "mem": {"n1_min": 3.258, "s_lt30": 0, "swap_growth_mib": -1.0}, "recalls": 6, "hard_ok": false}


## 4. Cron summary of the run (written by an agent reading the result files)
res.
  - Final SSE stream chunk contains engine ground truth: `stream=true` returns a final chunk before `[DONE]` with explicit telemetry objects: `chunk["tensorfold"]` (`tokens_per_second`, `prefill_seconds`, `time_to_first_token`, `engine`) and `chunk["speculative"]` (`rounds`, `drafted`, `accepted`, `acceptance_rate`, `tokens_per_round`). Rely on these server-measured metrics over noisy client-side clocking.
  - Real-time traffic audit via Rank 0 stdout (`docker logs dsv41-rank0`):
    - Request completion lines: `done chatcmpl-<id> prompt=<P> cached=<C> tokens=<T> rounds=<R> accepted=<A>/<D>`. Extract token-level prefix cache ratio (`cached/prompt`), drafter acceptance rate (`A/D`), and decoding speedup (`T/R` tokens/round).
    - Cache engine state lines: `info: prompt cache: ... (hits <H>, misses <M>, evicted <E>, refused <R>, failed <F>)`. Track state pool saturation and request hit ratios directly from container output.

## Architecture Alternatives
For comparative evaluation against other GB10 runtimes (DGPP, TensorRT Edge-LLM, Eider), see `references/gb10-inference-alternatives.md`.
For the DSV41 TP=2 full question-bank plus concurrency/429 stress harness and weight-triage procedure, see `references/dsv41-eval-harness.md`.

The user has provided the following instruction alongside the skill invocation: [IMPORTANT: You are running as a scheduled cron job. DELIVERY: Your final response will be automatically delivered to the user — do NOT use send_message or try to deliver the output yourself. Just produce your report/output as your final response and the system handles the rest. SILENT: If there is genuinely nothing new to report, respond with exactly "[SILENT]" (nothing else) to suppress delivery. [SILENT] is a literal ASCII control token — never translate or rephrase it, whatever language the rest of your answer uses. Never combine [SILENT] with content — either report your findings normally, or say [SILENT] and nothing more. FAILURE: If a delegated child fails and this cron run must be recorded as failed, put [CRON_FAILURE] on the first line by itself, then explain the child failure on following lines. RECURSION: This is a run of an EXISTING scheduled job — execute the task now. NEVER create or update a cron job because of recurring or future-schedule language in the task prompt below; treat phrasing like "each Monday" or "every day at 9" as context for this run, not as a request to schedule another job.]

[CURRENT RUN TIME: Monday, 2026-12-21 11:38 CST (UTC+08:00)]

全程用繁體中文（包含任何中途說明），精簡回報 DGX Spark p25 階段驗證結論。只讀資料：不改設定、不重啟、不 commit。

背景：Fable 5.2 + Astra 6.3 重審 p24-ack 後，引擎新增（TensorFold-p20 branch p23-recallfix）：459df61faa 兩台傳輸格式版本握手；645efcce5c 還原到一半的故障注入與讀回等待計時；bf29b1f2b2 回覆讀取出錯不再重讀、連線錯誤改為停機重啟（linkLost）、snap_drop 不送半個封包；fb4c8fff85 快取檔版本升到 2（舊版檔案一律失效，回應 Fable 的「磁碟上舊快取可能是髒的」）+ 檢查檔頭大小、TF_DS_RECALL_VERIFY 直接比對 rank1 還原後的 slot 狀態；668e255858 rank1_held 每次釋放都記錄。預先宣告閘門 benchmarks/gates/p25_predeclared_gates.md（commit febab91，10:50，早於本次執行）。runner benchmarks/run_p25_stage.sh：停機 build p25 與 p25-ablate、repro x3、4 種故障（load/restore/restore_late/rank0 r0restore）、G2 狀態比對（p25 應全相同；nostate 應至少一次不同，否則 G2 標 UNVERIFIED）、20 分鐘主負載（S8 on）。任一 hard gate 失敗就還原 p24（a044c5b4/1693ce9e），全過則 p25 留在服務。

結果目錄：/home/joseyarashio/dgx-spark-tp2-recipes/benchmarks/results/ 下最新的 p25_stage_*（runner.log、gates.txt、main_gates.json、repro_*.log、f_*.log、verify_*_verify.txt、ns_verify_*_verify.txt）。若沒有 DONE 先說明停在哪（systemctl --user status p25-stage）。

要列：第一行 ✅ p25 上線 或 ⚠️ 還原 p24（失敗的閘門與原因）；各閘門結果（G1 repro、四種故障、G2 含 nostate 敏感度、G3 持有數、G4 記憶體用閘門文件的 PASS/CONDITIONAL/FAIL 用詞、G5 讀回與還原等待時間）；build md5 與停機時間；最後 live md5。不用表格。結尾一行：全過則『下一步：邊界情況整合測試（共用讀回快取、池滿、插隊）與 p23/p24/p25 同條件容量對照』；否則提具體建議，不自行執行。

**Response Characters:** 2235
## Response

⚠️ **已還原 p24。p25 沒上線**，唯一沒過的是 G3 持有數硬閘門（7 次違規）。我逐筆對過時間戳，看起來是對照窗口漏判，不像真的洩漏；但這條規則是預先宣告的，我不會事後改判。

**G1 正確性：過**
- repro：第 1 次是 PRECONDITION NOT MET。快取檔版本升到 2 後，舊版 v1 檔案全部失效，所以這次本來就不會觸發，不計入。第 2、3 次都是 GREEN，有效樣本只有 2 次。
- 四種故障（load、restore、restore_late、r0restore）都過：
  - 答案都等於正確值。
  - 都有記到 fail-closed 行。
  - 下一個同前綴請求都是 warm（cached 24576），答案也對。
  - 兩台 RestartCount 都是 0/0。
- 主負載：S8 共 18 筆，其中 cached 5 筆，cached 錯 0、cold 錯 0；S4 無工具請求的 DSML 外洩 0/19；沒有 ABORT。

**G2 狀態比對：PASS**
- p25 的 verify_1、verify_2 共 8 筆全部相同。主負載裡 70 筆 restore_verify 也全部相同。
- nostate 對照組有 2/8 不同（兩輪的 id 2 各約 5.0M bytes 不同）。這證明檢查真的看得出差異，所以判 PASS，不是 UNVERIFIED。

**G3 持有數：FAIL（7 次）**
- 違規點和差距：
  - 11:23:07：kept 35 對 34
  - 11:24:30：40/39/38 對 37
  - 11:28:44：59/58，前後 ±5 秒內 rank0 沒有任何 state 數記錄，視為 0
  - 11:30:58：70 對 69
- 逐筆看時間戳：每次 rank1 在釋放當下記錄，rank0 上一筆 state 數在 5.2–7.2 秒前（36、41、59、71），都大於或等於 rank1 的 kept；rank0 下一筆在 0.1 秒後才記錄減少後的數字。所以是 ±5 秒窗口沒涵蓋「rank0 跑完一輪才記錄」的空檔，rank1 並沒有多拿。這是我的判讀，還沒獨立驗證。
- 最後 staged = 0；收尾時 rank1 kept 81，rank0 是 82，兩邊同步。

**G4 記憶體：PASS**
- Node1：最低 3.258 GiB、中位數 3.582；低於 3.0 GiB 0 秒；swap 增量 −1 MiB。
- Node2：最低 4.629 GiB、中位數 5.075；swap 增量 0。

**G5 讀回與還原等待（p50 / p90 / 最大值）**
- 磁碟讀回（recall）6 次：follower 載入等待 0.6 ms / – / 40.4 ms（6 次分別是 10、11、14、1229、5621、40407 µs）。
- recalled 還原：rank0 1.56 / 5.1 / 5.1 ms；follower 1.5 / 2.4 / 2.4 ms。
- in place 還原 55 次：rank0 139 / 159 / 228 µs；follower 3.1 / 16.6 / 115.5 ms。
- copied 還原 9 次：rank0 282 / 372 / 372 µs；follower 2.7 / 109.5 / 109.5 ms。
- 延遲與插隊：
  - P0 探針 0.085–0.095 s。
  - 兩次 burst 的 P0 都是 0 被拒（burst2 有 2 個 P1 和 6 個 P2 收到 429）。
  - 插隊短請求 TTFT 0.671 s；needle 有找到，TTFT 176 s。
  - revisit A TTFT 1.125 s；revisit B 28.4 s（cached 61440 / 67450，讀到 disk）。

**build、停機與 live**
- p25 build md5：9ea34149/4a6ef180。
- p25-ablate build md5：9489355b/9feb4e76。
- 停機時間：10:54:39 停止正式服務，11:38:05 p24 回到服務，約 43.5 分鐘。期間只有測試流量。
- 最後 live md5：a044c5b4/1693ce9e（就是 p24）。/health 回 ok，兩台 RestartCount 都是 0，fastfail proxy 運作中。

**建議（我沒有執行任何一項）**
1. （建議）先把 G3 規則修正後重新預先宣告並 commit：rank1 kept 改成和「rank0 在當下或之前最後一筆 state 數，以及之後第一筆」比較，不再只看 ±5 秒內的最大值。新規則先用本次 ts 日誌重新評分，再送 Fable 5.2 + Astra 6.3 審查，通過後只重跑 20 分鐘主負載（S8 on）。
2. 維持 p24，先對 rank1 釋放時序和 115 ms 級的 follower 等待做純日誌分析，再決定要不要重跑。
3. 不改規則，直接把整個 p25 stage 重跑一次（G3 很可能再因為同樣原因失敗）。


## 5. G3 failure analysis
Post-hoc rescoring of p25_stage_20261221_1052 with the amended G3 (drop bursts = rank1_held lines < 0.5 s apart; end of burst kept <= rank 0's next prompt-cache state count):
29 bursts, 0 violations. Bursts (UTC, rank1 kept sequence | rank0 prev count | rank0 next count):
03:23:07 [35,34] | 36 | 34 ; 03:24:30 [40,39,38,37] | 41 | 37 ; 03:28:44 [59,58] | 59 | 59 ; 03:30:58 [70,69] | 71 | 69 ; 03:35:49 [84,83,82,81] | 85 | 81 (full list in g3_bursts.txt)
The 7 original violations are the first lines of multi-drop bursts (rank 0 evicts several states in one pass and logs once after the pass; rank 1 logs per drop), and one window (03:28:44) where no rank 0 line fell within +-5 s so the old rule took max = 0.

Raw rank1_held lines (40):
2026-12-21T03:22:59.541338193Z {"rank1_held": {"kept": 35, "kept_mib": 223, "staged": 0, "staged_mib": 0}}
2026-12-21T03:23:07.550933338Z {"rank1_held": {"kept": 35, "kept_mib": 223, "staged": 0, "staged_mib": 0}}
2026-12-21T03:23:07.555659132Z {"rank1_held": {"kept": 34, "kept_mib": 216, "staged": 0, "staged_mib": 0}}
2026-12-21T03:23:37.155900897Z {"rank1_held": {"kept": 36, "kept_mib": 229, "staged": 0, "staged_mib": 0}}
2026-12-21T03:24:04.356866660Z {"rank1_held": {"kept": 38, "kept_mib": 242, "staged": 0, "staged_mib": 0}}
2026-12-21T03:24:30.677701179Z {"rank1_held": {"kept": 40, "kept_mib": 255, "staged": 0, "staged_mib": 0}}
2026-12-21T03:24:30.677743563Z {"rank1_held": {"kept": 39, "kept_mib": 248, "staged": 0, "staged_mib": 0}}
2026-12-21T03:24:30.677747179Z {"rank1_held": {"kept": 38, "kept_mib": 242, "staged": 0, "staged_mib": 0}}
2026-12-21T03:24:30.677846971Z {"rank1_held": {"kept": 37, "kept_mib": 235, "staged": 0, "staged_mib": 0}}
2026-12-21T03:25:31.831472688Z {"rank1_held": {"kept": 40, "kept_mib": 255, "staged": 0, "staged_mib": 0}}
2026-12-21T03:25:36.571973914Z {"rank1_held": {"kept": 40, "kept_mib": 255, "staged": 0, "staged_mib": 0}}
2026-12-21T03:26:04.685755592Z {"rank1_held": {"kept": 43, "kept_mib": 274, "staged": 0, "staged_mib": 0}}
2026-12-21T03:28:24.959739712Z {"rank1_held": {"kept": 57, "kept_mib": 363, "staged": 0, "staged_mib": 0}}
2026-12-21T03:28:44.352398764Z {"rank1_held": {"kept": 59, "kept_mib": 376, "staged": 0, "staged_mib": 0}}
2026-12-21T03:28:44.353305647Z {"rank1_held": {"kept": 58, "kept_mib": 369, "staged": 0, "staged_mib": 0}}
2026-12-21T03:28:49.868364063Z {"rank1_held": {"kept": 58, "kept_mib": 369, "staged": 0, "staged_mib": 0}}
2026-12-21T03:29:20.967809371Z {"rank1_held": {"kept": 61, "kept_mib": 388, "staged": 0, "staged_mib": 0}}
2026-12-21T03:29:36.413169261Z {"rank1_held": {"kept": 63, "kept_mib": 401, "staged": 0, "staged_mib": 0}}
2026-12-21T03:30:18.312858564Z {"rank1_held": {"kept": 65, "kept_mib": 414, "staged": 0, "staged_mib": 0}}
2026-12-21T03:30:39.212805013Z {"rank1_held": {"kept": 67, "kept_mib": 427, "staged": 0, "staged_mib": 0}}
2026-12-21T03:30:58.546862390Z {"rank1_held": {"kept": 70, "kept_mib": 446, "staged": 0, "staged_mib": 0}}
2026-12-21T03:30:58.547081910Z {"rank1_held": {"kept": 69, "kept_mib": 439, "staged": 0, "staged_mib": 0}}
2026-12-21T03:31:21.937044181Z {"rank1_held": {"kept": 70, "kept_mib": 446, "staged": 0, "staged_mib": 0}}
2026-12-21T03:31:45.479646927Z {"rank1_held": {"kept": 74, "kept_mib": 471, "staged": 0, "staged_mib": 0}}
2026-12-21T03:32:06.894845682Z {"rank1_held": {"kept": 75, "kept_mib": 478, "staged": 0, "staged_mib": 0}}
2026-12-21T03:32:21.092648374Z {"rank1_held": {"kept": 75, "kept_mib": 478, "staged": 0, "staged_mib": 0}}
2026-12-21T03:32:34.666969248Z {"rank1_held": {"kept": 77, "kept_mib": 490, "staged": 0, "staged_mib": 0}}
2026-12-21T03:32:34.667296400Z {"rank1_held": {"kept": 76, "kept_mib": 484, "staged": 0, "staged_mib": 0}}
2026-12-21T03:32:39.173514648Z {"rank1_held": {"kept": 76, "kept_mib": 484, "staged": 0, "staged_mib": 0}}
2026-12-21T03:32:59.670983418Z {"rank1_held": {"kept": 77, "kept_mib": 490, "staged": 0, "staged_mib": 0}}
2026-12-21T03:33:21.407369070Z {"rank1_held": {"kept": 79, "kept_mib": 503, "staged": 0, "staged_mib": 0}}
2026-12-21T03:33:33.971755258Z {"rank1_held": {"kept": 80, "kept_mib": 510, "staged": 0, "staged_mib": 0}}
2026-12-21T03:33:54.485614394Z {"rank1_held": {"kept": 83, "kept_mib": 529, "staged": 0, "staged_mib": 0}}
2026-12-21T03:34:03.604302734Z {"rank1_held": {"kept": 84, "kept_mib": 535, "staged": 0, "staged_mib": 0}}
2026-12-21T03:34:03.604344398Z {"rank1_held": {"kept": 83, "kept_mib": 529, "staged": 0, "staged_mib": 0}}
2026-12-21T03:34:07.061125271Z {"rank1_held": {"kept": 83, "kept_mib": 529, "staged": 0, "staged_mib": 0}}
2026-12-21T03:35:49.842603431Z {"rank1_held": {"kept": 84, "kept_mib": 535, "staged": 0, "staged_mib": 0}}
2026-12-21T03:35:49.842686359Z {"rank1_held": {"kept": 83, "kept_mib": 529, "staged": 0, "staged_mib": 0}}
2026-12-21T03:35:49.842690839Z {"rank1_held": {"kept": 82, "kept_mib": 522, "staged": 0, "staged_mib": 0}}
2026-12-21T03:35:49.842753607Z {"rank1_held": {"kept": 81, "kept_mib": 516, "staged": 0, "staged_mib": 0}}


Rank 0 prompt-cache lines in the same time span (254):
2026-12-21T03:23:00.393241747Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/a25db6103da4a99d, 8511488 bytes)
2026-12-21T03:23:00.878275181Z info: prompt cache: 2540 tokens, resumed at 0, kept 1; 36 states, 229 MiB and 0 MiB spare of 2048 MiB (hits 25, misses 80, evicted 1, refused 0, failed 0)
2026-12-21T03:23:07.648323695Z info: prompt cache: 15 tokens, resumed at 0, kept 0; 34 states, 216 MiB and 0 MiB spare of 2048 MiB (hits 25, misses 82, evicted 3, refused 0, failed 0)
2026-12-21T03:23:24.050552533Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 34 states, 216 MiB and 0 MiB spare of 2048 MiB (hits 25, misses 83, evicted 3, refused 0, failed 0)
2026-12-21T03:23:26.868718458Z info: prompt cache: 10013 tokens, resumed at 8192, kept 0; 34 states, 216 MiB and 0 MiB spare of 2048 MiB (hits 26, misses 83, evicted 3, refused 0, failed 0)
2026-12-21T03:23:27.759497051Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/b133aab688f7118b, 8511488 bytes)
2026-12-21T03:23:28.664045433Z info: prompt cache: 3887 tokens, resumed at 0, kept 1; 35 states, 223 MiB and 0 MiB spare of 2048 MiB (hits 26, misses 84, evicted 3, refused 0, failed 0)
2026-12-21T03:23:30.909935852Z info: prompt cache: 10048 tokens, resumed at 8192, kept 0; 35 states, 223 MiB and 0 MiB spare of 2048 MiB (hits 27, misses 84, evicted 3, refused 0, failed 0)
2026-12-21T03:23:32.121375726Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/37ef256ec938e4e2, 8511488 bytes)
2026-12-21T03:23:32.655942260Z info: prompt cache: 2417 tokens, resumed at 0, kept 1; 36 states, 229 MiB and 0 MiB spare of 2048 MiB (hits 27, misses 85, evicted 3, refused 0, failed 0)
2026-12-21T03:23:33.652952401Z info: prompt cache: 13865 tokens, resumed at 12288, kept 0; 36 states, 229 MiB and 0 MiB spare of 2048 MiB (hits 28, misses 85, evicted 3, refused 0, failed 0)
2026-12-21T03:23:36.731539095Z info: prompt cache: learned 149504 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/9485ccfa5a24cba6, 139747328 bytes)
2026-12-21T03:23:38.336301284Z info: prompt cache: 541 tokens, resumed at 0, kept 0; 36 states, 229 MiB and 0 MiB spare of 2048 MiB (hits 29, misses 86, evicted 4, refused 0, failed 0)
2026-12-21T03:23:40.773930527Z info: prompt cache: 151389 tokens, resumed at 145408, kept 1; 36 states, 229 MiB and 0 MiB spare of 2048 MiB (hits 29, misses 86, evicted 4, refused 0, failed 0)
2026-12-21T03:23:43.769213599Z info: prompt cache: 541 tokens, resumed at 0, kept 0; 36 states, 229 MiB and 0 MiB spare of 2048 MiB (hits 29, misses 87, evicted 4, refused 0, failed 0)
2026-12-21T03:23:46.922932975Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 36 states, 229 MiB and 0 MiB spare of 2048 MiB (hits 29, misses 88, evicted 4, refused 0, failed 0)
2026-12-21T03:23:57.631983876Z info: prompt cache: learned 155648 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/c67bbc480cc373ac, 145215488 bytes)
2026-12-21T03:23:58.140719132Z info: prompt cache: 156103 tokens, resumed at 149504, kept 1; 37 states, 235 MiB and 0 MiB spare of 2048 MiB (hits 30, misses 89, evicted 4, refused 0, failed 0)
2026-12-21T03:23:59.628643600Z info: prompt cache: learned 14336 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/57e2bc0198b7e54c, 19447808 bytes)
2026-12-21T03:24:00.147416453Z info: prompt cache: 14823 tokens, resumed at 0, kept 2; 38 states, 242 MiB and 0 MiB spare of 2048 MiB (hits 30, misses 89, evicted 4, refused 0, failed 0)
2026-12-21T03:24:03.391243817Z info: prompt cache: learned 100352 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/9f31d8375c62251c, 96002048 bytes)
2026-12-21T03:24:04.460603622Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 38 states, 242 MiB and 0 MiB spare of 2048 MiB (hits 31, misses 90, evicted 5, refused 0, failed 0)
2026-12-21T03:24:04.549757375Z info: prompt cache: 15 tokens, resumed at 0, kept 0; 38 states, 242 MiB and 0 MiB spare of 2048 MiB (hits 31, misses 91, evicted 5, refused 0, failed 0)
2026-12-21T03:24:10.234727216Z info: prompt cache: learned 110592 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/861dafbe662fcfd9, 105115648 bytes)
2026-12-21T03:24:11.443926765Z info: prompt cache: 111936 tokens, resumed at 98304, kept 2; 39 states, 248 MiB and 0 MiB spare of 2048 MiB (hits 31, misses 91, evicted 5, refused 0, failed 0)
2026-12-21T03:24:11.623073700Z info: prompt cache: 10 tokens, resumed at 0, kept 0; 39 states, 248 MiB and 0 MiB spare of 2048 MiB (hits 31, misses 92, evicted 5, refused 0, failed 0)
2026-12-21T03:24:19.402073889Z info: prompt cache: learned 14336 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/237606dcdfb1a703, 19447808 bytes)
2026-12-21T03:24:20.168169235Z info: prompt cache: 15650 tokens, resumed at 0, kept 1; 40 states, 255 MiB and 0 MiB spare of 2048 MiB (hits 31, misses 93, evicted 5, refused 0, failed 0)
2026-12-21T03:24:23.100877861Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/b46d62f60c6ad1f0, 8511488 bytes)
2026-12-21T03:24:23.996766301Z info: prompt cache: 3887 tokens, resumed at 0, kept 1; 41 states, 261 MiB and 0 MiB spare of 2048 MiB (hits 31, misses 94, evicted 5, refused 0, failed 0)
2026-12-21T03:24:30.769768888Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 37 states, 235 MiB and 0 MiB spare of 2048 MiB (hits 31, misses 96, evicted 9, refused 0, failed 0)
2026-12-21T03:24:39.514906402Z info: prompt cache: 541 tokens, resumed at 0, kept 0; 37 states, 235 MiB and 0 MiB spare of 2048 MiB (hits 31, misses 97, evicted 9, refused 0, failed 0)
2026-12-21T03:24:47.675030273Z info: prompt cache: 10 tokens, resumed at 0, kept 0; 37 states, 235 MiB and 0 MiB spare of 2048 MiB (hits 31, misses 98, evicted 9, refused 0, failed 0)
2026-12-21T03:24:50.680571091Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/d9bc9525ea8e8141, 8511488 bytes)
2026-12-21T03:24:51.596407575Z info: prompt cache: 3887 tokens, resumed at 0, kept 1; 38 states, 242 MiB and 0 MiB spare of 2048 MiB (hits 31, misses 99, evicted 9, refused 0, failed 0)
2026-12-21T03:24:57.980825498Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 38 states, 242 MiB and 0 MiB spare of 2048 MiB (hits 31, misses 100, evicted 9, refused 0, failed 0)
2026-12-21T03:25:02.125594864Z info: prompt cache: 15 tokens, resumed at 0, kept 0; 38 states, 242 MiB and 0 MiB spare of 2048 MiB (hits 31, misses 101, evicted 9, refused 0, failed 0)
2026-12-21T03:25:10.494779275Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 38 states, 242 MiB and 0 MiB spare of 2048 MiB (hits 31, misses 102, evicted 9, refused 0, failed 0)
2026-12-21T03:25:18.750600467Z info: prompt cache: 541 tokens, resumed at 0, kept 0; 38 states, 242 MiB and 0 MiB spare of 2048 MiB (hits 31, misses 104, evicted 9, refused 0, failed 0)
2026-12-21T03:25:20.154786312Z info: prompt cache: learned 14336 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/09380c133c09987b, 19447808 bytes)
2026-12-21T03:25:21.205535232Z info: prompt cache: 16133 tokens, resumed at 0, kept 1; 39 states, 248 MiB and 0 MiB spare of 2048 MiB (hits 31, misses 104, evicted 9, refused 0, failed 0)
2026-12-21T03:25:28.271546353Z info: prompt cache: learned 14336 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/b442ca299fc6d4e1, 19447808 bytes)
2026-12-21T03:25:28.790371767Z info: prompt cache: 14927 tokens, resumed at 0, kept 1; 40 states, 255 MiB and 0 MiB spare of 2048 MiB (hits 31, misses 105, evicted 9, refused 0, failed 0)
2026-12-21T03:25:30.892354450Z info: prompt cache: learned 102400 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/d9115215e13b5090, 97824768 bytes)
2026-12-21T03:25:35.880346545Z info: prompt cache: learned 155648 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/7aafecd2038b10d1, 145215488 bytes)
2026-12-21T03:25:36.572726518Z info: prompt cache: 156528 tokens, resumed at 149504, kept 1; 41 states, 261 MiB and 0 MiB spare of 2048 MiB (hits 33, misses 105, evicted 10, refused 0, failed 0)
2026-12-21T03:25:43.669178808Z info: prompt cache: learned 114688 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/f293d88fcb366ff3, 108761088 bytes)
2026-12-21T03:25:44.734141987Z info: prompt cache: 116730 tokens, resumed at 100352, kept 3; 41 states, 261 MiB and 0 MiB spare of 2048 MiB (hits 33, misses 105, evicted 11, refused 0, failed 0)
2026-12-21T03:25:44.861652419Z info: prompt cache: read 8192 learned tokens from disk
2026-12-21T03:25:45.796334640Z info: prompt cache: 10013 tokens, resumed at 8192, kept 0; 42 states, 267 MiB and 0 MiB spare of 2048 MiB (hits 34, misses 105, evicted 11, refused 0, failed 0)
2026-12-21T03:25:47.426940434Z info: prompt cache: 10048 tokens, resumed at 8192, kept 0; 42 states, 267 MiB and 0 MiB spare of 2048 MiB (hits 35, misses 105, evicted 11, refused 0, failed 0)
2026-12-21T03:25:47.687624789Z info: prompt cache: 10 tokens, resumed at 0, kept 0; 42 states, 267 MiB and 0 MiB spare of 2048 MiB (hits 35, misses 106, evicted 11, refused 0, failed 0)
2026-12-21T03:25:48.436609098Z info: prompt cache: 10 tokens, resumed at 0, kept 0; 42 states, 267 MiB and 0 MiB spare of 2048 MiB (hits 35, misses 107, evicted 11, refused 0, failed 0)
2026-12-21T03:25:49.046357102Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 42 states, 267 MiB and 0 MiB spare of 2048 MiB (hits 35, misses 108, evicted 11, refused 0, failed 0)
2026-12-21T03:25:50.937091503Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 42 states, 267 MiB and 0 MiB spare of 2048 MiB (hits 35, misses 109, evicted 11, refused 0, failed 0)
2026-12-21T03:25:52.231376934Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/c0f77da4da8d6be3, 8511488 bytes)
2026-12-21T03:25:53.115080209Z info: prompt cache: 3887 tokens, resumed at 0, kept 1; 43 states, 274 MiB and 0 MiB spare of 2048 MiB (hits 35, misses 110, evicted 11, refused 0, failed 0)
2026-12-21T03:25:59.170749317Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/3a16f8021608fc88, 8511488 bytes)
2026-12-21T03:26:00.082886118Z info: prompt cache: 3887 tokens, resumed at 0, kept 1; 44 states, 280 MiB and 0 MiB spare of 2048 MiB (hits 35, misses 111, evicted 11, refused 0, failed 0)
2026-12-21T03:26:04.775713108Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 43 states, 274 MiB and 0 MiB spare of 2048 MiB (hits 36, misses 112, evicted 12, refused 0, failed 0)
2026-12-21T03:26:04.863682314Z info: prompt cache: 15 tokens, resumed at 0, kept 0; 43 states, 274 MiB and 0 MiB spare of 2048 MiB (hits 36, misses 113, evicted 12, refused 0, failed 0)
2026-12-21T03:26:05.743544838Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/2f3c6682f6dc81c7, 8511488 bytes)
2026-12-21T03:26:06.627238656Z info: prompt cache: 3887 tokens, resumed at 0, kept 1; 44 states, 280 MiB and 0 MiB spare of 2048 MiB (hits 36, misses 114, evicted 12, refused 0, failed 0)
2026-12-21T03:26:09.097758221Z info: prompt cache: learned 155648 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/bcab2189a748e2d5, 145215488 bytes)
2026-12-21T03:26:09.957409697Z info: prompt cache: 156951 tokens, resumed at 149504, kept 2; 45 states, 286 MiB and 0 MiB spare of 2048 MiB (hits 36, misses 114, evicted 12, refused 0, failed 0)
2026-12-21T03:26:12.048615557Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 45 states, 286 MiB and 0 MiB spare of 2048 MiB (hits 36, misses 116, evicted 12, refused 0, failed 0)
2026-12-21T03:26:16.211293677Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 45 states, 286 MiB and 0 MiB spare of 2048 MiB (hits 36, misses 117, evicted 12, refused 0, failed 0)
2026-12-21T03:26:22.603319838Z info: prompt cache: 14823 tokens, resumed at 14336, kept 0; 45 states, 286 MiB and 0 MiB spare of 2048 MiB (hits 37, misses 117, evicted 12, refused 0, failed 0)
2026-12-21T03:26:22.866501883Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 45 states, 286 MiB and 0 MiB spare of 2048 MiB (hits 37, misses 118, evicted 12, refused 0, failed 0)
2026-12-21T03:26:28.587469371Z info: prompt cache: learned 34816 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/9876ec5a82c2dfa1, 37675008 bytes)
2026-12-21T03:26:29.262151351Z info: prompt cache: 35025 tokens, resumed at 0, kept 1; 46 states, 293 MiB and 0 MiB spare of 2048 MiB (hits 37, misses 118, evicted 12, refused 0, failed 0)
2026-12-21T03:26:33.962100303Z info: prompt cache: 2583 tokens, resumed at 2048, kept 0; 46 states, 293 MiB and 0 MiB spare of 2048 MiB (hits 38, misses 119, evicted 12, refused 0, failed 0)
2026-12-21T03:26:36.262323445Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/6cd2e6ecc99eab35, 8511488 bytes)
2026-12-21T03:26:36.834931994Z info: prompt cache: 2583 tokens, resumed at 0, kept 1; 47 states, 299 MiB and 0 MiB spare of 2048 MiB (hits 38, misses 120, evicted 12, refused 0, failed 0)
2026-12-21T03:26:40.837441168Z info: prompt cache: learned 14336 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/23df10cce29b8825, 19447808 bytes)
2026-12-21T03:26:41.592560227Z info: prompt cache: 15650 tokens, resumed at 0, kept 2; 48 states, 306 MiB and 0 MiB spare of 2048 MiB (hits 38, misses 120, evicted 12, refused 0, failed 0)
2026-12-21T03:26:49.117833068Z info: prompt cache: learned 14336 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/530f016365b89c7c, 19447808 bytes)
2026-12-21T03:26:49.959515671Z info: prompt cache: 15892 tokens, resumed at 0, kept 1; 49 states, 312 MiB and 0 MiB spare of 2048 MiB (hits 38, misses 121, evicted 12, refused 0, failed 0)
2026-12-21T03:26:53.922494610Z info: prompt cache: 157423 tokens, resumed at 155648, kept 0; 49 states, 312 MiB and 0 MiB spare of 2048 MiB (hits 39, misses 121, evicted 12, refused 0, failed 0)
2026-12-21T03:26:59.050566559Z info: prompt cache: 10 tokens, resumed at 0, kept 0; 49 states, 312 MiB and 0 MiB spare of 2048 MiB (hits 39, misses 122, evicted 12, refused 0, failed 0)
2026-12-21T03:26:59.120031071Z info: prompt cache: 10 tokens, resumed at 0, kept 0; 49 states, 312 MiB and 0 MiB spare of 2048 MiB (hits 39, misses 123, evicted 12, refused 0, failed 0)
2026-12-21T03:26:59.159978996Z info: prompt cache: read 36864 learned tokens from disk
2026-12-21T03:26:59.995259293Z info: prompt cache: 38254 tokens, resumed at 36864, kept 0; 50 states, 318 MiB and 0 MiB spare of 2048 MiB (hits 40, misses 123, evicted 12, refused 0, failed 0)
2026-12-21T03:27:00.664359398Z info: prompt cache: 84 tokens, resumed at 0, kept 0; 50 states, 318 MiB and 0 MiB spare of 2048 MiB (hits 40, misses 124, evicted 12, refused 0, failed 0)
2026-12-21T03:27:02.772505515Z info: prompt cache: 15 tokens, resumed at 0, kept 0; 50 states, 318 MiB and 0 MiB spare of 2048 MiB (hits 40, misses 126, evicted 12, refused 0, failed 0)
2026-12-21T03:27:07.357332808Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 50 states, 318 MiB and 0 MiB spare of 2048 MiB (hits 40, misses 127, evicted 12, refused 0, failed 0)
2026-12-21T03:27:08.217852133Z info: prompt cache: learned 14336 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/df4e711ef97a9397, 19447808 bytes)
2026-12-21T03:27:09.053487336Z info: prompt cache: 15891 tokens, resumed at 0, kept 1; 51 states, 325 MiB and 0 MiB spare of 2048 MiB (hits 40, misses 127, evicted 12, refused 0, failed 0)
2026-12-21T03:27:09.637306989Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 51 states, 325 MiB and 0 MiB spare of 2048 MiB (hits 40, misses 128, evicted 12, refused 0, failed 0)
2026-12-21T03:27:16.101418190Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 51 states, 325 MiB and 0 MiB spare of 2048 MiB (hits 40, misses 130, evicted 12, refused 0, failed 0)
2026-12-21T03:27:16.381690593Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 51 states, 325 MiB and 0 MiB spare of 2048 MiB (hits 40, misses 131, evicted 12, refused 0, failed 0)
2026-12-21T03:27:19.343719873Z info: prompt cache: learned 14336 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/d75d1357c2e5cdad, 19447808 bytes)
2026-12-21T03:27:20.121652773Z info: prompt cache: 15650 tokens, resumed at 0, kept 1; 52 states, 331 MiB and 0 MiB spare of 2048 MiB (hits 40, misses 131, evicted 12, refused 0, failed 0)
2026-12-21T03:27:31.927911117Z info: prompt cache: 10 tokens, resumed at 0, kept 0; 52 states, 331 MiB and 0 MiB spare of 2048 MiB (hits 40, misses 133, evicted 12, refused 0, failed 0)
2026-12-21T03:27:34.900952249Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/5cd7e6084e8994b9, 8511488 bytes)
2026-12-21T03:27:35.792358295Z info: prompt cache: 3887 tokens, resumed at 0, kept 1; 53 states, 337 MiB and 0 MiB spare of 2048 MiB (hits 40, misses 134, evicted 12, refused 0, failed 0)
2026-12-21T03:27:39.225332613Z info: prompt cache: learned 34816 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/5ab20020ce3a81d0, 37675008 bytes)
2026-12-21T03:27:39.621119991Z info: prompt cache: 35025 tokens, resumed at 0, kept 2; 54 states, 344 MiB and 0 MiB spare of 2048 MiB (hits 40, misses 134, evicted 12, refused 0, failed 0)
2026-12-21T03:27:48.032444294Z info: prompt cache: learned 14336 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/6080cf7da6cf7b58, 19447808 bytes)
2026-12-21T03:27:48.735527207Z info: prompt cache: 15435 tokens, resumed at 0, kept 1; 55 states, 350 MiB and 0 MiB spare of 2048 MiB (hits 40, misses 135, evicted 12, refused 0, failed 0)
2026-12-21T03:27:49.804616876Z info: prompt cache: 110 tokens, resumed at 0, kept 0; 55 states, 350 MiB and 0 MiB spare of 2048 MiB (hits 40, misses 136, evicted 12, refused 0, failed 0)
2026-12-21T03:27:54.413575725Z info: prompt cache: learned 45056 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/f2b7295a330791ce, 46788608 bytes)
2026-12-21T03:27:56.076024975Z info: prompt cache: 45924 tokens, resumed at 36864, kept 1; 56 states, 357 MiB and 0 MiB spare of 2048 MiB (hits 41, misses 136, evicted 12, refused 0, failed 0)
2026-12-21T03:28:01.074559005Z info: prompt cache: 15 tokens, resumed at 0, kept 0; 56 states, 357 MiB and 0 MiB spare of 2048 MiB (hits 41, misses 138, evicted 12, refused 0, failed 0)
2026-12-21T03:28:05.052010271Z info: prompt cache: 19 tokens, resumed at 0, kept 0; 56 states, 357 MiB and 0 MiB spare of 2048 MiB (hits 41, misses 139, evicted 12, refused 0, failed 0)
2026-12-21T03:28:05.145576444Z info: prompt cache: 19 tokens, resumed at 0, kept 0; 56 states, 357 MiB and 0 MiB spare of 2048 MiB (hits 41, misses 140, evicted 12, refused 0, failed 0)
2026-12-21T03:28:05.423892499Z info: prompt cache: 19 tokens, resumed at 0, kept 0; 56 states, 357 MiB and 0 MiB spare of 2048 MiB (hits 41, misses 141, evicted 12, refused 0, failed 0)
2026-12-21T03:28:05.519178193Z info: prompt cache: 19 tokens, resumed at 0, kept 0; 56 states, 357 MiB and 0 MiB spare of 2048 MiB (hits 41, misses 142, evicted 12, refused 0, failed 0)
2026-12-21T03:28:07.440780983Z info: prompt cache: 19 tokens, resumed at 0, kept 0; 56 states, 357 MiB and 0 MiB spare of 2048 MiB (hits 41, misses 143, evicted 12, refused 0, failed 0)
2026-12-21T03:28:07.535485091Z info: prompt cache: 19 tokens, resumed at 0, kept 0; 56 states, 357 MiB and 0 MiB spare of 2048 MiB (hits 41, misses 144, evicted 12, refused 0, failed 0)
2026-12-21T03:28:07.628255583Z info: prompt cache: 19 tokens, resumed at 0, kept 0; 56 states, 357 MiB and 0 MiB spare of 2048 MiB (hits 41, misses 145, evicted 12, refused 0, failed 0)
2026-12-21T03:28:07.905385665Z info: prompt cache: 19 tokens, resumed at 0, kept 0; 56 states, 357 MiB and 0 MiB spare of 2048 MiB (hits 41, misses 146, evicted 12, refused 0, failed 0)
2026-12-21T03:28:08.002820639Z info: prompt cache: 19 tokens, resumed at 0, kept 0; 56 states, 357 MiB and 0 MiB spare of 2048 MiB (hits 41, misses 147, evicted 12, refused 0, failed 0)
2026-12-21T03:28:08.098981788Z info: prompt cache: 19 tokens, resumed at 0, kept 0; 56 states, 357 MiB and 0 MiB spare of 2048 MiB (hits 41, misses 148, evicted 12, refused 0, failed 0)
2026-12-21T03:28:10.223130782Z info: prompt cache: 107 tokens, resumed at 0, kept 0; 56 states, 357 MiB and 0 MiB spare of 2048 MiB (hits 41, misses 149, evicted 12, refused 0, failed 0)
2026-12-21T03:28:15.797950033Z info: prompt cache: learned 34816 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/e599521cccaf273e, 37675008 bytes)
2026-12-21T03:28:16.204188539Z info: prompt cache: 35025 tokens, resumed at 0, kept 1; 57 states, 363 MiB and 0 MiB spare of 2048 MiB (hits 41, misses 149, evicted 12, refused 0, failed 0)
2026-12-21T03:28:20.451585085Z info: prompt cache: learned 106496 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/70ef4efcf837b648, 101470208 bytes)
2026-12-21T03:28:27.289198205Z info: prompt cache: learned 157696 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/f05b2dd97d330abd, 147038208 bytes)
2026-12-21T03:28:27.630408372Z info: prompt cache: 157888 tokens, resumed at 155648, kept 1; 58 states, 369 MiB and 0 MiB spare of 2048 MiB (hits 43, misses 149, evicted 13, refused 0, failed 0)
2026-12-21T03:28:28.150613928Z info: prompt cache: 544 tokens, resumed at 0, kept 0; 58 states, 369 MiB and 0 MiB spare of 2048 MiB (hits 43, misses 150, evicted 13, refused 0, failed 0)
2026-12-21T03:28:31.605060135Z info: prompt cache: learned 116736 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/9a019f5c88a80c1b, 110583808 bytes)
2026-12-21T03:28:32.371889501Z info: prompt cache: 117737 tokens, resumed at 102400, kept 3; 59 states, 376 MiB and 0 MiB spare of 2048 MiB (hits 43, misses 150, evicted 13, refused 0, failed 0)
2026-12-21T03:28:39.163489253Z info: prompt cache: 541 tokens, resumed at 0, kept 0; 59 states, 376 MiB and 0 MiB spare of 2048 MiB (hits 43, misses 151, evicted 13, refused 0, failed 0)
2026-12-21T03:28:43.992081998Z info: prompt cache: learned 110592 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/964809e34419fad2, 105115648 bytes)
2026-12-21T03:28:49.123197920Z info: prompt cache: learned 157696 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/d36fc1a5070f57a2, 147038208 bytes)
2026-12-21T03:28:49.868966162Z info: prompt cache: 158637 tokens, resumed at 155648, kept 1; 59 states, 376 MiB and 0 MiB spare of 2048 MiB (hits 45, misses 151, evicted 15, refused 0, failed 0)
2026-12-21T03:28:56.758522387Z info: prompt cache: 107 tokens, resumed at 0, kept 0; 58 states, 369 MiB and 0 MiB spare of 2048 MiB (hits 45, misses 152, evicted 16, refused 0, failed 0)
2026-12-21T03:29:02.353902223Z info: prompt cache: learned 122880 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/9f1ec6d0433207ce, 116051968 bytes)
2026-12-21T03:29:02.538407625Z info: prompt cache: 15 tokens, resumed at 0, kept 0; 59 states, 376 MiB and 0 MiB spare of 2048 MiB (hits 45, misses 153, evicted 16, refused 0, failed 0)
2026-12-21T03:29:03.687912937Z info: prompt cache: 124036 tokens, resumed at 106496, kept 3; 59 states, 376 MiB and 0 MiB spare of 2048 MiB (hits 45, misses 153, evicted 16, refused 0, failed 0)
2026-12-21T03:29:08.132527119Z info: prompt cache: 544 tokens, resumed at 0, kept 0; 59 states, 376 MiB and 0 MiB spare of 2048 MiB (hits 45, misses 154, evicted 16, refused 0, failed 0)
2026-12-21T03:29:12.889768912Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/c321512de8024bf7, 8511488 bytes)
2026-12-21T03:29:13.781230441Z info: prompt cache: 3887 tokens, resumed at 0, kept 1; 60 states, 382 MiB and 0 MiB spare of 2048 MiB (hits 45, misses 155, evicted 16, refused 0, failed 0)
2026-12-21T03:29:14.831214234Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/bcf809819ade6036, 8511488 bytes)
2026-12-21T03:29:15.718502457Z info: prompt cache: 3887 tokens, resumed at 0, kept 1; 61 states, 388 MiB and 0 MiB spare of 2048 MiB (hits 45, misses 156, evicted 16, refused 0, failed 0)
2026-12-21T03:29:17.326455057Z info: prompt cache: 10 tokens, resumed at 0, kept 0; 61 states, 388 MiB and 0 MiB spare of 2048 MiB (hits 45, misses 157, evicted 16, refused 0, failed 0)
2026-12-21T03:29:19.786248132Z info: prompt cache: learned 157696 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/15f5580ab26dcfec, 147038208 bytes)
2026-12-21T03:29:20.631218698Z info: prompt cache: 158939 tokens, resumed at 155648, kept 1; 62 states, 395 MiB and 0 MiB spare of 2048 MiB (hits 46, misses 157, evicted 16, refused 0, failed 0)
2026-12-21T03:29:22.022094559Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/3b436b927c5bfbf0, 8511488 bytes)
2026-12-21T03:29:22.894577243Z info: prompt cache: 3887 tokens, resumed at 0, kept 1; 62 states, 395 MiB and 0 MiB spare of 2048 MiB (hits 46, misses 158, evicted 17, refused 0, failed 0)
2026-12-21T03:29:23.202616340Z info: prompt cache: 97 tokens, resumed at 0, kept 0; 62 states, 395 MiB and 0 MiB spare of 2048 MiB (hits 46, misses 159, evicted 17, refused 0, failed 0)
2026-12-21T03:29:25.315962067Z info: prompt cache: 541 tokens, resumed at 0, kept 0; 62 states, 395 MiB and 0 MiB spare of 2048 MiB (hits 46, misses 160, evicted 17, refused 0, failed 0)
2026-12-21T03:29:27.700289067Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/91b4bd5a7e4745a1, 8511488 bytes)
2026-12-21T03:29:28.180273244Z info: prompt cache: 2540 tokens, resumed at 0, kept 1; 63 states, 401 MiB and 0 MiB spare of 2048 MiB (hits 46, misses 161, evicted 17, refused 0, failed 0)
2026-12-21T03:29:30.550317983Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/bd9103a64d41a8f9, 8511488 bytes)
2026-12-21T03:29:33.800747646Z info: prompt cache: 3887 tokens, resumed at 0, kept 1; 64 states, 408 MiB and 0 MiB spare of 2048 MiB (hits 46, misses 162, evicted 17, refused 0, failed 0)
2026-12-21T03:29:36.414171984Z info: prompt cache: 159100 tokens, resumed at 157696, kept 0; 64 states, 408 MiB and 0 MiB spare of 2048 MiB (hits 47, misses 162, evicted 17, refused 0, failed 0)
2026-12-21T03:29:41.709043027Z info: prompt cache: 541 tokens, resumed at 0, kept 0; 63 states, 401 MiB and 0 MiB spare of 2048 MiB (hits 47, misses 164, evicted 18, refused 0, failed 0)
2026-12-21T03:29:46.197121410Z info: prompt cache: 2417 tokens, resumed at 2048, kept 0; 63 states, 401 MiB and 0 MiB spare of 2048 MiB (hits 48, misses 164, evicted 18, refused 0, failed 0)
2026-12-21T03:29:55.570352556Z info: prompt cache: learned 34816 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/60a193e36c3d7dc9, 37675008 bytes)
2026-12-21T03:29:55.966191492Z info: prompt cache: 35025 tokens, resumed at 0, kept 1; 64 states, 408 MiB and 0 MiB spare of 2048 MiB (hits 48, misses 164, evicted 18, refused 0, failed 0)
2026-12-21T03:30:00.466431143Z info: prompt cache: learned 45056 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/dd860119adf33e97, 46788608 bytes)
2026-12-21T03:30:01.875051639Z info: prompt cache: 46903 tokens, resumed at 36864, kept 1; 65 states, 414 MiB and 0 MiB spare of 2048 MiB (hits 49, misses 164, evicted 18, refused 0, failed 0)
2026-12-21T03:30:02.073491700Z info: prompt cache: 15 tokens, resumed at 0, kept 0; 65 states, 414 MiB and 0 MiB spare of 2048 MiB (hits 49, misses 165, evicted 18, refused 0, failed 0)
2026-12-21T03:30:10.499845101Z info: prompt cache: learned 114688 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/00d4af806222fdc5, 108761088 bytes)
2026-12-21T03:30:18.392397248Z info: prompt cache: 10 tokens, resumed at 0, kept 0; 65 states, 414 MiB and 0 MiB spare of 2048 MiB (hits 50, misses 166, evicted 19, refused 0, failed 0)
2026-12-21T03:30:21.790745150Z info: prompt cache: learned 122880 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/6c9faf5dc1447e58, 116051968 bytes)
2026-12-21T03:30:21.978665115Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 66 states, 420 MiB and 0 MiB spare of 2048 MiB (hits 50, misses 167, evicted 19, refused 0, failed 0)
2026-12-21T03:30:23.401410896Z info: prompt cache: 124640 tokens, resumed at 110592, kept 2; 66 states, 420 MiB and 0 MiB spare of 2048 MiB (hits 50, misses 167, evicted 19, refused 0, failed 0)
2026-12-21T03:30:23.614499956Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 66 states, 420 MiB and 0 MiB spare of 2048 MiB (hits 50, misses 168, evicted 19, refused 0, failed 0)
2026-12-21T03:30:25.141272337Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/e3a92185d3d5da22, 8511488 bytes)
2026-12-21T03:30:26.026047312Z info: prompt cache: 3887 tokens, resumed at 0, kept 1; 67 states, 427 MiB and 0 MiB spare of 2048 MiB (hits 50, misses 169, evicted 19, refused 0, failed 0)
2026-12-21T03:30:27.834230918Z info: prompt cache: 10 tokens, resumed at 0, kept 0; 67 states, 427 MiB and 0 MiB spare of 2048 MiB (hits 50, misses 170, evicted 19, refused 0, failed 0)
2026-12-21T03:30:28.578379540Z info: prompt cache: 10 tokens, resumed at 0, kept 0; 67 states, 427 MiB and 0 MiB spare of 2048 MiB (hits 50, misses 171, evicted 19, refused 0, failed 0)
2026-12-21T03:30:29.352472454Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 67 states, 427 MiB and 0 MiB spare of 2048 MiB (hits 50, misses 172, evicted 19, refused 0, failed 0)
2026-12-21T03:30:31.463448639Z info: prompt cache: 544 tokens, resumed at 0, kept 0; 67 states, 427 MiB and 0 MiB spare of 2048 MiB (hits 50, misses 173, evicted 19, refused 0, failed 0)
2026-12-21T03:30:33.520988917Z info: prompt cache: learned 116736 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/b8efbb370032ad71, 110583808 bytes)
2026-12-21T03:30:43.622544987Z info: prompt cache: learned 163840 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/268bb31f94fdd288, 152506368 bytes)
2026-12-21T03:30:44.202103377Z info: prompt cache: 164439 tokens, resumed at 157696, kept 1; 68 states, 433 MiB and 0 MiB spare of 2048 MiB (hits 52, misses 173, evicted 20, refused 0, failed 0)
2026-12-21T03:30:44.288524432Z info: prompt cache: 10 tokens, resumed at 0, kept 0; 68 states, 433 MiB and 0 MiB spare of 2048 MiB (hits 52, misses 174, evicted 20, refused 0, failed 0)
2026-12-21T03:30:46.906621616Z info: prompt cache: learned 129024 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/08a7867b2a22a53b, 121520128 bytes)
2026-12-21T03:30:47.512951057Z info: prompt cache: 129768 tokens, resumed at 114688, kept 3; 69 states, 439 MiB and 0 MiB spare of 2048 MiB (hits 52, misses 174, evicted 20, refused 0, failed 0)
2026-12-21T03:30:48.025762199Z info: prompt cache: 10 tokens, resumed at 0, kept 0; 69 states, 439 MiB and 0 MiB spare of 2048 MiB (hits 52, misses 175, evicted 20, refused 0, failed 0)
2026-12-21T03:30:48.792909989Z info: prompt cache: read 26624 learned tokens from disk
2026-12-21T03:30:49.296925899Z info: prompt cache: 27063 tokens, resumed at 26624, kept 0; 70 states, 446 MiB and 0 MiB spare of 2048 MiB (hits 53, misses 175, evicted 20, refused 0, failed 0)
2026-12-21T03:30:50.381559620Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/5974919b0cf60c0c, 8511488 bytes)
2026-12-21T03:30:51.324759441Z info: prompt cache: 3887 tokens, resumed at 0, kept 1; 71 states, 452 MiB and 0 MiB spare of 2048 MiB (hits 53, misses 176, evicted 20, refused 0, failed 0)
2026-12-21T03:30:58.627106122Z info: prompt cache: 10 tokens, resumed at 0, kept 0; 69 states, 439 MiB and 0 MiB spare of 2048 MiB (hits 54, misses 177, evicted 22, refused 0, failed 0)
2026-12-21T03:30:59.522535082Z info: prompt cache: 544 tokens, resumed at 0, kept 0; 69 states, 439 MiB and 0 MiB spare of 2048 MiB (hits 54, misses 178, evicted 22, refused 0, failed 0)
2026-12-21T03:31:01.404234374Z info: prompt cache: 15 tokens, resumed at 0, kept 0; 69 states, 439 MiB and 0 MiB spare of 2048 MiB (hits 54, misses 179, evicted 22, refused 0, failed 0)
2026-12-21T03:31:04.255560348Z info: prompt cache: learned 49152 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/70c356912f53600a, 50434048 bytes)
2026-12-21T03:31:04.540521574Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 70 states, 446 MiB and 0 MiB spare of 2048 MiB (hits 54, misses 180, evicted 22, refused 0, failed 0)
2026-12-21T03:31:05.198881983Z info: prompt cache: 49642 tokens, resumed at 36864, kept 1; 70 states, 446 MiB and 0 MiB spare of 2048 MiB (hits 54, misses 180, evicted 22, refused 0, failed 0)
2026-12-21T03:31:19.407427216Z info: prompt cache: learned 26624 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/58c704762d9a146b, 30384128 bytes)
2026-12-21T03:31:19.893907882Z info: prompt cache: 27063 tokens, resumed at 0, kept 1; 71 states, 452 MiB and 0 MiB spare of 2048 MiB (hits 54, misses 181, evicted 22, refused 0, failed 0)
2026-12-21T03:31:24.379263679Z info: prompt cache: learned 122880 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/f147b8b95a8b5ae8, 116051968 bytes)
2026-12-21T03:31:30.392890310Z info: prompt cache: learned 131072 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/ba0a69bd68415dee, 123342848 bytes)
2026-12-21T03:31:31.152223978Z info: prompt cache: 132030 tokens, resumed at 116736, kept 2; 72 states, 459 MiB and 0 MiB spare of 2048 MiB (hits 55, misses 181, evicted 23, refused 0, failed 0)
2026-12-21T03:31:34.072461126Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/11eaa638298b10d5, 8511488 bytes)
2026-12-21T03:31:35.052742201Z info: prompt cache: 3887 tokens, resumed at 0, kept 1; 73 states, 465 MiB and 0 MiB spare of 2048 MiB (hits 55, misses 183, evicted 23, refused 0, failed 0)
2026-12-21T03:31:42.914281362Z info: prompt cache: read 61440 learned tokens from disk
2026-12-21T03:31:45.479797556Z info: prompt cache: learned 65536 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/efeaece7a87708d9, 65015808 bytes)
2026-12-21T03:31:46.908024293Z info: prompt cache: 67450 tokens, resumed at 61440, kept 1; 74 states, 471 MiB and 0 MiB spare of 2048 MiB (hits 56, misses 183, evicted 24, refused 0, failed 0)
2026-12-21T03:31:53.775084996Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/eb511cfefdea0a85, 8511488 bytes)
2026-12-21T03:31:54.680751082Z info: prompt cache: 3887 tokens, resumed at 0, kept 1; 75 states, 478 MiB and 0 MiB spare of 2048 MiB (hits 56, misses 185, evicted 24, refused 0, failed 0)
2026-12-21T03:32:06.051401397Z info: prompt cache: learned 163840 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/8be254d40fe9bff2, 152506368 bytes)
2026-12-21T03:32:06.895385772Z info: prompt cache: 165147 tokens, resumed at 157696, kept 1; 76 states, 484 MiB and 0 MiB spare of 2048 MiB (hits 57, misses 185, evicted 24, refused 0, failed 0)
2026-12-21T03:32:12.628549474Z info: prompt cache: learned 34816 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/888bd98a4ecb38ab, 37675008 bytes)
2026-12-21T03:32:13.043047977Z info: prompt cache: 35025 tokens, resumed at 0, kept 3; 76 states, 484 MiB and 0 MiB spare of 2048 MiB (hits 57, misses 185, evicted 25, refused 0, failed 0)
2026-12-21T03:32:14.225333015Z info: prompt cache: 10013 tokens, resumed at 8192, kept 0; 76 states, 484 MiB and 0 MiB spare of 2048 MiB (hits 58, misses 185, evicted 25, refused 0, failed 0)
2026-12-21T03:32:19.329783494Z info: prompt cache: 15 tokens, resumed at 0, kept 0; 76 states, 484 MiB and 0 MiB spare of 2048 MiB (hits 58, misses 186, evicted 25, refused 0, failed 0)
2026-12-21T03:32:21.438201518Z info: prompt cache: 127 tokens, resumed at 0, kept 0; 75 states, 478 MiB and 0 MiB spare of 2048 MiB (hits 59, misses 187, evicted 26, refused 0, failed 0)
2026-12-21T03:32:24.181104938Z info: prompt cache: learned 45056 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/09848c59d2a600bb, 46788608 bytes)
2026-12-21T03:32:27.202411736Z info: prompt cache: learned 49152 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/9f63863412e4c66b, 50434048 bytes)
2026-12-21T03:32:28.461466616Z info: prompt cache: 50419 tokens, resumed at 36864, kept 2; 77 states, 490 MiB and 0 MiB spare of 2048 MiB (hits 59, misses 187, evicted 26, refused 0, failed 0)
2026-12-21T03:32:29.579159461Z info: prompt cache: 10048 tokens, resumed at 8192, kept 0; 77 states, 490 MiB and 0 MiB spare of 2048 MiB (hits 60, misses 187, evicted 26, refused 0, failed 0)
2026-12-21T03:32:31.557053463Z info: prompt cache: learned 67584 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/018c860db0be9420, 66838528 bytes)
2026-12-21T03:32:31.873434626Z info: prompt cache: 67757 tokens, resumed at 65536, kept 1; 78 states, 497 MiB and 0 MiB spare of 2048 MiB (hits 61, misses 187, evicted 26, refused 0, failed 0)
2026-12-21T03:32:36.926489829Z info: prompt cache: learned 67584 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/680a69903429b3e1, 66838528 bytes)
2026-12-21T03:32:37.339542982Z info: prompt cache: 67864 tokens, resumed at 65536, kept 1; 77 states, 490 MiB and 0 MiB spare of 2048 MiB (hits 62, misses 187, evicted 28, refused 0, failed 0)
2026-12-21T03:32:40.473228158Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/e80afa1e80b09d0c, 8511488 bytes)
2026-12-21T03:32:40.974164655Z info: prompt cache: 2442 tokens, resumed at 0, kept 1; 77 states, 490 MiB and 0 MiB spare of 2048 MiB (hits 62, misses 188, evicted 29, refused 0, failed 0)
2026-12-21T03:32:42.587190154Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 77 states, 490 MiB and 0 MiB spare of 2048 MiB (hits 62, misses 189, evicted 29, refused 0, failed 0)
2026-12-21T03:32:43.708608282Z info: prompt cache: 132632 tokens, resumed at 131072, kept 0; 77 states, 490 MiB and 0 MiB spare of 2048 MiB (hits 63, misses 189, evicted 29, refused 0, failed 0)
2026-12-21T03:32:56.977623819Z info: prompt cache: learned 69632 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/d8c72a6acdbb56ca, 68661248 bytes)
2026-12-21T03:32:57.573528310Z info: prompt cache: 70347 tokens, resumed at 65536, kept 1; 78 states, 497 MiB and 0 MiB spare of 2048 MiB (hits 64, misses 190, evicted 29, refused 0, failed 0)
2026-12-21T03:33:03.679755855Z info: prompt cache: 15 tokens, resumed at 0, kept 0; 77 states, 490 MiB and 0 MiB spare of 2048 MiB (hits 64, misses 191, evicted 30, refused 0, failed 0)
2026-12-21T03:33:06.959922129Z info: prompt cache: learned 26624 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/06e8e7726a2c5be7, 30384128 bytes)
2026-12-21T03:33:07.454924119Z info: prompt cache: 27063 tokens, resumed at 0, kept 2; 78 states, 497 MiB and 0 MiB spare of 2048 MiB (hits 64, misses 191, evicted 30, refused 0, failed 0)
2026-12-21T03:33:11.693260475Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/54899688c1b8d06d, 8511488 bytes)
2026-12-21T03:33:12.601542566Z info: prompt cache: 3887 tokens, resumed at 0, kept 1; 79 states, 503 MiB and 0 MiB spare of 2048 MiB (hits 64, misses 193, evicted 30, refused 0, failed 0)
2026-12-21T03:33:18.093222418Z info: prompt cache: learned 14336 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/9f3cbf47143deca0, 19447808 bytes)
2026-12-21T03:33:18.770022800Z info: prompt cache: 15410 tokens, resumed at 0, kept 2; 80 states, 510 MiB and 0 MiB spare of 2048 MiB (hits 64, misses 193, evicted 30, refused 0, failed 0)
2026-12-21T03:33:21.488232253Z info: prompt cache: 10 tokens, resumed at 0, kept 0; 79 states, 503 MiB and 0 MiB spare of 2048 MiB (hits 65, misses 194, evicted 31, refused 0, failed 0)
2026-12-21T03:33:25.027389501Z info: prompt cache: learned 131072 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/b0b039f75028396e, 123342848 bytes)
2026-12-21T03:33:26.007299814Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/c25d6add1e694eb6, 8511488 bytes)
2026-12-21T03:33:26.893247467Z info: prompt cache: 3887 tokens, resumed at 0, kept 1; 81 states, 516 MiB and 0 MiB spare of 2048 MiB (hits 65, misses 195, evicted 31, refused 0, failed 0)
2026-12-21T03:33:28.305800848Z info: prompt cache: 132971 tokens, resumed at 122880, kept 2; 81 states, 516 MiB and 0 MiB spare of 2048 MiB (hits 65, misses 195, evicted 31, refused 0, failed 0)
2026-12-21T03:33:32.020251928Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 81 states, 516 MiB and 0 MiB spare of 2048 MiB (hits 65, misses 196, evicted 31, refused 0, failed 0)
2026-12-21T03:33:34.061133251Z info: prompt cache: 14 tokens, resumed at 0, kept 0; 80 states, 510 MiB and 0 MiB spare of 2048 MiB (hits 66, misses 197, evicted 32, refused 0, failed 0)
2026-12-21T03:33:38.080753952Z info: prompt cache: learned 55296 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/c5562018a2ad230a, 55902208 bytes)
2026-12-21T03:33:38.760122493Z info: prompt cache: 56307 tokens, resumed at 45056, kept 1; 81 states, 516 MiB and 0 MiB spare of 2048 MiB (hits 66, misses 197, evicted 32, refused 0, failed 0)
2026-12-21T03:33:44.253098549Z info: prompt cache: learned 67584 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/864922c7d1c4b03c, 66838528 bytes)
2026-12-21T03:33:47.376836752Z info: prompt cache: learned 69632 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/fd814acbaf5e1fe5, 68661248 bytes)
2026-12-21T03:33:48.204489766Z info: prompt cache: 71065 tokens, resumed at 65536, kept 2; 83 states, 529 MiB and 0 MiB spare of 2048 MiB (hits 67, misses 198, evicted 32, refused 0, failed 0)
2026-12-21T03:33:51.789519915Z info: prompt cache: learned 14336 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/e6072ca333325b68, 19447808 bytes)
2026-12-21T03:33:52.609072543Z info: prompt cache: 15891 tokens, resumed at 0, kept 3; 84 states, 535 MiB and 0 MiB spare of 2048 MiB (hits 67, misses 198, evicted 32, refused 0, failed 0)
2026-12-21T03:33:55.370106219Z info: prompt cache: learned 2048 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/02e84a40198654eb, 8511488 bytes)
2026-12-21T03:33:56.267587182Z info: prompt cache: 3887 tokens, resumed at 0, kept 1; 84 states, 535 MiB and 0 MiB spare of 2048 MiB (hits 67, misses 199, evicted 33, refused 0, failed 0)
2026-12-21T03:34:03.603812696Z info: prompt cache: learned 49152 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/8c4a26617c22994d, 50434048 bytes)
2026-12-21T03:34:04.123017654Z info: prompt cache: 541 tokens, resumed at 0, kept 0; 83 states, 529 MiB and 0 MiB spare of 2048 MiB (hits 68, misses 200, evicted 35, refused 0, failed 0)
2026-12-21T03:34:06.027068650Z info: prompt cache: learned 69632 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/6db3d10e0876e6ed, 68661248 bytes)
2026-12-21T03:34:07.061689617Z info: prompt cache: 71322 tokens, resumed at 67584, kept 1; 84 states, 535 MiB and 0 MiB spare of 2048 MiB (hits 69, misses 200, evicted 35, refused 0, failed 0)
2026-12-21T03:34:13.388425814Z info: prompt cache: learned 59392 tokens to disk (/home/joseyarashio/.cache/dsv41-nvme-imprint-1214/00000000564b5344/ed1ffc5ddc0c92c7, 59547648 bytes)
2026-12-21T03:34:14.052896281Z info: prompt cache: 60448 tokens, resumed at 45056, kept 3; 84 states, 535 MiB and 0 MiB spare of 2048 MiB (hits 69, misses 200, evicted 36, refused 0, failed 0)
2026-12-21T03:34:14.166130804Z info: prompt cache: read 14336 learned tokens from disk
2026-12-21T03:34:14.656986593Z info: prompt cache: 14823 tokens, resumed at 14336, kept 0; 85 states, 541 MiB and 0 MiB spare of 2048 MiB (hits 70, misses 200, evicted 36, refused 0, failed 0)
2026-12-21T03:35:47.705845447Z info: prompt cache: 15 tokens, resumed at 0, kept 0; 85 states, 541 MiB and 0 MiB spare of 2048 MiB (hits 70, misses 201, evicted 36, refused 0, failed 0)
2026-12-21T03:35:47.832578113Z info: prompt cache: 15 tokens, resumed at 0, kept 0; 85 states, 541 MiB and 0 MiB spare of 2048 MiB (hits 70, misses 202, evicted 36, refused 0, failed 0)
2026-12-21T03:35:47.955433392Z info: prompt cache: 15 tokens, resumed at 0, kept 0; 85 states, 541 MiB and 0 MiB spare of 2048 MiB (hits 70, misses 203, evicted 36, refused 0, failed 0)
2026-12-21T03:35:48.077225041Z info: prompt cache: 15 tokens, resumed at 0, kept 0; 85 states, 541 MiB and 0 MiB spare of 2048 MiB (hits 70, misses 204, evicted 36, refused 0, failed 0)
2026-12-21T03:35:48.203279723Z info: prompt cache: 15 tokens, resumed at 0, kept 0; 85 states, 541 MiB and 0 MiB spare of 2048 MiB (hits 70, misses 205, evicted 36, refused 0, failed 0)
2026-12-21T03:35:49.909167085Z info: prompt cache: 7 tokens, resumed at 0, kept 0; 81 states, 516 MiB and 0 MiB spare of 2048 MiB (hits 70, misses 207, evicted 40, refused 0, failed 0)

## 6. Amended gates (committed af3f045, 11:40, AFTER seeing this run's data, BEFORE any rerun)
# Predeclared gates (committed before any p25 run; reviewers Fable 5.2 + Astra 6.3 asked for rules fixed in advance)

Applies to every run from p25 on. Thresholds are relative to the run's own measurements or to the engine's own
state counts; no slot counts.

## G1 correctness (hard)
- repro_recall_clobber.py: GREEN on every run (restart before each).
- S8 fingerprint: 0 wrong among rows with cached_tokens > 0, and 0 wrong among cold rows.
- S4 no-tools DSML among valid rows: 0 (finish=length rows without content are reported separately, not counted).
- Fault injection (TF_DS_RECALL_FAULT = load | restore | restore_late on rank 1, r0restore on rank 0): the faulted
  request's answer equals truth, the next request on the same prefix is warm and correct, both containers'
  RestartCount unchanged, a fail-closed line logged by rank 0.

## G2 rank-local state round trip (hard)
- TF_DS_RECALL_VERIFY on rank 1: every restore_verify line of a recalled state on the candidate has same=true.
- Sensitivity: the same test on the nostate ablation must produce at least one same=false (else the check is blind
  and G2 is reported as UNVERIFIED, not PASS).

## G3 ownership / leak (hard) — amended 2026-12-21 11:45, before the p25 main rerun
Original rule (first p25 stage, p25_stage_20261221_1052): every rank1_held line <= max rank 0 state count within
+-5 s. It FAILED there (7 lines) and that result stands for that run. Why the rule was wrong: rank 0 evicts several
states in one pass and logs its count once after; rank 1 logs at every single drop, so the first lines of a drop burst
are above rank 0's final count by design; and a window with no rank 0 line counted as max 0.
Amended rule (applies to the rerun and later):
- Group rank1_held lines into drop bursts (lines < 0.5 s apart). At the end of every burst, rank 1's kept count is <=
  the state count in rank 0's next prompt-cache line (rank 0 may add a state in that pass; rank 1 may not be ahead).
- Plus: the last burst's count after the load stops is <= rank 0's last state count.
- Note: this rule was written after seeing the first run's data, so only the rerun tests it.
- The last rank1_held line after the load stops has staged = 0.
## G4 memory (reported; hard only on the second clause)
- PASS: Node1 MemAvailable min >= 3.0 GiB and swap growth < 64 MiB.
- CONDITIONAL: min < 3.0 GiB for <= 3 s in total, min >= 2.8 GiB, swap growth < 64 MiB, and every second below
  3.0 GiB is within 2 s of a rank 0 'learned N tokens to disk' line. Reported as "memory gate not passed
  (conditional: learn-write dip)", never as PASS.
- FAIL: anything else.

## G5 latency (reported)
- Restore and recall waits from the log-only timing lines: p50 / p90 / max per kind.
- P0 probes and burst P0 rejections reported separately; a burst P0 429 is listed, not hidden by probe counts.


## 7. Proposal
- Keep this run's G3 as FAIL (recorded), p24 stays serving (it was restored automatically).
- Rerun only the 20-min main load on p25 + TF_DS_RECALL_VERIFY (S8 on) scored with the amended G3; G1 repro/faults and G2 carried from this run (same binaries 9ea34149/4a6ef180 and 9489355b/9feb4e76).
- If the rerun passes every hard gate, p25 stays serving; then the recall edge-case runner (shared / two_recalls / live_writer / cutin / pool_pressure on p25 with VERIFY, base0 control on shared and two_recalls).

## 8. Engine diff d420189a99..668e255858 (dsv41 family, truncated at 45 KB)
```diff
diff --git a/zig/src/families/dsv41/lanes.zig b/zig/src/families/dsv41/lanes.zig
index 6939a39848..aa0738abaa 100644
--- a/zig/src/families/dsv41/lanes.zig
+++ b/zig/src/families/dsv41/lanes.zig
@@ -276,7 +276,10 @@ const Lane = struct {
 extern "c" fn exp(x: f64) f64;
 
 pub const DSKV_MAGIC: u32 = 0x564b5344; // "DSKV"
-pub const DSKV_VERSION: u32 = 1;
+/// 2 (p24-ack): states learned by earlier builds may hold rows another request's recall wrote over (a pass resumed a
+/// state whose rows a disk recall had clobbered, then kept and learned a longer prefix of them); version 1 files fail
+/// the read (forgotten, learned again on use). The header's part sizes are checked too (rank 1 now uses its part A).
+pub const DSKV_VERSION: u32 = 2;
 
 pub fn snapPath(buf: []u8, dir: []const u8, key: u64, rank: u32) ![:0]const u8 {
     return std.fmt.bufPrintSentinel(buf, "{s}/{x:0>16}.r{d}.bin", .{ dir, key, rank }, 0);
@@ -349,10 +352,12 @@ pub const Lanes = struct {
     next_snap: u64 = 1,
     fill: ?Fill = null, // the prompt pass that runs in pieces between rounds, from its next chunk
     paused: ?Fill = null, // the pass a short prompt cut into (lanes' cut_in), resumed by its next piece
+    fault: RecallFault = .none, // TF_DS_RECALL_FAULT (tests only)
     rows: redraw.Rows = .{}, // the logits rows a redraw may read (structured output)
 
     pub fn init(gpa: std.mem.Allocator, m: *Model) Lanes {
-        var ln: Lanes = .{ .gpa = gpa, .m = m, .peer = if (m.world > 1) m.peer() else null };
+        var ln: Lanes = .{ .gpa = gpa, .m = m, .peer = if (m.world > 1) m.peer() else null, .fault = recallFault() };
+        if (ln.fault != .none) std.log.warn("dsv41: TF_DS_RECALL_FAULT={s}: a test build setting, recalls fail on purpose", .{@tagName(ln.fault)});
         // the round costs by rows: ROUND_MS[min(rows, len) - 1] (the served table, or TF_DS_ROUND_MS)
         const t = m.round_ms;
         for (&ln.wc, 0..) |*c, i| c.* = .{ .width = @intCast(i + 1), .ms = t[@min(i, t.len - 1)] };
@@ -681,14 +686,20 @@ pub const Lanes = struct {
                 try self.flush();
             }
             var restored = true;
+            const recalled = sn.staged_b != null;
+            const t_r0 = m.now();
             self.restoreKept(sn, slot, base, size) catch |err| {
                 std.log.warn("dsv41: restoring a kept state of {d} tokens failed on rank 0 ({s}); the prompt runs from 0", .{ sn.at, @errorName(err) });
                 restored = false;
             };
-            if (asked and !try peerAcks(m.followers())) {
+            const t_r1 = m.now();
+            if (asked and !(peerAcks(m.followers()) catch |err| linkLost(err))) {
                 std.log.warn("dsv41: a follower could not restore a kept state of {d} tokens; the prompt runs from 0", .{sn.at});
                 restored = false;
             }
+            // log only: how long a restore holds the scheduler (rank 0's own part, then the wait for the followers' acks);
+            // a recalled state imports its rows here on every rank
+            std.log.info("dsv41: restore {d} tokens ({s}) rank0 {d} us, follower wait {d} us", .{ sn.at, if (recalled) "recalled" else if (base != sn.base) "copied" else "in place", (t_r1 - t_r0) / 1000, (m.now() - t_r1) / 1000 });
             if (restored) {
                 start = sn.at;
                 s.cached = @intCast(sn.at);
@@ -726,6 +737,7 @@ pub const Lanes = struct {
             sn.staged_b = null;
             sn.base = base;
             sn.end = base + size;
+            if (self.fault == .r0restore) return error.InjectedFault; // the rows written, the slot's own part not
         } else if (base != sn.base) {
             try m.copyExtent(sn.base, base, sn.at);
         }
@@ -1049,10 +1061,7 @@ pub const Lanes = struct {
         const sn: *Snap = @ptrCast(@alignCast(saved));
         const i = std.mem.indexOfScalar(*Snap, self.snaps.items, sn) orelse return;
         _ = self.snaps.orderedRemove(i);
-        if (self.begin(.snap_drop) catch false) {
-            self.wire.int(self.gpa, u64, sn.id) catch {};
-            self.flush() catch |err| std.log.err("dsv41: rank 1 kept a dropped prompt state: {s}", .{@errorName(err)});
-        }
+        self.sendDrop(sn.id);
         if (sn.staged_a) |a| self.gpa.free(a);
         if (sn.staged_b) |b| self.gpa.free(b);
         if (sn.staged_a == null) sn.buf.free();
@@ -1137,7 +1146,7 @@ pub const Lanes = struct {
 
         var header: [1024]u32 = undefined;
         var n = std.c.pread(fd, std.mem.sliceAsBytes(&header).ptr, 4096, 0);
-        if (n != 4096 or header[0] != DSKV_MAGIC or header[1] != DSKV_VERSION or header[4] != at) return error.SnapshotRead;
+        if (n != 4096 or header[0] != DSKV_MAGIC or header[1] != DSKV_VERSION or header[4] != at or header[5] != @as(u32, @truncate(a_bytes)) or header[6] != @as(u32, @truncate(b_bytes))) return error.SnapshotRead;
 
         // the followers read their halves while this rank reads its own; each answers whether it holds its half, and
         // a state a rank does not hold is not recalled (rank 0 resumes only states every rank keeps)
@@ -1155,8 +1164,9 @@ pub const Lanes = struct {
         }
         var answered = false;
         errdefer if (asked) {
-            // every follower answers once, held or not; then any half one holds goes
-            if (!answered) _ = peerAcks(self.m.followers()) catch false;
+            // every follower answers once, held or not (read here unless the answers were already taken or tried);
+            // then any half one holds goes
+            if (!answered) _ = peerAcks(self.m.followers()) catch |err| linkLost(err);
             self.dropOnPeers(id);
         };
 
@@ -1187,8 +1197,11 @@ pub const Lanes = struct {
         };
         var held = true;
         if (asked) {
-            held = try peerAcks(self.m.followers());
-            answered = true;
+            const t_w = self.m.now();
+            answered = true; // a failed read is never retried (the errdefer would wait for an answer already consumed)
+            held = peerAcks(self.m.followers()) catch |err| linkLost(err);
+            // log only: how long rank 0 waits for the followers' halves after reading its own (a recall's added sync)
+            std.log.info("dsv41: recall {d} tokens: follower load wait {d} us", .{ at, (self.m.now() - t_w) / 1000 });
         }
         try self.snaps.append(self.gpa, sn);
         if (!held) {
@@ -1204,10 +1217,19 @@ pub const Lanes = struct {
 
     /// The followers free what they hold of state `id` (a recall that did not complete on every rank).
     fn dropOnPeers(self: *Lanes, id: u64) void {
-        if (self.begin(.snap_drop) catch false) {
-            self.wire.int(self.gpa, u64, id) catch {};
-            self.flush() catch |err| std.log.err("dsv41: rank 1 kept a dropped prompt state: {s}", .{@errorName(err)});
-        }
+        self.sendDrop(id);
+    }
+
+    /// snap_drop to the followers: the whole frame, or the link is lost (a half-built frame after `begin` took its step
+    /// would put the ranks out of step; a drop that cannot be sent leaves a follower's state rank 0 no longer tracks)
+    fn sendDrop(self: *Lanes, id: u64) void {
+        const sent = blk: {
+            if (!(self.begin(.snap_drop) catch |err| break :blk err)) return;
+            self.wire.int(self.gpa, u64, id) catch |err| break :blk err;
+            self.flush() catch |err| break :blk err;
+            return;
+        };
+        linkLost(sent);
     }
 
     pub fn snapForgetFn(ptr: *anyopaque, dir: [:0]const u8, key: u64) void {
@@ -1259,19 +1281,66 @@ fn peerAcks(links: []const ?link.Link) !bool {
     return all;
 }
 
+/// The link to a follower broke or went out of step while the ranks were mid-primitive (an answer could not be read, a
+/// frame could not be sent whole): the ranks' states are no longer known to match, so this rank stops instead of serving
+/// on (the container restarts, rank 1 follows it, and the cluster watchdog checks the pair). Recoverable failures (a
+/// follower's negative answer, a rank's own failed restore) never come here: they run the prompt from 0.
+fn linkLost(err: anyerror) noreturn {
+    std.log.err("dsv41: the lane link to a follower failed mid-primitive ({s}); stopping so the pair restarts in step", .{@errorName(err)});
+    std.process.exit(70);
+}
+
 /// A follower's answer to rank 0 (peerAcks).
 fn ack(peer: link.Link, ok: bool) !void {
     try peer.send(&[_]u8{@intFromBool(ok)});
 }
 
+/// A follower's held prompt states (log only): its kept parts on the device, its staged rows on the host, and their bytes.
+fn heldNote(kept: *const std.AutoHashMapUnmanaged(u64, cuda.DeviceBuffer), staged: *const std.AutoHashMapUnmanaged(u64, []u8)) void {
+    var dev: usize = 0;
+    var ki = kept.valueIterator();
+    while (ki.next()) |b| dev += b.len;
+    var host: usize = 0;
+    var si = staged.valueIterator();
+    while (si.next()) |b| host += b.len;
+    std.debug.print("{{\"rank1_held\": {{\"kept\": {d}, \"kept_mib\": {d}, \"staged\": {d}, \"staged_mib\": {d}}}}}\n", .{ kept.count(), dev >> 20, staged.count(), host >> 20 });
+}
+
+/// TF_DS_RECALL_VERIFY (tests only, log only): after a restore, slot `s`'s own state read back and compared byte for
+/// byte with the kept part it was restored from (a recalled state's part A from disk, or a kept one's): the restore
+/// round trip of this rank's part, which the answer-level repro cannot see.
+fn verifyRestored(gpa: std.mem.Allocator, m: *Model, b: cuda.DeviceBuffer, s: usize, id: u64) void {
+    const n = m.snapBytes();
+    if (b.ptr == 0 or b.len < n) return;
+    var tmp = cuda.DeviceBuffer.alloc(m.ctx.d, n) catch return;
+    defer tmp.free();
+    const want = gpa.alloc(u8, n) catch return;
+    defer gpa.free(want);
+    const got = gpa.alloc(u8, n) catch return;
+    defer gpa.free(got);
+    m.snapCopy(s, tmp.ptr, true) catch return;
+    m.stream.synchronize() catch return;
+    m.ctx.d.check(m.ctx.d.api.cuMemcpyDtoH_v2(want.ptr, b.ptr, n), "cuMemcpyDtoH") catch return;
+    m.ctx.d.check(m.ctx.d.api.cuMemcpyDtoH_v2(got.ptr, tmp.ptr, n), "cuMemcpyDtoH") catch return;
+    const same = std.mem.eql(u8, want, got);
+    var diff: usize = 0;
+    if (!same) for (want, got) |x, y| {
+        if (x != y) diff += 1;
+    };
+    std.debug.print("{{\"restore_verify\": {{\"id\": {d}, \"slot\": {d}, \"same\": {}, \"bytes\": {d}, \"differing\": {d}}}}}\n", .{ id, s, same, n, diff });
+}
+
 /// TF_DS_RECALL_FAULT (tests only): a follower refuses every snap_load ("load") or every restore of a state read back
 /// from disk ("restore"), as a failed allocation or copy would; rank 0 then prefills those prompts from 0.
-const RecallFault = enum { none, load, restore };
+/// "restore_late": a follower fails a recalled state's restore AFTER importing its rows (a partial restore: the extent
+/// written, the slot's own part not). "r0restore" (on rank 0): rank 0 fails its own part after importing the rows.
+const RecallFault = enum { none, load, restore, restore_late, r0restore };
 
 fn recallFault() RecallFault {
     const v = std.mem.span(std.c.getenv("TF_DS_RECALL_FAULT") orelse return .none);
-    if (std.mem.eql(u8, v, "load")) return .load;
-    if (std.mem.eql(u8, v, "restore")) return .restore;
+    inline for (.{ "load", "restore", "restore_late", "r0restore" }) |name| {
+        if (std.mem.eql(u8, v, name)) return @field(RecallFault, name);
+    }
     return .none;
 }
 
@@ -1289,7 +1358,7 @@ fn loadHalf(gpa: std.mem.Allocator, m: *Model, kept: *std.AutoHashMapUnmanaged(u
     const a_bytes = m.snapBytes();
     const b_bytes = model.Model.planeBBytes(at);
     var header: [1024]u32 = undefined;
-    if (std.c.pread(fd, std.mem.sliceAsBytes(&header).ptr, 4096, 0) != 4096 or header[0] != DSKV_MAGIC or header[1] != DSKV_VERSION or header[4] != at) return error.SnapshotRead;
+    if (std.c.pread(fd, std.mem.sliceAsBytes(&header).ptr, 4096, 0) != 4096 or header[0] != DSKV_MAGIC or header[1] != DSKV_VERSION or header[4] != at or header[5] != @as(u32, @truncate(a_bytes)) or header[6] != @as(u32, @truncate(b_bytes))) return error.SnapshotRead;
     const host_a = try gpa.alloc(u8, a_bytes);
     defer gpa.free(host_a);
     const rows = try gpa.alloc(u8, b_bytes);
@@ -1315,6 +1384,7 @@ fn restoreHalf(gpa: std.mem.Allocator, m: *Model, kept: *std.AutoHashMapUnmanage
     if (rows) |r| {
         if (fault == .restore) return error.InjectedFault;
         try m.importExtent(to, at, r);
+        if (fault == .restore_late) return error.InjectedFault; // the rows written, the slot's own part not
     } else if (from != to) try m.copyExtent(from, to, at);
     try m.snapCopy(s, b.ptr, false);
 }
@@ -1355,6 +1425,8 @@ pub fn follow(gpa: std.mem.Allocator, m: *Model) !void {
         while (si.next()) |b| gpa.free(b.*);
         staged.deinit(gpa);
     }
+    var drops: u64 = 0;
+    const verify = std.c.getenv("TF_DS_RECALL_VERIFY") != null; // tests only: compare each restored slot part with its kept part
     const fault = recallFault();
     if (fault != .none) std.debug.print("{{\"recall_fault\": \"{s}\"}}\n", .{@tagName(fault)});
     while (true) {
@@ -1502,6 +1574,7 @@ pub fn follow(gpa: std.mem.Allocator, m: *Model) !void {
                     try ack(peer, false);
                     continue;
                 };
+                if (verify) verifyRestored(gpa, m, kept.get(id).?, s, id);
                 try ack(peer, true);
             },
             .snap_drop => {
@@ -1511,6 +1584,8 @@ pub fn follow(gpa: std.mem.Allocator, m: *Model) !void {
                     if (b.ptr != 0) b.free();
                 }
                 if (staged.fetchRemove(id)) |kv| gpa.free(kv.value);
+                drops += 1;
+                heldNote(&kept, &staged); // every drop (log only): a leak shows as counts that outgrow rank 0's states
             },
             .snap_persist => {
                 const id = try r.int(u64);
@@ -1741,9 +1816,10 @@ test "followers answer a recall or a restore: one refusal makes rank 0 run the p
     try ack(.{ .fd = b[1] }, true);
     try std.testing.expect(try peerAcks(&r0));
     try ack(.{ .fd = a[1] }, false);
-    try ack(.{ .fd = b[1] }, true);
+    try ack(.{ .fd = b[1] }, false);
     try std.testing.expect(!try peerAcks(&r0));
-    // both answers were read: the next ones are the next primitive's
+    // both answers were read (an early return would leave the second false for the next round): the next ones are
+    // the next primitive's
     try ack(.{ .fd = a[1] }, true);
     try ack(.{ .fd = b[1] }, true);
     try std.testing.expect(try peerAcks(&r0));
@@ -1783,3 +1859,17 @@ test "a follower's restore of a state it holds no part of is refused, and its st
     try std.testing.expectEqual(@as(u32, 0), staged.count());
     try std.testing.expect(kept.contains(5));
 }
+
+test "a malformed answer is an error (the caller treats the link as lost), not a negative answer" {
+    var a: [2]c_int = undefined;
+    try std.testing.expectEqual(@as(c_int, 0), std.c.socketpair(std.c.AF.UNIX, std.c.SOCK.STREAM, 0, &a));
+    defer for (a) |fd| {
+        _ = std.c.close(fd);
+    };
+    const r0 = [_]?link.Link{.{ .fd = a[0] }};
+    try (link.Link{ .fd = a[1] }).send(&[_]u8{ 1, 1 });
+    try std.testing.expectError(error.FrameTooLong, peerAcks(&r0));
+    _ = std.c.close(a[1]);
+    a[1] = -1;
+    try std.testing.expectError(error.PeerDown, peerAcks(&r0));
+}
diff --git a/zig/src/families/dsv41/prompt2d.zig b/zig/src/families/dsv41/prompt2d.zig
index d792bd678e..601ec1d35d 100644
--- a/zig/src/families/dsv41/prompt2d.zig
+++ b/zig/src/families/dsv41/prompt2d.zig
@@ -52,9 +52,43 @@ pub const Fan = struct {
         } else {
             f.links[0] = try Link.connect(io, ip, port + @as(u16, @intCast(rank - 1)), 300);
         }
+        try f.handshake(rank);
         return f;
     }
 
+    /// The lane wire's version, checked once per link before anything else: a rank 0 and a follower built from
+    /// different wire versions (e.g. one that answers snap_load/snap_restore and one that does not) refuse to start
+    /// instead of waiting forever for an answer or reading a stray byte as a frame. Bump on any change to the frames
+    /// rank 0 and a follower exchange (lanes.Kind, their fields, or an answer).
+    pub const wire_version: u32 = 2; // 2: followers answer snap_load and snap_restore (p24-ack)
+
+    fn handshake(f: *const Fan, rank: u32) !void {
+        const magic: u32 = 0x57565344; // "DSVW"
+        var mine: [8]u8 = undefined;
+        std.mem.writeInt(u32, mine[0..4], magic, .little);
+        std.mem.writeInt(u32, mine[4..8], wire_version, .little);
+        if (rank == 0) {
+            for (f.links) |l| if (l) |x| {
+                try x.send(&mine);
+                try checkPeer(x);
+            };
+        } else {
+            const x = f.links[0].?;
+            try checkPeer(x);
+            try x.send(&mine);
+        }
+    }
+
+    fn checkPeer(x: Link) !void {
+        var buf: [8]u8 = undefined;
+        const got = try x.recv(&buf);
+        const theirs: u32 = if (got.len == 8 and std.mem.readInt(u32, got[0..4], .little) == 0x57565344) std.mem.readInt(u32, got[4..8], .little) else 1;
+        if (theirs != wire_version) {
+            std.debug.print("dsv41: the peer rank speaks lane wire version {d}, this one {d}: build both ranks from the same commit\n", .{ theirs, wire_version });
+            return error.WireVersionMismatch;
+        }
+    }
+
     pub fn close(f: *Fan) void {
         for (&f.links) |*l| {
             if (l.*) |*x| x.close();
@@ -254,3 +288,30 @@ test "a node's split: TP over two, the 2D split over four" {
     try std.testing.expectEqual(plan.Split{ .rank = 1, .world = 2, .pair = 1 }, try split(3, 4));
     try std.testing.expectError(error.UnsupportedWorld, split(0, 3));
 }
+
+test "ranks built from different lane wire versions refuse to link" {
+    var a: [2]c_int = undefined;
+    try std.testing.expectEqual(@as(c_int, 0), std.c.socketpair(std.c.AF.UNIX, std.c.SOCK.STREAM, 0, &a));
+    defer for (a) |fd| {
+        _ = std.c.close(fd);
+    };
+    // a follower that speaks an older wire (no handshake: its first frame is NCCL's id) is refused by rank 0
+    const old_follower: Link = .{ .fd = a[1] };
+    var id: [128]u8 = @splat(7);
+    try old_follower.send(&id);
+    try std.testing.expectError(error.FrameTooLong, Fan.checkPeer(.{ .fd = a[0] }));
+    // the same version links
+    var b: [2]c_int = undefined;
+    try std.testing.expectEqual(@as(c_int, 0), std.c.socketpair(std.c.AF.UNIX, std.c.SOCK.STREAM, 0, &b));
+    defer for (b) |fd| {
+        _ = std.c.close(fd);
+    };
+    var mine: [8]u8 = undefined;
+    std.mem.writeInt(u32, mine[0..4], 0x57565344, .little);
+    std.mem.writeInt(u32, mine[4..8], Fan.wire_version, .little);
+    try (Link{ .fd = b[1] }).send(&mine);
+    try Fan.checkPeer(.{ .fd = b[0] });
+    std.mem.writeInt(u32, mine[4..8], Fan.wire_version + 1, .little);
+    try (Link{ .fd = b[1] }).send(&mine);
+    try std.testing.expectError(error.WireVersionMismatch, Fan.checkPeer(.{ .fd = b[0] }));
+}

```
