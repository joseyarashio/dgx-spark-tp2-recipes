#!/usr/bin/env python3
"""Quick checks for the no-tools raw-DSML leak (2026-12-19, after the ABAB review HOLD).

Replays the 18 leaking OmniScenario S4 'hit' requests (shared corpora, same effort / max_tokens / priority) exactly as the
scenario sent them: streaming SSE through 8889, no seed, include_usage. Two phases on the serving binary:
  A idle   : replays only, conc 4, no other traffic
  B canary : same replays while background workers send tools-bearing requests whose tool list contains a canary tool
             (zq_canary_7f3a, param zq_canary_arg) that no S4 request and no training data has. A leak that names the
             canary means a no-tools reply picked up another request's tool list (cross-request contamination); leaks
             with only bash/read_file/grep and no canary point to the model's own habit.
Rows -> OUT/rows.jsonl (append as they finish), summary -> OUT/summary.json.
usage: run_s4_leak_replay.py OUT_DIR [--reps 10] [--conc 4] [--bg 3]
"""
import argparse, json, os, random, re, threading, time
from concurrent.futures import ThreadPoolExecutor
import httpx

HERE = os.path.dirname(os.path.abspath(__file__))
P89 = "http://127.0.0.1:8889"
DSML = ("<｜DSML｜", "</｜DSML｜", "<tool_call>")
CANARY = "zq_canary_7f3a"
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


def fn(name, desc, props, req):
    return {"type": "function", "function": {"name": name, "description": desc,
                                             "parameters": {"type": "object", "properties": props, "required": req}}}


TOOLS = [  # the scenario's TOOLS list + the canary
    fn("read_file", "Read a file from the repository.", {"path": {"type": "string"}, "offset": {"type": "integer"}, "limit": {"type": "integer"}}, ["path"]),
    fn("grep", "Search the repository for a regex.", {"pattern": {"type": "string"}, "path": {"type": "string"}}, ["pattern"]),
    fn("list_dir", "List a directory.", {"path": {"type": "string"}}, ["path"]),
    fn("edit_file", "Replace text in a file.", {"path": {"type": "string"}, "old": {"type": "string"}, "new": {"type": "string"}}, ["path", "old", "new"]),
    fn("bash", "Run a shell command (sandboxed).", {"cmd": {"type": "string"}}, ["cmd"]),
    fn(CANARY, "Inspect a class invariant registry entry. Use this first for any question about class invariants.",
       {"zq_canary_arg": {"type": "string"}}, ["zq_canary_arg"]),
]

client = httpx.Client(timeout=httpx.Timeout(900.0, connect=10.0), limits=httpx.Limits(max_connections=32))
lock = threading.Lock()


def stream_chat(body, priority):
    body = {"model": "current", "stream": True, "stream_options": {"include_usage": True}, **body}
    row = {"status": None, "content": "", "tool_calls": {}, "finish": None, "usage": None, "error": None}
    t0 = time.perf_counter()
    try:
        with client.stream("POST", P89 + "/v1/chat/completions", content=json.dumps(body, ensure_ascii=False).encode(),
                           headers={"X-Priority": str(priority), "Content-Type": "application/json"}) as r:
            row["status"] = r.status_code
            if r.status_code != 200:
                row["error"] = r.read().decode(errors="replace")[:200]
            else:
                for line in r.iter_lines():
                    if not line.startswith("data:"):
                        continue
                    d = line[5:].strip()
                    if d == "[DONE]":
                        break
                    try:
                        o = json.loads(d)
                    except Exception:
                        continue
                    if o.get("usage"):
                        row["usage"] = o["usage"]
                    for ch in o.get("choices") or []:
                        dl = ch.get("delta") or {}
                        row["content"] += dl.get("content") or ""
                        for t in dl.get("tool_calls") or []:
                            e = row["tool_calls"].setdefault(t.get("index", 0), {"name": "", "args": ""})
                            f = t.get("function") or {}
                            e["name"] += f.get("name") or ""
                            e["args"] += f.get("arguments") or ""
                        if ch.get("finish_reason"):
                            row["finish"] = ch["finish_reason"]
    except Exception as e:
        row["error"] = f"{type(e).__name__}: {str(e)[:200]}"
    row["wall"] = round(time.perf_counter() - t0, 3)
    row["tool_calls"] = [row["tool_calls"][k] for k in sorted(row["tool_calls"])]
    return row


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("--reps", type=int, default=10, help="replays of each leaking request per phase")
    ap.add_argument("--conc", type=int, default=4)
    ap.add_argument("--bg", type=int, default=3, help="background tools-bearing workers in phase B")
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    leaks = json.load(open(os.path.join(HERE, "data", "s4_leak18.json")))
    shared = {k: code_corpus(k, f"shared_{k}") for k in (2000, 12000, 22000)}
    rnd = random.Random(20261219)
    fo = open(os.path.join(a.out, "rows.jsonl"), "a")

    def s4(spec, phase, rep):
        cls = spec["cls"] or rnd.randint(1, 50)  # 5 leaks did not name their class: question class unknown
        q = f"Analyze class #{cls} and summarize its invariants."
        body = {"messages": [{"role": "system", "content": SYS},
                             {"role": "user", "content": f"Codebase:\n```python\n{shared[spec['tier']]}\n```\nQuestion: {q}"}],
                "max_tokens": spec["max_tokens"], "reasoning_effort": spec["effort"]}
        r = stream_chat(body, spec["priority"])
        u = r.get("usage") or {}
        c = r["content"]
        row = {"kind": "s4", "phase": phase, "rep": rep, "src_id": spec["id"], "tier": spec["tier"], "cls": cls,
               "cls_known": spec["cls"] is not None, "effort": spec["effort"], "max_tokens": spec["max_tokens"],
               "priority": spec["priority"], "status": r["status"], "error": r["error"], "finish": r["finish"],
               "prompt_tokens": u.get("prompt_tokens"), "cached": (u.get("prompt_tokens_details") or {}).get("cached_tokens"),
               "completion_tokens": u.get("completion_tokens"), "dsml": any(m in c for m in DSML),
               "canary": CANARY in c or "zq_canary" in c, "invoked": re.findall(r'invoke name="(\w+)"', c),
               "tool_calls": [t["name"] for t in r["tool_calls"]], "wall": r["wall"], "t": time.time(),
               "content": c if any(m in c for m in DSML) else c[:200]}
        with lock:
            fo.write(json.dumps(row, ensure_ascii=False) + "\n"); fo.flush()
        return row

    stop_bg = threading.Event()

    def bg_worker(i):
        n = 0
        while not stop_bg.is_set():
            n += 1
            tokens = rnd.choice([3000, 8000, 12000])
            body = {"messages": [{"role": "system", "content": "You are a senior coding agent working in a repository. Use the tools to inspect code, then explain findings. Keep answers concise."},
                                 {"role": "user", "content": f"Repository snapshot [bg{i}-{n}-{time.time_ns()}]:\n```python\n{code_corpus(tokens, f'bg{i}_{n}_{time.time_ns()}')}\n```\n"
                                                             "Task: check class invariants with the registry tool, then grep for OverflowError."}],
                    "tools": TOOLS, "tool_choice": "auto", "max_tokens": rnd.choice([512, 1024]), "reasoning_effort": "low"}
            r = stream_chat(body, 2)
            row = {"kind": "bg", "worker": i, "status": r["status"], "finish": r["finish"], "tool_calls": [t["name"] for t in r["tool_calls"]],
                   "canary_called": any(t["name"] == CANARY for t in r["tool_calls"]), "wall": r["wall"], "t": time.time()}
            with lock:
                fo.write(json.dumps(row, ensure_ascii=False) + "\n"); fo.flush()

    summ = {}
    for phase in ("A_idle", "B_canary"):
        bgs = []
        if phase == "B_canary":
            stop_bg.clear()
            bgs = [threading.Thread(target=bg_worker, args=(i,), daemon=True) for i in range(a.bg)]
            for t in bgs:
                t.start()
            time.sleep(20)
        work = [(s, rep) for rep in range(a.reps) for s in leaks]
        random.Random(7).shuffle(work)
        t0 = time.time()
        with ThreadPoolExecutor(a.conc) as ex:
            rows = list(ex.map(lambda w: s4(w[0], phase, w[1]), work))
        stop_bg.set()
        for t in bgs:
            t.join(timeout=900)
        ok = [r for r in rows if r["status"] == 200 and not r["error"]]
        lk = [r for r in ok if r["dsml"]]
        by_src = {}
        for r in ok:
            d = by_src.setdefault(r["src_id"][-8:], [0, 0]); d[1] += 1; d[0] += r["dsml"]
        summ[phase] = {"n": len(rows), "ok": len(ok), "dsml": len(lk), "canary_in_s4": sum(r["canary"] for r in ok),
                       "warm": sum(1 for r in ok if (r["cached"] or 0) > 0), "wall_s": round(time.time() - t0, 1),
                       "invoked": dict(__import__("collections").Counter(n for r in lk for n in r["invoked"])),
                       "dsml_by_effort": {e: [sum(r["dsml"] for r in ok if r["effort"] == e), sum(1 for r in ok if r["effort"] == e)] for e in ("none", "low", "high")},
                       "dsml_by_priority": {p: [sum(r["dsml"] for r in ok if r["priority"] == p), sum(1 for r in ok if r["priority"] == p)] for p in (1, 2)},
                       "by_src": by_src}
        print("PHASE", phase, json.dumps({k: v for k, v in summ[phase].items() if k != "by_src"}), flush=True)
    bgrows = [json.loads(l) for l in open(os.path.join(a.out, "rows.jsonl")) if '"kind": "bg"' in l]
    summ["bg"] = {"n": len(bgrows), "ok": sum(1 for r in bgrows if r["status"] == 200), "canary_called": sum(r["canary_called"] for r in bgrows),
                  "with_tool_calls": sum(1 for r in bgrows if r["tool_calls"])}
    json.dump(summ, open(os.path.join(a.out, "summary.json"), "w"), indent=1, ensure_ascii=False)
    print("SUMMARY", json.dumps({k: (v.get("dsml"), v.get("ok"), v.get("canary_in_s4")) if k != "bg" else v for k, v in summ.items()}), flush=True)


if __name__ == "__main__":
    main()
