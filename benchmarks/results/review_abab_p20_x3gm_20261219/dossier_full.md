# Operator position (challenge it)
A1. Release-relevant decode question is settled: same-session ABAB with reps 3 per arm shows x3gm C4 146.13/148.34 vs p20 143.01/148.99 and C8 158.19/157.57 vs 157.31/158.18; greedy and MTP identical. The earlier "C8 always below p20" came from one p20 sample (158.86) and does not hold. The earlier C4 in-run fail (141.97) is inside the observed per-rep spread (p20 r1 reps 142.1-143.3).
A2. 220K needle: x3gm 119.7/120.2 s vs p20 128.2/135.3 s TTFT (cold, 252K tokens), consistent with the round3 A/B cold-prefill gain (+10-13%).
A3. The predeclared DSML rule passed only vacuously (0 vs 0). The probe did not reproduce the no-tools DSML leak on either binary, so the ABAB says nothing about whether x3gm raises the leak rate (28/134 vs 10/220 in OmniScenario S4). The leak question is still open.
A4. Clock share >=2350 MHz varied 51-78% by arm with no binary pattern (r4 x3gm lowest share but highest C4), so the clock-share drop is not x3gm.
A5. Proposed next step: build a reproducer that matches OmniScenario S4 conditions (streaming, no seed, concurrent tools-bearing S1/S3b traffic, N=7), run it ABAB, and only then decide release. Until then: keep x3gm serving (no revert), no release/README update.


# Dossier: same-session ABAB p20 vs p22-x3gm (2026-12-19 17:14-18:32)

## Prior state (from the HOLD review earlier today)
# p22-x3gm final full regression: review synthesis (2026-12-19)

Verdict: HOLD (no revert, no release). Both reviewers (Opus 5.5, Astra) said hold.

Verified facts after review:
- 30-q this run: 28/30, misses math_1_mod, mmlu_6_calc_circuit (full_eval_omniscenario_20261219_1237.json).
- rank1 live lanes md5 b28e5e08 (out.p21x3gm), rank0 72f543f2.
- Decode gate in-run reps 3 FAIL (C4 141.97 < 142.34); idle retest reps 2 PASS (C4 148.34). Different reps and state: not a symmetric clearance.
- C8 on x3gm: 152.62 / 156.89 / 150.92 / 153.32, all below the same-session p20 arm A 158.86 (one sample).
- Governor: board temp = max over thermal_zone*, PANIC 89 C fired while nvidia-smi GPU tmax was 80 C, once at N=0. Clock-share drop cannot be blamed on x3gm GPU heat (x3gm runs had lower GPU temp and power than the p20 rerun).
- NEW (not in dossier): S4 (no tools attached) replies containing raw DSML tool-call markup:
  x3gm 18/67 (this run) and 10/67 (round3 B) = 28/134; 1214-on-p20 runs 5/58, 5/110, 0/52 = 10/220; older history 0-6 per run.
  All on warm (cached-prefix) S4 prompts. Not covered by the DSML gate, which only counts tools-active requests.
  One-sided Fisher x3gm vs 1214-p20: p = 2.3e-06. Cause not attributed (x3gm prefill numerics vs Imprint state learned under p20 vs sampling).
- Burst1 had 5 slow 429s (15-25 s), B had none.


## ABAB design (predeclared before the run)
- Order r1 p20 -> r2 x3gm -> r3 p20 -> r4 x3gm, each arm: restart both ranks, md5 check (p20 f0bf180b/19b96878, x3gm 72f543f2/b28e5e08), TF_DS_X3GM on-lines (x3gm 1/1, p20 0/0), proxy restart, cool to <=50 C, quiet window (0 connections 30 s), then decode gate reps 3 (run_decode_gate.py), no-tools DSML probe, 220K needle (252K prompt tokens, cold). External traffic 0 in every gate (ext 0).
- Rule (abab_verdict.py): KEEP x3gm iff mean(x3gm C4) >= min(p20 C4), mean(x3gm C8) >= min(p20 C8), mean(x3gm DSML leaks) <= max(p20 DSML leaks), all x3gm needles found. Else auto-revert to p20.
- Production Imprint (2498 states at start) shared by all arms; not cleared.

## Runner log
```
2026-12-19 17:14:23 === ABAB p20/x3gm start; live md5 72f543f2/b28e5e08; imprint-1214 states 2498; watchdog timer stopped; n1 3.64 GiB, n2 4.08 GiB; rank0 0 rank1 0 ===
QUIET 30s at 17:14:53
2026-12-19 17:14:53 [r1_p20] restart (p20); n1 3.63 GiB, n2 4.16 GiB
2026-12-19 17:15:56 [r1_p20] start rc=0 in 63s; live md5 f0bf180b/19b96878 (expect f0bf180b/19b96878)
2026-12-19 17:15:57 [r1_p20] x3gm on-lines rank0 0 rank1 0
2026-12-19 17:15:58 [r1_p20] ready; cool 46/47; n1 5.29 GiB, n2 6.62 GiB; rank0 0 rank1 0
QUIET 30s at 17:16:26
2026-12-19 17:20:22 [r1_p20] decode gate rc=0 ({"verdict": "pass", "sweep_prompts_clean": 9, "sweep_greedy_tps": 89.23, "sweep_mtp_accept": 0.7373, "sweep_greedy_min": 82.48, "sweep_greedy_max": 96.91, "c2_agg": 117.6, "c2_streams_ok": true, "c4_agg": 143.01, "c4_streams_ok": true, "c8_agg": 157.31, "c8_st)
QUIET 30s at 17:20:50
2026-12-19 17:30:42 [r1_p20] s4 probe rc=0 SUMMARY r1_p20 {"imprint_old": [0, 48, 48], "own_arm": [0, 48, 48], "cold": [0, 24, 0], "total": [0, 120, null]}
QUIET 30s at 17:31:10
2026-12-19 17:33:19 [r1_p20] needle rc=0 {"status": 200, "found": true, "code": "ZEBRA-040639", "content": "ZEBRA-040639", "ttft": 128.189, "wall": 128.338, "prompt_tokens": 252336, "cached": 0, "min_n1_mem": 4.23, "min_n2_mem": 5.35}
2026-12-19 17:33:20 [r1_p20] crash lines rank0 0 rank1 0; rank0 0 rank1 0; n1 4.23 GiB, n2 5.43 GiB
QUIET 30s at 17:33:50
2026-12-19 17:33:50 [r2_x3gm] restart (x3gm); n1 4.28 GiB, n2 5.49 GiB
2026-12-19 17:34:48 [r2_x3gm] start rc=0 in 58s; live md5 72f543f2/b28e5e08 (expect 72f543f2/b28e5e08)
2026-12-19 17:34:49 [r2_x3gm] x3gm on-lines rank0 1 rank1 1
2026-12-19 17:36:13 [r2_x3gm] ready; cool 49/50; n1 5.55 GiB, n2 6.66 GiB; rank0 0 rank1 0
QUIET 30s at 17:36:42
2026-12-19 17:40:35 [r2_x3gm] decode gate rc=0 ({"verdict": "pass", "sweep_prompts_clean": 9, "sweep_greedy_tps": 89.14, "sweep_mtp_accept": 0.7373, "sweep_greedy_min": 81.82, "sweep_greedy_max": 97.37, "c2_agg": 119.71, "c2_streams_ok": true, "c4_agg": 146.13, "c4_streams_ok": true, "c8_agg": 158.19, "c8_s)
QUIET 30s at 17:41:04
2026-12-19 17:50:46 [r2_x3gm] s4 probe rc=0 SUMMARY r2_x3gm {"imprint_old": [0, 48, 48], "own_arm": [0, 48, 48], "cold": [0, 24, 0], "total": [0, 120, null]}
QUIET 30s at 17:51:15
2026-12-19 17:53:15 [r2_x3gm] needle rc=0 {"status": 200, "found": true, "code": "ZEBRA-040639", "content": "ZEBRA-040639", "ttft": 119.663, "wall": 119.779, "prompt_tokens": 252216, "cached": 0, "min_n1_mem": 4.24, "min_n2_mem": 5.42}
2026-12-19 17:53:16 [r2_x3gm] crash lines rank0 0 rank1 0; rank0 0 rank1 0; n1 4.36 GiB, n2 5.51 GiB
QUIET 30s at 17:53:46
2026-12-19 17:53:46 [r3_p20] restart (p20); n1 4.27 GiB, n2 5.53 GiB
2026-12-19 17:54:44 [r3_p20] start rc=0 in 58s; live md5 f0bf180b/19b96878 (expect f0bf180b/19b96878)
2026-12-19 17:54:45 [r3_p20] x3gm on-lines rank0 0 rank1 0
2026-12-19 17:55:59 [r3_p20] ready; cool 49/50; n1 5.57 GiB, n2 6.72 GiB; rank0 0 rank1 0
QUIET 30s at 17:56:27
2026-12-19 18:00:21 [r3_p20] decode gate rc=0 ({"verdict": "pass", "sweep_prompts_clean": 9, "sweep_greedy_tps": 88.9, "sweep_mtp_accept": 0.7373, "sweep_greedy_min": 82.16, "sweep_greedy_max": 97.08, "c2_agg": 116.84, "c2_streams_ok": true, "c4_agg": 148.99, "c4_streams_ok": true, "c8_agg": 158.18, "c8_st)
QUIET 30s at 18:00:50
2026-12-19 18:10:50 [r3_p20] s4 probe rc=0 SUMMARY r3_p20 {"imprint_old": [0, 48, 48], "own_arm": [0, 48, 48], "cold": [0, 24, 0], "total": [0, 120, null]}
QUIET 30s at 18:11:19
2026-12-19 18:13:35 [r3_p20] needle rc=0 {"status": 200, "found": true, "code": "ZEBRA-040639", "content": "ZEBRA-040639", "ttft": 135.291, "wall": 135.403, "prompt_tokens": 252214, "cached": 0, "min_n1_mem": 4.23, "min_n2_mem": 5.46}
2026-12-19 18:13:36 [r3_p20] crash lines rank0 0 rank1 0; rank0 0 rank1 0; n1 4.36 GiB, n2 5.56 GiB
QUIET 30s at 18:14:05
2026-12-19 18:14:05 [r4_x3gm] restart (x3gm); n1 4.33 GiB, n2 5.48 GiB
2026-12-19 18:15:07 [r4_x3gm] start rc=0 in 62s; live md5 72f543f2/b28e5e08 (expect 72f543f2/b28e5e08)
2026-12-19 18:15:07 [r4_x3gm] x3gm on-lines rank0 1 rank1 1
2026-12-19 18:15:40 [r4_x3gm] ready; cool 50/50; n1 5.56 GiB, n2 6.71 GiB; rank0 0 rank1 0
QUIET 30s at 18:16:08
2026-12-19 18:20:02 [r4_x3gm] decode gate rc=0 ({"verdict": "pass", "sweep_prompts_clean": 9, "sweep_greedy_tps": 89.45, "sweep_mtp_accept": 0.7373, "sweep_greedy_min": 82.3, "sweep_greedy_max": 97.36, "c2_agg": 116.28, "c2_streams_ok": true, "c4_agg": 148.34, "c4_streams_ok": true, "c8_agg": 157.57, "c8_st)
QUIET 30s at 18:20:30
2026-12-19 18:30:18 [r4_x3gm] s4 probe rc=0 SUMMARY r4_x3gm {"imprint_old": [0, 48, 48], "own_arm": [0, 48, 48], "cold": [0, 24, 0], "total": [0, 120, null]}
QUIET 30s at 18:30:47
2026-12-19 18:32:48 [r4_x3gm] needle rc=0 {"status": 200, "found": true, "code": "ZEBRA-040639", "content": "ZEBRA-040639", "ttft": 120.194, "wall": 120.307, "prompt_tokens": 252337, "cached": 0, "min_n1_mem": 4.24, "min_n2_mem": 5.1}
2026-12-19 18:32:49 [r4_x3gm] crash lines rank0 0 rank1 0; rank0 0 rank1 0; n1 4.36 GiB, n2 5.36 GiB
2026-12-19 18:32:49 verdict: VERDICT KEEP x3gm
2026-12-19 18:32:49 x3gm (r4) left serving
{
  "armed_at": "2026-12-19 18:32:49 +0800",
  "boot_id_node1": "93f47229-7aa6-4a30-814b-e9b3a3963af0",
  "boot_id_node2": "e6a7ef73-a14c-4044-ace4-232b93f3d73b",
  "expect": {
    "native_sha256": "fafc2eaeb27eb992a4251769651a2166c394ab5e38544f66795b47521a9bf31c",
    "lanes_sha256": "8b94e00871f5f1fab4312d1564e078106850193de0335c747188a7136198c63e",
    "rank0_sh": "ca284e3b658063e35c777faf67c9ebf64f23f4c7500d3a3ec8a426c5d68f5654",
    "rank1_sh": "a86998eec7a26583c9e8dcab76e56cdf7d5008c626d8b492bb40f95c6a3ca738",
    "start_sh": "56128a18912447bc621c6e797e5386d46408d87d3da572581b1521c2bf268d05",
    "proxy_sha256": "6003532d013978d1e010e723206dbe542fc2a5d494d2756a5e96bc03bf52b6e3",
    "fatbins_concat": "6dc69eae563e3a0e8d6c3c9b3b39b8877e8b355c0d59dfa25108e4e439421b0a"
  }
}
2026-12-19 18:32:50 watchdog timer started; live md5 rank0 72f543f2 rank1 b28e5e08; rank0 0 rank1 0
2026-12-19 18:32:50 === runner exit ===
Triggered job: ABAB p20 vs p22-x3gm 結論 (21a0a9e9a69a)
  Next run: 2026-12-19T21:13:48.582227+08:00
  Ran now: succeeded.

```

## verdict.log
```
r1_p20 {"kind": "p20", "c2": 117.6, "c4": 143.01, "c8": 157.31, "greedy": 89.23, "mtp": 0.7373, "gate": "pass", "c4_reps": [143.3, 143.0, 142.1], "c8_reps": [156.9, 157.9, 157.3], "dsml": 0, "probe_ok": 120, "probe_n": 120, "dsml_by_cond": {"imprint_old": [0, 48, 48], "own_arm": [0, 48, 48], "cold": [0, 24, 0]}, "needle": true, "needle_ttft": 128.189, "needle_min_n1": 4.23}
r3_p20 {"kind": "p20", "c2": 116.84, "c4": 148.99, "c8": 158.18, "greedy": 88.9, "mtp": 0.7373, "gate": "pass", "c4_reps": [147.9, 150.1, 149.0], "c8_reps": [158.8, 158.2, 155.9], "dsml": 0, "probe_ok": 120, "probe_n": 120, "dsml_by_cond": {"imprint_old": [0, 48, 48], "own_arm": [0, 48, 48], "cold": [0, 24, 0]}, "needle": true, "needle_ttft": 135.291, "needle_min_n1": 4.23}
r2_x3gm {"kind": "x3gm", "c2": 119.71, "c4": 146.13, "c8": 158.19, "greedy": 89.14, "mtp": 0.7373, "gate": "pass", "c4_reps": [146.1, 143.4, 148.2], "c8_reps": [158.2, 160.3, 156.2], "dsml": 0, "probe_ok": 120, "probe_n": 120, "dsml_by_cond": {"imprint_old": [0, 48, 48], "own_arm": [0, 48, 48], "cold": [0, 24, 0]}, "needle": true, "needle_ttft": 119.663, "needle_min_n1": 4.24}
r4_x3gm {"kind": "x3gm", "c2": 116.28, "c4": 148.34, "c8": 157.57, "greedy": 89.45, "mtp": 0.7373, "gate": "pass", "c4_reps": [151.6, 148.2, 148.3], "c8_reps": [157.6, 159.6, 157.0], "dsml": 0, "probe_ok": 120, "probe_n": 120, "dsml_by_cond": {"imprint_old": [0, 48, 48], "own_arm": [0, 48, 48], "cold": [0, 24, 0]}, "needle": true, "needle_ttft": 120.194, "needle_min_n1": 4.24}
check c4: x3gm mean 147.24 >= p20 bound 143.01 -> ok
check c8: x3gm mean 157.88 >= p20 bound 157.31 -> ok
check dsml: x3gm mean 0.00 <= p20 bound 0.00 -> ok
VERDICT KEEP x3gm

```

## Clocks per arm (nvidia-smi 2 s, whole arm incl. probe and needle)
r1_p20 n1: samples 521, >=2350MHz 63.0%, median 2372, min 2041, GPU tmax 81C, mean power 54.1W
r1_p20 n2: samples 521, >=2350MHz 62.6%, median 2379, min 2021, GPU tmax 81C, mean power 53.3W
r2_x3gm n1: samples 511, >=2350MHz 69.5%, median 2379, min 2093, GPU tmax 78C, mean power 52.9W
r2_x3gm n2: samples 511, >=2350MHz 69.1%, median 2385, min 2093, GPU tmax 82C, mean power 52.8W
r3_p20 n1: samples 528, >=2350MHz 77.7%, median 2379, min 2158, GPU tmax 80C, mean power 57.2W
r3_p20 n2: samples 528, >=2350MHz 78.6%, median 2392, min 2151, GPU tmax 80C, mean power 55.9W
r4_x3gm n1: samples 514, >=2350MHz 51.4%, median 2366, min 2093, GPU tmax 78C, mean power 50.4W
r4_x3gm n2: samples 514, >=2350MHz 51.6%, median 2379, min 2086, GPU tmax 80C, mean power 49.4W

## No-tools DSML probe source (run_s4_dsml_probe.py)
```python
#!/usr/bin/env python3
"""No-tools DSML leak probe (OmniScenario S4 shape), for same-session ABAB arms.

S4 requests attach no tools, yet p22-x3gm replied with raw `<｜DSML｜ calls>` markup on warm (cached-prefix) prompts
(28/134 vs 10/220 for 1214-on-p20). This probe sends the same request shape in three conditions so an arm comparison
can separate "x3gm prefill numerics" from "stale Imprint states learned under the other binary":
  imprint_old : the S4 SHARED corpora (shared_2000/12000/22000), already learned in the production Imprint
  own_arm     : a corpus unique to this arm (nonce), primed once in this arm, then asked -> cache learned by this binary
  cold        : a fresh corpus per request (no cache)
Every request carries an explicit seed, so the same spec draws the same sample stream in every arm.
No tools, no tool_choice. Through 8889 (proxy), X-Priority 1, concurrency CONC.

usage: run_s4_dsml_probe.py OUT_JSON ARM_TAG [--conc 4]
"""
import argparse, json, random, time
from concurrent.futures import ThreadPoolExecutor
import httpx

P89, P88 = "http://127.0.0.1:8889", "http://127.0.0.1:8888"
DSML = ("<｜DSML｜", "</｜DSML｜", "<tool_call>")
SYS = "You are a senior systems engineer reviewing clustered code."


def code_corpus(tokens, seed):  # identical to run_omni_scenario_1h.code_corpus
    r = random.Random(seed)
    out, n, i = [f"# module {seed}\n"], 0, 0
    while n < tokens:
        name = f"Svc_{seed}_{i}"
        c = (f"class {name}:\n    def __init__(self, cap: int = {r.randint(1, 999)}):\n        self.cap = cap\n        self.items = []\n\n"
             f"    def push(self, x):\n        if len(self.items) >= self.cap:\n            raise OverflowError('{name} full')\n        self.items.append(x)\n\n"
             f"    def drain(self, k: int = {r.randint(1, 64)}):\n        out, self.items = self.items[:k], self.items[k:]\n        return out\n\n")
        out.append(c)
        n += len(c) // 4
        i += 1
    return "".join(out)


def user(prefix, q):
    return f"Codebase:\n```python\n{prefix}\n```\nQuestion: {q}"


def specs(n, seed, tiers, weights):
    r = random.Random(seed)
    return [{"i": i, "tier": r.choices(tiers, weights=weights)[0], "cls": r.randint(1, 50),
             "effort": r.choice(["none", "none", "low", "high"]), "max_tokens": r.choice([256, 384, 512]),
             "seed": 900000 + i} for i in range(n)]


client = httpx.Client(timeout=httpx.Timeout(900.0, connect=10.0))


def send(messages, max_tokens, effort, seed, base=P89):
    body = {"model": "current", "messages": messages, "max_tokens": max_tokens, "reasoning_effort": effort,
            "seed": seed, "stream": False}
    t0 = time.perf_counter()
    try:
        r = client.post(base + "/v1/chat/completions", json=body, headers={"X-Priority": "1"})
        wall = round(time.perf_counter() - t0, 3)
        if r.status_code != 200:
            return {"status": r.status_code, "error": r.text[:200], "wall": wall}
        o = r.json(); ch = o["choices"][0]; m = ch.get("message") or {}
        c = m.get("content") or ""
        u = o.get("usage") or {}
        return {"status": 200, "wall": wall, "finish": ch.get("finish_reason"), "content": c,
                "tool_calls": len(m.get("tool_calls") or []), "dsml": any(x in c for x in DSML),
                "prompt_tokens": u.get("prompt_tokens"), "cached": (u.get("prompt_tokens_details") or {}).get("cached_tokens") or 0,
                "completion_tokens": u.get("completion_tokens")}
    except Exception as e:
        return {"status": None, "error": f"{type(e).__name__}: {str(e)[:200]}", "wall": round(time.perf_counter() - t0, 3)}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("out"); ap.add_argument("arm")
    ap.add_argument("--conc", type=int, default=4)
    ap.add_argument("--n-warm", type=int, default=48)
    ap.add_argument("--n-cold", type=int, default=24)
    a = ap.parse_args()
    nonce = time.time_ns()
    shared = {k: code_corpus(k, f"shared_{k}") for k in (2000, 12000, 22000)}
    own = {k: code_corpus(k, f"own{k}_{a.arm}_{nonce}") for k in (2000, 12000, 22000)}  # independent per tier: a shared prefix lets the 22K prime overrun the 12K kept state
    warm_specs = specs(a.n_warm, 20261219, [2000, 12000, 22000], [35, 40, 25])
    cold_specs = specs(a.n_cold, 20261220, [2000, 12000], [50, 50])
    rows, t_start = [], time.time()

    # prime own-arm corpora in this arm (thinking off, 1 token) so follow-ups hit a cache learned by this binary
    # prime own-arm corpora in this arm, once per (tier, effort): the effort instruction sits early in the rendered
    # prompt (+25 tokens for low/high), so an effort=none prime does not cover thinking requests
    prime, reprime = {}, {}
    for k, p in own.items():
        for e in ("none", "low", "high"):
            prime[f"{k}_{e}"] = send([{"role": "system", "content": SYS}, {"role": "user", "content": user(p, "Reply OK.")}], 1, e, 1, P88)  # direct: the proxy rewrites short no-tools requests to effort none
    time.sleep(5)
    for k, p in own.items():
        for e in ("none", "low", "high"):
            reprime[f"{k}_{e}"] = send([{"role": "system", "content": SYS}, {"role": "user", "content": user(p, "Reply OK.")}], 1, e, 1, P88).get("cached")

    def job(cond, s):
        if cond == "imprint_old":
            p = shared[s["tier"]]
        elif cond == "own_arm":
            p = own[s["tier"]]
        else:
            p = code_corpus(s["tier"], f"cold_{a.arm}_{nonce}_{s['i']}")
        q = f"Analyze class #{s['cls']} and summarize its invariants." if cond != "cold" else "Verify this ephemeral module for bugs."
        r = send([{"role": "system", "content": SYS}, {"role": "user", "content": user(p, q)}], s["max_tokens"], s["effort"], s["seed"])
        return {"cond": cond, **s, **r}

    work = [("imprint_old", s) for s in warm_specs] + [("own_arm", s) for s in warm_specs] + [("cold", s) for s in cold_specs]
    random.Random(7).shuffle(work)  # same interleave in every arm
    with ThreadPoolExecutor(a.conc) as ex:
        for row in ex.map(lambda w: job(*w), work):
            rows.append(row)

    summ = {}
    for cond in ("imprint_old", "own_arm", "cold"):
        rs = [r for r in rows if r["cond"] == cond]
        ok = [r for r in rs if r.get("status") == 200]
        summ[cond] = {"n": len(rs), "ok": len(ok), "dsml": sum(r["dsml"] for r in ok),
                      "warm": sum(1 for r in ok if r["cached"] > 0),
                      "dsml_by_effort": {e: sum(r["dsml"] for r in ok if r["effort"] == e) for e in ("none", "low", "high")},
                      "finish": {f: sum(1 for r in ok if r["finish"] == f) for f in {r["finish"] for r in ok}}}
    ok_all = [r for r in rows if r.get("status") == 200]
    summ["total"] = {"n": len(rows), "ok": len(ok_all), "dsml": sum(r["dsml"] for r in ok_all),
                     "errors": len(rows) - len(ok_all)}
    res = {"arm": a.arm, "nonce": nonce, "t_start": t_start, "wall_s": round(time.time() - t_start, 1),
           "reprime_cached": reprime, "prime": {k: {x: v.get(x) for x in ("status", "prompt_tokens", "cached", "wall")} for k, v in prime.items()},
           "summary": summ, "rows": rows}
    json.dump(res, open(a.out, "w"), indent=1, ensure_ascii=False)
    print("SUMMARY", a.arm, json.dumps({k: (v["dsml"], v["ok"], v.get("warm")) for k, v in summ.items()}))


if __name__ == "__main__":
    main()

```

## Probe results
r1_p20: summary {"imprint_old": {"n": 48, "ok": 48, "dsml": 0, "warm": 48, "dsml_by_effort": {"none": 0, "low": 0, "high": 0}, "finish": {"length": 39, "stop": 9}}, "own_arm": {"n": 48, "ok": 48, "dsml": 0, "warm": 48, "dsml_by_effort": {"none": 0, "low": 0, "high": 0}, "finish": {"length": 45, "stop": 3}}, "cold": {"n": 24, "ok": 24, "dsml": 0, "warm": 0, "dsml_by_effort": {"none": 0, "low": 0, "high": 0}, "finish": {"length": 24}}, "total": {"n": 120, "ok": 120, "dsml": 0, "errors": 0}}; reprime_cached {'2000_none': 2048, '2000_low': 2048, '2000_high': 2048, '12000_none': 14336, '12000_low': 14336, '12000_high': 14336, '22000_none': 26624, '22000_low': 26624, '22000_high': 26624}; finish {('own_arm', 'length'): 45, ('cold', 'length'): 24, ('imprint_old', 'length'): 39, ('imprint_old', 'stop'): 9, ('own_arm', 'stop'): 3}; wall 590.9s
r2_x3gm: summary {"imprint_old": {"n": 48, "ok": 48, "dsml": 0, "warm": 48, "dsml_by_effort": {"none": 0, "low": 0, "high": 0}, "finish": {"stop": 7, "length": 41}}, "own_arm": {"n": 48, "ok": 48, "dsml": 0, "warm": 48, "dsml_by_effort": {"none": 0, "low": 0, "high": 0}, "finish": {"stop": 1, "length": 47}}, "cold": {"n": 24, "ok": 24, "dsml": 0, "warm": 0, "dsml_by_effort": {"none": 0, "low": 0, "high": 0}, "finish": {"length": 24}}, "total": {"n": 120, "ok": 120, "dsml": 0, "errors": 0}}; reprime_cached {'2000_none': 2048, '2000_low': 2048, '2000_high': 2048, '12000_none': 14336, '12000_low': 14336, '12000_high': 14336, '22000_none': 26624, '22000_low': 26624, '22000_high': 26624}; finish {('own_arm', 'length'): 47, ('cold', 'length'): 24, ('imprint_old', 'length'): 41, ('imprint_old', 'stop'): 7, ('own_arm', 'stop'): 1}; wall 582.2s
r3_p20: summary {"imprint_old": {"n": 48, "ok": 48, "dsml": 0, "warm": 48, "dsml_by_effort": {"none": 0, "low": 0, "high": 0}, "finish": {"stop": 7, "length": 41}}, "own_arm": {"n": 48, "ok": 48, "dsml": 0, "warm": 48, "dsml_by_effort": {"none": 0, "low": 0, "high": 0}, "finish": {"stop": 5, "length": 43}}, "cold": {"n": 24, "ok": 24, "dsml": 0, "warm": 0, "dsml_by_effort": {"none": 0, "low": 0, "high": 0}, "finish": {"length": 24}}, "total": {"n": 120, "ok": 120, "dsml": 0, "errors": 0}}; reprime_cached {'2000_none': 2048, '2000_low': 2048, '2000_high': 2048, '12000_none': 14336, '12000_low': 14336, '12000_high': 14336, '22000_none': 26624, '22000_low': 26624, '22000_high': 26624}; finish {('own_arm', 'length'): 43, ('cold', 'length'): 24, ('imprint_old', 'length'): 41, ('imprint_old', 'stop'): 7, ('own_arm', 'stop'): 5}; wall 600.2s
r4_x3gm: summary {"imprint_old": {"n": 48, "ok": 48, "dsml": 0, "warm": 48, "dsml_by_effort": {"none": 0, "low": 0, "high": 0}, "finish": {"stop": 8, "length": 40}}, "own_arm": {"n": 48, "ok": 48, "dsml": 0, "warm": 48, "dsml_by_effort": {"none": 0, "low": 0, "high": 0}, "finish": {"length": 48}}, "cold": {"n": 24, "ok": 24, "dsml": 0, "warm": 0, "dsml_by_effort": {"none": 0, "low": 0, "high": 0}, "finish": {"length": 24}}, "total": {"n": 120, "ok": 120, "dsml": 0, "errors": 0}}; reprime_cached {'2000_none': 2048, '2000_low': 2048, '2000_high': 2048, '12000_none': 14336, '12000_low': 14336, '12000_high': 14336, '22000_none': 26624, '22000_low': 26624, '22000_high': 26624}; finish {('own_arm', 'length'): 48, ('cold', 'length'): 24, ('imprint_old', 'length'): 40, ('imprint_old', 'stop'): 8}; wall 587.8s

## OmniScenario S4 no-tools DSML leak history (all runs with the field; binary per run name: p19/p20 engines, 1017/1214 checkpoints, x3gm = p22)
11-15 15:07 omni_scenario_pilot_20261115: 0/12
11-15 16:00 omni_scenario_1h_20261115: 3/52
11-15 17:36 queue2_memprobe_20261115/scenario: 2/17
11-15 19:33 scenario_planA_20261115/pilot: 0/11
11-15 20:17 scenario_planA_20261115/scenario: 4/52
11-15 23:09 cache2g_20261115/scenario: 5/71
11-16 13:21 so_stage_20261116/scenario: 5/75
11-16 14:51 s7_split_20261116/arm_B/scenario: 5/65
11-16 15:57 s7_split_20261116/arm_C/scenario: 4/60
11-18 19:25 p19_fill_uaf_20261118/scenario: 3/74
11-22 13:50 p19_fullreg_20261122_1257/scenario: 6/58
12-05 23:19 p20_fullreg_20261205_2230/scenario: 4/67
12-15 12:41 fullreg_1214_rerun_20261215_1149/scenario: 0/52
12-15 14:30 abba_1214_20261215_1332/r1_1017/scenario: 5/59
12-15 16:43 abba_1214_20261215_1332/r2_1214/scenario: 5/110
12-15 17:51 abba_1214_20261215_1332/r2_1017/scenario: 1/58
12-18 21:24 round1_p21pred_20261218_2005/b_p21/scenario: 5/58
12-19 05:55 round3_x3gm_20261219/s3/b_x3gm/scenario: 10/67
12-19 13:28 p22_x3gm_fullreg_20261219_1236/scenario: 18/67
Note: abba r2_1214 file holds two 1214-on-p20 runs (r2+r3, 0/54 and 5/56) because of the bash loop-variable bug.

## OmniScenario S4 request (the one that leaks)
```python
SHARED = {k: code_corpus(k, f"shared_{k}") for k in (2000, 12000, 22000)}


def s4():
    hit = rnd.random() < 0.56
    tier = rnd.choices([2000, 12000, 22000], weights=[35, 40, 25])[0]
    if hit:
        prefix = SHARED[tier]
        q = f"Analyze class #{rnd.randint(1, 50)} and summarize its invariants."
    else:
        salt = "".join(rnd.choices(string.ascii_letters, k=24))
        prefix = code_corpus(min(tier, 12000), salt)
        q = "Verify this ephemeral module for bugs."
    r = chat({"messages": [{"role": "system", "content": "You are a senior systems engineer reviewing clustered code."},
                           {"role": "user", "content": f"Codebase:\n```python\n{prefix}\n```\nQuestion: {q}"}],
              "max_tokens": rnd.choice([256, 384, 512]), "reasoning_effort": rnd.choice(["none", "none", "low", "high"])},
             priority=rnd.choice([1, 1, 2]), scenario="S4", tag="hit" if hit else "low")
    return record(r, valid=valid(r, allow_length=True))


```
chat(): streaming SSE through 8889 with stream_options include_usage, X-Priority as given, no seed (engine TF_SEED_RANDOM=1, temperature 0.30 top_p 0.95 top_k 20 server defaults). Main load runs N=7 closed loop mixing S1 (multi-turn agent sessions WITH tools, 100K-200K contexts), S2 (forced tool read_file), S3a/S3b, S4, S5 vision, S6, S7 cancels; about 30% of all main-load rows carry tools.

## p22 fullreg S4 breakdown (x3gm, 18/67 leaks)
- leaks by (tag,tier): {('hit', 12): 4, ('hit', 2): 2, ('hit', 22): 4, ('low', 12): 4, ('low', 2): 4}; all by (tag,tier): {('hit', 12): 22, ('hit', 2): 6, ('hit', 22): 13, ('low', 12): 16, ('low', 2): 10}
- leaks by effort {'high': 3, 'low': 1, 'none': 14}; all {'high': 14, 'low': 13, 'none': 40}
- leaks by priority {1: 9, 2: 9}; all {1: 45, 2: 22}
- leaks warm 18/18; all warm 63/67
- leak finish {'stop': 18}; leak completion tokens [56, 58, 60, 62, 62, 63, 66, 73, 73, 73, 75, 77, 81, 83, 85, 127, 141, 216]
- 'low' tag prompts are warm too: the scenario RNG seed is the default 20261115 in every run, so the 'salted' corpora repeat across runs and the production Imprint already holds them (cached 2048 / 14336 observed; 3 of 26 cold). So in the scenario nearly all S4 prompts resume from Imprint states learned in EARLIER runs, under whichever binary served then - the same situation as the probe's imprint_old condition.
- leaked tool names across x3gm runs: bash 22, read_file 7, grep 4 (tools from the TOOLS list used by S1/S3b, never sent with S4)

Leak examples (content heads):
I need to look at the actual class #23 in the codebase. Let me read it directly.

<｜DSML｜ calls>
<｜DSML｜ invoke name="bash">
<｜DSML｜ parameter name="command" string="true">ls -la; echo "---"; find . -maxdepth 2 -name '*.py' | head -50</｜DSML｜ parameter>
</｜DSML｜ invoke>
</｜DSML｜ calls>
---
I'll look at the file to find class #23 and its invariants.

<｜DSML｜ calls>
<｜DSML｜ invoke name="read_file">
<｜DSML｜ parameter name="path" string="true">src/queue.py</｜DSML｜ parameter>
</｜DSML｜ invoke>
</｜DSML｜ calls>
---
I'll analyze class #6 in the provided code. Let me look at the class definitions carefully.

<｜DSML｜ calls>
<｜DSML｜ invoke name="read_file">
<｜DSML｜ parameter name="path" string="true">src/queue.py</｜DSML｜ parameter>
</｜DSML｜ invoke>
</｜DSML｜ calls>

## Differences probe vs OmniScenario S4 (operator's list, may be incomplete)
- probe: non-stream; explicit per-request seed; conc 4; no other traffic (no tools-bearing requests in flight); quiet idle start; Imprint shared corpora are the same SHARED strings.
- scenario: streaming; random seed; N=7 mixed load with ~30% tools-bearing requests and 100K-200K S1 sessions in flight; MemAvailable lower; Imprint/prompt-cache churn.
- In p22 fullreg 17/18 leaking S4 rows had >=1 tools-bearing request in flight at start, but so did 49/49 non-leaking rows (mean in-flight tools requests 2.44 vs 2.86): co-running tools traffic alone does not separate them.
- Probe got 0 leaks on BOTH binaries over 480 requests (192 warm per binary), while every scenario run since 11-15 leaked 0-6/52-75 on older binaries. So the probe does not reproduce the leak condition at all; the DSML rule in the verdict had no discriminating power.
