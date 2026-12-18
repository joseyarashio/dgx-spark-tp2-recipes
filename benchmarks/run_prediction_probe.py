#!/usr/bin/env python3
"""OpenAI `prediction` probe (p21pred A/B): speed + exactness on :8888.

Per task (greedy, effort none):
  base  : plain request                                   -> reference token_sha / text
  exact : same + prediction = base text                   -> must give the same token_sha (lossless), speed = upper bound
  half  : same + prediction = base text with every 3rd line altered -> same token_sha required
  nodraft: same + "draft": false                          -> same token_sha (engine exactness reference)
On an engine without the feature (p20) the field is ignored; speeds are the no-prediction reference.
usage: run_prediction_probe.py LABEL OUT.json [REPS]
"""
import json, sys, time, urllib.request, statistics as st

URL = "http://127.0.0.1:8888/v1/chat/completions"
TASKS = [
    "Write a complete Python module implementing a thread-safe LRU cache class with get/put/delete, TTL support and hit/miss statistics. Output code only.",
    "Write a complete Python implementation of Dijkstra's shortest path with a binary heap, path reconstruction, and unittest test cases. Output code only.",
    "Write a TypeScript Express REST API for a todo list (CRUD, validation, in-memory store, error middleware). Output code only.",
]


def post(body, timeout=600):
    req = urllib.request.Request(URL, data=json.dumps(body).encode(), headers={"Content-Type": "application/json"})
    t0 = time.time()
    with urllib.request.urlopen(req, timeout=timeout) as r:
        d = json.load(r)
    d["_wall"] = time.time() - t0
    return d


def row(d):
    tf, sp, u = d.get("tensorfold", {}), d.get("speculative", {}), d.get("usage", {})
    return {
        "sha": tf.get("token_sha"), "tok": u.get("completion_tokens"), "tps": round(tf.get("tokens_per_second") or 0, 2),
        "rounds": sp.get("rounds"), "tpr": round(sp.get("tokens_per_round") or 0, 3), "acc": sp.get("accepted"),
        "drafted": sp.get("drafted"), "pred_acc": (u.get("completion_tokens_details") or {}).get("accepted_prediction_tokens"),
        "pred_rej": (u.get("completion_tokens_details") or {}).get("rejected_prediction_tokens"),
        "spec_pred": {k: v for k, v in sp.items() if k.startswith("prediction")},
    }


def main():
    label, out = sys.argv[1], sys.argv[2]
    reps = int(sys.argv[3]) if len(sys.argv) > 3 else 3
    res = {"label": label, "time": time.strftime("%F %T"), "tasks": []}
    exact_ok = True
    for ti, task in enumerate(TASKS):
        base_body = {"model": "current", "messages": [{"role": "user", "content": task}], "temperature": 0.0, "seed": 42,
                     "max_tokens": 1024, "reasoning_effort": "none"}
        b = post(base_body)
        text = b["choices"][0]["message"]["content"]
        lines = text.split("\n")
        half = "\n".join(l + "  # x" if i % 3 == 2 and l.strip() else l for i, l in enumerate(lines))
        t = {"task": ti, "runs": []}
        for rep in range(reps):
            for arm, extra in (("base", {}), ("exact", {"prediction": {"type": "content", "content": text}}),
                               ("half", {"prediction": {"type": "content", "content": half}}), ("nodraft", {"draft": False})):
                r = row(post({**base_body, **extra}))
                r.update(arm=arm, rep=rep, same_sha=r["sha"] == row(b)["sha"])
                exact_ok &= r["same_sha"]
                t["runs"].append(r)
                print(json.dumps({"task": ti, **r}), flush=True)
        for arm in ("base", "exact", "half", "nodraft"):
            xs = [r["tps"] for r in t["runs"] if r["arm"] == arm]
            t[f"{arm}_tps_median"] = st.median(xs)
        res["tasks"].append(t)
    res["exact_all_same_sha"] = exact_ok
    for arm in ("base", "exact", "half", "nodraft"):
        res[f"{arm}_tps_mean_of_medians"] = round(st.mean(t[f"{arm}_tps_median"] for t in res["tasks"]), 2)
    json.dump(res, open(out, "w"), indent=2)
    print("SUMMARY", json.dumps({k: v for k, v in res.items() if k != "tasks"}))


if __name__ == "__main__":
    main()
