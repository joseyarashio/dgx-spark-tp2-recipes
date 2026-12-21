#!/usr/bin/env python3
"""Edge cases of a disk recall (review of p24-ack, Astra 6.3 R2 / Fable 5.2): run right after a restart (empty RAM cache,
the prefixes on disk from the seed phase). Each case answers fingerprint questions whose truth comes from the corpus.
  seed            : learn corpora P (14K) and Q (26K) to disk (cold), then the runner restarts the pair
  shared          : 4 concurrent requests on P (same prefix, different k): one recall, the others resume the same state
                    while it is staged or just placed -> every answer equals truth
  two_recalls     : P and Q concurrently -> two staged states placed in two extents
  live_writer     : a long cold prompt (fresh 60K corpus) streaming while Q is recalled
  cutin           : a 120K cold prompt filling in pieces, then a short recall of P cuts in
  pool_pressure   : concurrent fresh cold prompts sized from the engine's own pool (from /health: context / parallel)
                    to fill it, then P and Q recalled
Output JSON per case: rows (truth, got, cached, ok), plus rank 0 log lines (recalls, restores, fail-closed).
Every case also keeps a victim corpus V (8K, fresh) in RAM before the case and asks it again after (it should be warm):
a recall placed over V's rows (the bug) makes that answer wrong. Exit 0 if every fingerprint is right in every case (cold
or warm, victim included), 1 otherwise, 2 if a precondition failed.
usage: repro_recall_edges.py seed|check STATE.json
"""
import json, random, re, subprocess, sys, threading, time
import httpx

P88 = "http://127.0.0.1:8888"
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


def truth(corpus, name, k):
    m = re.search(rf"class Svc_{re.escape(name)}_{k}:\n    def __init__\(self, cap: int = (\d+)\)", corpus)
    return m.group(1) if m else None


c = httpx.Client(timeout=1800)


def ask(name, tokens, k, max_tokens=16):
    corpus = code_corpus(tokens, name)
    body = {"model": "current", "messages": [{"role": "system", "content": SYS},
                                             {"role": "user", "content": f"Codebase:\n```python\n{corpus}\n```\nQuestion: What is the default cap of class Svc_{name}_{k}? Number only."}],
            "max_tokens": max_tokens, "reasoning_effort": "none", "temperature": 0, "stream": False}
    t0 = time.time()
    try:
        o = c.post(P88 + "/v1/chat/completions", json=body).json()
        u = o["usage"]
        got = re.findall(r"\d+", o["choices"][0]["message"]["content"] or "")
        cached = (u.get("prompt_tokens_details") or {}).get("cached_tokens") or 0
        t = truth(corpus, name, k)
        return {"name": name, "k": k, "truth": t, "got": got[0] if got else None, "cached": cached, "ok": bool(got) and got[0] == t,
                "wall": round(time.time() - t0, 2), "prompt": u.get("prompt_tokens")}
    except Exception as e:
        return {"name": name, "k": k, "error": repr(e)[:200], "ok": False, "wall": round(time.time() - t0, 2)}


def par(jobs):
    out = [None] * len(jobs)
    th = [threading.Thread(target=lambda i=i, j=j: out.__setitem__(i, ask(*j))) for i, j in enumerate(jobs)]
    for t in th:
        t.start(); time.sleep(0.05)
    for t in th:
        t.join()
    return out


def logs(since):
    o = subprocess.run(["docker", "logs", "--since", since, "dsv41-rank0"], capture_output=True, text=True)
    t = o.stdout + o.stderr
    return {"recalls": len(re.findall(r"from disk", t)), "restores": re.findall(r"restore \d+ tokens \(([\w ]+)\)", t),
            "fail_closed": len(re.findall(r"could not (?:read back|restore)|restoring a kept state.*failed", t)),
            "context_full": len(re.findall(r"ContextFull", t)), "stale": len(re.findall(r"go(?:es)? stale|stale", t))}


def main():
    phase, path = sys.argv[1], sys.argv[2]
    if phase == "seed":
        st = {"P": f"edgeP_{time.time_ns()}", "Q": f"edgeQ_{time.time_ns()}"}
        st["seed"] = [ask(st["P"], 14000, 0), ask(st["Q"], 26000, 0)]
        json.dump(st, open(path, "w"), indent=1)
        print(json.dumps(st)[:800])
        sys.exit(0 if all(r["ok"] for r in st["seed"]) else 2)
    st = json.load(open(path))
    case = phase
    P, Q = st["P"], st["Q"]
    since = time.strftime("%Y-%m-%dT%H:%M:%S")
    # victim: a fresh corpus kept in RAM first (rank 0 places it from pool base 0 after the restart), asked again after the
    # case: a recall placed over its rows (the bug, base0 control) makes the second answer wrong while it reads as cached
    V = f"edgeV_{time.time_ns()}"
    victim = [ask(V, 8000, 0)]
    if case == "shared":
        rows = par([(P, 14000, k) for k in (1, 2, 3, 4)])
    elif case == "two_recalls":
        rows = par([(P, 14000, 5), (Q, 26000, 5)])
    elif case == "live_writer":
        res = {}
        th = threading.Thread(target=lambda: res.__setitem__("long", ask(f"edgeL_{time.time_ns()}", 60000, 3, max_tokens=256)))
        th.start(); time.sleep(4)
        rows = [ask(Q, 26000, 6)]
        th.join(); rows.append(res["long"])
    elif case == "cutin":
        res = {}
        th = threading.Thread(target=lambda: res.__setitem__("long", ask(f"edgeC_{time.time_ns()}", 120000, 4)))
        th.start(); time.sleep(6)
        rows = [ask(P, 14000, 7)]
        th.join(); rows.append(res["long"])
    elif case == "pool_pressure":
        h = c.get(P88 + "/health").json()
        par_n = int(h.get("max_batch_size") or 8)
        fill = [(f"edgeF{i}_{time.time_ns()}", 100000, 2) for i in range(max(2, par_n // 2))]
        res = {}
        th = threading.Thread(target=lambda: res.__setitem__("fill", par(fill)))
        th.start(); time.sleep(8)
        rows = par([(P, 14000, 8), (Q, 26000, 8)])
        th.join(); rows += res["fill"]
    else:
        print("unknown case"); sys.exit(2)
    victim.append(ask(V, 8000, 9))
    rows = rows + victim
    lg = logs(since)
    lg["victim_cached"] = victim[1].get("cached")
    st.setdefault("cases", {})[case] = {"rows": rows, "log": lg}
    json.dump(st, open(path, "w"), indent=1)
    ok = all(r.get("ok") for r in rows)
    print(json.dumps({"case": case, "ok": ok, "log": {k: (v if not isinstance(v, list) else {x: v.count(x) for x in set(v)}) for k, v in lg.items()},
                      "rows": [{k: r.get(k) for k in ("name", "k", "truth", "got", "cached", "wall", "error")} for r in rows]}))
    if case in ("shared", "two_recalls") and lg["recalls"] == 0:
        print("PRECONDITION NOT MET (no disk recall)"); sys.exit(2)
    print("OK" if ok else "WRONG"); sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
