#!/usr/bin/env python3
"""Dual external review (Opus 5.5 + Astra) of the 1214 vs 1017 full-regression A/B, via OpenCodex :10100."""
import concurrent.futures, json, time, urllib.request
from pathlib import Path

D = Path(__file__).resolve().parent
CFG = json.load(open("/home/joseyarashio/.opencodex/config.json"))
KEY = CFG["apiKeys"][0]["key"]
URL = "http://127.0.0.1:10100/v1/chat/completions"
REVIEWERS = [("anthropic/claude-opus-5-5", 64000), ("gpt-6-astra", 32000)]

POSITION = """# Operator's current position (challenge it)
P1. Quality: 1214 is at parity with 1017 on our tests (30-question bank 28/30 with the same two failures, tokenmap 4/5 same failure, vision 4/4, loop 0/48, M2 22->24/28). Our tests cannot detect the agentic gains the model card claims.
P2. Decode: parity. decode gate greedy +1.9%, MTP +0.9%, C2 +6.7%, C4/C8 about -1%; single-request deltas (+12.3% greedy code, -11.5% OmniBench sampling, +16.5% T=0.3 prose) are single samples and should not be read as model effects.
P3. Main-load completions -19% and higher per-scenario TTFT are mostly caused by the cold Imprint store (53 states vs ~187 GB) plus the needle actually running in the 1214 run; we cannot attribute them to the model.
P4. Memory and clocks are better in the 1214 run, but this may be a side effect of less work done per second and a colder start, not a property of 1214.
P5. The template choice (keep our 1017 template, which renders identically to the official 1214 encoding in 32 offline cases) is safe.
P6. The `--alias DeepSeek-V4.1-Flash-1017-TF` on the 1214 server is acceptable during evaluation.
P7. Proposed next step before a keep/rollback decision: no restart; after 1214's Imprint is warm, rerun the 1-hour scenario plus D1 and compare with 1017 again.
"""

PROMPT = """You are an independent reviewer for a production LLM serving cluster (two DGX Spark GB10 nodes, 128 GB unified memory each, DeepSeek-V4.1-Flash TP=2 on a native Zig engine). The owner must decide whether to keep the newly deployed model checkpoint 1214 or roll back to 1017. The engine binary and every flag are identical between arms; only weights, the per-model vision bias and a fresh KV Imprint store changed.

Rules:
- Use only facts, numbers, code and quotes in the dossier. When a claim needs data the dossier lacks, write "unverified" and name the exact file, command or test that would settle it.
- Go through the operator's positions P1-P7 one by one: agree / disagree / partly, with the dossier evidence line. Look for confounders, single-sample conclusions, mis-attribution, and anything the operator explained away too quickly (in either direction).
- Specifically examine: (a) whether the main-load decline and lower per-request decode tok/s under load can be fully explained by cache coldness, the needle and parallel tool calls, or whether a real 1214 regression (e.g. longer outputs, more tool calls per turn, prefill or decode cost) is hiding in it; (b) revisit B +197% with equal cached tokens and the 19 s delay before the first disk read; (c) the D3 turn-6 cache miss inside one run; (d) the quality evidence and its statistical power (binomial bounds where relevant); (e) any deployment risk in the 1214 configuration itself (template, vision bias, alias, Imprint store, the harness counting the wrong Imprint directory).
- The owner's rules: DeepSeek only; every change is a stage with full regression (30-question bank, decode gate, 1-hour scenario), keep only if positive, roll back if negative; no hardcoded slot counts or thresholds; compare against a single baseline run, never a mix of peaks.

Output in Traditional Chinese (繁體中文), plain technical language, no praise, no preamble:
1. 逐項審查 P1-P7：結論（同意／不同意／部分同意）、關鍵證據、營運者漏看或說錯的地方。
2. 被忽略的風險或疑點（依嚴重度排序）。
3. 保留／退回判斷：以目前數據你會建議 keep / rollback / 暫不決定，並說明需要什麼證據才會改變判斷。
4. 下一步驗證計畫：最多 6 項，依序列出，每項包含做法、是否需重啟、約略時間、通過標準（事先固定的判定規則）。
"""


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
