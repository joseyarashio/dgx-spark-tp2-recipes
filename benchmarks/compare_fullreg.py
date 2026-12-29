#!/usr/bin/env python3
"""Compare full-regression runs side by side (same OmniScenario-1h + decode gate flow).
usage: compare_fullreg.py LABEL=RESULT_DIR[:DECODE_LABEL] ...   -> markdown on stdout, JSON to --json PATH
Single-run numbers per build: each row is one run, no pooling across runs.
"""
import json, os, re, sys, statistics

B = os.path.dirname(os.path.abspath(__file__))


def load(d, dl):
    s = json.load(open(os.path.join(d, "scenario", "summary.json")))
    sc, g, o = s["scenarios"], s["gates"], s.get("observe", {})
    rows = [json.loads(l) for l in open(os.path.join(d, "scenario", "rows.jsonl"))]
    s8 = [r for r in rows if r.get("scenario") == "S8" and r.get("status") == 200]
    s4 = [r for r in rows if r.get("scenario") == "S4" and r.get("status") == 200 and (r.get("content") or "").strip()]
    dg = {}
    p = os.path.join(B, "results", f"decode_gate_{dl}.json")
    if os.path.exists(p):
        dg = json.load(open(p))
    fe = None
    fp = os.path.join(d, "full_eval_path.txt")
    if os.path.exists(fp):
        try:
            fe = json.load(open(open(fp).read().strip()))
        except Exception:
            fe = None
    runner = open(os.path.join(d, "runner.log"), errors="replace").read()
    crash = re.search(r"crash lines since start: rank0 (\d+) rank1 (\d+); rank0 (\d+) rank1 (\d+); OOM kills n1 (\d+) n2 (\d+)", runner)
    rv = {x["session"]: x for x in g.get("revisit_done", [])}
    nd = (g.get("needle_done") or [{}])[0]
    b2 = (g.get("burst2_done") or [{}])[0]
    b1 = (g.get("burst1_done") or [{}])[0]
    mem = g.get("mem", {})
    q = fe["question_bank"].get("summary") if fe and "question_bank" in fe else None
    ds = dg.get("summary", {}) if dg else {}
    return {
        "main_valid_excl_429": g.get("main_valid_delivery_excl_429"), "main_completed": o.get("main_load_completed"),
        "S1_tool_ok": g.get("S1_tool_ok"), "S1_ttft_p50": sc.get("S1", {}).get("ttft_p50"), "S2_ttft_p50": sc.get("S2", {}).get("ttft_p50"),
        "S3a_ttft_p50": sc.get("S3a", {}).get("ttft_p50"), "S5_vision": o.get("S5_vision_ok"), "S6_correct": o.get("S6_correct"),
        "S8_wrong": f"{sum(1 for r in s8 if not r.get('fp_ok'))}/{len(s8)} ({sum(1 for r in s8 if r.get('fp_cached'))} cached)" if s8 else "n/a",
        "S4_dsml": f"{sum(1 for r in s4 if r.get('dsml_in_content'))}/{len(s4)}",
        "dsml_leak_tools_active": len(g.get("dsml_leak_with_tools_active", [])), "engine_failures": len(g.get("engine_failures(5xx or truncated 200)", [])),
        "tool_args_unparsable": g.get("tool_args_unparsable"), "loop_shadow": o.get("loop_shadow_all"),
        "M2_by_effort": o.get("M2_correct_by_effort"), "P0": g.get("P0_probe"),
        "burst1_p0_rejected": b1.get("p0_rejected"), "burst2_p0_rejected": b2.get("p0_rejected"),
        "needle": {"found": nd.get("found"), "ttft": nd.get("ttft"), "prompt": nd.get("prompt_tokens")},
        "revisit": {k: {"ttft": v.get("ttft"), "cached": v.get("cached"), "prompt": v.get("prompt")} for k, v in rv.items()},
        "n1_min": mem.get("n1_min"), "n2_min": mem.get("n2_min"), "n1_swap_delta_mib": mem.get("n1_swap_delta_mib"),
        "clock_ge2350_pct": o.get("clock_loaded", {}).get("ge2350_pct"), "n1_temp_max": o.get("clock_loaded", {}).get("n1_temp_max"),
        "decode": dict({"verdict": dg.get("verdict")}, **{k: ds.get(k) for k in ("sweep_greedy_tps", "sweep_mtp_accept", "c2_agg", "c4_agg", "c8_agg")}) if dg else None,
        "crash_restart_oom": crash.groups() if crash else None, "bank": q,
    }


def main():
    jp = next((sys.argv[i + 1] for i, a in enumerate(sys.argv) if a == "--json"), None)
    args = [a for i, a in enumerate(sys.argv[1:], 1) if not a.startswith("--") and sys.argv[i - 1] != "--json"]
    runs = {}
    for a in args:
        lab, rest = a.split("=", 1)
        parts = rest.split(":", 1)
        d, dl = parts[0], (parts[1] if len(parts) > 1 else "")
        runs[lab] = load(d if d.startswith("/") else os.path.join(B, "results", d), dl)
    if jp:
        json.dump(runs, open(jp, "w"), indent=1, default=str)
    keys = list(next(iter(runs.values())).keys())
    for k in keys:
        print(f"- **{k}**: " + " | ".join(f"{lab} {json.dumps(r[k], default=str)}" for lab, r in runs.items()))


if __name__ == "__main__":
    main()
