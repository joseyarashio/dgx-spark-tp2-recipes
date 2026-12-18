# Round 2：DeepSeek-V4.1 TP2 冷 prefill 各階段 GPU 時間分解（2026-12-18）

## 做法
- 引擎原始碼：TensorFold-p20 @0d2b0be1b4（`git archive` 匯出到 `~/.cache/round2-profile/src`，沒有在原 repo commit 也沒有建置）。
  dsv41 prefill 相關的原始碼（prompt/model/round/lanes/exl3_*/comm/tri_markov.zig）與 prod rank1 binary 的來源 tree 逐檔 md5 相同。
- Binary：`tf-dsv41-lanes` md5 `114dae2d`，用 `zig build tf-dsv41-lanes -Doptimize=fast -Dfatbins=.../fatbins -p ~/.cache/round2-profile/out` 建置。
  只改了兩個地方，都只是加 log：`lanes_main.round2.patch`（每個 request 完成後印出 PhaseTimer 累計值；rank1 印總和）、`build_cuda.round2.patch`（加一個單獨的 build step）。
  Node2 上用的是同一個 binary，副本放在 `/home/joseyarashio/.cache/round2-profile/tf-dsv41-lanes`。
- 執行方式：`--profile 2`（PhaseTimer：在 main stream 的每個 phase 結尾記 cudaEvent，每個 chunk 結束時 sync）。
  兩個 rank 都在臨時容器 `dsv41-prof-r0/r1`（`docker run --rm`）裡跑，docker 參數、env 和 lanes 參數都比照 start-dsv41.sh、rank0.sh、rank1.sh：
  `--pool 2097152 --graphs 1 --side 1 --prefetch 1 --aio 1 --streams 8`、engram、token-map、vision-bias、RDMA，GID 3。`--parallel 1`，沒有 `--learn`。見 `run_prof.sh`。
- Prompt：`mkreq.py` 用 prod 的 `/tokenize`（套 chat template）產生，開頭放唯一 nonce，所以一定是冷的（lanes 本身也沒有 prompt cache）。
  50K 為 49,859 tok ×2 reps，100K 為 99,973 tok ×2 reps，max_tokens 1。另外 nsys 那幾次各再跑 50K ×1，共 3 次。
- Chunk：`model.zig:34 chunk_rows = 2048`。實測 50K 是 50 chunks / 99,718 tok（平均 1,994 rows），100K 是 98 chunks / 199,946 tok（平均 2,040 rows）。
- 重要的結構事實（nsys instance 數驗證過）：冷 prefill 的每個 chunk 只跑前 20 層（encoder half）。只有最後一個 chunk 會在 `li == layers/2` 的 replayCut 之後，對最後 128 個 window row 再跑後 20 層。
  證據：`grouped_mma_kernel` n=520 = 24×20 + 1×40（25 chunks）；NCCL AllGather n=1093 ≈ 24×20×2 + 40×2 + 50（engram exchange）+ 3。

## 結果：PhaseTimer，ms / 1K prompt tokens（raw：`raw/p50k_rank{0,1}.log`、`raw/p100k_rank{0,1}.log`，彙整在 `analysis.txt` / `summary.json`）
PhaseTimer 合計涵蓋 lanes prefill wall time 的 99.7%；PhaseTimer 合計 469.0 vs `prefill_ms` 23,452.5 / 49.859K = 470.4 ms/1K。

50K（2 reps，tok/s 2118 / 2133）：
1. moe：rank0 245.4（52.3%）/ rank1 248.8（53.1%）
2. attn：110.1（23.5%）/ 109.8（23.4%）
3. gather_m：26.8（5.7%）/ 22.7（4.8%）
4. gather_a：22.7（4.8%）/ 23.2（4.9%）
5. mix_ffn：21.8（4.7%）/ 22.2（4.7%）
6. mix_attn：21.0（4.5%）/ 21.2（4.5%）
7. engram：20.8（4.4%）/ 20.8（4.4%）
8. embed：0.2，head：0.0
- 合計：469.0 / 468.9 ms/1K。gather_a+gather_m 為 49.5 ms/1K = 10.6%（rank0）/ 45.9 = 9.8%（rank1）。

100K（2 reps，tok/s 2084 / 2039）：
1. moe：243.7（50.4%）/ 248.2（51.3%）
2. attn：124.5（25.7%）/ 126.2（26.1%）。比 50K 多約 15 ms/1K，因為 context 更長，sparse attn / indexer 的成本上升。
3. gather_m：27.4（5.7%）/ 22.6（4.7%）
4. gather_a：24.1（5.0%）/ 22.0（4.6%）
5. mix_ffn 21.9 / 22.1，mix_attn 21.2 / 21.4，engram 20.7 / 20.8
- 合計：483.7 / 483.7 ms/1K。gather_a+m 為 10.7%（rank0）/ 9.2%（rank1）。

nsys 那三次 50K 的 PhaseTimer 合計為 469.1 / 488.2 / 475.2 ms/1K，與上面一致（nsys2 的 flush 開銷較大）。

rank0 的 gather_m 比 rank1 大約 4 ms/1K，而 rank1 的 moe 比 rank0 慢約 3.4 ms/1K。所以 gather 時間裡有一部分是 rank skew 造成的等待，不全是線路傳輸。

## nsys kernel top（rank0，50K ×1；`raw/p50k_nsys3_rank0_cuda_gpu_kern_sum.csv`、`.nsys-rep`、`.sqlite`）
- GPU kernel 合計 23,375 ms，kernel 的時間跨度 24,214 ms，全部在單一 stream（id 13）上，GPU busy 約 96.5%。
- 分桶（ms/1K，佔比）：
  - experts（grouped_mma + grouped_rows + rot_in<bf16> + down_combine + gateup_epilogue + group_place）：233.3（49.8%）
  - dense linear（Triton `_gemm` 49.2 + rot_in 10.4 + unpack<10,2> 9.1 + unpack<8,2>）：69.2（14.8%）
  - NCCL `AllGather_RING_LL`（TP gathers 加 engram exchange）：60.6（12.9%）
  - `_hc_*` mixes：45.2（9.6%）
  - attention / indexer / topk / rope：43.9（9.4%）
  - cutlass f32 sgemm：7.9（1.7%）
  - 其他：8.8
- Top 5 kernel：
  - `grouped_mma_kernel<2,2,10,1,4>`：27.7%，129.7 ms/1K，avg 12.4 ms ×520
  - `grouped_rows_kernel`：13.8%，64.8 ms/1K
  - `ncclDevKernel_AllGather_RING_LL`：12.9%，60.6 ms/1K，×1093，p50 2.22 ms，p90 3.81 ms，約 39 次 ≥10 ms
  - `_gemm`：10.5%，49.2 ms/1K，×4400
  - `_hc_mix_pf`：6.8%
- 每次 TP gather 是 f32 n×5120 = 2048×5120×4 ≈ 42 MB/rank。p50 2.22 ms 換算約 150 Gbps（推算值，沒有扣掉等待時間）。
- engram 每次呼叫（`prefill_engram_ms`）：mm 5.29、exchange 10.19、gate 3.61 ms，每 chunk 2 次，約等於 engram stage 的 20.8 ms/1K。

## 對照先前的估計
- 總計約 470 ms/1K：**確認**（50K 469，100K 484）。
- dense unpack-to-fp16 + Triton GEMM 80–128 ms/1K：**高估**。kernel 實測 69.2 ms/1K；其中 unpack+rot_in 只有 19.5，`_gemm` 本身 49.2。
- routed experts 約 175 ms/1K：**低估**。experts 桶 233 ms/1K（moe stage 244–249）。routed 和 shared 在同一個 grouped launch 裡（520 = 每層每 chunk 1 次），所以 kernel 層級拆不開。
- TP gather 67–112 ms/1K：**高估**。PhaseTimer gather_a+m 為 45.9–51.5 ms/1K；NCCL kernel 合計 60.6，其中約 10.2 是 engram exchange。

## 各 port step 的資料支持度（由強到弱；括號內是可省時間的上限推算，不是實測）
1. **x3gm experts / 改 expert kernel**：佔 50%，最大的一桶，光 grouped_mma 就 27.7%。資料最支持。
2. **4096-row passes**：每 chunk 2048 rows × top-6 / 384 experts，平均每個 expert 約 32 rows，所以 64-row member tile 大約半空。這是從 config 推算的，我沒有量 tile 填充率。4096 rows 直接作用在 50% 那一桶上，也能攤薄每個 pass 的固定成本。上游實測 +1.3–5.4%。需注意 worker 記憶體。
3. **pfdense fused dense**：dense 69 ms/1K（15%）。確定能省的是 unpack+rot_in 的 19.5（約 4%）；GEMM 本身換 FP8 是否更快，要另外量。
4. **bf16 gather**：f32 改 bf16，傳輸量減半，推算約可省 20–25 ms/1K（約 5%）。不過其中一部分是 rank skew 的等待，減半也省不到。
5. **NCCL tuning**：用的是 `RING_LL` protocol，有長尾（≥10 ms 約 39 次）。可以試 NCCL_PROTO=Simple，但上限就是 gather 那 10%。

## Production 停機
- 停機從 21:59:06 開始，`start-dsv41.sh` 在 22:09 回 LIVE，共 606 s（約 10 分鐘）。
- 恢復後的驗證：
  - rank0 live md5 `f0bf180bb6045309b6f6f1a026d82c66`
  - rank1 live md5 `19b96878…`
  - 透過 :8889 送 1-token chat，`HTTP 200`
  - 已執行 `systemctl --user restart spark-fastfail-proxy`，狀態 active
  - `cluster_watchdog.rank1` = `running_0_2026-12-18T14:08:25.816751114Z`
  - watchdog timer：active
  - 兩個 node 上的 prof 容器數都是 0

## 失敗與注意事項
- nsys：容器裡的 nsys 是 2026.3.1，host 上 2025.3.2 讀不了這份 report，所以要在容器內跑 `nsys stats`。
  - 第 1 次（`-t cuda --cuda-graph-trace=node`）和第 2 次（加 `--cuda-flush-interval`）都只收到 10 個 CUPTI 事件，log 寫「No CUDA events collected」，沒有 kernel 資料。
  - 第 3 次改用 `-t cuda-sw` 才成功。prefill 走的是 eager 路徑，不需要 graph node trace。
- 只有 rank0 做了 nsys。
- PhaseTimer 每個 chunk 結束時會 sync，數字略為偏高。lanes 量到的 tok/s 比 prod server 的 baseline 低約 2–4%（50K：2118–2133 vs 2163–2230）。
