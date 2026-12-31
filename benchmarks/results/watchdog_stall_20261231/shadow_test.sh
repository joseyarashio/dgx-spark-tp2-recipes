#!/bin/bash
# SHADOW=1 isolation: every path that would heal in normal mode must NOT run the starter in shadow mode.
W=/home/joseyarashio/dgx-spark-tp2-recipes/scripts/cluster_watchdog.candidate.sh
T=$(dirname $(readlink -f $0)); cd $T
pkill -f "[f]ake.py" 2>/dev/null; python3 fake.py 2>/dev/null & FP=$!; sleep 1
met(){ printf 'tensorfold:requests_running %s\ntensorfold:requests_waiting 0\ntensorfold:generation_tokens_running %s\ntensorfold:prompt_tokens_total %s\ntensorfold:generation_tokens_total 100\ntensorfold:decode_rounds_total %s\n' "$@" > metrics.txt; }
rail(){ mkdir -p ib/$1/ports/1/counters; echo "$2" > ib/$1/ports/1/state; echo "$3" > ib/$1/ports/1/counters/port_xmit_data; }
printf '#!/bin/bash\ntouch %s/fake_start.ran\n' "$T" > fake_start.sh; chmod +x fake_start.sh
run(){ # name shadow extra-env...
  name=$1; sh=$2; shift 2
  rm -rf ib wd.log fake_start.ran health_503 probe_hang state; echo PROD > prodstate; met 1 50 900 400; rail railA "4: ACTIVE" 1000; touch probe_hang; [ -n "${PRE:-}" ] && eval "$PRE"
  env HEALTH_URL=http://127.0.0.1:18899/health METRICS_URL=http://127.0.0.1:18899/metrics CHAT_URL=http://127.0.0.1:18899/v1/chat/completions \
   RANK0_STARTED="echo 2026-12-29T04:00:00Z" LOG=$T/wd.log STATE=$T/state IB_ROOT=$T/ib START=$T/fake_start.sh RESTART_LOCK=$T/lock \
   PROBE_S=3 STALL_S=30 STALL_STEP=2 DEBUG=1 SHADOW=$sh "$@" timeout 120 bash $W
  st=no; [ -e fake_start.ran ] && st=YES
  printf '%-52s shadow=%s starter_ran=%-3s state_written=%s :: %s\n' "$name" $sh $st "$([ -e state ] && echo yes || echo no)" "$(tail -1 wd.log 2>/dev/null | cut -c33-150)"
}
PRE="touch health_503"            run "P1 /health 503"                 0 RANK1_INSPECT="echo running_0_x"
PRE="touch health_503"            run "P1 /health 503"                 1 RANK1_INSPECT="echo running_0_x"
PRE=""                            run "P2a rank1 exited"               0 RANK1_INSPECT="echo exited_0_x"
PRE=""                            run "P2a rank1 exited"               1 RANK1_INSPECT="echo exited_0_x"
PRE="met 0 0 900 400"             run "P2b idle + probe hangs"         0 RANK1_INSPECT="echo running_0_x"
PRE="met 0 0 900 400"             run "P2b idle + probe hangs"         1 RANK1_INSPECT="echo running_0_x"
PRE=""                            run "P2c frozen + probe hangs"       0 RANK1_INSPECT="echo running_0_x" STALL_MODE=heal
PRE=""                            run "P2c frozen, env says heal"      1 RANK1_INSPECT="echo running_0_x" STALL_MODE=heal DRY_RUN=0
PRE="met 0 0 900 400; rm -f probe_hang" run "idle healthy"             1 RANK1_INSPECT="echo running_0_x"
cat probe_count 2>/dev/null | wc -c
kill $FP
