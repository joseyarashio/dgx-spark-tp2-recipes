#!/bin/bash
# B1: wait for quiet (health live.connections==0 and proxy active_running==0 && waiting_in_queue==0 for 30 s; max 10 min), then stop prod
L=/home/joseyarashio/mia-ab/logs/b1/downtime.log
q() { curl -s -m5 localhost:8888/health | python3 -c 'import sys,json;print(json.load(sys.stdin)["live"]["connections"])' 2>/dev/null || echo X
}
p() { curl -s -m5 localhost:8889/proxy/status | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d["active_running"]+d["waiting_in_queue"])' 2>/dev/null || echo X
}
t0=$(date +%s); ok=0
while [ $(( $(date +%s) - t0 )) -lt 600 ]; do
  if [ "$(q)" = 0 ] && [ "$(p)" = 0 ]; then
    quiet=1
    for k in 1 2 3 4 5 6; do sleep 5; { [ "$(q)" = 0 ] && [ "$(p)" = 0 ]; } || { quiet=0; break; }; done
    [ $quiet = 1 ] && { ok=1; break; }
  fi
  sleep 5
done
echo "$(date '+%F %T') quiet_ok=$ok waited=$(( $(date +%s) - t0 ))s conn=$(q) proxy_busy=$(p)" | tee -a $L
systemctl --user stop spark-dsv41-cluster.timer && echo "$(date '+%F %T') watchdog timer stopped" | tee -a $L
md5sum /home/joseyarashio/TensorFold-dsv41-zig/out.p20/native/bin/tensorfold-native | tee -a $L
docker stop -t 30 dsv41-rank0 >/dev/null; echo "$(date '+%F %T') rank0 stop rc=$?" | tee -a $L
ssh -o BatchMode=yes joseyarashio@10.100.184.1 "docker stop -t 30 dsv41-rank1 >/dev/null"; echo "$(date '+%F %T') rank1 stop rc=$?" | tee -a $L
echo "$(date '+%F %T') DOWNTIME_START" | tee -a $L
