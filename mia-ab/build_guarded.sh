#!/bin/bash
# Run build_engine.sh on Node2 (more free RAM than Node1 while prod serves) with a RAM guard:
# the build container is stopped at once if host MemAvailable < GUARD_GIB (rank1 must never be squeezed).
set -uo pipefail
STEP=${1:-serve}
GUARD_GIB=${GUARD_GIB:-3.0}
NAME=mia-build-$STEP
W=/home/joseyarashio/mia-ab
( while sleep 2; do
    docker inspect "$NAME" >/dev/null 2>&1 || { [ -f "$W/build/logs/.started-$STEP" ] && exit 0; continue; }
    a=$(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo)
    if awk -v a="$a" -v g="$GUARD_GIB" 'BEGIN{exit !(a < g)}'; then
      echo "GUARD: MemAvailable $a < $GUARD_GIB GiB -> docker stop $NAME" | tee -a "$W/build/logs/guard.log"
      docker stop -t 2 "$NAME" >/dev/null 2>&1; exit 0
    fi
  done ) &
GPID=$!
touch "$W/build/logs/.started-$STEP"
BUILD_NAME=$NAME "$W/build/build_engine.sh" "$STEP"; rc=$?
kill $GPID 2>/dev/null; rm -f "$W/build/logs/.started-$STEP"
exit $rc
