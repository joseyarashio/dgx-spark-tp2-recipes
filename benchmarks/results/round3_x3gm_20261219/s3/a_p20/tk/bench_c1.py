#!/usr/bin/env python3
"""Comprehensive single-stream (C=1) chat benchmark for DeepSeek-V4.1-Flash-1214.

Measures:
  1. T=1.0 realistic Russian/English chat prose (thinking=high, 3 prompts, 768 max_tokens)
  2. T=0.7 realistic code generation (thinking=medium, 2 prompts, 768 max_tokens)
  3. T=0.0 greedy prose/reasoning (thinking=none, 2 prompts, 512 max_tokens) — low-variance kernel probe
  4. T=0.0 OpenAI `prediction` copy-editing workload (refactoring Python class)
  5. 16K context cold prefill + needle recall + warm multi-turn prefix cache reuse
"""
import argparse
import json
import statistics
import time
import urllib.request

PROSE_T1_PROMPTS = [
    "Подробно и живо объясни, почему в распределительных электросетях используют трёхфазный переменный ток, а не постоянный, приведи исторический контекст войны токов и объясни, где сегодня наоборот побеждает HVDC.",
    "Write a thoughtful, well-structured technical essay on why lock-free data structures are harder to get right than mutex-based ones, covering ABA, memory reclamation (hazard pointers vs epoch-based), and cache-line bouncing.",
    "Разбери детально архитектуру современных NVMe SSD: как работают FTL, wear leveling, SLC-кэш, TRIM и почему случайная запись на заполненном диске проседает в разы.",
]

CODE_T07_PROMPTS = [
    "Напиши на Rust потокобезопасный LRU-кэш с TTL, поддержкой фонового cleanup, generic ключами/значениями и полными unit-тестами. Выведи готовый код с краткими комментариями.",
    "Write a clean, production-grade Python asyncio HTTP connection pool with per-host concurrency limits, exponential backoff retries with jitter, circuit breaker state machine, and pytest unit tests.",
]

GREEDY_T0_PROMPTS = [
    "Explain in detail how B+ trees differ from LSM trees for write-heavy vs read-heavy database workloads, including compaction strategies, bloom filters, write amplification, and range scan performance.",
    "Объясни подробно, как работает протокол TCP: handshake, sliding window, congestion control (CUBIC и BBR), fast retransmit, SACK и почему возникает bufferbloat.",
]

PREDICTION_ORIGINAL = '''import asyncio
import time
from dataclasses import dataclass, field
from typing import Dict, Optional, Tuple


@dataclass
class TokenBucket:
    rate: float
    capacity: float
    tokens: float = field(init=False)
    updated_at: float = field(init=False)

    def __post_init__(self) -> None:
        self.tokens = self.capacity
        self.updated_at = time.monotonic()

    def refill(self, now: float) -> None:
        elapsed = max(0.0, now - self.updated_at)
        self.tokens = min(self.capacity, self.tokens + elapsed * self.rate)
        self.updated_at = now

    def try_consume(self, amount: float = 1.0) -> Tuple[bool, float]:
        now = time.monotonic()
        self.refill(now)
        if self.tokens >= amount:
            self.tokens -= amount
            return True, 0.0
        deficit = amount - self.tokens
        return False, deficit / self.rate if self.rate > 0 else float("inf")


class RateLimiterRegistry:
    def __init__(self, default_rate: float = 10.0, default_capacity: float = 20.0) -> None:
        self._default_rate = default_rate
        self._default_capacity = default_capacity
        self._buckets: Dict[str, TokenBucket] = {}
        self._lock = asyncio.Lock()

    async def allow(self, key: str, cost: float = 1.0) -> Tuple[bool, float]:
        async with self._lock:
            bucket = self._buckets.get(key)
            if bucket is None:
                bucket = TokenBucket(self._default_rate, self._default_capacity)
                self._buckets[key] = bucket
            return bucket.try_consume(cost)

    async def reset(self, key: str) -> None:
        async with self._lock:
            self._buckets.pop(key, None)

    async def snapshot(self) -> Dict[str, float]:
        async with self._lock:
            now = time.monotonic()
            out: Dict[str, float] = {}
            for k, b in self._buckets.items():
                b.refill(now)
                out[k] = round(b.tokens, 3)
            return out
'''


def stream_chat(base_url: str, model: str, payload: dict) -> dict:
    payload = dict(payload)
    payload["model"] = model
    payload["stream"] = True
    payload["stream_options"] = {"include_usage": True}
    req = urllib.request.Request(
        base_url.rstrip("/") + "/v1/chat/completions",
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json"},
    )
    t0 = time.perf_counter()
    ttft = None
    content_parts = []
    reasoning_parts = []
    usage = {}
    with urllib.request.urlopen(req, timeout=300) as resp:
        for raw in resp:
            line = raw.decode("utf-8", "replace").strip()
            if not line.startswith("data: "):
                continue
            body = line[6:]
            if body == "[DONE]":
                break
            obj = json.loads(body)
            if obj.get("usage"):
                usage = obj["usage"]
            choices = obj.get("choices") or []
            if choices:
                delta = choices[0].get("delta") or {}
                rc = delta.get("reasoning_content")
                cc = delta.get("content")
                if (rc or cc) and ttft is None:
                    ttft = time.perf_counter() - t0
                if rc:
                    reasoning_parts.append(rc)
                if cc:
                    content_parts.append(cc)
    total = time.perf_counter() - t0
    if ttft is None:
        ttft = total
    gen_s = max(total - ttft, 1e-6)
    ctok = usage.get("completion_tokens", 0)
    ptok = usage.get("prompt_tokens", 0)
    ptd = usage.get("prompt_tokens_details") or {}
    cached = ptd.get("cached_tokens", 0)
    decode_tps = (max(ctok - 1, 0) / gen_s) if ctok > 1 else (ctok / max(total, 1e-6))
    e2e_tps = ctok / max(total, 1e-6)
    return {
        "prompt_tokens": ptok,
        "cached_tokens": cached,
        "completion_tokens": ctok,
        "ttft_s": round(ttft, 4),
        "total_s": round(total, 4),
        "decode_tok_s": round(decode_tps, 2),
        "e2e_tok_s": round(e2e_tps, 2),
        "content": "".join(content_parts),
        "reasoning_len": sum(len(x) for x in reasoning_parts),
    }


def make_haystack(target_chars: int, needle: str) -> str:
    para = (
        "Distributed systems telemetry log: node cluster health check nominal, "
        "storage replication latency within nominal bounds across shards, "
        "scheduler queue depth balanced, network RDMA counters clean. "
    )
    half = target_chars // 2
    n_half = max(1, half // len(para))
    left = "".join(f"[seg-{i:04d}] {para}\n" for i in range(n_half))
    right = "".join(f"[seg-{i+n_half:04d}] {para}\n" for i in range(n_half))
    return left + f"\nIMPORTANT SECRET CODE: The vault access code is {needle}.\n\n" + right


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--base-url", default="http://127.0.0.1:8888", help="OpenAI-compatible server base URL")
    ap.add_argument("--model", default="DeepSeek-V4.1-Flash-1214-TF", help="Served model ID")
    ap.add_argument("--label", default="run", help="Benchmark run label")
    ap.add_argument("--out", default="bench_c1.json", help="Output JSON report path")
    ap.add_argument("--quick", action="store_true", help="Fewer tokens/prompts for fast screening")
    args = ap.parse_args()

    stream_chat(args.base_url, args.model, {
        "messages": [{"role": "user", "content": "Reply with OK."}],
        "temperature": 0.0,
        "max_tokens": 16,
        "reasoning_effort": "none",
    })

    res = {"label": args.label, "ts": time.time(), "suites": {}}

    t1_max = 512 if args.quick else 768
    t1_prompts = PROSE_T1_PROMPTS[:2] if args.quick else PROSE_T1_PROMPTS
    t1_runs = []
    for i, p in enumerate(t1_prompts):
        r = stream_chat(args.base_url, args.model, {
            "messages": [{"role": "user", "content": p}],
            "temperature": 1.0,
            "top_p": 0.95,
            "seed": 1000 + i,
            "max_tokens": t1_max,
            "reasoning_effort": "high",
        })
        t1_runs.append({k: v for k, v in r.items() if k != "content"})
    res["suites"]["prose_t1_think"] = {
        "decode_tok_s": round(statistics.mean(x["decode_tok_s"] for x in t1_runs), 2),
        "e2e_tok_s": round(statistics.mean(x["e2e_tok_s"] for x in t1_runs), 2),
        "ttft_s": round(statistics.mean(x["ttft_s"] for x in t1_runs), 3),
        "runs": t1_runs,
    }

    c_max = 512 if args.quick else 768
    code_runs = []
    for i, p in enumerate(CODE_T07_PROMPTS):
        r = stream_chat(args.base_url, args.model, {
            "messages": [{"role": "user", "content": p}],
            "temperature": 0.7,
            "top_p": 0.95,
            "seed": 2000 + i,
            "max_tokens": c_max,
            "reasoning_effort": "medium",
        })
        code_runs.append({k: v for k, v in r.items() if k != "content"})
    res["suites"]["code_t07_think"] = {
        "decode_tok_s": round(statistics.mean(x["decode_tok_s"] for x in code_runs), 2),
        "e2e_tok_s": round(statistics.mean(x["e2e_tok_s"] for x in code_runs), 2),
        "ttft_s": round(statistics.mean(x["ttft_s"] for x in code_runs), 3),
        "runs": code_runs,
    }

    g_max = 384 if args.quick else 512
    g_runs = []
    for p in GREEDY_T0_PROMPTS:
        r = stream_chat(args.base_url, args.model, {
            "messages": [{"role": "user", "content": p}],
            "temperature": 0.0,
            "max_tokens": g_max,
            "reasoning_effort": "none",
        })
        g_runs.append({k: v for k, v in r.items() if k != "content"})
    res["suites"]["greedy_t0_plain"] = {
        "decode_tok_s": round(statistics.mean(x["decode_tok_s"] for x in g_runs), 2),
        "e2e_tok_s": round(statistics.mean(x["e2e_tok_s"] for x in g_runs), 2),
        "ttft_s": round(statistics.mean(x["ttft_s"] for x in g_runs), 3),
        "runs": g_runs,
    }

    pred_r = stream_chat(args.base_url, args.model, {
        "messages": [
            {"role": "user", "content": "Update RateLimiterRegistry to add an `evict_idle(max_idle_s: float) -> int` method that removes buckets whose `updated_at` is older than `max_idle_s`, keeping the rest of the file identical. Output only the complete updated Python code.\n\n```python\n" + PREDICTION_ORIGINAL + "\n```"}
        ],
        "prediction": {"type": "content", "content": PREDICTION_ORIGINAL},
        "temperature": 0.0,
        "max_tokens": 700,
        "reasoning_effort": "none",
    })
    res["suites"]["prediction_copy"] = {
        "decode_tok_s": pred_r["decode_tok_s"],
        "e2e_tok_s": pred_r["e2e_tok_s"],
        "ttft_s": pred_r["ttft_s"],
        "completion_tokens": pred_r["completion_tokens"],
        "has_evict_idle": "evict_idle" in pred_r["content"],
    }

    needle = "SILVER-COMPASS-8842"
    hay = make_haystack(60000, needle)
    sys_msg = {"role": "system", "content": "You are a precise assistant. Answer concisely.\n\n" + hay}
    t0_r = stream_chat(args.base_url, args.model, {
        "messages": [sys_msg, {"role": "user", "content": "What is the exact vault access code? Reply with just the code."}],
        "temperature": 0.0,
        "max_tokens": 64,
        "reasoning_effort": "none",
    })
    t1_r = stream_chat(args.base_url, args.model, {
        "messages": [
            sys_msg,
            {"role": "user", "content": "What is the exact vault access code? Reply with just the code."},
            {"role": "assistant", "content": t0_r["content"]},
            {"role": "user", "content": "Now reverse the digits of that code and explain in 120 words why telemetry logs are useful."},
        ],
        "temperature": 0.7,
        "seed": 3001,
        "max_tokens": 256,
        "reasoning_effort": "none",
    })
    cold_prefill_tps = round(t0_r["prompt_tokens"] / max(t0_r["ttft_s"], 1e-6), 1)
    res["suites"]["ctx16k_needle_reuse"] = {
        "prompt_tokens": t0_r["prompt_tokens"],
        "cold_ttft_s": t0_r["ttft_s"],
        "cold_prefill_tok_s": cold_prefill_tps,
        "needle_ok": needle in t0_r["content"],
        "needle_reply": t0_r["content"].strip()[:80],
        "warm_prompt_tokens": t1_r["prompt_tokens"],
        "warm_cached_tokens": t1_r["cached_tokens"],
        "warm_cache_pct": round(100.0 * t1_r["cached_tokens"] / max(t1_r["prompt_tokens"], 1), 1),
        "warm_ttft_s": t1_r["ttft_s"],
        "warm_decode_tok_s": t1_r["decode_tok_s"],
        "reverse_ok": "2488" in t1_r["content"],
    }

    with open(args.out, "w", encoding="utf-8") as f:
        json.dump(res, f, indent=2, ensure_ascii=False)

    print(f"=== C=1 Benchmark: {args.label} ===")
    print(f"  prose_t1_think (T=1.0, think=high):  {res['suites']['prose_t1_think']['decode_tok_s']:6.2f} tok/s  (ttft {res['suites']['prose_t1_think']['ttft_s']:.3f}s)")
    print(f"  code_t07_think (T=0.7, think=med):   {res['suites']['code_t07_think']['decode_tok_s']:6.2f} tok/s  (ttft {res['suites']['code_t07_think']['ttft_s']:.3f}s)")
    print(f"  greedy_t0_plain (T=0.0, think=none): {res['suites']['greedy_t0_plain']['decode_tok_s']:6.2f} tok/s  (ttft {res['suites']['greedy_t0_plain']['ttft_s']:.3f}s)")
    print(f"  prediction_copy (T=0.0, copy-draft): {res['suites']['prediction_copy']['decode_tok_s']:6.2f} tok/s  (evict_ok={res['suites']['prediction_copy']['has_evict_idle']})")
    c16 = res["suites"]["ctx16k_needle_reuse"]
    print(f"  ctx16k cold prefill: {c16['cold_prefill_tok_s']:7.1f} tok/s ({c16['prompt_tokens']} tok in {c16['cold_ttft_s']:.2f}s, needle={c16['needle_ok']})")
    print(f"  ctx16k warm reuse:   {c16['warm_cache_pct']:5.1f}% cached, ttft {c16['warm_ttft_s']:.3f}s, decode {c16['warm_decode_tok_s']:.2f} tok/s, rev={c16['reverse_ok']}")


if __name__ == "__main__":
    main()
