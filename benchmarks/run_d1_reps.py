#!/usr/bin/env python3
"""Repeat run_full_eval Part D1 (4-subagent shared 30K-prefix burst via :8889) N times, read-only.
Each rep uses a fresh nonce in the codebase so the prefix is cold in RAM (Imprint may still hit), matching
how run_full_eval sees it after other parts ran. Records per-worker TTFT and engine resume timing.
usage: run_d1_reps.py <label> [reps]
"""
import concurrent.futures, json, os, statistics, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import run_full_eval as fe

label = sys.argv[1]; reps = int(sys.argv[2]) if len(sys.argv) > 2 else 5
base = fe.generate_synthetic_codebase(target_tokens=30000)
tasks = [("worker_0", "Audit the architecture, locking safety, and channel registration for race conditions.", 0),
         ("worker_1", "Identify deadlock, memory leak, and unhandled exception risks in this distributed coordinator.", 1),
         ("worker_2", "Write a complete pytest test suite covering active channels, concurrency locks, and counter polling.", 2),
         ("worker_3", "Review error handling, logging coverage, and graceful shutdown procedures under network partition.", 3)]
out = []
for r in range(reps):
    mode = "same_prefix" if r % 2 == 0 else "fresh_prefix"
    code = base if mode == "same_prefix" else f"# rep nonce {time.time_ns()}\n" + base
    def job(t):
        msgs = [{"role": "system", "content": "You are an elite principal software engineer conducting an exhaustive codebase review."},
                {"role": "user", "content": f"Here is the project codebase repository:\n```python\n{code}\n```\n\nTask: {t[1]}"}]
        return t[0], fe.stream_chat(msgs, max_tokens=256, temperature=0.20, seed=500 + t[2], base_url=fe.API_8889, timeout=300)
    t0 = time.perf_counter(); since = time.strftime("%Y-%m-%dT%H:%M:%S")
    with concurrent.futures.ThreadPoolExecutor(4) as ex:
        res = dict(ex.map(job, tasks))
    wall = time.perf_counter() - t0
    toks = sum(v.get("usage", {}).get("completion_tokens", 0) for v in res.values())
    rec = {"rep": r, "mode": mode, "wall_s": round(wall, 2), "agg_tok_s": round(toks / wall, 2),
           "ttft": {k: round(v.get("client_ttft_seconds") or -1, 2) for k, v in sorted(res.items())},
           "cached": {k: v.get("cached_tokens") for k, v in sorted(res.items())},
           "status": {k: v.get("status_code") for k, v in sorted(res.items())}}
    lg = subprocess.run(f"docker logs -t --since {since} dsv41-rank0 2>&1 | grep -E 'resumed at|done chatcmpl|from disk' | grep -E '279[0-9][0-9]|from disk'",
                        shell=True, capture_output=True, text=True).stdout
    rec["engine"] = lg.strip().splitlines()
    out.append(rec)
    print(json.dumps({k: rec[k] for k in ("rep", "mode", "wall_s", "agg_tok_s", "ttft")}), flush=True)
    time.sleep(8)
summ = {"agg_median": statistics.median(r["agg_tok_s"] for r in out),
        "agg_all": [r["agg_tok_s"] for r in out]}
json.dump({"label": label, "time": time.strftime("%F %T"), "reps": out, "summary": summ},
          open(f"/home/joseyarashio/dgx-spark-tp2-recipes/benchmarks/results/p19_fill_uaf_20261118/retest/d1_reps_{label}.json", "w"), indent=2)
print(json.dumps(summ))
