#!/bin/bash
# Stage k1028 phase 2 (spark-k1028-postboot.service, once after the reboot; disarmed on start).
# 1. wait for post_reboot_verify (its own unit) to finish, record kernel/driver on both nodes
# 2. hard failure (a node not on 1028/580.196.11, nvidia-smi broken, or :8888 not serving 1214 after verify)
#    -> rollback.sh on both nodes (GRUB -> 1019 + 580.178.04) and reboot both (auto-ROLLBACK)
# 3. else restart the containers that were running before the reboot (parity with the p26 baseline),
#    then the no-restart full regression (run_p26_fullreg.sh flow, 5 min idle first) and compare_fullreg vs p26.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
ST=$H/.cache/k1028-upgrade
A=$H/archives/driver-580.178.04-k1019
W=joseyarashio@10.100.184.1
PY=$H/spark-fastfail-proxy/.venv/bin/python
SSH="ssh -o BatchMode=yes -o ConnectTimeout=10"
OUT=$(cat $ST/POSTBOOT_ARMED); rm -f $ST/POSTBOOT_ARMED
systemctl --user disable spark-k1028-postboot.service 2>/dev/null
log() { echo "$(date '+%F %T') $*" | tee -a "$OUT/runner.log"; }
finish() { log "=== postboot runner exit ==="; touch "$OUT/DONE"; [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$OUT/runner.log" 2>&1; }
trap finish EXIT
log "=== postboot start; uptime n1 $(uptime -s) ==="
for i in $(seq 1 60); do $SSH $W true < /dev/null 2>/dev/null && break; sleep 10; done
sleep 30
# post_reboot_verify.py run renames armed.json when it finishes (max ~150 min)
for i in $(seq 1 360); do [ -e $H/.cache/spark-reboot-verify/armed.json ] || break; sleep 30; done
[ -e $H/.cache/spark-reboot-verify/armed.json ] && log "WARN post_reboot_verify still armed after 3 h"
PRV=$(ls -t $B/results/post_reboot_verify_*.json | head -1); echo "$PRV" > "$OUT/post_reboot_verify_path.txt"
log "post_reboot_verify done: $PRV overall_pass=$(python3 -c "import json;print(json.load(open('$PRV'))['overall_pass'])")"
S1="n1 $(uname -r) $(nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>&1 | head -1)"
S2="n2 $($SSH $W 'echo $(uname -r) $(nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>&1 | head -1)' < /dev/null)"
printf '%s\n%s\n' "$S1" "$S2" > "$OUT/postboot_state.txt"; log "$S1 | $S2"
model=$(curl -s -m5 localhost:8888/v1/models | grep -o 'DeepSeek-V4.1-Flash-1214-TF' | head -1)
if [ "$S1" != "n1 7.0.0-1028-nvidia 580.196.11" ] || [ "$S2" != "n2 7.0.0-1028-nvidia 580.196.11" ] || [ "$model" != DeepSeek-V4.1-Flash-1214-TF ]; then
  log "HARD FAIL (state or serving: model='$model'); ROLLBACK both nodes to 1019 + 580.178.04 and reboot"
  $SSH $W "bash $A/rollback.sh" >> "$OUT/n2_rollback.log" 2>&1 < /dev/null; log "n2 rollback rc=$?"
  bash $A/rollback.sh >> "$OUT/n1_rollback.log" 2>&1; log "n1 rollback rc=$?"
  python3 $H/dgx-spark-tp2-recipes/scripts/post_reboot_verify.py arm >> "$OUT/runner.log" 2>&1
  log "ROLLBACK reboot issued"; touch "$OUT/DONE"; trap - EXIT
  sync; $SSH $W "sync; sudo -n systemctl reboot" < /dev/null; sleep 5; sudo -n systemctl reboot; exit 1
fi
# success path: GRUB back to plain default 0 (= newest, 1028) on both nodes
G="[ -f $ST/grub.default.bak ] && sudo -n cp $ST/grub.default.bak /etc/default/grub && sudo -n update-grub >/dev/null 2>&1; grep ^GRUB_DEFAULT /etc/default/grub"
log "grub n1: $(bash -c "$G" 2>&1 | tail -1) n2: $($SSH $W "$G" < /dev/null 2>&1 | tail -1)"
# containers that were running before the reboot and have no restart policy
for c in $(cat $ST/containers_n1.txt 2>/dev/null); do docker start "$c" >/dev/null 2>&1 && log "n1 started $c"; done
for c in $(cat $ST/containers_n2.txt 2>/dev/null); do $SSH $W "docker start $c" < /dev/null >/dev/null 2>&1 && log "n2 started $c"; done
# full regression (no restart: the pair is fresh from boot); same flow and gates as run_p26_fullreg.sh
F=$OUT/fullreg; mkdir -p "$F"
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB, n2 $($SSH $W "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo" < /dev/null) GiB, swap n1 $(awk '/SwapTotal/{t=$2}/SwapFree/{f=$2}END{printf "%.2f", (t-f)/1048576}' /proc/meminfo) GiB, swap n2 $($SSH $W "awk '/SwapTotal/{t=\$2}/SwapFree/{f=\$2}END{printf \"%.2f\", (t-f)/1048576}' /proc/meminfo" < /dev/null) GiB"; }
rc_line() { echo "rank0 $(docker inspect dsv41-rank0 --format '{{.RestartCount}}') rank1 $($SSH $W "docker inspect dsv41-rank1 --format '{{.RestartCount}}'" < /dev/null)"; }
flog() { echo "$(date '+%F %T') $*" | tee -a "$F/runner.log" >> "$OUT/runner.log"; }
sleep 300; flog "idle 5 min done"
live=$(docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>/dev/null | cut -c1-8)
START=$(date +%Y-%m-%dT%H:%M:%S)
flog "=== k1028 full regression start; live md5 $live (expect 2534a882); $(memline); $(rc_line) ==="
[ "$live" = 2534a882 ] || { flog "ABORT: live rank0 binary is not p26"; exit 1; }
nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2 > "$F/clk_n1.csv" 2>&1 & CK1=$!
$SSH $W "nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2" > "$F/clk_n2.csv" 2>&1 < /dev/null & CK2=$!
"$PY" "$B/mem_sampler.py" "$F/mem" 9000 1 > "$F/mem_sampler.log" 2>&1 & MS=$!
cd "$B"
SCN_FP=1 SCN_MODEL=current IMPRINT_DIR=$H/.cache/dsv41-nvme-imprint-1214 "$PY" "$B/run_omni_scenario_1h.py" "$F/scenario" > "$F/scenario.log" 2>&1
flog "scenario rc=$? ($(tail -n 1 "$F/scenario.log" | cut -c1-200)); $(memline)"
grep -m1 ABORT "$F/scenario/events.jsonl" | cut -c1-200 | sed 's/^/scenario ABORT: /' | tee -a "$F/runner.log" >> "$OUT/runner.log"
ls -t "$B"/results/full_eval_omniscenario_*.json | head -1 > "$F/full_eval_path.txt"
"$PY" "$B/summarize_omni_scenario.py" "$F/scenario" > "$F/scenario_summary.log" 2>&1; flog "summary rc=$?"
"$PY" "$B/run_decode_gate.py" --reps 3 --label k1028_fullreg > "$F/decode_gate.log" 2>&1
flog "decode gate rc=$? ($(tail -n 1 "$F/decode_gate.log" | cut -c1-300))"
sleep 600
flog "idle tail end: $(memline)"
flog "crash lines since start: rank0 $(docker logs --since "$START" dsv41-rank0 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused') rank1 $($SSH $W "docker logs --since $START dsv41-rank1 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused'" < /dev/null); $(rc_line); OOM kills n1 $(journalctl -k --since "$START" --no-pager | grep -c 'Killed process') n2 $($SSH $W "journalctl -k --since '$START' --no-pager | grep -c 'Killed process'" < /dev/null); Xid n1 $(journalctl -k --since "$START" --no-pager | grep -c 'NVRM: Xid') n2 $($SSH $W "journalctl -k --since '$START' --no-pager | grep -c 'NVRM: Xid'" < /dev/null)"
touch "$F/mem/STOP"; wait $MS; kill $CK1 $CK2 2>/dev/null
python3 "$B/compare_fullreg.py" p26_k1019=p26_fullreg_20261221_1925:p26_fullreg k1028=$F:k1028_fullreg --json "$OUT/compare.json" > "$OUT/compare.md" 2>&1
flog "compare rc=$?; === done; k1028 left serving ==="
