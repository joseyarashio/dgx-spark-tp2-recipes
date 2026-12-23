#!/usr/bin/env python3
"""Verdict for the TF_DS_NON_BOS_GUARD A/B (rules: gates/nonbos_guard_predeclared_gates.md). usage: nonbos_verdict.py TOP"""
import json, os, sys, glob

T = sys.argv[1]


def load(p):
    try:
        return json.load(open(p))
    except Exception:
        return None


def arm(a):
    d = os.path.join(T, a)
    r = {"dir": d}
    pr = load(f"{d}/probe.json")
    if pr:
        r["probe_total"] = pr["total"]
        r["probe_cases"] = pr["summary"]
    fe_path = open(f"{d}/full_eval_path.txt").read().strip() if os.path.exists(f"{d}/full_eval_path.txt") else None
    fe = load(fe_path) if fe_path else None
    if fe:
        qb = fe["question_bank"]
        r["bank"] = qb["summary"]["overall"]
        r["bank_fail_ids"] = sorted(x["id"] for v in qb["domains"].values() for x in v if not x.get("passed"))
        ps = fe["perf_and_stress"]
        r["cold_8k_tok_s"] = ps["cold_prefill"]["8k"].get("computed_prefill_tok_s")
        r["cold_32k_tok_s"] = ps["cold_prefill"]["32k"].get("computed_prefill_tok_s")
        r["cutin_short_ttft"] = ps["cut_in_test"]["short_behind_1s"].get("client_ttft_seconds")
    te = load(f"{d}/tooleval/result.json")
    if te:
        r["tooleval"] = {k: te.get(k) for k in ("final_score", "weighted_score", "rating", "responsiveness", "total_scenarios")}
    dg = load(f"{d}/decode_gate.json")
    if dg:
        r["decode"] = dg.get("summary")
    s = load(f"{d}/scenario/summary.json")
    if s:
        g, o, sc = s["gates"], s["observe"], s["scenarios"]
        r["scenario"] = {"main_completed": o.get("main_load_completed"), "valid_excl_429": g.get("main_valid_delivery_excl_429"),
                         "main_429": (g.get("main_429") or {}).get("n"), "engine_failures": len(g.get("engine_failures(5xx or truncated 200)") or []),
                         "dsml_tools": len(g.get("dsml_leak_with_tools_active") or []), "abort": g.get("abort"),
                         "S5": o.get("S5_vision_ok"), "S6": o.get("S6_correct"), "loop": o.get("loop_shadow_all"),
                         "M2": o.get("M2_correct_by_effort"), "clock": o.get("clock_loaded"),
                         "S1_ttft_p50": sc.get("S1", {}).get("ttft_p50")}
        rows = [json.loads(l) for l in open(f"{d}/scenario/rows.jsonl")]
        s8 = [x for x in rows if x.get("scenario") == "S8" and x.get("status") == 200]
        r["scenario"]["S8_wrong"] = [sum(1 for x in s8 if not x.get("fp_ok")), len(s8)]
        tel = [json.loads(l) for l in open(f"{d}/scenario/telemetry.jsonl")]
        n1 = [x["n1_mem"] for x in tel if x.get("n1_mem") is not None]
        n2 = [x["n2_mem"] for x in tel if x.get("n2_mem") is not None]
        r["mem_min"] = {"n1": round(min(n1), 2) if n1 else None, "n2": round(min(n2), 2) if n2 else None}
    ex = load(f"{d}/exact.json")
    if ex:
        r["exact"] = {x["name"]: x.get("token_sha") for x in ex}
    return r


def frac(v):
    a, b = v.split("/")
    return int(a), int(b)


A0 = load(f"{T}/a0_exact.json")
off, on = arm("off"), arm("on")
out = {"off": off, "on": on, "checks": {}}
C = out["checks"]
if A0 and off.get("exact"):
    a0 = {x["name"]: x.get("token_sha") for x in A0}
    C["H2_off_identity"] = all(a0[k] == off["exact"].get(k) for k in a0)
if off.get("exact") and on.get("exact"):
    C["on_changed_exact"] = [k for k in off["exact"] if off["exact"][k] != on["exact"].get(k)]
po, pn = off.get("probe_total"), on.get("probe_total")
if po and pn:
    hi_off = off["probe_cases"]["hi_nosys_nothink"]
    hi_on = on["probe_cases"]["hi_nosys_nothink"]
    sens = po["nosys_broken"] >= 0.30 * po["nosys_n"] and hi_off["broken"] >= 6
    C["probe_sensitive"] = sens
    C["probe"] = {"off_nosys_broken": f'{po["nosys_broken"]}/{po["nosys_n"]}', "on_nosys_broken": f'{pn["nosys_broken"]}/{pn["nosys_n"]}',
                  "off_hi": f'{hi_off["broken"]}/{hi_off["n"]}', "on_hi": f'{hi_on["broken"]}/{hi_on["n"]}',
                  "on_hi_greedy_broken": hi_on["greedy_broken"], "lang_cjk_off": po["lang_cjk_ascii_prompts"], "lang_cjk_on": pn["lang_cjk_ascii_prompts"],
                  "per_case_off": {k: v["broken"] for k, v in off["probe_cases"].items()}, "per_case_on": {k: v["broken"] for k, v in on["probe_cases"].items()}}
    C["efficacy"] = (None if not sens else (hi_on["broken"] == 0 and not hi_on["greedy_broken"] and pn["nosys_broken"] <= max(2, 0.10 * po["nosys_broken"])))
q = []
if off.get("bank") and on.get("bank"):
    q.append(on["bank"]["passed"] >= 28 and on["bank"]["passed"] >= off["bank"]["passed"] - 1)
if off.get("tooleval") and on.get("tooleval") and off["tooleval"].get("final_score") is not None and on["tooleval"].get("final_score") is not None:
    q.append(on["tooleval"]["final_score"] >= off["tooleval"]["final_score"] - 5)
so, sn = off.get("scenario"), on.get("scenario")
if so and sn:
    for k in ("S5", "S6"):
        if so.get(k) and sn.get(k):
            q.append(frac(sn[k])[0] >= frac(so[k])[0] - 1)
    q.append(sn["S8_wrong"][0] <= so["S8_wrong"][0] + 1)
    if so.get("loop") and sn.get("loop"):
        q.append(frac(sn["loop"])[0] <= frac(so["loop"])[0] + 1)
    q.append(sn["engine_failures"] == 0 and sn["dsml_tools"] == 0)
    m2o = sum(frac(v)[0] for v in (so.get("M2") or {}).values()); m2n = sum(frac(v)[0] for v in (sn.get("M2") or {}).values())
    q.append(m2n >= m2o - 1)
C["quality_items"] = q
C["quality"] = bool(q) and all(q)
sp, notes = [], []
do, dn = off.get("decode"), on.get("decode")
if do and dn:
    low = [k for k in ("sweep_greedy_tps", "sweep_mtp_accept", "c2_agg", "c4_agg", "c8_agg") if dn.get(k) is None or do.get(k) is None or dn[k] < 0.95 * do[k]]
    C["decode_below_95"] = low
    conc = [k for k in low if k.startswith("c")]
    if [k for k in low if not k.startswith("c")] or len(conc) > 1:
        sp.append(False)
    else:
        sp.append(True)
        if conc:
            notes.append(f"{conc[0]} below 95% alone: not attributed")
for k in ("cold_8k_tok_s", "cold_32k_tok_s"):
    if off.get(k) and on.get(k):
        sp.append(on[k] >= 0.95 * off[k])
if so and sn and so.get("main_completed") and sn.get("main_completed"):
    sp.append(sn["main_completed"] >= 0.85 * so["main_completed"])
C["speed_items"] = sp
C["speed"] = bool(sp) and all(sp)
C["speed_notes"] = notes
if off.get("mem_min") and on.get("mem_min") and None not in off["mem_min"].values() and None not in on["mem_min"].values():
    C["memory"] = on["mem_min"]["n1"] >= off["mem_min"]["n1"] - 0.3 and on["mem_min"]["n2"] >= off["mem_min"]["n2"] - 0.3
ok = C.get("efficacy") is True and C.get("quality") and C.get("speed") and C.get("memory")
out["verdict"] = "ADOPT_CANDIDATE" if ok else "HOLD"
out["fails"] = [k for k in ("efficacy", "quality", "speed", "memory") if C.get(k) is not True]
print(json.dumps(out, ensure_ascii=False, indent=1))
