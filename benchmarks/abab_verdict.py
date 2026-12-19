#!/usr/bin/env python3
"""Verdict for run_abab_p20_x3gm.sh (predeclared before the run, 2026-12-19).

KEEP x3gm only if all hold:
  mean(x3gm C4) >= min(p20 C4)          decode gate reps 3 summary median per arm
  mean(x3gm C8) >= min(p20 C8)
  mean(x3gm DSML leaks) <= max(p20 DSML leaks)   no-tools S4 probe, all three conditions summed per arm
  every x3gm arm found the 220K needle, and every arm's probe/gate produced data
Otherwise REVERT. Last line: "VERDICT KEEP ..." or "VERDICT REVERT ...".
"""
import json, os, sys

top = sys.argv[1]
B = os.path.dirname(os.path.abspath(__file__))
arms = {"p20": ["r1_p20", "r3_p20"], "x3gm": ["r2_x3gm", "r4_x3gm"]}
d, missing = {}, []
for kind, tags in arms.items():
    for t in tags:
        x = {"kind": kind}
        try:
            g = json.load(open(f"{B}/results/decode_gate_abab_{t}.json"))
            s = g["summary"]
            x.update(c2=s["c2_agg"], c4=s["c4_agg"], c8=s["c8_agg"], greedy=s["sweep_greedy_tps"], mtp=s["sweep_mtp_accept"],
                     gate=g["verdict"], c4_reps=[round(r["agg_tps"], 1) for r in g["c4"]], c8_reps=[round(r["agg_tps"], 1) for r in g["c8"]])
        except Exception as e:
            missing.append(f"{t} gate: {e}")
        try:
            p = json.load(open(f"{top}/{t}/s4_probe.json"))["summary"]
            x.update(dsml=p["total"]["dsml"], probe_ok=p["total"]["ok"], probe_n=p["total"]["n"],
                     dsml_by_cond={c: (p[c]["dsml"], p[c]["ok"], p[c]["warm"]) for c in ("imprint_old", "own_arm", "cold")})
        except Exception as e:
            missing.append(f"{t} probe: {e}")
        try:
            n = json.load(open(f"{top}/{t}/needle.json"))
            x.update(needle=n["found"], needle_ttft=n["ttft"], needle_min_n1=n["min_n1_mem"])
        except Exception as e:
            missing.append(f"{t} needle: {e}")
        d[t] = x
        print(t, json.dumps(x, ensure_ascii=False))

json.dump(d, open(f"{top}/verdict.json", "w"), indent=1, ensure_ascii=False)
if missing:
    print("missing:", missing)
    print("VERDICT REVERT missing data: " + "; ".join(missing)[:200])
    sys.exit(0)
P, X = [d[t] for t in arms["p20"]], [d[t] for t in arms["x3gm"]]
mean = lambda v: sum(v) / len(v)
checks = {
    "c4": (mean([x["c4"] for x in X]), min(p["c4"] for p in P), ">="),
    "c8": (mean([x["c8"] for x in X]), min(p["c8"] for p in P), ">="),
    "dsml": (mean([x["dsml"] for x in X]), max(p["dsml"] for p in P), "<="),
}
fails = []
for k, (xv, pv, op) in checks.items():
    ok = xv >= pv if op == ">=" else xv <= pv
    print(f"check {k}: x3gm mean {xv:.2f} {op} p20 bound {pv:.2f} -> {'ok' if ok else 'FAIL'}")
    if not ok:
        fails.append(f"{k} {xv:.2f} vs {pv:.2f}")
if not all(x["needle"] for x in X):
    fails.append("x3gm needle miss")
print("VERDICT " + ("KEEP x3gm" if not fails else "REVERT " + "; ".join(fails)))
