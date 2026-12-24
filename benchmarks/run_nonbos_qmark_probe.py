#!/usr/bin/env python3
"""q_mark side-effect probe for TF_DS_NON_BOS_GUARD: does a bare "?" get a Chinese reply when an English system prompt
is present? (rules: gates/nonbos_guard_qmark_sys_probe.md)

  run_nonbos_qmark_probe.py OUT.json [SEEDS]

Same transport and flags as run_nonbos_probe.py (:8888 direct, explicit seeds, server sampling T 0.30 + greedy).
"""
import json, sys
import run_nonbos_probe as P

SYS_AGENT = "You are a senior coding agent working in a repository. Use the tools to inspect code, then explain findings. Keep answers concise."
NT = P.NOTHINK
CASES = [
    ("q_nosys", [{"role": "user", "content": "?"}], NT, 96),                                         # repro of the ABBA case
    ("q_sys_general", [{"role": "system", "content": P.SYSTEM}, {"role": "user", "content": "?"}], NT, 96),
    ("q_sys_agent", [{"role": "system", "content": SYS_AGENT}, {"role": "user", "content": "?"}], NT, 96),
    ("q_sys_general_think", [{"role": "system", "content": P.SYSTEM}, {"role": "user", "content": "?"}], {}, 768),
    ("one_sys_general", [{"role": "system", "content": P.SYSTEM}, {"role": "user", "content": "1"}], NT, 96),
    ("q_multiturn_en", [{"role": "system", "content": P.SYSTEM}, {"role": "user", "content": "Can you help me debug a Python script?"},
                        {"role": "assistant", "content": "Sure. Please paste the script and the error you see."}, {"role": "user", "content": "?"}], NT, 96),
    ("hi_sys_general", [{"role": "system", "content": P.SYSTEM}, {"role": "user", "content": "Hi"}], NT, 96),  # control: English stays English
]


def main():
    out = sys.argv[1]
    seeds = int(sys.argv[2]) if len(sys.argv) > 2 else 8
    rows = []
    for name, msgs, extra, mt in CASES:
        for tag, samp in [("s%d" % s, {"seed": s}) for s in range(1, seeds + 1)] + [("greedy", {"temperature": 0})]:
            r = P.post({"messages": msgs, "max_tokens": mt, **extra, **samp})
            r.update({"case": name, "run": tag})
            if r["status"] == 200:
                r["flags"] = P.flags("?", r["content"], r["reasoning"], r["finish"])  # ASCII prompt -> lang_cjk is meaningful
            rows.append(r)
            fl = r.get("flags", {})
            print(f"{name:22s} {tag:7s} {r['status']} cjk={fl.get('lang_cjk')} broken={fl.get('broken')} {json.dumps((r.get('content') or '')[:80], ensure_ascii=False)}", flush=True)
    summ = {}
    for name, *_ in CASES:
        rs = [r for r in rows if r["case"] == name and r["status"] == 200 and r["run"] != "greedy"]
        g = [r for r in rows if r["case"] == name and r["run"] == "greedy" and r["status"] == 200]
        summ[name] = {"n": len(rs), "lang_cjk": sum(r["flags"]["lang_cjk"] for r in rs), "broken": sum(r["flags"]["broken"] for r in rs),
                      "greedy_cjk": g[0]["flags"]["lang_cjk"] if g else None}
    json.dump({"summary": summ, "non200": sum(r["status"] != 200 for r in rows), "rows": rows}, open(out, "w"), ensure_ascii=False, indent=1)
    print("SUMMARY", json.dumps(summ, ensure_ascii=False))


if __name__ == "__main__":
    main()
