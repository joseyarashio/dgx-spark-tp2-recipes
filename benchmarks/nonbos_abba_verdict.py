#!/usr/bin/env python3
"""Verdict for run_nonbos_abba.sh (rules: gates/nonbos_guard_predeclared_gates.md + gates/nonbos_guard_amendment1_abba.md).
usage: nonbos_abba_verdict.py TOP"""
import json, os, re, statistics, sys
from datetime import datetime

T = sys.argv[1]
ARMS = [("r1_off", "off"), ("r2_on", "on"), ("r3_on", "on"), ("r4_off", "off")]


def load(p):
    try:
        return json.load(open(p))
    except Exception:
        return None


def frac(v):
    a, b = v.split("/")
    return int(a), int(b)


def arm(tag):
    d = os.path.join(T, tag)
    r = {}
    ex = load(f"{d}/exact.json")
    if ex:
        r["exact"] = {x["name"]: x.get("token_sha") for x in ex}
    pr = load(f"{d}/probe.json")
    if pr:
        r["probe_total"], r["probe_cases"] = pr["total"], pr["summary"]
    vl = open(f"{d}/vision.log").read() if os.path.exists(f"{d}/vision.log") else ""
    ok = [bool(re.search(r"circle.*red", vl.split("[Challenge 2")[0].split("[Challenge 1")[-1], re.I | re.S)),
          bool(re.search(r"square.*green", vl.split("[Challenge 3")[0].split("[Challenge 2")[-1], re.I | re.S)),
          bool(re.search(r"\b4\b|four", vl.split("[Challenge 4")[0].split("[Challenge 3")[-1], re.I)),
          "INVOICE-8899" in vl.split("[Challenge 4")[-1]] if "[Challenge 4" in vl else [False] * 4
    r["vision_probe"] = f"{sum(ok)}/4"
    cd = load(f"{d}/cold.json")
    if cd:
        r["cold"] = cd["summary"]
    dg = load(f"{d}/decode_gate.json")
    if dg:
        r["decode"] = dg.get("summary")
    s = load(f"{d}/scenario/summary.json")
    if s:
        g, o, sc = s["gates"], s["observe"], s["scenarios"]
        rows = [json.loads(l) for l in open(f"{d}/scenario/rows.jsonl")]
        s8 = [x for x in rows if x.get("scenario") == "S8" and x.get("status") == 200]
        r["scenario"] = {"main_completed": o.get("main_load_completed"), "valid_excl_429": g.get("main_valid_delivery_excl_429"),
                         "main_429": (g.get("main_429") or {}).get("n"), "engine_failures": len(g.get("engine_failures(5xx or truncated 200)") or []),
                         "dsml_tools": len(g.get("dsml_leak_with_tools_active") or []), "abort": g.get("abort"),
                         "S5": o.get("S5_vision_ok"), "S6": o.get("S6_correct"), "loop": o.get("loop_shadow_all"),
                         "S1_ttft_p50": sc.get("S1", {}).get("ttft_p50"), "S8_wrong": [sum(1 for x in s8 if not x.get("fp_ok")), len(s8)],
                         "clock": o.get("clock_loaded")}
        env = load(f"{d}/scenario/env.json") or {}
        ev = [json.loads(l) for l in open(f"{d}/scenario/events.jsonl")]
        t0 = datetime.strptime(env["start"], "%Y-%m-%d %H:%M:%S").timestamp() if env.get("start") else None
        t1 = t0 + max(e.get("t", 0) for e in ev) if t0 else None
    else:
        t0 = t1 = None
    mp = f"{d}/mem/mem.jsonl"
    if os.path.exists(mp) and t0:
        rows = [json.loads(l) for l in open(mp)]
        rows = [x for x in rows if t0 <= x["ts"] <= t1]
        m = {}
        for node in ("n1", "n2"):
            av = sorted(x[node]["MemAvailable"] for x in rows if x.get(node) and x[node].get("MemAvailable") is not None)
            sw = [x[node].get("SwapUsed") for x in rows if x.get(node) and x[node].get("SwapUsed") is not None]
            m[node] = {"n": len(av), "min": round(av[0], 3) if av else None, "p1": round(av[len(av) // 100], 3) if av else None,
                       "median": round(av[len(av) // 2], 3) if av else None, "swap_growth": round(sw[-1] - sw[0], 3) if sw else None}
        r["mem"] = m
    return r


A = {tag: arm(tag) for tag, _ in ARMS}
OFF = [A["r1_off"], A["r4_off"]]
ON = [A["r2_on"], A["r3_on"]]
C, notes = {}, []
mean = lambda xs: statistics.mean(xs) if xs and None not in xs else None

# hard: off-path identity
a0 = load(f"{T}/a0_exact.json")
if a0:
    a0 = {x["name"]: x.get("token_sha") for x in a0}
    C["off_identity"] = all(x.get("exact") and all(a0[k] == x["exact"].get(k) for k in a0) for x in OFF)
    C["on_changed_exact"] = sorted({k for x in ON if x.get("exact") for k in a0 if a0[k] != x["exact"].get(k)})
C["gates_txt"] = open(f"{T}/gates.txt").read().strip() if os.path.exists(f"{T}/gates.txt") else None

# efficacy
if all(x.get("probe_total") for x in OFF + ON):
    sens = all(x["probe_cases"]["hi_nosys_nothink"]["broken"] >= 6 for x in OFF)
    off_mean = mean([x["probe_total"]["nosys_broken"] for x in OFF])
    C["probe_sensitive"] = sens
    C["probe"] = {t: {"nosys": f'{A[t]["probe_total"]["nosys_broken"]}/{A[t]["probe_total"]["nosys_n"]}',
                      "hi": f'{A[t]["probe_cases"]["hi_nosys_nothink"]["broken"]}/{A[t]["probe_cases"]["hi_nosys_nothink"]["n"]}',
                      "hi_greedy_broken": A[t]["probe_cases"]["hi_nosys_nothink"]["greedy_broken"],
                      "lang_cjk": A[t]["probe_total"]["lang_cjk_ascii_prompts"],
                      "q_mark_cjk": A[t]["probe_cases"]["q_mark"]["lang_cjk"]} for t, _ in ARMS}
    C["efficacy"] = None if not sens else all(x["probe_cases"]["hi_nosys_nothink"]["broken"] == 0 and not x["probe_cases"]["hi_nosys_nothink"]["greedy_broken"]
                                              and x["probe_total"]["nosys_broken"] <= max(2, 0.10 * off_mean) for x in ON)

# correctness
q = {}
if all(x.get("scenario") for x in OFF + ON):
    q["S8_engine_dsml_zero"] = all(x["scenario"]["S8_wrong"][0] == 0 and x["scenario"]["engine_failures"] == 0 and x["scenario"]["dsml_tools"] == 0 for x in OFF + ON)
    for k in ("S5", "S6"):
        po = [frac(x["scenario"][k]) for x in OFF if x["scenario"].get(k)]
        pn = [frac(x["scenario"][k]) for x in ON if x["scenario"].get(k)]
        if po and pn:
            ok_o, n_o = sum(a for a, _ in po), sum(b for _, b in po)
            ok_n, n_n = sum(a for a, _ in pn), sum(b for _, b in pn)
            if n_o and n_n:
                q[k] = ok_n / n_n >= ok_o / n_o - 1 / min(n_o, n_n)
                notes.append(f"{k} pooled OFF {ok_o}/{n_o} ON {ok_n}/{n_n}")
    lo = [frac(x["scenario"]["loop"])[0] for x in OFF if x["scenario"].get("loop")]
    ln = [frac(x["scenario"]["loop"])[0] for x in ON if x["scenario"].get("loop")]
    if lo and ln:
        q["loop"] = sum(ln) <= sum(lo) + 1
C["vision_probe"] = {t: A[t].get("vision_probe") for t, _ in ARMS}
C["quality_items"] = q
C["quality"] = bool(q) and all(q.values())

# speed
sp = {}
for size in ("8k", "32k"):
    vo = [x.get("cold", {}).get(size, {}).get("median") for x in OFF]
    vn = [x.get("cold", {}).get(size, {}).get("median") for x in ON]
    if None in vo + vn:
        continue
    mo, mn = mean(vo), mean(vn)
    aa = max(abs(vo[0] - vo[1]), abs(vn[0] - vn[1]))
    both_below = max(vn) < min(vo)
    ok = mn >= 0.95 * mo or (mo - mn <= aa and not both_below)
    sp[f"cold_{size}"] = ok
    notes.append(f"cold {size}: OFF {vo} ON {vn} ratio {mn / mo:.3f} A/A {aa:.1f}" + ("" if mn >= 0.95 * mo else (" not attributed" if ok else "")))
if all(x.get("decode") for x in OFF + ON):
    low = []
    for k in ("sweep_greedy_tps", "sweep_mtp_accept", "c2_agg", "c4_agg", "c8_agg"):
        mo, mn = mean([x["decode"].get(k) for x in OFF]), mean([x["decode"].get(k) for x in ON])
        if mo is None or mn is None or mn < 0.95 * mo:
            low.append(k)
        notes.append(f"decode {k}: OFF {mo} ON {mn}")
    conc = [k for k in low if k.startswith("c")]
    sp["decode"] = not [k for k in low if not k.startswith("c")] and len(conc) <= 1
    if conc and sp["decode"]:
        notes.append(f"{conc[0]} below 95% alone: not attributed")
    C["decode_below_95"] = low
if all(x.get("scenario") and x["scenario"].get("main_completed") for x in OFF + ON):
    sp["capacity"] = mean([x["scenario"]["main_completed"] for x in ON]) >= 0.85 * mean([x["scenario"]["main_completed"] for x in OFF])
C["speed_items"] = sp
C["speed"] = bool(sp) and all(sp.values())

# memory
mem = {}
if all(x.get("mem") for x in OFF + ON):
    for node in ("n1", "n2"):
        lower = all(b["mem"][node]["min"] < a["mem"][node]["min"] and b["mem"][node]["median"] < a["mem"][node]["median"] for a in OFF for b in ON)
        eff_min = mean([a["mem"][node]["min"] for a in OFF]) - mean([b["mem"][node]["min"] for b in ON])
        eff_med = mean([a["mem"][node]["median"] for a in OFF]) - mean([b["mem"][node]["median"] for b in ON])
        aa = max(abs(OFF[0]["mem"][node]["min"] - OFF[1]["mem"][node]["min"]), abs(ON[0]["mem"][node]["min"] - ON[1]["mem"][node]["min"]))
        mem[node] = not (lower and eff_min > 0.3)
        notes.append(f"mem {node}: {'COSTS_MEMORY' if lower else 'NO_BINARY_EFFECT'} effect min {eff_min:+.3f} median {eff_med:+.3f} GiB (OFF-ON), A/A min spread {aa:.3f}")
C["memory_items"] = mem
C["memory"] = bool(mem) and all(mem.values())
C["notes"] = notes

ok = not C["gates_txt"] and C.get("off_identity") and C.get("efficacy") is True and C["quality"] and C["speed"] and C["memory"]
out = {"arms": A, "checks": C, "verdict": "ADOPT_CANDIDATE" if ok else "HOLD",
       "fails": [k for k in ("off_identity", "efficacy", "quality", "speed", "memory") if C.get(k) is not True] + (["hard_gate"] if C["gates_txt"] else [])}
print(json.dumps(out, ensure_ascii=False, indent=1))
