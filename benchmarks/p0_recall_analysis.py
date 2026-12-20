#!/usr/bin/env python3
"""Review item 5: is P0 latency hurt by disk recalls (rank 1 imports a recalled state's rows inside snap_restore since
the fix)? Per ABBA arm: each P0 probe's TTFT, and whether a rank 0 'read N learned tokens from disk' (a recall, which
the next prompt pass restores) fell in [probe start - W, probe end]. Timestamps: ts_rank0.log (docker logs -t,
follow_rank_logs.sh) against the scenario's wall clock (env.json start + row t). Single-arm values side by side.
usage: p0_recall_analysis.py ABBA_DIR [W_S]
"""
import json, os, re, statistics, sys
from datetime import datetime, timezone

top = sys.argv[1]
W = float(sys.argv[2]) if len(sys.argv) > 2 else 10.0
recalls = []
for l in open(os.path.join(top, "ts_rank0.log"), errors="replace"):
    m = re.match(r"(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d+)Z .*read (\d+) learned tokens from disk", l)
    if m:
        recalls.append((datetime.fromisoformat(m.group(1)[:26]).replace(tzinfo=timezone.utc).timestamp(), int(m.group(2))))


def q(v):
    v = sorted(v)
    return {"n": len(v), "p50": round(statistics.median(v), 2), "p90": round(v[min(len(v) - 1, int(len(v) * 0.9))], 2)} if v else None


for arm in sorted(d for d in os.listdir(top) if re.match(r"r\d_", d)):
    d = os.path.join(top, arm, "scenario")
    env = json.load(open(os.path.join(d, "env.json")))
    t0 = datetime.strptime(env["start"], "%Y-%m-%d %H:%M:%S").astimezone().timestamp()
    rows = [json.loads(l) for l in open(os.path.join(d, "rows.jsonl"))]
    p0 = [r for r in rows if r.get("scenario") == "P0" and r.get("status") == 200 and r.get("ttft")]
    near, far = [], []
    for r in p0:
        end = t0 + r["t_end"]
        start = end - (r.get("wall") or r["ttft"])
        hit = [n for t, n in recalls if start - W <= t <= end]
        (near if hit else far).append(r["ttft"])
    arm_rec = [n for t, n in recalls if t0 <= t <= t0 + max((r.get("t_end") or 0) for r in rows)]
    print(json.dumps({"arm": arm, "recalls": len(arm_rec), "p0_all": q(near + far), "p0_near_recall": q(near), "p0_no_recall": q(far)}))
