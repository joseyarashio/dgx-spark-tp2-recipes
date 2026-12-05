#!/usr/bin/env python3
"""Standalone 220K needle (same corpus generator and question as run_omni_scenario_1h.needle_220k), through 8889.

Used when the scenario's own needle was skipped by its in-flight token budget. Records TTFT, prompt tokens, found,
and the minimum MemAvailable on both nodes while it runs.
"""
import json, random, string, subprocess, sys, threading, time
import httpx

W = "joseyarashio@10.100.184.1"


def code_corpus(tokens, seed):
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


def mem(host=None):
    cmd = ["awk", "/MemAvailable/{print $2/1048576}", "/proc/meminfo"]
    if host:
        cmd = ["ssh", "-o", "BatchMode=yes", host, "awk '/MemAvailable/{print $2/1048576}' /proc/meminfo"]
    try:
        return float(subprocess.run(cmd, capture_output=True, text=True, timeout=10).stdout.strip())
    except Exception:
        return None


def main(out):
    rnd = random.Random(20261205)
    code = "ZEBRA-" + "".join(rnd.choices(string.digits, k=6))
    nonce = time.time_ns()
    body_txt = code_corpus(215000, f"needle{nonce}")
    cut = int(len(body_txt) * 0.6)
    text = f"[{nonce}]\n" + body_txt[:cut] + f"\n# NOTE: the deployment secret is {code}\n" + body_txt[cut:]
    mins = {"n1": [], "n2": []}
    stop = threading.Event()

    def sample():
        while not stop.is_set():
            mins["n1"].append(mem())
            mins["n2"].append(mem(W))
            stop.wait(5)

    th = threading.Thread(target=sample, daemon=True)
    th.start()
    body = {"model": "current", "max_tokens": 64, "reasoning_effort": "none", "stream": True,
            "stream_options": {"include_usage": True},
            "messages": [{"role": "user", "content": text + "\n\nWhat is the deployment secret written in the NOTE comment? Reply with it only."}]}
    t0 = time.time(); ttft = None; content = ""; usage = {}
    with httpx.Client(timeout=900) as c:
        with c.stream("POST", "http://127.0.0.1:8889/v1/chat/completions", json=body, headers={"x-priority": "1"}) as r:
            status = r.status_code
            for line in r.iter_lines():
                if not line.startswith("data:") or line.endswith("[DONE]"):
                    continue
                o = json.loads(line[5:])
                if o.get("usage"):
                    usage = o["usage"]
                for ch in o.get("choices", []):
                    d = ch.get("delta", {})
                    if (d.get("content") or d.get("reasoning_content")) and ttft is None:
                        ttft = time.time() - t0
                    content += d.get("content") or ""
    stop.set(); th.join()
    rec = {"status": status, "found": code in content, "code": code, "content": content[:80], "ttft": round(ttft or -1, 3),
           "wall": round(time.time() - t0, 3), "prompt_tokens": usage.get("prompt_tokens"),
           "cached": (usage.get("prompt_tokens_details") or {}).get("cached_tokens"),
           "min_n1_mem": round(min(x for x in mins["n1"] if x is not None), 2),
           "min_n2_mem": round(min(x for x in mins["n2"] if x is not None), 2)}
    json.dump(rec, open(out, "w"), indent=1)
    print(json.dumps(rec))


if __name__ == "__main__":
    main(sys.argv[1])
