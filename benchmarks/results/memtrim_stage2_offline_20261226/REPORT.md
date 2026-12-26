# Memory trim stage 2: offline code comparison (MiaAI v1.5.2 engine items)

Date: 2026-12-26. Read-only: no build, no restart, no served file changed.
Upstream source: TensorFold `83b5b7f186` (MiaAI 1214 recipe `TF_REF`), `zig/src/families/deepseek_v41/`.
Ours: fork `p23-recallfix` @ `5e2053e74a` (`~/TensorFold-p20`), `zig/src/families/dsv41/` (a different engine tree:
no `buffers.Plan` / `run.Runner` / `dev_arena.zig` / `longpf.zig`). Merge base `f8fe17d246` (TensorFold 1.0.2), so
nothing here is a cherry-pick; any port is a rewrite.

## TF_DSV41_EX_STACKS (upstream: "0.55 GiB GPU saved per Spark")
- Upstream: the plan allocates stacked suh / svh buffers for the expert kernels and the weights also hold each
  expert's suh / svh; EX_STACKS uploads routed + shared adjacent so the stack is a view (`ex_stacks.zig`, `cuda_model.zig:371`
  "no second copy").
- Ours: `weights.zig` `experts()` (l. 328-439) reads every expert's suh / svh on the host, memcpy's them into one
  stack and uploads only the stack (`L.upload(... .ffn.experts.{suh_g,...})`). The per-expert suh / svh are never
  uploaded on their own (the only other suh / svh upload is `linear()` l. 307-308, for non-expert linears).
- Byte check, rank 0 rank cache index (`rank0of2-274304f92f5400805bf9.bin`): routed-expert suh + svh = 94,464
  entries, 0.552 GiB; shared expert 0.0015 GiB. That is one copy, the same size as upstream's saving, so upstream's
  saving is removing the duplicate that our loader never makes.
- Verdict: **do not port, expected gain 0** (code reading + byte math; not measured on device).

## TF_DSV41_STREAM_LAZY (upstream: 256 MiB stream top-k scratch only while streaming prefills run)
- Upstream: `longpf.zig` stream top-k for long prompts, scratch `budget = 256 MiB` allocated by the plan; lazy mode
  allocates it per streaming prefill and frees it after.
- Ours: no stream top-k path. Long prompts use the prompt chunk's indexer scratch (`prompt.zig` `Chunk.init`
  l. 382-415: `keys` ≤ 2^24 × 8 B = 128 MiB, `score` 64 MiB, `tmax`, `pool`, …), allocated once and already folded
  into TF_DS_PROMPT_ALIAS's shared regions (live log: 25 buffers of 2841 MiB in regions of 1212 MiB).
- A lazy variant here would free / re-allocate shared regions around every prefill on the serving path (prefills run
  continuously under load), so it helps only at idle and adds allocation in the hot path on unified memory.
- Verdict: **not applicable as written; no port**. If idle headroom ever matters, a separate design + A/B.

## TF_DSV41_ARENA=pack (upstream: ~3,090 boot buffers in one mapping)
- Applies in principle: our loader does one `cuMemAlloc` per `L.upload` (`weights.zig:191`, `cuda/memory.zig:58`):
  about 1,687 non-expert entries (1,331 under 2 MiB) plus 13 per expert layer × 43 = 559, i.e. ~2,250 boot
  allocations per rank.
- Upper bound of what packing can return (live, rank 0): nvidia-smi 109,227 MiB vs the engine's own device counter
  `/health memory.active` 113,794,125,092 B (105.98 GiB) → 0.69 GiB gap, which also holds the CUDA context, loaded
  modules / cubins, cuBLAS workspaces and graphs. The rounding waste is therefore well under 0.69 GiB (not attributed
  further; the driver sub-allocates small `cuMemAlloc`s, so 2 MiB rounding per buffer, ~2.7 GiB, does not happen).
- MiaAI's own number for all three items on rank 1 is −0.86 GiB of active CUDA memory; with EX_STACKS 0.55 and
  STREAM_LAZY 0.25 that leaves about 0.06 GiB for the arena (inference from their CHANGELOG; their counter's
  definition not checked).
- Cost: a new allocator under every weight upload, an rank-cache-load path change on both ranks, a restart, and the
  full regression; risk to the Imprint / recall paths that hold device pointers.
- Verdict: **not worth porting now** (expected ≤ ~0.1-0.3 GiB, inference). Cheapest gate if wanted: measure
  `cuMemGetInfo` before / after the weight load in a scratch prefix during a maintenance window (one restart) to get
  the real packing slack before writing any allocator.

## Summary
Of the three engine items, EX_STACKS and STREAM_LAZY target waste our engine does not have; ARENA has a small
upper bound. The memory that v1.5.2 recovers on our cluster was the NCCL item (shipped as `v2b2-p26-nccltrim`).
The remaining open memory question is the heap growth after load (Node 1 0.97 → 1.84 GiB in the window), checked by
the 24 h read-only snapshot.

## Decision (2026-12-26)
Owner closed stage 2: none of ARENA / EX_STACKS / STREAM_LAZY is ported, and the ARENA packing-slack measurement is not run. Memory trim closes with NCCL trim (`v2b2-p26-nccltrim`) only; the open follow-up is the 24 h read-only heap snapshot.
