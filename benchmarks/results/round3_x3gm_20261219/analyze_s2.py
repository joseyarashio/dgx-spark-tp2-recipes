#!/usr/bin/env python3
"""S2: per-stage PhaseTimer ms/1K (both ranks), token_sha, tok/s per arm from s2/raw/<tag>_<arm>_rank{0,1}.log;
needle check on the needles runs (reply ids detokenized via prod /detokenize when available)."""
import json, os, sys, glob, urllib.request
D = os.path.dirname(os.path.abspath(__file__)); R = os.path.join(D, "s2", "raw")
lens = json.load(open("/home/joseyarashio/.cache/round2-profile/req/lengths.json"))
nm = json.load(open("/home/joseyarashio/.cache/x3gm-prof/req/needles_meta.json"))
for k, v in nm.items(): lens[k] = v["tokens"]
ST = ["embed", "engram", "mix_attn", "attn", "gather_a", "mix_ffn", "moe", "gather_m", "head"]
def L(p):
    out = []
    for ln in open(p, errors="ignore"):
        ln = ln.strip()
        if ln.startswith("{"):
            try: out.append(json.loads(ln))
            except Exception: pass
    return out
def detok(ids):
    try:
        r = urllib.request.Request("http://127.0.0.1:8888/detokenize", data=json.dumps({"tokens": ids}).encode(), headers={"content-type": "application/json"})
        return json.load(urllib.request.urlopen(r, timeout=10))["prompt"]
    except Exception as e: return None
res = {}
for p0 in sorted(glob.glob(os.path.join(R, "*_rank0.log"))):
    run = os.path.basename(p0)[:-len("_rank0.log")]
    x = L(p0); reqs = [d for d in x if "token_sha" in d]
    names = [d["name"] for d in reqs]; toks = sum(lens.get(n, 0) for n in names)
    r = {"requests": [{"name": d["name"], "sha": d["token_sha"], "seconds": d["seconds"], "reply": d.get("reply")} for d in reqs],
         "prefill_s": [d["prefill_s"] for d in x if "prefill_s" in d], "tokens": toks,
         "x3gm_log": [l.strip()[:200] for l in open(p0, errors="ignore") if "x3gm" in l][:3]}
    r["tok_s"] = [round(lens.get(d["name"], 0) / s, 1) for d, s in zip([d for d in x if "prefill_s" in d], r["prefill_s"])]
    for rank in (0, 1):
        p = os.path.join(R, f"{run}_rank{rank}.log")
        if not os.path.exists(p) or not toks: continue
        ph = next((d for d in L(p) if "prefill_phases_ms" in d), None)
        if not ph: continue
        ms1k = {s: ph["prefill_phases_ms"][s] * ph["chunks"] / (toks / 1000) for s in ST}
        r[f"rank{rank}"] = {"chunks": ph["chunks"], "ms_per_1k": {k: round(v, 1) for k, v in ms1k.items()}, "sum": round(sum(ms1k.values()), 1)}
    if run.startswith("needles"):
        r["needles"] = {}
        for d in reqs:
            txt = detok(d.get("reply") or []); want = nm.get(d["name"], {}).get("needles", [])
            r["needles"][d["name"]] = {"reply": txt, "found": None if txt is None else sum(1 for v in want if v in txt), "of": len(want)}
    res[run] = r
json.dump(res, open(os.path.join(D, "s2", "summary.json"), "w"), indent=1)
for run, r in res.items():
    print(f"== {run}: tok/s {r['tok_s']} prefill_s {r['prefill_s']} sha {[q['sha'] for q in r['requests']]}")
    for rank in (0, 1):
        k = r.get(f"rank{rank}")
        if k: print(f"   rank{rank} sum {k['sum']} ms/1K  " + " ".join(f"{s}={k['ms_per_1k'][s]}" for s in ST if s not in ('embed', 'head')))
    if "needles" in r: print("   needles", {n: (v["found"], v["of"], (v["reply"] or "")[:120]) for n, v in r["needles"].items()})
    if r["x3gm_log"]: print("   x3gm log:", r["x3gm_log"][0])
def cmp(a, b, tag):
    if a in res and b in res and "rank0" in res[a] and "rank0" in res[b]:
        A, B = res[a]["rank0"], res[b]["rank0"]
        print(f"-- {tag}: {b} vs {a}: moe {A['ms_per_1k']['moe']} -> {B['ms_per_1k']['moe']} ({100*(A['ms_per_1k']['moe']/B['ms_per_1k']['moe']-1):+.1f}% speed), "
              f"total {A['sum']} -> {B['sum']} ms/1K ({100*(A['sum']/B['sum']-1):+.1f}% speed); "
              f"tok/s {res[a]['tok_s']} -> {res[b]['tok_s']}")
for t in ("p50k", "p100k", "needles"):
    for arm in ("x3gm0", "x3gm", "x3gm2"): cmp(f"{t}_ctl", f"{t}_{arm}", t)
