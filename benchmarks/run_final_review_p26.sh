#!/bin/bash
# Final external review of p26 (Fable 5.2 + Astra 6.3), started after the capacity ABBA finishes. Builds the dossier from
# the result files, runs both reviewers, commits the reviews. Read-only for serving.
set -u
H=/home/joseyarashio; B=$H/dgx-spark-tp2-recipes/benchmarks
sleep 120; while systemctl --user is-active -q recall-edges || systemctl --user is-active -q capacity-abba || systemctl --user is-active -q recall-edges2; do sleep 60; done
D=$B/results/review_p26_final_$(date +%Y%m%d)
mkdir -p $D; cd $D
cp $B/results/review_p25_g3_20261221/run_review.py .
E=$(ls -td $B/results/recall_edges_* | head -1); C=$(ls -td $B/results/capacity_abba_p23_p26_* | head -1); S=$B/results/p26_stage_20261221_1414
python3 - "$D" "$E" "$C" "$S" <<'PY'
import sys, subprocess, json, glob, os
d, e, c, s = sys.argv[1:]
def rd(p, n=None):
    try: t = open(p, errors="replace").read()
    except Exception as x: return f"(missing: {p})"
    return t if n is None else t[-n:]
sh = lambda cmd: subprocess.run(cmd, shell=True, capture_output=True, text=True).stdout
diff = sh("cd ~/TensorFold-p20 && git diff 668e255858 5e2053e74a -- zig/src/families/dsv41/ | head -c 12000")
stat = sh("cd ~/TensorFold-p20 && git diff --stat 262249bf38 5e2053e74a -- zig/src/families/dsv41/ && git log --oneline 262249bf38..5e2053e74a -- zig/src/families/dsv41/lanes.zig zig/src/families/dsv41/prompt2d.zig")
prev = {k: rd(f"/home/joseyarashio/dgx-spark-tp2-recipes/benchmarks/results/review_p25_g3_20261221/{k}") for k in ("anthropic_claude-fable-5-2.md", "gpt-6.3-astra.md")}
doc = f"""# p26 final review dossier (Imprint recall fix, fork release decision)

## 0. Decisions already made by the owner
- Release is fork-only (joseyarashio/TensorFold + dgx-spark-tp2-recipes): upstream ashhart/TensorFold has no families/dsv41 and no
  disk-recall path for DeepSeek; the bug and the fix exist only in the fork (commit 262249bf38 introduced the recall).
- Item 'incident assessment' (p20-p23 likely served contaminated answers) is the owner's separate decision; not in scope.

## 1. Your previous review (p25 G3 amendment) — check each condition
### Fable 5.2
{prev['anthropic_claude-fable-5-2.md']}
### Astra 6.3
{prev['gpt-6.3-astra.md']}

## 2. What was done since
- Gates amendment 2 (fe697e0) and 3 (ee4b5f5): {rd('/home/joseyarashio/dgx-spark-tp2-recipes/benchmarks/gates/p25_predeclared_gates.md')[-5200:]}
- Two count-aligned reruns of p25 (results p25_rerun_20261221_1153 / _1228): rerun 1 failed on (d) UNVERIFIED (drain probe forced no
  eviction: RAM cache not full), rerun 2 failed at 2 points where rank 1 held ONE FEWER than rank 0 (in-flight keep); both restored p24.
- Engine 5e2053e74a adds 'own' log lines (rank 0 keep/drop by id; rank 1 keep/load/drop by id); scorer g3_ids.py (synthetic test: clean
  PASS, injected leak FAIL).

## 3. p26 stage (all hard gates) — runner.log
{rd(s + '/runner.log')}
gates.txt: {rd(s + '/gates.txt')}
g3.json: {rd(s + '/g3.json')}
main_gates.json: {rd(s + '/main_gates.json')}
G6 watchdog journal: {rd(s + '/g6_watchdog.txt')}
G6 rank0 lines captured: {rd(s + '/g6_rank0_lines.txt') or '(none: auto-heal recreated the containers before capture)'}

## 4. Edge cases (R2) — {os.path.basename(e)}
runner.log: {rd(e + '/runner.log')}
verdict: {rd(e + '/verdict.log')}
per case (first 1500 chars each):
""" + "\n".join(f"### {os.path.basename(f)}\n{rd(f)[:1500]}" for f in sorted(glob.glob(e + '/*_*.log')) if not f.endswith('_seed.log') and 'start_' not in f and 'runner' not in f) + f"""

## 5. Capacity ABBA p23 vs p26 (R4) — {os.path.basename(c)}
runner.log: {rd(c + '/runner.log')}
verdict.json: {rd(c + '/verdict.json')}

## 6. Engine change list (fork, dsv41 family)
{stat}
### diff 668e255858..5e2053e74a (ownership log)
```diff
{diff}
```
## 7. Proposed release
- tag v2b2-p26-recallfix on recipes (README section 'Imprint recall fix: p20 -> p26') and dgx-spark-tp2-p26-recallfix on the fork
  branch p23-recallfix @ 5e2053e74a; known limits listed in README (in-flight request dropped on rank loss; link loss detected only by
  the 5 min watchdog; rank 0 exit path after rank 1 kill not captured; pre-p25 Imprint relearned).
"""
open(d + "/dossier.md", "w").write(doc)
open(d + "/position.md", "w").write("# Operator position\np26 passed every predeclared hard gate (amendment 3), edge cases and capacity A/B as reported; propose fork release tags with the README's known limits.\n")
open(d + "/prompt.txt", "w").write("""You are an independent reviewer for a production LLM serving cluster (two DGX Spark GB10, DeepSeek-V4.1-Flash TP=2, native Zig engine, fork-only disk prompt-cache recall). You reviewed the earlier steps of this fix. Decide whether p26 can be released (fork tags), held, or reverted.
Rules: use only dossier facts; write 'unverified' + the exact file/command that would settle anything missing. Check each of your previous conditions one by one (met / not met / partly, with evidence). Examine: the id-based ownership gate (is it sound, what can it miss), the edge-case results and their positive control (sensitive or not), the capacity A/B (confounders: empty scratch Imprint, ordering, A/A), the G6 drill (is 359 s recovery and an unlogged rank 0 exit acceptable for release, with the known limit stated), and the README limits. Anything explained away too quickly in either direction.
Output: first line one of RELEASE / RELEASE_WITH_CONDITIONS / HOLD / REVERT. Then numbered findings with severity (blocker / should / nit) and evidence. English, concise, no tables.
""")
print(len(doc))
PY
timeout 1700 python3 run_review.py > run.log 2>&1
cd $H/dgx-spark-tp2-recipes
git add -f $D/*.md $D/*.txt $D/run_review.py $D/run.log 2>/dev/null
git commit -q -m "Final external review of p26 (Fable 5.2 + Astra 6.3): $(head -1 $D/anthropic_claude-fable-5-2.md | cut -c1-60) / $(head -1 $D/gpt-6.3-astra.md | cut -c1-60)" && git push -q origin main
[ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> $D/run.log 2>&1
