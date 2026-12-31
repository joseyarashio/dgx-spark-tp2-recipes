#!/bin/bash
# scenario runner for cluster_watchdog.candidate.sh (path 2c) against a fake rank0 + fake sysfs
W=/home/joseyarashio/dgx-spark-tp2-recipes/scripts/cluster_watchdog.candidate.sh
T=$(dirname $(readlink -f $0)); cd $T
pkill -f "[f]ake.py" 2>/dev/null; python3 fake.py 2>/dev/null & FP=$!; sleep 1
met(){ printf 'tensorfold:requests_running %s\ntensorfold:requests_waiting 0\ntensorfold:generation_tokens_running %s\ntensorfold:prompt_tokens_total %s\ntensorfold:generation_tokens_total 100\ntensorfold:decode_rounds_total %s\ntensorfold:request_latency_seconds_count 7\n' "$@" > metrics.txt; }
rail(){ mkdir -p ib/$1/ports/1/counters; echo "$2" > ib/$1/ports/1/state; echo "$3" > ib/$1/ports/1/counters/port_xmit_data; }
reset(){ rm -rf ib wd.log metrics_* health_503 probe_hang probe_count fake_start.ran; met 1 50 900 400
  rail railA "4: ACTIVE" 1000; rail railB "4: ACTIVE" 2000; rail railC "1: DOWN" 0; touch probe_hang; }
printf '#!/bin/bash\ntouch %s/fake_start.ran\n' "$T" > fake_start.sh; chmod +x fake_start.sh
mkdir -p sd; printf '#!/bin/bash\nsleep 8\n' > sd/start-dsv41.sh
go(){ # name expect mutator [extra env]
  name=$1; exp=$2; mut=$3; extra=${4:-}
  reset; [ -n "${PRE:-}" ] && eval "$PRE"
  ( eval "$mut" ) & MP=$!
  t0=$(date +%s.%N)
  env HEALTH_URL=http://127.0.0.1:18899/health METRICS_URL=http://127.0.0.1:18899/metrics CHAT_URL=http://127.0.0.1:18899/v1/chat/completions \
   RANK1_INSPECT="echo running_0_2026-12-29T04:00:00Z" RANK0_STARTED="echo 2026-12-29T04:00:00Z" LOG=$T/wd.log STATE=$T/state \
   IB_ROOT=$T/ib START=$T/fake_start.sh RESTART_LOCK=$T/lock PROBE_S=3 STALL_S=30 STALL_STEP=2 DEBUG=1 STALL_MODE=heal $extra \
   timeout 200 bash $W; rc=$?
  kill $MP 2>/dev/null; wait $MP 2>/dev/null; pkill -f "[s]d/start-dsv41.sh"; pkill -f "[t]ime.sleep(40)"; sleep 0.3
  got=noheal; [ -e fake_start.ran ] && got=heal
  grep -q "WOULD HEAL" wd.log 2>/dev/null && got=would_heal
  v=PASS; [ "$got" = "$exp" ] || v=FAIL
  printf '%s %-58s expect=%-10s got=%-10s rc=%s wall=%.0fs :: %s\n' $v "$name" $exp $got $rc $(echo "$(date +%s.%N) - $t0" | bc) "$(grep -h WATCHDOG wd.log 2>/dev/null | tail -1 | cut -c33-200)"
}
go "S1 frozen + probe hangs -> heal"                       heal       ""
go "S1o same, STALL_MODE=observe -> log only"              would_heal ""  "STALL_MODE=observe"
go "S1p frozen but probe answers -> anomaly, no heal"      noheal     "rm -f probe_hang"
go "S2 active rail A moves at 10s"                         noheal     "sleep 10; echo 1500 > ib/railA/ports/1/counters/port_xmit_data"
go "S2b only rail B moves (single rail traffic)"           noheal     "sleep 10; echo 2001 > ib/railB/ports/1/counters/port_xmit_data"
go "S2c only DOWN rail C moves (ignored) -> heal"          heal       "sleep 10; echo 5 > ib/railC/ports/1/counters/port_xmit_data"
go "S3 decode_rounds moves, rails flat"                    noheal     "sleep 10; met 1 50 900 401"
go "S4 prompt_tokens moves, rails flat"                    noheal     "sleep 10; met 1 50 2948 400"
go "S5 drained to running=0"                               noheal     "sleep 10; met 0 0 900 400"
go "S6 /metrics hangs mid-window (curl -m 5)"              noheal     "sleep 10; touch metrics_hang"
go "S6b /metrics HTTP 500 with full body"                  noheal     "sleep 10; touch metrics_500"
go "S6c /metrics only requests_running (partial)"          noheal     "sleep 10; echo 'tensorfold:requests_running 1' > metrics.txt"
PRE="echo 'tensorfold:requests_running 1' > metrics.txt" go "S6d /metrics partial from the start" noheal ""
go "S7 rail A file removed mid-window"                     noheal     "sleep 10; rm -f ib/railA/ports/1/counters/port_xmit_data"
go "S7b rail A non-numeric mid-window"                     noheal     "sleep 10; echo garbage > ib/railA/ports/1/counters/port_xmit_data"
go "S7c rail A goes DOWN (port set changes)"               noheal     "sleep 10; echo '1: DOWN' > ib/railA/ports/1/state"
PRE="rm -rf ib; rail railC '1: DOWN' 0" go "S7d only DOWN ports discoverable"   noheal ""
PRE="echo 'x' > ib/railA/ports/1/counters/port_xmit_data" go "S7e empty-ish counter at start" noheal ""
go "S8 rail moves at 27s (just inside 30s)"                noheal     "sleep 27; echo 1001 > ib/railA/ports/1/counters/port_xmit_data"
go "S9 'bash .../start-dsv41.sh' appears mid-window"         noheal     "sleep 10; bash sd/start-dsv41.sh"
go "S9b editor with start-dsv41.sh in args (not a restart)" heal      "sleep 2; python3 -c 'import time; time.sleep(40)' start-dsv41.sh"
PRE="echo 4.9 > metrics_delay" go "S10 metrics 4.9 s slow each (window is wall clock)" heal ""
go "S11 STALL_S=0 rejected"                                noheal     "" "STALL_S=0"
go "S11b STALL_STEP=0 rejected"                            noheal     "" "STALL_STEP=0"
go "S11c STALL_S=abc rejected"                             noheal     "" "STALL_S=abc"
go "S12 /health 503 at end: message must not claim 200"    heal       "sleep 25; touch health_503"
grep -h "busy but frozen" wd.log | tail -1 | grep -o "/health now [0-9]*"
# S13 lock held by another heal -> FAILED, start not run
reset; flock lock sleep 60 & LP=$!; sleep 0.5
env HEALTH_URL=http://127.0.0.1:18899/health METRICS_URL=http://127.0.0.1:18899/metrics CHAT_URL=http://127.0.0.1:18899/v1/chat/completions RANK1_INSPECT="echo running_0_x" RANK0_STARTED="echo x" LOG=$T/wd.log STATE=$T/state IB_ROOT=$T/ib START=$T/fake_start.sh RESTART_LOCK=$T/lock PROBE_S=3 STALL_S=30 STALL_STEP=2 STALL_MODE=heal bash $W; echo "S13 lock held: start ran=$([ -e fake_start.ran ] && echo yes || echo no) (expect no) :: $(tail -1 wd.log | cut -c33-140)"; pkill -f "^sleep 60$"; kill $LP 2>/dev/null
# S14 idle engine: path 2b answers, 2c must not run, no log
reset; met 0 0 900 400; rm -f probe_hang
env HEALTH_URL=http://127.0.0.1:18899/health METRICS_URL=http://127.0.0.1:18899/metrics CHAT_URL=http://127.0.0.1:18899/v1/chat/completions RANK1_INSPECT="echo running_0_x" RANK0_STARTED="echo x" LOG=$T/wd.log STATE=$T/state IB_ROOT=$T/ib START=$T/fake_start.sh RESTART_LOCK=$T/lock STALL_MODE=heal timeout 20 bash $W; echo "S14 idle rc=$? log lines=$(cat wd.log 2>/dev/null | wc -l) (expect 0)"
kill $FP
