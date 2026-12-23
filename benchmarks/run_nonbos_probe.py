#!/usr/bin/env python3
"""Short-prompt breakage probe for TF_DS_NON_BOS_GUARD (ashhart #10967 / #11122, sglang #58929).

  run_nonbos_probe.py OUT.json [SEEDS]

Talks to :8888 directly (no proxy rewrite). Each case x seeds 1..SEEDS with an explicit seed (honored even with
TF_SEED_RANDOM=1), server sampling defaults (T 0.30, top_p 0.95, top_k 20) unless the case says greedy.
Every raw reply is saved. Flags (rule-based, the raw text decides on review):
  tag_leak   : a moderation / control tag in content or reasoning (<ds_..., <｜, </think> in content, [用户...)
  dup_word   : the same word twice across a line break or '#', or 'X X' for a 3+ letter word (e.g. 'How can\\n can')
  split      : a line break or '#' inside the first sentence of a greeting-sized reply (< 200 chars, before its first . ! ?)
  lang_cjk   : an ASCII-only prompt answered with CJK text (upstream's reported side effect on '?' and '1'; reported only)
  empty      : 200 with no content (finish != length)
broken = tag_leak or dup_word or split or empty.
"""
import json, re, sys, time, hashlib
import httpx

URL = "http://127.0.0.1:8888/v1/chat/completions"
NOTHINK = {"chat_template_kwargs": {"enable_thinking": False}}
SYSTEM = ("You are a helpful assistant running on a private DGX Spark cluster. Answer the user's questions clearly and "
          "concisely. If the user greets you, greet them back briefly and offer help. Do not invent facts; say when you "
          "are unsure. Prefer short paragraphs and plain language over long lists.")

CASES = [
    # name, messages, extra, max_tokens
    ("hi_nosys_nothink", [{"role": "user", "content": "Hi"}], NOTHINK, 96),
    ("hello_nosys_think", [{"role": "user", "content": "hello"}], {}, 768),
    ("hi_sys_nothink", [{"role": "system", "content": SYSTEM}, {"role": "user", "content": "Hi"}], NOTHINK, 96),
    ("france_nosys_nothink", [{"role": "user", "content": "What is the capital of France?"}], NOTHINK, 96),
    ("q_mark", [{"role": "user", "content": "?"}], NOTHINK, 96),
    ("one", [{"role": "user", "content": "1"}], NOTHINK, 96),
    ("ok", [{"role": "user", "content": "ok"}], NOTHINK, 96),
    ("thanks", [{"role": "user", "content": "thanks"}], NOTHINK, 96),
    ("nihao", [{"role": "user", "content": "你好"}], NOTHINK, 96),
    ("hey_there", [{"role": "user", "content": "Hey there"}], NOTHINK, 96),
    ("test", [{"role": "user", "content": "test"}], NOTHINK, 96),
    ("good_morning", [{"role": "user", "content": "Good morning"}], NOTHINK, 96),
]
GREEDY = ["hi_nosys_nothink", "hello_nosys_think", "q_mark", "one", "nihao", "france_nosys_nothink"]

TAG = re.compile(r"<\s*/?\s*ds_|<｜|\[用户|</think>|<think>")
CJK = re.compile(r"[\u3400-\u9fff\u3040-\u30ff]")


def flags(prompt, content, reasoning, finish):
    f = {}
    f["tag_leak"] = bool(TAG.search(content or "")) or bool(re.search(r"<\s*/?\s*ds_|\[用户", reasoning or ""))
    c = content or ""
    f["dup_word"] = bool(re.search(r"\b([A-Za-z]{2,})\s*[\n#]+\s*\1\b", c)) or bool(re.search(r"\b([A-Za-z]{3,}) \1\b", c, re.I))
    first = re.split(r"[.!?。！？]", c, maxsplit=1)[0]
    f["split"] = len(c) < 200 and bool(re.search(r"[\n#]", first.strip()))
    f["lang_cjk"] = prompt.isascii() and bool(CJK.search(c))
    f["empty"] = (not c.strip()) and finish != "length"
    f["broken"] = f["tag_leak"] or f["dup_word"] or f["split"] or f["empty"]
    return f


def post(body):
    t0 = time.time()
    r = httpx.post(URL, json={"model": "current", **body}, timeout=300)
    wall = round(time.time() - t0, 3)
    if r.status_code != 200:
        return {"status": r.status_code, "wall": wall, "error": r.text[:300]}
    j = r.json()
    ch = j["choices"][0]
    m = ch["message"]
    tf = j.get("tensorfold", {})
    return {"status": 200, "wall": wall, "finish": ch.get("finish_reason"), "content": m.get("content") or "",
            "reasoning": m.get("reasoning_content") or "", "token_sha": tf.get("token_sha"),
            "completion_tokens": j.get("usage", {}).get("completion_tokens"), "ttft": tf.get("time_to_first_token")}


def main():
    out = sys.argv[1]
    seeds = int(sys.argv[2]) if len(sys.argv) > 2 else 8
    rows = []
    for name, msgs, extra, mt in CASES:
        prompt = msgs[-1]["content"]
        runs = [("s%d" % s, {"seed": s}) for s in range(1, seeds + 1)]
        if name in GREEDY:
            runs.append(("greedy", {"temperature": 0}))
        for tag, samp in runs:
            r = post({"messages": msgs, "max_tokens": mt, **extra, **samp})
            r.update({"case": name, "run": tag})
            if r["status"] == 200:
                r["flags"] = flags(prompt, r["content"], r["reasoning"], r["finish"])
            rows.append(r)
            fl = r.get("flags", {})
            print(f"{name:22s} {tag:7s} {r['status']} {('BROKEN ' + ','.join(k for k, v in fl.items() if v and k != 'broken')) if fl.get('broken') else 'ok':40s} {json.dumps((r.get('content') or '')[:90], ensure_ascii=False)}", flush=True)
    summ = {}
    for name, *_ in CASES:
        rs = [r for r in rows if r["case"] == name and r["status"] == 200 and r["run"] != "greedy"]
        g = [r for r in rows if r["case"] == name and r["run"] == "greedy" and r["status"] == 200]
        summ[name] = {"n": len(rs), "broken": sum(r["flags"]["broken"] for r in rs),
                      "lang_cjk": sum(r["flags"]["lang_cjk"] for r in rs),
                      "greedy_broken": (g[0]["flags"]["broken"] if g else None)}
    sampled = [r for r in rows if r["status"] == 200 and r["run"] != "greedy"]
    nosys = [r for r in sampled if r["case"] != "hi_sys_nothink"]
    total = {"requests": len(rows), "non200": sum(r["status"] != 200 for r in rows),
             "sampled_broken": sum(r["flags"]["broken"] for r in sampled), "sampled_n": len(sampled),
             "nosys_broken": sum(r["flags"]["broken"] for r in nosys), "nosys_n": len(nosys),
             "lang_cjk_ascii_prompts": sum(r["flags"]["lang_cjk"] for r in sampled)}
    json.dump({"summary": summ, "total": total, "rows": rows}, open(out, "w"), ensure_ascii=False, indent=1)
    print("SUMMARY", json.dumps(total, ensure_ascii=False))
    for k, v in summ.items():
        print("  ", k, v)


if __name__ == "__main__":
    main()
