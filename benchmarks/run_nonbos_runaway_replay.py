#!/usr/bin/env python3
"""Targeted replay for the NON_BOS_GUARD ABBA's one tool-DSML leak (gates/nonbos_guard_runaway_replay_gates.md).

  run_nonbos_runaway_replay.py build  OUT_DIR                      rebuild the 4 prefixes offline, check vs recorded est_tokens
  run_nonbos_runaway_replay.py run    OUT_DIR ARM SEED0 N [PREFIXES]  replay each prefix's next S1 turn N times (seeds SEED0..)

Prefixes are the exact S1 agent histories recorded in results/nonbos_abba_20261223_2324 (session sess2_80k), rebuilt
from rows.jsonl the way run_omni_scenario_1h.Session.turn builds them: recorded assistant content + tool calls, the
reasoning placeholder, and mock_tool outputs (deterministic in name/args/session+turn). Only the repository corpus
nonce is new (same length), so prompt token counts land within ~1% of the original.
Each replay request = the original next request: tools, tool_choice auto, effort high, max_tokens 3000, stream, via
:8889 X-Priority 1, plus an explicit seed (same seeds in the paired ON/OFF arms).
Rows -> OUT_DIR/ARM/rows.jsonl (full content saved).
"""
import json, os, random, re, sys, time, threading
from concurrent.futures import ThreadPoolExecutor
import httpx

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "results/nonbos_abba_20261223_2324")
URL = "http://127.0.0.1:8889/v1/chat/completions"
DSML = ("<｜DSML｜", "</｜DSML｜", "<tool_call>")
# name -> (source arm, session, request tag index j: the request sent after j recorded turns)
PREFIXES = {
    "A_r2on_s2_10": ("r2_on", "sess2_80k", 10),   # the leak: 146,259 tokens, finish=length, 47 read_file of mod_99.py
    "B_r3on_s2_6": ("r3_on", "sess2_80k", 6),     # the other ON length: 117,313 tokens, reasoning ran to the cap
    "C_r1off_s2_7": ("r1_off", "sess2_80k", 7),   # OFF-made history, ~107K
    "D_r4off_s2_7": ("r4_off", "sess2_80k", 7),   # OFF-made history, ~127K (turn 8 was a plain stop)
}
SYSTEM = "You are a senior coding agent working in a repository. Use the tools to inspect code, then explain findings. Keep answers concise."


def code_corpus(tokens, seed):  # copy of run_omni_scenario_1h.code_corpus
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


TOOLS = [
    {"type": "function", "function": {"name": "read_file", "description": "Read a file from the repository.",
                                      "parameters": {"type": "object", "properties": {"path": {"type": "string"}, "offset": {"type": "integer"}, "limit": {"type": "integer"}}, "required": ["path"]}}},
    {"type": "function", "function": {"name": "grep", "description": "Search the repository for a regex.",
                                      "parameters": {"type": "object", "properties": {"pattern": {"type": "string"}, "path": {"type": "string"}}, "required": ["pattern"]}}},
    {"type": "function", "function": {"name": "list_dir", "description": "List a directory.",
                                      "parameters": {"type": "object", "properties": {"path": {"type": "string"}}, "required": ["path"]}}},
    {"type": "function", "function": {"name": "edit_file", "description": "Replace text in a file.",
                                      "parameters": {"type": "object", "properties": {"path": {"type": "string"}, "old": {"type": "string"}, "new": {"type": "string"}}, "required": ["path", "old", "new"]}}},
    {"type": "function", "function": {"name": "bash", "description": "Run a shell command (sandboxed).",
                                      "parameters": {"type": "object", "properties": {"cmd": {"type": "string"}}, "required": ["cmd"]}}},
]


def mock_tool(name, args, seed):  # copy of run_omni_scenario_1h.mock_tool
    r = random.Random(f"{seed}{name}{args}")
    if name == "read_file":
        return code_corpus(r.randint(1500, 4000), f"f{r.randint(0, 10**6)}")
    if name == "grep":
        return "\n".join(f"src/mod_{r.randint(0, 99)}.py:{r.randint(1, 900)}: raise OverflowError" for _ in range(r.randint(5, 40)))
    if name == "list_dir":
        return "\n".join(f"mod_{i}.py" for i in range(r.randint(5, 60)))
    if name == "edit_file":
        return "ok: 1 replacement"
    return "exit 0\n" + "\n".join(f"test_{i} PASSED" for i in range(r.randint(3, 30)))


BASES = {"sess0_30k": 30000, "sess1_50k": 50000, "sess2_80k": 80000, "sess3_120k": 120000, "sess4_160k": 160000}


def build(key):
    arm, sess, j = PREFIXES[key]
    rows = [json.loads(l) for l in open(f"{SRC}/{arm}/scenario/rows.jsonl")]
    rows = sorted([r for r in rows if r.get("session") == sess], key=lambda r: r["turn"])
    nonce = f"{sess}-{1000000000000000000 + sum(map(ord, key))}"  # same length as the original f"{name}-{time_ns}"
    msgs = [{"role": "system", "content": SYSTEM},
            {"role": "user", "content": f"Repository snapshot [{nonce}]:\n```python\n{code_corpus(BASES[sess], nonce)}\n```\n"
                                        "Task: audit this codebase for unbounded buffers and race conditions. Start by grepping for OverflowError, then read the relevant files."}]
    for r in rows[:j]:
        t0 = r["turn"] - 1  # Session.turns before the increment
        assert r["status"] == 200 and not r["error"] and (r["content"] or r["tool_calls"]), (key, r["turn"])
        a = {"role": "assistant", "content": r["content"] or ""}
        if r["tool_calls"]:
            a["tool_calls"] = [{"id": t["id"] or f"call_{t0}_{i}", "type": "function", "function": {"name": t["name"], "arguments": t["args"] or "{}"}}
                               for i, t in enumerate(r["tool_calls"])]
        if r["reasoning_chars"]:
            a["reasoning_content"] = f"(reasoning of turn {t0}, {r['reasoning_chars']} chars)"
        msgs.append(a)
        if r["tool_calls"]:
            for t in a["tool_calls"]:
                try:
                    args = json.loads(t["function"]["arguments"])
                except Exception:
                    args = {}
                msgs.append({"role": "tool", "tool_call_id": t["id"], "content": mock_tool(t["function"]["name"], json.dumps(args, sort_keys=True), sess + str(t0))})
        else:
            raise SystemExit(f"{key}: turn {r['turn']} has no tool call; the user follow-up was random, cannot rebuild")
    est = sum(len(json.dumps(m, ensure_ascii=False)) for m in msgs) // 4
    ref = rows[j - 1]["est_tokens"]          # est after turn j = the prompt of request #j
    nxt = rows[j] if j < len(rows) else None  # the recorded outcome of request #j
    return msgs, {"key": key, "est": est, "ref_est": ref, "est_ratio": round(est / ref, 4), "orig_prompt_tokens": nxt and nxt["prompt_tokens"],
                  "orig_finish": nxt and nxt["finish"], "orig_tag": nxt and nxt["tag"], "n_msgs": len(msgs)}


def DSML_in(s):
    return any(m in s for m in DSML)


def one(key, msgs, seed, arm, out, max_tokens=3000):
    body = {"model": "current", "messages": msgs, "tools": TOOLS, "tool_choice": "auto", "reasoning_effort": "high",
            "max_tokens": max_tokens, "stream": True, "stream_options": {"include_usage": True}, "seed": seed}
    row = {"prefix": key, "seed": seed, "arm": arm, "status": None, "finish": None, "content": "", "reasoning_chars": 0,
           "tool_calls": [], "usage": None, "error": None, "id": None, "t_start": time.time()}
    tcs, reasoning = {}, 0
    t0 = time.perf_counter()
    try:
        with httpx.stream("POST", URL, content=json.dumps(body, ensure_ascii=False).encode(),
                          headers={"X-Priority": "1", "Content-Type": "application/json"}, timeout=900) as r:
            row["status"] = r.status_code
            if r.status_code != 200:
                row["error"] = r.read().decode(errors="replace")[:300]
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
                    row["id"] = row["id"] or o.get("id")
                    if o.get("error"):
                        row["error"] = str(o["error"])[:300]
                    if o.get("usage"):
                        row["usage"] = o["usage"]
                    for ch in o.get("choices") or []:
                        dl = ch.get("delta") or {}
                        if dl.get("reasoning_content"):
                            reasoning += len(dl["reasoning_content"])
                        if dl.get("content"):
                            row["content"] += dl["content"]
                        for t in dl.get("tool_calls") or []:
                            e = tcs.setdefault(t.get("index", 0), {"name": "", "args": ""})
                            f = t.get("function") or {}
                            e["name"] += f.get("name") or ""
                            e["args"] += f.get("arguments") or ""
                        if ch.get("finish_reason"):
                            row["finish"] = ch["finish_reason"]
    except Exception as e:
        row["error"] = f"{type(e).__name__}: {str(e)[:200]}"
    row["wall"] = round(time.perf_counter() - t0, 2)
    row["reasoning_chars"] = reasoning
    row["tool_calls"] = [tcs[k] for k in sorted(tcs)]
    c = row["content"]
    row["dsml_in_content"] = DSML_in(c)
    row["n_invoke_in_content"] = c.count("invoke name=")
    row["n_tool_calls"] = len(row["tool_calls"])
    row["completion_tokens"] = (row["usage"] or {}).get("completion_tokens")
    row["prompt_tokens"] = (row["usage"] or {}).get("prompt_tokens")
    row["cached_tokens"] = ((row["usage"] or {}).get("prompt_tokens_details") or {}).get("cached_tokens")
    # runaway shape: the same tool+path called >= 5 times in one reply (parsed calls or raw DSML in content)
    paths = [json.loads(t["args"]).get("path") if t["args"].strip().startswith("{") and t["args"].strip().endswith("}") else None for t in row["tool_calls"]]
    paths += re.findall(r'parameter name="path"[^>]*>([^<]*)<', c)
    row["max_same_path"] = max([paths.count(p) for p in set(paths) if p] or [0])
    row["length_kind"] = None
    if row["finish"] == "length":
        row["length_kind"] = "tool_markup" if (row["n_tool_calls"] or row["n_invoke_in_content"]) else ("content" if c.strip() else "reasoning")
    with lock:
        with open(os.path.join(out, "rows.jsonl"), "a") as f:
            f.write(json.dumps(row, ensure_ascii=False) + "\n")
    print(f"{key} seed={seed} {row['status']} finish={row['finish']} tc={row['n_tool_calls']} invoke_in_content={row['n_invoke_in_content']} "
          f"dsml={row['dsml_in_content']} same_path={row['max_same_path']} toks={row['completion_tokens']} cached={row['cached_tokens']}/{row['prompt_tokens']} "
          f"wall={row['wall']} err={row['error']}", flush=True)
    return row


lock = threading.Lock()


def mem_n1():
    for l in open("/proc/meminfo"):
        if l.startswith("MemAvailable"):
            return int(l.split()[1]) / 1048576


def gated(k, msgs, s, arm, od):
    t = time.time()
    while mem_n1() < 2.6:
        if time.time() - t > 180:
            print("ABORT: Node1 MemAvailable < 2.6 GiB for 180 s", flush=True)
            open(os.path.join(od, "ABORT"), "w").write("mem")
            return None
        time.sleep(2)
    if os.path.exists(os.path.join(od, "ABORT")):
        return None
    return one(k, msgs, s, arm, od)


def main():
    mode, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    if mode == "build":
        for k in PREFIXES:
            _, info = build(k)
            print(json.dumps(info, ensure_ascii=False))
        return
    arm, seed0, n = sys.argv[3], int(sys.argv[4]), int(sys.argv[5])
    keys = sys.argv[6].split(",") if len(sys.argv) > 6 else list(PREFIXES)
    od = os.path.join(out, arm)
    os.makedirs(od, exist_ok=True)
    for k in keys:
        msgs, info = build(k)
        info["arm"] = arm
        # prime: prefill only, so the paired seeds resume the same kept state
        pr = one(k, msgs, 0, arm + "_prime", od, max_tokens=1)
        info["prime_prompt_tokens"], info["prime_wall"] = pr["prompt_tokens"], pr["wall"]
        with open(os.path.join(od, "prefixes.jsonl"), "a") as f:
            f.write(json.dumps(info) + "\n")
        with ThreadPoolExecutor(2) as ex:  # the scenario allows at most 2 prompts above 80K in flight
            futs = []
            for s in range(seed0, seed0 + n):
                futs.append(ex.submit(gated, k, msgs, s, arm, od))
            for f in futs:
                f.result()
        if os.path.exists(os.path.join(od, "ABORT")):
            sys.exit(3)
    print("DONE", arm, flush=True)


if __name__ == "__main__":
    main()
