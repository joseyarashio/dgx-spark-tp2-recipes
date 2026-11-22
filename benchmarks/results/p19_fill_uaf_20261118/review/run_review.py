#!/usr/bin/env python3
"""External dual review of the p19 (0071 fill cut-in UAF backport) release decision.
Sends dossier.md to anthropic/claude-opus-5-5 and gpt-6-astra via OpenCodex :10100."""
import concurrent.futures, json, sys, time, urllib.request
from pathlib import Path

D = Path(__file__).resolve().parent
CFG = json.load(open("/home/joseyarashio/.opencodex/config.json"))
KEY = CFG["apiKeys"][0]["key"]
URL = "http://127.0.0.1:10100/v1/chat/completions"
ALL = {"opus": ("anthropic/claude-opus-5-5", 64000), "astra": ("gpt-6-astra", 32000)}
REVIEWERS = [ALL[k] for k in (sys.argv[2].split(",") if len(sys.argv)>2 else ["opus","astra"])]
import sys
doc = (D / (sys.argv[1] if len(sys.argv)>1 else "dossier.md")).read_text()

PROMPT = """You are an independent reviewer for a production LLM serving cluster (two DGX Spark GB10 nodes, DeepSeek-V4.1-Flash TP=2, native Zig TensorFold fork). Review whether engine stage p19 (one backported fix) should be kept and released (commit/tag/push, manifest, boot self-check).

Rules:
- Use only facts, numbers, code and quotes in the dossier. If a claim needs data the dossier does not have, say "unverified" and name the exact command or file that would settle it.
- Challenge the operator's verdict item by item. Check the code change for correctness against the stated bug (ownership of job.entry, ordering of report vs keeps/eviction, any path where the entry is still read after the change, any path that now reports a restore too early or twice, chunked-fill without cut-in, cancel mid-fill).
- Owner's rules: DeepSeek only; each change is its own stage with full regression; keep only if no regression; no hardcoded thresholds; compare against one single baseline run, never mix runs.

Output in Traditional Chinese (繁體中文), plain technical language, no praise:
1. 代碼審查: is the fix correct and complete for this fork? Any residual UAF or new behaviour change? Evidence lines.
2. 回歸判定審查: agree/disagree with each hard-gate verdict and with how the 3 deviations were explained.
3. 發佈前還缺什麼: concrete checks (command/file) that must pass before tag/push, and what the boot self-check should assert for p19.
4. 結論: keep p19 and release / keep but hold release / roll back, with the deciding evidence.
"""

def ask(spec):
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

SUF = sys.argv[3] if len(sys.argv)>3 else ""
print("dossier chars", len(doc), flush=True)
with concurrent.futures.ThreadPoolExecutor(2) as ex:
    for rv in ex.map(ask, REVIEWERS):
        tag = rv["model"].replace("/", "_")
        (D / f"{tag}{SUF}.json").write_text(json.dumps(rv, ensure_ascii=False, indent=2))
        (D / f"{tag}{SUF}.md").write_text(rv.get("content") or rv.get("error") or "")
        print(rv["model"], rv["ok"], rv.get("finish"), rv["wall"], len(rv.get("content") or ""), flush=True)
