# Operator position
Add path 2c ("busy but frozen") to cluster_watchdog.sh: heal when requests_running > 0 and, for 120 s, neither the Node 1 RoCE xmit counters nor the engine progress counters move. Candidate only; production watchdog unchanged until review + owner decision.


# Dossier: watchdog path 2c (busy-but-frozen)

## 1. Problem
- Current watchdog (systemd user timer, every 5 min, oneshot, no TimeoutStartSec): heals via ~/start-dsv41.sh when (1) /health non-200 for 60 s, (2a) rank1 container not running or restarted after rank0 started, (2b) engine idle (requests_running=0, waiting=0) and a 1-token probe fails twice within 90 s.
- G6 drill 2026-12-21 (kill -9 rank1 container during decode): rank0 did NOT exit, /health stayed 200 every 2 s for 2+ min, in-flight request hung then got RemoteProtocolError, no linkLost logged. Recovery came from path 2a (container not running), 136 s.
- Gap: if rank1 stays *running* but wedges (NCCL/RDMA hang, GPU fault) or rank0 itself hangs inside a collective while a request is in flight, requests_running stays > 0, so 2b never runs, 2a sees a running container, /health is 200 -> no heal ever. Not observed in production yet; p26 release follow-up item "rank0 health should go non-200 when a follower link dies / lane receive deadline" is the engine-side fix, not done.

## 2. Measurements on live p26 (2026-12-31, Node 1, both rails rocep1s0f0 + roceP2p1s0f0 ACTIVE; the f1 ports are DOWN)
- /metrics while a 36K cold prefill ran: requests_running=1 but generation_tokens_running, decode_rounds_total, prompt_tokens_total, generation_tokens_total all FLAT for ~14 s of prefill (they only move after prefill/on completion). /health live prefill/decode tok/s also 0 for most of prefill. => engine counters alone cannot tell a long prefill from a hang.
- 120K cold prefill: 48.7 s with engine counters flat the whole time.
- 400K cold prefill alone: 184 s; longest flat gap of summed port_xmit_data (sampled every 0.2 s) while requests_running>0: 2.22 s.
- Mixed 240K prefill + 1500-token decode + 1500-token thinking decode, 132 s: longest flat xmit gap 2.12 s.
- Vision request (640x480 PNG): 0 s flat gap.
- Slow-reader client (SO_RCVBUF 4096, never reads; 7777-token stream, 110 s): xmit never flat while running (engine kept decoding; did not stall on TCP backpressure).
- Idle, 180 s: xmit flat except one move of ~1.6 MB/1.0 MB at ~165 s (coincides with the watchdog's own 1-token probe timer).
- 5 MB SSH over the fabric IP: port_xmit_data delta 0 and rx_write_requests delta 0 (TCP over the fabric netdev is not counted in RDMA port counters here).
- So the margin: measured max legit flat gap ~2.2 s vs STALL_S 120 s (~54x).

## 3. Candidate diff
```diff
--- scripts/cluster_watchdog.sh	2026-12-15 18:31:10.371412512 +0800
+++ scripts/cluster_watchdog.candidate.sh	2026-12-31 11:39:16.525208190 +0800
@@ -7,7 +7,8 @@
 #      a. rank1 on Node2 is not running, or its RestartCount grew since the last run. The ring is set up once at
 #         start, so a restarted rank1 cannot rejoin the running rank0.
 #      b. the engine is idle (running = waiting = 0) and a 1-token request gets no answer within PROBE_S, twice.
-# HEALTH_URL / METRICS_URL / CHAT_URL / RANK1_INSPECT / DRY_RUN=1 exist for testing.
+#      c. requests are running but neither the RoCE rails nor the engine's progress counters move for STALL_S.
+# HEALTH_URL / METRICS_URL / CHAT_URL / RANK1_INSPECT / RDMA_COUNTERS / STALL_S / DRY_RUN=1 exist for testing.
 set -uo pipefail
 HEALTH_URL="${HEALTH_URL:-http://127.0.0.1:8888/health}"
 METRICS_URL="${METRICS_URL:-http://127.0.0.1:8888/metrics}"
@@ -87,4 +88,38 @@
   probe && exit 0
   heal "1-token probe got no answer within ${PROBE_S}s twice (first sent while idle) and /health is 200"
 fi
+
+# 2c. busy but frozen. 2b never fires while a request is in flight, and a follower that dies or wedges inside a
+#     decode collective leaves rank0 /health at 200 with its requests hanging (G6 capture 2026-12-21). Every TP=2
+#     step, prefill chunk or decode round, moves bytes over the RoCE rails, so a pair that makes progress moves
+#     port_xmit_data. Measured 2026-12-31 on p26: longest flat gap while requests ran was 2.2 s (400K cold
+#     prefill, mixed prefill + decode + thinking), 0 s for a vision request. Heal only when, for all of STALL_S:
+#     requests are running, both rail counters stay flat, and the engine's own progress counters stay flat.
+#     No slot count or load level is assumed. RDMA_COUNTERS (files) / STALL_S / STALL_STEP exist for testing.
+STALL_S="${STALL_S:-120}"
+STALL_STEP="${STALL_STEP:-5}"
+RDMA_COUNTERS="${RDMA_COUNTERS:-$(ls /sys/class/infiniband/*/ports/1/counters/port_xmit_data 2>/dev/null | tr '\n' ' ')}"
+rdma_sum() { local s=0 f v; for f in $RDMA_COUNTERS; do v="$(cat "$f" 2>/dev/null)" || return 1; s=$((s + v)); done; echo "$s"; }
+progress() {  # running count + engine counters that move on any prefill or decode work
+  local m; m="$(curl -s -m 5 "$METRICS_URL")" || return 1
+  echo "$m" | awk '/^tensorfold:requests_running /{r=$2}
+    /^tensorfold:(generation_tokens_running|decode_rounds_total|prompt_tokens_total|generation_tokens_total|request_latency_seconds_count) /{p=p $2 ","}
+    END{if (r == "") exit 1; print r " " p}'
+}
+if [ -n "$RDMA_COUNTERS" ]; then
+  p0="$(progress)" || exit 0
+  [ "${p0%% *}" -gt 0 ] 2>/dev/null || exit 0
+  x0="$(rdma_sum)" || exit 0
+  waited=0
+  while [ "$waited" -lt "$STALL_S" ]; do
+    sleep "$STALL_STEP"; waited=$((waited + STALL_STEP))
+    pgrep -f '[s]tart-dsv41.sh' >/dev/null && { log "start-dsv41.sh started during the stall check; skip."; exit 0; }
+    p="$(progress)" || exit 0
+    [ "${p%% *}" -gt 0 ] 2>/dev/null || exit 0      # drained: not frozen
+    [ "${p#* }" = "${p0#* }" ] || exit 0             # engine counters moved
+    x="$(rdma_sum)" || exit 0
+    [ "$x" = "$x0" ] || exit 0                       # rails moved
+  done
+  heal "busy but frozen: ${p0%% *} request(s) running, RoCE xmit counters and engine progress counters flat for ${STALL_S}s, /health is 200"
+fi
 exit 0

```
Notes: RDMA_COUNTERS discovered by glob of /sys/class/infiniband/*/ports/1/counters/port_xmit_data (includes DOWN ports, which stay 0). Any read failure, metrics failure, drain to running=0, any counter movement, or a start-dsv41.sh appearing => exit 0 without heal. The window runs inside the oneshot unit, adding up to 120 s per run only when busy and flat (normally exits within the first 5 s step because counters move). Heal is the existing heal() (start-dsv41.sh restarts both ranks).
Worst-case detection latency: up to 5 min timer + 120 s.

## 4. Tests
### Unit scenarios against a fake engine (DRY_RUN=1, STALL_S=20, STALL_STEP=2, fake /metrics + fake counter files)
PASS S1 frozen (running=1, rdma+engine flat) expect=heal got=heal rc=0 wall=20s :: [2026-12-31 11:49:59] [WATCHDOG] busy but frozen: 1 request(s) running, RoCE xmit counters and engine progress counters flat for 20s, /health is 200. Triggering auto-heal
PASS S2 rdma moves at 8s expect=noheal got=noheal rc=0 wall=9s :: 
PASS S3 decode_rounds moves at 8s (rdma flat) expect=noheal got=noheal rc=0 wall=8s :: 
PASS S4 prompt_tokens moves (prefill, rdma flat) expect=noheal got=noheal rc=0 wall=8s :: 
PASS S5 drained to running=0 at 8s expect=noheal got=noheal rc=0 wall=8s :: 
PASS S6 metrics endpoint dies at 8s expect=noheal got=noheal rc=0 wall=8s :: 
PASS S7 rdma file unreadable at 8s expect=noheal got=noheal rc=0 wall=8s :: 
PASS S8 rdma moves only at 18s (just before 20s) expect=noheal got=noheal rc=0 wall=19s :: 
PASS S9 start-dsv41.sh appears at 8s expect=noheal got=noheal rc=0 wall=14s :: [2026-12-31 11:51:15] [WATCHDOG] start-dsv41.sh started during the stall check; skip.
S10 idle rc=0 log=0 lines (expect rc=0, 0 lines)

(First attempt of this suite produced false 'skip' results because an earlier run's pgrep matched a stray process; rerun clean; S9 exercises that guard deliberately.)

### Live false-positive test on production (DRY_RUN=1, STALL_S=120)
Ran the candidate back-to-back 30 times during a 240K cold prefill + 2500-token decode + 2500-token thinking decode (163 s). Every run exited rc 0 in 5.4-5.7 s (first step saw movement), log empty (no heal decision).

### Not tested
- A real wedge (rank1 running but stuck in a collective). No safe way to inject on production without downtime; the G6-type kill is already covered by 2a.
- Behaviour when only one rail carries traffic (NCCL may use one rail for small messages); the script sums all rails so any rail moving counts as alive.
