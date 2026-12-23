# TF_DS_NON_BOS_GUARD — targeted runaway-tool-call replay (2026-12-24, written and committed before the run)

Purpose: decide whether the guard makes long agent turns run on calling tools until max_tokens (finish=length), which
is how the ABBA's single tool-DSML leak happened. This is a diagnostic run. It changes NO gate of the ABBA
(`results/nonbos_abba_20261223_2324`, verdict HOLD: quality, the 1 DSML leak in r2_on). That FAIL stays on record.
Amendment 2 is written only after this result, then committed, dual-reviewed, then a full ABBA rerun.

## What the ABBA showed (input, not re-scored)
- r2_on S1 `sess2_80k#10`: prompt 146,259, effort high, max_tokens 3000, finish=length, 47 `read_file src/mod_99.py`
  calls in the content, engine: "streamed tool call 0 ... (1 sent, 0 parsed)" -> raw DSML in content.
- r3_on S1 `sess2_80k#6`: prompt 117,313, finish=length, content empty (reasoning 6,034 chars ran to the cap).
- OFF arms: 0 S1 tool requests ended at length. Same leak shape once before without the guard: abba_1214 r2_1214
  `sess3_120k#29` (262K, length).

## Prefixes (rebuilt offline from rows.jsonl; est_tokens match the recorded run to <= 0.01%)
- A `r2_on sess2_80k` before request #10 (the leak), ~146K tokens.
- B `r3_on sess2_80k` before request #6 (the reasoning-length one), ~117K.
- C `r1_off sess2_80k` before request #7, ~112K (OFF-made history, ended stop).
- D `r4_off sess2_80k` before request #7, ~127K (OFF-made history, ended stop).
Each replay = the original next request (tools, tool_choice auto, effort high, max_tokens 3000, stream, :8889 P1)
plus an explicit seed. Only the corpus nonce differs (same length).

## Protocol
Binaries p27 (b375a3d6 / f386f55d), order r1 OFF -> r2 ON -> r3 ON -> r4 OFF, each arm restarted with its own empty
scratch learn dir. Per arm: md5 + guard-line hard gates, OFF exactness 5/5 vs A0 (p26 served), quiet, then per
prefix: one prime (max_tokens 1) and 16 seeds, 2 in flight (the scenario's long-context cap).
Seeds: r1 OFF and r2 ON use 1..16, r3 ON and r4 OFF use 17..32 (paired ON/OFF per seed). 64 replies per arm,
128 per state. Kill switch: Node 1 MemAvailable < 2.6 GiB for 180 s stops the arm (the arm is then UNVERIFIED).
End: p26 restored and serving, scratch dirs removed.

## Metrics (per reply; tools are active on every reply)
- `length`: finish == length. Split by kind: tool_markup (parsed calls or `invoke name=` in content), content, reasoning.
- `dsml`: DSML marker in content (the ABBA gate's leak).
- `runaway`: the same path called >= 5 times in one reply (parsed calls + raw DSML in content).
Reported per prefix, per arm, pooled per state, with each arm's numbers beside the pool.

## Decision rule (pooled per state, 128 vs 128)
- NOT_SENSITIVE: `length` + `runaway` total across both states is 0. Nothing can be concluded about the guard;
  report it and do not write amendment 2 on this evidence.
- GUARD_RAISES_RUNAWAY: ON `length` count > OFF count with one-sided Fisher exact p < 0.05 AND both ON arms' counts
  >= both OFF arms' counts. Same rule run separately for `runaway` and for tool_markup lengths; any one firing counts.
  Consequence: keep HOLD; the next candidates are the proxy system-prompt route (option 2) or a guard variant.
- NO_DIFFERENCE_DETECTED: sensitive and none of the above fires. Report the observed rates, the difference and the
  95% upper bound on the ON-minus-OFF rate (Newcombe). Consequence: draft amendment 2 (a DSML leak on a reply that
  ended at length with truncated tool markup is counted separately, and it fails only if ON's rate is above the
  control's by the same Fisher rule), commit it, send to Fable 5.2 + Astra 6.3, then rerun the full ABBA.
- `dsml` is reported per arm; a DSML leak on a reply that did not end at length is a FAIL of the guard whatever the
  rates say (that is a parser/format break, not truncation).
- Hard-gate failure (md5, guard lines, OFF exactness) or a killed arm: UNVERIFIED; no conclusion.

Limits stated up front: replies are sampled at T 0.30 with fixed seeds on 4 prefixes from one session; a NO_DIFFERENCE
result bounds the effect only for this shape of request. Concurrency 2 means outputs are not batch-invariant across
arms, so seeds pair the conditions but do not make paired replies identical.
