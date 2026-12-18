#!/usr/bin/env python3
"""Round 2 prefill profile analysis: PhaseTimer (tf-dsv41-lanes --profile 2) per stage ms/1K tokens on both ranks,
and the nsys (cuda-sw) kernel top-N on the 50K rank0 run grouped into port-relevant buckets."""
import csv, json, os, re, sys

D = os.path.dirname(os.path.abspath(__file__))
R = os.path.join(D, "raw")
lens = json.load(open(os.path.join(D, "req", "lengths.json")))
STAGES = ["embed", "engram", "mix_attn", "attn", "gather_a", "mix_ffn", "moe", "gather_m", "head"]


def lines(p):
    out = []
    for ln in open(p, errors="ignore"):
        ln = ln.strip()
        if ln.startswith("{"):
            try:
                out.append(json.loads(ln))
            except Exception:
                pass
    return out


runs = {  # tag -> request names it ran
    "p50k": ["p50k_r0", "p50k_r1"],
    "p100k": ["p100k_r0", "p100k_r1"],
    "p50k_nsys": ["p50k_r0"],
    "p50k_nsys2": ["p50k_r0"],
    "p50k_nsys3": ["p50k_r0"],
}
res = {}
for tag, names in runs.items():
    toks = sum(lens[n] for n in names)
    r = {"tokens": toks, "requests": names}
    for rank in (0, 1):
        p = os.path.join(R, f"{tag}_rank{rank}.log")
        if not os.path.exists(p):
            continue
        L = lines(p)
        ph = next((x for x in L if "prefill_phases_ms" in x), None)
        if not ph:
            continue
        chunks = ph["chunks"]
        per_chunk = {s: ph["prefill_phases_ms"][s] for s in STAGES}
        total = {s: per_chunk[s] * chunks for s in STAGES}  # (PhaseTimer: mean over chunks * chunks = sum)
        ms1k = {s: total[s] / (toks / 1000) for s in STAGES}
        tsum = sum(ms1k.values())
        r[f"rank{rank}"] = {"chunks": chunks, "rows_per_chunk_mean": toks / chunks, "per_chunk_ms": per_chunk,
                            "ms_per_1k": ms1k, "sum_ms_per_1k": tsum,
                            "share_pct": {s: 100 * ms1k[s] / tsum for s in STAGES},
                            "gather_share_pct": 100 * (ms1k["gather_a"] + ms1k["gather_m"]) / tsum}
        if rank == 0:
            r["prefill_s"] = [x["prefill_s"] for x in L if "prefill_s" in x]
            prof = next((x for x in L if "profile" in x), None)
            if prof:
                r["lanes_prefill_ms_mean"] = prof["profile"]["prefill_ms"]
                r["phase_coverage_pct"] = 100 * tsum * (toks / 1000) / (prof["profile"]["prefill_ms"] * prof["profile"]["prefills"])
            r["tok_per_s"] = [lens[n] / s for n, s in zip(names, r["prefill_s"])]
        eg = next((x for x in L if "prefill_engram_ms" in x), None)
        if eg is None:
            eg = next((x["follow_profile"] for x in L if "follow_profile" in x and "prefill_engram_ms" in x["follow_profile"]), None)
        if eg:
            r[f"rank{rank}"]["prefill_engram_ms_per_call"] = eg["prefill_engram_ms"]
    res[tag] = r

# nsys kernel buckets (rank0, 50K, one rep)
kb = {}
kp = os.path.join(R, "p50k_nsys3_rank0_cuda_gpu_kern_sum.csv")
if os.path.exists(kp):
    rows = list(csv.DictReader(open(kp)))
    toks = lens["p50k_r0"]
    def bucket(n):
        if re.search(r"grouped_mma|grouped_rows|down_combine|gateup_epilogue|group_place|rot_in_kernel<__nv_bfloat16>", n): return "experts (routed+shared, exl3 grouped)"
        if re.search(r"^_gemm$|unpack_kernel|^void <unnamed>::rot_in_kernel\(|<unnamed>::rot_in_kernel\(", n): return "dense linear (rot_in + unpack->fp16 + Triton _gemm)"
        if "nccl" in n.lower(): return "NCCL allGather (TP gathers + engram exchange)"
        if re.search(r"cutlass|sgemm", n): return "cuBLAS/cutlass f32 sgemm"
        if re.search(r"_sparse_attn|_index_score|topk|_rope|_attn|_kv|_compress|_window", n): return "attention/indexer/topk/rope"
        if re.search(r"^_hc_", n): return "hyper-connection mixes (_hc_*)"
        if re.search(r"engram", n): return "engram"
        return "other"
    tot = sum(float(r["Total Time (ns)"]) for r in rows)
    for r in rows:
        b = bucket(r["Name"])
        kb.setdefault(b, 0.0)
        kb[b] += float(r["Total Time (ns)"])
    kb = {b: {"ms": v / 1e6, "ms_per_1k": v / 1e6 / (toks / 1000), "pct": 100 * v / tot} for b, v in sorted(kb.items(), key=lambda x: -x[1])}
    top = [{"pct": float(r["Time (%)"]), "total_ms": float(r["Total Time (ns)"]) / 1e6, "ms_per_1k": float(r["Total Time (ns)"]) / 1e6 / (toks / 1000),
            "instances": int(r["Instances"]), "avg_us": float(r["Avg (ns)"]) / 1e3, "name": r["Name"], "bucket": bucket(r["Name"])} for r in rows[:20]]
    res["nsys_p50k_rank0"] = {"kernel_total_ms": tot / 1e6, "tokens": toks, "buckets": kb, "top20": top}
json.dump(res, open(os.path.join(D, "summary.json"), "w"), indent=1)

for tag in ("p50k", "p100k", "p50k_nsys", "p50k_nsys2", "p50k_nsys3"):
    r = res.get(tag)
    if not r: continue
    print(f"== {tag} tokens={r['tokens']} prefill_s={r.get('prefill_s')} tok/s={[round(x) for x in r.get('tok_per_s', [])]} coverage={r.get('phase_coverage_pct', 0):.1f}%")
    for rank in (0, 1):
        k = r.get(f"rank{rank}")
        if not k: continue
        order = sorted(STAGES, key=lambda s: -k["ms_per_1k"][s])
        print(f"  rank{rank} chunks={k['chunks']} rows/chunk={k['rows_per_chunk_mean']:.0f} sum={k['sum_ms_per_1k']:.1f} ms/1K gather_a+m={k['gather_share_pct']:.1f}%")
        print("   " + "  ".join(f"{s}={k['ms_per_1k'][s]:.1f}({k['share_pct'][s]:.1f}%)" for s in order))
if "nsys_p50k_rank0" in res:
    n = res["nsys_p50k_rank0"]
    print(f"== nsys p50k rank0 kernel_total_ms={n['kernel_total_ms']:.0f}")
    for b, v in n["buckets"].items():
        print(f"  {v['ms_per_1k']:6.1f} ms/1K {v['pct']:5.1f}%  {b}")
    for t in n["top20"]:
        print(f"  {t['pct']:5.1f}% {t['ms_per_1k']:6.1f} ms/1K n={t['instances']:5d} avg={t['avg_us']:8.1f}us [{t['bucket'][:12]}] {t['name'][:90]}")
