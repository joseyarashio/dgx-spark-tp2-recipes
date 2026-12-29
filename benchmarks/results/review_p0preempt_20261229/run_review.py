#!/usr/bin/env python3
"""Dual external review (Fable 5.2 + Astra 6.3) of the P0 queue preemption proxy change, via OpenCodex :10100."""
import concurrent.futures, json, time, urllib.request
from pathlib import Path

D = Path(__file__).resolve().parent
CFG = json.load(open("/home/joseyarashio/.opencodex/config.json"))
KEY = CFG["apiKeys"][0]["key"]
URL = "http://127.0.0.1:10100/v1/chat/completions"
REVIEWERS = [("anthropic/claude-fable-5-2", 64000), ("gpt-6.3-astra", 32000)]

POSITION = (D / "position.md").read_text()
PROMPT = (D / "prompt.txt").read_text()

def ask(spec, doc):
    model, max_tok = spec
    body = {"model": model, "max_tokens": max_tok, "temperature": 0.2,
            "messages": [{"role": "system", "content": PROMPT}, {"role": "user", "content": doc}]}
    t0 = time.time()
    req = urllib.request.Request(URL, json.dumps(body, ensure_ascii=False).encode(),
                                 {"Content-Type": "application/json", "Authorization": f"Bearer {KEY}"})
    try:
        r = json.load(urllib.request.urlopen(req, timeout=1500))
        ch = r["choices"][0]; m = ch["message"]
        return {"model": model, "ok": True, "wall": round(time.time() - t0, 1), "finish": ch.get("finish_reason"),
                "usage": r.get("usage"), "content": m.get("content") or m.get("reasoning_content") or ""}
    except Exception as e:
        return {"model": model, "ok": False, "wall": round(time.time() - t0, 1), "error": repr(e)}


doc = POSITION + "\n\n" + (D / "dossier.md").read_text()
(D / "dossier_full.md").write_text(doc)
print("dossier chars", len(doc), flush=True)
with concurrent.futures.ThreadPoolExecutor(2) as ex:
    futs = {ex.submit(ask, s, doc): s for s in REVIEWERS}
    for f in concurrent.futures.as_completed(futs):
        rv = f.result()
        tag = rv["model"].replace("/", "_")
        (D / f"{tag}.json").write_text(json.dumps(rv, ensure_ascii=False, indent=2))
        (D / f"{tag}.md").write_text(rv.get("content") or rv.get("error") or "")
        print(rv["model"], rv["ok"], rv.get("finish"), rv["wall"], len(rv.get("content") or ""), rv.get("usage"), flush=True)
print("ALL DONE", flush=True)
