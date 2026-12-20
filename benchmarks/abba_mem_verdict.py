#!/usr/bin/env python3
"""Verdict for run_abba_mem_p22_p23.sh (predeclared). Per arm from mem/mem.jsonl (1 s) and scenario/:
Node1 MemAvailable min / p1 / median / seconds < 3.0 and < 2.8, swap growth (SwapUsed last - first, GiB), rank0
VmSwap end, vmstat pswpout / pgscan_direct / allocstall / compact_stall deltas, rank0 RssAnon start->end, ABORT, main
load valid/total, S4 DSML leaks. Binary effect only if both arms of one binary are worse than both arms of the other on
swap growth AND seconds < 3.0. Last line: VERDICT ..."""
import json, os, sys

top = sys.argv[1]
arms = [("r1_p22", "p22"), ("r2_p23", "p23"), ("r3_p23", "p23"), ("r4_p22", "p22")]
res = {}
for tag, kind in arms:
    d = os.path.join(top, tag)
    try:
        rows = [json.loads(l) for l in open(os.path.join(d, "mem", "mem.jsonl"))]
    except Exception as e:
        print(tag, "missing", e); continue
    av = [r["n1"]["MemAvailable"] for r in rows]
    s = sorted(av)
    vm0, vm1 = rows[0].get("vm", {}), rows[-1].get("vm", {})
    x = {"kind": kind, "n": len(av), "min": round(min(av), 3), "p1": round(s[len(s) // 100], 3), "median": round(s[len(s) // 2], 3),
         "s_lt30": sum(v < 3.0 for v in av), "s_lt28": sum(v < 2.8 for v in av),
         "swap_growth": round(rows[-1]["n1"]["SwapUsed"] - rows[0]["n1"]["SwapUsed"], 3),
         "r0_anon": [rows[0].get("rank0", {}).get("RssAnon"), rows[-1].get("rank0", {}).get("RssAnon")],
         "r0_swap_end": rows[-1].get("rank0", {}).get("VmSwap"),
         "vm": {k: vm1.get(k, 0) - vm0.get(k, 0) for k in ("pswpout", "pswpin", "pgscan_direct", "allocstall_normal", "compact_stall")}}
    try:
        ev = [json.loads(l) for l in open(os.path.join(d, "scenario", "events.jsonl"))]
        x["abort"] = [e.get("reason") for e in ev if e["kind"] == "ABORT"]
        sr = [json.loads(l) for l in open(os.path.join(d, "scenario", "rows.jsonl"))]
        main = [r for r in sr if r.get("scenario", "").startswith("S")]
        x["main_valid"] = [sum(1 for r in main if r.get("valid")), len(main)]
        s4 = [r for r in main if r["scenario"] == "S4" and r.get("status") == 200]
        x["s4_dsml"] = [sum(1 for r in s4 if r.get("dsml_in_content")), len(s4)]
    except Exception as e:
        x["scenario_err"] = str(e)
    try:
        lg = open(os.path.join(d, "rank0.log"), errors="replace").read()
        x["learned"] = lg.count("tokens to disk"); x["recalled"] = lg.count("from disk")
    except Exception:
        pass
    res[tag] = x
    print(tag, json.dumps(x))
json.dump(res, open(os.path.join(top, "verdict.json"), "w"), indent=1)
if len(res) < 4:
    print("VERDICT INCONCLUSIVE missing arms"); sys.exit(0)
p22 = [res["r1_p22"], res["r4_p22"]]; p23 = [res["r2_p23"], res["r3_p23"]]
def worse(a, b):  # every arm of a worse than every arm of b on both metrics
    return all(x["swap_growth"] > y["swap_growth"] and x["s_lt30"] > y["s_lt30"] for x in a for y in b)
if worse(p23, p22):
    print("VERDICT FIX_COSTS_MEMORY both p23 arms worse than both p22 arms (swap growth and seconds < 3.0)")
elif worse(p22, p23):
    print("VERDICT P22_WORSE both p22 arms worse than both p23 arms")
else:
    print("VERDICT NO_BINARY_EFFECT memory differences within the A/A band (drift/state, not the fix)")
