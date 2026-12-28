#!/usr/bin/env bash
# Read-only 48 h heap watch for both ranks (no restart, no served-path change).
# Every 30 min: memtrim_snapshot.py + arena_probe.py on both nodes, the engine /health live counters,
# and the proxy audit row count, appended as one JSON line to $OUT/heap.jsonl.
# Question: is rank1 main-[heap] growth (0.14 -> ~1.4 GiB per 1 h load) bounded working set or a leak?
set -u
B=/home/joseyarashio/dgx-spark-tp2-recipes/benchmarks
W=192.168.10.149
SSH="ssh -o BatchMode=yes -o ConnectTimeout=10"
OUT=${OUT:-$B/results/heap_watch_48h_$(date +%Y%m%d_%H%M)}
N=${N:-96}; STEP=${STEP:-1800}
mkdir -p "$OUT"
scp -q $B/memtrim_snapshot.py $B/arena_probe.py $W:/home/joseyarashio/ || exit 1
AUD=/home/joseyarashio/.cache/spark-proxy-audit/completions.jsonl
for i in $(seq 1 "$N"); do
  a=$(sudo -n python3 $B/memtrim_snapshot.py '[t]ensorfold-native serve' 2>/dev/null || echo null)
  b=$($SSH $W "sudo -n python3 /home/joseyarashio/memtrim_snapshot.py '[t]f-dsv41-lanes'" < /dev/null 2>/dev/null || echo null)
  c=$(sudo -n python3 $B/arena_probe.py '[t]ensorfold-native serve' 2>/dev/null || echo null)
  e=$($SSH $W "sudo -n python3 /home/joseyarashio/arena_probe.py '[t]f-dsv41-lanes'" < /dev/null 2>/dev/null || echo null)
  h=$(curl -s -m5 http://127.0.0.1:8888/health | python3 -c 'import json,sys;d=json.load(sys.stdin);print(json.dumps({"active":d["memory"]["active"],"live":d["live"]}))' 2>/dev/null || echo null)
  r=$(wc -l < "$AUD" 2>/dev/null || echo null)
  rc0=$(docker inspect -f '{{.RestartCount}}' dsv41-rank0 2>/dev/null || echo null)
  rc1=$($SSH $W "docker inspect -f '{{.RestartCount}}' dsv41-rank1" < /dev/null 2>/dev/null || echo null)
  for v in a b c e h; do [ -z "${!v}" ] && printf -v $v null; done
  echo "{\"ts\": $(date +%s), \"i\": $i, \"n1\": $a, \"n2\": $b, \"arena_n1\": $c, \"arena_n2\": $e, \"health\": $h, \"audit_rows\": ${r:-null}, \"restart\": [${rc0:-null}, ${rc1:-null}]}" >> "$OUT/heap.jsonl"
  [ "$i" -lt "$N" ] && sleep "$STEP"
done
touch "$OUT/DONE"
