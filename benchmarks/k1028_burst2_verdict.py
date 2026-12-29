#!/usr/bin/env python3
"""Score the k1028 burst2 retest (gates/k1028_burst2_retest_predeclared_gates.md). usage: k1028_burst2_verdict.py OUT_DIR"""
import json, os, re, sys

out = sys.argv[1]
reps = []
for i in (1, 2, 3):
    d = os.path.join(out, f"r{i}", "scenario")
    ev = []
    if os.path.exists(os.path.join(d, "events.jsonl")):
        ev = [json.loads(l) for l in open(os.path.join(d, "events.jsonl")) if l.strip()]
    b2 = next((e for e in ev if e["kind"] == "burst2_done"), None)
    b1 = next((e for e in ev if e["kind"] == "burst1_done"), None)
    b2s = next((e for e in ev if e["kind"] == "burst2_start"), None)
    abort = [e.get("reason") for e in ev if e["kind"] == "ABORT"]
    health = {}
    hp = os.path.join(out, f"r{i}", "health.txt")
    if os.path.exists(hp):
        for line in open(hp):
            k, _, v = line.strip().partition("=")
            health[k] = v
    bad = sum(int(health.get(k, "0") or 0) for k in ("crash_r0", "crash_r1", "oom_n1", "oom_n2", "xid_n1", "xid_n2"))
    restarted = health.get("rc_before") != health.get("rc_after")
    rep = {"rep": i, "burst2_fired": b2 is not None,
           "burst2_p0_rejected": b2.get("p0_rejected") if b2 else None,
           "burst2_status": b2.get("status_by_prio") if b2 else None,
           "burst2_start_px": (b2s or {}).get("px_active"), "burst1_p0_rejected": b1.get("p0_rejected") if b1 else None,
           "abort": abort, "health": health, "health_bad": bad, "restarted": restarted}
    if not rep["burst2_fired"] or abort or bad or restarted:
        rep["verdict"] = "UNVERIFIED" if not rep["burst2_fired"] else "FAIL"
    else:
        rep["verdict"] = "PASS" if rep["burst2_p0_rejected"] == 0 and (rep["burst1_p0_rejected"] or 0) == 0 else "FAIL"
    reps.append(rep)
overall = "KEEP" if len(reps) == 3 and all(r["verdict"] == "PASS" for r in reps) else (
    "ROLLBACK_BY_RULE" if any(r["verdict"] == "FAIL" for r in reps) else "UNVERIFIED")
res = {"overall": overall, "reps": reps}
json.dump(res, open(os.path.join(out, "verdict.json"), "w"), indent=1, ensure_ascii=False)
print(json.dumps(res, ensure_ascii=False))
