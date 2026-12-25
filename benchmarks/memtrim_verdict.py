#!/usr/bin/env python3
"""Verdict for run_memtrim_abccba.sh (rules: gates/memtrim_stage1_predeclared_gates.md). usage: memtrim_verdict.py TOP"""
import json, os, re, statistics, sys
from datetime import datetime

T = sys.argv[1]
ARMS = ["r1_base", "r2_nccl", "r3_nm", "r4_nm", "r5_nccl", "r6_base"]
ITEMS = {"nccl": (["r2_nccl", "r5_nccl"], ["r1_base", "r6_base"]), "malloc": (["r3_nm", "r4_nm"], ["r2_nccl", "r5_nccl"])}
_NC = ["NCCL_BUFFSIZE=2097152", "NCCL_MAX_NCHANNELS=4", "NCCL_PROTO=Simple"]
_ML = ["MALLOC_ARENA_MAX=2", "MALLOC_MMAP_THRESHOLD_=131072", "MALLOC_TRIM_THRESHOLD_=131072"]
# served rank0.sh already exports MALLOC_ARENA_MAX=4 (rank1 nothing); the nm arm's later export overrides it
WANT = {"base": {"n1": ["MALLOC_ARENA_MAX=4"], "n2": []},
        "nccl": {"n1": sorted(["MALLOC_ARENA_MAX=4"] + _NC), "n2": sorted(_NC)},
        "nm": {"n1": sorted(_NC + _ML), "n2": sorted(_NC + _ML)}}
mean = lambda xs: statistics.mean(xs) if xs and None not in xs else None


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
    r = {"kind": tag.split("_", 1)[1]}
    r["snap"] = load(f"{d}/idle_snapshot.json")
    vl = open(f"{d}/vision.log").read() if os.path.exists(f"{d}/vision.log") else ""
    ok = [bool(re.search(r"circle.*red", vl.split("[Challenge 2")[0].split("[Challenge 1")[-1], re.I | re.S)),
          bool(re.search(r"square.*green", vl.split("[Challenge 3")[0].split("[Challenge 2")[-1], re.I | re.S)),
          bool(re.search(r"\b4\b|four", vl.split("[Challenge 4")[0].split("[Challenge 3")[-1], re.I)),
          "INVOICE-8899" in vl.split("[Challenge 4")[-1]] if "[Challenge 4" in vl else [False] * 4
    r["vision_probe"] = sum(ok)
    cd = load(f"{d}/cold.json")
    if cd:
        r["cold"] = cd["summary"]
    dg = load(f"{d}/decode_gate.json")
    if dg:
        r["decode"] = dg.get("summary")
    s = load(f"{d}/scenario/summary.json")
    t0 = t1 = None
    if s:
        g, o = s["gates"], s["observe"]
        rows = [json.loads(l) for l in open(f"{d}/scenario/rows.jsonl")]
        s8 = [x for x in rows if x.get("scenario") == "S8" and x.get("status") == 200]
        r["scenario"] = {"main_completed": o.get("main_load_completed"), "main_429": (g.get("main_429") or {}).get("n"),
                         "engine_failures": len(g.get("engine_failures(5xx or truncated 200)") or []),
                         "dsml_tools": len(g.get("dsml_leak_with_tools_active") or []), "abort": g.get("abort"),
                         "S5": o.get("S5_vision_ok"), "S6": o.get("S6_correct"),
                         "S8_wrong": [sum(1 for x in s8 if not x.get("fp_ok")), len(s8)]}
        env = load(f"{d}/scenario/env.json") or {}
        ev = [json.loads(l) for l in open(f"{d}/scenario/events.jsonl")]
        if env.get("start"):
            t0 = datetime.strptime(env["start"], "%Y-%m-%d %H:%M:%S").timestamp()
            t1 = t0 + max(e.get("t", 0) for e in ev)
    mp = f"{d}/mem/mem.jsonl"
    if os.path.exists(mp) and t0:
        rows = [json.loads(l) for l in open(mp)]
        rows = [x for x in rows if t0 <= x["ts"] <= t1]
        m = {}
        for node in ("n1", "n2"):
            av = sorted(x[node]["MemAvailable"] for x in rows if x.get(node) and x[node].get("MemAvailable") is not None)
            m[node] = {"n": len(av), "min": round(av[0], 3) if av else None, "median": round(av[len(av) // 2], 3) if av else None}
        r["mem"] = m
    return r


A = {t: arm(t) for t in ARMS}
gates_txt = open(f"{T}/gates.txt").read().strip() if os.path.exists(f"{T}/gates.txt") else None
env_ok = {t: bool(A[t]["snap"]) and all(A[t]["snap"][n].get("env") == WANT[A[t]["kind"]][n] for n in ("n1", "n2")) for t in ARMS}


def item(name):
    X, Y = ITEMS[name]
    xa, ya = [A[t] for t in X], [A[t] for t in Y]
    C, notes = {}, []
    C["hard"] = not gates_txt and all(env_ok[t] for t in X + Y)
    # mechanism (nccl): rank RssShmem
    if name == "nccl":
        mech = {}
        for n in ("n1", "n2"):
            ex = mean([a["snap"][n]["RssShmem"] for a in xa]); ey = mean([a["snap"][n]["RssShmem"] for a in ya])
            mech[n] = (ey - ex) >= 0.8
            notes.append(f"RssShmem {n}: ref {ey:.3f} cand {ex:.3f} GiB")
        C["mechanism"] = all(mech.values())
    # idle MemAvailable gain
    gain = {}
    for n in ("n1", "n2"):
        vx = [a["snap"][n]["MemAvailable"] for a in xa]; vy = [a["snap"][n]["MemAvailable"] for a in ya]
        eff = mean(vx) - mean(vy)
        gain[n] = eff > 0.2 and min(vx) > max(vy)
        aa = max(abs(vx[0] - vx[1]), abs(vy[0] - vy[1]))
        notes.append(f"idle MemAvailable {n}: ref {vy} cand {vx} effect {eff:+.3f} GiB A/A {aa:.3f} -> {'GAIN' if gain[n] else 'no gain'}")
        for k in ("RssAnon", "heap", "zero_rss", "Shmem"):
            notes.append(f"  {n} {k}: ref {[a['snap'][n].get(k) for a in ya]} cand {[a['snap'][n].get(k) for a in xa]}")
    # scenario-window memory cost
    cost = {}
    if all(a.get("mem") for a in xa + ya):
        for n in ("n1", "n2"):
            lower = all(b["mem"][n]["min"] < a["mem"][n]["min"] and b["mem"][n]["median"] < a["mem"][n]["median"] for a in ya for b in xa)
            eff_min = mean([a["mem"][n]["min"] for a in ya]) - mean([b["mem"][n]["min"] for b in xa])
            cost[n] = lower and eff_min > 0.3
            notes.append(f"scenario mem {n}: ref min/med {[(a['mem'][n]['min'], a['mem'][n]['median']) for a in ya]} cand {[(b['mem'][n]['min'], b['mem'][n]['median']) for b in xa]}"
                         f"{' COSTS_MEMORY' if lower else ''}")
    C["memory_gain"] = (all(gain.values()) if name == "nccl" else any(gain.values())) and not any(cost.values()) and bool(cost)
    # correctness
    q = {}
    if all(a.get("scenario") for a in xa + ya):
        q["S8_engine_dsml_zero"] = all(a["scenario"]["S8_wrong"][0] == 0 and a["scenario"]["engine_failures"] == 0 and a["scenario"]["dsml_tools"] == 0 for a in xa + ya)
        for k in ("S5", "S6"):
            po = [frac(a["scenario"][k]) for a in ya if a["scenario"].get(k)]
            pn = [frac(a["scenario"][k]) for a in xa if a["scenario"].get(k)]
            if po and pn and sum(b for _, b in po) and sum(b for _, b in pn):
                ok_o, n_o = sum(a for a, _ in po), sum(b for _, b in po)
                ok_n, n_n = sum(a for a, _ in pn), sum(b for _, b in pn)
                q[k] = ok_n / n_n >= ok_o / n_o - 1 / min(n_o, n_n)
                notes.append(f"{k} pooled ref {ok_o}/{n_o} cand {ok_n}/{n_n}")
    q["vision_4of4"] = all(a["vision_probe"] == 4 for a in xa + ya)
    C["correctness"] = bool(q) and all(q.values())
    C["correctness_items"] = q
    # speed
    sp = {}
    for size in ("8k", "32k"):
        vy = [a.get("cold", {}).get(size, {}).get("median") for a in ya]
        vx = [a.get("cold", {}).get(size, {}).get("median") for a in xa]
        if None in vx + vy:
            sp[f"cold_{size}"] = False
            continue
        my, mx = mean(vy), mean(vx)
        aa = max(abs(vy[0] - vy[1]), abs(vx[0] - vx[1]))
        okk = mx >= 0.95 * my or (my - mx <= aa and not max(vx) < min(vy))
        sp[f"cold_{size}"] = okk
        notes.append(f"cold {size}: ref {vy} cand {vx} ratio {mx / my:.3f} A/A {aa:.1f}" + ("" if mx >= 0.95 * my else (" not attributed" if okk else "")))
    if all(a.get("decode") for a in xa + ya):
        low = []
        for k in ("sweep_greedy_tps", "sweep_mtp_accept", "c2_agg", "c4_agg", "c8_agg"):
            my, mx = mean([a["decode"].get(k) for a in ya]), mean([a["decode"].get(k) for a in xa])
            if my is None or mx is None or mx < 0.95 * my:
                low.append(k)
            notes.append(f"decode {k}: ref {my} cand {mx}" + (f" ({mx / my:.3f})" if my and mx else ""))
        conc = [k for k in low if k.startswith("c")]
        sp["decode"] = not [k for k in low if not k.startswith("c")] and len(conc) <= 1
    else:
        sp["decode"] = False
    if all(a.get("scenario") and a["scenario"].get("main_completed") for a in xa + ya):
        cy, cx = mean([a["scenario"]["main_completed"] for a in ya]), mean([a["scenario"]["main_completed"] for a in xa])
        sp["capacity"] = cx >= 0.85 * cy
        notes.append(f"main completed ref {[a['scenario']['main_completed'] for a in ya]} cand {[a['scenario']['main_completed'] for a in xa]}")
    C["speed"] = all(sp.values()) and bool(sp)
    C["speed_items"] = sp
    need = ["hard", "correctness", "speed"] + (["mechanism"] if name == "nccl" else [])
    fails = [k for k in need if C.get(k) is not True]
    verdict = "HOLD" if fails else ("KEEP_CANDIDATE" if C["memory_gain"] else "NO_GAIN")
    return {"verdict": verdict, "fails": fails + ([] if C["memory_gain"] else ["memory_gain"]), "checks": C, "notes": notes}


out = {"gates_txt": gates_txt, "env_ok": env_ok, "items": {k: item(k) for k in ITEMS}, "arms": A}
if out["items"]["nccl"]["verdict"] != "KEEP_CANDIDATE":
    out["items"]["malloc"]["note"] = "item 1 not KEEP_CANDIDATE: item 2 is measured on top of it and is not read"
print(json.dumps(out, ensure_ascii=False, indent=1, default=str))
