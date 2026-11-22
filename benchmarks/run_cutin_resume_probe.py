#!/usr/bin/env python3
"""Exactness gate + live cut-in/resume probe for patch 0071 (TF_FILL_CUT_IN entry use-after-free).

  run_cutin_resume_probe.py exact  OUT.json            five request types, token_sha each (greedy chat/code/think,
                                                       seeded T=0.30, tools)
  run_cutin_resume_probe.py cutin  OUT.json [REPS]      per rep: turn A1 (long, keeps a state) -> turn A2 resumes it as a
                                                       pass in pieces while 3 short prompts cut in -> A2' resumes and
                                                       is cancelled mid-pass while a short cuts in -> A2 again alone
                                                       (reference). Pass: every A2 sha == reference sha, A2 cached > 0,
                                                       shorts complete, no engine restart / crash line.

Talks to :8888 directly (fixed timing, no proxy queue). Thinking off, temperature 0 unless stated.
The UAF itself needs the prompt cache at its budget; it is proven by lane_host_reuse_test (fenced allocator). This
probe proves the served path (resume + pieces + cut-in + cancel) stays exact and alive on the new binary.
"""
import json, sys, time, random, hashlib, threading, subprocess
import httpx

URL = "http://127.0.0.1:8888/v1/chat/completions"
MODEL = "DeepSeek-V4.1-Flash-1017-TF"
NOTHINK = {"chat_template_kwargs": {"enable_thinking": False}}


def post(body, timeout=900):
    t0 = time.time()
    r = httpx.post(URL, json={"model": MODEL, **body}, timeout=timeout)
    wall = time.time() - t0
    j = r.json() if r.headers.get("content-type", "").startswith("application/json") else {"raw": r.text[:300]}
    if r.status_code != 200:
        return {"status": r.status_code, "wall": wall, "error": json.dumps(j)[:300]}
    ch = j["choices"][0]
    tf = j.get("tensorfold", {})
    return {"status": 200, "wall": round(wall, 3), "finish": ch.get("finish_reason"), "token_sha": tf.get("token_sha"),
            "ttft": tf.get("time_to_first_token"), "cached": j.get("usage", {}).get("prompt_tokens_details", {}).get("cached_tokens"),
            "prompt_tokens": j.get("usage", {}).get("prompt_tokens"), "content": (ch["message"].get("content") or ""),
            "tool_calls": ch["message"].get("tool_calls")}


def exact(out):
    tools = [{"type": "function", "function": {"name": "get_weather", "description": "Current weather for a city",
              "parameters": {"type": "object", "properties": {"city": {"type": "string"}}, "required": ["city"]}}}]
    cases = [
        ("greedy_chat_nothink", {"messages": [{"role": "user", "content": "Explain binary search in three sentences."}], "max_tokens": 200, "temperature": 0, **NOTHINK}),
        ("greedy_code_nothink", {"messages": [{"role": "user", "content": "Write a Python function is_prime(n). Code only."}], "max_tokens": 300, "temperature": 0, **NOTHINK}),
        ("greedy_think", {"messages": [{"role": "user", "content": "What is 17 * 23? Answer with the number only."}], "max_tokens": 1200, "temperature": 0, "reasoning_effort": "low"}),
        ("sampled_seed_nothink", {"messages": [{"role": "user", "content": "List three prime numbers over 50."}], "max_tokens": 120, "temperature": 0.3, "seed": 7, **NOTHINK}),
        ("greedy_tools", {"messages": [{"role": "user", "content": "What's the weather in Taipei right now?"}], "tools": tools, "tool_choice": "auto", "max_tokens": 400, "temperature": 0, **NOTHINK}),
    ]
    res = []
    for name, body in cases:
        r = post(body)
        r["name"] = name
        r["content"] = r.get("content", "")[:400]
        res.append(r)
        print(name, r.get("status"), r.get("finish"), r.get("token_sha"), flush=True)
    json.dump(res, open(out, "w"), ensure_ascii=False, indent=1)


def doc(nonce, n_lines, tag):
    rnd = random.Random(f"{nonce}-{tag}")
    words = ["cluster", "ring", "slot", "budget", "prefill", "decode", "kernel", "rank", "stream", "cache", "token", "window",
             "route", "expert", "shard", "graph", "queue", "lane", "draft", "verify", "imprint", "engram", "fabric", "watchdog"]
    lines = []
    for i in range(n_lines):
        w = " ".join(rnd.choice(words) for _ in range(9))
        lines.append(f"[{tag}-{nonce}-{i:05d}] {w} value={rnd.randint(1000, 99999)}")
    return "\n".join(lines)


def engine_state():
    def sh(c):
        return subprocess.run(c, shell=True, capture_output=True, text=True).stdout.strip()
    return {"rank0": sh("docker inspect dsv41-rank0 --format '{{.RestartCount}} {{.State.StartedAt}}'"),
            "rank1": sh("ssh -o BatchMode=yes joseyarashio@10.100.184.1 \"docker inspect dsv41-rank1 --format '{{.RestartCount}} {{.State.StartedAt}}'\""),
            "md5": sh("docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' | cut -c1-8")}


def cutin(out, reps):
    before = engine_state()
    t_start = time.strftime("%Y-%m-%dT%H:%M:%S")
    rows = []
    for rep in range(reps):
        nonce = f"{int(time.time()*1000)}{rep}"
        system = {"role": "system", "content": "You are a log auditor. Answer briefly and exactly."}
        u1 = {"role": "user", "content": "Audit log part 1:\n" + doc(nonce, 2200, "p1") + "\n\nReply with: received part 1."}
        a1 = post({"messages": [system, u1], "max_tokens": 32, "temperature": 0, **NOTHINK})
        hist = [system, u1, {"role": "assistant", "content": a1.get("content", "")}]

        def a2_body(tag, q):
            return {"messages": hist + [{"role": "user", "content": f"Audit log {tag}:\n" + doc(nonce, 1500, tag) + f"\n\n{q}"}],
                    "max_tokens": 96, "temperature": 0, **NOTHINK}
        q2 = "List the first three record ids of part 1, then the last record id of part 2."
        # A2 with three short cut-ins while its pass runs in pieces
        res = {}
        def run_a2(key, body):
            res[key] = post(body)
        th = threading.Thread(target=run_a2, args=("a2", a2_body("p2", q2)))
        th.start()
        shorts = []
        for k in range(3):
            time.sleep(1.2)
            sb = {"messages": [{"role": "user", "content": f"Short check {nonce}-{k}:\n" + doc(nonce, 230, f"s{k}") + "\nHow many lines? Answer with a number."}],
                  "max_tokens": 16, "temperature": 0, **NOTHINK}
            shorts.append(post(sb))
        th.join()
        # A2' resumed and cancelled mid-pass while a short cuts in
        cancel = {}
        def run_cancel():
            # raw socket: the engine sends nothing while it prefills, so the client must hang up on a timer (an httpx
            # close from another thread only lands at the next byte, i.e. after the prefill)
            import socket
            t0 = time.time()
            payload = json.dumps({"model": MODEL, **a2_body("p3", "Summarize part 3."), "stream": True}).encode()
            s = socket.create_connection(("127.0.0.1", 8888), timeout=30)
            s.sendall(b"POST /v1/chat/completions HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\n"
                      + f"Content-Length: {len(payload)}\r\nConnection: close\r\n\r\n".encode() + payload)
            time.sleep(2.5)
            s.setblocking(False)
            try:
                got = s.recv(65536)
            except BlockingIOError:
                got = b""
            s.shutdown(socket.SHUT_RDWR)
            s.close()
            cancel["bytes_before_close"] = len(got)
            cancel["first_token_before_close"] = b"content" in got or b"reasoning" in got
            cancel["closed_at"] = round(time.time() - t0, 3)
        tc = threading.Thread(target=run_cancel)
        tc.start()
        time.sleep(1.0)
        shorts.append(post({"messages": [{"role": "user", "content": f"Short check {nonce}-c:\n" + doc(nonce, 230, "sc") + "\nHow many lines? Answer with a number."}],
                            "max_tokens": 16, "temperature": 0, **NOTHINK}))
        tc.join()
        time.sleep(1.0)
        ref = post(a2_body("p2", q2))  # A2 alone: resumes from a deeper state, must give the same tokens
        row = {"rep": rep, "nonce": nonce, "a1": {k: a1.get(k) for k in ("status", "prompt_tokens", "cached", "token_sha", "wall")},
               "a2": {k: res["a2"].get(k) for k in ("status", "prompt_tokens", "cached", "token_sha", "wall", "ttft")},
               "ref": {k: ref.get(k) for k in ("status", "prompt_tokens", "cached", "token_sha", "wall")},
               "shorts": [{k: s.get(k) for k in ("status", "prompt_tokens", "cached", "ttft", "wall", "token_sha")} for s in shorts],
               "cancel": cancel}
        row["a2_equals_ref"] = res["a2"].get("token_sha") is not None and res["a2"].get("token_sha") == ref.get("token_sha")
        row["a2_resumed"] = (res["a2"].get("cached") or 0) > 0
        row["shorts_ok"] = all(s.get("status") == 200 for s in shorts)
        rows.append(row)
        print(json.dumps({k: row[k] for k in ("rep", "a2_equals_ref", "a2_resumed", "shorts_ok")}),
              "a2", row["a2"], "shorts_ttft", [s.get("ttft") for s in row["shorts"]], "cancel", cancel, flush=True)
    after = engine_state()
    crash = subprocess.run(f"docker logs --since {t_start} dsv41-rank0 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused'",
                           shell=True, capture_output=True, text=True).stdout.strip()
    cutin_lines = subprocess.run(f"docker logs --since {t_start} dsv41-rank0 2>&1 | grep -ciE 'cut-in'", shell=True, capture_output=True, text=True).stdout.strip()
    summary = {"before": before, "after": after, "crash_lines": crash, "cutin_wait_lines": cutin_lines,
               "pass": all(r["a2_equals_ref"] and r["a2_resumed"] and r["shorts_ok"] for r in rows) and before["rank0"].split()[0] == after["rank0"].split()[0]
               and before["rank1"].split()[0] == after["rank1"].split()[0] and crash in ("0", ""),
               "rows": rows}
    json.dump(summary, open(out, "w"), ensure_ascii=False, indent=1)
    print("PASS" if summary["pass"] else "FAIL", "crash_lines", crash, "restarts", before["rank0"], "->", after["rank0"], "|", before["rank1"], "->", after["rank1"])


if __name__ == "__main__":
    mode, out = sys.argv[1], sys.argv[2]
    if mode == "exact":
        exact(out)
    else:
        cutin(out, int(sys.argv[3]) if len(sys.argv) > 3 else 3)
