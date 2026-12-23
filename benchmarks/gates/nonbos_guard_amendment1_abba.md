# TF_DS_NON_BOS_GUARD — amendment 1 (2026-12-23, written and committed before the ABBA run it applies to)

Applies to: `benchmarks/run_nonbos_abba.sh` / `benchmarks/nonbos_abba_verdict.py` and later runs.
Does NOT change the recorded result of `results/nonbos_ab_20261223_1933` (verdict HOLD: quality, speed, memory). That
FAIL stays on record.

## Why
1. S5 vision rule was wrong. Gate 3 compared raw counts ("ON no worse than OFF by more than 1 item"). S5 is a timed
   main-load scenario, so the number of S5 requests differs between arms (OFF 74, ON 60). 60/60 vs 74/74 (both 100%)
   failed the rule only because fewer S5 requests were drawn. Same flaw applies to S6 (needle) by construction.
2. Cold prefill 8K (2432.5 -> 2201.4 tok/s, 90.5%) and Node 2 MemAvailable min (4.48 -> 3.93 GiB, -0.55) failed from
   ONE sample each in a single OFF->ON session. Neither is attributed; order and state effects cannot be separated
   without an ABBA.

## Post-hoc rescore of nonbos_ab_20261223_1933 (post hoc only, not a PASS)
- S5 under rule A1 below: OFF 74/74 = 100%, ON 60/60 = 100% -> would pass. S6: 5/6 vs 6/7 -> would pass.
- With S5 fixed, quality items would all pass; speed (cold 8K) and memory (Node 2) still fail. Hence the ABBA.

## A1 rate rule for timed scenarios (S5, S6)
ON pass if ON_ok/ON_n >= OFF_ok/OFF_n - 1/min(ON_n, OFF_n) (i.e. at most one item's worth of rate). In the ABBA the
rates are pooled per binary state (OFF arms summed, ON arms summed).

## A2 ABBA protocol
Order r1 OFF -> r2 ON -> r3 ON -> r4 OFF, same p27 binaries (b375a3d6 / f386f55d), every arm restarted, every arm its
own EMPTY scratch learn dir, same seeds. Per arm:
restart -> quiet -> exactness (5 types) -> short-prompt probe (8 seeds + greedy) -> vision probe (4 synthetic
challenges, PIL now installed) -> cold prefill reps (8K x5, 32K x3, unique prompts, idle-gated, :8888) -> 3 min idle ->
mem_sampler 1 s on both nodes + OmniScenario main load only (SCN_MAIN_ONLY=1, 20 min, SCN_SEED 20261225, S8 on)
-> 60 s tail -> decode gate --reps 3 -> rank logs.
Not repeated (passed in 1933 and not in question): 30-question bank, tool-eval Hard Mode, thinking matrix M2.

## A3 ABBA gates (all from the ABBA data; "mean" = mean of the two arms of one state)
- Hard: OFF arms exactness 5/5 == A0 (p26 served); ON arms `non-bos guard: on` on both ranks; md5 live == p27.
- Efficacy: both ON arms hi_nosys_nothink 0/8 and greedy ok, no-system broken <= max(2, 10% of the OFF arm mean).
  Positive control: both OFF arms hi_nosys_nothink >= 6/8, else NOT_SENSITIVE.
- Correctness every arm: S8 fingerprint wrong 0, engine failures 0, DSML leak with tools 0; vision probe 4/4 (reported).
- S5/S6: rule A1 on pooled rates.
- Cold prefill: per arm median of the reps; ON mean >= 95% of OFF mean for 8K and for 32K. The A/A spread
  (|r1 - r4|, |r2 - r3|) is reported beside it; if ON mean < 95% of OFF mean but the gap is inside the A/A spread,
  the item is "not attributed" (not a fail) only when the ON arms do not BOTH sit below BOTH OFF arms.
- Memory per node (mem_sampler, scenario window): COSTS_MEMORY if both ON arms' MemAvailable min AND median are below
  both OFF arms'. Gate fails on a node only if COSTS_MEMORY and (mean OFF min - mean ON min) > 0.3 GiB.
  Effect on min and median and the A/A spread reported.
- Decode gate: ON mean >= 95% of OFF mean on greedy tok/s and MTP acceptance; C2/C4/C8 same, a single concurrency
  level below with the rest passing = "not attributed".
- Capacity: main-load completed ON mean >= 85% of OFF mean.
- Side effects reported only: lang_cjk (q_mark answered in Chinese), exactness shas that change under ON.

Verdict: ADOPT_CANDIDATE if every A3 gate passes -> next step is the Fable 5.2 + Astra 6.3 dual review, then a
production window (new --learn-dir, 1 h full regression). Otherwise HOLD with the failing items.
Serving: p26 restored at the end in every case; scratch dirs deleted.
