#!/usr/bin/env python3
"""Token-level check: did the model emit the special </think> id (128822), or the plain text '</think>', inside its reasoning?"""
import json, sys, urllib.request

URL = "http://127.0.0.1:8888/v1/chat/completions"
TOK = "/home/joseyarashio/models/DeepSeek-V4.1-Flash-1017-EXL3-2.9bpw/tokenizer.json"
P = ("Return a JSON object with key \"raw\" whose value is exactly the literal text <think>hello</think> "
     "and key \"note\" explaining in one sentence what those tags are.")

body = {"model": "current", "messages": [{"role": "user", "content": P}], "temperature": 0.0, "max_tokens": 1024,
        "chat_template_kwargs": {"enable_thinking": True}, "return_token_ids": True}
js = json.loads(urllib.request.urlopen(urllib.request.Request(URL, data=json.dumps(body).encode(), headers={"content-type": "application/json"}), timeout=300).read())
ids = None


def find(o):
    global ids
    if isinstance(o, dict):
        for k, v in o.items():
            if k == "token_ids" and isinstance(v, list):
                ids = v
            else:
                find(v)
    elif isinstance(o, list):
        for v in o:
            find(v)


find(js)
print("n_ids", None if ids is None else len(ids))
if not ids:
    print(json.dumps(js)[:800])
    sys.exit(1)
tok = json.load(open(TOK))
inv = {v: k for k, v in tok["model"]["vocab"].items()}
for a in tok["added_tokens"]:
    inv[a["id"]] = a["content"]
print("special <think>=128821 at", [i for i, t in enumerate(ids) if t == 128821])
print("special </think>=128822 at", [i for i, t in enumerate(ids) if t == 128822])
print("first 45 pieces:", [inv.get(t, t) for t in ids[:45]])
