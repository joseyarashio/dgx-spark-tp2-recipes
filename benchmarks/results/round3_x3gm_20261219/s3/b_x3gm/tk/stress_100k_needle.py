#!/usr/bin/env python3
import json
import sys
import time
import urllib.request

URL = sys.argv[1] if len(sys.argv) > 1 else "http://127.0.0.1:8888"
MODEL = "DeepSeek-V4.1-Flash-1214-TF"


def post_chat_stream(payload):
    body = json.dumps({**payload, "stream": True, "stream_options": {"include_usage": True}}).encode()
    req = urllib.request.Request(
        f"{URL}/v1/chat/completions",
        data=body,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    t0 = time.perf_counter()
    first_tok_t = None
    chunks = []
    usage = {}
    with urllib.request.urlopen(req, timeout=300) as resp:
        for raw in resp:
            line = raw.decode("utf-8", errors="replace").strip()
            if not line.startswith("data:"):
                continue
            data = line[5:].strip()
            if data == "[DONE]":
                break
            obj = json.loads(data)
            if obj.get("usage"):
                usage = obj["usage"]
            choices = obj.get("choices") or []
            if choices:
                delta = choices[0].get("delta") or {}
                txt = delta.get("content") or delta.get("reasoning_content") or ""
                if txt and first_tok_t is None:
                    first_tok_t = time.perf_counter()
                if delta.get("content"):
                    chunks.append(delta["content"])
    t1 = time.perf_counter()
    ttft = (first_tok_t - t0) if first_tok_t is not None else (t1 - t0)
    ptok = usage.get("prompt_tokens", 0)
    ctok = (usage.get("prompt_tokens_details") or {}).get("cached_tokens", 0)
    return {
        "content": "".join(chunks),
        "prompt_tokens": ptok,
        "cached_tokens": ctok,
        "ttft_s": round(ttft, 3),
        "elapsed_s": round(t1 - t0, 3),
        "prefill_tps": round(ptok / ttft, 1) if ttft > 0 else 0.0,
    }


def main():
    nonce = f"stress100k-{int(time.time())}"
    n1 = "ALPHA-3141-CYGNUS"
    n2 = "BETA-2718-LYRA"
    n3 = "GAMMA-1618-VEGA"
    unit = (
        f"[{nonce}] Distributed inference telemetry record: node=spark-gb10 rail=cx7-rocev2 "
        "kv_pool=fp8_mla attention_heads=64 head_dim=128 moe_routed=8 moe_shared=1 "
        "quant=exl3_mul1_290bpw block_size=16 ring_depth=64 latency_us=142.8 throughput_gbps=198.4.\n"
    )
    # 1040 records ~= 100,500 tokens! Place 3 needles at 10%, 50%, 90% depth.
    p1 = "".join(f"rec_{i:04d} " + unit for i in range(0, 104))
    p2 = "".join(f"rec_{i:04d} " + unit for i in range(104, 520))
    p3 = "".join(f"rec_{i:04d} " + unit for i in range(520, 936))
    p4 = "".join(f"rec_{i:04d} " + unit for i in range(936, 1040))
    doc = (
        p1 + f"\nNEEDLE_EARLY: {n1}\n"
        + p2 + f"\nNEEDLE_MID: {n2}\n"
        + p3 + f"\nNEEDLE_LATE: {n3}\n"
        + p4
    )
    msgs = [{
        "role": "user",
        "content": doc + "\nExtract NEEDLE_EARLY, NEEDLE_MID, and NEEDLE_LATE verbatim, separated by commas. Output ONLY the three tokens.",
    }]
    r_cold = post_chat_stream({
        "model": MODEL,
        "messages": msgs,
        "temperature": 0.0,
        "max_tokens": 64,
        "reasoning_effort": "none",
    })
    ok1 = n1 in r_cold["content"]
    ok2 = n2 in r_cold["content"]
    ok3 = n3 in r_cold["content"]
    all_ok = ok1 and ok2 and ok3
    print(
        f"[100K COLD] {r_cold['prefill_tps']} tok/s ({r_cold['prompt_tokens']} tok in {r_cold['ttft_s']}s) "
        f"needles=({ok1},{ok2},{ok3}) ALL_OK={all_ok} reply={r_cold['content'].strip()!r}",
        flush=True,
    )

    msgs2 = msgs + [
        {"role": "assistant", "content": r_cold["content"]},
        {"role": "user", "content": "Reply with ONLY the middle needle (NEEDLE_MID)."},
    ]
    r_warm = post_chat_stream({
        "model": MODEL,
        "messages": msgs2,
        "temperature": 0.0,
        "max_tokens": 32,
        "reasoning_effort": "none",
    })
    warm_ok = n2 in r_warm["content"]
    print(
        f"[100K WARM] ttft={r_warm['ttft_s']}s cached={r_warm['cached_tokens']}/{r_warm['prompt_tokens']} "
        f"warm_ok={warm_ok} reply={r_warm['content'].strip()!r}",
        flush=True,
    )
    sys.exit(0 if (all_ok and warm_ok) else 1)


if __name__ == "__main__":
    main()
