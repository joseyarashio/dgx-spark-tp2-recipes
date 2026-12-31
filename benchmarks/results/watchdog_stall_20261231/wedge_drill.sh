#!/bin/bash
# Live drill: SIGSTOP rank1 (container stays "running") mid-decode; run cluster_watchdog.candidate.sh in observe
# mode with production defaults; sample /health, /metrics, RoCE xmit at 0.2 s; SIGCONT; check recovery.
set -u
D=$(dirname $(readlink -f $0)); OUT=$D/wedge_drill; mkdir -p $OUT; cd $OUT
W=/home/joseyarashio/dgx-spark-tp2-recipes/scripts/cluster_watchdog.candidate.sh
N2="ssh -o BatchMode=yes joseyarashio@192.168.10.149"
ts(){ date '+%T.%3N'; }
echo "$(ts) start; rank1 $($N2 docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1)" | tee runner.log
python3 - > sampler.log 2>&1 <<'PY' &
import time,urllib.request,json
H=["/sys/class/infiniband/rocep1s0f0/ports/1/counters/port_xmit_data","/sys/class/infiniband/roceP2p1s0f0/ports/1/counters/port_xmit_data"]
t0=time.time()
while time.time()-t0<330:
    x=sum(int(open(p).read()) for p in H)
    try: h=urllib.request.urlopen("http://127.0.0.1:8888/health",timeout=2).status
    except Exception as e: h=repr(e)[:30]
    try:
        m=urllib.request.urlopen("http://127.0.0.1:8888/metrics",timeout=2).read().decode()
        r=[l.split()[1] for l in m.splitlines() if l.startswith("tensorfold:requests_running ")][0]
        g=[l.split()[1] for l in m.splitlines() if l.startswith("tensorfold:generation_tokens_running ")][0]
    except Exception as e: r=g=repr(e)[:30]
    print(f"{time.time()-t0:.1f} x={x} health={h} running={r} gen={g}",flush=True); time.sleep(0.2)
PY
SP=$!
curl -s -m 600 localhost:8888/v1/chat/completions -H 'Content-Type: application/json' -d '{"model":"current","messages":[{"role":"user","content":"Write a very long story about a lighthouse keeper, at least 6000 words."}],"max_tokens":6000,"temperature":0.3,"chat_template_kwargs":{"enable_thinking":false}}' -w '\nHTTP %{http_code} %{time_total}s\n' > victim.out 2>&1 &
VP=$!
sleep 12
echo "$(ts) SIGSTOP rank1" | tee -a runner.log; $N2 docker kill -s STOP dsv41-rank1 >/dev/null
sleep 2
echo "$(ts) rank1 state while stopped: $($N2 docker inspect -f '{{.State.Status}}_{{.RestartCount}}' dsv41-rank1)" | tee -a runner.log
# candidate with production defaults, observe mode, real log separate
( time env LOG=$OUT/wd_candidate.log STATE=$OUT/wd_state DEBUG=1 STALL_MODE=observe bash $W ) > wd_run.out 2>&1
echo "$(ts) candidate exit $? : $(tail -2 wd_candidate.log)" | tee -a runner.log
echo "$(ts) SIGCONT rank1" | tee -a runner.log; $N2 docker kill -s CONT dsv41-rank1 >/dev/null
# recovery: does the victim finish, does a fresh request answer?
for i in $(seq 1 18); do
  c=$(curl -s -m 10 -o /dev/null -w '%{http_code}' localhost:8888/v1/chat/completions -H 'Content-Type: application/json' -d '{"model":"current","messages":[{"role":"user","content":"ok"}],"max_tokens":4,"chat_template_kwargs":{"enable_thinking":false}}')
  echo "$(ts) post-CONT probe $i -> $c" | tee -a runner.log; [ "$c" = 200 ] && break; sleep 5
done
wait $VP; echo "$(ts) victim: $(tail -1 victim.out)" | tee -a runner.log
kill $SP 2>/dev/null
echo "$(ts) rank1 after: $($N2 docker inspect -f '{{.State.Status}}_{{.RestartCount}}' dsv41-rank1); rank0 $(docker inspect -f '{{.State.Status}}_{{.RestartCount}}' dsv41-rank0)" | tee -a runner.log
docker logs --since 6m dsv41-rank0 2>&1 | grep -vE "GET /|prompt cache" | tail -20 > rank0_tail.log
$N2 'docker logs --since 6m dsv41-rank1 2>&1 | tail -20' > rank1_tail.log
echo "$(ts) DONE" | tee -a runner.log
