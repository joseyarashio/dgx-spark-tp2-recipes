#!/usr/bin/env python3
"""Cold prefill repetitions (8K x N, 32K x M) against :8888 directly, each prompt unique (no cache hit possible).

  run_cold_prefill_reps.py OUT.json [N8=5] [N32=3]

Same prompt builder and request as run_full_eval.run_perf_and_stress (make_unique_prompt 6800 / 27500 words,
max_tokens 16, T 0, seed 42, thinking off). Before every request waits until /health live.connections == 0 (max 10
min) and records the GPU clock before/after. Reports per-rep prefill tok/s = prompt_tokens / tensorfold.prefill_seconds
and the median per size.
"""
import json, os, statistics, subprocess, sys, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from run_full_eval import stream_chat, make_unique_prompt  # noqa: E402


def conns():
    try:
        return json.loads(subprocess.check_output(["curl", "-s", "-m", "3", "http://127.0.0.1:8888/health"]))["live"]["connections"]
    except Exception:
        return -1


def clk():
    try:
        return int(subprocess.check_output(["nvidia-smi", "--query-gpu=clocks.gr", "--format=csv,noheader,nounits"]).decode().strip())
    except Exception:
        return -1


def idle(maxwait=600):
    t = time.time()
    while time.time() - t < maxwait:
        if conns() == 0:
            return round(time.time() - t, 1)
        time.sleep(2)
    return -1


def main():
    out = sys.argv[1]
    n8 = int(sys.argv[2]) if len(sys.argv) > 2 else 5
    n32 = int(sys.argv[3]) if len(sys.argv) > 3 else 3
    rows = []
    for size, words, n in (("8k", 6800, n8), ("32k", 27500, n32)):
        for i in range(n):
            waited = idle()
            time.sleep(3)
            c0 = clk()
            r = stream_chat([{"role": "user", "content": make_unique_prompt(words, f"coldreps-{size}-{i}-{time.time_ns()}")}],
                            max_tokens=16, temperature=0.0, seed=42)
            tf = r.get("tensorfold", {}) or {}
            pt = (r.get("usage") or {}).get("prompt_tokens") or 0
            ps = tf.get("prefill_seconds") or 0
            row = {"size": size, "rep": i, "status": r.get("status_code"), "prompt_tokens": pt, "prefill_seconds": ps,
                   "tok_s": round(pt / ps, 1) if ps else None, "cached": r.get("cached_tokens"), "clk": [c0, clk()],
                   "waited_idle_s": waited, "ttft": r.get("client_ttft_seconds")}
            rows.append(row)
            print(json.dumps(row), flush=True)
    summ = {}
    for size in ("8k", "32k"):
        v = [r["tok_s"] for r in rows if r["size"] == size and r["status"] == 200 and r["tok_s"] and not r["cached"]]
        summ[size] = {"n": len(v), "median": round(statistics.median(v), 1) if v else None,
                      "min": min(v) if v else None, "max": max(v) if v else None}
    json.dump({"summary": summ, "rows": rows}, open(out, "w"), indent=1)
    print("SUMMARY", json.dumps(summ))


if __name__ == "__main__":
    main()
