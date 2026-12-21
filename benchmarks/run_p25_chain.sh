#!/bin/bash
# chain: p25 main-load rerun (amended G3, gates af3f045) -> if p25 left serving, recall edge cases on p25.
H=/home/joseyarashio; B=$H/dgx-spark-tp2-recipes/benchmarks; cd $B
JOB= MAIN_ONLY=p25_stage_20261221_1052 bash $B/run_p25_stage.sh
D=$(ls -td $B/results/p25_stage_main_* | head -1)
if grep -q "p25 left serving" $D/runner.log; then
  sleep 60
  JOB=${JOB:-} bash $B/run_recall_edges.sh
else
  echo "$(date '+%F %T') p25 rerun did not pass; edge cases skipped" >> $D/runner.log
  [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$D/runner.log" 2>&1
fi
