#!/usr/bin/env python3
"""Verdict for run_arena_r1_window.sh (rules: gates/arena_r1_prodwindow_gates.md). usage: arena_window_verdict.py TOP"""
import json, os, re, statistics, sys
from datetime import datetime

T = sys.argv[1]
B = os.path.dirname(os.path.abspath(__file__))
REF = os.path.join(B, "results", "memtrim_prodwindow_20261226_1307")
mean = statistics.mean


def load(p):
    try:
        return json.load(open(p))
    except Exception:
        return None


def frac(v):
    a, b = str(v).split("/")
    return int(a), int(b)


def rate_ok(x, ref):
    (a, n), (b, m) = frac(x), frac(ref)
    return n > 0 and a / n >= b / m - 1 / min(n, m)


def scen(d):
    s = load(f"{d}/scenario/summary.json")
    if not s:
        return None
    g, o, sc = s["gates"], s["observe"], s["scenarios"]
    m2 = o.get("M2_correct_by_effort") or {}
    fe = None
    fp = f"{d}/full_eval_path.txt"
    if os.path.exists(fp):
        fe = load(open(fp).read().strip())
    bank = fe["question_bank"]["summary"]["overall"] if fe and "question_bank" in fe else None
    env = load(f"{d}/scenario/env.json") or {}
    ev = [json.loads(l) for l in open(f"{d}/scenario/events.jsonl")]
    t0 = datetime.strptime(env["start"], "%Y-%m-%d %H:%M:%S").timestamp()
    t1 = t0 + max(e.get("t", 0) for e in ev)
    mem = {}
    rows = [json.loads(l) for l in open(f"{d}/mem/mem.jsonl")] if os.path.exists(f"{d}/mem/mem.jsonl") else []
    rows = [x for x in rows if t0 <= x["ts"] <= t1]
    for n in ("n1", "n2"):
        av = sorted(x[n]["MemAvailable"] for x in rows if x.get(n) and x[n].get("MemAvailable") is not None)
        mem[n] = {"n": len(av), "min": av[0] if av else None, "median": av[len(av) // 2] if av else None}
    return {"bank": f"{bank['passed']}/{bank['total']}" if bank else None,
            "M2": f"{sum(frac(v)[0] for v in m2.values())}/{sum(frac(v)[1] for v in m2.values())}" if m2 else None,
            "S1_tool_ok": g.get("S1_tool_ok"), "S5": o.get("S5_vision_ok"), "S6": o.get("S6_correct"),
            "main_completed": o.get("main_load_completed"), "P0_ttft_p50": (g.get("P0_probe") or {}).get("ttft_p50"),
            "S3a_ttft_p50": sc.get("S3a", {}).get("ttft_p50"), "mem": mem, "abort": g.get("abort")}


X, R = scen(T), scen(REF)
C, notes, fails, MEM = {}, [], [], {}
gates_txt = open(f"{T}/gates.txt").read().strip() if os.path.exists(f"{T}/gates.txt") else ""
rolled = "ROLLBACK" in gates_txt
if X and R:
    for k in ("bank",):
        C[k] = X[k] is not None and frac(X[k])[0] >= 28
    for k in ("M2", "S1_tool_ok", "S5", "S6"):
        C[k] = bool(X[k]) and bool(R[k]) and rate_ok(X[k], R[k])
    C["main_completed"] = bool(X["main_completed"]) and X["main_completed"] >= 0.85 * R["main_completed"]
    for k in ("P0_ttft_p50", "S3a_ttft_p50"):
        C[k] = X[k] is not None and X[k] <= max(1.10 * R[k], R[k] + 0.3)
    xm, rm = X["mem"]["n2"], R["mem"]["n2"]
    MEM["scen_cost"] = xm["min"] is None or xm["median"] is None or xm["median"] < rm["median"] - 0.3 or xm["min"] < rm["min"] - 0.5
    MEM["scen_gain"] = xm["median"] is not None and xm["median"] >= rm["median"] + 0.2
    for k in ("bank", "M2", "S1_tool_ok", "S5", "S6", "main_completed", "P0_ttft_p50", "S3a_ttft_p50"):
        notes.append(f"{k}: window {X[k]} ref {R[k]}")
    for n in ("n1", "n2"):
        notes.append(f"scenario mem {n}: window min {X['mem'][n]['min']} median {X['mem'][n]['median']} | ref min {R['mem'][n]['min']} median {R['mem'][n]['median']}")
cold = load(f"{T}/cold.json")
if cold:
    s = cold["summary"]
    C["cold_8k"] = (s["8k"]["median"] or 0) >= 2295
    C["cold_32k"] = (s["32k"]["median"] or 0) >= 2313
    notes.append(f"cold reps {s}")
lp, lq = load(f"{T}/long_pre.json"), load(f"{T}/long_post.json")
if lp and lq:
    for k in lp["by_size"]:
        a, b = lp["by_size"][k]["tok_s"], lq["by_size"].get(k, {}).get("tok_s")
        if not b:
            C[f"long_{k}"] = False
            continue
        ok = mean(b) >= 0.95 * mean(a) or not (max(b) < min(a))
        C[f"long_{k}"] = ok
        notes.append(f"long cold {k}: pre {a} post {b} ratio {mean(b) / mean(a):.3f}" + ("" if mean(b) >= 0.95 * mean(a) else (" not attributed" if ok else "")))
dg = load(f"{T}/decode_gate_rerun.json") or load(f"{T}/decode_gate.json")
if dg:
    s = dg.get("summary", {})
    th = {"sweep_greedy_tps": 83.7, "sweep_mtp_accept": 0.70, "c2_agg": 109.4, "c4_agg": 140.0, "c8_agg": 146.8}
    low = [k for k, v in th.items() if (s.get(k) or 0) < v]
    conc = [k for k in low if k.startswith("c")]
    streams = all(s.get(f"c{c}_streams_ok") for c in (2, 4, 8))
    C["decode"] = streams and not [k for k in low if not k.startswith("c")] and len(conc) <= 1
    notes.append(f"decode {({k: s.get(k) for k in th})} verdict {dg.get('verdict')} streams_ok {streams} below {low}")
tail = load(f"{T}/tail_snapshot.json")
rtail = load(f"{REF}/tail_snapshot.json")
if tail:
    C["tail_rssshmem"] = all(tail[n].get("RssShmem", 9) <= 0.2 for n in ("n1", "n2"))
    a2 = tail.get("arena_n2") or {}
    C["mechanism_arenas_n2"] = a2.get("arenas") is not None and a2["arenas"] <= 3 and "MALLOC_ARENA_MAX=4" in (a2.get("env") or [])
    notes.append(f"tail arena probe n1 {tail.get('arena_n1')} | n2 {a2}")
    if rtail:
        h, rh = tail["n2"].get("heap"), rtail["n2"]["heap"]
        MEM["tail_cost"] = h is None or h > rh + 0.3
        MEM["tail_gain"] = h is not None and h <= rh - 0.1
        notes.append(f"tail rank1 heap {h} vs ref tail {rh}; n2 MemAvailable {tail['n2']['MemAvailable']} vs ref {rtail['n2']['MemAvailable']}; "
                     f"n1 heap {tail['n1'].get('heap')} vs ref {rtail['n1']['heap']}")
    notes.append(f"tail snapshot n1 MemAvailable {tail['n1']['MemAvailable']} RssShmem {tail['n1']['RssShmem']} heap {tail['n1'].get('heap')} | n2 {tail['n2']['MemAvailable']} {tail['n2']['RssShmem']} {tail['n2'].get('heap')}")
p0, p2 = load(f"{T}/p0_snapshot.json"), load(f"{T}/p2_snapshot.json")
if p0 and p2:
    notes.append(f"P0->P2 arena n2: {p0.get('arena_n2')} -> {p2.get('arena_n2')}; heap n2 {p0['n2'].get('heap')} -> {p2['n2'].get('heap')}")
    for n in ("n1", "n2"):
        notes.append(f"P0->P2 {n}: MemAvailable {p0[n]['MemAvailable']} -> {p2[n]['MemAvailable']}, RssShmem {p0[n]['RssShmem']} -> {p2[n]['RssShmem']}, "
                     f"zero_maps {p0[n]['zero_maps']} -> {p2[n]['zero_maps']}, SUnreclaim {p0[n].get('SUnreclaim')} -> {p2[n].get('SUnreclaim')}, rdma {p0[n].get('rdma')} -> {p2[n].get('rdma')}")
rl = [json.loads(l) for l in open(f"{T}/rails.jsonl")] if os.path.exists(f"{T}/rails.jsonl") else []
if len(rl) >= 2:
    a, b = rl[-2], rl[-1]
    grow = {f"{n}:{h}": b[n][h] - a[n][h] for n in ("n1", "n2") for h in a[n]}
    C["rails"] = all(v > 0 for v in grow.values())
    notes.append(f"rail xmit growth over cold reps (4-byte words) {grow}")
need = ["bank", "M2", "S1_tool_ok", "S5", "S6", "main_completed", "P0_ttft_p50", "S3a_ttft_p50",
        "cold_8k", "cold_32k", "long_64K", "long_128K", "long_250K", "decode", "tail_rssshmem", "rails", "mechanism_arenas_n2"]
fails = [k for k in need if C.get(k) is not True]
mem_state = ("UNVERIFIED" if not {"scen_cost", "tail_cost"} <= set(MEM) else
             "COSTS_MEMORY" if MEM["scen_cost"] or MEM["tail_cost"] else
             "GAIN" if MEM.get("scen_gain") and MEM.get("tail_gain") else "NEUTRAL")
if rolled:
    verdict = "ROLLBACK"
elif fails or mem_state == "UNVERIFIED":
    verdict = "HOLD"
elif mem_state == "COSTS_MEMORY":
    verdict = "HOLD_COSTS_MEMORY"
else:
    verdict = "ADOPT" if mem_state == "GAIN" else "HOLD_NO_GAIN"
print(json.dumps({"verdict": verdict, "fails": fails, "memory": mem_state, "memory_checks": MEM, "rollback": gates_txt or None, "checks": C, "notes": notes,
                  "window": X, "reference": R}, ensure_ascii=False, indent=1, default=str))
