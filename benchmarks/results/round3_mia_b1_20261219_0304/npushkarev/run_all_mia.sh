#!/bin/bash
# copy of npushkarev-baseline-20261218/run_all.sh with label mia-b1 (model id DeepSeek-V4.1-Flash-1214-TF is served by Mia)
cd "$(dirname "$0")"
export BENCH_LABEL=mia-b1 BENCH_OUT_DIR=$PWD
echo "START $(date)"
echo "### quality_gate"; timeout 1800 python3 quality_gate_1214.py --label mia-b1 --out quality_gate.json > qg.log 2>&1; echo "rc=$?"
echo "### perf_intel"; timeout 3600 python3 perf_intel_bench.py > perf.log 2>&1; echo "rc=$?"
echo "### prefill_ab"; timeout 1800 python3 bench_prefill_fp8_ab.py --label mia-b1 --salt $(date +%s) --out prefill_ab.json > prefill.log 2>&1; echo "rc=$?"
echo "### stress_100k"; timeout 1800 python3 stress_100k_needle.py http://127.0.0.1:8888 > stress100k.log 2>&1; echo "rc=$?"
echo "DONE $(date)"
