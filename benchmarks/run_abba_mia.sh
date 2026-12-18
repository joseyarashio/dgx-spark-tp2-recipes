#!/bin/bash
# Round 3 ABBA: engine A/B on the SAME nixlab 1214 checkpoint. A = p20 (prod, ~/start-dsv41.sh), B = MiaAI-Lab v1.4.5
# (ashhart/TensorFold @83b5b7f1 + 109 patches, lossless profile: ~/mia-ab/mia-recipe/scripts/local.sh) via
# ~/mia-ab/start-mia.sh nix. Order p20 -> Mia -> Mia -> p20. Modeled on run_abba_1214.sh.
# Every arm: fresh empty prefix store (p20: Imprint --learn-dir via sed on a .bak copy of rank0.sh; Mia: fresh
# SESSIONS_DIR/WORKER_SESSIONS_DIR), proxy restarted, GPUs cooled to <= COOL_C, same new seed. Per arm:
#   prefill set (8K/32K/50K/100K cold x2, unique nonce, max_tokens 1, server prefill_seconds)
#   -> npushkarev toolkit (quality_gate_1214, perf_intel_bench, bench_prefill_fp8_ab, stress_100k_needle; as run_all.sh)
#   -> OmniScenario-1h (SCN_MODEL=current; front block includes run_full_eval 30-q) -> summary
#   -> decode gate reps 3 -> 10 min idle tail -> crash/restart/OOM counts.
# End: p20 restored (rank0.sh byte-identical to the .bak, md5 f0bf180b binary, 1-token chat via :8889 = 200),
# watchdog timer on, Mia containers + vision sidecar gone on both nodes. DRY=1 prints the plan and checks paths only.
# Estimated wall time (B1-measured parts): per arm prefill set ~4 min + npushkarev ~5 min (B1: 03:06:51-03:11:40)
# + OmniScenario-1h ~55 min + decode gate reps 3 ~12 min + idle tail 10 min + cool/quiet ~2-5 min = ~90-95 min;
# switches: p20 start ~1-2 min, Mia boot 458 s on the FIRST boot (/prepared written then; later boots read it).
# Total ~6.3-6.8 h. Mia first boot measured: 'Server answered after 458s' (B1 03:04).
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
NP=$H/benchmarks/npushkarev-baseline-20261218
MIA=$H/mia-ab
W=joseyarashio@10.100.184.1
N2SSH="ssh -o BatchMode=yes $W"
PY=$H/spark-fastfail-proxy/.venv/bin/python
SEED=${SEED:-$(date +%Y%m%d)7}
COOL_C=${COOL_C:-50}
DRY=${DRY:-0}
TOP=$B/results/abba_mia_$(date +%Y%m%d_%H%M)
R14=$H/.cache/dsv41-1214-logs/rank0.sh
BK=$R14.bak.before-abba-mia
MIA_MODEL=DeepSeek-V4.1-Flash-1214-EXL3-2.9bpw-nixlab
P20_NAME=DeepSeek-V4.1-Flash-1214-TF

# ------------------------------------------------------------------ preflight (also the DRY run)
need=( "$H/start-dsv41.sh" "$MIA/start-mia.sh" "$MIA/restore-p20.sh" "$MIA/mia-recipe/stop.sh" "$MIA/b1_smoke.py"
       "$B/run_omni_scenario_1h_mia.py" "$B/run_omni_scenario_1h.py" "$B/summarize_omni_scenario.py" "$B/run_decode_gate.py"
       "$B/mem_sampler.py" "$B/mem_sampler_mia.py" "$NP/quality_gate_1214.py" "$NP/perf_intel_bench.py"
       "$NP/bench_prefill_fp8_ab.py" "$NP/stress_100k_needle.py" "$R14" "$PY" )
miss=0; for f in "${need[@]}"; do [ -e "$f" ] || { echo "MISSING $f"; miss=1; }; done
grep -q -- '--learn-dir ' "$R14" || { echo "MISSING --learn-dir in $R14"; miss=1; }
IMG=$(cd "$MIA/mia-recipe" && bash -c 'source scripts/config.sh >/dev/null 2>&1; echo $IMAGE')
docker image inspect "$IMG" >/dev/null 2>&1 || { echo "MISSING Mia image $IMG on Node1"; miss=1; }
$N2SSH "docker image inspect $IMG >/dev/null 2>&1" || { echo "MISSING Mia image $IMG on Node2"; miss=1; }
grep -q . "$MIA/state/prepared" 2>/dev/null || { echo "MISSING Mia prepared marker $MIA/state/prepared"; miss=1; }
if [ "$DRY" = 1 ]; then
  echo "DRY: seed $SEED, out $TOP, image $IMG, missing=$miss"
  for ARM in p20 mia mia p20; do echo "DRY: arm $ARM"; done
  exit $miss
fi
[ $miss = 0 ] || { echo "preflight failed"; exit 1; }

mkdir -p "$TOP"; cd "$B"
log() { echo "$(date '+%F %T') $*" | tee -a "$TOP/runner.log"; }
memline() { echo "n1 $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB, n2 $($N2SSH "awk '/MemAvailable/{printf \"%.2f\", \$2/1048576}' /proc/meminfo") GiB, swap n1 $(awk '/SwapTotal/{t=$2}/SwapFree/{f=$2}END{printf "%.2f", (t-f)/1048576}' /proc/meminfo) GiB, swap n2 $($N2SSH "awk '/SwapTotal/{t=\$2}/SwapFree/{f=\$2}END{printf \"%.2f\", (t-f)/1048576}' /proc/meminfo") GiB"; }
R1C=dsv41-rank1   # per-arm: p20 rank1 container name; Mia names both ranks dsv41-rank0
rc_line() { echo "rank0 $(docker inspect dsv41-rank0 --format '{{.RestartCount}}' 2>/dev/null) rank1 $($N2SSH "docker inspect $R1C --format '{{.RestartCount}}'" 2>/dev/null)"; }
cp -p "$R14" "$BK"
sha256sum "$R14" > "$TOP/rank0_sha_before.txt"
md5sum $H/TensorFold-dsv41-zig/out.p20/native/bin/tensorfold-native "$R14" $H/start-dsv41.sh > "$TOP/prod_md5_before.txt"

mia_down() {  # Mia stop.sh: saves both ranks' logs, removes its containers + vision sidecar
  ( cd "$MIA/mia-recipe" && CONTAINER_NAME=dsv41-rank0 ./stop.sh ) >> "$TOP/mia_stop.log" 2>&1
  docker ps --format '{{.Names}}' | grep -q '^dsv41-vision$' && docker stop dsv41-vision >/dev/null 2>&1
  $N2SSH "docker ps --format '{{.Names}}' | grep -q '^dsv41-vision$' && docker stop dsv41-vision >/dev/null 2>&1; true"
}
p20_verify() {
  local m c
  m=$(docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' 2>&1)
  c=$(curl -s -o /dev/null -w '%{http_code}' -m 120 http://127.0.0.1:8889/v1/chat/completions -H 'Content-Type: application/json' \
      -d '{"model":"current","messages":[{"role":"user","content":"hi"}],"max_tokens":1}')
  log "p20 verify: binary $m; 1-token chat via 8889 -> $c"
}
final_state() {
  log "final: restoring p20"
  docker inspect dsv41-rank0 --format '{{.Config.Image}}' 2>/dev/null | grep -q tensorfold-dsv41 && mia_down
  cp -p "$BK" "$R14"
  cmp -s "$BK" "$R14" && log "final: rank0.sh restored byte-for-byte ($(sha256sum "$R14" | cut -c1-12))"
  model=$(curl -s -m5 localhost:8888/health | python3 -c 'import sys,json;print(json.load(sys.stdin)["model"])' 2>/dev/null)
  learn=$(docker inspect dsv41-rank0 --format '{{.Config.Image}}' 2>/dev/null)
  # always (re)start p20 from the restored rank0.sh so the prod Imprint dir is the one in use
  (setsid $H/start-dsv41.sh > "$TOP/final_start.log" 2>&1 < /dev/null); log "final start rc=$? $(tail -1 "$TOP/final_start.log")"
  systemctl --user restart spark-fastfail-proxy; sleep 8
  log "final ids: $(curl -s localhost:8888/v1/models | python3 -c 'import sys,json;print(" ".join(m["id"] for m in json.load(sys.stdin)["data"]))')"
  p20_verify
  eval "ssh -o BatchMode=yes joseyarashio@10.100.184.1 docker inspect -f '{{.State.Status}}_{{.RestartCount}}_{{.State.StartedAt}}' dsv41-rank1" > $H/.cache/dsv41-1017-logs/cluster_watchdog.rank1 2>/dev/null
  systemctl --user start spark-dsv41-cluster.timer; log "watchdog timer restarted"
  log "leftover Mia containers: n1 [$(docker ps --format '{{.Names}} {{.Image}}' | grep -E 'tensorfold-dsv41|dsv41-vision' | tr '\n' ' ')] n2 [$($N2SSH "docker ps --format '{{.Names}} {{.Image}}'" | grep -E 'tensorfold-dsv41|dsv41-vision' | tr '\n' ' ')]"
}
finish() { log "=== runner exit ==="; touch "$TOP/DONE"; [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$TOP/runner.log" 2>&1; }
trap 'final_state; finish' EXIT

quiet() {  # live.connections==0 and proxy idle for 30 s, up to 10 min
  local i c p
  for i in $(seq 1 20); do
    c=$(curl -s localhost:8888/health | python3 -c 'import sys,json;print(json.load(sys.stdin)["live"]["connections"])' 2>/dev/null || echo 0)
    p=$(curl -s localhost:8889/proxy/status | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d["active_running"]+d["waiting_in_queue"])' 2>/dev/null || echo 0)
    if [ "$c" = 0 ] && [ "$p" = 0 ]; then sleep 30
      c=$(curl -s localhost:8888/health | python3 -c 'import sys,json;print(json.load(sys.stdin)["live"]["connections"])' 2>/dev/null || echo 0)
      [ "$c" = 0 ] && return 0; fi
    sleep 30
  done
  log "quiet window not reached (connections $c, proxy $p); proceeding"
}
cool() {
  local i t1 t2
  for i in $(seq 1 90); do
    t1=$(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits | head -1)
    t2=$($N2SSH "nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits | head -1")
    [ "${t1:-99}" -le "$COOL_C" ] && [ "${t2:-99}" -le "$COOL_C" ] && break
    sleep 10
  done
  echo "$t1/$t2"
}
mem_floor() {  # min MemAvailable in an arm's mem.jsonl (both nodes)
  python3 - "$1/mem/mem.jsonl" <<'PY'
import json,sys
a=b=99
for l in open(sys.argv[1]):
    try: r=json.loads(l)
    except Exception: continue
    a=min(a,r.get("n1",{}).get("MemAvailable",99)); b=min(b,(r.get("n2") or {}).get("MemAvailable",99))
print(f"min MemAvailable n1 {a:.2f} GiB n2 {b:.2f} GiB")
PY
}

systemctl --user stop spark-dsv41-cluster.timer; log "=== ABBA p20 vs Mia start, seed $SEED, image $IMG; watchdog timer stopped ==="
i=0
for ARM in p20 mia mia p20; do
  i=$((i + 1)); TAG="r${i}_${ARM}"; OUT=$TOP/$TAG; mkdir -p "$OUT"
  quiet
  START_TS=$(date +%Y-%m-%dT%H:%M:%S)
  if [ "$ARM" = p20 ]; then
    IMP=$H/.cache/dsv41-nvme-imprint-abba-mia-$TAG
    docker inspect dsv41-rank0 --format '{{.Config.Image}}' 2>/dev/null | grep -q tensorfold-dsv41 && mia_down
    sed -e "s#--learn-dir [^ ]*#--learn-dir $IMP#" "$BK" > "$R14"; diff "$BK" "$R14" > "$OUT/rank0.diff"
    log "[$TAG] start p20 with fresh Imprint $IMP"
    t0=$(date +%s); (setsid $H/start-dsv41.sh > "$OUT/start.log" 2>&1 < /dev/null); src=$?
    NAME=$P20_NAME; R1C=dsv41-rank1; OMNI=$B/run_omni_scenario_1h.py; MS_PY=$B/mem_sampler.py
    STORE_ENV=( IMPRINT_DIR=$IMP ); MS_ENV=()
  else
    SESS=$MIA/cache/sessions-abba-$TAG; WSESS="\$HOME/.cache/dsv41-tensorfold/sessions-abba-$TAG"
    # start-mia.sh parks (stop+rename) whatever runs as dsv41-rank0: a running Mia arm must go via its own stop.sh first
    docker inspect dsv41-rank0 --format '{{.Config.Image}}' 2>/dev/null | grep -q tensorfold-dsv41 && mia_down
    log "[$TAG] start Mia (nix arm) with fresh sessions $SESS / node2 $WSESS"
    t0=$(date +%s)
    (SESSIONS_DIR=$SESS WORKER_SESSIONS_DIR=$WSESS I_AM_PHASE_B=1 setsid $MIA/start-mia.sh nix > "$OUT/start.log" 2>&1 < /dev/null); src=$?
    NAME=$P20_NAME; R1C=dsv41-rank0; OMNI=$B/run_omni_scenario_1h_mia.py; MS_PY=$B/mem_sampler_mia.py
    STORE_ENV=( IMPRINT_DIR=$SESS "IMPRINT_FIND=-type f" RANK1_CONTAINER=dsv41-rank0 )
    MS_ENV=( N2_PROC="tf-dsv41 follow" R0_PROC="tensorfold-dsv41 serve" )
  fi
  log "[$TAG] start rc=$src in $(( $(date +%s) - t0 ))s; $(tail -1 "$OUT/start.log")"
  model=$(curl -s localhost:8888/health | python3 -c 'import sys,json;print(json.load(sys.stdin)["model"])' 2>/dev/null)
  if [ $src != 0 ] || [ "$model" != "$NAME" ]; then log "[$TAG] ABORT: start failed or wrong model ($model)"; exit 1; fi
  docker inspect dsv41-rank0 --format '{{.Config.Image}}' > "$OUT/rank0_image.txt"
  systemctl --user restart spark-fastfail-proxy; sleep 8
  temps=$(cool)
  log "[$TAG] run start; model $model; image $(cat "$OUT/rank0_image.txt"); start temp $temps; $(memline); $(rc_line)"
  nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2 > "$OUT/clk_n1.csv" 2>&1 & CK1=$!
  $N2SSH "nvidia-smi --query-gpu=timestamp,clocks.sm,temperature.gpu,power.draw --format=csv -l 2" > "$OUT/clk_n2.csv" 2>&1 & CK2=$!
  env "${MS_ENV[@]}" "$PY" "$MS_PY" "$OUT/mem" 14400 5 > "$OUT/mem_sampler.log" 2>&1 & MS=$!

  # 1. prefill set: 8K/32K/50K/100K cold x2 (unique nonce, max_tokens 1)
  python3 $MIA/b1_smoke.py "$OUT/prefill" --prefill-only --reps 2 --model current > "$OUT/prefill.log" 2>&1
  log "[$TAG] prefill rc=$? $(grep '^\[prefill\]' "$OUT/prefill.log" | python3 -c 'import sys,ast;print(" ".join(f"{(d:=ast.literal_eval(l.split(\"] \",1)[1]))[\"target\"]//1000}K={d[\"tok_s\"]}" for l in sys.stdin))')"

  # 2. npushkarev toolkit (as run_all.sh; model id DeepSeek-V4.1-Flash-1214-TF is served on both engines)
  mkdir -p "$OUT/np"; cp "$NP"/*.py "$OUT/np/"
  ( cd "$OUT/np" && export BENCH_LABEL=$TAG BENCH_OUT_DIR=$OUT/np
    timeout 1800 python3 quality_gate_1214.py --label $TAG --out quality_gate.json > qg.log 2>&1; echo "qg rc=$?"
    timeout 3600 python3 perf_intel_bench.py > perf.log 2>&1; echo "perf rc=$?"
    timeout 1800 python3 bench_prefill_fp8_ab.py --label $TAG --salt $(date +%s) --out prefill_ab.json > prefill.log 2>&1; echo "prefill_ab rc=$?"
    timeout 1800 python3 stress_100k_needle.py http://127.0.0.1:8888 > stress100k.log 2>&1; echo "stress100k rc=$?" ) > "$OUT/np/run_all.log" 2>&1
  log "[$TAG] npushkarev: $(tr '\n' ' ' < "$OUT/np/run_all.log") | $(head -1 "$OUT/np/qg.log") | $(grep -c PASS "$OUT/np/prefill.log") prefill PASS | $(grep -o 'ALL_OK=[A-Za-z]*' "$OUT/np/stress100k.log" | head -1)"

  # 3. OmniScenario-1h (front includes run_full_eval 30-q), summary
  env SCN_SEED=$SEED SCN_MODEL=current NEEDLE_WAIT=900 "${STORE_ENV[@]}" "$PY" "$OMNI" "$OUT/scenario" > "$OUT/scenario.log" 2>&1
  log "[$TAG] scenario rc=$? ($(tail -n 1 "$OUT/scenario.log" | cut -c1-200)); $(memline)"
  grep -m1 ABORT "$OUT/scenario/events.jsonl" | cut -c1-200 | sed "s/^/[$TAG] scenario ABORT: /" | tee -a "$TOP/runner.log"
  ls -t "$B"/results/full_eval_omniscenario_*.json | head -1 > "$OUT/full_eval_path.txt"
  "$PY" "$B/summarize_omni_scenario.py" "$OUT/scenario" > "$OUT/scenario_summary.log" 2>&1

  # 4. decode gate reps 3
  "$PY" "$B/run_decode_gate.py" --reps 3 --label "abba_mia_$TAG" > "$OUT/decode_gate.log" 2>&1
  log "[$TAG] decode gate rc=$? ($(tail -n 1 "$OUT/decode_gate.log" | cut -c1-300))"

  # 5. idle tail + crash/OOM counts
  sleep 600
  log "[$TAG] idle tail end: $(memline)"
  bad=$(docker logs --since "$START_TS" dsv41-rank0 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused|out of memory')
  bad1=$($N2SSH "docker logs --since $START_TS $R1C 2>&1 | grep -ciE 'segmentation|panic|reached unreachable|BadSlot|follow_refused|out of memory'")
  log "[$TAG] crash lines r0 $bad r1 $bad1; $(rc_line); OOM kills n1 $(journalctl -k --since "$START_TS" --no-pager | grep -c 'Killed process') n2 $($N2SSH "journalctl -k --since $START_TS --no-pager | grep -c 'Killed process'"); store files $(sudo -n find "${STORE_ENV[0]#IMPRINT_DIR=}" -type f | wc -l)"
  touch "$OUT/mem/STOP"; wait $MS; kill $CK1 $CK2 2>/dev/null
  log "[$TAG] $(mem_floor "$OUT")"
  touch "$OUT/DONE"
done
log "=== ABBA done; restoring p20 (EXIT trap) ==="
