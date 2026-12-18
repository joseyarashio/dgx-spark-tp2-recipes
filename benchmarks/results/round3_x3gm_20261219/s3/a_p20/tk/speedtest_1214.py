#!/usr/bin/env python3
"""1:1 C=1 speedtest (copy-edit, Russian prose, code-new) at T=1.0 or T=0.0."""
import argparse
import json
import time
import urllib.request


def gen_code() -> str:
    lines = []
    for i in range(60):
        lines.append(f"def compute_value_{i}(data, factor={i%7+1}):")
        lines.append("    total = 0")
        lines.append("    for idx, item in enumerate(data):")
        lines.append(f"        if item % {i%5+2} == 0:")
        lines.append("            total += item * factor + idx")
        lines.append(f"    return total - {i}")
        lines.append("")
    return "\n".join(lines)


def run(base_url: str, model: str, mode: str, name: str, messages: list, max_tokens: int) -> None:
    body = {
        "model": model,
        "messages": messages,
        "max_tokens": max_tokens,
        "seed": 7,
        "stream": True,
        "stream_options": {"include_usage": True},
        "reasoning_effort": "none",
    }
    if mode == "t1":
        body.update({"temperature": 1.0, "top_p": 0.95, "top_k": 20})
    elif mode == "t1_nok":
        body.update({"temperature": 1.0, "top_p": 0.95})
    else:
        body.update({"temperature": 0.0})

    req = urllib.request.Request(
        base_url.rstrip("/") + "/v1/chat/completions",
        data=json.dumps(body).encode("utf-8"),
        headers={"Content-Type": "application/json"},
    )
    t0 = time.time()
    first = None
    usage = None
    with urllib.request.urlopen(req, timeout=900) as r:
        for raw in r:
            line = raw.decode("utf-8", "replace").strip()
            if not line.startswith("data:"):
                continue
            data = line[5:].strip()
            if data == "[DONE]":
                break
            ev = json.loads(data)
            if ev.get("usage"):
                usage = ev["usage"]
            for ch in ev.get("choices") or []:
                delta = ch.get("delta") or {}
                if delta.get("content") or delta.get("reasoning_content"):
                    first = first or time.time()
    t1 = time.time()
    ct = (usage or {}).get("completion_tokens", 0)
    dec = ct / max(t1 - (first or t1), 1e-6)
    print(f"[{mode}] {name}: prompt={(usage or {}).get('prompt_tokens')} out={ct} ttft={((first or t1)-t0):.2f}s decode={dec:.1f} tok/s")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("mode", nargs="?", default="t1", choices=["t1", "t0", "t1_nok"])
    ap.add_argument("--base-url", default="http://127.0.0.1:8888")
    ap.add_argument("--model", default="DeepSeek-V4.1-Flash-1214-TF")
    args = ap.parse_args()

    code = gen_code()
    run(args.base_url, args.model, args.mode, "copy-edit", [{"role": "user", "content": "Rewrite the following Python code exactly, character for character, but rename every function compute_value_N to calc_value_N. Output only the code.\n\n" + code}], 6000)
    run(args.base_url, args.model, args.mode, "prose", [{"role": "user", "content": "Write a detailed 600-word essay about the history of bridges, in Russian."}], 1200)
    run(args.base_url, args.model, args.mode, "code-new", [{"role": "user", "content": "Write a complete Python implementation of a red-black tree with insert, delete and search, with docstrings."}], 2500)


if __name__ == "__main__":
    main()
