#!/usr/bin/env python3
"""Round 2 prefill profile: cold nonce prompts (~50K, ~100K tokens) as tf-dsv41-lanes --requests JSON.
Prompt ids come from the live server's /tokenize (chat template applied, add_generation_prompt), so they are the
served prompt bytes. A unique nonce at the very START of each prompt guarantees no prefix-cache / imprint hit."""
import glob, json, os, sys, urllib.request, uuid

OUT = "/home/joseyarashio/.cache/round2-profile/req"
os.makedirs(OUT, exist_ok=True)
SRC = "/home/joseyarashio/.cache/round2-profile/src"
files = sorted(glob.glob(SRC + "/zig/src/**/*.zig", recursive=True)) + sorted(glob.glob(SRC + "/**/*.md", recursive=True))
corpus = ""
for f in files:
    corpus += "\n// FILE " + os.path.relpath(f, SRC) + "\n" + open(f, errors="ignore").read()


def tok(content):
    body = json.dumps({"model": "current", "messages": [{"role": "user", "content": content}]}).encode()
    r = urllib.request.Request("http://127.0.0.1:8888/tokenize", data=body, headers={"content-type": "application/json"})
    return json.load(urllib.request.urlopen(r, timeout=300))


def build(target, tag):
    nonce = f"[round2-prefill-profile nonce {uuid.uuid4().hex} {tag}]\n"
    chars = int(target * 3.3)
    for _ in range(6):
        text = nonce + corpus[:chars] + "\n\nSummarize the code above in one word."
        t = tok(text)
        n = t["count"]
        if abs(n - target) <= 300:
            break
        chars = int(chars * target / n)
    return t["tokens"], nonce


reqs = []
for target, reps in ((50000, 2), (100000, 2)):
    for k in range(reps):
        ids, nonce = build(target, f"{target}-{k}")
        reqs.append({"name": f"p{target//1000}k_r{k}", "prompt": ids, "max_tokens": 1, "temperature": 0})
        print(f"p{target//1000}k_r{k}", len(ids), nonce.strip(), file=sys.stderr)
print(len(corpus), file=sys.stderr)
# one file per prompt (so a crash / time budget loses only that run) plus one all-in file
for r in reqs:
    json.dump({"requests": [r]}, open(f"{OUT}/{r['name']}.json", "w"))
json.dump({"requests": reqs}, open(f"{OUT}/all.json", "w"))
json.dump({r["name"]: len(r["prompt"]) for r in reqs}, open(f"{OUT}/lengths.json", "w"), indent=1)
