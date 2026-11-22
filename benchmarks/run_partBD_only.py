#!/usr/bin/env python3
"""Run run_full_eval.py Part B(+C) and Part D only (no 30-question bank), read-only.

usage: run_partBD_only.py <label>
Writes results/full_eval_partBD_<label>.json with the same keys as run_full_eval.py
(perf_and_stress, concurrency_and_cache, system_before/after), so it compares 1:1
with a full run's JSON.
"""
import json, os, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import run_full_eval as fe

label = sys.argv[1]
res: dict[str, object] = {"label": label, "timestamp": time.strftime("%Y-%m-%d %H:%M:%S"), "parts": "B,C,D"}
res["system_before"] = fe.get_system_metrics()
res["perf_and_stress"] = fe.run_perf_and_stress(label)
res["concurrency_and_cache"] = fe.run_concurrency_cache_benchmark(label)
res["system_after"] = fe.get_system_metrics()
out = f"/home/joseyarashio/dgx-spark-tp2-recipes/benchmarks/results/full_eval_partBD_{label}.json"
json.dump(res, open(out, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
print(f"=== Saved {out} ===")
