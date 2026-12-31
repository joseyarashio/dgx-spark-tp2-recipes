# Operator position (v2, after your HOLD on v1)
Adopt path 2c v2 in two steps: (1) deploy now in STALL_MODE=observe (logs "WOULD HEAL", never restarts) for a shadow period; (2) switch to STALL_MODE=heal on owner decision after the shadow log shows zero would-heal/anomaly lines on real traffic. Production watchdog still unchanged.


# Dossier v2: watchdog path 2c (busy-but-frozen)

## 0. Your v1 reviews (both HOLD) — check each finding against v2
### Fable 5.2 (v1)
**HOLD**

The design is sound and deliberately biased toward not healing, but the evidence does not yet exercise the branch that decides, and one client-triggerable false-heal path is untested. Most of the exit tests are cheap DRY_RUN runs.

1. **Blocker – the live test does not show the RoCE check doing the work.** The loop checks engine counters before the rails, and the live workload had decodes running alongside the prefill. `decode_rounds_total` therefore very likely caused each 5.4–5.7 s exit, with the rail comparison never reached. All exits are silent, so the result cannot say which check fired. The 5 s wall time does prove the `-gt 0` parse and the first sysfs read work on p26. To settle: add a per-reason log line, then loop the candidate (DRY_RUN=1, STALL_S=120) through a prefill-only 400K cold prefill (184 s, engine counters flat) and confirm every exit says "rails moved".

2. **Blocker – "running but no TP work" states are not covered, and one is client-triggerable.** The slow-reader test ran 110 s (under STALL_S) and only while the engine was still decoding. It is unverified whether `requests_running` stays above 0 after generation ends while the client holds the socket unread. If it does, one non-reading client causes a 136–360 s outage. The same applies to a leaked `requests_running` gauge after a client abort such as G6's RemoteProtocolError. To settle: rerun the slow reader, hold the connection 300 s past the end of generation, sample `requests_running`, and run the candidate in DRY_RUN. Separately, abort a client mid-stream and check that the gauge returns to 0.

3. **Blocker – no real wedge has been observed, so detection is unproven.** S1 exercises the heal only against fakes. Three premises are unverified:
   - `/metrics` still answers when rank0 is stuck in a collective. G6 recorded only `/health`; if `/metrics` blocks, `curl -m 5` fails and the script exits 0 forever.
   - `requests_running` stays above 0 during the wedge.
   - Node 1 `port_xmit_data` is actually flat, with no retransmits or spin traffic.

   "No safe way to inject" is explained away too quickly, since G6 already accepted a downtime drill. To settle: in a maintenance window, run `docker kill -s STOP <rank1>` mid-decode (the container stays running, so 2a is blind). Sample `/metrics` and the counters at 0.2 s for 180 s and run the candidate in DRY_RUN.

4. **Should – confirm with `probe()` before `heal()`.** After 120 s flat, a healthy engine would answer the existing 1-token probe promptly. Treating a successful probe as "not frozen, log anomaly" turns an inferred signal into a direct one. It covers finding 2 unless every slot is held, and needs no slot count.

5. **Should – `request_latency_seconds_count` may block detection.** If it increments on errored, cancelled or rejected requests, clients timing out and retrying during a wedge will veto the heal indefinitely. To settle: send a cancelled request and a 4xx request and diff the counter. Drop it from the set if it moves.

6. **Should – every abort is silent and fails open.** There is no log line for these cases, and S6/S7 pass with empty logs:
   - `/metrics` fails.
   - A sysfs counter is unreadable.
   - The glob is empty, so 2c is skipped entirely.
   - A metric is renamed or gains labels, so the engine veto vanishes or `r` is empty.

   Log each reason, and alert when `/health` is 200 but `/metrics` is unusable.

7. **Should – the restart guard is weak.** `pgrep -f` matches any command line containing the script name (an editor, a `tail`), and this already produced false skips in the first test run. It misses restarts done any other way and leaves a gap of up to 5 s before `heal()`. Whether `heal()` or `start-dsv41.sh` takes a lock is unverified: `sed -n '/^heal()/,/^}/p' scripts/cluster_watchdog.sh`. Prefer a shared `flock`. A post-start grace period is also unverified: check `requests_running` and the rails during warm-up.

8. **Should – threshold and scale-invariance.** No slot count is assumed, which is good. The 120 s constant rests on two workloads with at most 3 concurrent requests, and the cause of the 2.2 s gap is not identified. To settle: record at 0.2 s under full concurrency and at maximum context. Document STALL_S as "at least N times the measured maximum gap".

9. **Should – the idle blip is attributed by coincidence only.** To settle: compare the watchdog's journal timestamps (`journalctl --user -u <watchdog unit>`) with the sample timestamps. Also check for other RDMA users on the rails with `rdma res show qp`, since any periodic traffic would veto a heal.

10. **Should – remaining gaps to state to the owner.** Running=0 with waiting>0 hits neither 2b nor 2c. A partial wedge, where one request is stuck while others progress, never heals. Worst-case detection is about 7 minutes plus the restart. The engine-side deadline remains the real fix.

11. **Nit – smaller items.**
    - `RDMA_COUNTERS=""` falls back to the glob because of `:-`, so the "no counters" path is untestable.
    - Slow but successful curls can stretch the window to about 240 s.
    - Missing unit cases: running count changes mid-window, progress metrics absent, counters absent at start.
    - Single-rail traffic is fine, since the sum catches any rail.

**Fastest route to adoption:** add reason logging and a 2c-only observe flag, run it in shadow on production, then complete the tests in findings 1–3.
### Astra 6.3 (v1)
HOLD

1. **[blocker] Missing engine progress counters can silently disable half of the safety condition.** `progress()` requires `requests_running` but does not require any of the five progress metrics to exist or contain valid values. A metrics format change, label addition, or partial response containing only `requests_running` produces an empty progress fingerprint that compares equal throughout the window. The watchdog can then heal on flat RoCE counters alone. Additionally, `curl -s -m 5` does not reject HTTP error responses. S6 proves endpoint disappearance is safe, not malformed or incomplete telemetry. Require a successful HTTP response and a validated, complete progress fingerprint before permitting a heal. **Unverified:** repeat S1 with `/metrics` returning HTTP 200 and only `tensorfold:requests_running 1`, then HTTP 500 with the same body. Both must produce no heal.

2. **[blocker] RoCE discovery does not establish that the relevant rails are being monitored.** The glob accepts whatever matching files exist, including DOWN ports. If both ACTIVE rail counters disappear before discovery but DOWN-port counters remain, the watchdog can observe a permanently flat aggregate during legitimate work. The measured 184 s cold prefill establishes that legitimate work can outlast the 120 s window with flat engine counters. S7 covers a file becoming unreadable after discovery, not incomplete discovery at baseline. Require validated coverage of the transport rails without assuming a fixed slot count, and reject empty or nonnumeric counter contents. **Unverified:** repeat S1 with only fake DOWN-port counters discoverable while an omitted ACTIVE rail advances during a simulated 184 s prefill. Expect no heal. Also repeat with an empty counter file and a nonnumeric counter file.

3. **[blocker] Manual restart exclusion is a sampled check, not mutual exclusion.** `pgrep` runs before each metrics fetch and counter read, but not immediately before `heal`. A manual restart can begin after the final check, including during the last five-second metrics fetch. S9 demonstrates detection of an overlapping process, not exclusion of this race. The earlier stray-process result also demonstrates that process-name matching can suppress legitimate detection. Whether the existing `heal()` or starter already serializes restarts is **unverified**. Inspect with `grep -nE 'heal|flock|pgrep|start-dsv41' scripts/cluster_watchdog.sh ~/start-dsv41.sh`; then repeat S1 with the fake metrics server blocking its final response, start a simulated manual restart during that block, and release the response. Expect no competing heal. Require shared restart serialization or equivalent protection before adoption.

4. **[should] The 120 s threshold is well supported for the measured workload, but not a universal safety guarantee.** The measured maximum legitimate flat interval of 2.22 s gives approximately 54× margin. The 400K prefill is particularly valuable evidence because it demonstrates why engine-only detection would be unsafe. The candidate correctly uses signal movement rather than throughput, concurrency, or slot-count thresholds; it is capacity-independent in that respect. However, the slow-reader test establishes continued decoding for 110 s, not behavior under sustained actual backpressure beyond 120 s. **Unverified:** run a stream long enough to establish at least 180 s of actual output backpressure, sampling both signal families and `requests_running` every 0.2 s with the candidate in dry-run mode. Expect no heal during legitimate work.

5. **[should] Aggregate activity can conceal a real wedge indefinitely.** Any monitored RoCE traffic or engine progress cancels detection, including unrelated RDMA traffic and potentially another progressing request. The SSH experiment excludes that particular TCP workload, not unrelated RDMA traffic. The idle counter movement attributed to the existing probe is a correlation, not proof of exclusive counter ownership. This detector identifies a globally quiet busy engine, not every stuck request or collective. **Unverified:** repeat S1 with an unrelated fake rail increment every 60 s, then with an unrelated engine progress increment every 60 s, using `STALL_S=120`. Expect no heal in both cases; document this limitation explicitly.

6. **[should] Metrics failure preserves availability but leaves a detection blind spot.** S6 and S7 correctly demonstrate conservative exits on signal loss. However, a wedge that leaves `/health` at 200 and rank1 running while `/metrics` becomes unavailable cannot be recovered by 2c. Silent exits also make persistent loss of watchdog coverage difficult to distinguish from normal operation. Add rate-limited diagnostics for unavailable or invalid telemetry without converting those failures into restart triggers. **Unverified:** run three consecutive dry-run watchdog invocations with `/health` returning 200, rank1 reported running, and `/metrics` timing out. Expect no heal and an observable degraded-coverage indication.

7. **[should] Detection latency is understated.** The nominal worst case is 300 s timer delay plus 120 s of sleeps, not a strict 420 s bound. `waited` counts sleeps rather than elapsed time. Twenty-four five-second polling intervals can additionally incur nearly 120 s of metrics-fetch latency, plus baseline acquisition and other checks. The oneshot has no stated start timeout. This is separate from the subsequent 136–360 s recovery outage. **Unverified:** repeat S1 with `STALL_S=120`, `STALL_STEP=5`, and every successful metrics response delayed 4.9 s; measure using `time`. Document observed elapsed detection time and verify timer scheduling with `systemctl --user list-timers --all`.

8. **[should] The tests genuinely exercise 2c, but do not establish real-wedge sensitivity.** S1 demonstrates the new heal decision; S2–S9 exercise meaningful cancellation paths, including late progress. The 30 production dry-runs provide useful negative evidence under real load. S10 establishes a quiet exit but does not independently prove idle-path regression safety. G6 is evidence for the failure model, not a successful 2c detection: rank1 was no longer running and 2a recovered it. **Unverified:** on an isolated replica, suspend the running rank1 engine process during decode without stopping its container, retain `/health` polling, capture both signal families, and run the candidate with `DRY_RUN=1 STALL_S=120 STALL_STEP=5`. Confirm that 2a remains clear, requests remain running, both signal families remain flat, and exactly one 2c heal decision occurs. Resume rank1 afterward. Separately repeat S2 with only one of two fake rails advancing.

9. **[nit] Harden configuration and diagnostic accuracy.** `STALL_S=0` bypasses the observation window, and `STALL_STEP=0` prevents `waited` from advancing. Validate both as positive integers. The final heal message asserts `/health is 200` without rechecking it after the observation window. **Unverified:** run S1 with `STALL_S=0`, then with `STALL_STEP=0` under `timeout 10s`; both should reject configuration without healing. Change `/health` to 503 halfway through S1 and verify that the final diagnostic does not claim a current 200 response.

**Disposition:** The two-signal design and 120 s default are sound candidates for this measured TP=2 deployment. The principal concern is not the threshold; it is that incomplete telemetry can be mistaken for evidence of inactivity. Given the cost of an erroneous restart, resolve findings 1–3 and rerun the negative tests before owner approval. Keep the production watchdog unchanged.

## 1. Background (unchanged from v1)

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



## 3. v2 diff against the production watchdog
```diff
--- scripts/cluster_watchdog.sh	2026-12-15 18:31:10.371412512 +0800
+++ scripts/cluster_watchdog.candidate.sh	2026-12-31 11:57:09.315695301 +0800
@@ -7,7 +7,10 @@
 #      a. rank1 on Node2 is not running, or its RestartCount grew since the last run. The ring is set up once at
 #         start, so a restarted rank1 cannot rejoin the running rank0.
 #      b. the engine is idle (running = waiting = 0) and a 1-token request gets no answer within PROBE_S, twice.
-# HEALTH_URL / METRICS_URL / CHAT_URL / RANK1_INSPECT / DRY_RUN=1 exist for testing.
+#      c. requests are running, every ACTIVE RoCE rail and the engine progress counters stay flat for STALL_S, and a
+#         1-token probe then gets no answer (STALL_MODE=heal; the default observe only logs).
+# HEALTH_URL / METRICS_URL / CHAT_URL / RANK1_INSPECT / START / RESTART_LOCK / IB_ROOT / RDMA_COUNTERS / STALL_* /
+# DEBUG=1 / DRY_RUN=1 exist for testing.
 set -uo pipefail
 HEALTH_URL="${HEALTH_URL:-http://127.0.0.1:8888/health}"
 METRICS_URL="${METRICS_URL:-http://127.0.0.1:8888/metrics}"
@@ -16,13 +19,25 @@
 PROBE_S="${PROBE_S:-90}"
 RANK0_STARTED="${RANK0_STARTED:-docker inspect -f '{{.State.StartedAt}}' dsv41-rank0}"
 LOG="${LOG:-/home/joseyarashio/.cache/dsv41-1017-logs/cluster_watchdog.log}"
+START="${START:-/home/joseyarashio/start-dsv41.sh}"
+RESTART_LOCK="${RESTART_LOCK:-/home/joseyarashio/.cache/dsv41-1214-logs/start-dsv41.lock}"  # serializes watchdog heals
 STATE="${STATE:-/home/joseyarashio/.cache/dsv41-1017-logs/cluster_watchdog.rank1}"
 log() { echo "[$(date '+%F %T')] [WATCHDOG] $*" >> "$LOG"; }
+# A restart is running when some process has start-dsv41.sh as argv[0] or argv[1] (bash start-dsv41.sh). Matching the
+# whole command line (pgrep -f) also matched shells and editors whose arguments merely contain the name.
+restart_running() {
+  local c a0 a1
+  for c in /proc/[0-9]*/cmdline; do
+    { IFS= read -r -d '' a0; IFS= read -r -d '' a1; } < "$c" 2>/dev/null || true
+    [ "${a0##*/}" = start-dsv41.sh ] || [ "${a1##*/}" = start-dsv41.sh ] && return 0
+  done 2>/dev/null
+  return 1
+}
 
 heal() {
   log "$1. Triggering auto-heal (dry_run=${DRY_RUN:-0})..."
   [ "${DRY_RUN:-0}" = 1 ] && exit 0
-  if /home/joseyarashio/start-dsv41.sh >> "$LOG" 2>&1; then
+  if flock -n "$RESTART_LOCK" "$START" >> "$LOG" 2>&1; then
     log "Auto-heal completed."
     # record the new rank1 so its fresh RestartCount is the baseline for the next run
     eval "$RANK1_INSPECT" > "$STATE" 2>/dev/null || true
@@ -32,7 +47,7 @@
   exit 0
 }
 
-if pgrep -f '[s]tart-dsv41.sh' >/dev/null; then
+if restart_running; then
   log "start-dsv41.sh already running; skip."; exit 0
 fi
 
@@ -40,7 +55,7 @@
 healthy=0
 for i in {1..30}; do
   if [ "$(curl -s -m 5 -o /dev/null -w '%{http_code}' "$HEALTH_URL")" = 200 ]; then healthy=1; break; fi
-  if pgrep -f '[s]tart-dsv41.sh' >/dev/null; then log "start-dsv41.sh already running; skip."; exit 0; fi
+  if restart_running; then log "start-dsv41.sh already running; skip."; exit 0; fi
   sleep 2
 done
 [ "$healthy" = 1 ] || heal "$HEALTH_URL unhealthy for 60s"
@@ -87,4 +102,79 @@
   probe && exit 0
   heal "1-token probe got no answer within ${PROBE_S}s twice (first sent while idle) and /health is 200"
 fi
-exit 0
+
+# 2c. busy but frozen. 2b never fires while a request is in flight, and a follower that dies or wedges inside a
+#     decode collective leaves rank0 /health at 200 with its requests hanging (G6 capture 2026-12-21). Every TP=2
+#     step, prefill chunk or decode round, moves bytes over the RoCE rails, so a pair that makes progress moves
+#     port_xmit_data. Measured 2026-12-31 on p26 (0.2 s sampling, requests running): longest flat gap 2.2 s
+#     (400K cold prefill alone; 240K prefill + decode + thinking), 0 s for vision. Engine counters alone stay flat
+#     for a whole cold prefill (184 s at 400K), so the rails are the primary signal and the engine counters a veto.
+#     A frozen verdict needs, for STALL_S of wall time: requests running, every ACTIVE rail flat, the engine progress
+#     fingerprint complete and flat, and then a 1-token probe that also gets no answer. No slot count or load level is
+#     assumed. Any missing or malformed signal is "coverage degraded": logged, never a restart.
+#     STALL_MODE=observe (default) only logs "would heal"; STALL_MODE=heal restarts.
+#     Known limits: one stuck request among others that progress is not detected (the pair is not frozen); unrelated
+#     RDMA traffic on the rails would mask a freeze (rdma res show qp: only tensorfold-native QPs on 2026-12-31).
+STALL_S="${STALL_S:-120}"
+STALL_STEP="${STALL_STEP:-5}"
+STALL_MODE="${STALL_MODE:-observe}"
+IB_ROOT="${IB_ROOT:-/sys/class/infiniband}"
+DEBUG="${DEBUG:-0}"
+case "$STALL_S$STALL_STEP" in *[!0-9]*|"") log "2c: STALL_S/STALL_STEP not integers ($STALL_S/$STALL_STEP); 2c off."; exit 0;; esac
+if [ "$STALL_S" -lt 30 ] || [ "$STALL_STEP" -lt 1 ] || [ "$STALL_STEP" -gt "$STALL_S" ]; then
+  log "2c: STALL_S=$STALL_S STALL_STEP=$STALL_STEP out of range (STALL_S >= 30, 1 <= STALL_STEP <= STALL_S); 2c off."; exit 0
+fi
+dbg() { [ "$DEBUG" = 1 ] && log "2c: $*"; return 0; }
+degraded() { log "2c: coverage degraded: $*; no stall verdict this run."; exit 0; }
+active_rails() {  # port_xmit_data of every ACTIVE port; the set is re-read each step and must not change
+  if [ -n "${RDMA_COUNTERS:-}" ]; then echo "$RDMA_COUNTERS"; return; fi
+  local st out=""
+  for st in "$IB_ROOT"/*/ports/*/state; do
+    [ -f "$st" ] && grep -q ACTIVE "$st" && out="$out ${st%/state}/counters/port_xmit_data"
+  done
+  echo $out
+}
+rdma_sum() {  # $1 = counter files; prints the sum, fails on an unreadable or non-numeric file
+  local s=0 f v
+  for f in $1; do v="$(cat "$f" 2>/dev/null)" || return 1; case "$v" in ''|*[!0-9]*) return 1;; esac; s=$((s + v)); done
+  echo "$s"
+}
+PROG_KEYS="generation_tokens_running decode_rounds_total prompt_tokens_total generation_tokens_total"
+progress() {  # "<running> <fingerprint>"; fails unless HTTP 2xx and every key is present and numeric
+  local m; m="$(curl -sf -m 5 "$METRICS_URL")" || return 1
+  echo "$m" | awk -v keys="$PROG_KEYS" '
+    BEGIN{n=split(keys, k, " ")}
+    $1 == "tensorfold:requests_running" {r=$2}
+    {for (i = 1; i <= n; i++) if ($1 == "tensorfold:" k[i]) v[i]=$2}
+    END{ if (r !~ /^[0-9]+$/) exit 1
+         for (i = 1; i <= n; i++) { if (v[i] !~ /^[0-9.]+$/) exit 1; fp = fp v[i] "," }
+         print r " " fp }'
+}
+
+p0="$(progress)" || degraded "/metrics unreachable, non-2xx, or missing $PROG_KEYS"
+[ "${p0%% *}" -gt 0 ] || exit 0
+rails="$(active_rails)"
+[ -n "$rails" ] || degraded "no ACTIVE RoCE port under $IB_ROOT"
+x0="$(rdma_sum "$rails")" || degraded "RoCE counter unreadable or non-numeric ($rails)"
+t0=$(date +%s)
+while :; do
+  sleep "$STALL_STEP"
+  restart_running && { log "2c: start-dsv41.sh started during the stall check; skip."; exit 0; }
+  p="$(progress)" || degraded "/metrics lost during the stall check"
+  [ "${p%% *}" -gt 0 ] || { dbg "drained (running 0)"; exit 0; }
+  [ "$(active_rails)" = "$rails" ] || degraded "ACTIVE RoCE port set changed during the stall check"
+  x="$(rdma_sum "$rails")" || degraded "RoCE counter unreadable during the stall check"
+  [ "$x" = "$x0" ] || { dbg "rails moved (+$((x - x0)) B) after $(( $(date +%s) - t0 ))s"; exit 0; }
+  [ "${p#* }" = "${p0#* }" ] || { dbg "engine counters moved after $(( $(date +%s) - t0 ))s, rails flat"; exit 0; }
+  [ $(( $(date +%s) - t0 )) -ge "$STALL_S" ] && break
+done
+# Rails and engine flat for STALL_S with requests running. Confirm end to end before acting.
+if probe; then
+  log "2c: anomaly: ${p%% *} request(s) running, rails and engine counters flat for $(( $(date +%s) - t0 ))s, but a 1-token probe answered; no heal."
+  exit 0
+fi
+hc="$(curl -s -m 5 -o /dev/null -w '%{http_code}' "$HEALTH_URL")"
+msg="busy but frozen: ${p%% *} request(s) running, ACTIVE RoCE xmit and engine progress flat for $(( $(date +%s) - t0 ))s, 1-token probe got no answer within ${PROBE_S}s, /health now $hc"
+if [ "$STALL_MODE" != heal ]; then log "2c: WOULD HEAL (STALL_MODE=$STALL_MODE): $msg"; exit 0; fi
+restart_running && { log "2c: start-dsv41.sh started before heal; skip."; exit 0; }
+heal "$msg"

```
Notes on v2:
- start-dsv41.sh does no locking itself (verified: grep flock/lock in ~/start-dsv41.sh = none). v2 runs every watchdog heal (paths 1/2a/2b/2c) under `flock -n $RESTART_LOCK`, so two watchdog heals cannot overlap; a manual start-dsv41.sh is detected by restart_running() (argv[0]/argv[1] basename match over /proc/*/cmdline instead of pgrep -f), checked every step and again immediately before heal(). A manual start that begins in the last ~ms before heal is still a residual race (not serialized).
- request_latency_seconds_count dropped from the fingerprint (Fable #5).
- Rails: only ports whose state is ACTIVE; the set is re-read each step and any change is "degraded".
- Window is wall clock (date +%s), not summed sleeps.
- After the flat window, the existing 1-token probe (PROBE_S=90) must also fail; a successful probe logs "anomaly", no heal (Fable #4). So worst case from freeze to heal decision = timer (<=300 s) + 120 s + 90 s probe.

## 4. Tests on v2
### 4.1 Unit scenarios (fake rank0 + fake sysfs tree, STALL_S=30 STALL_STEP=2 PROBE_S=3 STALL_MODE=heal unless noted)
FAIL S1 frozen + probe hangs -> heal                            expect=heal       got=noheal     rc=1 wall=34s ::  Auto-heal FAILED (exit 1).
PASS S1o same, STALL_MODE=observe -> log only                   expect=would_heal got=would_heal rc=0 wall=34s ::  2c: WOULD HEAL (STALL_MODE=observe): busy but frozen: 1 request(s) running, ACTIVE RoCE xmit and engine progress flat for 33s, 1-token probe got no answer within 3s, /
PASS S1p frozen but probe answers -> anomaly, no heal           expect=noheal     got=noheal     rc=0 wall=31s ::  2c: anomaly: 1 request(s) running, rails and engine counters flat for 30s, but a 1-token probe answered; no heal.
PASS S2 active rail A moves at 10s                              expect=noheal     got=noheal     rc=0 wall=11s ::  2c: rails moved (+500 B) after 10s
PASS S2b only rail B moves (single rail traffic)                expect=noheal     got=noheal     rc=0 wall=11s ::  2c: rails moved (+1 B) after 10s
PASS S2c only DOWN rail C moves (ignored) -> heal               expect=heal       got=heal       rc=0 wall=34s ::  Auto-heal completed.
PASS S3 decode_rounds moves, rails flat                         expect=noheal     got=noheal     rc=0 wall=11s ::  2c: engine counters moved after 11s, rails flat
PASS S4 prompt_tokens moves, rails flat                         expect=noheal     got=noheal     rc=0 wall=11s ::  2c: engine counters moved after 10s, rails flat
PASS S5 drained to running=0                                    expect=noheal     got=noheal     rc=0 wall=10s ::  2c: drained (running 0)
PASS S6 /metrics hangs mid-window (curl -m 5)                   expect=noheal     got=noheal     rc=0 wall=16s ::  2c: coverage degraded: /metrics lost during the stall check; no stall verdict this run.
PASS S6b /metrics HTTP 500 with full body                       expect=noheal     got=noheal     rc=0 wall=11s ::  2c: coverage degraded: /metrics lost during the stall check; no stall verdict this run.
PASS S6c /metrics only requests_running (partial)               expect=noheal     got=noheal     rc=0 wall=11s ::  2c: coverage degraded: /metrics lost during the stall check; no stall verdict this run.
PASS S6d /metrics partial from the start                        expect=noheal     got=noheal     rc=0 wall=0s ::  2c: coverage degraded: /metrics unreachable, non-2xx, or missing generation_tokens_running decode_rounds_total prompt_tokens_total generation_tokens_total; no stall ve
PASS S7 rail A file removed mid-window                          expect=noheal     got=noheal     rc=0 wall=11s ::  2c: coverage degraded: RoCE counter unreadable during the stall check; no stall verdict this run.
PASS S7b rail A non-numeric mid-window                          expect=noheal     got=noheal     rc=0 wall=11s ::  2c: coverage degraded: RoCE counter unreadable during the stall check; no stall verdict this run.
PASS S7c rail A goes DOWN (port set changes)                    expect=noheal     got=noheal     rc=0 wall=11s ::  2c: coverage degraded: ACTIVE RoCE port set changed during the stall check; no stall verdict this run.
PASS S7d only DOWN ports discoverable                           expect=noheal     got=noheal     rc=0 wall=0s ::  2c: coverage degraded: no ACTIVE RoCE port under /home/joseyarashio/.hermes/cache/scratch/wdtest/ib; no stall verdict this run.
PASS S7e empty-ish counter at start                             expect=noheal     got=noheal     rc=0 wall=0s ::  2c: coverage degraded: RoCE counter unreadable or non-numeric (/home/joseyarashio/.hermes/cache/scratch/wdtest/ib/railA/ports/1/counters/port_xmit_data /home/joseyaras
PASS S8 rail moves at 27s (just inside 30s)                     expect=noheal     got=noheal     rc=0 wall=29s ::  2c: rails moved (+1 B) after 29s
PASS S9 'bash .../start-dsv41.sh' appears mid-window            expect=noheal     got=noheal     rc=0 wall=11s ::  2c: start-dsv41.sh started during the stall check; skip.
PASS S9b editor with start-dsv41.sh in args (not a restart)     expect=heal       got=heal       rc=0 wall=34s ::  Auto-heal completed.
PASS S10 metrics 4.9 s slow each (window is wall clock)         expect=heal       got=heal       rc=0 wall=48s ::  Auto-heal completed.
PASS S11 STALL_S=0 rejected                                     expect=noheal     got=noheal     rc=0 wall=0s ::  2c: STALL_S=0 STALL_STEP=2 out of range (STALL_S >= 30, 1 <= STALL_STEP <= STALL_S); 2c off.
PASS S11b STALL_STEP=0 rejected                                 expect=noheal     got=noheal     rc=0 wall=0s ::  2c: STALL_S=30 STALL_STEP=0 out of range (STALL_S >= 30, 1 <= STALL_STEP <= STALL_S); 2c off.
PASS S11c STALL_S=abc rejected                                  expect=noheal     got=noheal     rc=0 wall=0s ::  2c: STALL_S/STALL_STEP not integers (abc/2); 2c off.
PASS S12 /health 503 at end: message must not claim 200         expect=heal       got=heal       rc=0 wall=34s ::  Auto-heal completed.
/health now 503
S13 lock held: start ran=no (expect no) ::  Auto-heal FAILED (exit 1).
S14 idle rc=0 log lines=0 (expect 0)

Note: in that run S1 FAILED because a stray `flock lock sleep 60` from an earlier aborted run still held the test lock (the heal correctly refused: 'Auto-heal FAILED (exit 1)' and start not run — the lock works). Rerun with the lock free:
PASS S1 frozen + probe hangs -> heal (rerun, lock free)         expect=heal       got=heal       rc=0 wall=34s ::  Auto-heal completed.


### 4.2 Real wedge drill on production (2026-12-31 12:12-12:17, owner approved the work; Node 2 rank1 SIGSTOP via `docker kill -s STOP dsv41-rank1`, container state stayed `running`, RestartCount 0)
Victim: 1 streaming-off chat request, 6000 max tokens, decode in progress. Candidate ran once with production defaults (STALL_S=120, STALL_STEP=5, PROBE_S=90) in STALL_MODE=observe, DEBUG=1.
Sampler at 0.2 s (1466 samples): /health = 200 in every sample; requests_running 1-2 (the probe added one) the whole time; summed ACTIVE-rail port_xmit_data flat for 213.8 s continuously (12.5 s -> 226.3 s, i.e. from SIGSTOP until SIGCONT); /metrics answered every sample.
Candidate log:
[2026-12-31 12:16:15] [WATCHDOG] 2c: WOULD HEAL (STALL_MODE=observe): busy but frozen: 1 request(s) running, ACTIVE RoCE xmit and engine progress flat for 211s, 1-token probe got no answer within 90s, /health now 200

(candidate wall time 3m31s = 120 s window + 90 s probe.)
The PRODUCTION watchdog ran at 12:14:00 during the freeze and finished at 12:14:01 with no action: rank1 container 'running', engine busy so 2b skipped. That is the gap, reproduced.
After SIGCONT: next 1-token request 200 in 0.7 s; the victim resumed and finished HTTP 200 (6000 tokens, 298.5 s total); rank0/rank1 RestartCount 0/0. So a SIGSTOP-wedge is recoverable without restart if the follower resumes; a real wedge (NCCL hang) may not resume — the heal is for that case.

### 4.3 Live false-positive tests on production with every exit reason logged (observe, production defaults)
 REQ 185.9 399917 2
A prefill-only 400K runs 34
 REQ 117.4 239947 2
 REQ 152.6 48 2500
 REQ 164.1 14 2500
B mixed runs 30
1 ('=== A prefill-only 400K', 'drained (running 0)')
33 ('=== A prefill-only 400K', 'rails moved')
1 ('=== B mixed', 'drained (running 0)')
29 ('=== B mixed', 'rails moved')

(Phase A: prefill-only 400K cold prompt, 186 s, engine counters flat throughout — every one of 34 runs exited on 'rails moved' within the first 5 s step; Phase B mixed 240K prefill + 2500 decode + 2500 thinking: 29 'rails moved', 1 'drained'. 0 would-heal, 0 anomaly, 0 degraded lines.)

### 4.4 Slow reader / aborted client (Fable #2)
gauge 0 at 35.5 s (socket still unread)
unread-hold: running gauge returned to 0 at 35.5s
after close running 0
mid-stream running 1
after abort running 0
watchdog log:
[2026-12-31 12:24:30] [WATCHDOG] 2c: drained (running 0)


(SO_RCVBUF 4096 socket never read: requests_running returned to 0 at 35.5 s while the socket was still open and unread; candidate exits 'drained'. A client aborted mid-stream: gauge back to 0 within 4 s.)

### 4.5 Other facts
- `rdma res show qp` on Node 1: only tensorfold-native QPs (14) plus ib_core QP1 per port; no other RDMA user.
- Production watchdog unit (oneshot, TimeoutStartSec=infinity) fired 11:47:36 and 11:53:00; idle xmit blip in v1 at ~165 s fits that timer (the 2b 1-token probe).
- Not done: full-concurrency (8 streams) 0.2 s gap capture; partial wedge (one stuck request among progressing ones) is a stated non-goal.
