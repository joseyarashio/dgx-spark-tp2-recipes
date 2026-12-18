#!/usr/bin/env python3
"""Unified Performance + Intelligence Benchmark Harness for DeepSeek-V4.1-Flash-1214 (2x DGX Spark).

Measures both speed (C=1 prose, greedy, code-new, history-repeat edit, 32K cold prefill,
32K warm prefix reuse) and intelligence (5/5 math/logic, 32K needle, executable Python
unit tests, strict tool calling, and 8-gram repetition check).
"""

import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

API_BASE = os.environ.get("BENCH_API_BASE", "http://127.0.0.1:8888")
MODEL = os.environ.get("BENCH_MODEL", "DeepSeek-V4.1-Flash-1214-TF")
LABEL = os.environ.get("BENCH_LABEL", "baseline")


def post_chat(payload: dict, timeout: int = 300) -> dict:
    data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        f"{API_BASE}/v1/chat/completions",
        data=data,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    t0 = time.monotonic()
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        body = json.loads(resp.read().decode("utf-8"))
    dt = time.monotonic() - t0
    choice = body["choices"][0]
    msg = choice["message"]
    usage = body.get("usage", {})
    return {
        "content": msg.get("content") or "",
        "reasoning": msg.get("reasoning_content") or msg.get("reasoning") or "",
        "tool_calls": msg.get("tool_calls") or [],
        "finish_reason": choice.get("finish_reason"),
        "prompt_tokens": usage.get("prompt_tokens", 0),
        "cached_tokens": (usage.get("prompt_tokens_details") or {}).get("cached_tokens", 0),
        "completion_tokens": usage.get("completion_tokens", 0),
        "elapsed_s": dt,
    }


def post_chat_stream(payload: dict, timeout: int = 300) -> dict:
    """Measure exact TTFT and pure decode tok/s via SSE streaming."""
    payload = dict(payload, stream=True, stream_options={"include_usage": True})
    data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        f"{API_BASE}/v1/chat/completions",
        data=data,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    t0 = time.monotonic()
    t_first = None
    chunks = []
    usage = {}
    finish = None
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        for raw in resp:
            line = raw.decode("utf-8", errors="replace").strip()
            if not line.startswith("data: "):
                continue
            s = line[6:]
            if s == "[DONE]":
                break
            ev = json.loads(s)
            if ev.get("usage"):
                usage = ev["usage"]
            choices = ev.get("choices") or []
            if choices:
                delta = choices[0].get("delta") or {}
                txt = delta.get("content") or delta.get("reasoning_content") or ""
                if txt and t_first is None:
                    t_first = time.monotonic()
                if delta.get("content"):
                    chunks.append(delta["content"])
                if choices[0].get("finish_reason"):
                    finish = choices[0]["finish_reason"]
    t_end = time.monotonic()
    ttft = (t_first - t0) if t_first else (t_end - t0)
    decode_s = (t_end - t_first) if t_first and t_end > t_first else max(1e-6, t_end - t0)
    comp = usage.get("completion_tokens", 0)
    prompt = usage.get("prompt_tokens", 0)
    cached = (usage.get("prompt_tokens_details") or {}).get("cached_tokens", 0)
    content = "".join(chunks)
    return {
        "content": content,
        "finish_reason": finish,
        "prompt_tokens": prompt,
        "cached_tokens": cached,
        "completion_tokens": comp,
        "ttft_s": round(ttft, 3),
        "decode_s": round(decode_s, 3),
        "elapsed_s": round(t_end - t0, 3),
        "decode_tps": round((comp - 1) / decode_s, 2) if comp > 1 else 0.0,
        "prefill_tps": round(prompt / ttft, 1) if ttft > 0 and prompt > 0 else 0.0,
    }


def dup8(text: str) -> float:
    words = text.split()
    if len(words) < 16:
        return 0.0
    g = [tuple(words[i : i + 8]) for i in range(len(words) - 7)]
    return round(1.0 - len(set(g)) / len(g), 4)


def run_perf() -> dict:
    res = {}

    # 0. Warmup short/copy/code graph buckets (1..32 rows) so timed runs have zero cold graph capture jitter
    _ = post_chat({
        "model": MODEL,
        "messages": [{"role": "user", "content": "List the numbers 1 to 40 separated by commas."}],
        "temperature": 0.0,
        "max_tokens": 96,
        "reasoning_effort": "none",
    })
    _ = post_chat({
        "model": MODEL,
        "messages": [{"role": "user", "content": "Repeat this exact block verbatim:\nalpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigma tau upsilon phi chi psi omega 0123456789 " * 6}],
        "prediction": {"type": "content", "content": "alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigma tau upsilon phi chi psi omega 0123456789 " * 6},
        "temperature": 0.0,
        "max_tokens": 160,
        "reasoning_effort": "none",
    })

    # 1. Greedy prose (low-variance kernel speed probe)
    r = post_chat_stream({
        "model": MODEL,
        "messages": [{"role": "user", "content": "Explain in detail how B-trees, LSM-trees, and write-ahead logs interact in modern storage engines, covering compaction tradeoffs and crash recovery."}],
        "temperature": 0.0,
        "max_tokens": 512,
        "reasoning_effort": "none",
    })
    res["greedy_prose"] = {k: r[k] for k in ("completion_tokens", "ttft_s", "decode_tps", "elapsed_s")}
    res["greedy_prose"]["dup8"] = dup8(r["content"])
    print(f"[PERF] greedy_prose: {r['decode_tps']} tok/s ({r['completion_tokens']} tok, ttft={r['ttft_s']}s, dup8={res['greedy_prose']['dup8']})", flush=True)

    # 2. Sampled prose T=1.0
    r = post_chat_stream({
        "model": MODEL,
        "messages": [{"role": "user", "content": "Напиши подробный технический разбор архитектуры NVLink, InfiniBand и RoCEv2 для распределённого инференса LLM с примерами узких мест на тензорном параллелизме."}],
        "temperature": 1.0,
        "top_p": 0.95,
        "max_tokens": 512,
        "reasoning_effort": "none",
    })
    res["prose_t1_ru"] = {k: r[k] for k in ("completion_tokens", "ttft_s", "decode_tps", "elapsed_s")}
    res["prose_t1_ru"]["dup8"] = dup8(r["content"])
    print(f"[PERF] prose_t1_ru:  {r['decode_tps']} tok/s ({r['completion_tokens']} tok, ttft={r['ttft_s']}s)", flush=True)

    # 3. Fresh code generation (T=0.0)
    r = post_chat_stream({
        "model": MODEL,
        "messages": [{"role": "user", "content": "Write a complete, production-quality Python implementation of an async token-bucket + sliding-window rate limiter with per-key state, TTL eviction, and asyncio.Lock safety. Output code only."}],
        "temperature": 0.0,
        "max_tokens": 768,
        "reasoning_effort": "none",
    })
    res["code_new_t0"] = {k: r[k] for k in ("completion_tokens", "ttft_s", "decode_tps", "elapsed_s")}
    print(f"[PERF] code_new_t0:  {r['decode_tps']} tok/s ({r['completion_tokens']} tok, ttft={r['ttft_s']}s)", flush=True)

    # 4. Agentic history copy-edit (NO OpenAI prediction field — tests history/prompt copy-drafting!)
    sample_code = '''\
import hashlib
import struct
import threading
import time
from dataclasses import dataclass, field
from typing import Dict, List, Optional, Tuple


@dataclass
class CacheEntry:
    key: str
    value: bytes
    expires_at: float
    hits: int = 0
    size_bytes: int = 0
    tags: List[str] = field(default_factory=list)


class ShardedTTLCache:
    def __init__(self, num_shards: int = 16, max_bytes_per_shard: int = 64 * 1024 * 1024):
        if num_shards <= 0 or (num_shards & (num_shards - 1)) != 0:
            raise ValueError("num_shards must be a power of two")
        self.num_shards = num_shards
        self.mask = num_shards - 1
        self.max_bytes_per_shard = max_bytes_per_shard
        self._locks = [threading.RLock() for _ in range(num_shards)]
        self._shards: List[Dict[str, CacheEntry]] = [{} for _ in range(num_shards)]
        self._bytes = [0 for _ in range(num_shards)]

    def _shard_index(self, key: str) -> int:
        digest = hashlib.blake2b(key.encode("utf-8"), digest_size=8).digest()
        return struct.unpack("<Q", digest)[0] & self.mask

    def get(self, key: str, now: Optional[float] = None) -> Optional[bytes]:
        idx = self._shard_index(key)
        t = time.monotonic() if now is None else now
        with self._locks[idx]:
            entry = self._shards[idx].get(key)
            if entry is None:
                return None
            if entry.expires_at <= t:
                self._evict_locked(idx, key)
                return None
            entry.hits += 1
            return entry.value

    def put(self, key: str, value: bytes, ttl_s: float, tags: Optional[List[str]] = None, now: Optional[float] = None) -> None:
        idx = self._shard_index(key)
        t = time.monotonic() if now is None else now
        size = len(value) + len(key.encode("utf-8"))
        with self._locks[idx]:
            if key in self._shards[idx]:
                self._evict_locked(idx, key)
            while self._bytes[idx] + size > self.max_bytes_per_shard and self._shards[idx]:
                oldest = next(iter(self._shards[idx]))
                self._evict_locked(idx, oldest)
            self._shards[idx][key] = CacheEntry(
                key=key,
                value=value,
                expires_at=t + ttl_s,
                hits=0,
                size_bytes=size,
                tags=list(tags or []),
            )
            self._bytes[idx] += size

    def _evict_locked(self, idx: int, key: str) -> None:
        entry = self._shards[idx].pop(key, None)
        if entry is not None:
            self._bytes[idx] -= entry.size_bytes
'''
    r = post_chat_stream({
        "model": MODEL,
        "messages": [
            {"role": "user", "content": f"Here is our module:\n```python\n{sample_code}\n```\nRewrite the entire module keeping every existing method, docstring, and signature verbatim, and add a `invalidate_tag(self, tag: str) -> int` method plus a `stats(self) -> Dict[str, int]` method. Output only the complete updated Python file."},
        ],
        "temperature": 0.0,
        "max_tokens": 1024,
        "reasoning_effort": "none",
    })
    res["history_edit_t0"] = {k: r[k] for k in ("completion_tokens", "ttft_s", "decode_tps", "elapsed_s")}
    print(f"[PERF] history_edit: {r['decode_tps']} tok/s ({r['completion_tokens']} tok, ttft={r['ttft_s']}s)", flush=True)

    # 4b. OpenAI prediction copy-draft (tests HYBRID_SPARK 32/64-row copy windows!)
    r_pred = post_chat_stream({
        "model": MODEL,
        "messages": [
            {"role": "user", "content": f"Update only the `put` method in this module to also increment `self._puts += 1` (initialize `self._puts = 0` in `__init__`), keeping the rest verbatim. Output code only.\n```python\n{sample_code}\n```"},
        ],
        "prediction": {"type": "content", "content": f"```python\n{sample_code}\n```"},
        "temperature": 0.0,
        "max_tokens": 1024,
        "reasoning_effort": "none",
    })
    res["prediction_edit_t0"] = {k: r_pred[k] for k in ("completion_tokens", "ttft_s", "decode_tps", "elapsed_s")}
    print(f"[PERF] pred_edit:    {r_pred['decode_tps']} tok/s ({r_pred['completion_tokens']} tok, ttft={r_pred['ttft_s']}s)", flush=True)

    # 5. Cold 32K prefill + needle + warm 32K prefix reuse!
    nonce = f"bench-{int(time.time())}"
    needle = "ORION-7492-SIGMA"
    filler_unit = (
        f"[{nonce}] Distributed inference telemetry record: node=spark-gb10 rail=cx7-rocev2 "
        "kv_pool=fp8_mla attention_heads=64 head_dim=128 moe_routed=8 moe_shared=1 "
        "quant=exl3_mul1_290bpw block_size=16 ring_depth=64 latency_us=142.8 throughput_gbps=198.4.\n"
    )
    # Build ~32K tokens of unique context with needle in the middle
    half = "".join(f"rec_{i:04d} " + filler_unit for i in range(260))
    half2 = "".join(f"rec_{i:04d} " + filler_unit for i in range(260, 520))
    doc = half + f"\nCRITICAL_DEPLOYMENT_OVERRIDE_TOKEN: {needle}\n" + half2
    msgs_32k = [
        {"role": "user", "content": doc + "\nWhat is the exact value of CRITICAL_DEPLOYMENT_OVERRIDE_TOKEN? Reply with ONLY the token value."},
    ]
    r_cold = post_chat_stream({
        "model": MODEL,
        "messages": msgs_32k,
        "temperature": 0.0,
        "max_tokens": 64,
        "reasoning_effort": "none",
    })
    needle_ok = needle in r_cold["content"]
    res["prefill_32k_cold"] = {
        "prompt_tokens": r_cold["prompt_tokens"],
        "cached_tokens": r_cold["cached_tokens"],
        "ttft_s": r_cold["ttft_s"],
        "prefill_tps": r_cold["prefill_tps"],
        "needle_ok": needle_ok,
        "reply": r_cold["content"].strip()[:60],
    }
    print(f"[PERF] prefill_32k_cold: {r_cold['prefill_tps']} tok/s ({r_cold['prompt_tokens']} tok in {r_cold['ttft_s']}s, needle={needle_ok})", flush=True)

    # Warm follow-up on the exact same 32K prefix
    msgs_warm = msgs_32k + [
        {"role": "assistant", "content": r_cold["content"]},
        {"role": "user", "content": "Now confirm the first 5 characters of that token only."},
    ]
    r_warm = post_chat_stream({
        "model": MODEL,
        "messages": msgs_warm,
        "temperature": 0.0,
        "max_tokens": 32,
        "reasoning_effort": "none",
    })
    res["prefill_32k_warm"] = {
        "prompt_tokens": r_warm["prompt_tokens"],
        "cached_tokens": r_warm["cached_tokens"],
        "ttft_s": r_warm["ttft_s"],
        "ok": "ORION" in r_warm["content"],
    }
    print(f"[PERF] prefill_32k_warm: ttft={r_warm['ttft_s']}s (cached={r_warm['cached_tokens']}/{r_warm['prompt_tokens']}, ok={res['prefill_32k_warm']['ok']})", flush=True)

    return res


def extract_boxed(text: str) -> str:
    idx = text.rfind("\\boxed{")
    if idx < 0:
        return text.strip()[-40:]
    i = idx + len("\\boxed{")
    depth = 1
    out = []
    while i < len(text) and depth > 0:
        ch = text[i]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                break
        out.append(ch)
        i += 1
    return "".join(out).strip()


def norm_math(s: str) -> str:
    s = s.strip().replace(" ", "")
    m = re.fullmatch(r"\\d?frac\{([^}]+)\}\{([^}]+)\}", s)
    if m:
        return f"{m.group(1)}/{m.group(2)}"
    return s


def run_intelligence_gate() -> dict:
    gate = {}

    # 1. Math & Logic (5 problems, exact answer checks, with reasoning_effort=low + thinking_budget=2048)
    math_cases = [
        ("m1", "What is 17 * 23 + 19 * 13? Put ONLY the final integer inside \\boxed{...}.", "638"),
        ("m2", "How many trailing zeros does 100! (100 factorial) have in base 10? Put ONLY the integer inside \\boxed{...}.", "24"),
        ("m3", "A fair 6-sided die is rolled twice. What is the probability that the sum is 9? Give the reduced fraction a/b inside \\boxed{...}.", "1/9"),
        ("m4", "Find the smallest positive integer n such that n ≡ 2 (mod 3), n ≡ 3 (mod 5), and n ≡ 2 (mod 7). Put ONLY the integer inside \\boxed{...}.", "23"),
        ("m5", "If f(x) = 3x^3 - 2x^2 + 5x - 7, what is f'(2)? Put ONLY the integer inside \\boxed{...}.", "33"),
    ]
    passed = 0
    math_details = {}
    for cid, q, exp in math_cases:
        r = post_chat({
            "model": MODEL,
            "messages": [{"role": "user", "content": q}],
            "temperature": 0.0,
            "max_tokens": 2560,
            "reasoning_effort": "low",
            "thinking_budget": 2048,
        })
        got_raw = extract_boxed(r["content"])
        got = norm_math(got_raw)
        ok = (got == exp) or (exp in got and len(got) <= len(exp) + 4)
        if ok:
            passed += 1
        math_details[cid] = {"ok": ok, "got": got, "raw": got_raw, "exp": exp}
    gate["math_logic"] = {"passed": passed, "total": len(math_cases), "details": math_details}
    print(f"[INTEL] math_logic: {passed}/{len(math_cases)} { {k: v['ok'] for k, v in math_details.items()} }", flush=True)

    # 2. Executable Python Code + real unittest execution
    r_code = post_chat({
        "model": MODEL,
        "messages": [{
            "role": "user",
            "content": (
                "Write a self-contained Python module defining `class IntervalMap` with:\n"
                "- `add(start: int, end: int)` (half-open [start, end), merges overlapping/adjacent intervals; ignores start >= end)\n"
                "- `remove(start: int, end: int)` (removes half-open [start, end) from stored intervals, splitting if needed)\n"
                "- `contains(point: int) -> bool`\n"
                "- `intervals() -> list[tuple[int, int]]` (sorted, disjoint, non-adjacent)\n"
                "Output ONLY valid Python code inside a single ```python ... ``` block."
            ),
        }],
        "temperature": 0.0,
        "max_tokens": 1024,
        "reasoning_effort": "none",
    })
    m = re.search(r"```python\s*(.*?)```", r_code["content"], re.S)
    code = m.group(1) if m else r_code["content"]
    test_harness = code + "\n" + '''
im = IntervalMap()
im.add(1, 5); im.add(5, 8); im.add(10, 15); im.add(3, 12)
assert im.intervals() == [(1, 15)], im.intervals()
im.remove(4, 6); im.remove(10, 12)
assert im.intervals() == [(1, 4), (6, 10), (12, 15)], im.intervals()
assert im.contains(1) and not im.contains(4) and im.contains(6) and not im.contains(10) and im.contains(14) and not im.contains(15)
im.remove(0, 20)
assert im.intervals() == [], im.intervals()
im.add(5, 5); im.add(7, 3)
assert im.intervals() == [], im.intervals()
print("INTERVAL_MAP_OK")
'''
    with tempfile.NamedTemporaryFile("w", suffix=".py", delete=False) as tf:
        tf.write(test_harness)
        tpath = tf.name
    try:
        proc = subprocess.run([sys.executable, tpath], capture_output=True, text=True, timeout=10)
        code_ok = proc.returncode == 0 and "INTERVAL_MAP_OK" in proc.stdout
        code_err = proc.stderr[-200:] if not code_ok else ""
    finally:
        os.unlink(tpath)
    gate["code_exec"] = {"ok": code_ok, "err": code_err}
    print(f"[INTEL] code_exec:  PASS={code_ok} {code_err}", flush=True)

    # 3. Strict Tool Calling
    r_tool = post_chat({
        "model": MODEL,
        "messages": [{"role": "user", "content": "Check the weather in Tokyo in celsius and also convert 250 USD to EUR."}],
        "tools": [
            {
                "type": "function",
                "function": {
                    "name": "get_weather",
                    "description": "Get weather for a city",
                    "parameters": {
                        "type": "object",
                        "properties": {
                            "city": {"type": "string"},
                            "unit": {"type": "string", "enum": ["celsius", "fahrenheit"]},
                        },
                        "required": ["city", "unit"],
                    },
                },
            },
            {
                "type": "function",
                "function": {
                    "name": "convert_currency",
                    "description": "Convert currency",
                    "parameters": {
                        "type": "object",
                        "properties": {
                            "amount": {"type": "number"},
                            "from_currency": {"type": "string"},
                            "to_currency": {"type": "string"},
                        },
                        "required": ["amount", "from_currency", "to_currency"],
                    },
                },
            },
        ],
        "temperature": 0.0,
        "max_tokens": 512,
        "reasoning_effort": "none",
    })
    tcs = r_tool["tool_calls"]
    names = {tc["function"]["name"]: json.loads(tc["function"]["arguments"]) for tc in tcs} if tcs else {}
    tool_ok = (
        "get_weather" in names
        and "convert_currency" in names
        and str(names["get_weather"].get("city", "")).lower() == "tokyo"
        and names["get_weather"].get("unit") == "celsius"
        and float(names["convert_currency"].get("amount", 0)) == 250
        and str(names["convert_currency"].get("from_currency", "")).upper() == "USD"
        and str(names["convert_currency"].get("to_currency", "")).upper() == "EUR"
    )
    gate["tool_calling"] = {"ok": tool_ok, "calls": names}
    print(f"[INTEL] tool_call:  PASS={tool_ok} calls={names}", flush=True)

    return gate


def main() -> None:
    perf_only = "--perf-only" in sys.argv
    print(f"=== BENCHMARK RUN: {LABEL} ({MODEL} @ {API_BASE}, perf_only={perf_only}) ===", flush=True)
    perf = run_perf()
    if perf_only:
        print(f"=== WARMUP PERF DONE ({LABEL}) ===", flush=True)
        return
    gate = run_intelligence_gate()
    all_pass = (
        perf["prefill_32k_cold"]["needle_ok"]
        and perf["prefill_32k_warm"]["ok"]
        and gate["math_logic"]["passed"] == gate["math_logic"]["total"]
        and gate["code_exec"]["ok"]
        and gate["tool_calling"]["ok"]
    )
    out = {"label": LABEL, "timestamp": time.strftime("%Y-%m-%dT%H:%M:%S"), "all_intel_pass": all_pass, "perf": perf, "intel": gate}
    out_dir = Path(os.environ.get("BENCH_OUT_DIR", "."))
    out_dir.mkdir(parents=True, exist_ok=True)
    out_path = out_dir / f"bench_{LABEL}.json"
    out_path.write_text(json.dumps(out, indent=2, ensure_ascii=False), encoding="utf-8")
    print(f"\n=== SUMMARY ({LABEL}): INTEL_GATE={'PASS' if all_pass else 'FAIL'} -> {out_path} ===", flush=True)


if __name__ == "__main__":
    main()
