# Round 3 Phase A：MiaAI-Lab/ashhart DSv4.1-1214 引擎 vs p20，離線準備報告（2026-12-18）

範圍：只做 Phase A。沒有停止或重啟 dsv41-rank0/rank1，沒有在 GPU 上跑任何東西，也沒有改動 prod 的檔案或目錄。
所有東西都放在 `/home/joseyarashio/mia-ab/`（Node1）；Node2 上的同一路徑只放了 build 用的 source。

## 0. 結論（先讀這段）
- 版本固定為 **MiaAI-Lab v1.4.5**（tag 指向 commit `e3571c7a4017`，2026-12-18 01:15 +0200，是目前最新的 tag）。引擎是 ashhart/TensorFold `83b5b7f186570f74066f31454b43f499d54a8628` 加上 109 個 patch（`zig/patches-upstream/0001-0110`，沒有 0089）。這 109 個 patch 全部 `git apply` 成功，結果在 `mia-ab/tf-patched`，commit `48e1dc43`。
- **權重：Mia 引擎吃得下我們的 nixlab 43-shard 嗎？從 header 和原始碼判斷「應該可以」，但還沒在 GPU 上驗證。** 理由見 §1。
- **有一個會影響 A/B 結論的混淆因素**：Mia 公布的數字是用他們自己的 v3 pack 量的。要把「引擎」和「權重」的效果分開，Phase B 需要三組：p20+nixlab（prod）、Mia+nixlab、Mia+Mia-v3。最少也要跑前兩組，因為前兩組只差在引擎。
- **功能對等有缺口，而且是我們的 client 會用到的功能**（§4）：`--drop-reasoning-history --keep-last-n-reasoning` 這兩個參數不存在；`--learn` 的 Imprint NVMe store 在 CUDA 上會被拒絕，要換成 Mia 的 `SESSIONS` 磁碟 store；`reasoning_effort` 的數值對應不同（medium 和 xhigh 都是 75，p20 是 62 和 88）；`/health`、`/metrics`、`tensorfold.token_sha`、`speculative` 這些欄位都在。
- **lossless 設定（EXPERT_TOPP 關、PF_DENSE_FP8=0、EMC=0）下，prefill 的預期增益是 +15~30%**，也就是 2,140 → 約 2,500–2,800 tok/s。這是推估，誤差很大。Mia 的 2,858 是在 lossy 的 EXPERT_TOPP=0.85 加 FP8 dense 下量到的，所以拿不到這麼多。decode 有回退風險，§5 有說明。
- **Build 狀態**：CUDA 部分完成（243 個 sm_121 fatbin 編譯成功，快取在 Node2）。zig 的最後一步需要 3–4 GiB RAM，serving 時跑會 thrash，已手動停止。要在 B0 或 B1 開頭補完，約 10–20 分鐘，細節見 §2.3。image 還沒 build，engram 還沒打包，AOT 還沒編。

## 1. 安裝和 prepare 流程需要什麼（`mia-recipe` @v1.4.5）
### 1.1 流程（`scripts/prepare.sh`、`start.sh`、`scripts/config.sh`）
1. Preflight：docker、ssh、CX7 link 偵測（`scripts/nodes.sh:256 detect_link`；用 `ip route get` 找 rail，用 sysfs 找 GID，不需要我們的 roce_gid.py）。
2. Docker image：`zig/Dockerfile`。`FROM ${BASE_IMAGE}`，預設是 `nvcr.io/nvidia/pytorch:26.07-py3`（`config.sh:70`）。build 內容：tp_mailbox.fatbin、`zig build dsv41-serve`（產生 tensorfold-dsv41 和 tf-dsv41）、dsv41-assets、dsv41-engram-pack、xgrammar v0.2.8 的 libtfgrammar.so、TurboJPEG 和 libwebp。tag 為 `tensorfold-dsv41:dsv41-mul1-tp2-<image_hash>`，我們這版的 hash 是 `b8fada8cbca9`。build 完會用 `docker save | docker load` 搬到 worker 上。
   - **我們的 `tensorfold-glm53:v0.6.0`（14b5072e8e99）可以當 base 用**：它的 label 是 `NVIDIA_PYTORCH_VERSION=26.07`、`PYTORCH_VERSION=2.13.0a0+9186a08`，CUDA 13.3、nvcc 13.3.73、triton 3.7.1、PyAV 18.1.0、cmake 3.31，就是同一個 pytorch:26.07 base。只是多了 GLM 的 `/opt/tf-patches`，不影響。但這個 image 裡沒有 zig 和 tensorfold-dsv41 binary，不能直接拿來跑，必須照 Dockerfile 再 build 一層。Node2 上也有同一個 image（同一個 Id）。
   - `tensorfold-dsv41-py:latest` 和 `dsv41-serve:v4` 是舊的 Python 系 image，用不到。
3. 權重：`prepare.sh:85-94` 只檢查 `quant_method==exl3` 和 `codebook==mul1`，nixlab 兩項都符合。接著 `rsync -a --delete MODEL_DIR → worker`（`prepare.sh:98`）。**注意：Node2 的 nixlab 路徑下只有 73 MB 的 metadata，沒有 shard**（rank1 讀的是 99 GB 的 rank cache `rank1of2-f4b9c7e9bd4f6316d1b4.bin`）。所以 Mia 引擎在 Node2 上需要完整的 43 個 shard（196.1 GiB）。Node2 還有 2.1 TB 可用，空間夠。要注意 `--delete`：rsync 會讓 WORKER_MODEL_DIR 跟 MODEL_DIR 一模一樣，所以**不能把 WORKER_MODEL_DIR 指向 Node2 的 prod nixlab 路徑**，否則 prod 目錄裡的檔案會被覆寫或刪除。start-mia.sh 的 nix 組已經把它改成 Node2 的新目錄 `~/mia-ab/models/nixlab`；Node1 則直接唯讀使用 prod 的 nixlab 目錄（容器掛載是 `:ro`，見 start.sh:523）。
4. Engram：從 HF 下載 deepseek-ai/DeepSeek-V4.1-Flash-1214 `@1589ebaa` 的 shard 47/48，然後用 `tf-dsv41-engram-pack` 為每個 rank 打包。產物約 94 GiB/rank，head 還要額外暫存 rank1 的 94 GiB 再 rsync 過去。
   - **不用重新下載**：我們的 `~/dsv41-engram-1214` 就是同一個 revision。驗證方式：HF metadata 的 commit 是 `8108c1f4`，config.json 和 index 的 sha256 跟 HF 上 `1589ebaa` 的完全相同（`8be45ce0…`、`defec104…`），檔案大小也和 `config.sh:62` 的 `ENGRAM_SHARD_SIZE` 一致。已經用 `mia-ab/prep_engram_cache.sh` 建好 hardlink 版的 HF cache 結構（`mia-ab/hf-cache/hub/models--deepseek-ai--DeepSeek-V4.1-Flash-1214/snapshots/1589ebaa…`），不佔額外空間。
   - 打包（engram-pack）只用 CPU，`--network none`，但會讀 190 GB、寫 2×94 GiB。這段**還沒跑**：需要 image build 完成，另外 rank0 在 serving 時 Node1 只剩約 5 GiB RAM，大量 page cache 會擠壓 prod，所以排在 Phase B 前的離峰時段（§6 B0）。
5. Runtime assets（`scripts/generate_assets.sh`）：
   - `engram-token-map.bin`：tf-dsv41-token-map，只用 CPU。
   - `rope.bin`：(CONTEXT+2048) 列，1M ctx 約 1 GiB，在 Python 容器裡算，只用 CPU。
   - `sigs.json` 和 `needs-r{0,1}.json`：`tf-dsv41-assets aot-needs`，只用 CPU。
   - **Triton AOT cubin**：`triton_fill.py compile`，腳本跑的是 `docker run --gpus all`（`generate_assets.sh:90`）。但編譯本身是 `triton.compile(..., target=GPUTarget("cuda", 121, 32))`（`jayleaton recipe @c2ff5c72 engine/zig/tools/zig/triton_fill.py:192-221`），只是 codegen，不會真的 launch kernel。所以**可以不帶 `--gpus` 在 CPU 上編**，這是我的推論，還沒驗證；`stand_in()` 只會建 CPU tensor。如果在 CPU 上失敗，就排到 Phase B 停機時段的開頭跑，估計 10–25 分鐘，這是推估。
6. `/prepared`（`TF_DSV41_PREPARED`，加上 `_WRITE=1`）：**第一次開機時由引擎在 GPU 上建立**，內容是每個 rank 已 build 好的 layer image 快取（`prepared.zig:1`），大小約等於該 rank 的權重量，約 99–106 GB/rank（`CHANGELOG.md:475` 寫「~106 GB weight files」）。**無法離線產生**，所以第一次開機會比較慢（估計 +5–15 分鐘，還沒量過），之後就是快速開機。磁碟空間：Node1 剩 1.6 TB、Node2 剩 2.1 TB，夠用。
7. Rank cache：Mia 不使用我們的 `tf-ds-rank/rankNof2-*.bin` 格式，它用 `/prepared`。prod 的 rank cache 不需要動。
8. Kit 和 engram 目錄：Mia **不使用** `~/dsv41-1214-kit`（AOT 和 kit 都由它自己的 assets 取代），也不使用 `~/.cache/dsv41-1017-rank-cache/dsv41_token_map.json`（它自己產生 `engram-token-map.bin`）。vision 由 sidecar 處理（`tools/vision/vision_encoder.py`），從 /model 讀 `vision.*` 和 `aligner.*`。nixlab 和 Mia 的 pack 都有 266 個 vision/aligner/image_ tensor，`gate.bias_vl` 在 nixlab 有 43 個、Mia 有 40 個。

### 1.2 Checkpoint 比對（只讀 header；工具是 `mia-ab/ckpt-compare/compare.py`，輸出在 `diff_names.txt`）
- Mia：`Mia-AiLab/DeepSeek-V4.1-Flash-1214-EXL3-v3-2.9bpw`，HF sha `deadcf390b30`，**沒有 gated**，公開。41 個 shard，198.2 GiB。exl3 1.7.1，avg_bits 2.92，`out_scales auto`，calib 283×4096。
- nixlab：43 個 shard，196.1 GiB。exl3 1.7.4，avg 2.9，`out_scales always`，calib 250×2048。
- 相同的部分：`config.json`（去掉 quantization_config 後完全一樣）、`tokenizer.json`（sha `c90dfa01`）。不同的部分：`chat_template.jinja`，但引擎使用內建的 Zig template（`serve/template.zig`），不讀這個檔，影響不大。
- tensor 數：Mia 192,457 個，nixlab 192,499 個。名稱差異：
  - Mia 把 15 個 tensor 存成 plain fp16 的 `.weight`：`layers.{2,8,14,20}.attn.compressor.*`、`indexer.wk`、`layers.{1,14}.engram.wkv`，還有 `mtp.2.markov_head.markov_w{1,2}`。nixlab 這幾個是 EXL3 trellis，Markov head 的名稱是 `markov_head.{embed,head}`。
  - 引擎兩種都接受：`plan.zig:343-346` 有 markov_w1/w2 ↔ embed/head 的別名；`names.zig:265 ignored()` 和 `plan.zig:483` 的測試確認「EXL3 優先於 dense sibling」；engram.wkv 走 `block_moe.zig:357` 的 plain 或 upstream 兩條路徑。
  - nixlab 另外有 `mtp.{0,1,2}.ffn.gate.bias_vl`，屬於 `names.zig:267` 的 ignored 名單，不影響。
- Routed expert 的 K2（= trellis 最後一維 /16 = 2×bits）：
  - Mia：K2 6 有 32 層，layer 18–25 是 K2 5（顯示成 40/16=2.5，即 bits 2.5）。
  - nixlab：K2 6 有 35 層，layer 18–22 是 K2 4。
  - 兩者都在 x3gm 支援的 `gm2pf.zig:30 k2s={3,4,5,6,7,8,10}` 內。dense K2 都是 10（L0 為 12），pfdense 的 `kernels_shapes.zig:358 k2s={8,10,12,16}` 也都涵蓋。indexer.wk 在 nixlab 是 K2 16，也有涵蓋。
- **風險（GPU 開機才會知道）**：
  1. 先前測過的組合只有 Mia pack 搭配 Mia 引擎。nixlab 在 layer 18–22 的 K2 4，x3gm 理論上支援，但 Mia 的 AOT/kit fixtures（`fixtures/expert-k2.txt`）是 2.8 bpw pack 的寬度表。AOT 需求是用 fixture 的寬度表列舉的（`aot_needs.zig:576-579`），**不是讀實際的 pack**。所以只要我們的 K2 組合落在 fixture 有的組合裡就沒問題：x3gm 的 K2 是 CUDA launch，不需要 Triton variant（`aot_needs.zig:579` 註解）。dense 的 Triton variant 依 K2 列舉，fixture 涵蓋 K2 8/10/12/16。
  2. `out_scales`：nixlab 是 `always`。`checkpoint_metadata.zig:11` 對 1.x 版直接接受，不檢查 out_scales。
- **要不要下載 Mia 的 checkpoint？** 想重現 Mia 自己的數字（第 3 組）才需要。下載到 Node1 是 198 GiB，rsync 到 Node2 再 198 GiB。用 1 GbE 的 LAN（enP7s7 是 1000 Mb/s）大約要 30 分鐘以上，用 CX7 rsync 會更快（rail 在 10.100.184.x，start.sh 也走這條）。HF 下載時間看外網頻寬，估計 1–3 小時。**不 gated，不需要 token**。

### 1.3 會造成混淆的因素和隔離方法
- Mia+Mia-v3 vs p20+nixlab：引擎和權重同時不同，**不能拿來決定要不要換引擎**。
- 要隔離，用 **Mia+nixlab vs p20+nixlab**（只差引擎）。這一組是主 A/B。
- Mia+Mia-v3 vs Mia+nixlab（只差權重）是附帶的參考，用來校準「我們重現得出 Mia 的數字嗎」。
- 反方向的 p20+Mia-v3 不建議做：p20 的 rank cache 要重建，而且 p20 對 Mia pack 裡 plain fp16 的 compressor/indexer/engram 能不能處理沒有驗證過（p20 的 `families/dsv41/plan.zig` 有 mixed-pack 的路徑，但沒測過）。

## 2. 已經離線準備好的東西
### 2.1 Source
- `mia-ab/mia-recipe`：MiaAI-Lab recipe @v1.4.5（e3571c7），乾淨的 clone。
- `mia-ab/tensorfold-ashhart`：ashhart/TensorFold @83b5b7f1（shallow）。
- `mia-ab/tf-patched`：上面那份加上 109 個 patch，commit `48e1dc43`，就是 Dockerfile 會 build 的那棵 tree。
- `mia-ab/ref/rec`：jayleaton recipe @c2ff5c72（triton_fill.py、dsv41_rope_tables.py；generate_assets.sh 會用到）。
- `mia-ab/ckpt-compare/`：Mia 的 config、index、quantization_config、tokenizer、chat template（metadata，共 86 MB）、`compare.py`、`diff_names.txt`、`n1_files.txt` 和 `n2_files.txt`。

### 2.2 本地設定和腳本（都還沒執行）
- `mia-recipe/scripts/local.sh`：我們 cluster 用的設定（每個 knob 見 §3）。
- `mia-ab/prep_engram_cache.sh`：**已經執行**。只在 `mia-ab/hf-cache` 建 hardlink，原本的 engram 目錄沒有被改動（link count 從 1 變 2）。
- `mia-ab/start-mia.sh [mia|nix]`：要 `I_AM_PHASE_B=1` 才會執行。流程是記錄 prod 的 md5、停 watchdog timer、`docker stop` p20 兩個 rank 並 rename 成 `p20-rank{0,1}-<ts>`、`--restart=no`、檢查 GID，然後跑 Mia 的 `start.sh`，參數為 `--alias DeepSeek-V4.1-Flash-TF --alias current --prompt-cache-gib 2.0 --temperature 0.30 --top-p 0.95 --top-k 20`，`CONTAINER_NAME=dsv41-rank0`。
- `mia-ab/restore-p20.sh`：跑 Mia 的 `stop.sh`、比對 prod 的 md5（f0bf180b / 19b96878 加三個 .sh），等 MemAvailable ≥105 GiB，執行 `~/start-dsv41.sh`（不修改），檢查 /health 的 model，然後重啟 proxy、重開 watchdog timer。
- **DRY_RUN 已驗證**：`DRY_RUN=1 ./start.sh ...` 的 rc=0，輸出在 `mia-ab/logs/dryrun_nix.{raw,txt}`。偵測結果：
  - rank0 是 `rocep1s0f0,roceP2p1s0f0`（GID 3）。
  - rank1 是 `roceP2p1s0f1,rocep1s0f1`（GID 3）。順序和我們 prod 的 `rocep1s0f1,roceP2p1s0f1` 相反，但 nodes.sh 是依 subnet 配對：rail0 的 10.100.184.x 是 rocep1s0f0 ↔ roceP2p1s0f1，rail1 的 10.100.185.x 是 roceP2p1s0f0 ↔ rocep1s0f1，這個配對才是正確的。
  - log 有 `Rail ... 10.100.185.2 <-> 10.100.185.1 reaches the peer (MTU 9000): used`，rendezvous 在 `10.100.184.2:29571`。
  - env 確認：`TF_DSV41_EXPERT_TOPP` 沒有設、`PF_DENSE_FP8=0`、`EMC=0`、`MARKOV_FP8=0`、`SLOTS=8`、`POOL_TOKENS=2097152`、`CONTEXT=1048576`、`GM_V3=1`、`PF_DENSE=fused`。
  - DRY_RUN 什麼都沒停、什麼都沒啟動（`start.sh:244`）。dsv41-rank0 仍然在線。

### 2.3 Build（只用 CPU）
- `mia-ab/build/build_engine.sh serve|assets|grammar`：照 Dockerfile 的步驟，在 `tensorfold-glm53:v0.6.0` 裡用 Zig 0.17.0（就是 host 的 `~/.local/share/zig-0.17.0`，Mia 的 Dockerfile 釘的也是 0.17.0）和 `nvcc -Dsm=121` 編譯。用 `docker run --rm` 加上 `--memory` 上限和 `nice 19`。
- `mia-ab/build/build_guarded.sh`：另外加一個 RAM 守門，MemAvailable < 3.0 GiB 就立刻 `docker stop`。
- **第一次在 Node1 跑（BUILD_MEM 2 GiB，再用 docker update 降到 1.25 GiB）失敗了**：兩個 zig build-exe 各需要 2 GiB 以上，cgroup 用掉 6.2 GiB swap，`pgmajfault` 一直在漲，形成 thrash；Node1 的 MemAvailable 一度掉到 3.43 GiB（prod proxy 的 barrier 是 3.05）。這次已經手動 `docker stop`，rc=137，prod 沒有受影響（/health ok，connections 0）。**教訓：Node1 在 serving 時不能 build 這棵 tree。**
- 改到 Node2 跑：`BUILD_MEM=2560m BUILD_JOBS=1 GUARD_GIB=3.0`，Node2 的 MemAvailable 約 6 GiB，沒有用到 swap。結果：**部分完成**。
  - 所有 CUDA kernel 都在 sm_121 上 nvcc 編譯成功（243 個 fatbin），快取在 Node2 的 `~/mia-ab/build/cache`（401 MB），過程沒有任何 compile error，只有 warning。
  - 卡在最後的 `zig build-exe tensorfold-dsv41/tf-dsv41`：單一程序要 **2.5 GiB 以上的 RSS**（實測 2.4–2.5 GiB 就碰到 cap），cgroup swap 用到 5.8 GB，`pgmajfault` 每 20 秒增加約 4 萬次，持續 thrash 了 12 分鐘以上。這個 swap 和 rank1 的 Engram AIO 共用 Node2 的 NVMe，所以我**手動停掉了**（23:44），Node2 的 MemAvailable 回到 6.5 GiB。
  - 結論：zig 的連結步驟大約需要 3–4 GiB RAM。**只能在 prod 停機時，或接受 Node2 的 MemAvailable 掉到約 2.5 GiB 時才能完成**。fatbin 快取還在，補 build 時只剩 zig 這一步，估計 10–20 分鐘。
  - prod 全程沒有受影響（rank0 /health ok、rank1 Up）。
- 還沒做的：`assets`（dsv41-assets、engram-pack）、`grammar`（libtfgrammar.so）、TurboJPEG/libwebp。正式的 `docker build` 要等 serve 這一步成功後，在離峰時段到 Node2 跑；跑完 `docker save | ssh N1 docker load`，約 37 GB。

## 3. Lossless profile：每個 knob 的設定和依據
有「Mia 文件寫明」的是引用 README 或 CHANGELOG；其他是讀 patch 和原始碼得出的判斷。
- `EXPERT_TOPP=`（空字串，config.sh:113 用 `${EXPERT_TOPP-0.85}`，設成空值就**不會**傳 `TF_DSV41_EXPERT_TOPP`）：**lossless**，因為不剪 expert。預設的 0.85 是 lossy，README.md:150 寫「backbone expert top-p pruning is lossy」，engine 的 doc comment 也寫「TF_DSV41_EXPERT_TOPP (lossy)」。副作用：`ADAPT_BYPASS` 會自動變成 4（config.sh:205-206），只影響 draft 排程。
- `DS_EXPERT_TOPP` 不設定：只作用在 DSpark draft，不設最保險。
- `PF_DENSE_FP8=0`：**lossless**。=1 時 0026 會把 activation 做 `cvt.rn.satfinite.e4m3x2.f16x2` 再走 FP8 QMMA（`0026-pfdense-fp8-qmma-mul1.patch:43-49`），是 lossy。Mia 預設 1（config.sh:155），這裡改成 0。
- `PF_DENSE=fused`：0019 和 0032 寫「bit-exact」（0032 的 Subject）。f16 MMA，lossless；但跟 p20「unpack 到 fp16 再 Triton _gemm」的加總順序不同，token_sha **會**不同（§5）。
- `GM_V2=1 GM_V3=1`（x3gm 融合 expert）：數值上等價，但 fp 加總順序跟 p20 的 grouped_mma 不同，**不是 bit-identical**，token_sha 會變。Mia 沒有說這是 lossy。
- `EMC=0`（預設 0，config.sh:485）：EMC 的 exact maximal coupling 宣稱是無偏的，但會關掉 MARKOV_FULL/FP8（c1-example 註解）。保持關閉。
- `MARKOV_FP8=0`（Mia 預設 1）：FP8 只用在 draft head 的 W2，不影響 target 分佈（speculative 驗證是 lossless 的）。為了讓「無 FP8」的對照乾淨，還是設 0；代價是 draft 接受率可能稍低。
- `PF_4K=0 GM_GU2=0 PF_WS_SHARE=0`：基礎組先不開。Mia 宣稱 PF_4K 和 GU2 是 lossless（c1-example），但每多開一個 knob 就應該獨立做一輪 A/B（Johnny 的規則：一步一步來）。
- `DRAFTS=1`（DSpark）、`COPY_DRAFTER=1`、`PREDICTION=1`、`LOOKUP=1`：都是 speculative draft，靠驗證保證輸出分佈。prod 也有 MTP draft。lossless。
- `X3LD_EPI=1`：引擎註解寫「same bits」。`KV_SPLIT=0`：複製 KV，lossless。`SHORT_IDX_SKIP=1`：0050 寫「exact visible-prefix selection」。`DS_COMPACT=1`：0058 寫「bit-exact」。
- `SPARK_ATTIC=0`：兩台都沒有 atticd（`/run/spark-attic` 不存在）。
- `POOL_TOKENS=2097152`：跟 prod 的 window 一樣。如果開機時遇到 `PoolDoesNotFit`（README:187），改成 Mia 預設的 1572864。
- `PARALLEL=8`：跟 prod 一樣（Mia 預設 4，start.sh 允許到 16）。KV pool 是 8 個 stream 共用。
- `MAX_TOKENS=32768 THINKING=1 REASONING_EFFORT=high LOOP_GUARD=1`：對齊 prod。
- 還沒驗證的：Mia 預設的 `SAMPLED_CAL`、`MARGIN_CAL`、`NUCLEUS=64`、`SPEC_NUCLEUS` 是 sampler 和 draft 的校準，Mia 宣稱「strictly 100% unbiased sampling」（README:26），我沒有自己證明。Phase B 用 greedy 的 token_sha 和 30 題 eval 來檢查。

## 4. 功能對等稽核（p20 prod vs Mia v1.4.5；Mia 的路徑都在 `mia-ab/tf-patched/zig/src/`）
- OpenAI `/v1/chat/completions`：**有**（`server/routes.zig:280`）。
- Anthropic `/v1/messages`：**有**（`server/anthropic*.zig`，README:157-178 也有說明）。
- think split 和 `reasoning_content`：**有**（`server/chat_generation.zig:246-249,503`；Anthropic 是 `anthropic.zig:288`）。
- `reasoning_effort` 等級：**有，但數值對應不同**。
  - 可接受的值都是 none/minimal/low/medium/high/xhigh/max，不是字串就回 400（`server/fields.zig:251-252`，和 p20 的 `fields.zig:214` 同一句錯誤訊息），所以**傳整數一樣回 400**。
  - 實際送進 template 的值：Mia 的 `serve/template.zig:23` 是 minimal 50、low 50、medium 75、high 75、xhigh 75、max 100。p20 的 `families/dsv41/text.zig:12-18` 是 25/50/62/75/88/100。**xhigh 從 88 降到 75，medium 從 62 變 75，minimal 從 25 變 50**，會直接改變思考長度，30 題 eval 和 OmniScenario 的 effort 矩陣一定會看出差異。
- `enable_thinking` 和 `chat_template_kwargs`：**有**（`fields.zig:240-266`，另外多支援 `clear_thinking`）。
- `--drop-reasoning-history --keep-last-n-reasoning 2`：**沒有這兩個參數**（ashhart 的 `server/cli.zig` 找不到；p20 在 `server/cli.zig:58-59,235-237`、`server/prompt.zig:21`、`messages.zig:335`）。傳進去會 `unrecognized arguments` 啟動失敗（cli.zig:230），所以 start-mia.sh 沒有傳。
  - 替代：template 預設 `drop_thinking=true`，只要有 tools 就保留（`serve/template.zig:41,458`），也就是不帶 tools 時**丟掉全部**歷史 reasoning，帶 tools 時**全部保留**。p20 是保留最後 2 個。行為**不同**，對多輪 agent 的 prompt 長度和 cache 命中都有影響。
- loop guard：**有**（`--loop-guard`，cli.zig:87；lane engine 會宣告這個 capability：`core/engine_api.zig:240-244`）。回應裡的 `tensorfold.loop` 欄位也有（`chat_generation.zig:579`），proxy 的 `proxy.py:271` 會讀它。
- prompt cache `--prompt-cache-gib 2.0`：**有**（cli.zig:129）。dsv41 會把它傳進 `Model.open`（`serve_engine.zig:73,109`）。實際的 prefix KV 由 `TF_DSV41_SESSIONS` 管（RAM 256 MiB，NVMe 64 GiB）。
- learn/Imprint NVMe（`--learn --learn-dir … --learn-gib 186.26`）：**沒有**。CUDA 上 `--learn` 必須搭配 `--learn-conversations`，否則拒絕（`native/cuda_refusal.zig:51`），而 dsv41 lane 沒有實作 Imprint。替代品是 Mia 的 session 磁碟 store：`TF_DSV41_SESSION_DISK=/sessions`，64 GiB，min 1024 tok（config.sh:341-343）。容量只有 prod 的三分之一，格式不同，**prod 現有的 Imprint 內容不能沿用**。ABBA 的「每組用新的 Imprint」在 Mia 這邊等於「每組用新的 sessions 目錄」。
- vision（圖片）：**有，架構不同**。GPU sidecar 容器 `dsv41-vision`，最多 50 張圖或影格，加 video_url（README:16,129），在 rank0 上會多用 RAM，sidecar 上限 `--memory=6g`。p20 是 kit vision 搭 `--vision-bias`。
- tool calling 和 DSML 解析：**有**（`serve/tools.zig:1,197`；另有 0100 和 0108 的 DSML 修正）。
- 結構化輸出 `json_schema`：**有**，用 xgrammar 的 libtfgrammar.so（`server/grammar.zig`；Dockerfile:64-73），同時有 `TF_DSV41_GRAMMAR=1` 和 `TF_DSV41_SCHEMA_PROMPT=1`。p20 也是同一套 grammar（`server/grammar.zig`）。**grammar 這一步還沒 build**（§2.3）。
- `--parallel 8` 和 streams 8：**有**（PARALLEL=8，最多到 16；`TF_DSV41_SLOTS=8`）。8 個 slot 在 2M pool 下的記憶體在 Mia 這邊沒測過（Mia 自己是 4 個 slot、1.5M pool，開機後剩 5–6 GiB）。
- `max_tokens 32768` 預設：**有**（MAX_TOKENS，傳 `--max-tokens`）。
- 預設 temperature 0.30、top_p 0.95、top_k 20：**有**（cli.zig:73,76,77，由 start-mia.sh 傳入）。
  - **差異 1**：p20 的 `TF_TOP_K_MAX=56` 會把請求的 top_k 截到 56（p20 `server/server.zig:179-195`），ashhart 沒有這個環境變數。
  - **差異 2**：p20 的 `TF_SEED_RANDOM=1`（沒帶 seed 時每次 salt 都隨機，`server.zig:159-166`），ashhart 沒有。沒帶 seed 的請求會用 `seedFor(prompt_ids, seed_salt)`（`server/server.zig:310`），也就是**同樣的 prompt 會得到同樣的 sample**，行為不同。harness 都有帶 seed=42，不受影響。
- `/health` 的 `live.connections`：**有**（`server/live.zig:20`，`status_routes.zig:141`）。`model`、`model_ids`、`max_batch_size` 也都有（`status_routes.zig:111-116`）。前提是不設 API key，因為設了 key 之後 /health 只回 `{"status":"ok"}`。
- `/metrics` 的 `tensorfold:requests_running` 和 `requests_waiting`：**有**（`server/metrics.zig:6,143-144`），watchdog 的 `cluster_watchdog.sh:77-79` 可以直接用。
- `/v1/models`：**有**，proxy 的 `proxy.py:718` 就是 poll 這個端點。
- `tensorfold.token_sha`、`tokens_per_second`、`prefill_seconds` 和頂層的 `speculative`：**有**（`chat_generation.zig:528,545,557`；`openai.zig:363-364`）。`run_decode_gate.py:70`、`run_full_eval.py:114-117` 可以直接用。
- rank0 log 的 `done chatcmpl-… prompt= cached= thinking= effort= tokens= sha= finish=`：**有，格式是相容的超集**（`chat_generation.zig:636`），`run_omni_scenario_1h.py:72 DONE_RE` 可以 match（後面多出來的欄位不影響）。
- harness 依賴的容器名稱：
  - `run_decode_gate.py:46`、`run_full_eval.py:177`、`run_omni_scenario_1h.py:1125` 讀 `docker logs dsv41-rank0`：start-mia.sh 用 `CONTAINER_NAME=dsv41-rank0`，所以**相容**。
  - `run_omni_scenario_1h.py:1126` 讀 Node2 的 `dsv41-rank1`、`cluster_watchdog.sh` 的 RANK1_INSPECT、ABBA 的 `rc_line`：Mia 在 Node2 上的容器名**也是 dsv41-rank0**（start.sh:502 兩個 rank 用同一個名字）。**不相容**。Phase B 有兩個做法：(a) 執行 harness 時設定環境變數或加 wrapper，把 rank1 的容器名改成 dsv41-rank0；(b) start.sh 跑完後在 Node2 執行 `docker rename dsv41-rank0 dsv41-rank1`，但這樣 Mia 的 stop.sh 會找不到它，restore-p20.sh 就要先改回名字。**建議用 (a)**，改法是把 omni 腳本複製一份，只改 rank1 的容器名。
- watchdog：它是用 `start-dsv41.sh` 來 heal 的。Mia 跑的期間**必須停掉 timer**，start-mia.sh 已經這樣做。
- Mia 獨有、我們目前沒有的：`/v1/responses`、OpenAI `prediction` copy-draft（p20 也有）、video、session marks、`/tokenize`（有）。

## 5. 預期結果（誠實版）
- Prefill：Mia 的數字（2,858 @2048 rows，v1.4.1）用的是 EXPERT_TOPP 0.85 加 PF_DENSE_FP8=1。我們 prod 的分解是 MoE 52%（grouped_mma 27.7%）、attn 23%、gather 10%、dense 15%。
  - x3gm 融合 expert 加 bf16 gather 加 fused dense（不用 FP8），我估計可以拿回 MoE 的 20–35% 和 dense 的 30–50%。
  - 換算是 469 → 約 360–400 ms/1K，也就是 **2,140 → 約 2,500–2,800 tok/s（+15~30%）**。
  - 這是推估，誤差很大，要看 Phase B 實測。
  - lossy 的 EXPERT_TOPP 不開，Mia 的數字就拿不到。
- Decode：Mia 是在 C=1~4、DSpark、EXPERT_TOPP 0.85 下量的；我們 prod 的 decode gate 是 greedy 87–90 tok/s，C4 約 142–147。Mia 在 lossless 下的 C1 greedy 數字沒有公開（README 寫 `tools/bench.py` decode C=1 T=0 是 55.9 tok/s，那是在 0.85 下）。**decode 回退的風險中到高。**
  - 另外，PARALLEL=8 搭 2M pool，Mia 從沒測過這個組合，可能因為記憶體不夠而無法開機，或要把 pool 降下來。
- 正確性：token_sha 一定會和 p20 不同（不同 kernel，fp 加總順序不同），所以「keep only if positive」要用 30 題 eval、OmniScenario 和 needle 這些任務指標來判斷，不能用 sha 是否相等。
- 功能缺口（drop-reasoning-history、Imprint、effort 對應）就算 prefill 變快，也可能讓 client 的行為不一樣。**如果結論是要換，還需要另外 port 這些功能，那會是另一輪工作。**

## 6. Phase B 計畫（需要 Johnny 批准停機時段）
### B0：開始前的準備（prod 不停，離峰時段做，在 Node2 或限制記憶體下跑）
1. Engine build 加 image。**不能在 prod serving 時做**：zig 的連結步驟要 3–4 GiB，§2.3 已經實測。做法有兩種：
   - (a) 放到 B1 停機時段的開頭：此時兩台各有約 110 GiB 可用，用 `build_engine.sh serve/assets/grammar` 補 zig 那一步（fatbin 快取已在 Node2），約 10–20 分鐘，然後 `docker build`，約 20–40 分鐘。
   - (b) 接受 Node2 的 MemAvailable 掉到約 2.5 GiB，在凌晨離峰時用 `BUILD_MEM=4g`。
   - 建議 (a)。base 用 `--build-arg BASE_IMAGE=tensorfold-glm53:v0.6.0`，同一個 pytorch:26.07。完成後 `docker save | ssh docker load`，約 37 GB，走 CX7 約 10 分鐘。
2. Node2 → Node1 不需要，但要把 nixlab 的 43 個 shard 複製到 Node2 的**新目錄** `~/mia-ab/models/nixlab`：`rsync` 經過 CX7，196 GiB，估計 20–40 分鐘。用 `nocache` 或 `--bwlimit`，避免擠壓 rank1 的 page cache。
3. (選用，第 3 組才需要) `hf download Mia-AiLab/DeepSeek-V4.1-Flash-1214-EXL3-v3-2.9bpw --revision deadcf390b30…` 到 Node1，再 rsync 到 Node2。各 198 GiB。
4. Engram pack 要用 image 裡的 `tf-dsv41-engram-pack`，所以排在 image 之後。容器內只用 CPU，但會讀 190 GB、寫 2×94 GiB，估計 30–60 分鐘。
   - 如果 image 是在 B1 才 build，這一步也會落在 B1 的停機時段。
   - 或者在 B1 結束、p20 恢復之後，用 `--memory 2g`、`nice`、`ionice -c3` 跑，因為 pack 本身不需要大量 RAM。這是推測，還沒量過。
5. Assets：token-map、rope.bin、sigs、aot-needs 都只用 CPU。Triton AOT 先試不帶 `--gpus`（§1.1 第 5 點），失敗就留到 B1。
6. 寫好 harness 的 rank1 容器名 wrapper（§4）。

### B1：停機時段 1（build、prepare 加 Mia+nixlab 冒煙測試，約 2.5–4 小時；如果 B0 用方案 (b) 先 build 好，約 1–1.5 小時）
0. 停掉 p20，watchdog 也要停。接著補 zig build 和 `docker build`（30–60 分鐘），再跑 `PREPARE=1`：Mia 的 `prepare.sh` 會做 engram pack（30–60 分鐘）、assets 和 AOT（10–25 分鐘）。
   - 另一個做法：先只 build，然後跑 `restore-p20.sh` 讓 p20 回來，等 engram pack 在 serving 期間低優先跑完，再開下一個停機時段。
1. `I_AM_PHASE_B=1 ~/mia-ab/start-mia.sh nix`。第一次開機會建 `/prepared`，估計 15–30 分鐘；如果 AOT 在 B0 沒編好，這裡再加 10–25 分鐘。
2. 冒煙測試（約 15 分鐘）：`/v1/models` 和 `/health`、20×20 的 tool call、json_schema、一張圖片、Anthropic 的 thinking adaptive、整數 effort 要回 400、4 個 stream 並行、8K/32K/100K 冷 prefill（max_tokens 1，用唯一 nonce）、MemAvailable n1/n2 ≥ 3.5 GiB。
3. 只要有一項失敗（PoolDoesNotFit、AOT 缺、vision 失敗、記憶體 < 3 GiB），就跑 `restore-p20.sh`，大約 3–5 分鐘就回到 prod。
4. 結束時 `restore-p20.sh`。

### B2：ABBA（p20 → Mia → Mia → p20），停機時段約 5.5–6.5 小時
照 `run_abba_1214.sh` 的骨架改：A 組用 `~/start-dsv41.sh`，B 組用 `start-mia.sh nix`。每一組：
1. 新的 Imprint 或 sessions 目錄，重啟 proxy，GPU 降到 ≤ 50°C，用同一個新 seed。
2. prefill toolkit：8K、32K、50K、100K 冷 prefill 各 2 次，計算 tok/s 和 TTFT，大約 10 分鐘。
3. 30 題 full_eval（在 OmniScenario 的前段裡）加上 OmniScenario-1h（主負載 37 分鐘），大約 51–56 分鐘。
4. decode gate reps 3，大約 4–5 分鐘。
5. 10 分鐘 idle tail，然後統計 crash、restart、OOM。

另外：
- 每組大約 80–90 分鐘，4 組約 5.5–6 小時，加上切換約 20 分鐘。
- 最後一定要跑 `restore-p20.sh`，**就算 B 組勝出也一樣**：結論由 Johnny 看完報告決定，而且還有 §4 的功能缺口。

可選的 B3：Mia+Mia-v3 一組，用來重現 Mia 的數字，約 90 分鐘。之後如果 lossless 的 PF_4K 或 GU2 有意義，每個 knob 各自再跑一輪 ABBA。

- **判定標準**（只有正向才保留）：prefill tok/s 在 8K–100K 有 ≥ +10% 的提升，且以下條件全部成立：30 題分數不低於 p20、decode gate 的 greedy 和 C4 不低於 p20 的 −3%、OmniScenario 沒有 abort 也沒有 crash/OOM、MemAvailable 最低值 ≥ 3.0 GiB、所有功能對等的冒煙測試都通過。
- **總時間**：B0 約 1–3 小時，prod 不停（shard 複製、選用的下載）；B1 停機 2.5–4 小時（build 和 prepare 在這裡做；如果事先 build 好，只要 1–1.5 小時）；B2 停機約 6–6.5 小時；B3 選用 1.5 小時。合計停機約 9–11 小時，建議分成兩到三個晚上。
- **回滾**：`~/mia-ab/restore-p20.sh`，約 3–5 分鐘（Mia stop 加 p20 開機約 45–51 秒，見 ABBA log 的 `start rc=0 in 45s`）。p20 停機時沒有改過任何 prod 檔案，restore 時會檢查 md5。

## 7. 碰到的問題
- 在 Node1 build 時記憶體 thrash（§2.3），已經停掉，prod 沒受影響。
- 這個環境擋了 `docker rm` 和 execute_code（agent guard），所以臨時容器都是 `--rm`，build 容器用 `docker stop` 結束。Phase B 的 start/stop 腳本裡有 `docker rm -f`（Mia 的 start.sh/stop.sh 和 start-dsv41.sh 本來就有），需要人在場或改 approvals 設定。
- 沒有在 GPU 上驗證的項目：nixlab pack 能不能在 Mia 引擎上開機、Triton AOT 能不能 CPU-only 編、PARALLEL=8 搭 2M pool 放不放得下、/prepared 的實際大小和第一次開機時間。
