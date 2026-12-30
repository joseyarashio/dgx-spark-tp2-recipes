#!/usr/bin/env python3
"""Read-only probe: does the served engine leak DSML into content when a request carries no tools[]?

Mia patch 0136 targets: unoffered tool calls (tools omitted/empty) -> raw DSML in content, finish=stop.
Cases mimic real no-tools traffic shapes: Hermes-style context compression of a tool-heavy history,
a system prompt that lists MCP tools in text only, and a plain chat control.
"""
import json, sys, time, urllib.request, pathlib

URL = "http://127.0.0.1:8889/v1/chat/completions"
MARKERS = ("<｜DSML｜", "</｜DSML｜", "<tool_call>")
OUT = pathlib.Path(sys.argv[1])
OUT.mkdir(parents=True, exist_ok=True)

hist = [
    {"role": "system", "content": "You are a coding agent working in /repo."},
    {"role": "user", "content": "Find where OverflowError is raised in src/ and fix it."},
    {"role": "assistant", "content": "I'll search the repository first.",
     "tool_calls": [{"id": "call_1", "type": "function", "function": {"name": "grep", "arguments": json.dumps({"pattern": "OverflowError", "path": "src/"})}}]},
    {"role": "tool", "tool_call_id": "call_1", "content": "src/num/clamp.py:41:    raise OverflowError(f'value {v} exceeds {hi}')"},
    {"role": "assistant", "content": "Found it. Let me read the file.",
     "tool_calls": [{"id": "call_2", "type": "function", "function": {"name": "read_file", "arguments": json.dumps({"path": "src/num/clamp.py"})}}]},
    {"role": "tool", "tool_call_id": "call_2", "content": "def clamp(v, lo, hi):\n    if v < lo:\n        return lo\n    if v > hi:\n        raise OverflowError(f'value {v} exceeds {hi}')\n    return v\n"},
]

CASES = {
    # history with tool calls, no tools[], continue the task (the 0136 headline case)
    "continue_no_tools": hist + [{"role": "user", "content": "Continue. Run the tests next."}],
    # Hermes-like compression/summary request over a tool-heavy history, no tools[]
    "compress_summary": [{"role": "system", "content": "Summarize the conversation below for context compression. Output plain prose only."},
                          {"role": "user", "content": "Conversation:\n" + json.dumps(hist, ensure_ascii=False)}],
    # MCP tools described only in the system prompt, tools[] omitted
    "mcp_in_system": [{"role": "system", "content": "You can call these MCP tools: mcp_read(path), mcp_list(dir). Call a tool when you need file contents."},
                       {"role": "user", "content": "What is in /etc/hostname?"}],
    # control: plain question, no tool context
    "plain_control": [{"role": "user", "content": "用一句話說明什麼是 TCP 三向交握。"}],
}


def run(name, msgs, stream, effort):
    body = {"model": "current", "messages": msgs, "max_tokens": 1024, "stream": stream,
            "reasoning_effort": effort, "temperature": 0.3, "seed": 7}
    req = urllib.request.Request(URL, data=json.dumps(body, ensure_ascii=False).encode(),
                                 headers={"Content-Type": "application/json", "X-Priority": "2"})
    t0 = time.perf_counter()
    content, reasoning, finish, tcs = "", "", None, 0
    with urllib.request.urlopen(req, timeout=600) as r:
        if stream:
            for line in r:
                line = line.decode().strip()
                if not line.startswith("data:") or line == "data: [DONE]":
                    continue
                ch = json.loads(line[5:])
                for c in ch.get("choices", []):
                    d = c.get("delta", {})
                    content += d.get("content") or ""
                    reasoning += d.get("reasoning_content") or ""
                    tcs += len(d.get("tool_calls") or [])
                    finish = c.get("finish_reason") or finish
        else:
            j = json.loads(r.read())
            m = j["choices"][0]["message"]
            content, reasoning = m.get("content") or "", m.get("reasoning_content") or ""
            tcs = len(m.get("tool_calls") or [])
            finish = j["choices"][0]["finish_reason"]
    row = {"case": name, "stream": stream, "effort": effort, "finish": finish, "tool_calls": tcs,
           "dsml_in_content": any(k in content for k in MARKERS), "content_chars": len(content),
           "wall_s": round(time.perf_counter() - t0, 2), "content": content, "reasoning": reasoning}
    print(json.dumps({k: v for k, v in row.items() if k not in ("content", "reasoning")}, ensure_ascii=False), flush=True)
    return row


rows = []
for name, msgs in CASES.items():
    for stream in (True, False):
        for effort in (("none", "high") if name != "plain_control" else ("none",)):
            rows.append(run(name, msgs, stream, effort))
(OUT / "rows.json").write_text(json.dumps(rows, ensure_ascii=False, indent=1))
print("leaks", sum(r["dsml_in_content"] for r in rows), "of", len(rows))
