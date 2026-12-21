#!/bin/bash
# chain after the capacity ABBA: recall edge cases v2 (victim corpus), then the final review runner.
H=/home/joseyarashio; B=$H/dgx-spark-tp2-recipes/benchmarks
while systemctl --user is-active -q capacity-abba; do sleep 60; done
sleep 30
JOB=${EDGE_JOB:-} bash $B/run_recall_edges.sh
JOB=${REVIEW_JOB:-} bash $B/run_final_review_p26.sh
