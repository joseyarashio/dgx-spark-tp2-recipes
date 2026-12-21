#!/bin/bash
# G6 link-loss drill with capture (final review: Fable 5.2 item 1-2, Astra 6.3 item 1, 19). p26 serving, watchdog timer on.
# Captures: rank 0 log streamed to a file before the kill, docker events (both nodes), rank 0/1 container state every 2 s
# until recovery, a 5 s client probe, then the repro after recovery (rc=2 allowance once). Pass: serving again with
# 2534a882/79a3e243 within 10 min, no manual action, repro GREEN. Reported: how rank 0 stopped (exit code, linkLost line or not,
# time from kill), what clients saw, the watchdog path.
set -u
H=/home/joseyarashio; B=$H/dgx-spark-tp2-recipes/benchmarks
W=joseyarashio@10.100.184.1; SSH="ssh -o BatchMode=yes"
PY=$H/spark-fastfail-proxy/.venv/bin/python
TOP=$B/results/g6_capture_$(date +%Y%m%d_%H%M); mkdir -p $TOP; cd $B
log() { echo "$(date '+%F %T.%3N') $*" | tee -a "$TOP/runner.log"; }
live_md5() { docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8; }
live_md5_1() { $SSH $W "docker exec dsv41-rank1 sh -c 'md5sum \$(readlink /proc/\$(pgrep -f tf-dsv41-lanes | head -1)/exe)'" < /dev/null 2>/dev/null | cut -c1-8; }
[ "$(live_md5)/$(live_md5_1)" = "2534a882/79a3e243" ] || { log "ABORT: not p26"; exit 1; }
systemctl --user is-active -q spark-dsv41-cluster.timer || systemctl --user start spark-dsv41-cluster.timer
log "=== G6 capture start; watchdog timer $(systemctl --user is-active spark-dsv41-cluster.timer), next $(systemctl --user list-timers spark-dsv41-cluster.timer --no-legend | awk '{print $1,$2}') ==="
R0ID=$(docker inspect -f '{{.Id}}' dsv41-rank0)
docker logs -f -t --since "$(date -u +%Y-%m-%dT%H:%M:%S)" $R0ID > $TOP/rank0_stream.log 2>&1 & LP=$!
docker events --format '{{.Time}} {{.Action}} {{.Actor.Attributes.name}} exit={{.Actor.Attributes.exitCode}}' --filter container=dsv41-rank0 > $TOP/events_n1.log 2>&1 & EP=$!
$SSH $W "docker events --format '{{.Time}} {{.Action}} {{.Actor.Attributes.name}} exit={{.Actor.Attributes.exitCode}}' --filter container=dsv41-rank1" < /dev/null > $TOP/events_n2.log 2>&1 & EP2=$!
( while [ ! -e $TOP/STOPPOLL ]; do
    echo "$(date '+%T.%3N') r0 $(docker inspect -f '{{.State.Status}} exit={{.State.ExitCode}} fin={{.State.FinishedAt}} rc={{.RestartCount}} id={{.Id}}' dsv41-rank0 2>&1 | cut -c1-110) | health $(curl -s -o /dev/null -m 2 -w '%{http_code}' http://127.0.0.1:8888/health)"
    sleep 2; done ) > $TOP/state_poll.log 2>&1 &
( for i in $(seq 1 150); do [ -e $TOP/STOPPOLL ] && break
    t0=$(date +%s.%N); r=$(curl -s -m 20 -o /dev/null -w '%{http_code}' -H 'Content-Type: application/json' http://127.0.0.1:8889/v1/chat/completions -d '{"model":"current","messages":[{"role":"user","content":"Say OK."}],"max_tokens":4,"reasoning_effort":"none"}')
    echo "$(date '+%T') probe http=$r $(python3 -c "import time;print(round(time.time()-$t0,2))")s"; sleep 5; done ) > $TOP/client_probe.log 2>&1 &
sleep 3
( "$PY" - > "$TOP/inflight.log" 2>&1 <<'PY'
import httpx, time
t = time.time()
try:
    o = httpx.post("http://127.0.0.1:8888/v1/chat/completions", json={"model": "current", "messages": [{"role": "user", "content": "Write a 600-word essay on bridges."}], "max_tokens": 900, "temperature": 0}, timeout=900)
    print(time.strftime("%T"), round(time.time() - t, 1), o.status_code, o.text[:200])
except Exception as e:
    print(time.strftime("%T"), round(time.time() - t, 1), "ERR", repr(e)[:200])
PY
) & sleep 6
KT=$(date +%s.%N); $SSH $W "docker kill dsv41-rank1" < /dev/null > /dev/null 2>&1; log "killed dsv41-rank1"
ok=0
for s in $(seq 1 70); do
  sleep 10
  if curl -s -m 5 http://127.0.0.1:8888/health | grep -q '"status": "ok"' && [ "$(live_md5_1)" = "79a3e243" ]; then
    RT=$(date +%s.%N); log "serving again after $(python3 -c "print(round($RT-$KT,1))") s; live $(live_md5)/$(live_md5_1)"
    "$PY" repro_recall_clobber.py > "$TOP/repro_1.log" 2>&1; rc=$?; log "repro 1 rc=$rc $(tail -1 $TOP/repro_1.log)"
    if [ $rc = 2 ]; then "$PY" repro_recall_clobber.py > "$TOP/repro_2.log" 2>&1; rc=$?; log "repro 2 rc=$rc $(tail -1 $TOP/repro_2.log)"; fi
    [ $rc = 0 ] && ok=1; break
  fi
done
touch $TOP/STOPPOLL; sleep 3; wait $! 2>/dev/null
kill $LP $EP $EP2 2>/dev/null; pkill -f "docker events --format" 2>/dev/null; $SSH $W "pkill -f 'docker events --format'" < /dev/null
journalctl --user -u spark-dsv41-cluster --since "@${KT%.*}" --no-pager > $TOP/watchdog_journal.log 2>&1
grep -E "$(date -d @${KT%.*} '+%Y-%m-%d %H:%M')|WATCHDOG" $H/.cache/dsv41-1017-logs/cluster_watchdog.log | tail -8 > $TOP/watchdog_tail.log
python3 - "$TOP" "$KT" > $TOP/summary.json <<'PY'
import sys, re, json
from datetime import datetime, timezone
t, kt = sys.argv[1], float(sys.argv[2])
s0 = open(t + "/rank0_stream.log", errors="replace").read().splitlines()
after = []
for l in s0:
    m = re.match(r"(\S+)Z (.*)", l)
    if m:
        ts = datetime.fromisoformat(m.group(1)[:26]).replace(tzinfo=timezone.utc).timestamp()
        if ts >= kt - 1: after.append((round(ts - kt, 2), m.group(2)[:200]))
poll = open(t + "/state_poll.log").read().splitlines()
first_exit = next((l for l in poll if " r0 exited" in l or "exit=" in l and " running " not in l), None)
probes = open(t + "/client_probe.log").read().splitlines()
out = {"rank0_lines_after_kill": after[:25], "linkLost_logged": any("lane link" in x[1] for x in after),
       "rank0_first_non_running_poll": first_exit, "events_n1": open(t + "/events_n1.log").read().splitlines()[:12],
       "events_n2": open(t + "/events_n2.log").read().splitlines()[:8],
       "client_probe_codes": sorted(set(re.findall(r"http=(\d+)", "\n".join(probes)))), "inflight": open(t + "/inflight.log").read().strip()[:200]}
print(json.dumps(out, indent=1))
PY
log "summary: $(python3 -c "import json;d=json.load(open('$TOP/summary.json'));print({k:d[k] for k in ('linkLost_logged','rank0_first_non_running_poll','client_probe_codes','inflight')})")"
log "G6 capture $([ $ok = 1 ] && echo PASS || echo FAIL); final live $(live_md5)/$(live_md5_1)"
touch $TOP/DONE
