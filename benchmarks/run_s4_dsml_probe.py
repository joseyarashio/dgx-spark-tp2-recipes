#!/usr/bin/env python3
"""No-tools DSML leak probe (OmniScenario S4 shape), for same-session ABAB arms.

S4 requests attach no tools, yet p22-x3gm replied with raw `<｜DSML｜ calls>` markup on warm (cached-prefix) prompts
(28/134 vs 10/220 for 1214-on-p20). This probe sends the same request shape in three conditions so an arm comparison
can separate "x3gm prefill numerics" from "stale Imprint states learned under the other binary":
  imprint_old : the S4 SHARED corpora (shared_2000/12000/22000), already learned in the production Imprint
  own_arm     : a corpus unique to this arm (nonce), primed once in this arm, then asked -> cache learned by this binary
  cold        : a fresh corpus per request (no cache)
Every request carries an explicit seed, so the same spec draws the same sample stream in every arm.
No tools, no tool_choice. Through 8889 (proxy), X-Priority 1, concurrency CONC.

usage: run_s4_dsml_probe.py OUT_JSON ARM_TAG [--conc 4]
"""
import argparse, json, random, time
from concurrent.futures import ThreadPoolExecutor
import httpx

P89, P88 = "http://127.0.0.1:8889", "http://127.0.0.1:8888"
DSML = ("<｜DSML｜", "</｜DSML｜", "<tool_call>")
SYS = "You are a senior systems engineer reviewing clustered code."


def code_corpus(tokens, seed):  # identical to run_omni_scenario_1h.code_corpus
    r = random.Random(seed)
    out, n, i = [f"# module {seed}\n"], 0, 0
    while n < tokens:
        name = f"Svc_{seed}_{i}"
        c = (f"class {name}:\n    def __init__(self, cap: int = {r.randint(1, 999)}):\n        self.cap = cap\n        self.items = []\n\n"
             f"    def push(self, x):\n        if len(self.items) >= self.cap:\n            raise OverflowError('{name} full')\n        self.items.append(x)\n\n"
             f"    def drain(self, k: int = {r.randint(1, 64)}):\n        out, self.items = self.items[:k], self.items[k:]\n        return out\n\n")
        out.append(c)
        n += len(c) // 4
        i += 1
    return "".join(out)


def user(prefix, q):
    return f"Codebase:\n```python\n{prefix}\n```\nQuestion: {q}"


def specs(n, seed, tiers, weights):
    r = random.Random(seed)
    return [{"i": i, "tier": r.choices(tiers, weights=weights)[0], "cls": r.randint(1, 50),
             "effort": r.choice(["none", "none", "low", "high"]), "max_tokens": r.choice([256, 384, 512]),
             "seed": 900000 + i} for i in range(n)]


client = httpx.Client(timeout=httpx.Timeout(900.0, connect=10.0))


def send(messages, max_tokens, effort, seed, base=P89):
    body = {"model": "current", "messages": messages, "max_tokens": max_tokens, "reasoning_effort": effort,
            "seed": seed, "stream": False}
    t0 = time.perf_counter()
    try:
        r = client.post(base + "/v1/chat/completions", json=body, headers={"X-Priority": "1"})
        wall = round(time.perf_counter() - t0, 3)
        if r.status_code != 200:
            return {"status": r.status_code, "error": r.text[:200], "wall": wall}
        o = r.json(); ch = o["choices"][0]; m = ch.get("message") or {}
        c = m.get("content") or ""
        u = o.get("usage") or {}
        return {"status": 200, "wall": wall, "finish": ch.get("finish_reason"), "content": c,
                "tool_calls": len(m.get("tool_calls") or []), "dsml": any(x in c for x in DSML),
                "prompt_tokens": u.get("prompt_tokens"), "cached": (u.get("prompt_tokens_details") or {}).get("cached_tokens") or 0,
                "completion_tokens": u.get("completion_tokens")}
    except Exception as e:
        return {"status": None, "error": f"{type(e).__name__}: {str(e)[:200]}", "wall": round(time.perf_counter() - t0, 3)}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("out"); ap.add_argument("arm")
    ap.add_argument("--conc", type=int, default=4)
    ap.add_argument("--n-warm", type=int, default=48)
    ap.add_argument("--n-cold", type=int, default=24)
    a = ap.parse_args()
    nonce = time.time_ns()
    shared = {k: code_corpus(k, f"shared_{k}") for k in (2000, 12000, 22000)}
    own = {k: code_corpus(k, f"own{k}_{a.arm}_{nonce}") for k in (2000, 12000, 22000)}  # independent per tier: a shared prefix lets the 22K prime overrun the 12K kept state
    warm_specs = specs(a.n_warm, 20261219, [2000, 12000, 22000], [35, 40, 25])
    cold_specs = specs(a.n_cold, 20261220, [2000, 12000], [50, 50])
    rows, t_start = [], time.time()

    # prime own-arm corpora in this arm (thinking off, 1 token) so follow-ups hit a cache learned by this binary
    # prime own-arm corpora in this arm, once per (tier, effort): the effort instruction sits early in the rendered
    # prompt (+25 tokens for low/high), so an effort=none prime does not cover thinking requests
    prime, reprime = {}, {}
    for k, p in own.items():
        for e in ("none", "low", "high"):
            prime[f"{k}_{e}"] = send([{"role": "system", "content": SYS}, {"role": "user", "content": user(p, "Reply OK.")}], 1, e, 1, P88)  # direct: the proxy rewrites short no-tools requests to effort none
    time.sleep(5)
    for k, p in own.items():
        for e in ("none", "low", "high"):
            reprime[f"{k}_{e}"] = send([{"role": "system", "content": SYS}, {"role": "user", "content": user(p, "Reply OK.")}], 1, e, 1, P88).get("cached")

    def job(cond, s):
        if cond == "imprint_old":
            p = shared[s["tier"]]
        elif cond == "own_arm":
            p = own[s["tier"]]
        else:
            p = code_corpus(s["tier"], f"cold_{a.arm}_{nonce}_{s['i']}")
        q = f"Analyze class #{s['cls']} and summarize its invariants." if cond != "cold" else "Verify this ephemeral module for bugs."
        r = send([{"role": "system", "content": SYS}, {"role": "user", "content": user(p, q)}], s["max_tokens"], s["effort"], s["seed"])
        return {"cond": cond, **s, **r}

    work = [("imprint_old", s) for s in warm_specs] + [("own_arm", s) for s in warm_specs] + [("cold", s) for s in cold_specs]
    random.Random(7).shuffle(work)  # same interleave in every arm
    with ThreadPoolExecutor(a.conc) as ex:
        for row in ex.map(lambda w: job(*w), work):
            rows.append(row)

    summ = {}
    for cond in ("imprint_old", "own_arm", "cold"):
        rs = [r for r in rows if r["cond"] == cond]
        ok = [r for r in rs if r.get("status") == 200]
        summ[cond] = {"n": len(rs), "ok": len(ok), "dsml": sum(r["dsml"] for r in ok),
                      "warm": sum(1 for r in ok if r["cached"] > 0),
                      "dsml_by_effort": {e: sum(r["dsml"] for r in ok if r["effort"] == e) for e in ("none", "low", "high")},
                      "finish": {f: sum(1 for r in ok if r["finish"] == f) for f in {r["finish"] for r in ok}}}
    ok_all = [r for r in rows if r.get("status") == 200]
    summ["total"] = {"n": len(rows), "ok": len(ok_all), "dsml": sum(r["dsml"] for r in ok_all),
                     "errors": len(rows) - len(ok_all)}
    res = {"arm": a.arm, "nonce": nonce, "t_start": t_start, "wall_s": round(time.time() - t_start, 1),
           "reprime_cached": reprime, "prime": {k: {x: v.get(x) for x in ("status", "prompt_tokens", "cached", "wall")} for k, v in prime.items()},
           "summary": summ, "rows": rows}
    json.dump(res, open(a.out, "w"), indent=1, ensure_ascii=False)
    print("SUMMARY", a.arm, json.dumps({k: (v["dsml"], v["ok"], v.get("warm")) for k, v in summ.items()}))


if __name__ == "__main__":
    main()
