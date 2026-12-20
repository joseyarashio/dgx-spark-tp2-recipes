#!/usr/bin/env python3
"""Verdict for run_abba_mem2_p22_p24.sh (predeclared). Per arm and node: MemAvailable min / p1 / median, swap growth;
rank0 RssAnon and lanes RssAnon start->end; rank1_held counts; vmstat pswpout / pgscan_direct deltas (Node1); S4 DSML,
main valid. Per node: COSTS_MEMORY if both p24 arms' min AND median are below both p22 arms'; the effect (mean p22 -
mean p24) is printed next to the A/A spread. Leak: rank 1's kept count must not exceed rank 0's prompt-cache state count at the same moment (+1), staged 0.
Last lines: one VERDICT per node, then LEAK_OK / LEAK_SUSPECT."""
import json, os, re, statistics, sys

top = sys.argv[1]


def ts(s):
    from datetime import datetime, timezone
    return datetime.fromisoformat(s[:26]).replace(tzinfo=timezone.utc).timestamp()


def arm_window(d):
    from datetime import datetime
    env = json.load(open(os.path.join(d, "scenario", "env.json")))
    t0 = datetime.strptime(env["start"], "%Y-%m-%d %H:%M:%S").astimezone().timestamp()
    return t0, t0 + 3600


def mirror(f0, f1, win):
    """(time, rank 1 kept, rank 0 prompt-cache states at the last rank 0 line before it) inside the arm's window."""
    import bisect
    r0 = []
    for l in open(f0, errors="replace"):
        m = re.match(r"(\S+)Z .*prompt cache: \d+ tokens, resumed at \d+, kept \d+; (\d+) states", l)
        if m:
            r0.append((ts(m.group(1)), int(m.group(2))))
    r0.sort()
    t0s = [t for t, _ in r0]
    out = []
    for l in open(f1, errors="replace"):
        m = re.match(r'(\S+)Z (\{"rank1_held.*)', l)
        if not m:
            continue
        t = ts(m.group(1))
        if not (win[0] <= t <= win[1]):
            continue
        i = bisect.bisect_right(t0s, t) - 1
        if i >= 0:
            out.append((round(t), json.loads(m.group(2))["rank1_held"]["kept"], r0[i][1]))
    return out
arms = [("r1_p22", "p22"), ("r2_p24", "p24"), ("r3_p24", "p24"), ("r4_p22", "p22")]
res = {}
for tag, kind in arms:
    d = os.path.join(top, tag)
    rows = [json.loads(l) for l in open(os.path.join(d, "mem", "mem.jsonl"))]
    x = {"kind": kind}
    for node in ("n1", "n2"):
        rr = [r for r in rows if r.get(node) and r[node].get("MemAvailable") is not None]
        av = sorted(r[node]["MemAvailable"] for r in rr)
        x[node] = {"min": round(av[0], 3), "p1": round(av[len(av) // 100], 3), "median": round(av[len(av) // 2], 3),
                   "swap_growth": round(rr[-1][node].get("SwapUsed", 0) - rr[0][node].get("SwapUsed", 0), 3)}
    la = [r["n2"].get("lanes_RssAnon") for r in rows if r.get("n2") and r["n2"].get("lanes_RssAnon") is not None]
    x["lanes_anon"] = [la[0], la[-1], max(la)] if la else None
    x["rank0_anon"] = [rows[0].get("rank0", {}).get("RssAnon"), rows[-1].get("rank0", {}).get("RssAnon")]
    vm0, vm1 = rows[0].get("vm", {}), rows[-1].get("vm", {})
    x["vm_n1"] = {k: vm1.get(k, 0) - vm0.get(k, 0) for k in ("pswpout", "pgscan_direct", "allocstall_normal")}
    try:
        sr = [json.loads(l) for l in open(os.path.join(d, "scenario", "rows.jsonl"))]
        main = [r for r in sr if r.get("scenario", "").startswith("S")]
        s4 = [r for r in main if r["scenario"] == "S4" and r.get("status") == 200]
        x["main_valid"] = [sum(1 for r in main if r.get("valid")), len(main)]
        x["s4_dsml"] = [sum(1 for r in s4 if r.get("dsml_in_content")), len(s4)]
        ev = [json.loads(l) for l in open(os.path.join(d, "scenario", "events.jsonl"))]
        x["abort"] = [e.get("reason") for e in ev if e["kind"] == "ABORT"]
    except Exception as e:
        x["scenario_err"] = str(e)
    try:
        r0 = open(os.path.join(d, "rank0.log"), errors="replace").read()
        x["learned"], x["recalled"] = r0.count("tokens to disk"), r0.count("from disk")
        held = [json.loads(m)["rank1_held"] for m in re.findall(r'\{"rank1_held": \{[^}]*\}\}', open(os.path.join(d, "rank1.log"), errors="replace").read())]
        x["held"] = {"n": len(held), "kept": [h["kept"] for h in held][-6:], "staged": [h["staged"] for h in held][-6:],
                     "kept_mib_last": held[-1]["kept_mib"] if held else None, "staged_mib_max": max((h["staged_mib"] for h in held), default=None)}
        if held:
            # scale-invariant: rank 1 mirrors rank 0's kept states, so its count must track rank 0's prompt-cache state
            # count at the same moment (ts logs), not an absolute number; staged rows must drain to 0 between recalls
            x["held"]["vs_rank0"] = mirror(os.path.join(top, "ts_rank0.log"), os.path.join(top, "ts_rank1.log"), arm_window(d))
            x["held"]["leak_suspect"] = any(h > r0 + 1 for _, h, r0 in x["held"]["vs_rank0"]) or held[-1]["staged"] > 0
    except Exception as e:
        x["log_err"] = str(e)
    res[tag] = x
    print(tag, json.dumps(x))
json.dump(res, open(os.path.join(top, "verdict.json"), "w"), indent=1)
p22 = [res["r1_p22"], res["r4_p22"]]
p24 = [res["r2_p24"], res["r3_p24"]]
for node in ("n1", "n2"):
    lower = all(b[node]["min"] < a[node]["min"] and b[node]["median"] < a[node]["median"] for a in p22 for b in p24)
    eff_min = statistics.mean(a[node]["min"] for a in p22) - statistics.mean(b[node]["min"] for b in p24)
    eff_med = statistics.mean(a[node]["median"] for a in p22) - statistics.mean(b[node]["median"] for b in p24)
    aa = max(abs(p22[0][node]["min"] - p22[1][node]["min"]), abs(p24[0][node]["min"] - p24[1][node]["min"]))
    print(f"VERDICT {node} {'COSTS_MEMORY' if lower else 'NO_BINARY_EFFECT'} effect min {eff_min:+.3f} GiB, median {eff_med:+.3f} GiB (p22 - p24); A/A spread of min {aa:.3f} GiB")
leak = any(res[t].get("held", {}).get("leak_suspect") for t in ("r2_p24", "r3_p24"))
print("LEAK_SUSPECT" if leak else "LEAK_OK")
