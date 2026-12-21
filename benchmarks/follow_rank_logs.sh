#!/bin/bash
# Timestamped rank logs across container restarts (docker logs -t), for the P0-vs-recall analysis (review item 5).
# Runs until $1/DONE exists. Output: $1/ts_rank0.log, $1/ts_rank1.log (filtered to recall/restore/cache lines).
D=$1
W=joseyarashio@10.100.184.1
F='restore [0-9]+ tokens|from disk|tokens to disk|prompt cache: [0-9]+ tokens, resumed|could not read back|could not restore|forgot a learned state|follower could not|rank1_held|follow_refused|kept state|lane link|wire version'
( while [ ! -e "$D/DONE" ]; do docker logs -f -t --since "$(date -u +%Y-%m-%dT%H:%M:%S)" dsv41-rank0 2>&1 | grep --line-buffered -E "$F" >> "$D/ts_rank0.log"; sleep 2; done ) &
( while [ ! -e "$D/DONE" ]; do ssh -o BatchMode=yes $W "docker logs -f -t --since \$(date -u +%Y-%m-%dT%H:%M:%S) dsv41-rank1 2>&1" < /dev/null | grep --line-buffered -E "$F" >> "$D/ts_rank1.log"; sleep 2; done ) &
while [ ! -e "$D/DONE" ]; do sleep 20; done
sleep 5; kill $(jobs -p) 2>/dev/null; pkill -P $$ 2>/dev/null
