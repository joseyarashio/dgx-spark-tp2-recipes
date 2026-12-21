#!/usr/bin/env python3
"""G3 (rank-local ownership) scorer, amended per the Fable 5.2 + Astra 6.3 review of 2026-12-21 (review_p25_g3_20261221).
Aligns rank 1's per-drop rank1_held lines with rank 0 by the eviction counter, not by clock.
Inputs: ts_rank0.log, ts_rank1.log (docker logs -t of one container lifetime that starts at a restart: counters from 0).
Rules (verdict PASS only if all hold; any missing comparison -> UNVERIFIED, any violation -> FAIL):
 (a) number of rank1_held lines == rank 0's final evicted counter + extra drops (rank 0 'could not read back' /
     'could not restore' / forget lines, listed); mismatch -> FAIL
 (b) the k-th rank1_held line vs the first rank 0 prompt-cache line with evicted E >= k (that pass's drops done):
     rank 1's count after its remaining E-k drops of that pass, kept_k - (E-k), must lie in
     [states - kept_field, states] (the pass may add up to kept_field states; rank 1 is never ahead)
 (c) equality points: where kept_field == 0 (a pass that only dropped), kept_k - (E-k) == states exactly and, at the
     pass's last drop (k == E), kept_mib within 1 MiB of rank 0 MiB; >= 10 equality points required
 (d) final: a rank1_held line after the load (a final probe forces a drop) whose kept equals the following rank 0
     line's states - kept_field, staged == 0; absent -> UNVERIFIED
 (e) self-test: the same logs with rank 1 kept +1 from the middle drop on must score FAIL (else the scorer is blind)
usage: g3_score.py RUN_DIR [LOAD_END_ISO]   -> JSON on stdout
"""
import json, re, sys
from datetime import datetime, timezone

R0 = re.compile(r"(\S+)Z .*prompt cache: (\d+) tokens, resumed at (\d+), kept (\d+); (\d+) states, (\d+) MiB .*evicted (\d+), refused (\d+), failed (\d+)\)")
R1 = re.compile(r'(\S+)Z (\{"rank1_held.*\})')
EXTRA = re.compile(r"(\S+)Z .*(could not read back|could not restore|forgot a learned state)")


def ts(s):
    return datetime.fromisoformat(s[:26]).replace(tzinfo=timezone.utc).timestamp()


def load(d):
    r0, extra, held = [], [], []
    for l in open(d + "/ts_rank0.log", errors="replace"):
        m = R0.match(l)
        if m:
            r0.append({"t": ts(m.group(1)), "kept": int(m.group(4)), "states": int(m.group(5)), "mib": int(m.group(6)), "evicted": int(m.group(7))})
        elif EXTRA.match(l):
            extra.append(l.strip()[:160])
    for l in open(d + "/ts_rank1.log", errors="replace"):
        m = R1.match(l)
        if m:
            h = json.loads(m.group(2))["rank1_held"]
            h["t"] = ts(m.group(1))
            held.append(h)
    # one container lifetime: rank 0's counters restart at 0 on a restart; keep the lifetime holding rank 1's lines
    if held and r0:
        cuts = [0] + [i for i in range(1, len(r0)) if r0[i]["evicted"] < r0[i - 1]["evicted"] or r0[i]["t"] - r0[i - 1]["t"] > 3600] + [len(r0)]
        for a, b in zip(cuts, cuts[1:]):
            if r0[a]["t"] <= held[0]["t"] + 1 and (b == len(r0) or r0[b]["t"] > held[-1]["t"]):
                r0 = r0[a:b]
                break
    return r0, extra, held


def score(r0, extra, held, load_end=None):
    out = {"drops": len(held), "evicted_final": (r0[-1]["evicted"] if r0 else 0), "extra_drops": len(extra), "violations": [], "unverified": [], "eq_points": 0}
    if not r0 or not held:
        out["unverified"].append("no rank 0 or rank 1 lines")
    elif len(held) != out["evicted_final"] + len(extra):
        out["violations"].append(f"(a) rank 1 drops {len(held)} != rank 0 evicted {out['evicted_final']} + extra {len(extra)}")
    for k, h in enumerate(held, 1):
        cmp = next((x for x in r0 if x["evicted"] >= k), None)
        if cmp is None:
            out["unverified"].append(f"(b) drop {k}: no rank 0 line with evicted >= {k}")
            continue
        after = h["kept"] - (cmp["evicted"] - k)  # rank 1's count once that pass's drops are all done
        if not (cmp["states"] - cmp["kept"] <= after <= cmp["states"]):
            out["violations"].append(f"(b) drop {k}: rank 1 after pass {after} not in [{cmp['states'] - cmp['kept']}, {cmp['states']}] (evicted {cmp['evicted']})")
        if cmp["kept"] == 0:
            out["eq_points"] += 1
            if after != cmp["states"]:
                out["violations"].append(f"(c) drop {k}: rank 1 {after} != rank 0 {cmp['states']}")
            elif k == cmp["evicted"] and abs(h["kept_mib"] - cmp["mib"]) > 1:
                out["violations"].append(f"(c) drop {k}: rank 1 {h['kept_mib']} MiB vs rank 0 {cmp['mib']} MiB")
    if out["eq_points"] < 10:
        out["unverified"].append(f"(c) only {out['eq_points']} equality points")
    if any(h["staged"] for h in held):
        out["violations"].append("staged > 0 in some rank1_held line")
    if load_end is not None:
        post = [h for h in held if h["t"] > load_end]
        if not post:
            out["unverified"].append("(d) no rank1_held line after the load (final probe forced no drop)")
        else:
            f = post[-1]
            nxt = next((x for x in r0 if x["evicted"] >= len(held)), None)
            if nxt is None or f["staged"] != 0 or not (nxt["states"] - nxt["kept"] <= f["kept"] - (nxt["evicted"] - len(held)) <= nxt["states"]):
                out["violations"].append(f"(d) final: rank 1 kept {f['kept']} staged {f['staged']} vs rank 0 {nxt}")
            out["final"] = {"rank1_kept": f["kept"], "rank0_states": nxt["states"] if nxt else None}
    else:
        out["unverified"].append("(d) no load end given")
    out["verdict"] = "FAIL" if out["violations"] else ("UNVERIFIED" if out["unverified"] else "PASS")
    return out


def main():
    d = sys.argv[1]
    load_end = ts(sys.argv[2]) if len(sys.argv) > 2 else None
    r0, extra, held = load(d)
    res = score(r0, extra, held, load_end)
    # (e) self-test: rank 1 kept +1 from the middle drop on must FAIL
    bent = [dict(h, kept=h["kept"] + (1 if i >= len(held) // 2 else 0)) for i, h in enumerate(held)]
    st = score(r0, extra, bent, load_end)
    res["self_test"] = {"verdict_with_plus1": st["verdict"], "violations": len(st["violations"])}
    if st["verdict"] != "FAIL":
        res["unverified"].append("(e) self-test: +1 leak not detected")
        if res["verdict"] == "PASS":
            res["verdict"] = "UNVERIFIED"
    res["violations"] = res["violations"][:20]
    print(json.dumps(res))


if __name__ == "__main__":
    main()
