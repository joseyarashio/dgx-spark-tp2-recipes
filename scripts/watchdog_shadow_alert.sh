#!/bin/bash
# Hourly alert for the watchdog 2c shadow: prints only when the last hour has WOULD HEAL / anomaly / degraded /
# config lines (empty stdout = no message). Hermes cron no_agent job.
LOG=/home/joseyarashio/.cache/dsv41-1214-logs/watchdog_shadow.log
SINCE="$(date -d '-65 min' '+%F %T')"
[ -f "$LOG" ] || { echo "⚠️ watchdog 2c 影子：log 不存在（$LOG）"; exit 0; }
bad="$(awk -v s="$SINCE" 'substr($0,2,19) >= s' "$LOG" | grep -E 'WOULD HEAL|anomaly|coverage degraded|out of range|not integers' )"
active="$(systemctl --user is-active spark-dsv41-watchdog-shadow.timer 2>/dev/null)"
if [ "$active" != active ]; then echo "⚠️ watchdog 2c 影子 timer 狀態：${active:-unknown}（影子已停）"; fi
if [ -n "$bad" ]; then
  echo "⚠️ watchdog 2c 影子（觀察模式，未重啟）過去 1 小時有 $(echo "$bad" | wc -l) 行需判讀："
  echo "$bad" | tail -5 | cut -c1-300
  echo "現況：$(curl -s -m 5 http://127.0.0.1:8888/metrics | grep -E '^tensorfold:requests_(running|waiting) ' | tr '\n' ' ')"
fi
exit 0
