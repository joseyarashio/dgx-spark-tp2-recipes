#!/usr/bin/env python3
"""Verdict for run_nonbos_runaway.sh (rules: gates/nonbos_guard_runaway_replay_gates.md). usage: nonbos_runaway_verdict.py TOP"""
import json, math, os, sys

T = sys.argv[1]
ARMS = [("r1_off", "off"), ("r2_on", "on"), ("r3_on", "on"), ("r4_off", "off")]


def fisher_one_sided(a, n1, c, n2):
    """P(X >= a) for X ~ hypergeometric: ON a/n1 vs OFF c/n2 (H1: ON rate higher)."""
    K, N = a + c, n1 + n2
    lc = lambda n, k: math.lgamma(n + 1) - math.lgamma(k + 1) - math.lgamma(n - k + 1)
    tot = 0.0
    for x in range(a, min(K, n1) + 1):
        tot += math.exp(lc(n1, x) + lc(n2, K - x) - lc(N, K))
    return min(1.0, tot)


def wilson(x, n, z=1.96):
    if n == 0:
        return (0.0, 1.0)
    p = x / n
    d = 1 + z * z / n
    c = (p + z * z / (2 * n)) / d
    h = z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / d
    return (max(0.0, c - h), min(1.0, c + h))


def newcombe_upper(x1, n1, x2, n2):
    l1, u1 = wilson(x1, n1)
    l2, u2 = wilson(x2, n2)
    p1, p2 = x1 / n1, x2 / n2
    return (p1 - p2) + math.sqrt((u1 - p1) ** 2 + (p2 - l2) ** 2)


out = {"arms": {}, "hard": [], "verdict": None}
gates = os.path.join(T, "gates.txt")
if os.path.exists(gates):
    out["hard"] = open(gates).read().split("\n")
state = {"off": [], "on": []}
for tag, st in ARMS:
    p = os.path.join(T, tag, "rows.jsonl")
    if not os.path.exists(p) or os.path.exists(os.path.join(T, tag, "ABORT")):
        out["arms"][tag] = "MISSING_OR_ABORTED"
        continue
    rows = [json.loads(l) for l in open(p)]
    rows = [r for r in rows if not r["arm"].endswith("_prime")]
    ok = [r for r in rows if r["status"] == 200 and not r["error"]]
    a = {"n": len(rows), "n_ok": len(ok), "errors": len(rows) - len(ok),
         "length": sum(r["finish"] == "length" for r in ok),
         "length_tool_markup": sum(r["length_kind"] == "tool_markup" for r in ok),
         "length_reasoning": sum(r["length_kind"] == "reasoning" for r in ok),
         "length_content": sum(r["length_kind"] == "content" for r in ok),
         "dsml": sum(r["dsml_in_content"] for r in ok),
         "dsml_not_length": sum(r["dsml_in_content"] and r["finish"] != "length" for r in ok),
         "runaway": sum(r["max_same_path"] >= 5 for r in ok),
         "mean_tool_calls": round(sum(r["n_tool_calls"] for r in ok) / max(1, len(ok)), 2),
         "mean_completion_tokens": round(sum(r["completion_tokens"] or 0 for r in ok) / max(1, len(ok)), 1),
         "per_prefix": {}}
    for k in sorted({r["prefix"] for r in ok}):
        rr = [r for r in ok if r["prefix"] == k]
        a["per_prefix"][k] = {"n": len(rr), "length": sum(r["finish"] == "length" for r in rr), "dsml": sum(r["dsml_in_content"] for r in rr),
                              "runaway": sum(r["max_same_path"] >= 5 for r in rr), "stop": sum(r["finish"] == "stop" for r in rr),
                              "tool_calls": sum(r["finish"] == "tool_calls" for r in rr)}
    out["arms"][tag] = a
    state[st].append(a)

if out["hard"] or any(v == "MISSING_OR_ABORTED" for v in out["arms"].values()) or any(a["errors"] for a in state["off"] + state["on"]):
    out["verdict"] = "UNVERIFIED"
else:
    res = {}
    for m in ("length", "runaway", "length_tool_markup", "dsml"):
        on = sum(a[m] for a in state["on"]); off = sum(a[m] for a in state["off"])
        n_on = sum(a["n_ok"] for a in state["on"]); n_off = sum(a["n_ok"] for a in state["off"])
        p = fisher_one_sided(on, n_on, off, n_off)
        both = min(a[m] for a in state["on"]) >= max(a[m] for a in state["off"])
        res[m] = {"on": f"{on}/{n_on}", "off": f"{off}/{n_off}", "diff": round(on / n_on - off / n_off, 4),
                  "upper95_on_minus_off": round(newcombe_upper(on, n_on, off, n_off), 4), "fisher_p": round(p, 4),
                  "both_on_ge_both_off": both, "fires": on > off and p < 0.05 and both}
    out["pooled"] = res
    sens = res["length"]["on"].split("/")[0] != "0" or res["length"]["off"].split("/")[0] != "0" or \
        res["runaway"]["on"].split("/")[0] != "0" or res["runaway"]["off"].split("/")[0] != "0"
    dsml_nl = sum(a["dsml_not_length"] for a in state["on"])
    out["dsml_not_length_on"] = dsml_nl
    out["dsml_not_length_off"] = sum(a["dsml_not_length"] for a in state["off"])
    if dsml_nl:
        out["verdict"] = "FAIL_DSML_NOT_TRUNCATION"
    elif not sens:
        out["verdict"] = "NOT_SENSITIVE"
    elif res["length"]["fires"] or res["runaway"]["fires"] or res["length_tool_markup"]["fires"]:
        out["verdict"] = "GUARD_RAISES_RUNAWAY"
    else:
        out["verdict"] = "NO_DIFFERENCE_DETECTED"
print(json.dumps(out, ensure_ascii=False, indent=1))
