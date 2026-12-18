#!/usr/bin/env python3
"""Apples-to-apples cold/warm prefill + multi-needle recall benchmark for 50.5K & 103K contexts.
Reads both wall-clock TTFT and TensorFold engine telemetry (`tensorfold.prefill_seconds`)."""
import argparse, json, sys, time, urllib.request

URL = "http://127.0.0.1:8888/v1/chat/completions"
MODEL = "DeepSeek-V4.1-Flash-1214-TF"

SENTENCES = [
    "Distributed storage engines reconcile write-ahead logs across quorum replicas while bounding tail latency under compaction.",
    "High-frequency telemetry collectors partition ring buffers per NUMA domain to avoid cross-socket cache line invalidations.",
    "Formal verification of asynchronous consensus protocols relies on inductive invariants over monotonically advancing epochs.",
    "Adaptive congestion control estimates bottleneck bandwidth and minimum round-trip propagation delay from packet acknowledgments.",
    "Compiler register allocators balance live-range splitting against spill code insertion inside latency-critical inner loops.",
    "Sparse matrix factorization exploits block structure to preserve L2 cache locality during batched triangular solves.",
    "Cryptographic key rotation protocols decouple envelope encryption keys from immutable cold-archive object manifests.",
    "Kernel memory allocators segregate slab caches by object lifetime to minimize external fragmentation under bursty workloads.",
]

def build_haystack(n_repeats: int, salt: str, needles: list[tuple[float, str, str]]) -> str:
    blocks = []
    for i in range(n_repeats):
        s = SENTENCES[i % len(SENTENCES)]
        blocks.append(f"[DOC-{salt}-{i:05d}] {s} Metric checksum={((i * 2654435761) ^ 0x5A3C) & 0xFFFF:04x}.")
    for frac, key, val in reversed(needles):
        idx = int(len(blocks) * frac)
        blocks.insert(idx, f"[CLASSIFIED-RECORD-{salt}] The exact verified {key} is {val}. Record this value verbatim.")
    return "\n".join(blocks)

def run_chat(prompt: str, max_tokens: int = 128) -> dict:
    body = {
        "model": MODEL,
        "messages": [{"role": "user", "content": prompt}],
        "max_tokens": max_tokens,
        "temperature": 0.0,
        "seed": 42,
        "reasoning_effort": "none",
    }
    req = urllib.request.Request(URL, data=json.dumps(body).encode(), headers={"Content-Type": "application/json"})
    t0 = time.perf_counter()
    with urllib.request.urlopen(req, timeout=600) as r:
        obj = json.load(r)
    wall_s = time.perf_counter() - t0
    msg = obj["choices"][0]["message"]
    usage = obj.get("usage") or {}
    tf = obj.get("tensorfold") or {}
    pt = usage.get("prompt_tokens", 0)
    cached = (usage.get("prompt_tokens_details") or {}).get("cached_tokens", 0)
    ct = usage.get("completion_tokens", 0)
    pf_s = tf.get("prefill_seconds")
    pf_tok_s = (pt / pf_s) if pf_s and pf_s > 0 else (pt / wall_s)
    return {
        "prompt_tokens": pt,
        "cached_tokens": cached,
        "completion_tokens": ct,
        "prefill_s": round(pf_s, 4) if pf_s is not None else None,
        "wall_s": round(wall_s, 4),
        "prefill_tok_s": round(pf_tok_s, 1),
        "reply": (msg.get("content") or "").strip(),
    }

def run_case(name: str, n_repeats: int, salt: str, needles: list[tuple[float, str, str]]) -> dict:
    hay = build_haystack(n_repeats, salt, needles)
    q = "\n\nList the exact values for " + ", ".join(k for _, k, _ in needles) + " from the CLASSIFIED-RECORD lines above. Reply concisely with all values."
    cold = run_chat(hay + q, max_tokens=96)
    cold["needles_found"] = sum(1 for _, _, v in needles if v in cold["reply"])
    cold["needles_total"] = len(needles)
    cold["ok"] = cold["needles_found"] == len(needles)

    q2 = "\n\nRepeat ONLY the final value (" + needles[-1][1] + ") from the CLASSIFIED-RECORD above."
    warm = run_chat(hay + q2, max_tokens=32)
    warm["ok"] = needles[-1][2] in warm["reply"]
    res = {"name": name, "cold": cold, "warm": warm}
    st = "PASS" if cold["ok"] else "FAIL"
    c_pt, c_ca, c_pf, c_w, c_tps = cold["prompt_tokens"], cold["cached_tokens"], cold["prefill_s"], cold["wall_s"], cold["prefill_tok_s"]
    c_nf, c_nt = cold["needles_found"], cold["needles_total"]
    w_pt, w_ca, w_pf, w_w, w_ok = warm["prompt_tokens"], warm["cached_tokens"], warm["prefill_s"], warm["wall_s"], warm["ok"]
    print(f"[{name}] COLD: pt={c_pt} cached={c_ca} pf_s={c_pf} wall_s={c_w} prefill={c_tps} tok/s needles={c_nf}/{c_nt} ({st})", flush=True)
    print(f"[{name}] WARM: pt={w_pt} cached={w_ca} pf_s={w_pf} wall_s={w_w} ok={w_ok}", flush=True)
    return res

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--label", required=True)
    ap.add_argument("--salt", required=True)
    ap.add_argument("--out", default="")
    args = ap.parse_args()

    results = {"label": args.label, "salt": args.salt, "cases": []}
    results["cases"].append(run_case(
        "50k_3needle", 1600, f"{args.salt}A",
        [(0.12, "ALPHA_CODE", f"COBALT-{args.salt}-4821"),
         (0.51, "BETA_CODE", f"QUARTZ-{args.salt}-9137"),
         (0.89, "GAMMA_CODE", f"AMBER-{args.salt}-2604")],
    ))
    results["cases"].append(run_case(
        "103k_3needle", 3260, f"{args.salt}B",
        [(0.10, "DELTA_CODE", f"OBSIDIAN-{args.salt}-7319"),
         (0.50, "EPSILON_CODE", f"SAPPHIRE-{args.salt}-5582"),
         (0.91, "ZETA_CODE", f"TITANIUM-{args.salt}-8046")],
    ))
    all_ok = all(c["cold"]["ok"] and c["warm"]["ok"] for c in results["cases"])
    results["all_ok"] = all_ok
    if args.out:
        with open(args.out, "w") as f:
            json.dump(results, f, indent=2)
    print(f"SUMMARY [{args.label}]: all_ok={all_ok}", flush=True)
    sys.exit(0 if all_ok else 1)

if __name__ == "__main__":
    main()
