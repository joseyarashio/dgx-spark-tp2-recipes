#!/usr/bin/env python3
"""Offline burst2 replay: a copy of a proxy.py (old = served 6003532d, new = P0 queue preemption candidate) on a scratch
port in front of a mock engine. Nothing touches :8888/:8889, /dev/shm/dgx_cluster_state, the audit log or cold-KV.

Each trial rebuilds the OmniScenario burst2 state seen in production:
  8/8 slots held (7 P2 + 1 P1 "HOLD" requests the mock keeps open), 1 main-load P2 already queued,
  then an open-loop burst of 6 P0 + 6 P1 + 6 P2 short requests in a seeded random order within ~50 ms,
  then the holders are released and everything drains.
Per trial it records status by priority and reject reasons. Extra fixed cases:
  - p0_only_queue: queue full of P0 -> the next P0 still gets queue_full (no P0 ever evicts a P0)
  - no_p0_burst: 6 P1 + 6 P2 burst, no P0 -> both arms must give identical per-priority results
ORDER: "shuffle" = seeded random arrival order, 50 ms spread; "prod" = OmniScenario order (6 P0, 6 P1, 6 P2 handed to a
18-thread pool at once, so arrival order is only thread jitter), the shape of the production burst2 failures.
usage: run_p0_preempt_mock.py OUT_DIR ARM_DIR MOCK_PORT PROXY_PORT TRIALS SEED ORDER
"""
import http.server, json, os, random, shutil, socketserver, subprocess, sys, threading, time, urllib.request, urllib.error
from concurrent.futures import ThreadPoolExecutor

OUT, ARM, MOCK_PORT, PROXY_PORT, TRIALS, SEED, ORDER = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4]), int(sys.argv[5]), int(sys.argv[6]), sys.argv[7]
OUT = os.path.abspath(OUT); os.makedirs(OUT, exist_ok=True)
VENV = "/home/joseyarashio/spark-fastfail-proxy/.venv/bin"
MODEL = "DeepSeek-V4.1-Flash-1214-TF"
release = threading.Event()


class Mock(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def _send(self, obj):
        b = json.dumps(obj).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(b)))
        self.end_headers()
        self.wfile.write(b)

    def do_GET(self):
        self._send({"object": "list", "data": [{"id": MODEL, "object": "model"}]})

    def do_POST(self):
        n = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(n) or b"{}")
        text = json.dumps(body.get("messages"))
        if "HOLD" in text:
            release.wait(60)
        else:
            time.sleep(0.05)
        self._send({"id": "mock", "object": "chat.completion", "model": MODEL,
                    "choices": [{"index": 0, "message": {"role": "assistant", "content": "OK"}, "finish_reason": "stop"}],
                    "usage": {"prompt_tokens": 5, "completion_tokens": 1, "total_tokens": 6}})


class TServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def prepare():
    work = os.path.join(OUT, "proxy_copy")
    shutil.rmtree(work, ignore_errors=True); os.makedirs(work)
    src = open(os.path.join(ARM, "proxy.py")).read()
    assert "/dev/shm/dgx_cluster_state" in src
    src = src.replace("/dev/shm/dgx_cluster_state", os.path.join(work, "cluster_state"))
    open(os.path.join(work, "proxy.py"), "w").write(src)
    ck = open(os.path.join(ARM, "cold_kv.py")).read()
    a = 'Path("/home/joseyarashio/.cache/dgx_cold_kv")'
    assert a in ck
    open(os.path.join(work, "cold_kv.py"), "w").write(ck.replace(a, f'Path("{os.path.join(work, "cold_kv")}")'))
    cfg = json.load(open(os.path.join(ARM, "config.json")))
    cfg.update(upstream_url=f"http://127.0.0.1:{MOCK_PORT}", listen_port=PROXY_PORT)
    json.dump(cfg, open(os.path.join(work, "config.json"), "w"))
    return work


def call(prio, text, timeout=90):
    body = {"model": MODEL, "messages": [{"role": "user", "content": text}], "max_tokens": 16, "reasoning_effort": "none"}
    req = urllib.request.Request(f"http://127.0.0.1:{PROXY_PORT}/v1/chat/completions", json.dumps(body).encode(),
                                 {"Content-Type": "application/json", "X-Priority": str(prio)})
    t = time.time()
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            r.read(); return {"prio": prio, "status": r.status, "reason": None, "wall": round(time.time() - t, 3)}
    except urllib.error.HTTPError as e:
        msg = e.read().decode(errors="ignore")
        reason = msg.split("reason: ")[1].split(",")[0] if "reason: " in msg else None
        return {"prio": prio, "status": e.code, "reason": reason, "wall": round(time.time() - t, 3)}


def status():
    return json.loads(urllib.request.urlopen(f"http://127.0.0.1:{PROXY_PORT}/proxy/status", timeout=3).read())


def wait_state(running, waiting, t=10):
    end = time.time() + t
    while time.time() < end:
        s = status()
        if s["active_running"] == running and s["waiting_in_queue"] == waiting:
            return True
        time.sleep(0.02)
    return False


def trial(ex, burst, tag):
    release.clear()
    holders = [ex.submit(call, 2, f"HOLD {tag} {i} {time.time_ns()}") for i in range(7)]
    assert wait_state(7, 0), status()
    holders.append(ex.submit(call, 1, f"HOLD {tag} p1 {time.time_ns()}"))
    assert wait_state(8, 0), status()
    main_q = ex.submit(call, 2, f"HOLD {tag} mainq {time.time_ns()}")
    assert wait_state(8, 1), status()
    futs = []
    if ORDER == "prod":
        bex = ThreadPoolExecutor(len(burst))
        futs = [bex.submit(call, p, f"[{time.time_ns()}] {tag} burst {i} Reply with the word OK.") for i, p in enumerate(burst)]
    else:
        for i, p in enumerate(burst):
            futs.append(ex.submit(call, p, f"[{time.time_ns()}] {tag} burst {i} Reply with the word OK."))
            time.sleep(0.05 / len(burst))
    time.sleep(0.6)  # all burst requests have been admitted or rejected (rejects return in ms)
    release.set()
    rows = [f.result() for f in futs]
    for f in holders + [main_q]:
        f.result()
    assert wait_state(0, 0, 30), status()
    sc = {}
    for r in rows:
        k = f"p{r['prio']}:{r['status']}" + (f":{r['reason']}" if r["reason"] else "")
        sc[k] = sc.get(k, 0) + 1
    return {"tag": tag, "order": "".join(map(str, burst)), "by": sc,
            "p0_rejected": sum(1 for r in rows if r["prio"] == 0 and r["status"] == 429),
            "main_q_status": main_q.result()["status"], "rows": rows}


def p0_only_queue(ex):
    release.clear()
    holders = [ex.submit(call, 1, f"HOLD p0q {i} {time.time_ns()}") for i in range(8)]
    assert wait_state(8, 0), status()
    qs = [ex.submit(call, 0, f"HOLD p0q q{i} {time.time_ns()}") for i in range(8)]
    assert wait_state(8, 8), status()
    extra = call(0, f"[{time.time_ns()}] p0q extra")
    release.set()
    for f in holders + qs:
        f.result()
    assert wait_state(0, 0, 30), status()
    return {"case": "p0_only_queue", "extra_p0": extra, "pass": extra["status"] == 429 and extra["reason"] == "queue_full"}


def main():
    work = prepare()
    mock = TServer(("127.0.0.1", MOCK_PORT), Mock)
    threading.Thread(target=mock.serve_forever, daemon=True).start()
    env = dict(os.environ, SPARK_PROXY_AUDIT_LOG=os.path.join(OUT, "audit.jsonl"))
    proc = subprocess.Popen([f"{VENV}/uvicorn", "proxy:app", "--host", "127.0.0.1", "--port", str(PROXY_PORT)], cwd=work, env=env,
                            stdout=open(os.path.join(OUT, "proxy.log"), "w"), stderr=subprocess.STDOUT)
    try:
        for _ in range(60):
            try:
                status(); break
            except Exception:
                time.sleep(0.5)
        for _ in range(40):
            if status()["concurrency_limit"] == 8:
                break
            time.sleep(0.5)
        assert status()["concurrency_limit"] == 8 and status()["queue_buffer"] == 8, status()
        rnd = random.Random(SEED)
        out = open(os.path.join(OUT, "trials.jsonl"), "w")
        with ThreadPoolExecutor(64) as ex:
            fixed = [p0_only_queue(ex)]
            nb = trial(ex, [1] * 6 + [2] * 6, "no_p0_burst"); nb["case"] = "no_p0_burst"; fixed.append(nb)
            for t in range(TRIALS):
                b = [0] * 6 + [1] * 6 + [2] * 6
                if ORDER == "shuffle":
                    rnd.shuffle(b)
                r = trial(ex, b, f"t{t}")
                out.write(json.dumps(r) + "\n"); out.flush()
        json.dump(fixed, open(os.path.join(OUT, "fixed.json"), "w"), indent=1)
        print("done", TRIALS)
    finally:
        release.set()
        proc.terminate(); proc.wait(timeout=10)
        mock.shutdown()


if __name__ == "__main__":
    main()
