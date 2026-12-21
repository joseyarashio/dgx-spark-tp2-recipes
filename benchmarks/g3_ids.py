#!/usr/bin/env python3
"""G3 by state id (gates amendment 3): rank 0 and rank 1 log every state they keep / drop with its id ("own" lines,
engine 5e2053e74a). Leak direction is hard; lag direction is reported.
 (i)   every id rank 1 ever held was kept by rank 0 first (no part without a rank 0 state)
 (ii)  every rank 0 drop of an id rank 1 held is followed by rank 1's drop of that id within 10 s
 (iii) at the end (after the drain probe), rank 1's set is a subset of rank 0's set (no part rank 0 dropped)
 (iv)  ids rank 0 holds and rank 1 does not at the end are listed with why (a refused save/load = follow_refused, or
       a stale recall); unexplained ones -> UNVERIFIED
 (v)   self-test: the same logs with one injected rank 1 '+' of an id rank 0 then drops but rank 1 never does must FAIL
usage: g3_ids.py RUN_DIR  (reads main/rank0.log and main/rank1.log: docker logs -t of one container lifetime)
"""
import json, re, sys
from datetime import datetime, timezone

OWN = re.compile(r'(\S+)Z \{"own": \{"r": (\d), "op": "(.)", "id": (\d+), "n": (\d+)\}\}')
REF = re.compile(r'(\S+)Z \{"follow_refused"')


def ts(s):
    return datetime.fromisoformat(s[:26]).replace(tzinfo=timezone.utc).timestamp()


def load(path, rank):
    ev, ref = [], []
    for l in open(path, errors="replace"):
        m = OWN.match(l)
        if m and int(m.group(2)) == rank:
            ev.append((ts(m.group(1)), m.group(3), int(m.group(4)), int(m.group(5))))
        elif REF.match(l):
            ref.append(ts(l.split("Z", 1)[0]))
    return ev, ref


def score(e0, e1, ref1):
    v, u = [], []
    held0, held1, ever0, drop0_t = set(), set(), set(), {}
    for t, op, i, n in e0:
        if op == "+":
            held0.add(i); ever0.add(i)
        elif op == "-":
            held0.discard(i); drop0_t[i] = t
        if len(held0) != n:
            u.append(f"rank 0 set size {len(held0)} != logged {n} at id {i} (log started mid-lifetime?)")
    ever1, drop1_t = set(), {}
    for t, op, i, n in e1:
        if op == "+":
            if i not in ever0:
                v.append(f"(i) rank 1 kept id {i} rank 0 never kept")
            held1.add(i); ever1.add(i)
        elif op == "-":
            held1.discard(i); drop1_t[i] = t
        if len(held1) != n:
            u.append(f"rank 1 set size {len(held1)} != logged {n} at id {i}")
    for i, t in drop0_t.items():
        if i in ever1:
            if i not in drop1_t:
                v.append(f"(ii) rank 0 dropped id {i}, rank 1 never did")
            elif drop1_t[i] - t > 10:
                v.append(f"(ii) rank 1 dropped id {i} {drop1_t[i] - t:.1f} s after rank 0")
    extra = held1 - held0
    if extra:
        v.append(f"(iii) rank 1 holds {len(extra)} ids rank 0 does not: {sorted(extra)[:10]}")
    lacking = sorted(held0 - held1)
    explained = sum(1 for i in lacking if i not in ever1)  # never reached rank 1: refused save/load (follow_refused)
    if lacking and len(ref1) < len(lacking):
        u.append(f"(iv) rank 0 holds {len(lacking)} ids rank 1 lacks ({lacking[:10]}), follow_refused lines {len(ref1)}")
    out = {"r0_events": len(e0), "r1_events": len(e1), "r0_final": len(held0), "r1_final": len(held1), "r1_extra": sorted(extra)[:10],
           "r0_only": lacking[:10], "r0_only_never_on_r1": explained, "follow_refused": len(ref1),
           "violations": v[:20], "unverified": u[:20]}
    out["verdict"] = "FAIL" if v else ("UNVERIFIED" if u or not e0 or not e1 else "PASS")
    return out


def main():
    d = sys.argv[1]
    e0, _ = load(d + "/main/rank0.log", 0)
    e1, ref1 = load(d + "/main/rank1.log", 1)
    res = score(e0, e1, ref1)
    # (v) self-test: rank 1 keeps a part of the first id rank 0 drops, and never drops it
    dropped = [x for x in e0 if x[1] == "-"]
    if dropped:
        t, _, i, _ = dropped[0]
        bent = [x for x in e1 if not (x[2] == i and x[1] == "-")]
        if not any(x[2] == i and x[1] == "+" for x in bent):
            bent.append((t - 1, "+", i, 0))
        bent.sort()
        n, fixed = 0, []
        for x in bent:  # re-derive logged sizes so only the leak shows
            n += 1 if x[1] == "+" else (-1 if x[1] == "-" else 0)
            fixed.append((x[0], x[1], x[2], n))
        st = score(e0, fixed, ref1)
        res["self_test"] = st["verdict"]
        if st["verdict"] != "FAIL":
            res["unverified"].append("(v) self-test: injected leak not detected")
            if res["verdict"] == "PASS":
                res["verdict"] = "UNVERIFIED"
    else:
        res["self_test"] = "no rank 0 drop to bend"
        res["unverified"].append("(v) no drops")
        if res["verdict"] == "PASS":
            res["verdict"] = "UNVERIFIED"
    print(json.dumps(res))


if __name__ == "__main__":
    main()
