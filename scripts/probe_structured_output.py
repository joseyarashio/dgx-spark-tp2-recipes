#!/usr/bin/env python3
"""Structured-output (response_format) end-to-end probe through the 8889 proxy.

Checks the gap nuk3s left on bertholomus/TensorFold #48 (closed 2026-12-04): whether an added token such as
<think>/</think> can land inside a json_object reply, and whether every reply is one valid JSON object.
Read-only for the engine: plain chat requests at background priority.
"""
import json, sys, time, itertools, concurrent.futures as cf, urllib.request

URL = "http://127.0.0.1:8889/v1/chat/completions"
MARKERS = ("<think>", "</think>", "｜DSML｜", "<dsml:", "</dsml:", "<｜end▁of▁sentence｜>", "<｜place▁holder")

PROMPTS = {
    "tag_literal": "Return a JSON object with key \"raw\" whose value is exactly the literal text <think>hello</think> "
                   "and key \"note\" explaining in one sentence what those tags are.",
    "reasoning_echo": "Think step by step about 17*23, then return a JSON object {\"steps\": [...], \"answer\": <int>} "
                      "where steps quotes your reasoning verbatim, including any reasoning tags you used.",
    "tool_markup": "Return a JSON object with key \"example\" holding an example of a DeepSeek DSML tool call block "
                   "(the raw markup the model would emit to call get_weather for Paris) and key \"lang\": \"dsml\".",
    "plain": "Return a JSON object describing Taipei with keys name, country, population (integer), landmarks (array of 3).",
}


def call(body, timeout=600):
    req = urllib.request.Request(URL, data=json.dumps(body).encode(), headers={"content-type": "application/json", "x-priority": "low"})
    t0 = time.time()
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, json.loads(r.read()), time.time() - t0
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"{}"), time.time() - t0


def run(case):
    name, temp, think, kind = case
    rf = {"type": "json_object"} if kind == "json_object" else {
        "type": "json_schema",
        "json_schema": {"name": "probe", "strict": True, "schema": {
            "type": "object", "additionalProperties": False, "required": ["raw", "note"],
            "properties": {"raw": {"type": "string"}, "note": {"type": "string"}}}}}
    body = {"model": "current", "messages": [{"role": "user", "content": PROMPTS[name]}], "temperature": temp,
            "max_tokens": 4096 if think else 1024, "response_format": rf,
            "chat_template_kwargs": {"enable_thinking": think}}
    if not think:
        body["reasoning_effort"] = "none"
    st, js, wall = call(body)
    rec = {"prompt": name, "temperature": temp, "thinking": think, "kind": kind, "status": st, "wall_s": round(wall, 2)}
    if st != 200:
        rec["error"] = json.dumps(js)[:300]
        return rec
    ch = js["choices"][0]
    content = ch["message"].get("content") or ""
    reasoning = ch["message"].get("reasoning_content") or ""
    rec.update(finish=ch.get("finish_reason"), content_chars=len(content), reasoning_chars=len(reasoning),
               completion_tokens=js.get("usage", {}).get("completion_tokens"))
    try:
        obj = json.loads(content)
        rec["valid_json"] = isinstance(obj, dict)
        strings = []
        def walk(v):
            if isinstance(v, str): strings.append(v)
            elif isinstance(v, dict): [walk(x) for x in v.values()] ; [strings.append(k) for k in v]
            elif isinstance(v, list): [walk(x) for x in v]
        walk(obj)
        rec["markers_in_json_strings"] = sorted({m for s in strings for m in MARKERS if m in s})
    except Exception as e:
        rec["valid_json"] = False
        rec["parse_error"] = str(e)[:120]
    rec["markers_in_raw_content"] = sorted({m for m in MARKERS if m in content})
    rec["content_head"] = content[:240]
    return rec


def main(out):
    cases = [(p, t, th, "json_object") for p, t, th in itertools.product(PROMPTS, (0.0, 0.3), (False, True))]
    cases += [("tag_literal", t, th, "json_schema") for t, th in itertools.product((0.0, 0.3), (False, True))]
    refuse = {"model": "current", "messages": [{"role": "user", "content": "x"}], "max_tokens": 16, "reasoning_effort": "none",
              "response_format": {"type": "json_schema", "json_schema": {"name": "u", "schema": {"type": "object", "properties": {"a": {"type": "array", "uniqueItems": True}}}}}}
    results = []
    with cf.ThreadPoolExecutor(max_workers=4) as ex:
        for rec in ex.map(run, cases):
            results.append(rec)
            print(json.dumps({k: rec.get(k) for k in ("prompt", "kind", "temperature", "thinking", "status", "finish", "valid_json", "markers_in_json_strings", "markers_in_raw_content", "wall_s")}, ensure_ascii=False), flush=True)
    st, js, _ = call(refuse, timeout=60)
    unsupported = {"status": st, "body": json.dumps(js, ensure_ascii=False)[:300]}
    print("uniqueItems:", unsupported, flush=True)
    summary = {
        "n": len(results),
        "http_200": sum(r["status"] == 200 for r in results),
        "valid_json": sum(bool(r.get("valid_json")) for r in results),
        "finish_stop": sum(r.get("finish") == "stop" for r in results),
        "with_markers_in_json_strings": sum(bool(r.get("markers_in_json_strings")) for r in results),
        "unsupported_keyword": unsupported,
    }
    json.dump({"ts": time.strftime("%Y-%m-%dT%H:%M:%S%z"), "summary": summary, "results": results}, open(out, "w"), ensure_ascii=False, indent=1)
    print("SUMMARY", json.dumps(summary, ensure_ascii=False))


if __name__ == "__main__":
    main(sys.argv[1])
