#!/usr/bin/env python3
"""Deterministic repro: a learned (disk) prompt state recalled after another state was kept corrupts that kept state.

Run right after an engine restart (empty RAM prompt cache; the Imprint on disk keeps shared_22000 from earlier runs).
Steps, all direct on :8888, greedy, thinking off:
  1 A cold   : fresh 12K corpus A (nonce) -> kept in RAM (the first extent, base 0 after a restart)
  2 A warm   : must answer A's first-class cap (resumes at 12288 from RAM)
  3 B recall : shared_22000 prompt -> its state read back from disk ("read 24576 learned tokens from disk")
  4 A warm   : RED if A's answer changed (A's compressed rows overwritten by B's import), GREEN if still correct
  5 B warm   : B must answer shared_22000's cap (434)
Exit 0 = green, 1 = red, 2 = precondition not met (no disk recall, or step 2 wrong).
usage: repro_recall_clobber.py [--tier 12000]
"""
import argparse, json, random, subprocess, sys, time
import httpx

P88 = "http://127.0.0.1:8888"
SYS = "You are a senior systems engineer reviewing clustered code."
Q = "What is the default cap of the first class? Number only."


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


def first_cap(seed):
    return str(random.Random(seed).randint(1, 999))


c = httpx.Client(timeout=900)


def ask(seed, tier):
    body = {"model": "current", "messages": [{"role": "system", "content": SYS},
                                             {"role": "user", "content": f"Codebase:\n```python\n{code_corpus(tier, seed)}\n```\nQuestion: {Q}"}],
            "max_tokens": 16, "reasoning_effort": "none", "temperature": 0, "seed": 1, "stream": False}
    o = c.post(P88 + "/v1/chat/completions", json=body).json()
    u = o["usage"]
    return (u.get("prompt_tokens_details") or {}).get("cached_tokens") or 0, (o["choices"][0]["message"]["content"] or "").strip()


def disk_reads(since):
    out = subprocess.run(["docker", "logs", "--since", since, "dsv41-rank0"], capture_output=True, text=True)
    return [l for l in (out.stdout + out.stderr).splitlines() if "learned tokens from disk" in l]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tier", type=int, default=12000)
    a = ap.parse_args()
    A, B = f"clobberA_{time.time_ns()}", "shared_22000"
    ta, tb = first_cap(A), first_cap(B)
    since = time.strftime("%Y-%m-%dT%H:%M:%S")
    res = {"A": A, "truth_A": ta, "truth_B": tb}
    res["1_A_cold"] = ask(A, a.tier)
    res["2_A_warm"] = ask(A, a.tier)
    res["3_B"] = ask(B, 22000)
    res["disk_reads"] = disk_reads(since)
    res["4_A_warm"] = ask(A, a.tier)
    res["5_B_warm"] = ask(B, 22000)
    print(json.dumps(res, ensure_ascii=False, indent=1))
    if res["2_A_warm"][1] != ta or res["2_A_warm"][0] == 0 or not res["disk_reads"]:
        print("PRECONDITION NOT MET"); sys.exit(2)
    ok = res["4_A_warm"][1] == ta and res["4_A_warm"][0] > 0 and res["5_B_warm"][1] == tb
    print("GREEN" if ok else "RED"); sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
