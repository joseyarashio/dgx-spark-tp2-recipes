#!/usr/bin/env python3
"""Round 3 B1 smoke test for the Mia v1.4.5 engine (or p20) on 127.0.0.1:8888. Writes OUT/smoke.json + prints lines.
usage: b1_smoke.py OUT_DIR [--model current] [--skip-prefill]
Checks: /v1/models + /health, greedy short chat (token_sha), tool call x5 (strict JSON args), json_schema, one image,
Anthropic /v1/messages with thinking, integer reasoning_effort -> 400, xhigh -> 200, 4 concurrent streams,
cold prefill 8K/32K/50K/100K (unique nonce, max_tokens 1, server prefill_seconds)."""
import argparse, base64, concurrent.futures as cf, json, os, struct, sys, time, zlib, random
import urllib.request, urllib.error

B = "http://127.0.0.1:8888"
ap = argparse.ArgumentParser()
ap.add_argument("out"); ap.add_argument("--model", default="current"); ap.add_argument("--skip-prefill", action="store_true")
ap.add_argument("--sizes", default="8000,32000,50000,100000")
ap.add_argument("--prefill-only", action="store_true"); ap.add_argument("--reps", type=int, default=1)
A = ap.parse_args()
os.makedirs(A.out, exist_ok=True)
RES = {"model_arg": A.model, "start": time.strftime("%F %T")}


def req(path, body=None, timeout=900, method=None, headers=None):
    data = json.dumps(body).encode() if body is not None else None
    h = {"Content-Type": "application/json"}
    h.update(headers or {})
    r = urllib.request.Request(B + path, data=data, headers=h, method=method or ("POST" if data else "GET"))
    t0 = time.time()
    try:
        with urllib.request.urlopen(r, timeout=timeout) as resp:
            txt = resp.read().decode("utf-8", "replace")
            code = resp.status
    except urllib.error.HTTPError as e:
        txt = e.read().decode("utf-8", "replace"); code = e.code
    except Exception as e:  # noqa
        return 0, {"error": repr(e)}, time.time() - t0
    try:
        j = json.loads(txt)
    except Exception:
        j = {"raw": txt[:2000]}
    return code, j, time.time() - t0


def chat(msgs, **kw):
    body = {"model": A.model, "messages": msgs, "max_tokens": kw.pop("max_tokens", 256), "temperature": kw.pop("temperature", 0.0), "seed": 42}
    body.update(kw)
    return req("/v1/chat/completions", body)


def log(k, v):
    RES[k] = v
    print(f"[{k}] {json.dumps(v, ensure_ascii=False)[:600]}", flush=True)
    json.dump(RES, open(os.path.join(A.out, "smoke.json"), "w"), indent=1, ensure_ascii=False)


if not A.prefill_only:
    c, j, _ = req("/v1/models"); log("models", {"code": c, "ids": [m.get("id") for m in j.get("data", [])]})
    c, j, _ = req("/health"); log("health", {"code": c, "model": j.get("model"), "model_ids": j.get("model_ids"), "live": j.get("live"), "max_batch_size": j.get("max_batch_size")})

    # 2. greedy short chat
    c, j, dt = chat([{"role": "user", "content": "What is 17 * 23? Reply with the number only."}], max_tokens=32, reasoning_effort="none")
    tf = j.get("tensorfold") or {}
    msg = (j.get("choices") or [{}])[0].get("message", {})
    log("greedy_short", {"code": c, "content": (msg.get("content") or "")[:80], "token_sha": tf.get("token_sha"), "ok": c == 200 and "391" in (msg.get("content") or "") and bool(tf.get("token_sha")), "tf_keys": sorted(tf.keys()), "speculative": j.get("speculative"), "s": round(dt, 2)})
    c2, j2, _ = chat([{"role": "user", "content": "What is 17 * 23? Reply with the number only."}], max_tokens=32, reasoning_effort="none")
    log("greedy_repeat_same_sha", (j2.get("tensorfold") or {}).get("token_sha") == tf.get("token_sha"))
    # greedy prose decode speed (long-ish)
    c, j, dt = chat([{"role": "user", "content": "Write a 400-word essay about the history of the printing press."}], max_tokens=512, reasoning_effort="none")
    tf = j.get("tensorfold") or {}
    log("greedy_prose_512", {"code": c, "tokens": (j.get("usage") or {}).get("completion_tokens"), "tps": tf.get("tokens_per_second"), "wall_s": round(dt, 2), "sha": tf.get("token_sha")})

    # 3. tool call x5
    TOOLS = [{"type": "function", "function": {"name": "get_weather", "description": "Get current weather for a city", "parameters": {"type": "object", "properties": {"city": {"type": "string"}, "unit": {"type": "string", "enum": ["celsius", "fahrenheit"]}}, "required": ["city", "unit"]}}},
             {"type": "function", "function": {"name": "convert_currency", "description": "Convert money", "parameters": {"type": "object", "properties": {"amount": {"type": "number"}, "from_currency": {"type": "string"}, "to_currency": {"type": "string"}}, "required": ["amount", "from_currency", "to_currency"]}}}]
    PROMPTS = ["What's the weather in Tokyo in celsius?", "Convert 250 USD to EUR.", "Weather in Paris, fahrenheit please.", "How much is 99.5 GBP in JPY?", "Is it raining in Berlin? Use celsius."]
    tool_rows = []
    for i, p in enumerate(PROMPTS):
        c, j, dt = chat([{"role": "user", "content": p}], tools=TOOLS, tool_choice="auto", max_tokens=512, reasoning_effort="none")
        m = (j.get("choices") or [{}])[0].get("message", {})
        calls = m.get("tool_calls") or []
        ok = c == 200 and len(calls) >= 1
        parsed = []
        for tc in calls:
            try:
                a = json.loads(tc["function"]["arguments"]); parsed.append({tc["function"]["name"]: a})
                req_keys = [t["function"]["parameters"]["required"] for t in TOOLS if t["function"]["name"] == tc["function"]["name"]][0]
                ok = ok and all(k in a for k in req_keys)
            except Exception as e:
                ok = False; parsed.append({"bad": str(tc)[:200], "err": repr(e)})
        tool_rows.append({"i": i, "code": c, "ok": ok, "calls": parsed, "finish": (j.get("choices") or [{}])[0].get("finish_reason"), "content_leak": (m.get("content") or "")[:120]})
    log("tool_calls", {"pass": sum(r["ok"] for r in tool_rows), "of": len(tool_rows), "rows": tool_rows})

    # 4. json_schema
    schema = {"type": "object", "properties": {"name": {"type": "string"}, "age": {"type": "integer"}, "tags": {"type": "array", "items": {"type": "string"}}}, "required": ["name", "age", "tags"], "additionalProperties": False}
    c, j, dt = chat([{"role": "user", "content": "Invent a person. Respond as JSON."}], max_tokens=256, reasoning_effort="none",
                    response_format={"type": "json_schema", "json_schema": {"name": "person", "strict": True, "schema": schema}})
    txt = ((j.get("choices") or [{}])[0].get("message") or {}).get("content") or ""
    try:
        o = json.loads(txt); okj = isinstance(o.get("name"), str) and isinstance(o.get("age"), int) and isinstance(o.get("tags"), list) and set(o) <= {"name", "age", "tags"}
    except Exception:
        okj = False
    log("json_schema", {"code": c, "ok": okj, "content": txt[:300]})


    # 5. image (quadrant PNG, top-left red)
    def png(w=256, h=256):
        raw = bytearray()
        for y in range(h):
            raw.append(0)
            for x in range(w):
                raw.extend((220, 30, 30) if (x < w // 2 and y < h // 2) else (30, 200, 30) if y < h // 2 else (30, 60, 220) if x < w // 2 else (230, 210, 30))
        ck = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
        return base64.b64encode(b"\x89PNG\r\n\x1a\n" + ck(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + ck(b"IDAT", zlib.compress(bytes(raw))) + ck(b"IEND", b"")).decode()


    c, j, dt = chat([{"role": "user", "content": [{"type": "text", "text": "This image has four colored quadrants. What color is the top-left quadrant? One word."},
                                                   {"type": "image_url", "image_url": {"url": "data:image/png;base64," + png()}}]}], max_tokens=64, reasoning_effort="none")
    txt = ((j.get("choices") or [{}])[0].get("message") or {}).get("content") or json.dumps(j)[:300]
    log("vision", {"code": c, "ok": c == 200 and "red" in txt.lower(), "content": txt[:200], "s": round(dt, 2)})

    # 6. Anthropic messages with thinking
    c, j, dt = req("/v1/messages", {"model": A.model, "max_tokens": 1024, "thinking": {"type": "enabled", "budget_tokens": 512},
                                    "messages": [{"role": "user", "content": "Is 221 prime? Answer yes or no with one reason."}]}, headers={"anthropic-version": "2023-06-01"})
    types = [b.get("type") for b in j.get("content", [])] if isinstance(j.get("content"), list) else []
    text = " ".join(b.get("text", "") for b in j.get("content", []) if isinstance(b, dict) and b.get("type") == "text") if types else ""
    log("anthropic_thinking", {"code": c, "block_types": types, "ok": c == 200 and "thinking" in types and "text" in types, "text": text[:200], "stop": j.get("stop_reason")})

    # 7. reasoning_effort int -> 400; xhigh -> 200
    c, j, _ = chat([{"role": "user", "content": "hi"}], max_tokens=8, reasoning_effort=3)
    log("effort_int_400", {"code": c, "ok": c == 400, "err": json.dumps(j)[:200]})
    c, j, _ = chat([{"role": "user", "content": "Say ok."}], max_tokens=64, reasoning_effort="xhigh")
    log("effort_xhigh_200", {"code": c, "ok": c == 200})


    # 8. 4 concurrent streams
    def stream(i):
        body = {"model": A.model, "messages": [{"role": "user", "content": f"Count from 1 to 60 in words, item {i}."}], "max_tokens": 256, "temperature": 0.3, "seed": 100 + i, "stream": True, "reasoning_effort": "none"}
        r = urllib.request.Request(B + "/v1/chat/completions", data=json.dumps(body).encode(), headers={"Content-Type": "application/json"})
        t0 = time.time(); first = None; n = 0; fin = None
        try:
            with urllib.request.urlopen(r, timeout=600) as resp:
                for raw in resp:
                    l = raw.decode("utf-8", "replace").strip()
                    if not l.startswith("data: ") or l[6:] == "[DONE]":
                        continue
                    ch = json.loads(l[6:])
                    for cc in ch.get("choices") or []:
                        if (cc.get("delta") or {}).get("content"):
                            n += 1; first = first or time.time() - t0
                        fin = cc.get("finish_reason") or fin
            return {"i": i, "ok": n > 0 and fin is not None, "chunks": n, "ttft": round(first or -1, 3), "wall": round(time.time() - t0, 2), "finish": fin}
        except Exception as e:
            return {"i": i, "ok": False, "err": repr(e)}


    with cf.ThreadPoolExecutor(4) as ex:
        rows = list(ex.map(stream, range(4)))
    log("concurrent4", {"ok": all(r["ok"] for r in rows), "rows": rows})

# 9. cold prefill
if not A.skip_prefill:
    words = "alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo lima mike november oscar papa quebec romeo sierra tango uniform victor whiskey xray yankee zulu".split()
    pf = []
    for n in [int(x) for x in A.sizes.split(",") for _ in range(A.reps)]:
        nonce = f"{time.time_ns()}-{random.random()}"
        rr = random.Random(nonce)
        body_txt = f"[nonce {nonce}]\n" + " ".join(rr.choice(words) + str(rr.randint(0, 999)) for _ in range(int(n / 2.4)))
        c, j, dt = chat([{"role": "user", "content": body_txt + "\nReply with OK."}], max_tokens=1, reasoning_effort="none")
        tf = j.get("tensorfold") or {}; u = j.get("usage") or {}
        pt = u.get("prompt_tokens"); ps = tf.get("prefill_seconds")
        row = {"target": n, "code": c, "prompt_tokens": pt, "cached": (u.get("prompt_tokens_details") or {}).get("cached_tokens"), "prefill_seconds": ps,
               "tok_s": round(pt / ps, 1) if pt and ps else None, "wall_s": round(dt, 2), "wall_tok_s": round(pt / dt, 1) if pt else None}
        pf.append(row); print("[prefill]", row, flush=True)
        time.sleep(3)
    log("prefill_cold", pf)

RES["end"] = time.strftime("%F %T")
json.dump(RES, open(os.path.join(A.out, "smoke.json"), "w"), indent=1, ensure_ascii=False)
print("SMOKE DONE")
