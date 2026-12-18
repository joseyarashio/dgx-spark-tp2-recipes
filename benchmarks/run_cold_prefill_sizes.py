#!/usr/bin/env python3
"""Cold prefill at fixed sizes (default 8K/32K/50K/100K x2) through :8888, each prompt with a unique nonce at the very START
(no prompt-cache / Imprint hit). Reports server prefill_seconds (tensorfold.prefill_seconds) tok/s and cached_tokens.
usage: run_cold_prefill_sizes.py LABEL OUT.json [--sizes 8000,32000,50000,100000] [--reps 2]"""
import argparse, json, time, urllib.request, uuid, statistics
URL = "http://127.0.0.1:8888"
ap = argparse.ArgumentParser(); ap.add_argument("label"); ap.add_argument("out")
ap.add_argument("--sizes", default="8000,32000,50000,100000"); ap.add_argument("--reps", type=int, default=2)
a = ap.parse_args()
LINES = ["Shard {i}: the compaction scheduler merged {j} sorted runs into level {k} while the bloom filter kept a {p}% false-positive rate.",
         "Record {i}: replica {j} acknowledged epoch {k} after {p} ms of fsync latency on the write-ahead log.",
         "Entry {i}: kernel {j} launched {k} CTAs per SM and reached {p}% of peak tensor throughput on the trellis decode."]
def body(n_tok, nonce):
    out, i = [f"[cold-prefill nonce {nonce}]"], 0
    while len(out) < n_tok // 29:   # ~27 tokens a line (calibrated below via usage)
        out.append(LINES[i % 3].format(i=i, j=(i * 7919) % 997, k=(i * 104729) % 31, p=(i * 13) % 100)); i += 1
    return "\n".join(out) + "\n\nIn one word: what kind of system logs are these?"
def chat(text):
    req = {"model": "current", "messages": [{"role": "user", "content": text}], "max_tokens": 1, "temperature": 0, "reasoning_effort": "none"}
    r = urllib.request.Request(URL + "/v1/chat/completions", data=json.dumps(req).encode(), headers={"content-type": "application/json"})
    t0 = time.perf_counter(); o = json.load(urllib.request.urlopen(r, timeout=900)); w = time.perf_counter() - t0
    u = o.get("usage") or {}; tf = o.get("tensorfold") or {}
    pt = u.get("prompt_tokens", 0); ca = (u.get("prompt_tokens_details") or {}).get("cached_tokens", 0); pf = tf.get("prefill_seconds")
    return {"prompt_tokens": pt, "cached_tokens": ca, "prefill_s": pf, "wall_s": round(w, 3), "tok_s": round(pt / pf, 1) if pf else round(pt / w, 1)}
res = {"label": a.label, "time": time.strftime("%F %T"), "runs": [], "by_size": {}}
for s in [int(x) for x in a.sizes.split(",")]:
    v = []
    for k in range(a.reps):
        r = chat(body(s, uuid.uuid4().hex)); r["size"] = s; r["rep"] = k; res["runs"].append(r); v.append(r["tok_s"])
        print(f"[{a.label}] {s//1000}K rep{k}: pt={r['prompt_tokens']} cached={r['cached_tokens']} pf_s={r['prefill_s']} -> {r['tok_s']} tok/s", flush=True)
    res["by_size"][f"{s//1000}K"] = {"tok_s": v, "mean": round(statistics.mean(v), 1)}
json.dump(res, open(a.out, "w"), indent=1)
print("SUMMARY", json.dumps({k: v["mean"] for k, v in res["by_size"].items()}), flush=True)
