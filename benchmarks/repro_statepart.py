#!/usr/bin/env python3
"""Does rank 1's restore of its own state part matter? (dual review of p24-ack: nostate ablation stayed GREEN in
repro_recall_clobber.py, whose one-number answer lives in the compressed rows). This test reads the whole sliding
window: a greedy 160-token answer of a recalled prompt must equal the cold answer of the same prompt token for token.
Phases (the runner restarts the pair between them, so the second pass reads the state back from disk):
  seed  : fresh corpus B (nonce) cold -> greedy answer saved; its state is learned to disk
  check : fresh corpus C cold first (fills slot 0's own state with other rows on both ranks), then B again
          -> 'read N learned tokens from disk' and cached > 0; PASS if the answer equals the seed's
Exit 0 = same, 1 = differs, 2 = precondition (no learn / no recall / not cached).
usage: repro_statepart.py seed|check STATE.json
"""
import json, random, subprocess, sys, time
import httpx

P88 = "http://127.0.0.1:8888"
SYS = "You are a senior systems engineer reviewing clustered code."
Q = "List the first 12 classes in order, one per line, as `Name cap=N drain=K` with their default cap and drain k."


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


c = httpx.Client(timeout=900)


def ask(seed, tokens=14000, max_tokens=160):
    body = {"model": "current", "messages": [{"role": "system", "content": SYS},
                                             {"role": "user", "content": f"Codebase:\n```python\n{code_corpus(tokens, seed)}\n```\nQuestion: {Q}"}],
            "max_tokens": max_tokens, "reasoning_effort": "none", "temperature": 0, "seed": 1, "stream": False}
    o = c.post(P88 + "/v1/chat/completions", json=body).json()
    u = o["usage"]
    return {"cached": (u.get("prompt_tokens_details") or {}).get("cached_tokens") or 0, "prompt": u.get("prompt_tokens"),
            "content": o["choices"][0]["message"]["content"] or ""}


def log_since(since, needle):
    out = subprocess.run(["docker", "logs", "--since", since, "dsv41-rank0"], capture_output=True, text=True)
    return [l for l in (out.stdout + out.stderr).splitlines() if needle in l]


def main():
    phase, path = sys.argv[1], sys.argv[2]
    if phase == "seed":
        B = f"statepartB_{time.time_ns()}"
        since = time.strftime("%Y-%m-%dT%H:%M:%S")
        r = ask(B)
        time.sleep(3)
        learned = log_since(since, "learned")
        st = {"B": B, "cold": r, "learned": learned}
        json.dump(st, open(path, "w"), indent=1)
        print(json.dumps(st, ensure_ascii=False)[:1500])
        sys.exit(0 if any("to disk" in l for l in learned) and r["cached"] == 0 else 2)
    st = json.load(open(path))
    since = time.strftime("%Y-%m-%dT%H:%M:%S")
    st["C"] = ask(f"statepartC_{time.time_ns()}")  # other rows into slot 0 on both ranks
    st["warm"] = ask(st["B"])
    st["recalls"] = log_since(since, "from disk")
    st["same"] = st["warm"]["content"] == st["cold"]["content"]
    a, b = st["cold"]["content"], st["warm"]["content"]
    st["first_diff_char"] = next((i for i in range(min(len(a), len(b))) if a[i] != b[i]), None if len(a) == len(b) else min(len(a), len(b)))
    json.dump(st, open(path, "w"), indent=1)
    print(json.dumps({k: st[k] for k in ("B", "recalls", "same", "first_diff_char")}, ensure_ascii=False))
    print("COLD:", a[:400].replace("\n", " | "))
    print("WARM:", b[:400].replace("\n", " | "))
    if not st["recalls"] or st["warm"]["cached"] == 0 or st["C"]["cached"] != 0:
        print("PRECONDITION NOT MET"); sys.exit(2)
    print("SAME" if st["same"] else "DIFFERS"); sys.exit(0 if st["same"] else 1)


if __name__ == "__main__":
    main()
