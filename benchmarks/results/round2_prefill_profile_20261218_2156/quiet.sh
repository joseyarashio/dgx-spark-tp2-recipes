#!/bin/bash
# wait for 30 s quiet: :8888 live.connections==0 and proxy active_running==0, waiting_in_queue==0 (max 10 min)
q=0; for i in $(seq 1 300); do
  c=$(curl -s -m 3 localhost:8888/health | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d["live"]["connections"], d["live"]["waiting"])' 2>/dev/null)
  p=$(curl -s -m 3 http://127.0.0.1:8889/proxy/status | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d["active_running"], d["waiting_in_queue"])' 2>/dev/null)
  if [ "$c" = "0 0" ] && [ "$p" = "0 0" ]; then q=$((q+2)); else q=0; echo "busy health=[$c] proxy=[$p] $(date +%T)"; fi
  [ $q -ge 30 ] && { echo "QUIET 30s at $(date +%T)"; exit 0; }
  sleep 2
done; echo "NO QUIET WINDOW"; exit 1
