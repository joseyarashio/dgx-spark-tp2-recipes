# TF_DS_NON_BOS_GUARD isolated A/B — predeclared gates (written and committed before the run)

Candidate: engine fork branch `p27-nonbos-guard` @ d3500ee47b (= served p26 `5e2053e74a` + port of ashhart `bff83f21c`).
Binaries: `out.p27` (rank0 native + rank1 lanes). Served control: p26 (`out.p26`, 2534a882 / 79a3e243).
Runner: `benchmarks/run_nonbos_ab.sh`. Verdict: `benchmarks/nonbos_verdict.py`.

## Arms (one session, same order, same seeds)
- A0 (no restart): p26 as served — 5-type exactness (`run_cutin_resume_probe.py exact`).
- OFF: p27 binaries, guard unset, empty scratch learn dir. Control arm.
- ON: p27 binaries, `TF_DS_NON_BOS_GUARD=1` on both ranks, its own empty scratch learn dir.
- Each arm, in order: restart → quiet → exactness → short-prompt probe (`run_nonbos_probe.py`, 8 seeds + greedy)
  → vision probe → tool-eval-bench Hard Mode (T 0.30, trials 1, seed 42, `--model current`, X-Priority 2)
  → OmniScenario-1h (standard front incl. 30-question bank + full_eval, thinking matrix, main load; SCN_SEED 20261223, S8 on)
  → summary → decode gate `--reps 3` → rank logs saved.
- End: p26 scripts restored and restarted in every case (this is an isolated test; production changes need the owner).

## Hard gates (fail → stop, restore p26)
- H1 build: native + lanes built with `-Dfatbins` x3gm; `strings` finds `TF_DS_NON_BOS_GUARD` in both; md5 live = built on both nodes.
- H2 off-path identity: OFF exactness 5/5 token_sha == A0 (one re-run allowed to rule out a non-deterministic case).
- H3 guard really on: ON arm rank0 and rank1 logs contain `non-bos guard: on`; the pair linked (wire word carries the switch).

## Decision gates (ON vs OFF, same session)
1. Probe sensitivity (positive control): OFF no-system-prompt sampled replies broken ≥ 30% and `hi_nosys_nothink` ≥ 6/8,
   else efficacy = NOT_SENSITIVE (no claim either way).
2. Efficacy: ON `hi_nosys_nothink` 0/8 and greedy ok; ON no-system broken ≤ max(2, 10% of OFF count).
3. Quality (greedy, routing-sensitive): ON 30-question bank ≥ 28/30 and ≥ OFF − 1; failing IDs listed for both.
   tool-eval-bench Hard Mode: ON final_score ≥ OFF − 5 (single trial each; historical spread reported beside it).
   Scenario: S5 vision, S6 needle, S8 fingerprints, M2 effort correctness: ON no worse than OFF by more than 1 item;
   loop shadow ON ≤ OFF + 1; engine failures / DSML leak with tools = 0.
4. Speed: decode gate ON ≥ 95% of OFF on greedy tok/s, MTP acceptance, C2/C4/C8 (a single concurrency level below
   with the rest passing = "not attributed", not a fail — historical C2/C4 per-rep spread is 5–10%); cold prefill 8K/32K
   ON ≥ 95% of OFF; scenario main-load completed ON ≥ OFF − 15% (capacity A/A spread was 11%).
5. Memory: Node 1 / Node 2 MemAvailable min during each scenario reported; ON min ≥ OFF min − 0.3 GiB.
6. Side effects reported, not gated: ASCII prompts answered in CJK (`lang_cjk`), exactness shas that change under ON.

Verdict: ADOPT_CANDIDATE only if 1–5 pass. Otherwise HOLD with the failing items. A single A→B session (no ABBA) —
small speed deltas inside the stated bands are not claims.

## Known limits of this port (stated before the run)
- The Imprint (NVMe learned states) identity is shared by guard on/off builds. Production rollout with the guard on needs
  a new `--learn-dir` (states learned with off routing would be resumed under on routing). The A/B uses empty scratch dirs.
- The DSpark drafter blocks keep their own bias (upstream does the same); MTP acceptance is measured, not assumed.
