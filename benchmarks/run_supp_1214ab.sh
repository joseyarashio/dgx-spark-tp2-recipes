#!/bin/bash
# Supplementary probes (correctness / loop / vision) against whatever is serving now. usage: supp_probes.sh LABEL
set -u
L=$1
B=/home/joseyarashio/dgx-spark-tp2-recipes/benchmarks
OUT=$B/results/supp_1214ab_$L
mkdir -p "$OUT"; cd "$B"
echo "$(date '+%F %T') start $L model=$(curl -s localhost:8888/health | python3 -c 'import sys,json;print(json.load(sys.stdin)["model"])')" | tee "$OUT/runner.log"
python3 run_tokenmap_probe.py > "$OUT/tokenmap.txt" 2>&1; echo "tokenmap rc=$? $(tail -1 $OUT/tokenmap.txt)" | tee -a "$OUT/runner.log"
python3 ../scripts/vision_probe.py > "$OUT/vision.txt" 2>&1; echo "vision rc=$?" | tee -a "$OUT/runner.log"
ARMS='[{"name":"t0.30","temperature":0.3,"top_p":0.95,"top_k":20}]' N_LOWMED=48 N_AGENT=0 CONC=4 OUT="$OUT/loop_ab.jsonl" \
  timeout 90m python3 run_loop_ab.py > "$OUT/loop_ab.log" 2>&1
python3 run_loop_ab.py --summary "$OUT/loop_ab.jsonl" > "$OUT/loop_summary.txt" 2>&1
echo "loop: $(cat $OUT/loop_summary.txt | tail -2)" | tee -a "$OUT/runner.log"
touch "$OUT/DONE"
